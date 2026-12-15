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

## Progress

15 December 2026, branch `claude/vm-production-executor` (the PR that adds
`src/runtime/vm/src/production.rs`):

- Met: a production executor beside the conformance executor over the same
  image, `Value` and primitive registry, with a heap frame stack, no
  per-step copy of the stack and no trace; a sequence held once is moved,
  not copied, and updated in place. Open: values are not shared by
  reference. `Value` is unchanged in this PR (another PR is adding a text
  value), so a copy (`dup`, `pick`) still copies the whole sequence.
- Met: no fixed fuel or call-depth constant in a production run. Limits are
  options (steps, default none; frames, default 2^20; stack values, default
  2^22), and reaching one is a reported `limit` stop. Non-tail recursion
  200,000 deep completes on a 128 KiB native stack (`tests/production.rs`).
- Partly met: replacing and appending take constant time on a sequence held
  once (`examples/production_bench`, and `element_updates_take_constant_time`
  in `tests/production.rs`). Reading does not: `intSeqAt` consumes the
  sequence, so keeping it needs a copy. Filed as `todo.seq-read-without-copy`.
- Met: the corpus test. Every unit test that runs an image compares the two
  executors (a cross-check in `execute_diagnostic_entry`); a corpus of 58
  cases (the kernel fixtures and whole programs, faults and World uses)
  compares them and checks the production result against independently
  written expected results; `tools/loop/check_vm_executor_agreement.py`
  compiles every case of `examples/programs/cases.json`, the
  `examples/mvp/*.tests.json` cases and the MVP applications with the Lean
  adapters, runs each on both executors and checks the production result
  against the case's `expect`, `expected_stack` or `expect_trap`, in CI.
  Two planted defects (a wrong `roll`, a kernel charge for `PUSH_CAPTURE`)
  fail the Rust corpus test.
- Met: the benchmark set (`examples/production_bench`) with numbers in the
  PR. The scalar loop ran at about 39 million kernel steps a second on the
  development container, not the CI machine class: CI does not run the
  benchmark, so the CI-class number is still to be measured.
- Met: `unsafe` stays forbidden, clippy is clean, no dependency added.
- Open: `compileWords_correct` still takes the 256-frame bound and the fuel
  cap as constants. That is Lean work for a later PR.
- Met for `specs/tcb-boundary.toml` (part `rust-vm-production-executor`)
  and `src/runtime/vm/target-spec.md`. Open for `docs/roadmap.md`, which
  this PR does not edit.
