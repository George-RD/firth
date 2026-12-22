---
node: firth.toolchain.elaborator
status: open
created: 2026-12-22
---

## Goal

A valid word is refused with `firth.elaboration.untracked-local` when a branch
of an `if` leaves a quotation below it untouched and the other branch replaces
it:

```text
: a (forall ρ; ρ x:Int g:[ x:Int -- y:Int ] c:Bool -- ρ r:Int)
  locals { x g c } { [ 5 ] c [ 1 g call drop ] [ drop [ 6 ] ] if call x prim + } ;
```

The true branch takes fewer values than the false one, so the value below it
(`[ 5 ]`, which takes nothing and leaves one value) passes through.
`branchLeaves` in `src/elaborator/Firth/Erasure.lean` joins that value as an
unknown one, and does not take what is known of it from `rest`. The joined
quotation then has no known effect, and the later `x` is refused. The refusal
is safe: no wrong program is accepted.

Until it is fixed, let the true branch take and leave the value too:
`[ drop [ 5 ] 1 g call drop ]`.

A second valid word is refused, with `firth.type.quotation-input-mismatch` at
the second `call`:

```text
: a (forall ρ; ρ x:Int c:Bool f:[ x:Int -- y:Int ] -- ρ r:Int)
  locals { x c f } { 7 x c [ [ f ] ] [ [ [ 1 prim + ] ] ] if call call prim - } ;
```

`joinValues` forgets everything two quotations leave when the two lists are
not equal. Here only `anchored` differs, on the innermost quotation. Joining
the lists value by value is the likely fix, if it is sound for `anchored` at
every level. This refusal is safe too.

## Acceptance criteria

- The word above is accepted. For `x` = 7 and any `g`, it gives 12 when `c` is
  true and 13 when `c` is false, on the VM and the reference interpreter.
- The second word is accepted. For `x` = 5 and `f` = `[ 2 prim * ]`, it gives
  -3 when `c` is true and 1 when `c` is false, on both.
- `joinValues` still falls back to an unknown value when the effects of the
  two values differ, with a test.

## Traceability

Found in the last review of quotation-typed parameters (PR #279,
`dec.quotation-parameter-rows`), at 44465ab.
