## Compliance review

**Scope:** api · **Verdict:** pass_with_risks

### Findings

#### Medium: The fee scenario has no test
- **Where:** `api/src/pay.ts:40`
- **Status:** resolved (`api/test/pay.test.ts:12`)

#### Low: A name
- **Where:** `api/src/zeta.ts:3`
- **Status:** postponed

#### Medium: The new test sleeps two seconds
- **Where:** `api/test/pay.test.ts:20`
- **Status:** new

#### Medium: The fee's rounding
- **Where:** `api/src/fee.ts:7`
- **Status:** se corrigió a medias

### Other reviewers' findings
| Origin | Finding | Status | Evidence (file:line) |
| --- | --- | --- | --- |
| F+TI | Charges twice | not resolved | `api/src/pay.ts:38` |
| F | A guard | dismissal accepted | `a \| b` |
| TI | Something else | insist | `api/src/x.ts:1` |
| Claude | A race | resolved (the lock) | `api/src/y.ts:2` |

### Round history
| Round | Open findings | Resolved | New | Verdict |
| --- | --- | --- | --- | --- |
| 2 | 4 | 3 | 1 | pass_with_risks |
