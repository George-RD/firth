---
node: firth.toolchain.elaborator
status: open
created: 2026-12-25
---

## Goal

A quotation held in a local can be used in two ways that need two types, also where it
has no text that can be written again at the use.

`dec.quotation-copies` writes a quotation again at such a use, where the word itself
writes it and all the locals in it are in scope. These have no such text and are
refused, with `firth.type.quotation-two-stacks`:

```
: adder (forall ρ; ρ n:Int -- ρ f:[ x:Int -- y:Int ])
  locals { n } { [ n prim + ] };
: from-word (forall ρ; ρ -- ρ y:Int f:[ a:Int -- b:Int ])
  3 adder locals { q } { 1 q call q };
: out-of-scope (forall ρ; ρ x:Int -- ρ y:Int f:[ a:Int -- b:Int ])
  5 locals { n } { [ n prim + ] } locals { x q } { x q call q };
: chosen (forall ρ; ρ c:Bool x:Int -- ρ y:Int f:[ a:Int -- b:Int ])
  locals { c x } { c [ [ 1 prim + ] ] [ [ 2 prim * ] ] if locals { q } { x q call q } };
```

The ways out, each accepted today:

- `from-word`: call the word again, `3 adder locals { q } { 1 q call 3 adder }`.
- `out-of-scope`: put the block inside the other local's,
  `5 locals { n } { [ n prim + ] locals { x q } { x q call q } }`.
- `chosen`: write the `if` again in place of the second `q`.

A possible way for the first is to put the body of the called word in place, with what
it captures in locals of their own. Then the second is covered too.

## Acceptance criteria

- `from-word` is accepted and leaves `4` and a quotation that adds 3.
- `out-of-scope` is accepted, and for `1` leaves `6` and a quotation that adds 5.
- `chosen` is accepted, and for `true 5` leaves `6` and a quotation that adds 1, for
  `false 5` `10` and one that doubles.
- Or a decision says which of them stay refused and why, and their reports name the
  way out.
- No program accepted before changes its result or gets dearer.
