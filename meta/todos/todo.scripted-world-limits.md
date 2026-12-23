---
node: firth.runtime.vm
status: open
created: 2026-12-22
---

# A scripted world is compared only within 1 MiB, 256 frames and 1,000,000 steps

## Goal

A `firth test` case can give a program an input of the size real programs meet.
A case runs through one `vm-run` request, and the VM reads at most 1 MiB
(`MAX_INPUT_BYTES`), program and world together. So no executor is compared
with another on a larger world, and a larger input must be tried with `firth
run`, which uses the VM alone. Row R2 of `docs/roadmap.md` names these limits,
and the first of the list below keeps the row open.

The run is bounded too, however small the world:

- The conformance executor and the Lean target semantics stop at 256 frames,
  where the reference and the production executor go on. A program that reads
  its lines and writes them in reverse by plain recursion is a `DIFF` at 300
  lines under `firth test`, and `firth run` finishes it. `calc` on a number in
  nested parentheses agrees at 60 levels and is a `DIFF` at 61; its `SPEC.md`
  asks for 1,000, which `firth run` does, and keeps its cases at 20 levels
  because of this limit. This keeps row R5 of the roadmap open too.
- Neither takes more than 1,000,000 steps, and `firth test` gives every executor
  that budget at most. A longer run within 256 frames is inconclusive (`FAIL`).
- The answer of an executor holds the stack at each of the first 4,096 steps.
  So ordinary recursion 40 levels deep over nested data passes 64 MiB and is a tool failure
  (69) under `firth test`, where `firth run` does 128 levels (reported by the
  author of the JSON tool, not measured again here).

## Acceptance criteria

- A case can name a file beside the case file as its input, or as the contents
  of a file of its world.
- A world of at least 16 MiB reaches every executor, or a stated limit for each
  is refused with a message before anything runs.
- A case over 1 MiB, with a result written by hand, runs on every executor in a
  stated time (`todo.reference-text-cost` says what a long text costs the
  reference today).
- A planted wrong byte past the first 1 MiB is reported.
- A `world` case whose program recurses past 256 frames without a tail call runs
  on every executor, or on the reference and the production executor, and is not
  reported as a disagreement.
- `calc.cases.json` has a case past 62 levels of parentheses, up to the 1,000
  its `SPEC.md` asks for if time allows, and it passes.
- A case that recurses 128 levels over nested data is judged, not a tool
  failure.
