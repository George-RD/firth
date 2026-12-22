---
node: firth.toolchain.compiler
status: open
created: 2026-12-22
---

## Goal

The compiler theorem covers a run that captures a `World` in a quotation.

`compileWords_correct` (`src/compiler/Firth/LoweringSimulation.lean`) says
nothing of a run from the point where the interpreter quotes a `World`
(`WorldCaptureAt`). `ValRel.quotation` relates only quotations with usage
`many`, whose captures are not linear and are never consumed.

A program that captures a linear value in a quotation elaborates today, and
the quotation is `linear`. Only the theorem does not cover it.

In source, a run quotes the `World` when a `World` named as a local is used
inside a quotation run by `call` or `dip`, or by an explicit `quote`. An `if`
branch, and so the body of a recursive loop, cannot capture the `World`: the
typing asks for `many` branches, the checker refuses the program, and the
target faults on a linear branch. A branch takes the `World` from the stack,
and such a run is covered already unless the branch itself quotes it.

The `World` is the only linear base value, so every linear value is the
`World` or a quotation that captured it. The same gap therefore covers a
linear instance of a word whose type quantifies over usages (`^linear`).

This lands before any claim that an R6 program (`docs/roadmap.md`), or a
linear instance of a `^linear` word, is covered by the compiler theorem. Until
then the text of R7 and any such claim states the gap.

## Acceptance criteria

- `ValRel` relates a linear quotation to its target quotation, with its
  captures and their consumed flags. `FrameOk` states which captures of a live
  frame have been consumed, and the frame-exit check for an unconsumed linear
  capture is proved never to fire where the interpreter goes on.
  The same invariant proves `FrameKeeps` of every frame a run reaches, today a
  premise of `step_trapped_worlds`.
- A `World` captured, carried through `compose`, run by `call` or `dip`, and
  pushed back once is covered by both parts of `compileWords_correct`.
- An `if` over a linear branch, where the untyped interpreter goes on and the
  target traps, is a stated exception, proved impossible for a typed program.
- A run that ends with a linear quotation still on its stack, where the
  interpreter is terminal and the target traps, is a stated exception. A typed
  program can do this, when its output type has a linear quotation.
- `WorldCaptureAt` is gone from `compileWords_correct`, `TargetHolds`,
  `execute_halted`, `execute_of_reaches`, `execute_of_stuck` and
  `execute_trapped`. An untyped program that copies or discards a linear value
  is a stated exception too, proved impossible for a typed one.
- A planted bug: a target quotation that loses, or pushes twice, its captured
  `World` is refused by the relation.
- An example with hand-written expected results gives a quotation that
  captured the world to a word that declares it `^linear`, and runs on the
  VM and the reference interpreter. Done: `examples/io/underline.firth`.
- `docs/getting-started.md` no longer lists linear captures as unsupported.
  Done; it states the gap in the theorem.
- The README, `src/proofs/README.md` and `todo.world-io` no longer state the
  gap, and state any exception above that is left.

## Traceability

`dec.real-software-direction` section 4 and `todo.world-io`, whose stage IO-3
found the gap and stated it, and whose stage IO-4 brings the first linear value
a portable program can hold, and `dec.linear-quotation-parameters`. Estimated
at 400 to 800 lines of Lean, the reason it is not part of that stage. Its
consumers are the programs of `todo.real-programs`.
