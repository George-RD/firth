---
node: firth.toolchain.elaborator
status: open
created: 2026-12-27
---

## Goal

`PlacementCheck.lean` refuses a word whose erased program may not do what its
source means. That it refuses every such word is argued and tested, not proved
(`dec.locals-placement-check`). A theorem would say: if the check passes a word,
then running its erased program gives the stack that running its source by names
gives, or both fault, or neither ends.

It would be about the check and not about the eraser, which is several times as
long and includes a search.

## Way

Begin with the step that the argument at the head of `PlacementCheck.lean` calls
its weakest, as wrong programs have passed there before:

1. The frame lemma. An operation whose type has an open row below the values it
   takes, and one below those it leaves, does the same with other values below.
   The hard case is a row that belongs to a body around the frame and becomes
   known later. It rests on the type of each quotation being the most general one
   of its code at the moment of the frame, and on no type of a value that a body
   is given naming the row. `anchoredProgram_correct` in `ErasureMoves.lean` is
   about the moves of a frame, and `KernelSafety.lean` has the typing of runs.
2. That a use finds the value of its own binding, and of this run of it: a
   quotation can run again within its own run.

Then the rest:

3. A meaning of the source by names, as a relation: `locals` binds the values it
   takes, and a use pushes its value.
4. The rules as a relation between the source and the erased program, with an
   opaque type for each binding, and that the check decides it.
5. That taking the values which locals hold out of every stack of the erased run
   gives the run of the source.

## Acceptance criteria

- The theorem is stated for `PlacementCheck.misplaced` itself, and rests only on
  the axioms that `firthAxiomAudit` allows.
- `dec.locals-placement-check` and `spec/surface/syntax.md` 5.1 say "proved"
  only for what it covers.
