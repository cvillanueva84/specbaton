# {{SKILL_NAME}}: spec

## Purpose
Catch, before the team's reviewers do, what they keep flagging on our PRs. The skill is embedded whole in the prompts of the roles that run on a CLI, so `SKILL.md` has no external references and stays under 12 KB. Each role runs the passes of its scope (the table's Scope column).

## Origin
{{ORIGIN}}

## How it changes
Through the learning step of `/specbaton-reviewer:code <change> learn`: every human finding is classified (`caught`, `caught-dismissed`, `missed-covered`, `missed-uncovered`, `out-of-scope`) against every review role that ran (file, integration and compliance on the CLIs, and the reviewer pass by file and integration), and the evidence goes to `references/evidence/`. Each `missed-*`, and each `out-of-scope` already seen in another PR, becomes a lesson in `references/lessons.md` first, which the reviewer pass applies. `SKILL.md` changes only for a pattern seen in two or more PRs, a High one, or a pass that gave false positives twice: sharpen an existing pass or add an example, and add a new pass only when none covers it. The owner approves every change.

## Known limitations
- The roles that run on a CLI can't run code: what only a run would settle is marked **unverified**, with the command that would settle it. The reviewer pass (a Claude subagent, by file and integration) runs the libraries, so it covers this gap when it's on, and the triage runs what's left.
- No reviewer reads the tracker. Before the review, Claude writes what it needs from the ticket, the RFC or the PRD (acceptance criteria, decisions, limits and their basis) into the change's documents, which the compliance role reads, and compares the ticket with the PR text during triage.
- Code loaded at runtime from outside the repos (third-party scripts, remote config) isn't in the workspace.
