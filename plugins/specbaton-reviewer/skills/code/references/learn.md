# Learning (`/specbaton-reviewer:code <change> learn [ticket]`)

Step C of the code skill, whose settings and terms apply here (`<skill>` is the team's review skill).

Turns what the human reviewers found on the pull request and the roles missed into lessons and, when the pattern repeats, into improvements to the team's review skill (`.claude/skills/<skill>/`). It runs once the pull request has comments from human reviewers, and can run again: each run processes only what's new.

1. Run `review_md.py` `triage` and `index` on `review.md` (a review from before 0.3.0 has no index: read it whole), for the pull request and the repo (`ticket`, `heads`), the findings, the triage and `learned_until`, when it exists. Open with `show` the findings that look like a human one.
2. Run the comments script, `pr_human_comments.sh <repo> <pull request> [<learned_until>]` (the code skill gives its whole command), into a temporary file. If there are none, say so and stop. Read each thread whole, and don't count what the reviewer withdrew.
3. Classify each human finding, one per root cause even when it spans several comments:
   - **`caught`:** a role found it, and it was handled. Cite the finding and the roles that raised it (for example `F+TI`; `A`, `T` or `A+T` in a review from before 0.3.0). A row whose origin is `Claude` alone wasn't a role's catch: it's a `missed-*`, and say the triage had it.
   - **`caught-dismissed`:** a role found it and the triage dismissed it. The gap was ours: tell the user separately.
   - **`missed-covered`:** no role caught it, but a pass of the skill or a lesson covers it.
   - **`missed-uncovered`:** neither the passes nor the lessons cover it.
   - **`out-of-scope`:** a style preference, a product decision, or something outside the pull request and its ticket. It's recorded, and becomes a lesson when it was already seen in another pull request.
4. **Evidence.**
   - In `.claude/skills/<skill>/references/evidence/pr-feedback-<YYYY-MM>.md`, add a section per pull request with one row per finding: the pointer (`repo#PR / id`), the roles, the class and the finding in one line. No reviewer names, personal data or key values.
   - In the `## Validation results` table of `SOURCES.md`, add a row with each class's count and the rate (`caught` over `caught` plus `missed-*`, counting what any role caught), and add a line to the changelog.
5. **Lessons and skill.** Propose the changes, without applying them yet:
   - **For each `missed-*`, and each `out-of-scope` already seen in another pull request,** a lesson in `.claude/skills/<skill>/references/lessons.md` (step A.6 of the code skill creates it): rule · scope · evidence · last confirmed. When it already exists, update its evidence and date, and tell the user the rule existed and wasn't applied.
   - **`SKILL.md` changes only when** the pattern shows up in two or more pull requests, it's High, or a pass gave false positives twice. Prefer sharpening a pass's question or adding an example to a new pass, which needs a Scope (`file`, `integration` or `compliance`).
   - **When the pattern depends on something no role can read or run** (code loaded at runtime, production data), it goes to "Known limitations" in `SPEC.md`.
   - **`SKILL.md` goes whole into the CLI roles' prompts,** so it stays free of references (the lessons included) and under 12 KB.

   Show the user the diff. With their OK, apply it, and when `SKILL.md` changed, check its frontmatter (`name` and `description`) and its size (`wc -c`).
6. In the review's frontmatter, set `learned_until` to the date on the script's `last:` line.
7. Show the user the counts, the triage dismissals that turned out real, and the changes, applied or pending.
