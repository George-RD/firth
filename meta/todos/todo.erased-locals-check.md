---
node: firth.toolchain.elaborator
status: done
created: 2026-12-26
---

## Goal

Nothing checks at compile time that a use of a local reads that local. Erasure
turns the uses into moves of values on the stack, by the places it has worked
out for them. If a place is wrong, the erased program reads a neighbour. The
type checker cannot see that where both values have the same type, as it checks
the erased program, which has no names. The executors agree on the wrong answer,
because they run the same program.

This has given silent wrong answers in main, and again in three versions of the
repair. Until 2026-12-26 a word whose output row is not its input row was taken to
leave the stack as it was:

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

which left `a` for `i`. The second repair took something unknown for known in
four places, which a second review and the work on its findings showed. With `ap`, and

```
: twice-led (forall ρ ρ2 ρ3; ρ f:[ ρ -- ρ2 g:[ ρ2 -- ρ3 ] ] -- ρ3) ap ap ;
: runner (forall ρ ρ2; ρ -- ρ h:[ ρ2 k:[ ρ2 -- ρ2 ] -- ρ2 ]) [ call ] ;
: both (forall ρ; ρ f:[ ρ -- ρ ] g:[ ρ -- ρ ] -- ρ) locals { f g } { f call g call } ;
```

these are

```
: branch (forall ρ; ρ d:Int c:Bool -- ρ x:Int y:Int z:Int)
  locals { d c } { [ 7 8 ] c [ [ ] twice-led ] [ drop 5 d ] if d } ;
: takes (forall ρ; ρ b:Int a:Int -- ρ x:Int y:Int)
  locals { a } { [ 1 prim + ] runner call a } ;
: reach (forall ρ; ρ a:Int b:Int -- ρ a:Int b:Int x:Int y:Int z:Int)
  [ [ 1 prim + ] locals { q }
    { 4 q call 7 5 q [ [ prim + 3 ] [ call ] call ] both } ] call ;
: stale (forall ρ; ρ a:Int b:Int q:[ ρ x:Int -- ρ y:Int ]
    -- ρ r:Int s:Int h:[ ρ x:Int -- ρ y:Int ] t:Int u:Int)
  [ [ 10 20 30 [ prim + ] 0 ] [ call ] call ] call drop call ;
```

For `600 true` `branch` left `8 600 7`, and means `7 8 600`; the compiler before
2026-12-26 refused it. The other three were wrong in that one too. For `100 200`
`takes` left `100 201` in place of `101 200`, and `reach` left `100 206 5 7 3` in
place of `100 200 5 13 3`. For `1 2` and `[ 1 prim + ]` `stale` left `20 40` on
top in place of `10 50`.

The third repair took a quotation that never returns to take nothing more than
the one it was chosen beside:

```
: stop (forall ρ ρ2; ρ -- ρ2) stop ;
: halt-two (forall ρ ρ2; ρ x:Int y:Int -- ρ2) 9223372036854775807 1 prim + stop ;
: halts (forall ρ; ρ a:Int b:Int c:Bool i:Int -- ρ a:Int b:Int i:Int)
  locals { c i } { c [ [ halt-two ] ] [ [ ] ] if ap i } ;
: halts-held (forall ρ; ρ a:Int b:Int c:Bool i:Int -- ρ a:Int b:Int i:Int)
  locals { c i } { [ halt-two ] [ ] locals { f g } { [ c f g if ] } ap i } ;
```

For `4 5 true 2` both ran `halt-two` on `5 2` in place of `4 5`. The compiler
before 2026-12-26 gets both right. The second repair had `halts-held` wrong too.

Random programs (`check_locals_erasure.py`) find such a fault only if they draw a
word that shows it.

## Way

Check the erased word once more, with each bound local given a type of its own.
The binding turns the value's type `T` into one for that local, and each use
and each cleanup turns it back into `T`. So a use that finds another value has
a type error. The program that is run does not change.

That does not see `reach` and `stale`: no local is misread there, but values were
moved away from a quotation that takes them. Giving each value that erasure moves
a type of its own while it is moved away may show it. If not, another way is
needed for them.

## Acceptance criteria

- The erased word is checked once more with each bound local given a type of its
  own, made at the binding and taken off at each use and each cleanup.
- A use or cleanup that reads another place is refused, and the report calls it
  a defect of the toolchain, not an error of the program.
- Planted: the faults above, that of the compiler before 2026-12-26, that of
  the first repair, the four of the second, `reach` and `stale` included, and
  that of the third, are refused by a check of the erased program, each with the
  program shown and with the kernel's own check accepting it.
- No program in `examples/`, `stdlib/` or the evaluation's references is newly
  refused, and none of these bodies. All are right, and a first prototype of the
  check refused them (`with` is as in `todo.chosen-quotation-depths`):
  - `locals { i c } { 5 c [ [ ] ] [ [ ] [ ] with ] if ap i }`
  - `locals { i } { 5 [ [ ] [ ] with ] ap ap i }`
  - `locals { a1 d2 a3 } { [ true [ ] [ stop 75 ] if ] ap a3 a1 d2 }`
  - `true [ z2 ] [ stop ] if z1 y4 z2`, after `locals { z1 y4 z2 }`
- What it costs in checking time is measured, over the repository's files and
  for the slowest of them.

## Resolution

`dec.locals-placement-check`. `PlacementCheck.lean` checks each erased word once
more, with a type of its own for each bound local, and for what this does not see
it follows which operations run beneath values that were moved away.
`FirthPlacementTest.lean` has a program with each of the faults above, accepted by
the type checker and refused by the check, and the four right bodies, accepted.
The test asks the elaborator's checker. The kernel's (`KernelTyping.check`) was run
by hand in review, on the 44 wrong programs that the test had then. It accepts all
but two, which have no kernel type as they are written: one has type variables, and
one uses a declared type.
It has further wrong programs that reviews of the check found.

The report says that the compiler could not confirm the word, as a word that is
refused can be right (`todo.placement-check-refusals`). No program in `examples/`,
`stdlib/` or the evaluation's references is refused. The cost is in the decision.
