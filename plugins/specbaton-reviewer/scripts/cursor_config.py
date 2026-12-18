#!/usr/bin/env python3
"""Prepare the settings folder the reviewer's Cursor runs with, and print its path.

Usage:
    cursor_config.py <workspace root>

Cursor reads its settings from $CURSOR_CONFIG_DIR/cli-config.json. The wrapper points it at a folder of its own,
~/.specbaton-runs/.cursor, whose settings are the user's own with these changes:
  - permissions.deny gains Write(**), Shell(*) and Mcp(*:*). Cursor checks its deny rules before any approval and in
    every mode, and "*" there matches any text, hidden files included. --mode=ask and --mode=plan aren't enough: plan
    mode may edit Markdown files, and ask mode was reported to write files (2026.12.15).
  - permissions.allow keeps only the Read(...) rules, and approvalMode is "allowlist".
The user's own settings are only read. The folder's chats/ is a link to the user's, so a conversation can be resumed,
and opened with the user's own cursor-agent; the user's choice not to move to Grok Build (grok-switch-opt-out.json) is
copied. The sign-in and the trusted folders don't depend on this folder.

A project's .cursor/cli.json replaces the lists of these settings instead of adding to them. When its permissions.deny
lacks one of the three rules, this prints a warning to stderr: only the wrapper's snapshot guards that run.

Exit codes: 0 ok, 1 the settings couldn't be written (the reviewer must not run without them), 2 wrong usage.
"""
import json
import os
import shutil
import sys
import tempfile

RULES = ["Write(**)", "Shell(*)", "Mcp(*:*)"]


def read_json(path):
    """A JSON object, or None when the file isn't there or isn't one."""
    try:
        with open(path, encoding="utf-8") as fh:
            value = json.load(fh)
    except (OSError, ValueError):
        return None
    return value if isinstance(value, dict) else None


def rules(config, name):
    """A permissions list of some settings, or None when they don't set it."""
    permissions = (config or {}).get("permissions")
    value = permissions.get(name) if isinstance(permissions, dict) else None
    return [r for r in value if isinstance(r, str)] if isinstance(value, list) else None


def user_folder():
    """Where Cursor reads the user's settings, as Cursor itself decides it."""
    own = (os.environ.get("CURSOR_CONFIG_DIR") or "").strip()
    xdg = (os.environ.get("XDG_CONFIG_HOME") or "").strip()
    return own or (os.path.join(xdg, "cursor") if xdg else os.path.join(os.path.expanduser("~"), ".cursor"))


def write(path, config):
    """Whole and at once: several reviewers start at the same time."""
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".cli-config-")  # mkstemp makes it private
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(config, fh, indent=2)
    os.replace(tmp, path)


def prepare(folder, user):
    os.makedirs(folder, mode=0o700, exist_ok=True)
    config = read_json(os.path.join(user, "cli-config.json")) or {"version": 1}
    deny = rules(config, "deny") or []
    allow = [r for r in rules(config, "allow") or [] if r.strip().startswith("Read")]
    config["permissions"] = {"allow": allow, "deny": deny + [r for r in RULES if r not in deny]}
    config["approvalMode"] = "allowlist"
    write(os.path.join(folder, "cli-config.json"), config)
    opt_out = os.path.join(user, "grok-switch-opt-out.json")
    if os.path.isfile(opt_out):
        shutil.copyfile(opt_out, os.path.join(folder, "grok-switch-opt-out.json"))
    chats, link = os.path.join(user, "chats"), os.path.join(folder, "chats")
    os.makedirs(chats, exist_ok=True)
    if os.path.islink(link) and os.readlink(link) != chats:
        os.unlink(link)
    if not os.path.lexists(link):
        try:
            os.symlink(chats, link)
        except FileExistsError:
            pass  # another reviewer made it first


def replaced_by(root):
    """The project file whose permissions.deny Cursor would use instead of ours, when it lacks one of our rules."""
    folders = [root]
    while not os.path.exists(os.path.join(folders[-1], ".git")):
        parent = os.path.dirname(folders[-1])
        if parent == folders[-1]:
            folders = [root]  # no repo: Cursor looks only in the folder it runs in
            break
        folders.append(parent)
    for folder in folders:  # the closest one wins
        path = os.path.join(folder, ".cursor", "cli.json")
        deny = rules(read_json(path), "deny")
        if deny is not None:
            return path if any(r not in deny for r in RULES) else None
    return None


def main(argv):
    if len(argv) != 1 or not os.path.isdir(argv[0]):
        print("usage: cursor_config.py <workspace root>", file=sys.stderr)
        return 2
    folder = os.path.join(os.path.expanduser("~"), ".specbaton-runs", ".cursor")
    user = user_folder()
    if os.path.realpath(user) == os.path.realpath(folder):
        user = os.path.join(os.path.expanduser("~"), ".cursor")
    try:
        prepare(folder, user)
    except OSError as e:
        print(f"Couldn't write the reviewer's read-only settings for Cursor: {e}", file=sys.stderr)
        return 1
    path = replaced_by(os.path.realpath(argv[0]))
    if path:
        print(f"Warning: {path} sets its own permissions.deny, which Cursor uses instead of the reviewer's: add "
              f"{', '.join(RULES)} there to keep Cursor from writing. Until then, a write is only detected.", file=sys.stderr)
    print(folder)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
