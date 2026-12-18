#!/usr/bin/env python3
"""Filter and group a change's diff for the per-file review of a big pull request.

Usage:
    review_groups.py <diff file> <out dir> [--files N] [--kb N] [--group-kb N]

<diff file> is change_diff.sh's output (one "### Repo: …" block per repo, each with a diff code block). Writes
<out dir>/manifest.json and one <out dir>/<id>.diff per group, and prints one line:
    large=<true|false> files=<n> kb=<x.y> groups=<g> production=<p> filtered=<f>

- Filtered out of the per-file pass (the whole diff still goes to the integration and compliance reviewers), with the
  reason in the manifest: binary, rename (no hunk), deleted, lockfile, snapshot, generated, docs, config, whitespace.
  Whitespace means the added and removed lines are the same, in the same order, once leading and trailing whitespace is ignored; where
  indentation is syntax (Python, YAML, Makefiles…), only trailing whitespace is ignored.
- Big: after the filter, more than --files files (default 10) or more than --kb KB of diff (default 80).
- Groups: each source file with its tests (same stem, such as pay.service.ts and pay.service.spec.ts, in the same folder
  or the folder above __tests__/tests/test), then the small units of the same repo merged in path order, so a folder's
  files stay together, while they fit in --group-kb KB (default 30) and 10 files. A unit bigger than that is a group of
  its own. A group never spans two repos. A group is production code unless every
  file in it is a test or a type declaration (*.d.ts, *.pyi).
- Paths are relative to the repo, as in the diff, sorted within a group. Ids are g01, g02…

The manifest: {"large", "files", "kb", "thresholds": {"files", "kb", "group_kb"},
               "groups": [{"id", "repo", "files", "kb", "production", "diff"}], "filtered": [{"repo", "file", "reason"}]}

Exit codes: 0 ok, 2 wrong usage, an unreadable diff or an out dir it can't create.
"""
import argparse
import codecs
import json
import os
import posixpath
import re
import sys

LOCKFILES = {"package-lock.json", "yarn.lock", "pnpm-lock.yaml", "poetry.lock", "uv.lock", "Cargo.lock", "go.sum",
             "Gemfile.lock", "composer.lock"}
DOCS_EXT = (".md", ".mdx", ".rst")
CONFIG_EXT = (".json", ".yaml", ".yml", ".toml", ".ini")
TEST_DIRS = ("__tests__", "tests", "test")
GROUP_FILES = 10  # a reviewer that gets more files than this looks at each one less
# Leading whitespace is syntax in these: a re-indent there is a real change.
INDENT_SENSITIVE = (".py", ".pyi", ".yaml", ".yml", ".pug", ".haml", ".slim", ".sass", ".styl", ".coffee", ".nim", ".fs")
INDENT_SENSITIVE_NAMES = ("Makefile", "makefile", "GNUmakefile")
REPO_RE = re.compile(r"^### Repo: (.+?) · branch: ")
FENCE = "```"


def unquote(path):
    """A path as git prints it: C-style quoted when it has spaces or special characters."""
    path = path.strip()
    if len(path) >= 2 and path[0] == '"' and path[-1] == '"':
        raw = codecs.escape_decode(path[1:-1].encode("utf-8"))[0]
        return raw.decode("utf-8", "replace")
    return path


def strip_side(path):
    path = unquote(path)
    return path[2:] if path[:2] in ("a/", "b/") else path


def parse(text):
    """Repos in order: [(repo, header line, [section text, …])]. Blocks without a diff are skipped."""
    repos = []
    current = None
    in_diff = False
    section = None
    for line in text.splitlines(keepends=True):
        bare = line.rstrip("\n")
        if not in_diff:
            m = REPO_RE.match(bare)
            if m:
                current = (m.group(1), bare, [])
                repos.append(current)
            elif bare.startswith("### "):
                current = None
            elif bare == FENCE + "diff" and current is not None:
                in_diff = True
            continue
        if bare == FENCE:
            if section is not None:
                current[2].append("".join(section))
            section = None
            in_diff = False
            continue
        if bare.startswith("diff --git "):
            if section is not None:
                current[2].append("".join(section))
            section = [line]
        elif section is not None:
            section.append(line)
    return [r for r in repos if r[2]]


def describe(section):
    """A section's path and facts: (path, flags)."""
    lines = section.splitlines()
    head = lines[0]
    plus = minus = rename_to = binary_path = None
    deleted = binary = False
    hunks = False
    added, removed = [], []
    for line in lines[1:]:
        if not hunks:
            if line.startswith("@@"):
                hunks = True
            elif line.startswith("+++ "):
                plus = line[4:]
            elif line.startswith("--- "):
                minus = line[4:]
            elif line.startswith("rename to "):
                rename_to = line[len("rename to "):]
            elif line.startswith("deleted file mode"):
                deleted = True
            elif line.startswith("Binary files ") or line.startswith("GIT binary patch"):
                binary = True
                m = re.match(r"Binary files (.+) and (.+) differ$", line)
                if m:
                    binary_path = m.group(2) if m.group(2) != "/dev/null" else m.group(1)
            continue
        if line.startswith("+"):
            added.append(line[1:])
        elif line.startswith("-"):
            removed.append(line[1:])
    if plus and plus.strip() != "/dev/null":
        path = strip_side(plus)
    elif minus and minus.strip() != "/dev/null":
        path = strip_side(minus)
    elif rename_to:
        path = unquote(rename_to)
    elif binary_path:
        path = strip_side(binary_path)
    else:
        rest = head[len("diff --git "):]
        if rest.endswith('"'):
            path = strip_side(rest[rest.rindex(' "') + 1:])
        else:
            path = strip_side(rest.split(" b/", 1)[-1] if " b/" in rest else rest.split(" ")[-1])
    return path, {"deleted": deleted, "binary": binary, "rename_only": bool(rename_to) and not hunks,
                  "added": added, "removed": removed}


def reason(path, facts):
    name = posixpath.basename(path)
    parts = path.split("/")
    if facts["binary"]:
        return "binary"
    if facts["rename_only"]:
        return "rename"
    if facts["deleted"]:
        return "deleted"
    if name in LOCKFILES:
        return "lockfile"
    if "__snapshots__" in parts or name.endswith(".snap"):
        return "snapshot"
    if any("@generated" in l for l in facts["added"][:5]) or name.endswith(".min.js") or name.endswith(".map"):
        return "generated"
    if name.endswith(DOCS_EXT) or "docs" in parts[:-1]:
        return "docs"
    if name.endswith(CONFIG_EXT) or name.startswith(".env"):
        return "config"
    if facts["added"] or facts["removed"]:
        sensitive = name.endswith(INDENT_SENSITIVE) or name in INDENT_SENSITIVE_NAMES
        norm = (lambda l: l.rstrip()) if sensitive else (lambda l: l.strip())
        if [norm(l) for l in facts["added"]] == [norm(l) for l in facts["removed"]]:
            return "whitespace"
    return None


def is_test(path):
    name = posixpath.basename(path)
    parts = path.split("/")[:-1]
    return (".test." in name or ".spec." in name or (name.startswith("test_") and name.endswith(".py"))
            or name.endswith("_test.py") or name.endswith("_test.go") or any(p in TEST_DIRS for p in parts))


def is_types(path):
    return path.endswith(".d.ts") or path.endswith(".pyi")


def stem(path):
    name = posixpath.basename(path)
    for marker in (".test.", ".spec."):
        if marker in name:
            return name.split(marker, 1)[0]
    base = name.rsplit(".", 1)[0] if "." in name else name
    if base.startswith("test_") and name.endswith(".py"):
        return base[len("test_"):]
    if base.endswith("_test"):
        return base[:-len("_test")]
    return base


def test_home(path):
    """The folder a test's source is expected in: its own, or the one above __tests__/tests/test."""
    folder = posixpath.dirname(path)
    if posixpath.basename(folder) in TEST_DIRS:
        return posixpath.dirname(folder)
    return folder


def build_units(files):
    """files: {path: kb}. Units: (folder, [paths]), a source with its tests, or a file alone."""
    tests = [p for p in files if is_test(p)]
    sources = [p for p in files if not is_test(p)]
    by_stem = {}
    for s in sources:
        by_stem.setdefault(stem(s), []).append(s)
    paired = {s: [] for s in sources}
    alone = []
    for t in sorted(tests):
        candidates = by_stem.get(stem(t), [])
        near = [s for s in candidates if posixpath.dirname(s) in (posixpath.dirname(t), test_home(t))]
        target = near[0] if len(near) >= 1 else (candidates[0] if len(candidates) == 1 else None)
        if target:
            paired[target].append(t)
        else:
            alone.append(t)
    units = [(posixpath.dirname(s), [s] + ts) for s, ts in paired.items()]
    units += [(posixpath.dirname(t), [t]) for t in alone]
    return sorted(units, key=lambda u: (u[0], min(u[1])))


def group_repo(files, budget):
    """Merge a repo's units, in path order, while they fit in the budget (KB) and in GROUP_FILES files."""
    groups = []
    current, size = [], 0.0
    for _, paths in build_units(files):
        unit_kb = sum(files[p] for p in paths)
        if current and (size + unit_kb > budget or len(current) + len(paths) > GROUP_FILES):
            groups.append(current)
            current, size = [], 0.0
        current = current + paths
        size += unit_kb
    if current:
        groups.append(current)
    return groups


def number(v):
    return int(v) if float(v).is_integer() else v


def main(argv):
    ap = argparse.ArgumentParser(prog="review_groups.py", description="Group a big pull request's files.")
    ap.add_argument("diff")
    ap.add_argument("out")
    ap.add_argument("--files", type=float, default=10)
    ap.add_argument("--kb", type=float, default=80)
    ap.add_argument("--group-kb", type=float, default=30)
    args = ap.parse_args(argv)
    try:
        with open(args.diff, encoding="utf-8", errors="replace") as fh:
            text = fh.read()
    except OSError as e:
        print(f"review_groups: can't read {args.diff}: {e}", file=sys.stderr)
        return 2
    try:
        os.makedirs(args.out, exist_ok=True)
    except OSError as e:
        print(f"review_groups: can't create {args.out}: {e}", file=sys.stderr)
        return 2

    filtered, groups = [], []
    total_files, total_kb = 0, 0.0
    for repo, header, sections in parse(text):
        kept, texts = {}, {}
        for sec in sections:
            path, facts = describe(sec)
            why = reason(path, facts)
            if why:
                filtered.append({"repo": repo, "file": path, "reason": why})
                continue
            kb = len(sec.encode("utf-8")) / 1024
            kept[path] = kept.get(path, 0) + kb
            texts[path] = texts.get(path, "") + sec
        total_files += len(kept)
        total_kb += sum(kept.values())
        for paths in group_repo(kept, args.group_kb):
            groups.append((repo, header, sorted(paths), sum(kept[p] for p in paths), texts))

    width = max(2, len(str(len(groups))))
    manifest_groups = []
    for i, (repo, header, paths, kb, texts) in enumerate(groups, 1):
        gid = f"g{i:0{width}d}"
        with open(os.path.join(args.out, gid + ".diff"), "w", encoding="utf-8") as fh:
            fh.write(header + "\n\n" + FENCE + "diff\n" + "".join(texts[p] for p in paths) + FENCE + "\n")
        manifest_groups.append({"id": gid, "repo": repo, "files": paths, "kb": round(kb, 1),
                                "production": any(not is_test(p) and not is_types(p) for p in paths),
                                "diff": gid + ".diff"})
    large = total_files > args.files or total_kb > args.kb
    manifest = {"large": large, "files": total_files, "kb": round(total_kb, 1),
                "thresholds": {"files": number(args.files), "kb": number(args.kb), "group_kb": number(args.group_kb)},
                "groups": manifest_groups, "filtered": filtered}
    with open(os.path.join(args.out, "manifest.json"), "w", encoding="utf-8") as fh:
        json.dump(manifest, fh, indent=1)
        fh.write("\n")
    production = sum(1 for g in manifest_groups if g["production"])
    print(f"large={'true' if large else 'false'} files={total_files} kb={total_kb:.1f} groups={len(manifest_groups)} "
          f"production={production} filtered={len(filtered)}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
