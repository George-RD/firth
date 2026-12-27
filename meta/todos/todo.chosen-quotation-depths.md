---
node: firth.toolchain.elaborator
status: open
created: 2026-12-22
---

## Goal

Some valid programs run a quotation whose effect erasure does not know. They are
refused, which is safe, but the reports mislead. The kinds below are those that
random programs and reviews have found. There may be others.

To find the way out, look for what the body does. The codes are those met so far,
without `firth.elaboration.` for `untracked-local` and `firth.type.` for the rest.

| The body | Code | Way out | Section |
| --- | --- | --- | --- |
| **uses a local, or names values, after a `call`** | | | |
| of an input `g:[ ρ -- ρ2 ]` | `untracked-local`, `stack-underflow` | `ap` for `call` | 5 |
| of a returned quotation that takes one | `untracked-local`, `stack-underflow` | `ap` for `call`, or the local first | 8 |
| of what an `if` chose from one that never returns and one that runs on the caller's stack | `untracked-local`, `stack-underflow` | `ap` for `call` | 12 |
| of a quotation that runs one it finds on the stack | `untracked-local`, `stack-underflow`, `quotation-input-mismatch` | no `[ call ]` | 4 |
| or a word that passes on values it was given | `stack-underflow` | the local first | 7 |
| **chooses between two quotations** | | | |
| with an `if`, one of them running an input of the word | `branch-mismatch` | let it take what the other takes | 1 |
| with an `if`, one of them returned by a word | `callback-mismatch`, `branch-mismatch`, `quotation-input-mismatch`, `untracked-local` | `[ .. ap ]` around the returned one | 2 |
| with a word, one of them returned by a word | `callback-mismatch` | `if` for the word | 2 |
| with a word, one of them `[ stop ]`, and names the result | `callback-mismatch` | `if` for the word, or no name | 3 |
| of which neither returns | `untracked-local` | `ap`, or another order | 13 |
| **has an `if` or a `match` whose branches run in place** | | | |
| and one runs a returned quotation that leads to another row | `untracked-local` | `either`, or the branches in quotations | 6 |
| and one leaves a stack of unknown depth | `untracked-local`, `stack-underflow` | give the quotation in the one that leaves it | 9 |
| and one has operations after `stop` | `branch-mismatch`, `match-arm-input`, `stack-underflow` | nothing after `stop` | 11 |
| and one is `[ stop ]` beside one that puts values above a local | `branch-mismatch` | the `if` in a quotation | 14 |
| **gives a word two quotations** | | | |
| that lead to another row and back, with a value above | `callback-mismatch`, `quotation-compose-mismatch`, `branch-mismatch` | the value after, or `dip` | 10 |
| one tied to a stack, one that runs one it finds | `quotation-two-stacks`, `untracked-local`, `callback-mismatch`, `quotation-input-mismatch`, `quotation-compose-mismatch`, `occurs-check` | no `[ call ]` | 15 |
| **uses a quotation in a local twice**, on two stacks | `quotation-two-stacks` | write it out twice | 16 |

The words below that are used and not declared are

```
: ap (forall ρ ρ2; ρ f:[ ρ -- ρ2 ] -- ρ2) call ;
: chain (forall ρ ρ2 ρ3; ρ f:[ ρ -- ρ2 ] g:[ ρ2 -- ρ3 ] -- ρ3) locals { f g } { f ap g ap } ;
: same (forall ρ ρ2; ρ f:[ ρ2 -- ρ2 ] -- ρ g:[ ρ2 -- ρ2 ]) ;
: stop (forall ρ ρ2; ρ -- ρ2) stop ;
: halt-one (forall ρ ρ2; ρ x:Int -- ρ2) 9223372036854775807 1 prim + stop ;
: halt-two (forall ρ ρ2; ρ x:Int y:Int -- ρ2) 9223372036854775807 1 prim + stop ;
```

A name in brackets is one in `KINDS` of `check_locals_erasure.py`, whose
`--rows` campaign counts the refusals of that kind and fails on any other.

### 1. An `if` that chooses beside a quotation the word was given

Since 2026-12-26 an `if` may choose between two quotations that take different
numbers of values, if both change the depth alike: `x c [ f ] [ [ ] ] if call`
is accepted. One case is left. A quotation that runs one the word was given is
tied to the caller's stack, so the other cannot take more values than it:

```
: w (forall ρ; ρ a:Int b:Int c:Bool f:[ x:Int -- y:Int ] -- ρ r:Int s:Int)
  locals { a b c f } { a b c [ [ f call ] ] [ [ swap ] ] if call } ;
```

This gives `firth.type.branch-mismatch`. The way out is to let the first take
what the second takes: `[ [ locals { x y } { x y f call } ] ]`. Without the
quotations inside, `a b c [ f call ] [ swap ] if` is accepted.

### 2. A quotation written out, chosen beside a returned one

```
: with (forall ρ ρ2; ρ f:[ ρ -- ρ2 ] g:[ ρ2 -- ρ2 ] -- ρ2 h:[ ρ2 -- ρ2 ]) swap dip ;
: either (forall ρ ρ2; ρ c:Bool f:[ ρ -- ρ2 ] g:[ ρ -- ρ2 ] -- ρ2) if ;
: p (forall ρ; ρ i:Int c:Bool -- ρ x:Int y:Int z:Int)
  locals { i c } { 5 c [ 7 [ 3 prim + ] ] [ [ 7 ] [ 4 prim + ] with ] either ap i } ;
```

This gives `firth.type.callback-mismatch`. The compiler accepted it before
2026-12-26. The way out is `if` in place of `either`.

An `if` is refused too where the one that a word returned runs on the caller's
stack, as those of `tee`, `with` and `five` do, and the one written out takes more
values:

```
: tee (forall ρ ρ2; ρ f:[ ρ -- ρ2 ] -- ρ2 g:[ ρ -- ρ2 ]) locals { f } { f ap f } ;
: five (forall ρ ρ2; ρ n:Int f:[ ρ x:Int -- ρ2 ] -- ρ h:[ ρ x:Int -- ρ2 ]) locals { n f } { f } ;
: r (forall ρ; ρ a:Int c:Bool i:Int -- ρ x:Int i:Int)
  locals { c i } { [ c [ [ 1 prim + ] ] [ [ ] tee ] if ] ap ap i } ;
```

This gives `firth.type.callback-mismatch`, with `call ap` in place of `ap ap`
`firth.type.quotation-input-mismatch`, and with `call call`
`firth.elaboration.untracked-local`. `c [ 7 [ ] five ] [ [ prim - 3 ] ] if ap i`
gives `firth.type.branch-mismatch`. So it is where the one written out never
returns, as `[ halt-two ]`. The compiler accepted `r`, and some larger words of
this kind, before 2026-12-26.

The way out is to run the returned one inside a quotation that is written out,
and to run the result with `ap`:

- `[ c [ [ 1 prim + ] ] [ [ [ ] tee ap ] ] if ] ap ap i`
- `c [ [ 7 [ ] five ap ] ] [ [ prim - 3 ] ] if ap i`

A local that holds the returned one does not do: `[ h ap ]` is refused as `h` is.

### 3. A word that chooses beside `[ stop ]`, and a name for the result

```
: pickq (forall ρ ρ2; ρ c:Bool f:[ ρ -- ρ2 ] g:[ ρ -- ρ2 ] -- ρ h:[ ρ -- ρ2 ])
  locals { c f g } { c [ f ] [ g ] if } ;
: y (forall ρ; ρ a:Int c:Bool i:Int -- ρ a:Int i:Int)
  locals { c i } { c [ stop ] [ ] pickq locals { h } { h ap } i } ;
```

This gives `firth.type.callback-mismatch`, and so does `{ [ h call ] ap }`. The
compiler accepted both before 2026-12-26. The way out is `if` in place of the word,
`c [ [ stop ] ] [ [ ] ] if locals { h } { h ap } i`, or no name for what the word
returned: `c [ stop ] [ ] pickq ap i`.

### 4. A body that runs a quotation it finds on the stack

`[ call ]` or `[ ap ]` is refused with a value in the way, with a use of a
local after it in a quotation, and with a use after it of a quotation that the
word was given:

| Body | Code |
| --- | --- |
| `7 x f [ call ] call prim -`, after `locals { x f }` | `firth.type.quotation-input-mismatch` |
| `[ 5 [ [ 1 prim + ] ] [ call ] chain i ] call`, after `locals { i }` | `firth.elaboration.untracked-local` |
| `5 [ [ 1 prim + ] [ call ] ap ] same call i`, after `locals { i }` | `firth.elaboration.untracked-local` |
| `60 [ ] [ call ] ap [ p call prim - ] ap i`, after `locals { i p }` with `p:[ ρ -- ρ x:Int ]` | `firth.type.stack-underflow` |

The compiler accepted the last three before 2026-12-26 and gave the right
answer. It did not count what `chain` and `ap` leave, which is nothing in the
first two, and did not know that `ap` runs `p` on the caller's stack.

The way out is to name the quotation, `7 [ x f call ] call prim -`, or to run
it without `[ call ]`: `5 1 prim + i` and `60 [ ] ap [ p call prim - ] ap i`.

### 5. A local after `call` of an input that leads to another row

The effect of an input `g:[ ρ -- ρ2 ]` is not known in the word: nothing says
how much deeper `ρ2` is than `ρ`. After a word like `ap` has run it, erasure
goes by what its type takes and leaves above the two rows (`countedStack`,
`Erasure.lean`). It does not do so for `call`, nor in the body of a quotation,
so a local used after it is refused (`call-away`):

```
: c (forall ρ ρ2; ρ i:Int g:[ ρ -- ρ2 ] -- ρ2 r:Int) locals { i g } { g call i } ;
: d (forall ρ ρ2; ρ i:Int g:[ ρ -- ρ2 ] -- ρ2 r:Int) locals { i g } { [ g ap ] call i } ;
```

Both give `firth.elaboration.untracked-local`. So does a `locals` block that
names what such a `call` left:

```
: e (forall ρ ρ2; ρ g:[ ρ -- ρ2 y:Int z:Int ] -- ρ2 r:Int)
  locals { g } { g call locals { y z } { z y prim - } } ;
```

With two blocks, `g call locals { z } { locals { x y } { x y } }`, where `g`
leaves three values, the code is `firth.type.stack-underflow`, "A `locals` block
or an operation here needs more values than the stack holds", which is false.

The way out is a word like `ap`: `g ap i` and `g ap locals { y z }`.

### 6. A branch in place that runs a returned quotation that leads to another row

The type of the returned `h:[ ρ2 x:Int -- ρ3 ]` does not say how deep a stack it
leaves. Only a quotation that never returns has such a type:

```
: halting (forall ρ ρ2 ρ3; ρ -- ρ h:[ ρ2 x:Int -- ρ3 ]) [ halt-one ] ;
: t (forall ρ; ρ x:Int c:Bool i:Int -- ρ x:Int i:Int)
  locals { c i } { c [ halting ap ] [ ] if i } ;
```

This gives `firth.elaboration.untracked-local`, and so do the arms of a `match` and
`c halting [ ] pickq same call i`. The compiler accepted all three before
2026-12-26. The way out is `either` in place of `if`, the branches in quotations,
`c [ [ halting ap ] ] [ [ ] ] if ap i`, or `ap` in place of `same call`.

### 7. Names for values that a returned quotation passes on

The type of an input can say that a quotation takes values that it only passes
on. Where the one given is a returned one that takes a quotation, erasure does not
count those as left:

```
: with-two (forall ρ ρ2; ρ a:Int b:Int h:[ ρ a:Int b:Int k:[ ρ a:Int b:Int -- ρ a:Int b:Int ] -- ρ2 ] -- ρ2)
  [ ] swap call ;
: s (forall ρ; ρ i:Int -- ρ x:Int y:Int z:Int)
  locals { i } { 7 8 runner with-two locals { a b } { i a b } } ;
```

with `runner` as below gives `firth.type.stack-underflow`, though the 7 and the
8 are there. So did the compiler before 2026-12-26. The way out is to use the
locals before the call: `i 7 8 runner with-two`.

### 8. A local after a returned quotation that takes a quotation

The type of `h:[ ρ2 k:[ ρ2 -- ρ2 ] -- ρ2 ]` does not say what the quotation
reaches when it runs, as that depends on the one it is then given. So its effect
is not known, nor is that of the quotations that it leaves (`takes-quotation`):

```
: runner (forall ρ ρ2; ρ -- ρ h:[ ρ2 k:[ ρ2 -- ρ2 ] -- ρ2 ]) [ call ] ;
: w (forall ρ; ρ i:Int -- ρ r:Int s:Int)
  locals { i } { 9 [ 1 prim + ] runner call i } ;
```

This gives `firth.elaboration.untracked-local`; larger words can get
`firth.type.stack-underflow`. Until 2026-12-27 it was accepted and right, but the
same rule gave wrong answers where the quotation given takes more than its declared
values. The way out in a word's body is `ap` in place of
`call`: `9 [ 1 prim + ] runner ap i`. In a quotation `ap` is refused too, and the
way out is to use the local before: `i 9 [ 1 prim + ] runner call swap`.

### 9. A branch that leaves a stack of unknown depth

After a word like `ap` has run `[ call ]`, or `twice-led` a quotation that it
was not given but finds on the stack, erasure does not know how many values are
left. Such a branch of an `if` cannot be compared with the other
(`unknown-branch`):

```
: twice-led (forall ρ ρ2 ρ3; ρ f:[ ρ -- ρ2 g:[ ρ2 -- ρ3 ] ] -- ρ3) ap ap ;
: v (forall ρ; ρ i:Int c:Bool -- ρ r:Int s:Int)
  locals { i c } { 9 c [ 1 prim + ] [ [ 1 prim - ] [ ] twice-led ] if i } ;
```

This gives `firth.elaboration.untracked-local`; larger words can get
`firth.type.stack-underflow`. Here `[ ]` leaves the quotation that `twice-led`
then runs, which was there before the call. Without
an `if` the same is refused in a quotation:
`[ 5 [ 1 prim + ] [ ] twice-led ] call i`. The way out is to give the quotation
in the one that leaves it: `[ [ 1 prim - ] ] twice-led`, and
`[ 5 [ [ 1 prim + ] ] twice-led ] call i`.

### 10. A value above two inputs that lead to another row and back

```
: back (forall ρ ρ2; ρ f:[ ρ -- ρ2 ] g:[ ρ2 -- ρ ] -- ρ) swap dip call ;
: q (forall ρ ρ2; ρ f:[ ρ -- ρ2 ] g:[ ρ2 -- ρ ] -- ρ x:Int) locals { f g } { 9 f g back } ;
```

`f` runs on the caller's stack, so the 9 has to be moved out of its way. How far
`f` and `g` reach is not known, so it is not. This gives
`firth.type.callback-mismatch`, in a quotation
`firth.type.quotation-compose-mismatch`, and in a branch of an `if`
`firth.type.branch-mismatch`. The compiler accepted it before 2026-12-26. The way
out is to push the value after the call, `f g back 9`, or to put the call in
`dip`, `9 [ f g back ] dip`.

### 11. Operations after a word that never returns

In a quotation or a branch, the operations after a word that never returns count
as if they ran. Where they take more values than there were, it takes values
that the other branch does not:

```
: w (forall ρ; ρ c:Bool -- ρ r:Int)
  locals { c } { [ c [ 5 ] [ stop drop drop 1 ] if ] call } ;
```

This gives `firth.type.stack-underflow`. In a branch of a word's body, as in

```
: z (forall ρ; ρ a:Int s:Shape -- ρ a:Int)
  Shape match { round [ drop stop drop drop ] flat [ ] } ;
```

with `variant Shape { round flat }`, a `match` gives `firth.type.match-arm-input`,
an `if` `firth.type.stack-underflow`, and an `if` in a quotation in a branch,
`c [ [ c [ stop drop drop ] [ ] if ] ap ] [ ] if i`, `firth.type.branch-mismatch`.
The compiler accepted all of these before 2026-12-26. The way out is to write
nothing after the word that never returns: `[ stop ]`.

### 12. A quotation that never returns and takes more than one tied to a stack

Where one of two quotations never returns, what is chosen takes as many values as
the deeper one. One that has to run on the caller's stack cannot take more than it
does (`stops-deeper`):

```
: held (forall ρ ρ2; ρ f:[ ρ -- ρ2 ] -- ρ h:[ ρ -- ρ2 ]) ;
: n (forall ρ; ρ a:Int c:Bool i:Int -- ρ a:Int i:Int)
  locals { c i } { c [ [ drop stop ] ] [ [ [ ] held drop ] ] if call i } ;
```

So it is where the one tied to that stack is the one that never returns, and takes
fewer values: `c [ [ stop ] held ] [ [ 1 prim + ] ] if call i`.

Both give `firth.elaboration.untracked-local`; larger words can get
`firth.type.stack-underflow`. The compiler before 2026-12-26 refused these two as
well, but accepted them with a word like `same` before the `call`, `same call i`.
What it gave was right only where the values taken do not show: with
`[ halt-one ]` in place of `[ drop stop ]` it read the local. The way out is `ap`
in place of `call`, after `same` too. Where a word returned the other one, see
section 2.

### 13. Two that both never return

Where neither of two quotations returns and they change the depth by different
amounts, nothing says what the two do to it. So an `if` or a `match` with one
branch that returns and two that do not goes by the order of the branches:

```
: j (forall ρ; ρ a:Int b:Int i:Int -- ρ a:Int b:Int i:Int)
  locals { i } { i 0 prim < [ ] [ i 1 prim < [ halt-one ] [ halt-two ] if ] if i } ;
```

This gives `firth.elaboration.untracked-local`, and with `[ halt-one ]` first,
`[ ]` second and `[ halt-two ]` last it is accepted. So does a branch in which a
word chooses, beside a branch that changes the depth, or in a quotation,
`[ c [ halt-two ] [ halt-two ] either ]`, as the depth that `either` leaves is not
known, and

`[ ] [ c [ halt-one ] [ stop ] if ] locals { g h } { [ c h g if ] } same call i`.

The compiler refused `j` before 2026-12-26 too. It accepted the last body, and
gave the wrong answer for it, and accepted the one with `either` beside a branch
whose depth it miscounted. The ways out are the branch that returns between the
other two, the choice in a quotation run with `ap`, `[ .. if ] ap i`, `if` in
place of `either`, and `ap` in place of `same call`.

### 14. A branch in place that never returns, beside one that puts values above a local

The branches of an `if` run beneath the locals that are still to be used, unless
they use them. So the type of a branch that never returns can end in such a
local, where the other has something else (`stops-in-place`):

```
: o (forall ρ; ρ d:Int -- ρ u:Unit v:Unit d:Int)
  unit swap locals { d } { 1 2 prim < [ stop ] [ locals { u } { u u } ] if d } ;
```

This gives `firth.type.branch-mismatch`; before 2026-12-26 it was refused with
`firth.elaboration.untracked-local`. The way out is to put the `if` in a
quotation: `[ 1 2 prim < [ stop ] [ locals { u } { u u } ] if ] call d`.

### 15. A quotation tied to a stack, given with one of unknown reach

A quotation held in a local and run on two stacks is run on the lower one, and
one that the word was given on the caller's stack, with
the values above it moved away. If the word is also given a quotation of unknown
reach, that one might take the values moved, so they are not (`unknown-reach`):

```
: both (forall ρ; ρ f:[ ρ -- ρ ] g:[ ρ -- ρ ] -- ρ) locals { f g } { f call g call } ;
: u (forall ρ; ρ i:Int -- ρ r:Int s:Int)
  locals { i }
  { [ [ i prim + ] locals { q }
      { 5 q call 7 q [ [ 2 prim * ] [ call ] call ] both } ] call } ;
```

This gives `firth.type.quotation-two-stacks`. Main accepted it before and gave
the right answer. Larger words can get `firth.elaboration.untracked-local`,
`firth.type.callback-mismatch`, `firth.type.quotation-input-mismatch` or
`firth.type.occurs-check`. So it is with an input of the word, in a quotation and
in a word's body after a call that leaves a stack of unknown depth:

```
: on-both (forall ρ; ρ f:[ ρ x:Int -- ρ x:Int ] g:[ ρ x:Int -- ρ x:Int ] x:Int -- ρ y:Int)
  locals { f g x } { x f call g call } ;
: k (forall ρ; ρ f:[ ρ x:Int -- ρ y:Int ] -- ρ a:Int b:Int)
  locals { f } { [ 3 f [ [ 2 prim * ] [ call ] call ] 5 on-both ] call } ;
: l (forall ρ; ρ f:[ ρ x:Int -- ρ y:Int ] -- ρ a:Int b:Int)
  locals { f }
  { 3 [ [ 1 prim + ] [ call ] call ] ap f [ [ 2 prim * ] [ call ] call ] 5 on-both } ;
```

`k` gives `firth.type.quotation-compose-mismatch`, and `l`
`firth.type.callback-mismatch`. In a word's body, before any such call, all three
are accepted: nothing can take a value of the caller's row, so the reach has a
bound there. The way out is to write the second quotation without `[ call ]`:
`7 q [ 2 prim * ] both`.

### 16. A quotation in a local run on one stack and left for another

When the checker refuses a word, erasure searches among choices that it makes
for the whole word: on which stack each local's quotation runs, and whether
calls are made on the caller's stack or where they stand. Some words need a mix
that is not tried:

```
: m (forall ρ; ρ -- ρ r:Int)
  6 2 1 prim < [ [ ] locals { a } { a call a } ] [ [ drop 7 ] ] if drop ;
```

`a` runs on the 6, and the other branch leaves a quotation that takes the 6, so
both need `a` to have the 6 below it. This gives
`firth.type.quotation-two-stacks`. Before 2026-12-26 the compiler accepted a few
larger words of this kind, with a `match` or with a returned quotation used
twice, and gave the right answer: 2 in 23,200 words of a random campaign. The
way out is to write the quotation out at both its uses, `[ [ ] call [ ] ]`.

## Acceptance criteria

- Each word and body above is accepted. For `x` = 5 and `f` = `[ 1 prim + ]`,
  `7 x f [ call ] call prim -` leaves `1`. For `i` = 2 the next two bodies of
  that section leave `6 2`, and the last one `53 2` with `p` = `[ 7 ]`.
- `m` leaves `6`.
- `2 w` leaves `10 2`, `2 true v` leaves `10 2` and `2 false v` leaves `8 2`, and
  `2 u` leaves `7 18`. With `[ 1 prim + ]` given, `k` leaves `3 12` and `l` `4 12`.
- `4 [ 1 prim + 5 ] [ drop 2 prim * ] q` leaves `10 9`, `100 true p` leaves
  `5 10 100` and `100 false p` leaves `5 11 100`, and `2 s` leaves `2 7 8`.
- `4 true 2 r` leaves `5 2` and `4 false 2 r` leaves `4 2`. `7 false 2 t` leaves
  `7 2`, `4 false 2 y` leaves `4 2`, `4 5 -2 j` leaves `4 5 -2`, and `5 z` leaves
  `5` for `flat`. For `true`, `t` traps with `7`, the largest integer and `1` on the
  stack.
- `4 false 2 n` leaves `4 2`, and `3 o` leaves `unit unit 3` where the test is
  `2 1 prim <`.
- `2 [ 8 ] c` and `2 [ 8 ] d` leave `8 2`, and `[ 9 4 ] e` leaves `-5`.
- A program that is still refused for a quotation of unknown effect says so,
  names the `if` or the body it comes from, and gives the way out.
- `KINDS` in `check_locals_erasure.py` is empty, and `--rows` passes.
