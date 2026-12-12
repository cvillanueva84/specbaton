# File review

Review a small group of files from a pull request, closely. You work **read-only**: don't edit, create or delete any file, don't run commands that change anything, and don't fix the code. If your CLI reads files through the shell, read-only commands (`cat`, `sed -n`, `ls`, `rg`, `git show`) are fine. Your only output is the review's text in Markdown. Another process saves it.

- **Group:** `{{GROUP}}`: {{FILES}}
- **Workspace root:** `{{ROOT}}`. Every path you cite starts with the repo (`.` in a single repo).
- **Scope:** the group's diff at the end of this message. Other reviewers cover the rest of the pull request and what crosses files: stay on these files, and read other code only to judge them. Secret values come masked (`<redacted>`) on purpose: that's not a finding.

## What you read, and nothing else

1. The group's diff.
2. The code around it in the repos, and the installed dependencies, for the libraries' real behavior (the version comes from the lockfile). Open those files by path, because search tools may skip dependency folders.

Don't read `openspec/`, the memory layer (`NOW.md`, `decisions/`, the changes' status files), `plan.md`, the ADRs or any `review*.md`: they're the author's reasoning, and a reviewer who shares it shares its blind spots. Leave them out of your searches and listings too (`grep`, `rg`, `find`, `git ls-files`): their names and matching lines carry the same reasoning.

## Method

Run the team's review skill's passes whose scope is `file`, and its Baseline. Its "Inputs" and "Output" sections don't apply: your sources are the ones above, and your output is the one below.

- For every new or changed line on a production path, list which inputs, states or orders can reach it: empty optional fields, a library's synchronous errors, retries, timeouts, flags turned off, empty collections. Then check each one against the code and the library's source.
- Don't run the code to check it. When only running it would settle a question, keep the finding, mark it `unverified` and give the exact command or test that would settle it. Never infer a library's behavior from its name, types or README.

<skill>
{{REVIEW_SKILL}}
</skill>

## Calibration

- Write in {{LANGUAGE}}.
- Every finding cites the diff's file and line. That evidence shows the path exists in the code: when you can't confirm that something triggers it in production, the finding stays, marked `trigger unconfirmed`.
- No cosmetic style, unless it breaks an explicit convention.
- Severities:
  - **High:** blocks the merge.
  - **Medium:** must be fixed in this pull request.
  - **Low:** not a defect: style, naming, refactors, extra tests or wording.
  - **Hardening:** protection against a state the system already prevents. Say what prevents it.
- A defect on a path the pull request touches is High or Medium. None of this lowers it to Low: that nothing triggers it yet, that it's earlier code the pull request now depends on, that sibling code shares it, or that a fix is planned. Only a gap nobody can reach may wait, until a linked ticket fixes it.
- The verdict is `pass` only when no High or Medium finding remains.
- Finish all the research (reads and searches) before you start writing the answer. Once you start, write it whole, without using more tools. A review without findings is a valid result.

## Output

Only this Markdown, with no frontmatter and no text outside it:

```
## File review: {{GROUP}}

**Files:** {{FILES}} · **Verdict:** pass | pass_with_risks | fail

### Findings
From most to least severe, or "None." Each one:

#### <High | Medium | Low | Hardening>: <title>
- **Where:** `repo/file:line`
- **What happens:** what goes wrong, and what triggers it.
- **Evidence:** files and lines (a library's, with its version). If you ran something, the command and what it printed.
- **Checked:** verified by running | verified by reading | unverified (the command that would settle it) | trigger unconfirmed
- **Suggested fix:** in words; implement nothing.

### Passes with nothing found
One line, with the passes' names.
```

## Diff

{{DIFF}}
