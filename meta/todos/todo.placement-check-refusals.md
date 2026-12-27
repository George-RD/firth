---
node: firth.toolchain.elaborator
status: open
created: 2026-12-27
---

## Goal

The check of where erased values lie (`dec.locals-placement-check`,
`PlacementCheck.lean`) refuses some right words, with
`firth.elaboration.misplaced-value`. None is in the repository. These kinds are
known. The words that are used and not declared are

```
: with (forall ρ ρ2; ρ f:[ ρ -- ρ2 ] g:[ ρ2 -- ρ2 ] -- ρ2 h:[ ρ2 -- ρ2 ]) swap dip ;
: prep (forall ρ ρ2; ρ f:[ ρ x:Int -- ρ2 ] -- ρ g:[ ρ -- ρ2 ]) [ 7 ] swap compose ;
```

### A returned quotation that a `locals` block has cut from its stack

```
: w (forall ρ; ρ -- ρ r:Int) 5 [ ] [ ] with locals { d q } { q call d } ;
```

`with` says that `h` runs on the stack that `f` leaves, which has the 5. `d`
then takes the 5 off, and `q call` runs on a stack without it. It leaves 5, as
`q` does nothing, but no type says so. Most of the words found are of this kind.
Way out: run it before the `locals` block, `5 [ ] [ ] with call`, or write its
body where it runs, `[ ] call`.

### Two quotations that agree only on a stack with a hidden local in it

```
: w (forall ρ; ρ a:Int i:Int -- ρ a:Int i:Int) locals { i }
  { 9 2 1 prim < [ [ drop ] prep ] [ [ locals { p q } { p q } ] ] if drop drop i } ;
```

The quotation that `prep` returns fits the stack that is there, which has `i`
below the 9, and the other takes the top two values of it. Neither is run, so
the word is right. Were it run, it would read `i`. Way out: write `[ 7 drop ]`
in place of `[ drop ] prep`.

### A value put aside above a stack that is already known

The operation runs beneath a value that erasure moved off the stack, and its type
names a value below, which it does not take. It was met only in large random
words.

### Code after a call that never returns, in a `locals` block of a branch

```
: stop (forall ρ ρ2; ρ -- ρ2) stop ;
: w (forall ρ; ρ x:Int y:Int b:Int c:Int -- ρ r:Int s:Int t:Int) locals { b c }
  { c true [ drop drop ] [ c locals { d } { stop drop drop } ] if b c } ;
```

What follows `stop` is never run, and in the branch itself it is not checked. In a
`locals` block there it is, when nothing is known of the stack any more. Way out:
leave out what follows.

### A word whose types are very large

`[ 1 ] locals { q } { [ q q ] } locals { q } { [ q q ] }` and so on: each step
doubles the type. The check stops after 10,000,000 visits to a part of a type.
Way out: split the word.

## Way

The first kind has a type error by names: the call is made on a stack that the
quotation does not fit. A report could say so, in place of one about the
compiler. For the second, erasure could move the local above the values that the
quotations agree on, as it does for a call that reaches it; that needs the types,
which erasure does not have. Letting a refusal steer the search was left out of
`dec.locals-placement-check`.

## Acceptance criteria

- Each program above is accepted and gives the answer its names mean, or is
  refused with a report that names the cause in the source.
- No planted program of `FirthPlacementTest.lean` is passed.
