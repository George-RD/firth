---
id: dec.quotation-parameter-rows
nodes: [firth.language.types, firth.toolchain.elaborator]
status: accepted
related: [dec.real-software-direction, dec.type-system-specification, dec.closed-effect-under-locals, dec.agent-development-rules]
date: 2026-12-21
---
# The row of a quotation type that names none, and running a quotation on it

Approved by the coordinator under the delegation in
`dec.real-software-direction`. It amends section 5 of that decision and the
first criterion of `todo.quotation-typed-parameters`.

Amended on 2026-12-26: point 8 says what a call reaches where a quotation leads
to another row or passes values on, and point 9 lets an `if` choose between
quotations that take different numbers of values. So the program that was
`examples/programs/refused/nested-quotation-result.firth`, expected to be
refused with `firth.elaboration.untracked-local`, is valid and now runs, as
`chosen-quotation.firth`: `5 3` leaves `11`. The amendment is approved when the
pull request that makes it is merged.

## Context

Section 5 says that a stack effect may name a quotation type, and that one
with no row uses the word's row variable. That is right for an input: in

```
: each (forall ρ; ρ xs:Seq Int f:[ x:Int -- ] -- ρ)
```

`f` runs on the caller's stack, may use what lies there and must leave it as
it was. It is wrong for an output. In

```
: adder (forall ρ; ρ n:Int -- ρ f:[ x:Int -- y:Int ]) locals { n } { [ n prim + ] };
```

the quotation returned runs on any stack, but with the word's row its type
would say that it runs only on the stack `adder` was called on. In `xs 5 adder
map-int` that stack has `xs` on top. `map-int` takes `xs`, so when it runs the
quotation `xs` is no longer there, and the call would be refused.

A second question follows from the first. `f` has the type `[ρ Int -> ρ]`
with `ρ` fixed, so the kernel lets the body of `each` run it only when the
stack is exactly the caller's stack and one `Int`. A body has its own values
and locals on the stack at that point.

## Decision

1. **An input** quotation type with no row takes the word's row. In a word
   with no row it runs on the empty stack, as the word does.
2. **An output** quotation type with no row takes a row of its own, one for
   each output, bound at the word. The quotation runs on any stack.
3. A quotation type **inside another** with no row takes the row of the one
   around it.
4. A row written in a quotation type is bound by the word's `forall` like
   any other, comes first on its side, and is on both sides or on neither.
   Where the word binds two or more rows, an input quotation type has to
   name its row (`firth.syntax.ambiguous-quotation-row`).
5. No higher-rank rows are added: every row is bound at the word.
6. **A quotation at the word's row is anchored**: erasure tracks it, through
   locals, `dup`, `swap`, `compose` and the quotations that run it. Before
   an item runs one (`call`, `dip`, `if`, or a word given one for a
   parameter at that word's row), erasure moves the values between what the
   item takes and the caller's stack to the top, runs the item beneath them
   with `dip`, and moves what it left back above them. So does a call of a
   word that returns a quotation at its own row: the quotation could
   otherwise run only on the stack of that moment, locals included. If the word
   leaves another row, that stack may be the right one, as in `[ 1 prim + ] tee
   ap`, where `tee` runs a quotation and returns it. Such a word is called where
   it stands first, and on the caller's stack where the checker refuses that.
7. `compose` runs nothing, but what it makes runs one of its two quotations
   with values of the other's below. Where that one is anchored, erasure
   first wraps it in a quotation that moves those values. The same wrap is
   used where an anchored quotation takes fewer values than will lie above
   the caller's stack when it runs: one branch of an `if` whose other branch
   takes more, and a quotation given to a word that declares a value it does
   not take, or given with another that takes more.
8. A quotation given to a word may take values below the ones the word
   declares. The call then reaches those values too, so an unused local lying
   among them is moved out of the way first.
   A quotation that the given one leaves can reach them too, and so can one
   that runs on a row between, and a word whose output row is not its own
   leaves more or fewer of them. A quotation can also pass values on without
   taking them: `[ ]` fits `f:[ ρ -- ρ2 x:Int ]`, `ρ2` is then `ρ` without its
   top value, and the word has that value as `x`. So a call reaches what the
   quotations take and what lies in an output that they declare and do not
   leave themselves. Until 2026-12-26 erasure counted only the values that the
   given quotation takes, and gave a later local the value of its neighbour. It
   works the rest out from the effects of the quotations given: one that is
   declared `[ ρ1 a -- ρ2 b ]`, takes `t` values and leaves `l`, and is run
   where `ρ1` is `h` values higher than the caller's stack, reaches
   `t + max(|b| - l, 0) - |a| - h` values of it (`spec/surface/syntax.md`,
   section 5).
9. Erasure keeps what it knows of each quotation that a quotation leaves, from
   the declared type or from the body, so one returned by a parameter, by a
   literal quotation or by an `if` is run like any other. Valid programs are
   still refused in the cases below, and where only a mix of the choices that
   the search makes for the whole word (`spec/surface/syntax.md`, section 5.1)
   would do. Where the two branches of an `if` leave quotations that change
   the depth alike, the one chosen counts as the one that takes more values,
   and where only one of them never returns, as one that changes the depth as
   the other does and takes what the deeper one takes. It runs up to where it
   stops, so it has to find its values.
   If the other one runs a quotation that the word was given, the `if` is
   refused. The effect of a quotation that a body finds on the stack, as in
   `[ call ]`, is not known. Neither is that of a returned quotation whose type
   takes a quotation, `h:[ ρ2 k:[ ρ2 -- ρ2 ] -- ρ2 ]`: it can run the one it
   takes, and its declared type then says nothing of the values reached below.
   Nor is that of the quotations that such a one leaves. What is not known is
   never read as a count: no value is moved out of the way of a quotation of
   unknown reach, except above the caller's own row, which nothing may touch,
   and after it has run nothing is known of the values left
   (`spec/surface/syntax.md`, section 5.1). The effect of an input whose type
   names two rows is not known either: once `call` has run one, no local can be
   used, while after a word like `ap` erasure goes by what the type takes and
   leaves above the two rows (`todo.chosen-quotation-depths`).
   A quotation left by another is not wrapped as in point 7: if it runs a
   quotation the word was given, it has to take exactly the values its declared
   type gives it (`todo.returned-quotation-inputs`).

## Consequences

- A word that returns a quotation that runs one it was given, like
  `f g compose`, has to name the row: `h:[ ρ x:Int -- ρ y:Int ]`. With no row
  it is refused at its declaration (`firth.type.declared-effect-mismatch`),
  and the report says to write the row. This is the cost of point 2: with the
  word's row for every output this word would need no row, but `adder` would
  be refused.
- The author never moves values out of a quotation's way. The cost is
  stated in `examples/programs/README.md` and proved for the moves
  themselves (`anchoredProgram_correct`, `src/elaborator/Firth/ErasureMoves.lean`):
  4 kernel steps for each value moved and 1 for each result put back.
- `dec.closed-effect-under-locals` stands. A word with no row declares that
  it takes the whole stack, so a value below its inputs is still the
  author's error. A quotation at the word's row declares that the caller's
  stack lies below its inputs, and the body's own values are not part of it.
- Marking too much as anchored is safe: an anchored item has a known effect
  that keeps the stack below it, so it cannot tell that values were moved.
  The checker types the program erasure gives, whatever erasure tracked.

## Alternatives rejected

- **The word's row for outputs too**, as section 5 read. It refuses `adder`
  above in every caller that has a value on the stack.
- **Refuse a call with values in the way, and let the author move them.**
  Cheaper to build, but locals are not values the author can see, so the
  report would be about a stack the source does not show, and every loop
  over a callback would be written with `dip`.
- **Pack the values with `quote` and `compose`** instead of moving them one
  by one. About three more kernel steps and an allocation for each call. Its
  one gain is that the depth of `dip` does not grow with the values moved.
