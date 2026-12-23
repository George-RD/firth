---
node: firth.language.surface
status: done
created: 2026-12-22
---

## Goal

A sequence literal may hold any literal data, not only integers or Booleans.

## State

Done: `spec/surface/syntax.md` section 1 has the rule. `{ }` alone stays
refused, with `prim seq.empty` as the hint, because a literal says its own type;
within another literal the elements beside it say it. Records and variants have
no literal, since `R.pack` and `V.c` make them in as many words. The examples
are in `examples/programs/sequence-literals.firth` (`colours`, `colour`, `board`,
`vowels`), and the planted cases in `src/elaborator/FirthParserTest.lean` and
`examples/programs/refused/`.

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
