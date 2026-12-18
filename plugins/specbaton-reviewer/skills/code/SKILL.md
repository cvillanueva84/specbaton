---
name: code
description: Second-opinion code review of a change by up to five read-only reviewers (file, integration and compliance on the CLIs chosen per role, plus a Claude subagent by file and by integration), with validation rounds until the findings close, and a learning step that turns what human reviewers caught into improvements to the team's review skill. One review.md per change, or one review-<TICKET>.md per pull request. Run it when the user types /specbaton-reviewer:code, and right after the user confirms a draft pull request is open, without waiting to be asked.
argument-hint: "<change> [validate|learn] [ticket] [base]"
allowed-tools: Bash(python3 "${CLAUDE_SKILL_DIR}/../../scripts/reviewer_config.py" *) Bash(bash "${CLAUDE_SKILL_DIR}/../../scripts/change_diff.sh" *) Bash(bash "${CLAUDE_SKILL_DIR}/../../scripts/pr_human_comments.sh" *) Bash(python3 "${CLAUDE_SKILL_DIR}/../../scripts/review_groups.py" *) Bash(python3 "${CLAUDE_SKILL_DIR}/../../scripts/run_reviews.py" *) Bash(python3 "${CLAUDE_SKILL_DIR}/../../scripts/review_md.py" *)
---
Ask independent reviewers for a review of the change's implementation and, after the fixes, ask one of them to validate them **in the same conversation**, until the findings close. The reviewers only read; you do the triage, and fix only what the user approves.

Arguments: $ARGUMENTS. The first is the change (when empty, the active change in the memory layer's NOW.md). The second may be `validate` (step B) or `learn` (step C); otherwise it's a new review (step A). Then may come the pull request's ticket (shaped like `ABC-123`) and the diff's base (default: `base` in the settings).

Reply to the user in their language, and write `review.md` in it too, like the roles' outputs (`{{LANGUAGE}}`).

## The roles

| Role | Tag | Runs as | Runs | Reads |
| --- | --- | --- | --- | --- |
| File | `F` | Its CLI, through the wrapper | Big pull requests only, once per group | Its group's diff and the code around it |
| Integration | `I` | Its CLI | Always | The team's diff, the pull request's text and the code |
| Compliance | `C` | Its CLI | Always | The full diff, the pull request's text and the change's documents |
| Reviewer pass by file | `TF` | A Claude subagent (`pass_model`) | Big pull requests only, once per group **with production code** | Like `F`, and it runs the libraries |
| Reviewer pass by integration | `TI` | A Claude subagent (`pass_model`) | Always | Like `I`, and it runs the libraries |

The file and integration roles never read the author's reasoning (`openspec/`, the memory layer, `plan.md`, ADRs or reviews). Only compliance reads the change's documents, and no reviewer reads a tracker: what the review needs from it goes into the documents first (A.2). Every CLI role is read-only: only the subagents can run code.

**Settings.** First run `python3 "${CLAUDE_SKILL_DIR}/../../scripts/reviewer_config.py" "${CLAUDE_PROJECT_DIR}"`. If it exits with 1, or prints `reviewer_set=false`, or `skill` is empty, the reviewer isn't set up: suggest `/specbaton-reviewer:setup` and stop. This skill also starts on its own, so check this before anything else. Note `base`, `skill`, `memory_dir_abs` (MEM), `status_path_abs` (STATUS), `change_dir_abs` (DIR, where the reviews live) and `plan_path_abs` (PLAN), these three with `{change}` replaced, `openspec`, `memory_outside_root`, `custom_resume`, `max_rounds`, `pass_model`, `pass_effort`, `large_pr_files`, `large_pr_kb`, `group_kb`, `parallel`, `roles_set`, and `<role>_cli` and `<role>_model` for `file`, `integration` and `compliance`.
- When `integration_cli` and `compliance_cli` are both `off` and `pass_model` is too, it isn't set up either.
- When `roles_set` is `false`, the settings come from before 0.3.0, and the file role is off. Say once, in a line, that the setup adds the new roles, and go on.

**When.** Round 1 runs as soon as the user confirms the pull request is open, as a draft. It becomes ready when the review is `closed`.

**One review per pull request.** The file is `DIR/review.md`. When the change has several pull requests (STATUS lists several branches or tickets), the review is per ticket: ask which if the user didn't say, and below `review.md` means `DIR/review-<TICKET>.md`.

**Running the CLI roles.** Round 1 runs them all through the batch runner, from the project root, in one background Bash call:
`python3 "${CLAUDE_SKILL_DIR}/../../scripts/run_reviews.py" <jobs file> --parallel <n>`
The jobs file has one line per run, tab-separated: `<role>` (`file`, `integration` or `compliance`), the prompt file and the output file (both from `mktemp`, outside the workspace). Each run has a 25-minute limit and its log in `<output>.run.log`: show the user where the logs are before waiting. Validation rounds run one CLI role directly: `SPECBATON_ROLE=<role> bash "${CLAUDE_SKILL_DIR}/../../scripts/reviewer_readonly.sh" <prompt file> <output file>`, in the background with a 25-minute limit.

**Exit codes.** The runner exits with 0 when every run succeeded, 4 when a run changed files, 1 when a run failed, and 2 for wrong usage. Each `done` line carries its run's own code:
- `4` (from the runner or a run): stop and show what changed (`git status` and `git diff` in each repo). Say which runs were going at the same time: the write can't be pinned on one. Revert nothing.
- `exit=timeout`: the run never reached its own read-only check, so do it yourself: compare `git status --porcelain --ignored` of each repo, the root and an external memory layer with how they were before launching. Anything new is handled like a `4`; otherwise, like a `5`.
- `3`, `5` or any other code (`2`, a negative code from a signal): that role's result is missing. Show the error. Before building `review.md`, ask the user whether to run that role on another CLI, above all when it hit its usage limit, or to go on without it. For one run on another CLI, put `SPECBATON_ROLE=<role> SPECBATON_CLI=<cli>` in front of the wrapper and give it the model as its third argument (`review.md` records what really ran). Without it, A.8 records the role as skipped. If it only runs later, `review_md.py` `replace <review.md> <TAG> <output>` adds it: triage its findings too. When every CLI role failed with `3`, offer to do the compliance review yourself with its prompt (`generated_by` says `claude` for it, and there are no rounds).

## What you read

What you read stays in your context, and every later turn reads it again: that's most of what a review costs. So:
- **The roles' outputs** only through `review_md.py` (A.8): its index, then the findings worth opening. Its path is `"${CLAUDE_SKILL_DIR}/../../scripts/review_md.py"`, run with `python3`.
- **A run's log or `.meta.json`** only when the run failed or ran out of time. Don't poll: you're told when it ends.
- **Several reads in one call:** every call is a turn that reads the whole context again. Put the ranges, files and searches you already know you need in one command, or in parallel calls.
- **Diffs** first with `--stat`, then one file at a time. Never print a whole diff file or prompt.
- **Code** by function and its callers (`grep -n`, then those lines), not by file.
- **`gh`** with only the fields you need (`--json … --jq …`).

This is about what to open, never about deciding with less evidence: when a doubt needs more, read it.

## Between phases

A phase ends when the triage has the user's decisions, when the fixes are committed, and when the review closes. The next one starts from `review.md` and doesn't need this context. At each of those points, and before starting another pull request or change in this session, offer in one line to go on in a clean session. If the user says yes:
1. Check that `review.md` has everything (decisions, Responses, frontmatter).
2. When `/specbaton:handoff` is available, run it, with the exact next step as STATUS's `Next:`, for example "fix the rows marked fix in `<review.md>`" or `/specbaton-reviewer:code <change> validate <ticket>`.
3. Tell the user to run `/clear`, and what to type then.

If they say no, go on here, and don't offer it again for that phase.

## The change's diff (used by A and B)

1. **Scope.** Take the change's repos from STATUS. If it isn't clear, ask. Run `git -C <repo> fetch origin` in each.
2. **Diffs.** From the root, build two diffs, each into a scratch file outside the workspace, with `bash "${CLAUDE_SKILL_DIR}/../../scripts/change_diff.sh" [--exclude <path>]... <base> <repo> [<repo>...]`. In a monorepo or a single repo, the repo is `.`. In a per-ticket review, pass each repo as `<repo>@origin/<the pull request's branch>`: then the diff is only that pull request's, even if the repo is on another branch. `--exclude` takes a file, a folder or a glob.
   - **The full diff**, for compliance: `--exclude "<DIR>/review*.md"`. The reviews aren't part of the change.
   - **The team's diff**, for the other roles: the same, plus the author's reasoning that lives inside the root, each with its own `--exclude`: `openspec/` (when `openspec` is true), PLAN, STATUS and, when `memory_outside_root` is false, `<MEM>/NOW.md`, `<MEM>/decisions/` and `<MEM>/pull-request/`. A change that commits its documents would otherwise hand them over inside the diff.

   The script masks secrets as `<redacted>`. Before sending a prompt, `grep` its diff to check no key value is left in sight. If the full diff is over 200 KB, tell the user its size per repo and ask whether to narrow the scope.
3. **`{{SCOPE}}`**, in the prompts that have it:
   - in a per-ticket review: "This review covers only the pull request of <TICKET> (<repo>@<branch>), with tasks <numbers> of `tasks.md`. What belongs to the change's other tickets (<tickets>) isn't a gap of this pull request.";
   - in a change with a single pull request: "It covers the whole change."

## A. New review (round 1)

1. If `review.md` already exists with `state: open`, ask the user whether to validate that one (step B) or start a new one. A new review replaces the old one (it stays in git).
2. **The change's documents**, for compliance:
   - with OpenSpec: `proposal.md`, `specs/`, `design.md` and `tasks.md` in the change's OpenSpec folder, and PLAN when it exists;
   - without OpenSpec: PLAN and STATUS. Without a plan, tell the user the compliance review is weaker, and go on.

   **What the documents must carry.** When a tracker is connected, read the ticket, its parent story or epic, and the RFC or PRD that STATUS or the user names. When the documents lack something the review needs from them (acceptance criteria, decisions, limits and their basis, what the story leaves out), propose the text and where it goes (the proposal, the design or `plan.md`) **⏸ CONFIRM**, and write it before launching anything.
3. **The pull request's text:** its title and body as the team sees them (`gh pr view <number> -R <owner>/<repo> --json title,body`), or, before it's open, its draft in `<MEM>/pull-request/`. Keep it in a scratch file outside the workspace, with no personal data.
4. **The diffs and the groups.** Build both diffs. Then run, on the team's diff, with a new folder from `mktemp -d`:
   `python3 "${CLAUDE_SKILL_DIR}/../../scripts/review_groups.py" <diff> <folder> --files <large_pr_files> --kb <large_pr_kb> --group-kb <group_kb>`
   It prints `large=<true|false> …` and writes `<folder>/manifest.json`: each group's id, repo, files, size and `production` flag, its diff file, and the filtered files with their reasons. The pull request is **big** when `large=true`.
5. **Which roles run.**
   - Those the table says, for a small or a big pull request. `TF` runs for the groups whose `production` is true.
   - A role whose `cli` is `off`, and `TF` and `TI` when `pass_model` is `off`, don't run.
   - When `F` doesn't run (a small pull request, or it's off), the integration role's `{{PASSES}}` is `integration and file`: the CLI side still reviews the files themselves.
   - When `TF` doesn't run (a small pull request, or `pass_model` is `off`), `TI`'s scope includes the `file` passes.
   - No role runs (only `file` is on, and the pull request is small): say so, suggest `/specbaton-reviewer:setup`, and stop.

   **The run plan.** On a big pull request, show it before launching and wait for the user **⏸ CONFIRM**: the groups and how many have production code, the runs per role with each one's CLI and model (for example "`F` × 8 on cursor <model>, `TF` × 6 on sonnet…: 17 runs, 4 at a time"), and the filtered files with their reasons. The user can turn roles off for this run. On a small pull request, don't ask: say in one line which roles run.
6. **Prompts.** Copy each role's prompt to a temporary file outside the workspace, replacing its own placeholders and the shared ones. `{{REVIEW_SKILL}}` is the content of `.claude/skills/<skill>/SKILL.md`; if it doesn't exist, stop and tell the user to run `/specbaton-reviewer:setup`. `{{ROOT}}` is the root's absolute path, `{{LANGUAGE}}` the user's language and `{{CHANGE}}` the change.
   - **`F`** (`prompts/review-file.md`), one per group: `{{GROUP}}` (the group's id), `{{FILES}}` (its files, comma-separated, each with its repo) and `{{DIFF}}` (the content of the group's diff file).
   - **Integration** (`prompts/review-integration.md`): `{{SCOPE}}`, `{{PASSES}}` (`integration`, or `integration and file`), `{{PR_TEXT}}` (the pull request's text) and `{{DIFF}}` (the team's diff).
   - **Compliance** (`prompts/review-compliance.md`): `{{SCOPE}}`, `{{DOCUMENTS}}` (the paths of step 2, one per line; a document outside the root goes inline instead, its content under a heading with its path, because some CLIs can't read there), `{{MEM_DIR}}` (MEM), `{{MEMORY_CONTEXT}}` (empty when `memory_outside_root` is false; otherwise the content of STATUS and of the ADRs that apply, each under a heading with its path), `{{PR_TEXT}}` and `{{DIFF}}` (the full diff).
   - **`TF` and `TI`** (`prompts/reviewer-pass.md`), each in its own copy: `{{DIFF_PATH}}` (the group's diff file for `TF`, the team's diff for `TI`), `{{PR_TEXT_PATH}}` (`none` for `TF`, the pull request's text file for `TI`), `{{PASS_SCOPE}}` (for `TF`: "files <id> (<files>): the passes whose scope is `file`, and the Baseline"; for `TI`: "integration: the passes whose scope is `integration`", plus "and `file`, with the Baseline" when `TF` doesn't run), `{{REPO}}`, `{{PR}}`, `{{TICKET}}` (`none` without a tracker), `{{BRANCH}}`, `{{BASE}}`, `{{SCRATCH}}` (a new `mktemp -d` folder for each subagent), `{{OUTPUT_PATH}}` (`<its scratch folder>/output.md`) and `{{SKILL_DIR}}` (the absolute path of `.claude/skills/<skill>`).
   - **Lessons.** When `.claude/skills/<skill>/references/lessons.md` doesn't exist, create it from `${CLAUDE_SKILL_DIR}/../../templates/review-skill/references/lessons.md`, with `{{DATE}}` set to today, and tell the user.
7. **Launch.** Keep at most `parallel` runs going at once, CLI runs and subagents together: subagents run at most `max(1, parallel / 2)` at a time (rounded down), and the runner gets `--parallel` with what's left (at least 1).
   - **CLI roles:** one jobs file for the batch runner, with a line per `F` group, one for integration and one for compliance (only the roles that run).
   - **Subagents:** while the runner works, launch `TI` and each `TF` as `general-purpose` subagents with `model: "<pass_model>"`, `effort: "<pass_effort>"` (left out when it's empty, or when the Agent tool has no such parameter) and the prompt as their whole message. Each writes its review to its `{{OUTPUT_PATH}}`: if the file isn't there when it returns, ask it once with `SendMessage`, and if it still isn't, its result is missing. Don't give them your context, your conclusions or the other reviews.
   - **Read-only check.** Save `git -C <repo> status --porcelain --ignored` for each of the change's repos before launching and before each batch of subagents, and compare it when the batch returns. If anything changed, stop and show it; revert nothing.
8. **`review.md`.** Write its frontmatter (below; `round: 1`, `state: open`, `verdict`, `reviewer_chat` and `validator_run` empty) to a scratch file. Then:
   `python3 "${CLAUDE_SKILL_DIR}/../../scripts/review_md.py" assemble "<DIR>/review.md" --front <file> --title "# Review: <TICKET> — <change>" --section <TAG>=<output file> … --skip "<TAG>=<why>" …`
   Give one `--section` per output, and one `--skip` per role that didn't run (off, or its exit code). The tags are `C`, `I`, `F:<group>`, `TI` and `TF:<group>`. A review that replaces an old one (step 1) needs `--force`. The script orders the sections, sets the verdict (the worst of the roles': `fail` over `pass_with_risks` over `pass`) and the validator's conversation, and prints the **index**: every finding by file and line, with its severity, id (`F:g01#2`), size, how it was checked and title. Exit 3: it couldn't read part of an output, so read each section listed as `unparsed` whole (`show <review.md> <TAG>`), and triage its findings too.
9. **Triage.** Group the index by root cause: several roles often raise the same defect, near the same lines. For each cause with a High or a Medium, open its fullest finding (`review_md.py` `show <review.md> <id> …`, many ids at once), better one checked by running. Open another only when its title, place or check says something the first doesn't. For Low and Hardening the index is enough, unless you doubt it.
   Then add at the end `## Triage (Claude)`, with one row per root cause. Its origin joins every role that raised it, with `+` (for example `F+TI`, or `C` alone), and its finding ends with the ids it covers, `[F:g01#2, TI#1]`:
   `| Origin | Finding | Claude's opinion | User's decision | Response |`
   - A defect no role raised, which you found while tracing, gets its own row with origin `Claude`, even when it touches another row's cause: the roles missed it, and learning (step C) has to see that.
   - Opinion: **agree**, **disagree** (with the evidence in the code that refutes it) or **needs your decision**. Mark as an ADR proposal what will matter after the change.
   - Before giving an opinion, trace the trigger through today's flow. When the opinion depends on how a library behaves, and above all for a CLI role's `unverified` finding, run it from a scratch folder against the repo's installed copy (Python with `python3 -B`), and cite the command. Not finding the trigger never dismisses a finding: lower it to non-blocking only when the system already prevents that state, and say what prevents it.
   - Before proposing a fix, check every caller and the layer that owns the rule.
   - Decision and Response stay empty.
   - Compare the tracker's ticket (scope and acceptance criteria) with the pull request's text. Before saying an acceptance criterion is missing, read the parent story or epic and what it leaves out of this story. If they don't match, add a `*(Ticket.)*` row with the difference.
   - At the end, run `review_md.py` `check <review.md>`: it lists findings without a row and ids that don't exist. Fix the triage until there are none.
10. Show the user the verdict, the count per severity, the blocking findings and your triage. **Fix nothing** until the user says what to handle. With their decisions, fill the "User's decision" column: fix, dismiss or postpone. Then, before anything else (a fix, a draft of comments, a reply on the pull request), offer the clean session of "Between phases", and wait for the answer.

## Between rounds: fixes

Fix only what the user marked "fix". For each finding, fill the triage's **Response** column:
- **fixed:** the files and what changed;
- **dismissed:** the evidence;
- **postponed:** by the user's decision.

Never write the state of the commit ("uncommitted", "next: commit") in a Response, or in STATUS when you update it: it's stale as soon as the commit lands. The validation reads the fixes as new commits: when they're done, propose committing them, `review.md` included **⏸ CONFIRM**. Then, "Between phases".

## B. Validation (`/specbaton-reviewer:code <change> validate`)

One reviewer validates every finding, whatever its origin: the **validator**. It's compliance or, when it's off, integration. When both are off, there are no validation rounds: say so and stop. Per-file and subagent conversations are never resumed.

1. Run `review_md.py` `triage` on `review.md`, for `reviewer_chat`, `validator`, `validator_run`, `generated_by`, `round`, `heads` and the triage table. If a finding has no Response, ask the user before going on.

   **A review from before 0.3.0** has no `validator`, and its origins are `A` and `T`. Its conversation belongs to the CLI and model in its `generated_by` (`<the CLI's --version output> · model <model>; reviewer pass: …`), whatever the settings say now: run the wrapper with `SPECBATON_CLI=<cursor, agy, claude or custom>` and the model as its third argument, without `SPECBATON_ROLE`. Its validator's section is everything between the frontmatter and `## Reviewer pass (Claude)`. `review_md.py` only reads such a review's triage: replace that section and the frontmatter by hand.
2. Build the updated diffs (same base, same exclusions): the validator gets the full diff when it's compliance, and the team's diff when it's integration. Then the list of new commits since the previous round's `heads` (`git -C <repo> log --oneline <head>..HEAD`).
3. Copy `${CLAUDE_SKILL_DIR}/../../prompts/review-followup.md` to a temporary file, replacing `{{ROUND}}` (round + 1), `{{CHANGE}}`, `{{SCOPE}}`, `{{RESPONSES}}` (one line per triage row, starting with its origin, with its response and its evidence), `{{NEW_COMMITS}}` and `{{DIFF}}`. `{{PREVIOUS_OUTPUT}}` stays empty, unless the validator's CLI can't resume (its `cli` is `custom` and `custom_resume` is false): then it's "## Your previous review" followed by the validator's section (`show <review.md> <TAG>`, into the file). Run the wrapper with `SPECBATON_ROLE=<validator>` (or as step 1 says for an old review). The conversation lives in the CLI and model of `validator_run`: when the settings now say another, add `SPECBATON_CLI=<its cli>` and give its model as the third argument. When its CLI can resume, put `SPECBATON_RESUME=<reviewer_chat>` in front. With exit `4`, stop and show what changed. With another failure, show the error and the log and stop: the user can validate again later or, above all when it hit its usage limit, on another CLI (as a role in round 1), without `SPECBATON_RESUME` and with `{{PREVIOUS_OUTPUT}}` filled.
4. Run `review_md.py` `replace <review.md> <C or I> <output> --set round=<n> --set "heads=<…>" --set date=<today>`. It swaps the validator's section, sets the verdict (the validator's, which now covers every open finding) and prints what's still open, whoever raised it. Exit 3: as in A.8. Redo the triage only for the findings marked **not resolved**, **insist** or **new**, keeping the closed rows. The ids in the rows are round 1's: don't run `check` again.
5. **Closing.**
   - When the verdict is `pass`, or no open findings remain except postponed ones, set `state: closed`.
   - When round `max_rounds` (3 by default) is reached with open findings, or the validator insists on something you refuted twice, **stop iterating**: set `state: needs-decision` and show the user each side's evidence. Write what they decide in the row's "User's decision" column and, once it's handled, fill its Response. A fix made now gets no more validation rounds: say so in its Response. When every finding is resolved, dismissed, postponed or fixed this way, set `state: closed`.
6. Show the user the verdict, what closed in this round and what's still open. Say how to open the conversation with the validator, as in `/specbaton-reviewer:plan`. When the review closed, "Between phases".

## C. Learning (`/specbaton-reviewer:code <change> learn [ticket]`)

Read `${CLAUDE_SKILL_DIR}/references/learn.md` and follow it: it compares what the human reviewers found with what the roles found, and improves the team's review skill. Its comments script is `bash "${CLAUDE_SKILL_DIR}/../../scripts/pr_human_comments.sh" <repo> <pull request> [<learned_until>]`.

## `review.md` frontmatter

```
---
type: review
change: <change>
ticket: <TICKET and #PR, in a per-ticket review>
generated_by: file <cli> <model> · integration <cli> <model> · compliance <cli> <model> · reviewer pass: claude <pass_model> (off roles say off)
date: <YYYY-MM-DD>
base: <base, or <repo>@<base>, … when it differs per repo>
heads: <repo>@<short sha>, …
groups: <how many; 0 on a small pull request>
validator: <compliance | integration; empty when both are off>
reviewer_chat: <the validator's conversation_id>
validator_run: <the CLI and model it ran on>
round: <n>
verdict: <pass | pass_with_risks | fail>
state: <open | closed | needs-decision>
learned_until: <ISO date of the last human comment processed, after step C>
---
```
