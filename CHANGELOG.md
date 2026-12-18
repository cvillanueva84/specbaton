# Changelog

## Reviewer 0.4.2 and memory 0.6.1 · 2026-12-18

The memory files stop loading in every turn, and what the first real review with 0.4.0 showed.

Memory 0.6.1:

- **The rules file no longer imports `NOW.md` and `decisions/README.md`.** The setup used to add `@NOW.md` and `@decisions/README.md` to `CLAUDE.md`. Claude Code reads an imported file whole in every turn of every session, and in general-purpose subagents too. Running `/specbaton:setup` again proposes taking them out.
- **Short indexes.** `NOW.md` holds only what's active, one line per epic and change, and an ADR's row is one short sentence. `memory_size.py` says when `NOW.md` passes 8 KB or a row passes 300 characters: the handoff and the setup then propose a shorter version, listing the details that aren't in an ADR or a status file yet, and change nothing without the user's OK.
- **The index is searched, not read whole,** by `/specbaton:resume-work`, `/specbaton:implement` and the rules template, and by the plan and compliance reviewers.
- After a compaction, the hook prints up to 8,000 characters of `NOW.md`.

Reviewer 0.4.2:

- **The clean session is offered right after the triage**, before any fix, draft or reply. In the real review it came only at the end.
- **A role that runs out of quota.** The session asks, before building `review.md`, whether to run it on another CLI or go on without it. `SPECBATON_CLI` with `SPECBATON_ROLE` no longer takes the binary, model and effort of the role's own CLI.
- **A role that comes late.** In round 1, `review_md.py replace` keeps the worst verdict of all the roles and records the validator's conversation. In 0.4.0 it took the late role's verdict and lost the conversation.
- **Validation goes where round 1 ran.** `validator_run` in `review.md` records the CLI and model that hold the conversation (each run's `.meta.json` has them), even when the settings now say another.
- **Fewer groups.** Small files of different folders go together, up to `group_kb` and 10 files. Before, only files of the same folder did. On merged pull requests of a real project, 11 files and 43 KB went from 6 groups to 2, and 28 files and 114 KB from 12 to 5. Every file is still reviewed.
- **Fewer turns.** The code skill asks for reads to go together, and its learning step moved to `references/learn.md`, read only when it runs.
- **The setup.** `--check` finds a rules block written in another language, by the two commands it names, instead of reporting it missing. The permission test needs proof that the write was tried: a model that refuses on its own proves nothing.

Why: in a project with over 120 ADRs, each session started with 156,000 tokens, 85,000 of them from those two files. Over the 186 turns of its first review with 0.4.0, that was about 16 of the 59 million tokens read again. It also broke a rule of the reviewer: the reviewer pass must not see the author's decisions, and its subagents got them through `CLAUDE.md`. In that review, 14 files and 38 KB became 6 groups and 14 runs for 13 findings, and compliance ran out of quota halfway.

Ruled out: importing a shortened copy of the index, which would be one more file to keep in step; cutting the indexes without asking, since some details may live nowhere else; a higher `large_pr` threshold, which would leave more pull requests without a review by file; and an agent of the plugin's own for the reviewer pass, with Claude Code's `omitClaudeMd` (maybe later: it would also leave out the team's rules, and the documentation doesn't say whether plugins can use it).

Not checked: a real review from start to end with this version, and whether wider groups make a reviewer miss more.

## Reviewer 0.4.1 · 2026-12-18

Cursor's reviewer can't write files anymore.

- **The `cursor` adapter denies every write, command and MCP tool.** `cursor_config.py` writes settings of the reviewer's own in `~/.specbaton-runs/.cursor`: the user's, with `Write(**)`, `Shell(*)` and `Mcp(*:*)` added to `permissions.deny`, and only the `Read(...)` rules left in `permissions.allow`. The wrapper runs Cursor with them through `CURSOR_CONFIG_DIR`. The user's `~/.cursor` settings are only read. Conversations stay in the user's `chats/`, so the ones already open can still be resumed.
- **A warning when a project's `.cursor/cli.json` has its own `permissions.deny`.** Cursor uses that list instead of the reviewer's, so without the three rules only the snapshot guards the run.
- **A `cursor-agent` that became Grok Build stops with exit code 3** and says so. Cursor makes that move on its own, in the background, and the wrapper used to pass Grok the flags of Cursor's CLI.

Why: in a setup's real test, Cursor 2026.12.15 wrote files in ask mode. Checked by hand in a throwaway repo: with `--mode=ask` alone and a prompt that asked for it, it created two files (one in a hidden folder) and edited a third, and refused only the shell command. Plan mode isn't a way out: that version only refuses to edit files that aren't Markdown. With the new settings, the same prompt got the four steps refused ("Blocked by permissions configuration") and nothing changed. The snapshot always caught such a write, but only after it was made.

Ruled out: plan mode; writing the rules into the user's `~/.cursor` or the project's `.cursor/cli.json`, which would also bind the user's own Cursor; a new folder per run, which would lose the conversations to resume; and an adapter for Grok Build, which needs its own check by hand (maybe later: its documentation describes a read-only sandbox).

## Reviewer 0.4.0 and memory 0.6.0 · 2026-12-18

The session that coordinates a review reads less, for fewer turns.

- **`review_md.py`.** The session no longer opens every role's output. `assemble` builds `review.md` from them (the sections in order, the worst verdict, the validator's conversation) and prints an index: one line per finding, by file and line, with its severity, id (`C#1`, `F:g01#2`), size, how it was checked and title. The same file written with or without its first folders goes together. `show` prints whole findings, `triage` the frontmatter and the triage alone, `replace` swaps the validator's section after a validation round, and `index --open` lists what isn't closed.
- **One finding per root cause.** The triage opens the fullest finding of each cause with a High or a Medium, and another only when it says something else. Each row ends with the ids it covers, and `check` fails when a finding has no row or an id doesn't exist.
- **Nothing is hidden.** A heading that isn't a finding's, a missing verdict, a failing role with no findings read, or a validation without the other reviewers' table comes as `unparsed`, with exit code 3, and the session reads that section whole. A `Status` the script doesn't know counts as open. `assemble` refuses to overwrite a review that has a triage.
- **What the session reads.** The code skill says it: logs only for a failed run, diffs by `--stat` and then by file, code by function, `gh` by field, and the settings in one call instead of four.
- **The reviewer pass writes its review to a file** (`{{OUTPUT_PATH}}`, in its scratch folder) and answers in two lines. Its whole review used to come back into the session's context.
- **A clean session per phase.** `/specbaton-reviewer:code` offers it in one line when the triage is decided, when the fixes are committed, when the review closes, and before another pull request in the same session. `/specbaton:implement` offers it at its end. On yes, the handoff writes the exact next step. `/specbaton:resume-work` reads only `NOW.md` and the status when that step is a review's.
- **Explicit effort.** `reviewer.pass_effort` (new) and `implement.effort` default to `medium`. An empty value still means the model's own, so settings written before don't change.
- The code skill stays within 0.3.0's size, since every turn reads it again (the test checks it).

Why: reviews got expensive with 0.3.0's roles. In 12 real sessions of one project (December 2026), the session read 197 million tokens again from the cache, against 34 million for all its subagents, with a context of about 200,000 tokens per turn. Diffs, the roles' outputs, `gh` and code filled it; the CLIs already printed little. The costliest session (68 million) chained two reviews, their validations and an archive.

Ruled out:
- returning only pass or fail from the reviewers: the triage needs each finding's evidence;
- `effort` in the code skill's frontmatter: Claude Code applies it only until the end of the turn, and the triage comes in a later one, when the reviewers in the background finish. Subagents without an effort of their own would take it too;
- the triage on a cheaper subagent: it's where the session's model counts most;
- cutting the session without asking, which interrupts small pull requests;
- a hook that measures the context, which would depend on the transcripts' internal format;
- shorter test output in `/specbaton:implement`: tests were 2% of what those sessions read, and chained commands would break the permissions of unattended runs.

Checked on copies of nine real reviews: the index has their 781 findings, none unparsed, at about 8% of the reviews' size. The savings are simulated, not measured: reading the index and one finding per cause comes to 44% of the roles' outputs, and cutting six of those sessions at the end of each phase would have saved a third of what they read again (51% of the costliest, 14% to 22% of the others). Not checked: a real review from start to end with this version.

## Reviewer 0.3.0 and memory 0.5.2 · 2026-12-11

`/specbaton-reviewer:code` splits the review into independent roles, each on the CLI and model chosen for it, and reviews big pull requests one group of files at a time.

- **Review roles.** `integration` (what crosses files), `compliance` (the change against its documents) and, on big pull requests, `file` (one run per group of files), each on its own CLI and model through `reviewer.roles`. Next to them, the reviewer pass (the Claude subagent) runs by integration and, on big pull requests, once per group with production code. The file and integration roles never read the author's reasoning (`openspec/`, the memory, `plan.md`, ADRs or reviews); only compliance reads the change's documents. The plan reviewer has its own role too.
- **Local documents only.** No reviewer reads a tracker. When a tracker is connected, the session compares the ticket, its story and the RFC or PRD with the change's documents before round 1, and proposes writing what's missing into the proposal, the design or `plan.md`. The reviewer pass no longer gets the ticket or the RFC: acceptance criteria are compliance's job.
- **Big pull requests.** `review_groups.py` filters out lockfiles, generated files, snapshots, binaries, renames, deletions, docs and config, pairs each file with its tests, and merges small units of the same folder up to `group_kb` (30 KB), never across repos. A pull request is big with more than 10 files or 80 KB after the filter (`large_pr`). The session shows the run plan and waits for the user's OK before launching. `run_reviews.py` runs the CLI roles with at most `parallel` (4) at once and 25 minutes per run, killing a run's whole process group when it runs out of time; the session then checks the workspace itself, since that run never reached its own read-only check. The whitespace filter compares lines in order, and only trailing whitespace where indentation is syntax (Python, YAML, Makefiles…). Tests pair with dotted sources (`pay.service.ts` and `pay.service.spec.ts`).
- **One finding format** for every role (severity, where, what happens, evidence, how it was checked, suggested fix), one triage row per root cause with the roles that raised it (`F+TI`), and the review's verdict is the worst of the roles'. One validator, compliance (or integration when it's off), validates every finding in later rounds.
- **No coverage lost.** When the file role doesn't run (a small pull request, or it's off, as in settings from before 0.3.0), the integration role also runs the file passes; when the reviewer pass by file doesn't run, the one by integration takes them. The two sides are independent, so a project that hasn't run the setup again keeps its CLI's file-level review.
- **The review skill template** gains a Scope column (`file`, `integration`, `compliance`) in its passes table.
- **Without OpenSpec.** `change_dir` (the folder of a change's `plan.md` and reviews, by default `<memory_dir>/changes/{change}` without OpenSpec) and `plan_path` (a plan written elsewhere). `/specbaton:resume-work` looks for reviews there, and `/specbaton:implement` and handoff find the plan at `plan_path` (memory 0.5.2). `/specbaton-reviewer:plan` still needs OpenSpec.
- **Running the setup again** in a project set up with 0.2.x asks only about what's new: `reviewer_config.py --check` lists each item as `ok`, `ask` or `missing`. The team skill is never recreated: its only change is the Scope column, shown as a diff, and `lessons.md`, `evidence/`, `SOURCES.md` and `SPEC.md` are left alone. The rules block gains a `<!-- specbaton:reviewer -->` marker and one line, without duplicating it. The real test runs only for CLI and model pairs not yet in `tested`. Without running it again, old settings keep working: integration and compliance use `cli` and `review_model`, and the file role stays off. A review opened before 0.3.0 is validated on the CLI and model its `generated_by` records, whatever the settings say now. A project with no `reviewer` section is caught before anything runs (`reviewer_set`).
- **Codex, checked by hand** with `codex-cli` 0.175 as the `custom` CLI: `codex exec --json --sandbox read-only --skip-git-repo-check --ignore-user-config --color never <prompt> -m <model>`, read as `output` `jsonl`, no resume (`codex exec resume` takes no `--sandbox`). Its sandbox denies writes but lets it run read-only commands, which is how it reads files, so the CLI roles' prompts and the setup's read test forbid only commands that change something, as 0.2.x's review prompt did; a first draft of 0.3.0 forbade every command, and Codex read nothing.
- **Each model family through its vendor's CLI.** The setup takes GPT from Codex, Gemini from Antigravity and Claude from `claude`, and keeps Cursor for what no other installed CLI offers natively (its own models, or Grok); it offers Cursor's copy of a family only when the vendor's CLI isn't installed. In the check by hand, asking for GPT models gave Cursor's. Running the setup again also changes a role when the user asks, even when nothing is new.
- The wrapper takes `SPECBATON_ROLE` to pick a role's CLI, binary, model and effort; `reviewer_config.py --role` prints them. Settings write a CLI's path in `bins` (by CLI) and agy's effort per role; the old `bin` and `effort` still work.
- **The diff each role gets.** `change_diff.sh --exclude <path>` leaves a path, a folder or a glob out of the commits, the uncommitted changes and the new files alike. Compliance gets the full diff without the reviews; the other roles get the team's diff, which also leaves out `openspec/`, `plan.md`, the change's status and, when the memory lives in the root, `NOW.md`, `decisions/` and the pull request drafts. Why: in the check by hand, the second validation round's diff was 99.8 KB, 68 KB of it `review.md` itself, and a change that commits its documents on its branch would hand them, inside the diff, to the roles that mustn't read them. Ruled out: filtering in `review_groups.py` (the validation doesn't run it), and telling the roles to skip those sections (they'd still read them).
- **Codex's progress in the live log.** A `custom` CLI can print JSON Lines (`output` `jsonl`): each event becomes a readable line of the live log, the answer is `text_field` in the last event that matches `text_when`, and the id is `id_field` in the first event that has it. The setup's Codex command adds `--json` and reads the last `agent_message`; its thread id goes to the meta, so the user can open it with `codex resume <id>`. Why: in the check by hand, Codex on effort max ran 9 minutes with a log that said only "start", and the session had to improvise a monitor on Codex's own session file. Ruled out: a `codex` adapter of its own (it would touch the wrapper, the setup, `reviewer_config.py` and the README for what one output mode solves; maybe later), and reading `~/.codex/sessions` (an internal format, outside the run).
- **Smaller fixes from the check by hand.**
  - The setup: the real test's 10-minute limit is the Bash tool's (a session used the `timeout` command, which macOS doesn't have); the Scope migration also scopes the skill's "Run every pass" line and the Baseline, which otherwise told every role to run every pass; switching a role goes through the setup.
  - The triage: a defect no role raised, found while tracing, gets its own row with origin `Claude`, and learning counts it as missed by the roles (a session folded one into a roles' row). The whole `review.md` is in the user's language, like the roles' outputs. Responses and the change's status name files and changes, never the commit's state, which went stale twice and cost a finding; the session proposes the fixes' commit before validating. After `needs-decision`, the user's decisions go into the triage, and the review can close.
  - Opening a `custom` CLI's conversation: its own resume command (Codex: `codex resume <id>`), and a warning that it isn't read-only outside the wrapper.
  - The file and integration prompts keep the author's reasoning out of searches and listings too: the integration subagent saw the ADRs' names through `git ls-files`.
  - Two runs with the same output name that start in the same second no longer share a live log (its name carries the PID), and the meta records each run's wall-clock time (`wall_seconds`): agy reports the whole conversation's when it resumes.
- Builder's calls: the batch runner is python3 rather than bash (bash 3.2 on macOS has no `wait -n`, and a timeout must kill the CLI's process group); deletions are filtered out of the per-file pass (nothing local to review; integration still sees them); the code skill's optional `[model]` argument is gone (one model for five roles was ambiguous).

Why: the Claude Certified Architect (Foundations) guide recommends three practices for code review that the reviewer didn't follow. An independent instance that doesn't share the author's reasoning reviews better than one that does. One pass over many files dilutes attention, so big reviews split into focused passes per file plus a pass for what crosses files. And compliance is its own review, against local documents. Users also wanted to choose the CLI and model of each reviewer, for example Sonnet through `claude`, Gemini through `agy` and another model through `cursor`, and to keep the cost proportional to the pull request: small ones stay at three runs.

Ruled out: a cascade, where the per-file pass reviews only what integration and compliance flagged (the diluted pass would decide where to look closely, and it serializes the run); one call per file without grouping (a 30-file pull request would be 60 runs); two checklists, one for CLIs and one for the subagent (every lesson would have to go into both, and the detection rate would lose its meaning); reviewers that fetch Jira, the RFC or the PRD themselves (credentials and MCP access for external CLIs, outside the read-only guarantee); letting CLI roles run commands (the adapters' deny rules are the guarantee); subagents running the repo's test suite (caches and reports in the workspace would be blamed on a concurrent CLI; maybe later, in a separate worktree); resuming every conversation in validation, or two validators (more runs per round, when one conversation already validated both passes); a fixed plan path in the memory, and generating the plan without OpenSpec (later).

Checked by hand on 2026-12-11, on two throwaway projects. Moving compliance to Codex through the setup, with its real test. A big pull request with seven planted bugs, reviewed by file on Cursor (Grok), integration on Antigravity (Gemini), compliance on Codex (GPT, effort max) and the reviewer pass on Sonnet: eight runs, and every planted bug caught by a role. Three validation rounds on Codex without resume, ending in `needs-decision` at `max_rounds`. Running the setup again on 0.2.1 settings: only the eight new items, the Scope column and one rules line, with `lessons.md` and `evidence/` untouched, and two agy pairs tested. Not checked: learning (it needs a pull request with human comments), and Codex's `--json` item events. The account hit its usage limit, so only the start and error events were checked against `codex-cli` 0.175; the items follow Codex's documentation.

## 0.5.1 · 2026-11-15

The six minor findings left from 0.5.0's review.

- `tasks.py` checks a range whole before using it, so a malformed piece (`--range 1,x`) is an error even when no task reaches it.
- A `## ` heading without a number gets the id `H<position>` (`H0` for tasks before any heading), so it never takes another group's number (`## Prep` before `## 1. Setup` gave both `1`). No range includes its tasks without a number.
- `snapshot.sh` prints the branch as a third field, so the skill notices a branch switched at the same commit. When git fails, its own message follows specbaton's, and the skill stops and shows it.
- `null` values in `"implement"` fall back to their defaults instead of printing `None`. A `max_retries` of 0 stays 0.
- Wording: the README and the setup say that a unit that still fails after `max_retries` rounds is fixed by the session, which goes on; it doesn't stop the run.

## Reviewer 0.2.1 and memory 0.5.0 · 2026-11-15

Delegated implementation: a change's tasks go to a subagent on a cheaper model, and the session checks each unit.

Why: implementation (reading files, editing, running tests again and again) is where most of a change's tokens go. With the session on the costliest model, it's also what spends the usage limits fastest, while the thinking work (exploring, proposing, checking the plan and the code, fixing the reviewer's findings) is where that model earns its cost. Ruled out: building it into specbaton-reviewer (users without the reviewer would lose it, and that plugin's agent only reads), and an agent file the setup writes into each project (the copy drifts as the plugin improves, and updating it would risk the user's own edits).

- **`/specbaton:implement [change] [mode] [model] [range]`.** It splits `tasks.md` into units (`scripts/tasks.py`): by `task`, by `group` (each `## ` section, the default) or the whole `change`. It reads the tasks with OpenSpec's own checkbox grammar, so both count the same, and the skill stops when OpenSpec's `progress` disagrees. Each unit goes to a `general-purpose` subagent on `implement.model` (`sonnet` by default) with the prompt at the end of the skill's own `SKILL.md`: read the project's rules and the change's files, implement only those tasks, run their verification, never commit, and stop with `blocked: spec` when the spec looks wrong.
- **The check.** Before checking off a unit, the session reads only its diff, runs the verification itself and compares the spec's scenarios. `scripts/snapshot.sh` takes a git tree of the working tree before and after each unit, through a temporary index, so each unit's diff is exact while nothing is committed. A defect goes back to the same subagent with the evidence, up to `max_retries` (2) rounds, and then the session fixes it. A problem in the spec stops the run with a proposed ADR. Commits follow the project's rules; the implementer never makes one.
- **The offer.** `templates/implement-rules.md` has Claude offer it in one line once a change's tasks are ready: after `/specbaton-reviewer:plan`, or after `/opsx:propose` without the reviewer. `/opsx:apply` still runs as it is, and the reviewer's findings are still fixed in the session.
- **Settings and setup.** `"implement": {"enabled", "model", "effort", "mode", "max_retries"}` in `.claude/specbaton.json`, read by `config.py`. `/specbaton:setup` offers it in projects with OpenSpec, and `check.py` reports it as to ask in a setup that never offered it.
- **Reviewer 0.2.1.** `/specbaton-reviewer:plan` closes its summary with the offer when delegated implementation is on (`reviewer_config.py` prints `implement_enabled`).
- **Tests.** `tests/implement.test.sh` covers:
  - the units: the modes, the ranges, sub-bullets, tasks without a number, CRLF, OpenSpec's other checkbox forms, nested boxes and a byte-order mark. When OpenSpec's CLI is installed, the counts are also checked against its own;
  - the snapshots: untracked and ignored files, an untouched index, and a same-size edit in the same second the index was written. That last case caught a copy of the index that lost its timestamp and missed such edits;
  - that the prompt's placeholders and every skill's scripts line up.
- **Checked by hand** in a throwaway project, with the session on Sonnet and the implementer on Haiku. The first group was implemented, checked through the session's own test run and checked off. The run then stopped at the second group, whose task contradicted the spec: it showed both sides and proposed an ADR, with nothing committed. An earlier run had stopped before any unit, because the prompt lived in `prompts/`, outside what the session may read. It now ends the skill's own `SKILL.md`.

## Reviewer 0.2.0 and memory 0.4.1 · 2026-11-15

The pre-review adds a pass as the team's reviewer, and adopts the team's bar for what blocks.

Why: the reviewer agent reviews against the author's own account (proposal, specs, design and ADRs), so a case the spec misses, the review misses too. Most reviewer CLIs can't run code, and the calibration rewarded precision: Low meant "can come later", and a review with no findings was a valid result. In one team's learning runs, the pre-review caught none of the human reviewers' findings, all of them in passes that already existed. Ruled out: adding more questions to the skill after each pull request (that is what had been failing), pasting the team's rules into the agent's prompt alone (the agent would still read only the author's account and couldn't run code), and replacing the reviewer agent (it remains the review against the spec, the design and the ADRs).

- **Reviewer pass** (`prompts/reviewer-pass.md`). In round 1 of `/specbaton-reviewer:code`, while the reviewer agent runs, a `general-purpose` Claude subagent (`reviewer.pass_model`, `sonnet` by default, `off` to turn it off) reviews with a clean context and only what the team sees: the diff, the pull request's text, the ticket with its parent story or epic, and the RFC (each `none` when there isn't one), plus the code and its installed dependencies. It doesn't read `openspec/`, the memory layer, `plan.md` or any review. It lists at least 10 unfiltered candidates, verifies each by reading or by running the library in a scratch folder (no writes, installs, network or credentials), keeps findings whose trigger it can't confirm, and decides what blocks by what ships if the pull request merges as it is. Its output uses Conventional Comments labels, with the evidence and the dismissed candidates. The command checks `git status` of every repo before and after it.
- **Calibration.** Every finding cites file and line, and an unconfirmed trigger never drops it. High blocks, Medium is fixed in this pull request, Low is only what isn't a defect, and Hardening is protection against a state the system already prevents, saying what prevents it. A defect on a path the pull request touches is High or Medium, whatever the reason to wait. The validation prompt asks the agent to validate the pass's findings too.
- **`review.md` and the triage.** `review.md` holds the agent's output and then the pass's; `generated_by` adds the pass's model. The triage has one row per finding of both passes, with its origin (`A`, `T` or `A+T`), traces each trigger, runs the library when the opinion depends on it, checks every caller and the owning layer before proposing a fix, and reads the parent story before saying an acceptance criterion is missing. Later rounds keep the pass's section.
- **Lessons** (`references/lessons.md` in the review skill, from the template, seeded with seven generic rules). The reviewer pass applies them; `SKILL.md` doesn't reference them, so it stays self-contained and under 12 KB. `/specbaton-reviewer:code <change> learn` classifies against both passes, turns each `missed-*` and each repeated `out-of-scope` into a lesson (or updates it, saying the rule existed and wasn't applied), and changes `SKILL.md` only for a pattern seen in two pull requests or more, a High one, or a pass with false positives twice. The detection rate counts both passes.
- **Review skill template.** Rule 1 keeps findings whose trigger can't be confirmed; pass 1 traces each step of the pull request's test plan and runbooks; pass 7 wants a number's basis where reviewers read it (the pull request's text, the ticket or the RFC, not an ADR alone), and defaults to Medium. `SPEC.md` records how the lessons work and what the pass covers.
- **Memory 0.4.1: pull request rules** (`templates/cycle-rules.md`). Every number the diff adds or moves carries its measurement or derivation in Trade-offs or in the ticket, and a pull request's base, `mergeable` and head are checked before reporting it.

## 0.4.0 · 2026-11-06

Obsidian's graph view, colored by path.

- `obsidian.py --colors` proposes a color group per path (`.obsidian/graph.json`): `NOW.md`, the dashboard, ADRs, archived changes, changes in progress, specs, status, reference, pull request texts and templates, when they exist, plus each other first-level folder that isn't excluded. More specific paths come first (archived changes before changes), since Obsidian colors a note with the first group it matches.
- `/specbaton:setup` shows the proposed groups and adds them on yes (`--colors --apply`), after the vault's own groups, which it never changes. The answer is recorded as `"obsidian_colors"`.
- `check.py` reports the colors as to ask in a vault never asked about them, and as missing when a memory folder created later (say `pull-request/`) has no group yet.

## 0.3.0 · 2026-11-06

Choosing what gets a graph, and what Obsidian leaves out.

- `/specbaton:setup` shows every folder discovery looked at and why it is or isn't a unit (`graphs.sh --candidates`), then asks which units to leave out (`exclude`), which other folders to add (`include`, new: code without a manifest, such as scripts) and which platform graph to build: `merge` (the units' graphs merged, for several repos), `full` (one graph of the whole root, for a monorepo) or `none`. Discovery keeps running, so a folder added later still becomes a unit on its own.
- A `full` platform graph now leaves the excluded folders out. In layer W the platform graph is never `full`: the root's `.gitignore` hides the repos.
- `scripts/obsidian.py` sets Obsidian's excluded folders ("Files and links > Excluded files", `.obsidian/app.json`). The setup detects a folder that's already a vault, always excludes `graphify-out/`, suggests the code folders, repos and dependencies, and asks which to exclude. It keeps every other setting in `app.json`, creates it when the vault has none, and leaves a file in an unexpected shape alone.
- `check.py` reports an Obsidian vault that doesn't exclude `graphify-out/` yet, so a second setup fixes it.

## 0.2.1 · 2026-11-06

Running `/specbaton:setup` again brings a setup up to date instead of starting over.

- `scripts/check.py` lists what a project's setup has (`ok`), what it's missing (`missing`: a deleted file, an ignore never added, a unit without its graph), the optional features never offered (`ask`, such as the code graphs for a 0.1 setup) and the ones turned down (`off`). It only reads.
- `/specbaton:setup` runs it first. In a project that's already set up it shows what's in place and offers only what's missing or new, at one confirmation; it never asks the layer again. When there's nothing to do, it says so in one line.
- The settings record the optional features turned down (`"obsidian": false`, `"cycle_rules": false`, `"graphs": {"enabled": false}`), so a later setup doesn't ask about them again.
- The rules templates start with a `<!-- specbaton:… -->` marker that a later setup looks for. Rules written by 0.1 are recognized without it.
- `tests/setup.test.sh` covers a 0.1 setup, an up-to-date one, a deleted file, features turned on but not in place, and layer B.

## 0.2.0 · 2026-11-06

Code graphs, refreshed by the handoff.

- `scripts/graphs.sh` builds a graphify graph per unit (repo, service or package) plus a platform graph, and `graphify-out/INDEX.md`. It's the per-unit layout of the workflow this plugin packages, now inside the plugin.
- Units are discovered on every run (`scripts/units.py`): folders with their own `.git` in a multi-repo workspace, or folders with a project manifest (`package.json`, `pyproject.toml`, `go.mod`…) at the first level or one level down in a monorepo. A folder added later becomes a unit with no change to the settings, and `/specbaton:handoff` gives it its first graph the first time a session touches it. `"graphs": {"units": {…}}` sets them by hand, and `"exclude"` leaves folders out.
- The platform graph merges the units' graphs when they're separate repos, and covers the whole root otherwise, which keeps the real imports between units (`"platform"` overrides it).
- `/specbaton:setup` offers the graphs, checks graphify, shows the discovered units, runs the first build, adds the graph rules to the rules file and ignores `graphify-out/` (`.gitignore` in layer A, the team repo's `.git/info/exclude` in layer B, the allowlist already in layer W).
- `tests/graphs.test.sh` covers discovery in a multi-repo workspace, a monorepo, a folder added later, excluded and same-name units, a single app and units set by hand, plus a real build when graphify is installed.

## 0.1.1 · 2026-11-06

- `/specbaton:setup` makes the repo that holds the vault ignore `.obsidian/`: in the project's `.gitignore` in layer A (or `.git/info/exclude` when the team owns `.gitignore`), and in the memory repo's `.gitignore` in layer B. Layer W's allowlist already left it out. Before, a user who opened the folder in Obsidian had to add it by hand.

## 0.1.0 · 2026-11-06

First release, packaging the author's spec-driven workflow as two Claude Code plugins.

- **specbaton:** `/specbaton:setup` detects the project's structure and creates the memory layer (W, A or B); `/specbaton:resume-work` and `/specbaton:handoff`; hooks that ask for resume-work at the start of a session, re-anchor after a compaction and run the handoff when the user says goodbye (English and Spanish built in, more through `farewell_patterns`).
- **specbaton-reviewer:** `/specbaton-reviewer:setup`, `/specbaton-reviewer:plan` and `/specbaton-reviewer:code` (review, `validate`, `learn`); a wrapper with adapters for Cursor, Antigravity, Claude and any custom CLI, checked with a git snapshot and a search for changed files; a generic review skill template with 13 passes.
