---
node: firth.toolchain.agent
status: open
created: 2026-12-23
---

# Some of a production answer is unchecked past the limits of the other two

## Goal

Where a case passes 256 frames or 1,000,000 steps, `firth test` judges it by the
reference and the production executor (`dec.firth-test-executors`). The
reference reports no total cost (kernel cost and frame entries), no step count
of the VM's and no subcode of a fault, so a wrong one in the production answer
is not seen there. Within the limits the conformance executor's answer shows it.
A right result of a run past a limit has no verdict of the target semantics
either.

Where the case's own `fuel` ran out on both, the case fails as inconclusive, and
their stacks, which both answers show, are not compared: `decide` in
`src/agent/Firth/Cli/Compare.lean` ends before that. The reference spends fuel on
steps the VM does not count, so the two stop at different places in general, and a
comparison would first have to line them up.

The reference does not have these values, so it cannot simply report them. The
target semantics has all three. Its limit of 256 frames is a definition that
`compileWords_correct` names, so a run without the limit needs the limit as a
parameter, with the theorem stated for each limit or for 256 as now. Its speed
on long runs is not measured.

## Acceptance criteria

- A planted wrong stack in the production answer of a run out of fuel is reported,
  or a decision accepts that it is not checked.
- On a case past each limit, a planted wrong total, step count and subcode in
  the production answer is each a disagreement, or a decision accepts that they
  are not checked.
