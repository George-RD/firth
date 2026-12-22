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

Erasure lengthens a quotation given to a word directly
(`dec.quotation-parameter-rows` point 7) by wrapping the value on the stack.
Here the value does not exist until the outer quotation runs, so the outer
quotation's body has to be erased against the type that is expected of it.

The way out today is to name the value and put it back first:
`[ drop [ locals { x } { x b f call drop } ] ]`.

## Acceptance criteria

- `a` above is accepted; `5 [ 0 prim < ] a` leaves `5`.
- So is an `if` with `[ [ b f call drop ] ]` and `[ [ drop 5 ] ]` as branches.
- `check_locals_erasure.py --callbacks` generates both.
