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
- Declared types are exported and imported with their vocabulary. A record
  or variant with a member type imported from another file can itself be
  exported and used by a third file; the records design
  (`dec.typed-records-and-variants`) refuses this with
  `firth.name.export-imported-member` because exports are not transitive.
  That is the type re-export item of `todo.language-12-data-and-modules`,
  and it closes only when this case works, with a test across three files.
- A declaration may take type parameters (`Option T`, `Result T E`,
  `Pair A B`), instantiated as `todo.generic-words` instantiates a word.
  The wrong number of type arguments and an unknown type parameter are
  stable errors, each with a planted case. A type argument that is the
  world or a quotation type, `many` or `linear`, is refused with a
  diagnostic, with a planted case for the world and one for a `many`
  quotation: in this step a data value holds no quotation and no linear
  value (`todo.first-class-data`), and `todo.data-holding-quotations`
  decides whether that changes. For the same reason a field or payload
  declared `^linear`, which `dec.typed-records-and-variants` allowed on a
  base type, is refused in this step with a stable diagnostic and a planted
  case for each of an `Int^linear` field and a world field.
- Diagnostics for every refusal, each with a planted case. An author who
  writes the wrong field name or the wrong case name is told the names that
  exist.
- Examples with hand-written expected results: a record of mixed fields, an
  expression tree evaluated by a recursive word, `Option T` and
  `Result T E` each instantiated at two types (for example `Result Int Int`
  and `Result (Seq Int) Int`) and used across words, and the generic `map`,
  `fold` and `filter` of `todo.generic-words` used at a record. VM and
  reference agree on each.
- The docs describe it (S7 inputs, said in the PR).

## Traceability

`dec.real-software-direction` section 2, superseding the flat erasure of
`dec.typed-records-and-variants`. Carries the open data part of
`todo.language-12-data-and-modules`, and the type-parameter criteria of
`todo.generic-types`. Needs `todo.type-expression-trees`,
`todo.first-class-data` and, for type parameters, `todo.generic-words`.
