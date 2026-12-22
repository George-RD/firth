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
`many`, whose captures are not linear and are never consumed. A branch or a
loop body that closes over the `World` is erased to such a quotation, so most
useful I/O programs are outside the theorem, although the target semantics
and the VM run them.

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
- A `World` captured, moved by `compose`, `dip` and `if`, and pushed back once
  is covered by both parts of `compileWords_correct`.
- `WorldCaptureAt` is gone from `compileWords_correct`, `TargetHolds`,
  `execute_halted`, `execute_of_reaches`, `execute_of_stuck` and
  `execute_trapped`. What is left for an untyped program that copies or
  discards a linear value is stated, and proved impossible for a typed one.
- A planted bug: a target quotation that loses, or pushes twice, its captured
  `World` is refused by the relation.
- The README, `src/proofs/README.md` and `todo.world-io` no longer state the
  gap.

## Traceability

`dec.real-software-direction` section 4 and `todo.world-io` (stage IO-3, which
found the gap and stated it). Estimated at 400 to 800 lines of Lean, the
reason it is not part of that stage. Its consumers are the programs of
`todo.real-programs`.
