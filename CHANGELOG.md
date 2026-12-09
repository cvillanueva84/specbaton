# Changelog

## Reviewer 0.3.0 and memory 0.5.2 · 2026-12-08

`/specbaton-reviewer:code` splits the review into independent roles, each on the CLI and model chosen for it, and reviews big pull requests one group of files at a time.

- **Review roles.** `integration` (what crosses files), `compliance` (the change against its documents) and, on big pull requests, `file` (one run per group of files), each on its own CLI and model through `reviewer.roles`. Next to them, the reviewer pass (the Claude subagent) runs by integration and, on big pull requests, once per group with production code. The file and integration roles never read the author's reasoning (`openspec/`, the memory, `plan.md`, ADRs or reviews); only compliance reads the change's documents. The plan reviewer has its own role too.
- **Local documents only.** No reviewer reads a tracker. When a tracker is connected, the session compares the ticket, its story and the RFC or PRD with the change's documents before round 1, and proposes writing what's missing into the proposal, the design or `plan.md`. The reviewer pass no longer gets the ticket or the RFC: acceptance criteria are compliance's job.
- **Big pull requests.** `review_groups.py` filters out lockfiles, generated files, snapshots, binaries, renames, deletions, docs and config, pairs each file with its tests, and merges small units of the same folder up to `group_kb` (30 KB), never across repos. A pull request is big with more than 10 files or 80 KB after the filter (`large_pr`). The session shows the run plan and waits for the user's OK before launching. `run_reviews.py` runs the CLI roles with at most `parallel` (4) at once and 25 minutes per run, killing a run's whole process group when it runs out of time; the session then checks the workspace itself, since that run never reached its own read-only check. The whitespace filter compares lines in order, and only trailing whitespace where indentation is syntax (Python, YAML, Makefiles…). Tests pair with dotted sources (`pay.service.ts` and `pay.service.spec.ts`).
- **One finding format** for every role (severity, where, what happens, evidence, how it was checked, suggested fix), one triage row per root cause with the roles that raised it (`F+TI`), and the review's verdict is the worst of the roles'. One validator, compliance (or integration when it's off), validates every finding in later rounds.
- **No coverage lost.** When the file role doesn't run (a small pull request, or it's off, as in settings from before 0.3.0), the integration role also runs the file passes; when the reviewer pass by file doesn't run, the one by integration takes them. The two sides are independent, so a project that hasn't run the setup again keeps its CLI's file-level review.
- **The review skill template** gains a Scope column (`file`, `integration`, `compliance`) in its passes table.
- **Without OpenSpec.** `change_dir` (the folder of a change's `plan.md` and reviews, by default `<memory_dir>/changes/{change}` without OpenSpec) and `plan_path` (a plan written elsewhere). `/specbaton:resume-work` looks for reviews there, and `/specbaton:implement` and handoff find the plan at `plan_path` (memory 0.5.2). `/specbaton-reviewer:plan` still needs OpenSpec.
- **Running the setup again** in a project set up with 0.2.x asks only about what's new: `reviewer_config.py --check` lists each item as `ok`, `ask` or `missing`. The team skill is never recreated: its only change is the Scope column, shown as a diff, and `lessons.md`, `evidence/`, `SOURCES.md` and `SPEC.md` are left alone. The rules block gains a `<!-- specbaton:reviewer -->` marker and one line, without duplicating it. The real test runs only for CLI and model pairs not yet in `tested`. Without running it again, old settings keep working: integration and compliance use `cli` and `review_model`, and the file role stays off. A review opened before 0.3.0 is validated on the CLI and model its `generated_by` records, whatever the settings say now. A project with no `reviewer` section is caught before anything runs (`reviewer_set`).
- **Codex, checked by hand** with `codex-cli` 0.175 as the `custom` CLI: `codex exec --sandbox read-only --skip-git-repo-check --ignore-user-config --color never <prompt> -m <model>`, plain-text output, no resume (`codex exec resume` takes no `--sandbox`). Its sandbox denies writes but lets it run read-only commands, which is how it reads files, so the CLI roles' prompts and the setup's read test forbid only commands that change something, as 0.2.x's review prompt did; a first draft of 0.3.0 forbade every command, and Codex read nothing.
- **Each model family through its vendor's CLI.** The setup takes GPT from Codex, Gemini from Antigravity and Claude from `claude`, and keeps Cursor for what no other installed CLI offers natively (its own models, or Grok); it offers Cursor's copy of a family only when the vendor's CLI isn't installed. In the check by hand, asking for GPT models gave Cursor's. Running the setup again also changes a role when the user asks, even when nothing is new.
- The wrapper takes `SPECBATON_ROLE` to pick a role's CLI, binary, model and effort; `reviewer_config.py --role` prints them. Settings write a CLI's path in `bins` (by CLI) and agy's effort per role; the old `bin` and `effort` still work.
- Builder's calls: the batch runner is python3 rather than bash (bash 3.2 on macOS has no `wait -n`, and a timeout must kill the CLI's process group); deletions are filtered out of the per-file pass (nothing local to review; integration still sees them); the code skill's optional `[model]` argument is gone (one model for five roles was ambiguous).

Why: the Claude Certified Architect (Foundations) guide recommends three practices for code review that the reviewer didn't follow. An independent instance that doesn't share the author's reasoning reviews better than one that does. One pass over many files dilutes attention, so big reviews split into focused passes per file plus a pass for what crosses files. And compliance is its own review, against local documents. Users also wanted to choose the CLI and model of each reviewer, for example Sonnet through `claude`, Gemini through `agy` and another model through `cursor`, and to keep the cost proportional to the pull request: small ones stay at three runs.

Ruled out: a cascade, where the per-file pass reviews only what integration and compliance flagged (the diluted pass would decide where to look closely, and it serializes the run); one call per file without grouping (a 30-file pull request would be 60 runs); two checklists, one for CLIs and one for the subagent (every lesson would have to go into both, and the detection rate would lose its meaning); reviewers that fetch Jira, the RFC or the PRD themselves (credentials and MCP access for external CLIs, outside the read-only guarantee); letting CLI roles run commands (the adapters' deny rules are the guarantee); subagents running the repo's test suite (caches and reports in the workspace would be blamed on a concurrent CLI; maybe later, in a separate worktree); resuming every conversation in validation, or two validators (more runs per round, when one conversation already validated both passes); a fixed plan path in the memory, and generating the plan without OpenSpec (later).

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
