#!/usr/bin/env python3
"""Build a change's review.md from the roles' outputs, and read it in parts, so the session that does the triage
doesn't load every output whole.

Usage:
    review_md.py assemble <review.md> --front FILE --title TEXT [--section TAG=FILE]... [--skip TAG=REASON]... [--force]
        Writes review.md: the frontmatter of FILE, the title and each role's output, in the roles' order. Sets verdict
        to the worst of the roles', and reviewer_chat and validator_run to the validator's conversation and the CLI and
        model it ran on (from <its file>.meta.json, when there is one). --skip writes a role that didn't run, with its reason. Refuses to overwrite a review.md that
        already has a triage, unless --force. Then prints the index.
    review_md.py index <review.md> [--open]
        Each role's verdict and counts, then one line per finding, by file and line: line, severity, id, size of its
        text, how it was checked, title. --open leaves only what isn't closed: in round 1, everything; from round 2
        on, the validator's findings and the rows of its "Other reviewers' findings" table.
    review_md.py show <review.md> ID|TAG...
        Whole findings (C#1) or whole sections (C).
    review_md.py triage <review.md>
        The frontmatter and the triage, without the roles' sections. Works with any review.md that has a triage.
    review_md.py check <review.md>
        Every finding must be cited by its id, in brackets ([C#1, TI#2]), in a row of the triage, and every id cited must
        exist.
    review_md.py replace <review.md> TAG FILE [--set KEY=VALUE]...
        Swaps one role's section for FILE, and sets the frontmatter keys given and, for the validator's section, its
        conversation as assemble does. From round 2 on (a validation's output), the verdict is FILE's, and it prints the
        index of what's still open. In round 1 (a role that came late), the verdict is the worst of the roles', and it
        prints the whole index.

Tags: C (compliance), I (integration), F:<group> (file), TI and TF:<group> (the reviewer pass by integration and by
file). A finding's id is its section's tag and its position in it: C#1, F:g01#2. Ids change when a section is replaced.

A finding is a "#### <High | Medium | Low | Hardening>: <title>" heading with its "**Where:**" line, as the prompts ask.
Nothing is hidden: what doesn't follow that format comes in an "unparsed" line that names the section to read whole, and
a Status it doesn't know counts as open.

Exit codes: 0 ok, 1 check found gaps, 2 wrong usage (a missing file, an unknown tag or id, no role section: a review
from before 0.3.0), 3 done, but part of it couldn't be parsed.
"""
import argparse
import json
import os
import re
import sys
import tempfile

SEVERITIES = ("High", "Medium", "Low", "Hardening")
VERDICTS = ("pass", "pass_with_risks", "fail")
VALIDATORS = {"compliance": "C", "integration": "I"}
SKIPPED = "<!-- specbaton: didn't run -->"
TRIAGE = re.compile(r"^## Triage \(Claude\)\s*$")
TAG = re.compile(r"^(?:C|I|TI|(?:F|TF):[^\s#,=\]|]+)$")
ID = re.compile(r"(?<![\w:./-])((?:C|I|TI|(?:F|TF):[^\s#,=\]|]+)#\d+)")
FINDING = re.compile(r"^(#{3,6})\s+[\[(*_`]*(High|Medium|Low|Hardening)\b[\])*_`]*(?:\s*:|\s+[—–-]\s)[*_]*\s*(.+?)\s*$", re.I)
HEADING = re.compile(r"^(#{1,6})\s+(.*?)\s*$")
FENCE = re.compile(r"^\s{0,3}(`{3,}|~{3,})")
VERDICT = re.compile(r"\b(?:Verdict|Veredicto)\W{0,8}(pass_with_risks|pass|fail)\b", re.I)
LOCATION = re.compile(r"((?:[\w.@()\[\]+~-]+/)*[\w.@()\[\]+~-]*\.?\w+):(\d+)")
PATH = re.compile(r"((?:[\w.@()\[\]+~-]+/)+[\w.@()\[\]+~-]+|[\w@()\[\]+~-]+\.\w+)")


class Usage(Exception):
    pass


def heading_of(tag):
    kind, _, group = tag.partition(":")
    return {"C": "## Compliance review", "I": "## Integration review", "TI": "## Reviewer pass (Claude): integration",
            "F": f"## File review: {group}", "TF": f"## Reviewer pass (Claude): files {group}"}[kind]


def tag_of(line):
    """The tag of a role's heading line, or None."""
    line = line.rstrip()
    if line == "## Compliance review":
        return "C"
    if line == "## Integration review":
        return "I"
    m = re.match(r"^## File review: (\S+)", line)
    if m:
        return "F:" + m.group(1)
    m = re.match(r"^## Reviewer pass \(Claude\): (integration|files?\s+(\S+))", line)
    if m:
        return "TF:" + m.group(2) if m.group(2) else "TI"
    return None


def order(tag):
    kind, _, group = tag.partition(":")
    natural = [(0, int(p), "") if p.isdigit() else (1, 0, p) for p in re.split(r"(\d+)", group) if p]
    return ("C", "I", "F", "TI", "TF").index(kind), natural


def read(path):
    try:
        with open(path, encoding="utf-8-sig") as fh:
            return fh.read()
    except (OSError, UnicodeDecodeError) as e:
        raise Usage(f"can't read {path}: {e}")


def write(path, text):
    folder = os.path.dirname(os.path.abspath(path))
    os.makedirs(folder, exist_ok=True)
    mode = os.stat(path).st_mode & 0o777 if os.path.exists(path) else 0o644
    fd, tmp = tempfile.mkstemp(dir=folder, prefix=".review-md-")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(text)
        os.chmod(tmp, mode)
        os.replace(tmp, path)
    except OSError:
        os.unlink(tmp)
        raise


def fenced(lines):
    """Which lines are inside a code block. An unclosed block counts as text, so it can't hide what follows it."""
    inside = [False] * len(lines)
    opened = None
    for i, line in enumerate(lines):
        m = FENCE.match(line)
        if opened is None:
            if m:
                opened = (i, m.group(1))
        elif m and m.group(1)[0] == opened[1][0] and len(m.group(1)) >= len(opened[1]) and not line.strip().strip("`~"):
            for j in range(opened[0], i + 1):
                inside[j] = True
            opened = None
    return inside


def split_front(text):
    """(frontmatter lines without the fences, the rest)"""
    lines = text.split("\n")
    if lines and lines[0].strip() == "---":
        for i in range(1, len(lines)):
            if lines[i].strip() == "---":
                return lines[1:i], "\n".join(lines[i + 1:])
    return [], text


def front_value(front, key):
    for line in front:
        if line.startswith(key + ":"):
            return line[len(key) + 1:].strip()
    return ""


def set_front(front, key, value):
    line = f"{key}: {value}".rstrip()
    for i, old in enumerate(front):
        if old.startswith(key + ":"):
            front[i] = line
            return
    front.append(line)


def clean(text):
    return re.sub(r"\s+", " ", text).strip()


class Finding:
    def __init__(self, tag, number, severity, title, text):
        self.id = f"{tag}#{number}"
        self.severity = severity.capitalize()
        self.title = clean(title)
        self.text = text.rstrip("\n")
        self.file, self.line = self.location(self.field("Where|Dónde|Donde") or "")
        self.status = self.field("Status|Estado")

    def field(self, names):
        m = re.search(r"(?m)^\s*(?:[-*]\s+)?\*\*(?:" + names + r"):?\*\*:?[ \t]*(.*)$", self.text)
        return m.group(1).strip() if m else None

    @staticmethod
    def location(where):
        m = LOCATION.search(where)
        path, line = (m.group(1), int(m.group(2))) if m else (None, 0)
        if not m:
            m = PATH.search(where)
            path = m.group(1) if m else None
        if path and path.startswith("./"):
            path = path[2:]
        return path, line

    def checked(self):
        value = (self.field("Checked|Comprobado|Verificado") or "").lower()
        known = [short for long, short in (("verified by running", "run"), ("verified by reading", "read"),
                                           ("unverified", "unverified"), ("trigger unconfirmed", "trigger unconfirmed")) if long in value]
        return ", ".join(known) or clean(value)[:30] or "-"


def is_open(status):
    """A finding is closed only by a status the validation defines; anything else stays open."""
    s = re.sub(r"[*_`]", "", status or "").strip().lower()
    if "not resolved" in s or "insist" in s or "partial" in s or "partly" in s:
        return True
    return not s.startswith(("resolved", "dismissal accepted", "postponed"))


class Section:
    def __init__(self, tag, start, lines):
        self.tag = tag
        self.start = start  # the index of its heading among the review's lines
        self.lines = lines
        self.text = "\n".join(lines)
        self.skipped = SKIPPED in self.text
        self.findings = []
        self.problems = []
        self.others = None
        self.verdict = None
        if not self.skipped:
            self.parse()

    def parse(self):
        inside = fenced(self.lines)
        heads = [(i, HEADING.match(l)) for i, l in enumerate(self.lines) if not inside[i] and HEADING.match(l)]
        top = next((i for i, m in heads if i > 0 and len(m.group(1)) == 3), len(self.lines))
        m = VERDICT.search("\n".join(self.lines[:top])) or VERDICT.search(self.text)
        self.verdict = m.group(1).lower() if m else None
        if self.verdict is None:
            self.problems.append("no verdict")
        for n, (i, m) in enumerate(heads):
            found = FINDING.match(self.lines[i])
            if found:
                level = len(found.group(1))
                end = next((j for j, later in heads[n + 1:] if len(later.group(1)) <= level), len(self.lines))
                self.findings.append(Finding(self.tag, len(self.findings) + 1, found.group(2), found.group(3), "\n".join(self.lines[i:end])))
            elif len(m.group(1)) == 4:
                self.problems.append(f'not a finding\'s heading: "{clean(m.group(2))[:80]}"')
        wheres = sum(1 for i, l in enumerate(self.lines) if not inside[i] and re.match(r"^\s*(?:[-*]\s+)?\*\*(?:Where|Dónde|Donde):?\*\*", l))
        if not self.findings and self.verdict != "pass":
            self.problems.append("no findings could be read")
        elif wheres > len(self.findings):
            self.problems.append(f"{wheres} findings with a place, {len(self.findings)} read")
        for n, (i, m) in enumerate(heads):
            if re.match(r"^Other reviewers.{0,2} findings", m.group(2)):
                end = heads[n + 1][0] if n + 1 < len(heads) else len(self.lines)
                self.others = table(self.lines[i + 1:end])


def cells(line):
    return [c.strip() for c in re.split(r"(?<!\\)\|", line.strip().strip("|"))]


def table(lines):
    """The rows of the "Other reviewers' findings" table, as (origin, finding, status)."""
    rows = [cells(l) for l in lines if l.lstrip().startswith("|")]
    out = []
    for n, row in enumerate(rows):
        if all(re.match(r"^:?-*:?$", c) for c in row) or (n == 0 and row[0].lower() in ("origin", "origen")):
            continue
        rest = row[2:]
        status = next((c for c in rest if re.match(r"^[*_`]*(not resolved|resolved|dismissal accepted|insist|postponed|new)\b", c.lower())), rest[0] if rest else "")
        out.append((row[0], row[1] if len(row) > 1 else "", status))
    return out


class Review:
    def __init__(self, path):
        self.path = path
        self.front, self.body = split_front(read(path))
        self.lines = self.body.split("\n")
        marks = []
        self.triage_at = None
        for i, line in enumerate(self.lines):
            if TRIAGE.match(line):
                self.triage_at = i
                marks.append((i, None))
            elif tag_of(line) and self.triage_at is None:
                marks.append((i, tag_of(line)))
        self.sections = []
        for n, (i, tag) in enumerate(marks):
            end = marks[n + 1][0] if n + 1 < len(marks) else len(self.lines)
            if tag:
                self.sections.append(Section(tag, i, self.lines[i:end]))

    def need_sections(self):
        if not self.sections:
            raise Usage(f"{self.path} has no role sections (a review from before 0.3.0?): read it whole")

    def section(self, tag):
        return next((s for s in self.sections if s.tag == tag), None)

    def findings(self):
        return [f for s in self.sections for f in s.findings]

    def round(self):
        value = front_value(self.front, "round")
        return int(value) if value.isdigit() else 1

    def validator(self):
        return VALIDATORS.get(front_value(self.front, "validator"))

    def save(self):
        write(self.path, "---\n" + "\n".join(self.front) + "\n---\n" + self.body)


def counts(findings):
    by = [(sum(1 for f in findings if f.severity == s), s) for s in SEVERITIES]
    detail = ", ".join(f"{n} {s}" for n, s in by if n)
    return f"{len(findings)} finding{'' if len(findings) == 1 else 's'}" + (f": {detail}" if detail else "")


def same_files(paths):
    """The path to show for each path: roles write the same file with or without its first folders, so a path that ends
    only one longer path stands for it. One that could be two files stays as it is."""
    out = {}
    for p in paths:
        longer = sorted((q for q in paths if q.endswith("/" + p)), key=len)
        chain = all(longer[-1].endswith("/" + q) for q in longer[:-1])
        out[p] = longer[-1] if longer and chain else p
    return out


def print_index(review, only_open=False):
    """Prints the index; returns the exit code (3 when something couldn't be parsed)."""
    review.need_sections()
    sections = review.sections
    later = only_open and review.round() > 1
    validator = review.section(review.validator() or "") if later else None
    if validator:
        sections = [validator]
    shown = [f for s in sections for f in s.findings if not only_open or is_open(f.status)]
    print(f"{review.path} · round {review.round()} · verdict {front_value(review.front, 'verdict') or 'none'} · "
          f"{'open: ' if only_open else ''}{counts(shown)}")
    problems = [(s.tag, p) for s in sections for p in s.problems]
    rows = []
    if later:
        if validator is None:
            problems.append(("validator", "its section isn't in the review"))
        elif validator.others is None:
            problems.append((validator.tag, 'no "Other reviewers\' findings" table'))
        else:
            rows = [r for r in validator.others if is_open(r[2])]
    tags = max(len(s.tag) for s in sections) + 1
    for s in sections:
        print(f"{s.tag:<{tags}} " + ("did not run" if s.skipped else f"{s.verdict or 'no verdict':<16} {counts(s.findings)}"))
    for tag, problem in problems:
        print(f"unparsed  {tag}: {problem}. Read that section whole.")
    where = same_files({f.file for f in shown if f.file})
    last = None
    width = max((len(f.id) for f in shown), default=0)
    for f in sorted(shown, key=lambda f: (f.file is None, where.get(f.file, ""), f.line, SEVERITIES.index(f.severity))):
        place = where.get(f.file, "(no file)")
        if place != last:
            print(f"\n{place}")
            last = place
        title = f.title if len(f.title) <= 200 else f.title[:199] + "…"
        print(f"  {f.line or '-':<5} {f.severity:<9} {f.id:<{width}} {len(f.text):>5}  {f.checked()}  {title}")
    if rows:
        print("\nOther reviewers' findings still open")
        for origin, finding, status in rows:
            print(f"  {origin:<9} {clean(status) or 'no status'}  {finding}")
    return 3 if problems else 0


def role_section(tag, text):
    """A role's output under its own heading, kept whole: what came before the heading goes after it, and any other
    role or triage heading in it goes down a level, so it can't pass for another section."""
    body = []
    found = False
    for line in text.strip("\n").split("\n"):
        if tag_of(line) == tag and not found:
            found = True
            continue
        body.append("#" + line if tag_of(line) or TRIAGE.match(line) else line)
    return heading_of(tag) + "\n\n" + "\n".join(body).strip("\n") + "\n"


def pairs(items, what):
    out = []
    for item in items or []:
        key, sep, value = item.partition("=")
        if not sep or not key or (what != "--set" and not value):
            raise Usage(f"{what} takes {'KEY=VALUE' if what == '--set' else 'TAG=…'}, not {item!r}")
        if what != "--set" and not TAG.match(key):
            raise Usage(f"unknown tag {key!r} (C, I, F:<group>, TI or TF:<group>)")
        out.append((key, value))
    return out


def output_of(path):
    text = read(path)
    if not text.strip():
        raise Usage(f"{path} is empty")
    return text


def set_conversation(front, files):
    """The validator's conversation, and the CLI and model that hold it, from its output's .meta.json."""
    meta = files.get(VALIDATORS.get(front_value(front, "validator")), "") + ".meta.json"
    if not os.path.isfile(meta):
        return
    try:
        run = json.loads(read(meta))
        chat, cli, model = (str(run.get(k) or "") for k in ("conversation_id", "cli", "model"))
    except (ValueError, AttributeError):
        return
    if chat or cli:
        set_front(front, "reviewer_chat", chat)
    if cli:
        set_front(front, "validator_run", f"{cli} {model}".strip())


def worst(verdicts):
    known = [VERDICTS.index(v) for v in verdicts if v]
    return VERDICTS[max(known)] if known else None


def assemble(args):
    files = pairs(args.section, "--section")
    skips = pairs(args.skip, "--skip")
    tags = [t for t, _ in files + skips]
    if not tags or len(set(tags)) != len(tags):
        raise Usage("give each role once, with --section or --skip")
    if os.path.exists(args.review) and not args.force and Review(args.review).triage_at is not None:
        raise Usage(f"{args.review} already has a triage: use --force to replace the whole review")
    front, rest = split_front(read(args.front))
    if not front:
        front = [l for l in rest.split("\n") if l.strip()]
    parts = {tag: role_section(tag, output_of(path)) for tag, path in files}
    for tag, reason in skips:
        parts[tag] = f"{heading_of(tag)}\n\n{SKIPPED}\n{clean(reason)}\n"
    verdict = worst(Section(t, 0, parts[t].split("\n")).verdict for t in parts)
    if verdict:
        set_front(front, "verdict", verdict)
    set_conversation(front, dict(files))
    body = "\n".join(parts[t] for t in sorted(parts, key=order))
    write(args.review, "---\n" + "\n".join(front) + f"\n---\n\n{args.title.strip()}\n\n{body}")
    return print_index(Review(args.review))


def show(args):
    review = Review(args.review)
    review.need_sections()
    by_id = {f.id: f.text for f in review.findings()}
    unknown = []
    for want in args.ids:
        section = review.section(want)
        text = by_id.get(want) or (section.text.strip("\n") if section else None)
        if text is None:
            unknown.append(want)
        else:
            print(f"[{want}]\n{text}\n")
    if unknown:
        raise Usage("not in the review: " + ", ".join(unknown))
    return 0


def triage(args):
    review = Review(args.review)
    if review.triage_at is None:
        raise Usage(f"{args.review} has no triage")
    print("---\n" + "\n".join(review.front) + "\n---\n")
    print("\n".join(review.lines[review.triage_at:]).rstrip("\n"))
    return 0


def check(args):
    review = Review(args.review)
    review.need_sections()
    if review.triage_at is None:
        raise Usage(f"{args.review} has no triage")
    rows = [l for l in review.lines[review.triage_at:] if l.lstrip().startswith("|")]
    cited = {i for row in rows for group in re.findall(r"\[([^\[\]]*)\]", row) for i in ID.findall(group)}
    findings = {f.id: f for f in review.findings()}
    missing = [f for i, f in findings.items() if i not in cited]
    unknown = sorted(cited - set(findings))
    for f in missing:
        print(f"no row    {f.id}  {f.severity}  {f.file or '(no file)'}:{f.line or '-'}  {f.title}")
    for i in unknown:
        print(f"no such finding  {i}")
    problems = [(s.tag, p) for s in review.sections for p in s.problems]
    for tag, problem in problems:
        print(f"unparsed  {tag}: {problem}. Read that section whole.")
    print(f"{len(findings)} findings, {len(missing)} without a row, {len(unknown)} ids that don't exist")
    return 1 if missing or unknown else 3 if problems else 0


def replace(args):
    review = Review(args.review)
    review.need_sections()
    if not TAG.match(args.tag) or review.section(args.tag) is None:
        raise Usage(f"{args.review} has no section {args.tag}")
    values = pairs(args.set, "--set")
    new = role_section(args.tag, output_of(args.file))
    old = review.section(args.tag)
    review.lines[old.start:old.start + len(old.lines)] = new.split("\n")
    if old.start + len(new.split("\n")) >= len(review.lines):
        review.lines = review.lines[:old.start] + new.rstrip("\n").split("\n") + [""]
    set_conversation(review.front, {args.tag: args.file})
    for key, value in values:
        set_front(review.front, key, clean(value))
    first = review.round() == 1
    replaced = Section(args.tag, 0, new.split("\n")).verdict
    verdict = worst([replaced] + [s.verdict for s in review.sections if s.tag != args.tag]) if first else replaced
    if verdict and "verdict" not in dict(values):
        set_front(review.front, "verdict", verdict)
    review.body = "\n".join(review.lines)
    review.save()
    return print_index(Review(args.review), only_open=not first)


def main(argv):
    ap = argparse.ArgumentParser(prog="review_md.py", description="Build review.md and read it in parts.")
    sub = ap.add_subparsers(dest="command", required=True)
    p = sub.add_parser("assemble")
    p.add_argument("review")
    p.add_argument("--front", required=True)
    p.add_argument("--title", required=True)
    p.add_argument("--section", action="append")
    p.add_argument("--skip", action="append")
    p.add_argument("--force", action="store_true")
    p.set_defaults(run=assemble)
    p = sub.add_parser("index")
    p.add_argument("review")
    p.add_argument("--open", action="store_true")
    p.set_defaults(run=lambda a: print_index(Review(a.review), a.open))
    p = sub.add_parser("show")
    p.add_argument("review")
    p.add_argument("ids", nargs="+")
    p.set_defaults(run=show)
    for name, run in (("triage", triage), ("check", check)):
        p = sub.add_parser(name)
        p.add_argument("review")
        p.set_defaults(run=run)
    p = sub.add_parser("replace")
    p.add_argument("review")
    p.add_argument("tag")
    p.add_argument("file")
    p.add_argument("--set", action="append")
    p.set_defaults(run=replace)
    args = ap.parse_args(argv)
    try:
        return args.run(args)
    except Usage as e:
        sys.stdout.flush()
        print(f"review_md: {e}", file=sys.stderr)
        return 2
    except OSError as e:
        print(f"review_md: {e}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8")
    sys.exit(main(sys.argv[1:]))
