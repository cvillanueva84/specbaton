## Compliance review

**Scope:** api (abc…def) · **Verdict:** pass_with_risks — one gap

### Summary
Mostly there.

### Findings

#### Medium: The fee scenario has no test
- **Where:** `pay.ts:40`
- **What happens:** nothing proves the fee.
- **Evidence:** `specs/pay/spec.md:12`.
- **Checked:** verified by reading
- **Suggested fix:** add the test.

#### Low: A name
- **Where:** `api/src/zeta.ts:3`
- **What happens:** unclear name.
- **Evidence:** the line.
- **Checked:** verified by reading
- **Suggested fix:** rename.

### What's good (don't touch)
The rest.
