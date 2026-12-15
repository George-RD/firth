---
node: firth.language.types
status: open
created: 2026-12-15
---

## Goal

A word or a declared type is written once and used at several types
(`dec.real-software-direction` section 5, work order line 8; roadmap R3).

## Acceptance criteria

- A word may bind type variables in its `forall`, beside its row. A call
  instantiates them from the types at the call, with a diagnostic when they
  cannot be determined or conflict.
- Each instantiation is one dictionary word (monomorphisation), with a
  stable, documented name and digest, so kernel word types still quantify
  rows only and proof records can name an instance.
- A declared type may take type parameters (`Option T`, `Result T E`,
  `Pair A B`), instantiated the same way.
- A type variable may stand for any data type. A linear argument is refused
  where the word duplicates or drops the value, with a diagnostic.
- Recursion at the same instance works; polymorphic recursion at a growing
  type is refused with a diagnostic, not a loop.
- Examples with hand-written expected results: `map`, `fold`, `filter` over
  `Seq T` used at `Int`, `Text` and a record; `Option T` and `Result T E`
  used at two types each. Refused cases for each diagnostic.
- The docs describe it (S7 inputs, said in the PR).

## Traceability

`dec.real-software-direction` section 5. Replaces `todo.generic-types` as the
working todo (its flat-erasure criteria no longer apply). Needs
`todo.quotation-typed-parameters` and `todo.first-class-data`.
