#!/usr/bin/env python3
"""Run several reviewer CLI jobs through reviewer_readonly.sh, at most N at once, with a time limit per job.

Usage:
    run_reviews.py <jobs file> [--parallel N] [--timeout SECONDS]

<jobs file> has one job per line, tab-separated: <role> <prompt file> <output file> [<model>]. Blank lines and lines
starting with # are ignored. Each job runs `bash reviewer_readonly.sh <prompt> <output> [model]` with
SPECBATON_ROLE=<role>, in the current folder and environment, in its own process group, with its stdout and stderr in
<output>.run.log (the wrapper's "Live progress" line is there). The output files must live outside the workspace, as
the wrapper requires.

--parallel defaults to the settings' reviewer.parallel (4); --timeout to 1500 seconds (25 minutes). A job that runs out
of time gets SIGTERM, and SIGKILL 10 seconds later, for its whole process group (the CLI included).

Prints one line per event, as it happens:
    start <role> <output> log=<output>.run.log
    done <role> <output> exit=<code|timeout> <seconds>s
    summary <ok> ok, <failed> failed, <wrote> wrote files

Several wrappers running at once all see a write by any of them, so an exit 4 can't be pinned on one job.

Exit codes: 0 every job exited 0, 4 a job exited 4 (files changed), 1 any other failure or a timeout, 2 wrong usage
(no jobs file, a malformed line, a missing prompt file).
"""
import argparse
import os
import signal
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from reviewer_config import flat_values, load  # noqa: E402

WRAPPER = os.path.join(HERE, "reviewer_readonly.sh")


def say(line):
    print(line, flush=True)


def read_jobs(path):
    jobs = []
    with open(path, encoding="utf-8") as fh:
        for n, line in enumerate(fh, 1):
            line = line.rstrip("\n")
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            fields = line.split("\t")
            if len(fields) not in (3, 4) or not all(fields[:3]):
                raise ValueError(f"line {n}: expected <role> TAB <prompt file> TAB <output file> [TAB <model>]")
            if not os.path.isfile(fields[1]):
                raise ValueError(f"line {n}: no prompt file {fields[1]}")
            jobs.append({"role": fields[0], "prompt": fields[1], "output": fields[2],
                         "model": fields[3] if len(fields) == 4 else ""})
    return jobs


def default_parallel():
    try:
        root, cfg = load(os.environ.get("CLAUDE_PROJECT_DIR") or os.getcwd())
        if root:
            return int(float(flat_values(root, cfg)["parallel"]))
    except (OSError, ValueError, KeyError):
        pass
    return 4


def kill_group(proc):
    try:
        os.killpg(proc.pid, signal.SIGTERM)
    except OSError:
        return
    deadline = time.time() + 10
    while proc.poll() is None and time.time() < deadline:
        time.sleep(0.2)
    if proc.poll() is None:
        try:
            os.killpg(proc.pid, signal.SIGKILL)
        except OSError:
            pass
        proc.wait()


def main(argv):
    ap = argparse.ArgumentParser(prog="run_reviews.py", description="Run reviewer CLI jobs with a parallel cap.")
    ap.add_argument("jobs")
    ap.add_argument("--parallel", type=int, default=None)
    ap.add_argument("--timeout", type=float, default=1500)
    args = ap.parse_args(argv)
    try:
        jobs = read_jobs(args.jobs)
    except (OSError, ValueError) as e:
        print(f"run_reviews: {e}", file=sys.stderr)
        return 2
    parallel = max(1, args.parallel if args.parallel is not None else default_parallel())

    pending = list(jobs)
    running = []
    results = []
    while pending or running:
        while pending and len(running) < parallel:
            job = pending.pop(0)
            log_path = job["output"] + ".run.log"
            cmd = ["bash", WRAPPER, job["prompt"], job["output"]] + ([job["model"]] if job["model"] else [])
            env = dict(os.environ, SPECBATON_ROLE=job["role"])
            log = open(log_path, "w", encoding="utf-8")
            proc = subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, env=env,
                                    start_new_session=True)
            running.append((job, proc, log, time.time()))
            say(f"start {job['role']} {job['output']} log={log_path}")
        time.sleep(0.2)
        still = []
        for job, proc, log, started in running:
            code = proc.poll()
            if code is None and time.time() - started > args.timeout:
                kill_group(proc)
                code = "timeout"
            if code is None:
                still.append((job, proc, log, started))
                continue
            log.close()
            results.append(code)
            say(f"done {job['role']} {job['output']} exit={code} {int(time.time() - started)}s")
        running = still

    ok = sum(1 for c in results if c == 0)
    wrote = sum(1 for c in results if c == 4)
    say(f"summary {ok} ok, {len(results) - ok} failed, {wrote} wrote files")
    if wrote:
        return 4
    return 0 if ok == len(results) else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
