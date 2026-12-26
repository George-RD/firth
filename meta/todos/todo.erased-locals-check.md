---
node: firth.toolchain.elaborator
status: open
created: 2026-12-26
---

## Goal

Nothing checks at compile time that a use of a local reads that local. Erasure
turns the uses into moves of values on the stack, by the places it has worked
out for them. If a place is wrong, the erased program reads a neighbour. The
type checker cannot see that where both values have the same type, as it checks
the erased program, which has no names. The executors agree on the wrong answer,
because they run the same program.

This has given silent wrong answers twice. Until 2026-12-26 a word whose output
row is not its input row was taken to leave the stack as it was:

```
: ap (forall ρ ρ2; ρ f:[ ρ -- ρ2 ] -- ρ2) call ;
: f (forall ρ; ρ i:Int -- ρ r:Int s:Int)
  locals { i } { 9 [ 8 ] ap locals { a b } { i b } } ;
```

For `2` this left `9 8` in place of `2 8`. The first repair did not count the
values that a quotation passes on as its declared outputs, and a review found

```
: less (forall ρ ρ2; ρ f:[ ρ -- ρ2 z:Int ] -- ρ2) call drop ;
: g (forall ρ; ρ a:Int i:Int -- ρ r:Int) locals { i } { [ ] less i } ;
```

which left `a` for `i`. Random programs (`check_locals_erasure.py`) find such a
fault only if they draw a word that shows it.

## Way

Check the erased word once more, with each bound local given a type of its own.
The binding turns the value's type `T` into one for that local, and each use
and each cleanup turns it back into `T`. So a use that finds another value has
a type error. The program that is run does not change.

## Acceptance criteria

- The erased word is checked once more with each bound local given a type of its
  own, made at the binding and taken off at each use and each cleanup.
- A use or cleanup that reads another place is refused, and the report calls it
  a defect of the toolchain, not an error of the program.
- Planted: both faults above, that of the compiler before 2026-12-26 and that
  of the first repair, are refused by this check, each with the program shown
  and with the kernel's own check accepting it.
- No program in `examples/`, `stdlib/` or the evaluation's references is newly
  refused.
- What it costs in checking time is measured, over the repository's files and
  for the slowest of them.
