---
node: firth.language.types
status: done
created: 2026-12-15
---

## Goal

A word is written once and used at several types
(`dec.real-software-direction` section 5, work order line 8; roadmap R3).
Type parameters on declared types use the same instantiation and are
carried by `todo.data-declarations-and-match`.

## Acceptance criteria

- A word may bind type variables in its `forall`, beside its row. A call
  instantiates them from the types at the call, with a diagnostic when they
  cannot be determined or conflict.
- Each instantiation is one dictionary word (monomorphisation), with a
  stable, documented name and digest, so kernel word types still quantify
  rows only and proof records can name an instance.
- A type variable that is not bound in the `forall`, and a type variable
  that no input determines, are stable errors, each with a planted case.
- A type variable may stand for any data type. A linear argument is refused
  where the word duplicates or drops the value, with a diagnostic.
- Recursion at the same instance works; polymorphic recursion at a growing
  type is refused with a diagnostic, not a loop.
- Examples with hand-written expected results: `map`, `fold`, `filter` over
  `Seq T` used at `Int`, `Text` and `Seq Int`. Refused cases for each
  diagnostic. (Uses at a record, and `Option T` and `Result T E`, are
  examples of `todo.data-declarations-and-match`.)
- The docs describe it (S7 inputs, said in the PR).

## Progress

Built (`dec.generic-words`): type variables, their instantiation and reports,
one instance for each choice a program reaches, their names in exports,
the check for growing types, the limits, the docs, and a refused case for each
diagnostic (`examples/programs/refused/generic-*.firth`).

`map`, `fold` and `filter` (`examples/programs/generic-seqs.firth`) take a
sequence of any type of data and use `prim seq.len`, `prim seq.at` and `prim
seq.push` themselves. `generic.firth` uses them at `Int`, `Bool`, `Text` and
`Seq Int`, and `orders.firth` and `sheet.firth` at a record and a variant.

Closed on 24 December 2026: every criterion above is met. The primitives over
`Seq T` that `dec.generic-words` left this todo open for are there. An instance has
its digest in the exports, and proof records name instances: `map.get[Int]` and
`map.put[Int]` in `src/proofs/contracts.json` have a contract each. Work
that is left has todos of its own: `todo.linear-quotation-outputs`, a word that
returns its `^linear` quotation; `todo.data-holding-quotations`, quotations and
linear values in data; and `todo.compiler-linear-captures`, the compiler theorem for
a linear instance. The other limits are decisions of `dec.generic-words`.

## Traceability

`dec.real-software-direction` section 5. Replaces `todo.generic-types` as the
working todo for generic words (its flat-erasure criteria no longer apply;
its criteria for type parameters on declarations moved to
`todo.data-declarations-and-match`). Needs `todo.text-values`,
`todo.type-expression-trees`, `todo.quotation-typed-parameters` and
`todo.first-class-data`, which lands with
`todo.kernel-typing-row-instantiation` as work order line 7.
