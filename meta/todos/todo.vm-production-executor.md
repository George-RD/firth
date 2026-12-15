---
node: firth.runtime.vm
status: open
created: 2026-12-15
---

## Goal

The Rust VM can run real programs (`dec.real-software-direction` section 6,
work order line 6; roadmap R4). It was built as a conformance oracle.
Measured on a release build at df11e2c: about 3 million kernel steps a second
on a scalar loop; every step copies the stack, so summing a 4,000-element
sequence runs at 0.36 million steps a second; fuel is capped at 1,000,000
steps and non-tail recursion at 256 native frames; a full trace of a
4,000-element sum is 196 MB of JSON.

## Acceptance criteria

- A production executor beside the conformance executor, over the same
  image, value and primitive definitions: an explicit frame stack on the
  heap, no per-step copy of the stack, no trace, values shared by reference
  and updated in place when held once.
- No fixed fuel or call-depth constant in an ordinary run. Limits are
  options (steps, memory), and exceeding one is a reported stop, not a
  crash. Deep non-tail recursion does not overflow the native stack.
- Replacing, reading or appending one element of a sequence the program
  holds once takes constant time, shown by a measurement at several sizes.
- A corpus test runs every example through both executors and requires the
  same final stack, fault and kernel cost from the two. Agreement alone
  cannot catch a bug they share (rule 10), so the production executor's
  result is also checked against the hand-written expected outcome of each
  case that has one (`examples/programs/cases.json`). A planted bug in the
  production executor (for example a wrong `roll`) makes the test fail.
- A benchmark set in the repository, with the measured kernel steps a second
  reported in the PR for each program on the CI machine class. The first
  target is 20 million steps a second on a scalar loop. A missed target is
  reported as missed, with the number.
- `unsafe` stays forbidden, clippy stays clean, and the crate keeps zero
  dependencies unless the PR says what a dependency buys.
- `compileWords_correct` takes the call-depth and fuel bounds as parameters
  and not as the constants 256 and the product's fuel cap. This is Lean
  work and may land in a later PR than the executor; this todo stays open
  until it has.
- `specs/tcb-boundary.toml` and the roadmap say that the production executor
  is trusted and tested against the conformance executor, not proved.

## Traceability

`dec.real-software-direction` section 6. Numbers from the VM survey of 9 to
15 December 2026.
