## Reviewer pass (Claude): integration

**Verdict:** fail · **Blocking:** 1 · **Non-blocking:** 0 · **Dismissed candidates:** 0

### Findings

#### High: A retry pays again
- **Where:** `ws/api/src/pay.ts:41`
- **What happens:** two charges.
- **Evidence:** ran it: two calls.
- **Checked:** verified by running
- **Suggested fix:** an idempotency key.

### Dismissed candidates
None.
