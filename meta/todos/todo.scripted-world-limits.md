---
node: firth.runtime.vm
status: open
created: 2026-12-22
---

# A scripted world is compared only within 1 MiB and 2^20 frames

## Goal

A `firth test` case can give a program an input of the size real programs meet.
A case runs through one `vm-run` request, and the VM reads at most 1 MiB
(`MAX_INPUT_BYTES`), program and world together. So no executor is compared
with another on a larger world, and a larger input must be tried with `firth
run`, which uses the VM alone. Row R2 of `docs/roadmap.md` names this limit.

The production executor stops at 2^20 frames, and at 2^22 stack values, where the
reference goes on. `firth test` cannot judge such a run and reports a tool
failure (69): seen on 23 December 2026 with a program that recurses 1,100,000
deep without a tail call. Both limits are options of the executor that `firth
test` does not set.

## Done

`firth test` judges a case by the reference and the production executor
(`dec.firth-test-executors`), so the 256 frames and the 1,000,000 steps of the
conformance executor and the target semantics no longer make a case a `DIFF` or
inconclusive, and an answer holds the stack at each step only with `--trace`.
Tested in `src/agent/FirthCliTest.lean` (`executors`): a program that reverses
300 lines by plain recursion, a run of 1,000,001 steps, 128 levels over a
sequence of 400 integers and over 100 rows of integers, and in `examples/tools/calc/deep.cases.json`: 1,000 levels of parentheses.

## Acceptance criteria

- A case can name a file beside the case file as its input, or as the contents
  of a file of its world.
- A world of at least 16 MiB reaches every executor, or a stated limit for each
  is refused with a message before anything runs.
- A case over 1 MiB, with a result written by hand, runs on every executor in a
  stated time (`todo.reference-text-cost` says what a long text costs the
  reference today).
- A planted wrong byte past the first 1 MiB is reported.
- A program that recurses past 2^20 frames is judged, or a decision accepts a
  limit of the VM's there that the reference does not have.
