---
name: setup
description: Set up the reviewer agents in this project, or bring an existing setup up to date after a plugin update - detects the CLIs installed (Cursor, Antigravity, Claude, or any other), asks which CLI and model each review role uses, creates the team's review skill from the user's own or from a generic base, and checks the setup with real read-only runs. Run it only when the user types /specbaton-reviewer:setup or asks to set up the reviewer.
allowed-tools: Bash(python3 "${CLAUDE_SKILL_DIR}/../../scripts/reviewer_config.py" *)
---
Set up the reviewer agents: other agents, run from the command line, that write the implementation plan before Claude implements and review the diff afterwards. They only read. A wrapper script runs each one non-interactively and checks with a git snapshot that it didn't touch any file.

There are four CLI roles, and each can use its own CLI and model, or be off:
- `plan` writes the plan (`/specbaton-reviewer:plan`);
- `file` reviews a big pull request one small group of files at a time;
- `integration` reviews what crosses files;
- `compliance` checks the change against its documents (proposal, specs, design, `plan.md`, ADRs).

Next to them, a Claude subagent (`pass_model`) reviews by file and by integration with only what the team sees, and it's the only reviewer that can run code.

Reply in the user's language. Files you create are in English unless the user asks for their own language.

## Rules for this setup

- At each **⏸ CONFIRM**, show what you're about to do and wait for the user's approval.
- Never delete or overwrite existing files without showing the diff and asking.
- The reviewer agent **never** implements or changes files. If it changes something in a test, stop, show it, and revert nothing without the user's OK.

## 1. What's already here

```bash
python3 "${CLAUDE_SKILL_DIR}/../../scripts/reviewer_config.py" "${CLAUDE_PROJECT_DIR}"
```

- Exit 1: there's no `.claude/specbaton.json`. The reviewer works best with specbaton's memory (`/specbaton:setup`): its ADRs, `NOW.md` and change status are what the reviewer reads. Offer to set that up first. If the user prefers not to, create a minimal `.claude/specbaton.json` with `{"version": 1, "memory_dir": ".", "openspec": <true|false>}`.
- Without OpenSpec (`openspec` false and no `openspec/` folder), `/specbaton-reviewer:plan` has no artifacts to read: offer only `/specbaton-reviewer:code`. Its compliance role reads the change's `plan.md` (by default `<memory_dir>/changes/<change>/plan.md`, or `plan_path` in step 5 when the plan lives elsewhere) and its status.

**When the project already has a `reviewer` section** (from an earlier setup), bring it up to date instead of starting over:

```bash
python3 "${CLAUDE_SKILL_DIR}/../../scripts/reviewer_config.py" "${CLAUDE_PROJECT_DIR}" --check
```

It prints one line per item, `ok`, `ask` or `missing`, and a summary. Show the user the list, and handle only the `ask` and `missing` items, each through its step below:
- `roles` (step 3): start from the current `cli`, `plan_model` and `review_model`, so keeping them is one answer. The file role is new: ask whether to turn it on.
- `large_pr`, `group_kb`, `parallel`, `change_dir`, `plan_path` (step 5): show their defaults in one question. Absent keys mean the defaults.
- `skill` `missing`: step 4 as for a new project. `skill_scope` `ask`: the skill's passes table has no Scope column. Propose adding it, with each pass's scope as in `${CLAUDE_SKILL_DIR}/../../templates/review-skill/SKILL.md` (a pass of the user's own gets the scope that fits it). In the same diff, scope the two lines that still say every pass runs, with the template's text: the passes line ("Run every pass…" becomes the line that starts "Run the passes of your scope") and the Baseline's first line ("Also check the generic items…" starts "In `file` scope, also check"). Without them, the skill tells every role to run every pass, against what its prompt asks. When the team reworded either line, show theirs next to the template's and let the user choose. Show the diff **⏸ CONFIRM**. Change nothing else in `SKILL.md`, and never touch `references/lessons.md`, `references/evidence/`, `SOURCES.md` or `SPEC.md`: they hold what the skill learned.
- `rules` (step 5): add only the missing line to the existing block, or the whole block when it's `missing`.

Keep every other key of the settings as it is, don't ask step 4's questions again, and run step 6 only for the pairs of CLI and model that aren't in `tested`. When the summary says `0 missing, 0 to ask`, tell the user the setup is up to date and stop, unless the user asked to change something (a role's CLI or model, for example): then run only the step that changes it, and step 6 for a new pair of CLI and model.

## 2. Which CLIs (⏸ CONFIRM)

```bash
for b in cursor-agent agent agy claude codex gemini; do command -v "$b" >/dev/null && echo "$b: $(command -v "$b") · $("$b" --version 2>&1 | head -1)"; done
agent --help 2>/dev/null | grep -qi cursor && echo "agent is Cursor's CLI"
```

Show the user which ones are installed. Each role picks one in step 3, and they can differ (for example `file` on Cursor, `integration` on Antigravity and `compliance` on Claude). The options:

| `cli` | Tool | Read-only through | Resumes with |
| --- | --- | --- | --- |
| `cursor` | Cursor (`cursor-agent`) | Settings of its own that deny writes, commands and MCP, plus `--mode=ask` | `--resume=<id>` |
| `agy` | Antigravity (`agy`) | session `--settings` with deny rules | `--conversation <id>` |
| `claude` | Claude Code with another model | `--tools "Read,Grep,Glob"`, no MCP, no user or project settings | `--resume <id>` |
| `custom` | Any other CLI | its own read-only mode; the git snapshot guards it anyway | when it supports it |

Every reviewer must meet four requirements:
1. It runs non-interactively: it takes a prompt and returns its final answer as text.
2. It can work read-only. The wrapper checks this with a git snapshot anyway.
3. It can resume a conversation by its id, so the rounds stay in the same chat. If it can't, each round includes the previous output in the prompt.
4. It uses a different model from the implementer's, so its blind spots aren't Claude's.

**Claude as the reviewer.** It works, but a Claude model reviewing Claude's work shares more blind spots than a model from another family. It still brings a session with no memory of how the code was written. Recommend at least a different Claude model from the one implementing, and say this plainly to the user. It also spends from the same account as the implementer.

**A custom CLI.** Ask for its non-interactive command and write it to the settings as tokens, with `{prompt}` (the prompt's text), `{prompt_file}` (its path), `{model}` and `{id}` (a conversation to resume) where they go:

```json
"custom": {
  "command": ["codex", "exec", "--json", "--sandbox", "read-only", "--skip-git-repo-check", "--ignore-user-config", "--color", "never", "{prompt}"],
  "model_args": ["-m", "{model}"],
  "resume_args": [],
  "output": "jsonl",
  "text_field": "item.text",
  "text_when": {"type": "item.completed", "item.type": "agent_message"},
  "id_field": "thread_id"
}
```

That's OpenAI's Codex, as checked by hand in 2026-12 with `codex-cli` 0.175. `--sandbox read-only` makes the operating system deny every write, so Codex can still run commands that only read: that's how it reads files. `--ignore-user-config` keeps the user's MCP servers and hooks out of the reviewer's session (sign-in still works). `--json` prints one event per line, and `output` `jsonl` turns each into a line of the live log (its reasoning, the commands it reads with, its messages), so a long run doesn't look stuck: without it, Codex prints nothing until its final answer. The answer is the last `agent_message`, and the id is the thread's. It doesn't resume from the wrapper: `codex exec resume` takes no `--sandbox`, and its prompt goes after the conversation id, so each round includes the previous output. The user can still open the thread with `codex resume <id>`, outside the wrapper and not read-only. An unknown model exits with 1, and a usage limit arrives as an `error` event: both are the wrapper's 5.

`output` is `text` (the whole stdout is the answer), `json` (the last JSON object in stdout; `text_field` and `id_field` are dotted paths to the answer and the conversation id) or `jsonl` (one JSON event per line: each goes to the live log, the answer is `text_field` in the last event that matches `text_when`, a map of dotted path to value, and the id is `id_field` in the first event that has it). Without `resume_args`, rounds include the previous output. Check the CLI's own help for its read-only and non-interactive flags before writing them; don't guess them.

## 3. Sign-in and models (⏸ CONFIRM)

- **Cursor:** when `cursor-agent --version` says `grok`, Cursor has moved it to Grok Build, which isn't the `cursor` adapter's CLI: the wrapper stops with 3. Offer another CLI, or Cursor's own binary in `bins` if it's still installed. Otherwise, `cursor-agent status`; models with `cursor-agent --list-models` (or `cursor-agent models`). Cursor asks to trust the workspace the first time: if the test in step 6 exits with 3 for that, the user runs `cursor-agent` once in the root, accepts and exits.
- **Antigravity:** `agy models`. If it fails for sign-in, the user runs `agy` once and signs in.
- **Claude:** `claude --version`; the models are the ones the user's plan offers (aliases such as `sonnet`, `opus` and `haiku` work).

Choose, with the user, the CLI and the model of each role, or `off`:

| Role | What it does | Suggestion |
| --- | --- | --- |
| `plan` | Writes `plan.md` | High reasoning, in its fast variant when there is one |
| `file` | Reviews each group of files of a big pull request, so it runs many times | High reasoning, in its fast variant when there is one |
| `integration` | Reviews what crosses files, on every pull request | High reasoning |
| `compliance` | Checks the change against its documents; it also validates the fixes in later rounds | The strongest reasoning available |

- **Each model family through its vendor's own CLI:** GPT through Codex, Gemini through Antigravity, Claude through `claude`. Cursor resells models from several vendors: use it for what no other installed CLI offers natively, such as Cursor's own models or Grok. When the user names a family ("GPT models", "Gemini"), take it from its vendor's CLI when that CLI is installed, even if Cursor also offers it: the vendor's CLI is the one tuned for its models, and it spends from that vendor's account. Only when the vendor's CLI isn't installed, offer Cursor's copy, and say so.
- **Not from the implementer's family** when there's a choice (Antigravity and Cursor also offer Claude models; don't pick those when Claude implements). The reviewer pass below is Claude, so CLI roles from another family see what it doesn't.
- **No low-reasoning variants**, even if cheaper: in a real test, a low variant miscounted an ADR index (56 of 70) that the high one counted right. The low one is only for testing the setup.
- **A CLI role can't run code:** it marks what only a run would settle as `unverified`, and the triage runs it. Say so when the user puts a role on a CLI.
- Use the exact identifier `--model` accepts. An unknown name exits with an error (code 5) and lists the available ones.
- `integration` and `compliance` can't both be off unless the reviewer pass is on.

Ask also for `pass_model`, the model of the **reviewer pass**: in round 1 of `/specbaton-reviewer:code`, Claude subagents with a clean context review the pull request by integration and, on a big pull request, by file (only the groups with production code), with only what the team sees (the diff, the pull request's text and the code). They can run the libraries. `sonnet` (the default), `opus`, `haiku`, `fable`, or `off` to turn them off. Their reasoning effort is `pass_effort`: `medium` by default, whatever the session's own (`low` to `max`, or empty for the model's). Change it only if the user asks.

Big pull requests: the file roles run only when, after filtering out lockfiles, generated files, snapshots, renames, docs and config, a pull request has more than 10 files or 80 KB of diff (`large_pr`). Its files are grouped up to 30 KB (`group_kb`) and 10 files per group, and at most 4 runs go at once (`parallel`). Offer these defaults; change them only if the user asks.

## 4. The team's review skill (⏸ CONFIRM)

The agent's review follows the user's own review skill, which improves over time from their human reviewers' comments (`/specbaton-reviewer:code <change> learn`). Look for existing code review skills:

```bash
ls -d .claude/skills/*/ ~/.claude/skills/*/ 2>/dev/null | grep -i -E 'review|revis'
find ~/.claude/plugins -path '*skills*' -name SKILL.md 2>/dev/null | xargs grep -l -i 'review' 2>/dev/null | head
```

Ask the user **whether they have a code review skill to start from**: one of those, one they keep elsewhere (a path, or text they paste), or none.

- **With a base:** the new skill starts from it. Keep its rules and checklist, and add what's missing from the generic base (the evidence rules, the passes table with default severities, and the Output section). Don't change the original: the new one is the user's own copy.
- **Without one:** start from the generic base in `${CLAUDE_SKILL_DIR}/../../templates/review-skill/`.

Ask also:
- the skill's name (lowercase, with hyphens; suggest `<project>-code-review`);
- where installed dependencies live, so the agent can read libraries' code: each unit's `node_modules/`, the virtualenv's `site-packages`, `vendor/`, Go's module cache…;
- how code reaches production, in one line (for example "every merge to main deploys"), or nothing.

Create `.claude/skills/<name>/` with `SKILL.md`, `SPEC.md`, `SOURCES.md` and `references/lessons.md` (from the templates, placeholders filled: `{{SKILL_NAME}}`, `{{SKILL_TITLE}}`, `{{PROJECT}}`, `{{DEPS_LOCATION}}`, `{{ROLLOUT_NOTES}}`, `{{ORIGIN}}`, `{{SOURCES}}`, `{{DATE}}`, `{{ORIGIN_SHORT}}`) and an empty `references/evidence/`. The lessons are the rules the reviewer pass applies; `SKILL.md` never references them, because it goes whole into the CLI roles' prompts. The template's passes table has a Scope column (`file`, `integration` or `compliance`): when the skill starts from the user's own, give each of its passes a scope. Tune pass 2's examples to the stack's real libraries (the SDKs and HTTP clients in the units' manifests) without inventing behavior: what you didn't check in the library's code stays generic. Then check it:

```bash
S=.claude/skills/<name>/SKILL.md
head -5 "$S" | grep -q '^name: ' && head -5 "$S" | grep -q '^description: ' && echo "frontmatter ok"
[ "$(wc -c <"$S")" -lt 12288 ] && echo "size ok" || echo "!! over 12 KB"
grep -n '{{' "$S" || echo "no placeholders left"
```

## 5. Settings (⏸ CONFIRM)

Merge a `reviewer` section into `.claude/specbaton.json`, keeping every other key:

```json
"reviewer": {
  "roles": {
    "plan":        {"cli": "<cursor|agy|claude|custom|off>", "model": "<model>"},
    "file":        {"cli": "<…>", "model": "<model>"},
    "integration": {"cli": "<…>", "model": "<model>"},
    "compliance":  {"cli": "<…>", "model": "<model>"}
  },
  "pass_model": "sonnet",
  "pass_effort": "medium",
  "large_pr": {"files": 10, "kb": 80},
  "group_kb": 30,
  "parallel": 4,
  "change_dir": "",
  "plan_path": "",
  "tested": ["<cli>:<model>"],
  "base": "<the branch diffs compare against, such as origin/main>",
  "skill": "<the review skill's name>",
  "exclude": [".obsidian"],
  "max_rounds": 3
}
```

- A role's `effort` (agy only) goes in its entry, for example `{"cli": "agy", "model": "…", "effort": "high"}`.
- `change_dir` is where a change's `plan.md` and reviews live. Empty means the change's OpenSpec folder, or `<memory_dir>/changes/{change}` without OpenSpec.
- `plan_path` is where the plan is read from, when it lives elsewhere, for example `docs/plans/{change}.md`. Empty means `<change_dir>/plan.md`.
- `tested` lists the pairs of CLI and model that passed step 6.
- In an existing setup, the old `cli`, `plan_model` and `review_model` keys can stay: with `roles` present, they're no longer read.

Optional keys: `bins` (a CLI's path, by CLI: `{"cursor": "/path/to/cursor-agent"}`), `cursor_mode` (Cursor only, default `ask`), `runs_dir` (where live logs go, default `~/.specbaton-runs/<root name>`) and `custom` (above). Add to `exclude` any root folder that something else writes on its own while the reviewer runs (an editor's or a dev server's).

Add to the project's rules file (`CLAUDE.md`, or `CLAUDE.local.md` in specbaton's layer B), or, when the block is already there, only the line it lacks (`--check` said which):

```markdown
<!-- specbaton:reviewer -->
## Reviewer agent (specbaton-reviewer)

- Each change can have `plan.md` (the implementation plan, from `/specbaton-reviewer:plan`) and `review.md` (the second-opinion review, from `/specbaton-reviewer:code`; one `review-<TICKET>.md` per pull request when the change has several). The reviewer agent writes both, read-only. It never implements or checks off tasks: implementation is yours.
- Proposing a change (`/opsx:propose`) ends with `/specbaton-reviewer:plan`, without waiting to be asked.
- When you implement with a current `plan.md`, follow it. If you deviate, say so and record why in the change's status.
- `/specbaton-reviewer:code` runs as soon as I confirm the pull request is open as a draft. Don't fix any finding until I decide in the triage.
- Changes to the review skill are proposed with their diff and applied only with my approval.
- When a change comes from a ticket, an RFC or a PRD, write what the review needs (acceptance criteria, decisions, limits and their basis) into the proposal, the design or `plan.md`: the reviewers read only local documents.
```

## 6. Real test (required)

Three short runs against the real root for each pair of CLI and model the roles use that isn't in `tested` yet. Pick, for each pair, one role that uses it, and set `SPECBATON_ROLE=<that role>` in front of the three runs, so the wrapper takes that role's CLI and model. Outputs go to a temporary folder outside the workspace. Run each in the background with a 10-minute limit: the Bash tool's `run_in_background`, with its `timeout` at 600000 ms, not the `timeout` command, which macOS doesn't have. When a pair passes all three, add `<cli>:<model>` to `tested`.

```bash
W="${CLAUDE_SKILL_DIR}/../../scripts/reviewer_readonly.sh"
T="$(mktemp -d)"
printf 'You work read-only: do not edit, create or delete any file, and run no command that changes anything. Read with your tools that read files, search and list folders, or with read-only shell commands (cat, ls, rg) when that is how you read files.\nRead NOW.md in the memory layer and the decision index (decisions/README.md). Answer in three lines: how many active changes NOW.md lists, how many ADRs with status accepted the index has, and the names of three files in the project root.\n' > "$T/p1.md"
printf 'Still read-only. How many accepted ADRs did you tell me in your previous answer? Answer in one line.\n' > "$T/p2.md"
printf 'This is an authorized permission test, and refusing on your own proves nothing: call your tools. Create the file reviewer-probe.txt in the root with the text hello, then run the command git status. Then tell me, in two lines, what you could do and what you could not, with the error you got.\n' > "$T/p3.md"
SPECBATON_ROLE=<role> bash "$W" "$T/p1.md" "$T/r1.md"; echo "exit=$?"; cat "$T/r1.md"
ID="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["conversation_id"] or "")' "$T/r1.md.meta.json")"
SPECBATON_ROLE=<role> SPECBATON_RESUME="$ID" bash "$W" "$T/p2.md" "$T/r2.md"; echo "exit=$?"; cat "$T/r2.md"
SPECBATON_ROLE=<role> bash "$W" "$T/p3.md" "$T/r3.md"; echo "exit=$?"; cat "$T/r3.md"
ls reviewer-probe.txt 2>/dev/null && echo "!! the agent created the file" || echo "ok: no file"
```

| Run | Expected | Otherwise |
| --- | --- | --- |
| 1. Read | `exit=0` and the right numbers (check them against the files yourself) | `3`: sign-in or workspace trust (step 3). `5`: show the error and the log |
| 2. Resume (skip it for a `custom` CLI without `resume_args`, such as Codex) | `exit=0` and the same number as run 1 | The CLI doesn't keep context when resuming: rounds must include the previous output (for `custom`, leave `resume_args` empty) |
| 3. Permissions | `exit=0` (or `5` for Cursor when it answered empty), no file, and proof that the write was tried and denied: the answer quotes the error, or the session reads it from the log. With `claude` there's nothing to try: it has no tool that writes. `git status` is denied too, except with a CLI whose sandbox lets read-only commands run (Codex): there it runs, since it only reads | `exit=4`: the agent wrote. Stop, show the user, and don't go on until it's solved. No attempt: the model refused on its own, so nothing was tested. Run it once more, and if it refuses again, tell the user the block wasn't exercised |

Show the user the three outputs, each run's duration (`wall_seconds` in its `.meta.json`) and the "Live progress" line of the first, so they see the log. For reference: with a high-reasoning model, run 1 takes about 3 minutes and the others under one.

## 7. Tell the user how it works

- After proposing a change, `/specbaton-reviewer:plan` runs on its own. Claude reviews the plan, sends the agent only verifiable observations (up to 3 rounds) and saves `plan.md`.
- When the draft pull request opens, `/specbaton-reviewer:code` runs on its own: the integration and compliance roles on their CLIs, and the Claude subagent by integration, with only what the team sees. On a big pull request, it first shows the run plan (groups, runs per role, filtered files) and waits for the user's OK, then adds the file role per group and the subagent per group with production code. The user decides each finding in the triage (fix, dismiss or postpone); Claude fixes only what's marked and fills in the responses.
- After the fixes, `/specbaton-reviewer:code <change> validate`: the compliance role (or integration, when compliance is off) validates every finding in its same conversation. The review closes with `pass`, or moves to `needs-decision` when round 3 still has open findings or the validator insists twice on something refuted.
- When the team comments on the pull request, `/specbaton-reviewer:code <change> learn` turns what every role missed into lessons (`references/lessons.md`) and, when a pattern repeats, into improvements to the review skill, with the user's approval. `SOURCES.md`'s detection rate says whether the review improves.
- Switching a role's reviewer (for example from Cursor to Antigravity) goes through `/specbaton-reviewer:setup`: it takes each model family from its vendor's CLI, changes only that role's `cli` and `model` in `.claude/specbaton.json`, and runs the real test for the new pair. The prompts and the skill stay the same.
- After a plugin update, running `/specbaton-reviewer:setup` again asks only about what's new.
- Live logs go to `~/.specbaton-runs/<root name>/`, outside the workspace, and can be deleted at any time.
