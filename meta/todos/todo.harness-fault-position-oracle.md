---
node: firth.toolchain.diffharness
status: open
created: 2026-12-22
---

# The differential oracle does not say which step must fault

Found in the review of #276. For an expected trap, `judge` in
`src/diffharness/harness.py` checks each host's status, trap and final stack
against the hand-written meaning, and `compare` checks the hosts against each
other up to the fault. If both hosts faulted at the same earlier step with
the operands the right step would leave (`MAX 1 div 1 +`, both faulting at
the `div`), the run would pass as `expected-trap`. One host alone doing so is
caught (`kernel-cost-mismatch`). The same holds for a zero divisor.

To close: the oracle states the faulting primitive, or how many charged
steps precede it, independently of both hosts, and a planted pair of
observations that fault early together is refused (`tools/loop/test_diffharness.py`).
