---
node: firth.language.surface
status: open
created: 2026-12-15
---

## Goal

A program declares records and variants and takes them apart with `match`
(`dec.real-software-direction` section 2, work order line 9; roadmap R1).

## Acceptance criteria

- `record` and `variant` declarations with the syntax, naming rules and
  nominal checks of `dec.typed-records-and-variants`, including recursive
  types (a tree, a list), a record in a sequence, a sequence in a record and
  a record in a quotation. The parser, name reservation and declaration
  checks of closed PRs #261 and #263 are reused where they fit.
- The generated operations `R.pack`, `R.unpack`, `R.f`, `R.set-f` and `V.c`
  lower to the data primitives of `todo.first-class-data`. A record value is
  one stack slot and can be bound to a local.
- `match` on a variant is exhaustive, checks every arm to the same effect,
  and binds the case's fields. A missing or repeated case is a diagnostic
  that names it.
- Declared types are exported and imported with their vocabulary (this
  closes the type re-export item of `todo.language-12-data-and-modules`).
- Diagnostics for every refusal, each with a planted case. An author who
  writes the wrong field name or the wrong case name is told the names that
  exist.
- Examples with hand-written expected results: a record of mixed fields, an
  expression tree evaluated by a recursive word, an `Option` and a `Result`
  used across words. VM and reference agree on each.
- The docs describe it (S7 inputs, said in the PR).

## Traceability

`dec.real-software-direction` section 2, superseding the flat erasure of
`dec.typed-records-and-variants`. Carries the open data part of
`todo.language-12-data-and-modules`. Needs `todo.first-class-data`.
