---
name: setup
description: Set up specbaton's memory layer in this project, or bring an existing setup up to date after a plugin update - detects the project's structure (several repos, a monorepo or a single repo), decides with the user where the memory lives, and creates NOW.md, the ADR folder, the rules and .claude/specbaton.json. Run it only when the user types /specbaton:setup or asks to set up specbaton.
allowed-tools: Bash(python3 "${CLAUDE_SKILL_DIR}/../../scripts/config.py" *) Bash(python3 "${CLAUDE_SKILL_DIR}/../../scripts/check.py" *) Bash(python3 "${CLAUDE_SKILL_DIR}/../../scripts/obsidian.py" *) Bash(bash "${CLAUDE_SKILL_DIR}/../../scripts/graphs.sh" *)
---
Set up specbaton's memory in this project. The idea: **the chat is RAM and the repo is disk**. Decisions and the state of the work live in versioned files, and every session starts by reading them, so a compaction or a new chat loses nothing.

Reply in the user's language. Every file you create is in English unless the user asks for their own language (then translate the templates' text, keeping file names, frontmatter keys, the `[UNCERTAIN]` tag and the `<!-- specbaton:… -->` markers, which tell a later setup what's already there).

## Rules for this setup

- Work in phases. At each **⏸ CONFIRM**, show what you're about to do and wait for the user's approval.
- Never delete existing files. If a file you're about to create exists, don't overwrite it: show the diff and ask.
- Never commit, push or touch a team repo's history without the user's approval. Never stage `.env*`, keys or anything that looks like a secret.
- The templates are in `${CLAUDE_SKILL_DIR}/../../templates/`. Use them as they are, replacing `{{MEM}}` and `{{STATUS}}` with this project's values.

## Phase 0. Already set up?

```bash
python3 "${CLAUDE_SKILL_DIR}/../../scripts/check.py" "$PWD"
```

- **Exit 1** (no `.claude/specbaton.json` here or above): a fresh setup. Go on with phase 1.
- **Exit 2**: the settings file isn't valid JSON. Show the error and stop; don't rewrite the file.
- **Exit 0**: specbaton is already set up in this project (if the root it found is a folder above this one, say which). Don't run the phases from the start. Show the user, in plain words, what's in place, then work only on what's left:
  - Each `missing` line is part of the chosen setup that isn't there (a deleted file, an ignore never added, a unit without its graph). Propose restoring them, all together, at one **⏸ CONFIRM**.
  - Each `ask` line is an optional feature the user was never asked about, usually because it's newer than the setup (the code graphs, new in 0.2.0). Ask about each one the way phase 2 does.
  - Two kinds of `ask` line aren't features. `rules: import @…` means an older setup imports that memory file in the rules, so every turn of every session and subagent reads it whole: propose taking out those lines, and nothing else of the rules. `memory size: …` means an index grew: propose a shorter version (phase 4 says what each one holds). Show the diff, and before dropping a detail check it's in its ADR or its change's status file, and list what isn't anywhere else.
  - `off` lines were turned down: mention them in one line and don't ask again, unless the user brings them up.
  - Then do only the matching steps of the phases below: memory files, rules sections and Obsidian's excluded folders in phase 4, settings keys in phase 5 (merge them in, recording `false` for each feature turned down so it isn't asked again), ignores in phase 3, graphs in phase 6. Finish with phase 7, where `check.py` must show no `missing` line, and propose one commit.
  - The layer, MEM and STATUS stay as they are. Moving the memory to another layer is a migration, not a setup: do it only when the user asks, file by file and with their approval.
  - When there's nothing `missing` or to `ask`, say in one line that the setup is up to date, and stop.

## Phase 1. Scan (read-only)

Run from the project root and report what you find:

```bash
pwd; ls -la
git rev-parse --show-toplevel 2>/dev/null && git remote -v && git log --format='%an' | sort | uniq -c | sort -rn | head -5
find . -maxdepth 3 -name .git -not -path './.git' 2>/dev/null | sed 's|/.git$||'
ls -la CLAUDE.md CLAUDE.local.md AGENTS.md .claude .claude/specbaton.json openspec .obsidian 2>/dev/null
ls -ld .. && [ -w .. ] && echo "parent writable" || echo "parent NOT writable"
ls -d ../*-memory ../*-memoria 2>/dev/null
command -v openspec python3 git
```

Classify the topology:

| Topology | Signals |
| --- | --- |
| **T1. Multi-repo** | The root isn't a git repo (or is a personal one) and holds several folders with their own `.git` |
| **T2. Monorepo** | The root is a git repo with units inside (`apps/`, `packages/`, `services/`, workspaces) |
| **T3. Single repo** | The root is one git repo with one application |
| **T4. Hybrid** | The root is a git repo and also holds folders with their own `.git`. Ask how to treat it |

If `--show-toplevel` is a folder above this one, the project sits inside another repo: ask the user whether that repo is theirs before going on.

## Phase 2. Decide where the memory lives (⏸ CONFIRM)

| Layer | When | MEM | Rules file |
| --- | --- | --- | --- |
| **W** | T1: the root becomes a private git repo of its own, whose `.gitignore` ignores everything and allows only the memory files, so the team repos stay untouched | `.` | `CLAUDE.md` |
| **A** | T2/T3, when the repo is the user's or the team adopts the memory | `.` | `CLAUDE.md` |
| **B** | T2/T3 in a team repo the user doesn't want to change: a private repo beside it holds the memory | `../<project>-memory` (any path outside the repo; ask when the parent isn't writable; reuse a sibling memory repo when the scan found one) | `CLAUDE.local.md` |

Recommend one with the scan's signals: an organization remote, several authors or a team `CLAUDE.md` suggest B. Also confirm:
- **STATUS** (each change's state): `openspec/changes/{change}/status.md` with OpenSpec in layers W and A; `<MEM>/status/{change}.md` in layer B or without OpenSpec.
- **OpenSpec:** whether the project uses it (`openspec/` exists, or the user wants it).
- **Obsidian** (optional): a `dashboard.md` with Dataview views of the ADRs and changes, and the folders Obsidian leaves out of its search and graph view. When the scan found `.obsidian/` (the folder is already a vault), say so and recommend yes.
- **Code graphs** (optional): a graphify graph per unit (repo, service or package), refreshed by the handoff, so Claude can ask about the code's structure instead of reading it file by file. Needs graphify.
- **Ticket cycle rules** (optional): test-first, local gate, pull request text, permissions and stacked branches (`templates/cycle-rules.md`). If the user wants them, ask what they need: the team's language for pull requests, the integration branch, the approvals a pull request needs, and the tracker.
- **Delegated implementation** (optional, only with OpenSpec): `/specbaton:implement` hands a change's tasks to a subagent on a cheaper model, while this session checks each unit with evidence and keeps exploring, proposing and fixing the reviewer's findings. It saves the session's model, which is usually the costliest, for the thinking work. If the user wants it, ask:
  - the implementer's model: `sonnet` (recommended, for cost and usage limits), `opus`, `haiku`, `fable`, or `inherit` for the session's own;
  - the mode: `group` (recommended: one subagent per `## ` section of `tasks.md`), `task` (one per task) or `change` (one for all the pending tasks, for small changes);
  - the effort: `medium` (recommended, whatever the session's own), any other from `low` to `max`, or empty for the model's own default.

  Say what an unattended run needs: accept-edits mode approves file edits only, so the project's test commands (and `git diff`) must be allowed too (`/permissions`, or the project's `.claude/settings.json`), or the session must be in auto mode. Otherwise each edit and each test run asks the user.

## Phase 3. Create the layer (⏸ CONFIRM)

**Layer W.**
1. `git init` at the root, if it isn't a repo yet.
2. A `.gitignore` that allows only the memory files:
   ```gitignore
   # Private repo of the workspace's memory layer. Everything at the root is ignored except what's allowed below,
   # so every repo cloned here stays out of this one.
   /*
   !/.gitignore
   !/CLAUDE.md
   !/AGENTS.md
   !/NOW.md
   !/dashboard.md
   !/decisions/
   !/templates/
   !/docs/
   !/openspec/
   !/status/
   !/pull-request/
   !/.claude/
   /.claude/settings.local.json
   ```
3. Never add a remote unless the user asks: the layer may hold the company's content.

**Layer A.**
1. Ask whether the memory files are committed with the code (the team sees them) or kept out through `.git/info/exclude`.
2. Ignore what's generated locally: add `.obsidian/` (Obsidian's settings, written when the project is opened as a vault) and `graphify-out/` (the code graphs) to the repo's `.gitignore`, creating the file when it doesn't exist. When the team owns `.gitignore` and the memory files are kept out through `.git/info/exclude`, add them there instead.

**Layer B.**
1. Create the folder MEM and `git init` it.
2. Create `<MEM>/.gitignore` with `.obsidian/`: MEM is the vault in this layer.
3. Add to the team repo's `.git/info/exclude` (not shared): `CLAUDE.local.md`, `.claude/specbaton.json` and `graphify-out/`.

Ignore `.obsidian/` and `graphify-out/` whether or not the user picked Obsidian or the graphs now: it costs nothing and saves them from adding them by hand later. Layer W's allowlist already leaves both out.

## Phase 4. Memory files (⏸ CONFIRM)

Inside MEM create, from the templates:
- `NOW.md` (with today's date): only what's active, one short line per epic and per change;
- `decisions/README.md` (from `decisions-README.md`): one short sentence per ADR;
- `templates/adr.md`;
- `docs/reference/README.md`, with one line: "Operational reference: environment, hosts, commands, test data and learned procedures. It isn't in the rules file to save context; Claude reads it when a task needs it."
- `status/` when STATUS lives there.

In the rules file at the project root (`CLAUDE.md`, or `CLAUDE.local.md` in layer B):
- If it exists, keep its content and add only what's new at the end.
- Add `@AGENTS.md` at the top when that file exists. Never import `NOW.md` or `decisions/README.md`: an imported file is read whole in every turn, and these two grow. The resume reads the first, and the second is searched when it's needed.
- Append `templates/rules.md` with `{{MEM}}` and `{{STATUS}}` replaced.
- In layer W, add to "How I work": "The team repos aren't modified: git, builds and tests run from each repo's folder, and ADRs, state and OpenSpec are never written inside them."
- With the ticket cycle rules: append `templates/cycle-rules.md` with its placeholders filled in, and create `<MEM>/docs/reference/gates.md` with a `Unit | Folder | Tests | Lint | Type-check` table filled from what you find (Makefile targets, `package.json` scripts, `pytest`, `ruff`, `mypy`, `go test`…), marking `<FILL IN>` what you can't infer. Run each command once and note whether it passes, so it's clear which units already carry errors.

With delegated implementation: append `templates/implement-rules.md`.

With OpenSpec, if `openspec/config.yaml` has no `context:`, propose one describing the project. In layer B it's the team's file: only propose it.

With Obsidian, copy `templates/dashboard.md` to the vault's root (the project root in W and A, MEM in B). In layer B or without OpenSpec, change the "State of the active changes" query to `FROM "status"` without the `file.name = "status" AND` condition, and drop "Open tasks by change". The user installs Dataview by hand.

With Obsidian, also set the folders it leaves out ("Files and links > Excluded files"), so code, dependencies and the graphs don't fill its search and graph view:
1. `python3 "${CLAUDE_SKILL_DIR}/../../scripts/obsidian.py" <vault>`. `vault … exists` means the user already opens this folder in Obsidian: say so. `filter` lines are already excluded; keep them.
2. `always` lines (`graphify-out/`) are excluded without asking: tell the user, in one line.
3. Ask which folders to exclude. Start with the `suggest` lines selected (code units, repos, dependencies: their READMEs and docs would mix with the memory), and offer the `folder` lines as the other choices. With four or fewer folders, use a multi-select question; with more, show them as a list with the suggested ones marked and let the user say which to change. The memory folders never appear: they're what the vault is for.
4. `python3 "${CLAUDE_SKILL_DIR}/../../scripts/obsidian.py" <vault> --add <folder>…` (it adds `graphify-out/` on its own and keeps everything else in `.obsidian/app.json`; with no `.obsidian/` yet, it creates the file and Obsidian picks it up when the vault is opened).
5. **Graph colors.** Obsidian's graph view can color notes by path. Run `python3 "${CLAUDE_SKILL_DIR}/../../scripts/obsidian.py" <vault> --colors` and show the groups it proposes as a table, each color as a small swatch or its hex code: the memory files that exist (`NOW.md`, ADRs, changes in progress and archived, specs, status, reference, pull requests) and each other folder that isn't excluded. `kept` groups are the vault's own and stay as they are. Ask whether to add the `new` ones; if the user wants other colors or fewer groups, they change them in Obsidian afterwards ("Graph view > Groups"). On yes: `obsidian.py <vault> --colors --apply`, which adds them after the vault's own groups and never changes those. Record the answer as `"obsidian_colors"` in the settings.
6. When the vault was already open in Obsidian, ask the user to reload it (command palette, "Reload app without saving") or close and reopen it: Obsidian rewrites `app.json` and `graph.json` with its own copy when a setting changes.

In layer B the vault is MEM, which holds no code: skip steps 3 and 4 unless MEM has other folders the user wants out. The graph colors (step 5) apply in every layer.

## Phase 5. Settings file

Write `.claude/specbaton.json` at the project root (merge into it when it exists, keeping other keys, such as the reviewer's):

```json
{
  "version": 1,
  "layer": "<W|A|B>",
  "memory_dir": "<MEM, relative to the project root or absolute>",
  "rules_file": "<CLAUDE.md|CLAUDE.local.md>",
  "status_path": "<STATUS, with {change} where the change's name goes>",
  "openspec": <true|false>,
  "graphs": {"enabled": <true|false>, "units": "auto", "exclude": [], "include": [], "platform": "auto"},
  "obsidian": <true|false>,
  "obsidian_colors": <true|false>,
  "cycle_rules": <true|false>,
  "implement": {"enabled": <true|false>, "model": "sonnet", "effort": "medium", "mode": "group", "max_retries": 2},
  "graphify_cmd": "",
  "farewell_patterns": []
}
```

Write `graphs`, `obsidian`, `obsidian_colors`, `cycle_rules` and, with OpenSpec, `implement` even when the user turned them down (`false`, or `{"enabled": false}` for `implement`): a later setup then knows they were asked. `implement.max_retries` is how many times a unit goes back to the implementer before this session fixes it. `farewell_patterns` adds goodbyes in other languages (regular expressions, lowercase, without accents) to the built-in English and Spanish ones. `graphs.platform` is `merge`, `full`, `none` or `auto` (merge for several repos, full otherwise). `graphify_cmd` is only for a project that already has its own command to refresh the graphs; leave it empty to use specbaton's.

## Phase 6. Code graphs (optional, ⏸ CONFIRM)

Only when the user wants them.

1. **graphify.** Check `graphify --help` lists `update`, `merge-graphs`, `cluster-only` and `export wiki`. If graphify is missing or older, ask the user to install it (don't install it yourself): `pipx install graphifyy` (or `pipx upgrade graphifyy`; the package has two y's and the command is `graphify`), and check again once they confirm.
2. **Units: which folders get a graph.** A unit is a folder with a graph of its own: a repo, a service or a package. With the graphs turned on in the settings (`"graphs": {"enabled": true}`, phase 5), run `bash "${CLAUDE_SKILL_DIR}/../../scripts/graphs.sh" --candidates` and show the user, as a table, every folder it looked at and why it is or isn't a unit:
   - `unit`: it gets a graph (its own git repo; a project manifest such as `package.json`, `pyproject.toml` or `go.mod`, at the first level or one level down, like `apps/web`; or it's in `include`).
   - `no-code`: no repo or manifest, so no graph.
   - `excluded`: in `exclude`. `memory`: specbaton's own files, never graphed.

   Then ask two things:
   - **Which units to leave out, and which other folders to add.** Leaving out goes in `"exclude": ["<path>", …]`; adding a folder discovery missed (code without a manifest, such as scripts) goes in `"include": ["<path>", …]`. Discovery keeps running, so a folder added later still becomes a unit on its own; say so. Only when the user wants a fixed list, where new folders never join, use `"units": {"<name>": "<path>", …}`. Infrastructure code (Terraform, Helm, YAML) comes out empty with graphify's AST extraction: suggest leaving such folders out.
   - **The platform graph** (`"platform"`). Every unit always has its own graph; the platform graph is the extra one for questions that cross units, and it's either a mix of the units or a graph of everything:
     - `merge`: the units' graphs merged into one, each node labeled with its unit. The default for several repos in one folder: they don't import each other, and shared names (types, endpoints) link them.
     - `full`: one graph of the whole root, minus the excluded folders. The default for a monorepo: it keeps the real imports between units. Not available in layer W, whose root `.gitignore` hides the repos.
     - `none`: only the units' graphs.
     - With no units (a single app) the root's graph is the only one, and there's nothing to ask.

     Recommend the default for the topology (`auto` in the settings resolves to it) and record the user's choice. Show `graphs.sh --list` once the settings are written, so the user sees the final units.
3. **First build.** Run `bash "${CLAUDE_SKILL_DIR}/../../scripts/graphs.sh"` and show `graphify-out/INDEX.md`. No unit should have 0 nodes, apart from folders without code.
4. **Rules.** Append `templates/graphs-rules.md` to the rules file.
5. **Cursor** (only when the project has `.cursor/` or the user uses Cursor): create `.cursor/rules/graphify-workspace.mdc` saying the platform graph is `graphify-out/graph.json`, each unit's is `graphify-out/units/<unit>/graphify-out/graph.json` with a wiki beside it, and `graphify update` must not be run by hand. Tell the user not to run `graphify cursor install`: it rewrites graphify's own rule. In layer B, add the file to the team repo's `.git/info/exclude`.

## Phase 7. Check and commit (⏸ CONFIRM)

```bash
python3 "${CLAUDE_SKILL_DIR}/../../scripts/config.py" "$PWD"
python3 "${CLAUDE_SKILL_DIR}/../../scripts/check.py" "$PWD"
```

`config.py` must print the values you wrote, with `memory_dir_abs` pointing to MEM. `check.py` must show no `missing` line and no `ask` line: fix what it lists (the ignores of `.obsidian/` and `graphify-out/` among them) before going on. Then show `git -C <MEM> status`, check that no secret is staged (`git -C <MEM> diff --cached --name-only | grep -iE '\.env|secret|\.pem|\.key'` prints nothing), and propose the first commit of the memory layer.

## Phase 8. Tell the user how it works

- A new session (or `/clear`) starts with a summary of where things stand: a hook asks for `/specbaton:resume-work` before the first answer.
- Decisions become ADRs as they're made, always `proposed`; the user moves them to `accepted`.
- `/specbaton:handoff` writes the state, the ADRs, the indexes and the tasks, and proposes the commit. It also runs on its own when the user says goodbye.
- After a compaction, a hook re-anchors the session on the files.
- One change per session: before switching topics, `/specbaton:handoff` and `/clear`.
- With code graphs: the handoff refreshes the graphs of the units the session touched, and a new folder gets its graph the first time a session works in it. `graphs.sh --list` shows the units.
- With delegated implementation: once a change's tasks are ready, Claude offers `/specbaton:implement` in one line. On yes, a subagent on the chosen model implements each unit, and this session checks it (its diff, its verification and the spec) before checking it off. It stops only for a problem in the spec or in the environment: a unit the implementer still can't get to pass is fixed by this session, which then goes on. The reviewer's findings are still fixed in this session.
- After updating the plugin, run `/specbaton:setup` again: it keeps what's there and offers only what's new or missing.
- Optional next step: the `specbaton-reviewer` plugin adds a second agent that writes the plan and reviews the code, read-only (`/specbaton-reviewer:setup`).
