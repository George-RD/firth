---
node: firth.language.surface
status: open
created: 2026-12-22
---

## Goal

A sequence literal may hold any literal data, not only integers or Booleans.

## State

`{ 1 2 }` and `{ true }` are literals. `{ "a" "b" }`, `{ { 1 } { 2 } }` and
`{ }` are refused, so such a sequence is built with `prim seq.empty` and
`prim seq.push`, as in `examples/programs/orders.firth`. The kernel has the
values already (`dec.generic-sequences`).

## Acceptance criteria

- `{ "a" "b" }` is one literal of type `Seq Text`, and `{ { 1 } { } }` one of
  type `Seq (Seq Int)`. Elements of two types are refused as now.
- Whether `{ }` alone takes its type from its use, as `prim seq.empty` does, is
  decided and written down.
- Whether a record or a variant has a literal is decided too, or left out with a
  reason (`firth.syntax.record-literal` refuses `R { ... }` today).
- Hand-written examples on the VM and the reference, and a planted case for each
  refusal.

## Traceability

`todo.data-declarations-and-match`, `dec.generic-sequences`.
