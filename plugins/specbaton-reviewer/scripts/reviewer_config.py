#!/usr/bin/env python3
"""Print the reviewer's resolved settings for a project.

Usage:
    reviewer_config.py [project dir]                 all settings, one KEY=value per line
    reviewer_config.py [project dir] --key KEY       one value, or nothing when unset
    reviewer_config.py [project dir] --role ROLE     a review role's resolved settings, four lines: cli=, bin=, model=,
                                                     effort= (ROLE: plan, file, integration or compliance; cli=off
                                                     when the role is off)
    reviewer_config.py [project dir] --role ROLE --cli CLI
                                                     the same, for a run of that role on another CLI: its bin, and no
                                                     model or effort, which belong to the role's own CLI
    reviewer_config.py [project dir] --check         what an existing reviewer setup lacks, for /specbaton-reviewer:setup
    reviewer_config.py [project dir] --custom-args MODEL RESUME_ID PROMPT_FILE
                                                     the custom adapter's command, NUL-separated

Settings live in the "reviewer" section of .claude/specbaton.json, written by /specbaton-reviewer:setup. The memory
layer's settings (memory_dir, status_path) come from the same file when the specbaton plugin set it up, and so does
implement_enabled (specbaton's delegated implementation, which the plan's summary offers when it's on). The project
root is the given dir (default: $CLAUDE_PROJECT_DIR, else the current dir) or the nearest folder above it that has
.claude/specbaton.json.

Roles. Each review role has its own CLI and model in "reviewer.roles" ({"file": {"cli": "cursor", "model": "…"}, …}). A
role that's missing, or whose cli is "off", is off. Settings without "roles" (written before 0.3.0) fall back: plan
uses cli and plan_model, integration and compliance use cli and review_model, and file is off. A role's bin comes from
"bins" (a map by CLI), else from the top-level bin when the role's cli is the top-level cli; its effort falls back to
the top-level effort.

pass_effort is the reasoning effort of the reviewer pass's subagents ("medium" by default, "" for the model's own):
they'd otherwise take the session's effort when they run on the session's model.

Besides the keys, it prints reviewer_set (false when there's no "reviewer" section: the reviewer isn't set up),
large_pr_files and large_pr_kb (from the "large_pr" map), roles_set, <role>_cli and
<role>_model for each role, change_dir_abs (the folder of a change's plan.md and reviews: change_dir, else OpenSpec's
change folder, else <memory_dir>/changes/{change} without OpenSpec) and plan_path_abs (plan_path, else
<change_dir_abs>/plan.md). {change} stays in both, for the caller to replace. From the "custom" map it prints
custom_output (text, json or jsonl), custom_text_field, custom_text_when (JSON), custom_id_field and custom_resume.

--check prints one line per item, "<state><TAB><item><TAB><detail>", then "summary<TAB><m> missing, <a> to ask", like
the memory plugin's check.py. States: ok (in place), ask (new since the setup ran: offer it, absent means the default)
and missing (part of the setup, not there). Items: roles, large_pr, group_kb, parallel, change_dir, plan_path, skill,
skill_scope (only when the skill exists: its passes table has a Scope column) and rules (the reviewer's block in the
rules file, found by its marker, its heading or, when it was translated, the two commands it names, with the line about
local documents). Without a "reviewer" section it
prints only "missing<TAB>reviewer". It never writes.

Exit codes: 0 found (or checked), 1 no settings file, 2 the file isn't valid JSON, a custom command is missing or the
role is unknown.
"""
import json
import os
import re
import sys

DEFAULTS = {
    "cli": "",
    "bin": "",
    "plan_model": "",
    "review_model": "",
    "pass_model": "sonnet",
    "pass_effort": "medium",
    "base": "origin/main",
    "skill": "",
    "exclude": ".obsidian",
    "effort": "",
    "cursor_mode": "ask",
    "runs_dir": "",
    "max_rounds": "3",
    "large_pr_files": "10",
    "large_pr_kb": "80",
    "group_kb": "30",
    "parallel": "4",
    "change_dir": "",
    "plan_path": "",
    "tested": "",
}

ROLES = ("plan", "file", "integration", "compliance")
NEW_KEYS = ("roles", "large_pr", "group_kb", "parallel", "change_dir", "plan_path")
RULES_MARKER = "<!-- specbaton:reviewer -->"
RULES_HEADING = "## Reviewer agent (specbaton-reviewer)"
RULES_NEW_LINE = "the reviewers read only local documents"


def find_root(start):
    d = os.path.abspath(start)
    while True:
        if os.path.isfile(os.path.join(d, ".claude", "specbaton.json")):
            return d
        parent = os.path.dirname(d)
        if parent == d:
            return None
        d = parent


def load(start):
    root = find_root(start)
    if root is None:
        return None, None
    with open(os.path.join(root, ".claude", "specbaton.json"), encoding="utf-8") as fh:
        return root, json.load(fh)


def resolve_role(rev, role, other=None):
    """A review role's cli, bin, model and effort; cli is "off" when the role is off. With other, the role runs on that
    CLI instead, without the model and effort of its own."""
    if "roles" in rev:
        spec = (rev.get("roles") or {}).get(role) or {}
        cli = str(spec.get("cli") or "off")
        model = str(spec.get("model") or "")
        effort = str(spec.get("effort") or rev.get("effort") or "")
    else:
        cli = str(rev.get("cli") or "") if role != "file" else ""
        model = str(rev.get("plan_model" if role == "plan" else "review_model") or "")
        effort = str(rev.get("effort") or "")
        cli = cli or "off"
    if other and other != cli:
        cli, model, effort = other, "", ""
    if cli == "off":
        return {"cli": "off", "bin": "", "model": "", "effort": ""}
    bins = rev.get("bins") or {}
    binary = bins.get(cli) or (rev.get("bin") if cli == rev.get("cli") else "") or ""
    return {"cli": cli, "bin": str(binary), "model": model, "effort": effort}


def rules_block(text):
    """The reviewer's block in a rules file (from its marker or heading to the next "## " heading), or None."""
    lines = text.splitlines()
    for i, line in enumerate(lines):
        if line.strip() in (RULES_MARKER, RULES_HEADING):
            block = [line]
            heading = line.startswith("## ")
            for later in lines[i + 1:]:
                if later.startswith("## ") and heading:
                    break
                heading = heading or later.startswith("## ")
                block.append(later)
            return "\n".join(block)
    for block in re.split(r"(?m)^(?=## )", text):  # translated, and without the marker
        if all(c in block for c in ("/specbaton-reviewer:plan", "/specbaton-reviewer:code")):
            return block
    return None


def has_documents_line(block):
    """The line about local documents. A translated one is told by the names it keeps."""
    return RULES_NEW_LINE in block or (RULES_HEADING not in block and bool(re.search(r"\bRFC\b", block) and re.search(r"\bPRD\b", block)))


def check(root, cfg):
    """What an existing reviewer setup lacks: a list of (state, item, detail)."""
    rev = cfg.get("reviewer")
    if not isinstance(rev, dict):
        return [("missing", "reviewer", "not set up")]
    out = []
    for k in NEW_KEYS:
        out.append(("ok", k, "") if k in rev else ("ask", k, "new in 0.3.0; absent means the default"))
    name = str(rev.get("skill") or "")
    skill = os.path.join(root, ".claude", "skills", name, "SKILL.md") if name else ""
    if skill and os.path.isfile(skill):
        out.append(("ok", "skill", f".claude/skills/{name}"))
        with open(skill, encoding="utf-8") as fh:
            has_scope = any(l.lstrip().startswith("|") and "Scope" in [c.strip() for c in l.strip().strip("|").split("|")] for l in fh)
        out.append(("ok", "skill_scope", "") if has_scope else ("ask", "skill_scope", "the passes table has no Scope column"))
    else:
        out.append(("missing", "skill", f".claude/skills/{name}/SKILL.md" if name else "no skill in the settings"))
    rules = str(cfg.get("rules_file") or "CLAUDE.md")
    path = rules if os.path.isabs(rules) else os.path.join(root, rules)
    text = ""
    if os.path.isfile(path):
        with open(path, encoding="utf-8") as fh:
            text = fh.read()
    block = rules_block(text)
    if block is None:
        out.append(("missing", "rules", f"no reviewer block in {rules}"))
    elif has_documents_line(block):
        out.append(("ok", "rules", rules))
    else:
        out.append(("ask", "rules", f"the block in {rules} lacks the line about local documents"))
    return out


def flat_values(root, cfg):
    """Every setting the script prints, as strings."""
    rev = cfg.get("reviewer") or {}
    values = dict(DEFAULTS)
    for k, v in rev.items():
        if k in ("exclude", "tested") and isinstance(v, list):
            values[k] = " ".join(str(x) for x in v)
        elif v is not None and not isinstance(v, (dict, list)):
            values[k] = v  # null means the default
    large = rev.get("large_pr") or {}
    for k in ("files", "kb"):
        if large.get(k) not in (None, ""):
            values["large_pr_" + k] = large[k]
    spec = rev.get("custom") or {}
    values["custom_output"] = spec.get("output", "text")
    values["custom_text_field"] = spec.get("text_field", "")
    values["custom_id_field"] = spec.get("id_field", "")
    values["custom_text_when"] = json.dumps(spec.get("text_when") or {}, separators=(",", ":"))
    values["custom_resume"] = "true" if spec.get("resume_args") else "false"
    values["root"] = root
    mem = str(cfg.get("memory_dir", "."))
    values["memory_dir_abs"] = mem if os.path.isabs(mem) else os.path.normpath(os.path.join(root, mem))
    values["memory_outside_root"] = "false" if (values["memory_dir_abs"] + os.sep).startswith(root + os.sep) or values["memory_dir_abs"] == root else "true"
    status = str(cfg.get("status_path", "openspec/changes/{change}/status.md"))
    values["status_path_abs"] = status if os.path.isabs(status) else os.path.join(root, status)
    values["openspec"] = "true" if cfg.get("openspec", True) else "false"
    impl = cfg.get("implement")
    values["implement_enabled"] = "true" if isinstance(impl, dict) and impl.get("enabled") else "false"
    values["roles_set"] = "true" if "roles" in rev else "false"
    values["reviewer_set"] = "true" if isinstance(cfg.get("reviewer"), dict) and cfg.get("reviewer") else "false"
    for role in ROLES:
        r = resolve_role(rev, role)
        values[role + "_cli"] = r["cli"]
        values[role + "_model"] = r["model"]
    change_dir = str(values["change_dir"] or "")
    if change_dir:
        values["change_dir_abs"] = change_dir if os.path.isabs(change_dir) else os.path.join(root, change_dir)
    elif values["openspec"] == "true":
        values["change_dir_abs"] = os.path.join(root, "openspec", "changes", "{change}")
    else:
        values["change_dir_abs"] = os.path.join(values["memory_dir_abs"], "changes", "{change}")
    plan = str(values["plan_path"] or "")
    if plan:
        values["plan_path_abs"] = plan if os.path.isabs(plan) else os.path.join(root, plan)
    else:
        values["plan_path_abs"] = os.path.join(values["change_dir_abs"], "plan.md")
    for k, v in list(values.items()):
        if isinstance(v, bool):
            values[k] = "true" if v else "false"
    return values


def main(argv):
    positional = []
    i = 0
    key = None
    role = None
    other = None
    do_check = False
    custom = None
    while i < len(argv):
        a = argv[i]
        if a == "--key":
            key = argv[i + 1] if i + 1 < len(argv) else ""
            i += 2
            continue
        if a == "--check":
            do_check = True
            i += 1
            continue
        if a == "--role":
            role = argv[i + 1] if i + 1 < len(argv) else ""
            i += 2
            continue
        if a == "--cli":
            other = argv[i + 1] if i + 1 < len(argv) else ""
            i += 2
            continue
        if a == "--custom-args":
            custom = argv[i + 1:i + 4]
            break
        positional.append(a)
        i += 1
    start = positional[0] if positional else os.environ.get("CLAUDE_PROJECT_DIR") or os.getcwd()
    try:
        root, cfg = load(start)
    except (OSError, ValueError):
        print("specbaton-reviewer: .claude/specbaton.json isn't valid JSON", file=sys.stderr)
        return 2
    if root is None:
        return 1
    rev = cfg.get("reviewer") or {}

    if do_check:
        rows = check(root, cfg)
        for state, item, detail in rows:
            print(f"{state}\t{item}\t{detail}".rstrip("\t"))
        missing = sum(1 for r in rows if r[0] == "missing")
        ask = sum(1 for r in rows if r[0] == "ask")
        print(f"summary\t{missing} missing, {ask} to ask")
        return 0

    if custom is not None:
        spec = rev.get("custom") or {}
        command = spec.get("command") or []
        if not command:
            print('specbaton-reviewer: "reviewer.custom.command" is missing in .claude/specbaton.json', file=sys.stderr)
            return 2
        model, resume_id, prompt_file = (custom + ["", "", ""])[:3]
        with open(prompt_file, encoding="utf-8") as fh:
            prompt = fh.read()
        args = list(command)
        if model:
            args += spec.get("model_args") or []
        if resume_id:
            args += spec.get("resume_args") or []
        values = {"{prompt}": prompt, "{model}": model, "{id}": resume_id, "{prompt_file}": prompt_file}
        out = []
        for a in args:
            for k, v in values.items():
                a = a.replace(k, v)
            out.append(a)
        sys.stdout.write("\0".join(out) + "\0")
        return 0

    if role is not None:
        if role not in ROLES:
            print(f"specbaton-reviewer: unknown role {role!r} (plan, file, integration or compliance)", file=sys.stderr)
            return 2
        for k, v in resolve_role(rev, role, other).items():
            print(f"{k}={v}")
        return 0

    values = flat_values(root, cfg)
    if key is not None:
        v = values.get(key, "")
        if str(v) != "":
            print(v)
        return 0
    for k in sorted(values):
        print(f"{k}={values[k]}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
