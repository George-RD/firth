---
node: firth.toolchain.elaborator
status: open
created: 2026-12-22
---

## Goal

A quotation held in a local, whether it was written there or a word returned it,
can be run on more than one stack and given to more than one word.

Done (`dec.quotation-in-locals`): uses that lie above different values run on one
stack, with those values moved away and back. `both`, `twice` and `returned` in
`examples/programs/reused-quotation.firth` are accepted, on the VM and the
reference interpreter, and a quotation whose type names the word's row still
runs only there.

What remains is refused, the first two with `firth.type.quotation-two-stacks`,
the third with `firth.type.occurs-check` and the last with
`firth.type.quotation-input-mismatch`:

```
: used-then-returned (forall ρ; ρ x:Int -- ρ y:Int f:[ a:Int -- b:Int ])
  [ 1 prim + ] locals { x q } { x q call q };
: returned-twice (forall ρ; ρ -- ρ f:[ a:Int -- b:Int ] g:[ a:Int -- b:Int ])
  [ 1 prim + ] locals { q } { q q };
: left-twice (forall ρ; ρ -- ρ a:Int b:Int)
  [ adder ] locals { q } { 1 5 q call call 2 6 q call call };
: some-seq (forall ρ T; ρ x:T -- ρ xs:Seq T)
  prim seq.empty swap prim seq.push;
: two-types (forall ρ; ρ -- ρ a:Seq Int b:Seq Text)
  [ some-seq ] locals { q } { 1 q call "a" q call };
```

The first two need two stacks for one quotation. The way out is to write it again
in place of one use, or to call again the word that returned it. In the third the
quotations that `q` leaves need two stacks, and no local holds them. The way out
is to name each one, as `left-twice` in `examples/programs/reused-quotation.firth`
does, or to write `[ adder ]` at each use. In the last `q` needs two types of
value, as local quotations are not generalised. The way out is to write it again
for the other type.

The same is refused for a quotation that a word returned, which has no text to
copy: `3 adder locals { q } { 1 q call q }`. The way out is to call the word again.

The search for the locals to run on one stack does not try every choice, so it can
refuse a word that another choice makes acceptable, and then name two uses that
are not to blame (`dec.quotation-in-locals` has the numbers).

The search also takes long with some dozens of held quotations, whether the word
is accepted or refused. Measured examples, in processor time: `x q call drop` for
each and then for each again, with one also returned, takes 4 to 5 s with 24 held,
about 14 s with 32 and 79 to 100 s with 48. `x [ q call ] call x [ q call ] call
prim + prim +` for each is accepted in 5 to 7 s with 24, and with 48 it is refused
after 111 s at a limit of the compiler, the longest of these. Other shapes can take
longer: one made to be slow took 20 s with 24. Memory grows too: `x q call` for each and then for
each again, the results left on the stack and one also returned, takes 93 MB with
12 held, 376 MB with 24, 916 MB with 32 and 4,032 MB with 48, where main refused
it in 62 MB before this work.

Parking many locals at once, which saves most of these checks in other words, does
not see a use inside a quotation, such as `[ q call ]`. What is needed is a limit
on the work of the search, so that a refusal costs a bounded time and memory.

A quotation whose effect erasure does not know, such as one chosen by an `if`
whose branches leave quotations of different effects, or one that never
returns, is not covered by the first part either (`todo.chosen-quotation-depths`).

Two smaller faults, found in the review of the pull request that added the search:

- A report of `firth.type.quotation-two-stacks` that comes from a call keeps that
  call's sentence, which speaks of the called word's own quotation and does not
  show the other use of the local. The code and the hint are right.

      : apply (forall ρ; ρ x:Int f:[ x:Int -- y:Int ] -- ρ y:Int) call ;
      : accept (forall ρ ρ1; ρ ref:[ ρ1 x:Int -- ρ1 y:Int ] f:[ ρ1 x:Int -- ρ1 y:Int ] -- ρ)
        drop drop ;
      : a (forall ρ ρ1; ρ x:Int ref:[ ρ1 x:Int -- ρ1 y:Int ] -- ρ y:Int)
        [ 1 prim + ] locals { x ref q } { x q apply ref q accept } ;

- `spec/surface/syntax.md` section 5 says that the search ends at once at an error
  between two known values of different types. It does so for the inputs of a
  primitive or a word and for a declared effect, not for a quotation's inputs
  (`firth.type.quotation-input-mismatch`), where it goes on and gives the same
  report.

## Acceptance criteria

- `used-then-returned`, `returned-twice`, `left-twice` and `two-types` are
  accepted where the quotation is written in the word: it is copied at such a
  use. On the VM and the reference interpreter the first leaves `6` and a
  quotation that adds 1 for `5`, the second two that add 1, the third `6 8` and
  the last `[1] ["a"]`.
- A word that would grow past a stated size by such copies is refused with a
  report that names the local. There is no fall-back to another form.
- `3 adder locals { q } { 1 q call q }` is accepted too and leaves `4` and a
  quotation that adds 3. If copying the text does not cover it, this stays open
  or moves, with its way out, to a todo of its own before this one closes, and
  row R3 of the roadmap keeps naming it.
- A word that needs parking is not refused because of the choices tried, or the
  words refused so have a todo of their own.
- The work of the search has a stated limit, so that a refusal costs a bounded
  time and memory.
- The report for `a` above names both uses of `q`, and section 5 and the search
  agree on where the search ends.
- A decision says what the copy means for section 2.2 of
  `spec/types/type-system.md`, which does not generalise local quotations.
- No program accepted before changes its result. One that needs no parking
  keeps its cost, and one that is parked today may only get cheaper.
