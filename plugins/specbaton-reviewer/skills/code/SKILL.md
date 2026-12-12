---
name: code
description: Second-opinion code review of a change by up to five read-only reviewers (file, integration and compliance on the CLIs chosen per role, plus a Claude subagent by file and by integration), with validation rounds until the findings close, and a learning step that turns what human reviewers caught into improvements to the team's review skill. One review.md per change, or one review-<TICKET>.md per pull request. Run it when the user types /specbaton-reviewer:code, and right after the user confirms a draft pull request is open, without waiting to be asked.
argument-hint: "<change> [validate|learn] [ticket] [base]"
allowed-tools: Bash(python3 "${CLAUDE_SKILL_DIR}/../../scripts/reviewer_config.py" *) Bash(bash "${CLAUDE_SKILL_DIR}/../../scripts/change_diff.sh" *) Bash(bash "${CLAUDE_SKILL_DIR}/../../scripts/pr_human_comments.sh" *) Bash(python3 "${CLAUDE_SKILL_DIR}/../../scripts/review_groups.py" *) Bash(python3 "${CLAUDE_SKILL_DIR}/../../scripts/run_reviews.py" *)
---
Ask independent reviewers for a review of the change's implementation and, after the fixes, ask one of them to validate them **in the same conversation**, until the findings close. The reviewers only read and return text; you save the file, do the triage, and fix only what the user approves.

Arguments: $ARGUMENTS. The first is the change (when empty, the active change in the memory layer's NOW.md). If the second is `validate`, this is a validation round (step B); if it's `learn`, it's the learning step (step C); otherwise it's a new review (step A). Then may come the pull request's ticket (an argument shaped like a ticket key, for example `ABC-123`) and the diff's base (default: `base` in the settings).

Reply to the user in their language, and write `review.md` in it too: the roles write their outputs in it (`{{LANGUAGE}}`), so the triage, its Responses and your notes follow them.

## The roles

| Role | Tag | Runs as | Runs | Prompt | Reads |
| --- | --- | --- | --- | --- | --- |
| File | `F` | Its CLI, through the wrapper | Big pull requests only, once per group | `prompts/review-file.md` | Its group's diff and the code around it |
| Integration | `I` | Its CLI | Always | `prompts/review-integration.md` | The team's diff, the pull request's text and the code |
| Compliance | `C` | Its CLI | Always | `prompts/review-compliance.md` | The full diff, the pull request's text and the change's documents |
| Reviewer pass by file | `TF` | A Claude subagent (`pass_model`) | Big pull requests only, once per group **with production code** | `prompts/reviewer-pass.md` | Like `F`, and it runs the libraries |
| Reviewer pass by integration | `TI` | A Claude subagent (`pass_model`) | Always | `prompts/reviewer-pass.md` | Like `I`, and it runs the libraries |

The file and integration roles never read the author's reasoning (`openspec/`, the memory layer, `plan.md`, ADRs or reviews), and their diff leaves it out (the team's diff, below). Only compliance reads the change's documents, and no reviewer reads a tracker: what the review needs from a ticket, an RFC or a PRD goes into the documents first (A.2). Each role is off when the settings say so, and every CLI role is read-only: only the subagents can run code.

**Settings.** First run `python3 "${CLAUDE_SKILL_DIR}/../../scripts/reviewer_config.py" "${CLAUDE_PROJECT_DIR}"`. If it exits with 1, or prints `reviewer_set=false` (the settings have no `reviewer` section), or `skill` is empty, the reviewer isn't set up: suggest `/specbaton-reviewer:setup` and stop. This skill also starts on its own when a draft pull request opens, so check this before anything else. Note `base`, `skill`, `memory_dir_abs` (MEM), `status_path_abs` (STATUS, with `{change}` replaced), `change_dir_abs` (DIR, with `{change}` replaced: where `plan.md` and the reviews live), `plan_path_abs` (PLAN, with `{change}` replaced), `openspec`, `memory_outside_root`, `custom_resume`, `max_rounds`, `pass_model`, `large_pr_files`, `large_pr_kb`, `group_kb`, `parallel` and `roles_set`. Then run it with `--role file`, `--role integration` and `--role compliance`, and note each role's `cli` and `model`.
- When `integration` and `compliance` both print `cli=off` and `pass_model` is `off`, the reviewer isn't set up: suggest `/specbaton-reviewer:setup` and stop.
- When `roles_set` is `false`, the settings come from before 0.3.0: integration and compliance run on the old `cli` and `review_model`, and the file role is off. Say once, in a line, that running `/specbaton-reviewer:setup` again adds the new roles, and go on.

**When.** Round 1 runs as soon as the user confirms they opened the pull request, without waiting to be asked. The pull request opens as a draft, and becomes ready when the review is `closed`.

**One review per pull request.** When the change has more than one pull request (STATUS lists several branches or tickets), the review is per ticket. If the user didn't give the ticket, ask which. The file is `DIR/review-<TICKET>.md`, and below `review.md` means that file. With a single pull request, it's `DIR/review.md`.

**Running the CLI roles.** Round 1 runs them all through the batch runner, from the project root, in one background Bash call:
`python3 "${CLAUDE_SKILL_DIR}/../../scripts/run_reviews.py" <jobs file> --parallel <n>`
The jobs file has one line per run, tab-separated: `<role>` (`file`, `integration` or `compliance`), the prompt file and the output file (both from `mktemp`, outside the workspace). Each run has a 25-minute limit. The runner prints `start` and `done` lines as runs begin and end; each run's log, with the wrapper's "Live progress" line, is in `<output>.run.log`. Show the user where the logs are before waiting. Validation rounds run one CLI role directly: `SPECBATON_ROLE=<role> bash "${CLAUDE_SKILL_DIR}/../../scripts/reviewer_readonly.sh" <prompt file> <output file>`, in the background with a 25-minute limit (the Bash tool stops foreground commands at 10).

**Exit codes.** The runner exits with 0 when every run succeeded, 4 when a run changed files, 1 when a run failed, and 2 for wrong usage. Each `done` line carries its run's own code, which `/specbaton-reviewer:plan` explains:
- `4` (from the runner or a run): stop and show what changed (`git status` and `git diff` in each repo). Several runs share the workspace, so say which runs were going at the same time: the write can't be pinned on one. Revert nothing.
- `exit=timeout`: the run was stopped before its own read-only check, so check it yourself: compare `git status --porcelain --ignored` of each repo, the root and an external memory layer with how they were before launching. Anything new is handled like a `4`. Otherwise it's handled like a `5`.
- `3`, `5` or any other code (`2`, a negative code from a signal): that role's result is missing. Show the error and the log, write the role's section as a single line saying it didn't run and why, and go on with the others. When every CLI role failed with `3`, offer to do the compliance review yourself with its prompt (`generated_by` says `claude` for it, and there are no rounds).

## The change's diff (used by A and B)

1. **Scope.** Take the change's repos from STATUS. If it isn't clear, ask. Run `git -C <repo> fetch origin` in each.
2. **Diffs.** From the root, build two diffs, each into a temporary file (with `mktemp`, outside the workspace), with `bash "${CLAUDE_SKILL_DIR}/../../scripts/change_diff.sh" [--exclude <path>]... <base> <repo> [<repo>...]`. In a monorepo or a single repo, the repo is `.`. In a per-ticket review, pass each repo as `<repo>@origin/<the pull request's branch>`: then the diff is only that pull request's, even if the repo is on another branch. `--exclude` takes a file, a folder or a glob, absolute or relative to the root.
   - **The full diff**, for compliance: `--exclude "<DIR>/review*.md"`. The reviews aren't part of the change, and the validator gets its previous review in its prompt.
   - **The team's diff**, for the other roles (`F`, integration, `TF` and `TI`): the same, plus the author's reasoning that lives inside the root, each with its own `--exclude`: `openspec/` (when `openspec` is true), PLAN, STATUS and, when `memory_outside_root` is false, `<MEM>/NOW.md`, `<MEM>/decisions/` and `<MEM>/pull-request/`. Those roles mustn't read it, and a change that commits its documents on its branch would otherwise hand them over inside the diff.

   The script masks secrets as `<redacted>`. Before sending a prompt, `grep` its diff to check no key value is left in sight. If the full diff is over 200 KB, tell the user its size per repo and ask whether to narrow the scope: the integration and compliance roles read the whole diff.
3. **`{{SCOPE}}`** (used by the integration, compliance and validation prompts):
   - in a per-ticket review: "This review covers only the pull request of <TICKET> (<repo>@<branch>), with tasks <numbers> of `tasks.md`. What belongs to the change's other tickets (<tickets>) isn't a gap of this pull request.";
   - in a change with a single pull request: "It covers the whole change."

## A. New review (round 1)

1. If `review.md` already exists with `state: open`, ask the user whether to validate that one (step B) or start a new one. A new review replaces the old one (it stays in git).
2. **The change's documents** (what compliance reads):
   - with OpenSpec: `proposal.md`, `specs/`, `design.md` and `tasks.md` in the change's OpenSpec folder, and PLAN when it exists;
   - without OpenSpec: PLAN and STATUS. When there's no plan, tell the user the compliance review is weaker without one, and go on.

   **What the documents must carry.** When a tracker is connected, read the ticket and its parent story or epic, and the RFC or PRD that STATUS or the user names. Compare what the review needs from them (acceptance criteria, decisions, limits and their basis, what the story leaves out) with the documents. When something is missing, show the gap and propose the text and the document it goes in (the proposal, the design or `plan.md`) **⏸ CONFIRM**, and write it with the user's OK, before launching anything. Without a tracker, skip this.
3. **The pull request's text:** its title and body as the team sees them (`gh pr view <number> -R <owner>/<repo> --json title,body`), or, before it's open, its draft in `<MEM>/pull-request/`. Keep it in a scratch file (`mktemp`, outside the workspace), with no personal data.
4. **The diffs and the groups.** Build both diffs. Then run, on the team's diff, with a new folder from `mktemp -d`:
   `python3 "${CLAUDE_SKILL_DIR}/../../scripts/review_groups.py" <diff> <folder> --files <large_pr_files> --kb <large_pr_kb> --group-kb <group_kb>`
   It prints `large=<true|false> …` and writes `<folder>/manifest.json`: each group's id, repo, files, size and `production` flag, its diff file, and the filtered files with their reasons (lockfiles, generated files, snapshots, renames, docs, config…). The pull request is **big** when `large=true`.
5. **Which roles run.**
   - Small pull request: integration, compliance and `TI`.
   - Big pull request: `F` once per group, integration, compliance, `TF` once per group whose `production` is true, and `TI`.
   - A role whose `cli` is `off`, and `TF` and `TI` when `pass_model` is `off`, don't run.
   - When `F` doesn't run (a small pull request, or its `cli` is `off`), the integration role's `{{PASSES}}` is `integration and file`: the CLI side still reviews the files themselves.
   - When `TF` doesn't run (a small pull request, or `pass_model` is `off`), `TI`'s scope includes the `file` passes.
   - No role runs (for example only `file` is on, and the pull request is small): say so, suggest `/specbaton-reviewer:setup` to turn a role on, and stop.

   **The run plan.** On a big pull request, show it before launching and wait for the user **⏸ CONFIRM**: the groups and how many have production code, the runs per role with each one's CLI and model (for example "`F` × 8 on cursor <model>, `TF` × 6 on sonnet, plus integration, compliance and `TI`: 17 runs, 4 at a time"), and the filtered files with their reasons. The user can turn roles off for this run. On a small pull request, don't ask: say in one line which roles run.
6. **Prompts.** Copy each role's prompt to a temporary file outside the workspace, replacing every placeholder. `{{REVIEW_SKILL}}` is the content of `.claude/skills/<skill>/SKILL.md`; if it doesn't exist, stop and tell the user to run `/specbaton-reviewer:setup`. `{{ROOT}}` is the root's absolute path, `{{LANGUAGE}}` the user's language and `{{CHANGE}}` the change.
   - **`F`** (`prompts/review-file.md`), one per group: `{{GROUP}}` (the group's id), `{{FILES}}` (its files, comma-separated, each with its repo), `{{DIFF}}` (the content of the group's diff file), `{{ROOT}}`, `{{LANGUAGE}}` and `{{REVIEW_SKILL}}`.
   - **Integration** (`prompts/review-integration.md`): `{{CHANGE}}`, `{{SCOPE}}`, `{{PASSES}}` (`integration`, or `integration and file`), `{{PR_TEXT}}` (the pull request's text), `{{DIFF}}` (the team's diff), `{{ROOT}}`, `{{LANGUAGE}}` and `{{REVIEW_SKILL}}`.
   - **Compliance** (`prompts/review-compliance.md`): `{{CHANGE}}`, `{{SCOPE}}`, `{{DOCUMENTS}}` (the paths of step 2, one per line; a document outside the root, such as a plan in layer B's memory or a `plan_path` elsewhere, goes inline instead, its content under a heading with its path, because some CLIs can't read outside the root), `{{MEM_DIR}}` (MEM), `{{MEMORY_CONTEXT}}` (empty when `memory_outside_root` is false; otherwise the content of STATUS and of the ADRs that apply, each under a heading with its path), `{{PR_TEXT}}`, `{{DIFF}}` (the full diff), `{{ROOT}}`, `{{LANGUAGE}}` and `{{REVIEW_SKILL}}`.
   - **`TF` and `TI`** (`prompts/reviewer-pass.md`), each in its own copy: `{{DIFF_PATH}}` (the group's diff file for `TF`, the team's diff for `TI`), `{{PR_TEXT_PATH}}` (`none` for `TF`, the pull request's text file for `TI`), `{{PASS_SCOPE}}` (for `TF`: "files <id> (<files>): the passes whose scope is `file`, and the Baseline"; for `TI`: "integration: the passes whose scope is `integration`", plus "and `file`, with the Baseline" when `TF` doesn't run), `{{REPO}}`, `{{PR}}`, `{{TICKET}}` (`none` without a tracker), `{{BRANCH}}`, `{{BASE}}`, `{{ROOT}}`, `{{SCRATCH}}` (a new scratch folder from `mktemp -d` for each subagent), `{{SKILL_DIR}}` (the absolute path of `.claude/skills/<skill>`) and `{{LANGUAGE}}`.
   - **Lessons.** When `.claude/skills/<skill>/references/lessons.md` doesn't exist, create it from `${CLAUDE_SKILL_DIR}/../../templates/review-skill/references/lessons.md`, with `{{DATE}}` set to today, and tell the user.
7. **Launch.** Keep at most `parallel` runs going at once, CLI runs and subagents together: subagents run at most `max(1, parallel / 2)` at a time (rounded down), and the runner gets `--parallel` with what's left (at least 1).
   - **CLI roles:** one jobs file with a line per `F` group, one for integration and one for compliance (only the roles that run), run with the batch runner.
   - **Subagents:** while the runner works, launch `TI` and each `TF` as `general-purpose` subagents with `model: "<pass_model>"` and the prompt as their whole message. Don't give them your context, your conclusions or the other reviews: their value is that they don't know them.
   - **Read-only check.** Before launching, save `git -C <repo> status --porcelain --ignored` for each of the change's repos (it's also the reference for a run that times out). Before each batch of subagents, save it again, and compare it when the batch returns. If anything changed, stop and show the user what changed; revert nothing.
8. **`review.md`.** Write `DIR/review.md` with the frontmatter (below; `round: 1`, `state: open`), then `# Review: <TICKET> — <change>`, then the roles' outputs in this order: compliance, integration, file (by group id), then the reviewer pass (`TI`, then each `TF` by group id). Each output starts with its own role heading (`## Compliance review`, `## Integration review`, `## File review: <id>`, `## Reviewer pass (Claude): …`). A role that didn't run gets its heading and one line saying why (off, or its exit code). The review's verdict is the worst of the roles' verdicts (`fail` over `pass_with_risks` over `pass`).
9. **Triage.** Add at the end `## Triage (Claude)`, with one row per root cause, whatever the number of roles that raised it. Its origin joins every role that raised it, with `+` (for example `F+TI`, or `C` alone):
   `| Origin | Finding | Claude's opinion | User's decision | Response |`
   - A defect no role raised, which you found while tracing, gets its own row with origin `Claude`, even when it touches another row's cause: the roles missed it, and learning (step C) has to see that.
   - Opinion: **agree**, **disagree** (with the evidence in the code that refutes it) or **needs your decision**. Mark as an ADR proposal anything that will matter after the change.
   - Before giving an opinion, trace the trigger through today's flow. When the opinion depends on how a library behaves, and above all for a CLI role's `unverified` finding, run it from a scratch folder against the repo's installed copy (Python with `python3 -B`), and cite the command. Not finding the trigger never dismisses a finding: lower it to non-blocking only when the system already prevents that state, and say what prevents it.
   - Before proposing a fix, check every caller and the layer that owns the rule.
   - Decision and Response stay empty.
   - Compare the tracker's ticket (scope and acceptance criteria) with the pull request's text. Before saying an acceptance criterion is missing, read the parent story or epic and what it leaves out of this story. If they don't match, add a `*(Ticket.)*` row with the difference.
10. Show the user the verdict, the count per severity, the blocking findings and your triage. **Fix nothing** until the user says what to handle. With their decisions, fill the "User's decision" column: fix, dismiss or postpone.

## Between rounds: fixes

Fix only what the user marked "fix". For each finding, fill the triage's **Response** column:
- **fixed:** the files and what changed;
- **dismissed:** the evidence;
- **postponed:** by the user's decision.

Never write the state of the commit ("uncommitted", "next: commit") in a Response, or in STATUS when you update it: it's stale as soon as the commit lands, and the validator reads the new commits itself. The validation reads the fixes as new commits: when they're done, propose committing them, `review.md` included **⏸ CONFIRM**.

That way the next round can run in another session: everything is in `review.md`.

## B. Validation (`/specbaton-reviewer:code <change> validate`)

One reviewer validates every finding, whatever its origin: the **validator**. It's the compliance role, which read the documents and can read the code; when compliance is off, it's integration. When both are off, there are no validation rounds: say so and stop. Per-file and subagent conversations are never resumed.

1. Read `review.md`: `reviewer_chat`, `validator`, `generated_by`, `round`, `heads` and the triage table. If a finding has no Response, ask the user before going on.

   **A review from before 0.3.0** has no `validator`, and its origins are `A` and `T`. Its conversation belongs to the CLI and model in its `generated_by` (`<the CLI's --version output> · model <model>; reviewer pass: …`), whatever the settings say now: tell from the version output which CLI it is (`cursor`, `agy`, `claude` or `custom`), and run the wrapper with `SPECBATON_CLI=<that cli>` and the model as its third argument, without `SPECBATON_ROLE`. Its validator's section is everything between the frontmatter and `## Reviewer pass (Claude)`; the reviewer pass's section stays.
2. Build the updated diffs (same base, same exclusions): the validator gets the full diff when it's compliance, and the team's diff when it's integration. Then the list of new commits since the previous round's `heads` (`git -C <repo> log --oneline <head>..HEAD`).
3. Copy `${CLAUDE_SKILL_DIR}/../../prompts/review-followup.md` to a temporary file, replacing `{{ROUND}}` (round + 1), `{{CHANGE}}`, `{{SCOPE}}`, `{{RESPONSES}}` (one line per triage row, starting with its origin, with its response and its evidence), `{{NEW_COMMITS}}` and `{{DIFF}}`. `{{PREVIOUS_OUTPUT}}` stays empty, unless the validator's CLI can't resume (its `cli` is `custom` and `custom_resume` is false): then it's "## Your previous review" followed by the validator's section. Run the wrapper with `SPECBATON_ROLE=<validator>` (or, for a review from before 0.3.0, `SPECBATON_CLI` and the model, as in step 1) and, when its CLI can resume, `SPECBATON_RESUME=<reviewer_chat>` in front. With exit `4`, stop and show what changed. With `3`, `5` or another failure, show the error and the log and stop: the review stays as it was, and the user can run the validation again, or change the validator's CLI in the settings and start a new review.
4. Replace the validator's section (from its role heading to the next role heading) with the output. The other roles' sections stay as they are. The output's "Other reviewers' findings" table gives the status of the rows the validator didn't raise. Update `round`, `heads`, `verdict` (the validator's, which now covers every open finding) and `date` in the frontmatter. Redo the triage only for the findings marked **not resolved**, **insist** or **new**, keeping the closed rows.
5. **Closing.**
   - When the verdict is `pass`, or no open findings remain except postponed ones, set `state: closed`.
   - When round `max_rounds` (3 by default) is reached with open findings, or the validator insists on something you refuted twice, **stop iterating**: set `state: needs-decision` and show the user the disagreements with each side's evidence. The user decides each one: write it in the row's "User's decision" column and, once it's handled, fill its Response. A fix made now gets no more validation rounds: say so in its Response. When every finding is resolved, dismissed, postponed or fixed this way, set `state: closed`.
6. Show the user the verdict, what closed in this round and what's still open. End with how to open the conversation with the validator, as in `/specbaton-reviewer:plan`.

## C. Learning (`/specbaton-reviewer:code <change> learn [ticket]`)

Compares what the human reviewers found on the pull request with what the review's roles found, and turns what they missed into lessons and, when the pattern repeats, into improvements to the team's review skill (`.claude/skills/<skill>/`).

**When:** as soon as the pull request gets comments from human reviewers. `/specbaton:resume-work` suggests it, and the user can ask for it. It can run again on the same pull request: each run processes only what's new.

1. Read `review.md`: the pull request and the repo (`ticket`, `heads`), every finding with its state, the triage and `learned_until`, when it exists.
2. Run `bash "${CLAUDE_SKILL_DIR}/../../scripts/pr_human_comments.sh" <repo> <pull request> [<learned_until>]` into a temporary file. If there are no new comments, say so and stop. Read each thread whole, since replies refine the original comment, and don't count what the reviewer withdrew.
3. Classify each human finding, one per root cause even when it spans several comments:
   - **`caught`:** a role found it, and it was handled. Cite the finding and the roles that raised it (for example `F+TI`; `A`, `T` or `A+T` in a review from before 0.3.0). A row whose origin is `Claude` alone wasn't a role's catch: its human finding is `missed-covered` or `missed-uncovered`, and say the triage had it.
   - **`caught-dismissed`:** a role found it and the triage dismissed it. The gap was ours, not the skill's: tell the user separately.
   - **`missed-covered`:** no role caught it, but a pass of the skill or a lesson covers it.
   - **`missed-uncovered`:** neither the passes nor the lessons cover it.
   - **`out-of-scope`:** a style or readability preference, a product decision, or something outside the pull request and its ticket. It's recorded, and when it was already seen in another pull request, it becomes a lesson.
4. **Evidence.**
   - In `.claude/skills/<skill>/references/evidence/pr-feedback-<YYYY-MM>.md` (the pull request's month), add a section per pull request with one row per finding: the pointer (`repo#PR / id`), the roles, the class and the finding in one line. No reviewer names, personal data or key values.
   - In the `## Validation results` table of `SOURCES.md`, add a row with each class's count and the rate (`caught` over `caught` plus `missed-*`, counting what any role caught), and add a line to the changelog.
5. **Lessons and skill.** Propose the changes, without applying them yet:
   - **For each `missed-*`, and each `out-of-scope` already seen in another pull request,** a lesson in `.claude/skills/<skill>/references/lessons.md` (create it from the template, as in step A, when it doesn't exist): rule · scope · evidence · last confirmed. When the lesson already exists, propose updating its evidence and date, and tell the user the rule existed and wasn't applied.
   - **`SKILL.md` changes only when** the pattern shows up in two or more pull requests, it's High, or a pass gave false positives twice. Prefer sharpening a pass's question or adding an example, and create a new pass only when none covers it. A new pass gets a Scope (`file`, `integration` or `compliance`).
   - **When the pattern depends on something no role can read or run** (code loaded at runtime, production data), it goes to "Known limitations" in `SPEC.md`.
   - **`SKILL.md` goes whole into the CLI roles' prompts,** so it stays free of references (the lessons included) and under 12 KB.

   Show the user the proposed diff. With their OK, apply it, and when `SKILL.md` changed, validate it: frontmatter with `name` and `description`, and under 12 KB (`wc -c`).
6. In the review's frontmatter, set `learned_until` to the date on the script's `last:` line.
7. Show the user the counts, the triage dismissals that turned out real, and the lessons and changes to the skill, applied or pending.

## `review.md` frontmatter

```
---
type: review
change: <change>
ticket: <TICKET and #PR, only in a per-ticket review>
generated_by: file <cli> <model> · integration <cli> <model> · compliance <cli> <model> · reviewer pass: claude <pass_model> (off roles say off)
date: <YYYY-MM-DD>
base: <base, or <repo>@<base>, … when it differs per repo>
heads: <repo>@<short sha>, …
groups: <the number of groups the per-file roles reviewed; 0 on a small pull request>
validator: <compliance | integration; empty when both are off>
reviewer_chat: <the validator's conversation_id from round 1>
round: <n>
verdict: <pass | pass_with_risks | fail: the worst of the roles in round 1, the validator's afterwards>
state: <open | closed | needs-decision>
learned_until: <ISO date of the last human comment processed; only after step C>
---
```
