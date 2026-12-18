#!/usr/bin/env python3
"""Say which of the memory's two indexes grew too much: NOW.md and decisions/README.md are read in every session.

Usage: memory_size.py [project dir]

Prints one line per file over its limit, "<file><TAB><what's over and what to do>", and nothing when both are short:
  - NOW.md: over 8 KB. It holds only what's active; each change's detail lives in its status file.
  - decisions/README.md: rows over 300 characters. It has one short sentence per ADR; the rest lives in the ADR.
It never writes. check.py uses the same functions for /specbaton:setup.

Exit codes: 0 checked, 1 no settings file (not set up), 2 invalid JSON.
"""
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from config import DEFAULTS, find_root  # noqa: E402

NOW_KB = 8
ROW_CHARS = 300


def kb(path):
    return os.path.getsize(path) / 1024 if os.path.isfile(path) else 0.0


def over(mem):
    """(file, detail) for each index over its limit."""
    out = []
    now = kb(os.path.join(mem, "NOW.md"))
    if now > NOW_KB:
        out.append(("NOW.md", f"{now:.1f} KB, over {NOW_KB} KB: keep only what's active"))
    try:
        with open(os.path.join(mem, "decisions", "README.md"), encoding="utf-8", errors="replace") as fh:
            rows = [l.rstrip("\n") for l in fh if re.match(r"^\|.*\d{4}", l)]
    except OSError:
        rows = []
    long = sorted((r for r in rows if len(r) > ROW_CHARS), key=len, reverse=True)
    if long:
        names = ", ".join(re.search(r"\d{4}", r).group(0) for r in long[:3])
        out.append(("decisions/README.md", f"{len(long)} of {len(rows)} rows over {ROW_CHARS} characters (the longest: {names}): one short sentence per ADR"))
    return out


def main(argv):
    root = find_root(argv[0] if argv else os.environ.get("CLAUDE_PROJECT_DIR") or os.getcwd())
    if root is None:
        return 1
    try:
        with open(os.path.join(root, ".claude", "specbaton.json"), encoding="utf-8") as fh:
            mem = str(json.load(fh).get("memory_dir", DEFAULTS["memory_dir"]))
    except (OSError, ValueError, AttributeError):
        print("specbaton: .claude/specbaton.json isn't valid JSON", file=sys.stderr)
        return 2
    for name, detail in over(os.path.normpath(os.path.join(root, mem))):
        print(f"{name}\t{detail}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
