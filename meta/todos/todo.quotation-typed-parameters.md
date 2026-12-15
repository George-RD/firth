---
node: firth.language.types
status: open
created: 2026-12-15
---

## Goal

A word can declare that it takes a quotation, with the quotation's type
(`dec.real-software-direction` section 5, work order line 8; roadmap R3).
Today a quotation type cannot be written in a stack effect, so a word like
`each` or `fold` cannot be declared, and a local bound to a quotation is
reported as `firth.elaboration.untracked-local`.

## Acceptance criteria

- A stack effect may name a quotation type, `f:[ a:A -- b:B ]`, as an input
  or an output. A quotation type with no row uses the word's row variable:
  the quotation sees the caller's stack below its arguments and must leave
  it as it was. No higher-rank rows are added.
- A quotation literal passed to such a word is checked against the declared
  type, with a diagnostic that names the parameter and the mismatch.
- Erasure reads declared effects, so a local bound to a quotation whose type
  is declared is tracked, and `call` on it type-checks. The
  `untracked-local` report remains only where the type is in fact unknown.
- Linearity: a quotation that captures or consumes a linear value is
  `once`, and the checker enforces that through a parameter as it does
  elsewhere.
- Examples with hand-written expected results: `each`, `fold` and `map-int`
  over `Seq Int` written in Firth and used at two call sites each. Refused
  cases: a quotation of the wrong arity, one that changes the stack below,
  one called twice when `once`.
- `spec/surface/syntax.md` and `dec.type-system-specification`'s description
  agree with what is built; the docs describe it (S7 inputs, said in the
  PR).

## Traceability

`dec.real-software-direction` section 5. Needs `todo.type-expression-trees`.
Carries `todo.composite-quotations` where a quotation handles declared data.
