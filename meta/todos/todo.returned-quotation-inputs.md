---
node: firth.toolchain.elaborator
status: open
created: 2026-12-22
---

## Goal

A quotation left by another quotation need not take every value that its
declared type gives it, even if it runs a quotation that the word was given.
Today this is refused with `firth.type.callback-mismatch`:

```
: with (forall ρ; ρ x:Int r:[ x:Int -- q:[ x:Int -- y:Int ] ] -- ρ y:Int)
  locals { x r } { x 6 r call call };
: a (forall ρ; ρ b:Int f:[ x:Int -- z:Bool ] -- ρ r:Int)
  locals { b f } { b [ drop [ b f call drop ] ] with };
```

The inner quotation takes nothing, and `with` declares that it takes an `Int`.
That `Int` would lie between its inputs and the stack that `f` runs on. An
`if` whose branches leave two such quotations of different depths is refused
in the same way, with `firth.type.branch-mismatch` or
`firth.type.quotation-compose-mismatch`.

One that takes more than its declared type gives it is refused too, with the
same code, although the values are there:

```
: b (forall ρ; ρ x:Int f:[ x:Int -- y:Int ] -- ρ r:Int)
  locals { x f } { 22 5 [ drop [ swap 1 prim + swap f call ] ] with prim - };
```

Given to a word directly, `[ swap 1 prim + swap f call ]` is accepted, and so
is the returned one without `f call`.

Erasure lengthens a quotation given to a word directly
(`dec.quotation-parameter-rows` point 7) by wrapping the value on the stack.
Here the value does not exist until the outer quotation runs, so the outer
quotation's body has to be erased against the type that is expected of it.

The way out today for one that takes fewer is to name the value and put it
back first: `[ drop [ locals { x } { x b f call drop } ] ]`. For one that takes
more, do not reach below the declared inputs in a quotation that runs a
quotation the word was given: `22 1 prim + 5 [ drop [ f call ] ] with prim -`.

## Acceptance criteria

- `a` above is accepted; `5 [ 0 prim < ] a` leaves `5`.
- `b` above is accepted; `5 [ 1 prim + ] b` leaves `17` (23 - 6).
- So is an `if` with `[ [ b f call drop ] ]` and `[ [ drop 5 ] ]` as branches.
- `check_locals_erasure.py --callbacks` generates both.
