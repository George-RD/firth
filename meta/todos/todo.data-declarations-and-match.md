---
node: firth.language.surface
status: open
created: 2026-12-15
---

## Goal

A program declares records and variants and takes them apart with `match`
(`dec.real-software-direction` section 2, work order line 9; roadmap R1).

## State

The front end is written on `claude/data-and-match`: the parser, names,
imports and exports, the checks of declarations, the types of operations and
matches, instances of generic types, and the lowering to the primitives of
`dec.declared-data`, with a report for every refusal
(`src/elaborator/FirthDataTest.lean`). `dec.data-and-match-syntax`
has the syntax, and adds the operation `V.is-c`. Programs that use a declared type are checked and do not run
yet. What is left needs the kernel's side (`todo.first-class-data`):

- handing the declarations and the keys to the compiler and the reference
  interpreter;
- every criterion below that asks for a program to run, with its expected
  results, among them those on quotations over records;
- sequences of declared types beyond their stack effects, and the generic
  `map`, `fold` and `filter` at a record;
- the agent guide.

For the run, also check these, which the review of the front end found
(they are no defects of it alone):

- `firth check` on `variant Option T { some:T none } : f ( -- p:Option Int ) 1
  Option.some;` stops with `elaborate: no target type for Option Int`, and on a
  word that calls `Pt.pack` with `unknown primitive: node.make[Pt,0]`. Both have
  to be accepted, and a warning in such a program shown.
- Word types are written with the canonical names (`@Pt`, `Seq(@Pt)`), and the
  answer has the `types` member of `dec.declared-data` section 1.4, from the
  instances of all files. Test it against that record's example and with a word
  that only passes a record on.
- The kernel's check of a declaration (`Decls.fault?`) bounds how deep a type's
  name nests and not how long it is, while the front end refuses a type of more
  than 1024 parts.

Checking a file takes time quadratic in the number of declarations that lead to
each other: a chain of 1000 records takes about a second and one of 3000 about
25 s. `leadingTo` walks the declarations again for each type, `inhabitedTypes`
settles one type a round when they are written in that order, and
`reachableTypes` walks all a type holds again for each word that names a new
one. Finding the strongly connected components once would do for the first
two.

Reports that could still say more:

- `t:Pair(Int Int)` in a stack effect asks for a `)`, and `Option::some` in a
  body gets the general hint about words.
- A wrong number of type arguments is `firth.type.wrong-type-arity` in a
  declaration and `firth.type.unknown-type` in a stack effect; both give the
  number.

## Acceptance criteria

- `record` and `variant` declarations with the syntax, naming rules and
  nominal checks of `dec.typed-records-and-variants`, including recursive
  types (a tree, a list), a record in a sequence, a sequence in a record and
  a record in a quotation. The parser, name reservation and declaration
  checks of closed PRs #261 and #263 are reused where they fit.
- A declared type may not have the form of a type variable, one capital
  letter with only digits after it (`dec.generic-words` point 1): `record T
  { ... }` and `variant A1 { ... }` are refused with
  `firth.type.reserved-type-name`, each with a planted case, and `record Tx
  { ... }` is accepted.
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
  An applied type such as `Result Int Int` or `Option (Seq Int)` is written
  wherever a type is: in a word's stack effect, a field and a payload (the
  type application in stack effects of `todo.generic-types`).
  Two instantiations are different types (`Result Int Int` and
  `Result (Seq Int) Int` do not unify), a value carries which one it is, so
  value typing stays a function, and the lowering is total over every
  well-formed instantiation. This is what "one erased layout per
  instantiation" in `todo.generic-types` becomes without flat erasure.
  The wrong number of type arguments and an unknown type parameter are
  stable errors, each with a planted case. A type argument that is the
  world or a quotation type, `many` or `linear`, is refused with a
  diagnostic, with a planted case for the world and one for a `many`
  quotation: in this step a data value holds no quotation and no linear
  value (`todo.first-class-data`), and `todo.data-holding-quotations`
  decides whether that changes. For the same reason a record field declared
  `^linear`, which `dec.typed-records-and-variants` allowed on a base type,
  is refused in this step, as a linear payload already was, with a stable
  diagnostic and a planted case for each of an `Int^linear` field and a
  world field.
- Diagnostics for every refusal, each with a planted case. An author who
  writes the wrong field name or the wrong case name is told the names that
  exist.
- Examples with hand-written expected results: a record of mixed fields, an
  expression tree evaluated by a recursive word, `Option T` and
  `Result T E` each instantiated at two types (for example `Result Int Int`
  and `Result (Seq Int) Int`), named in the declared stack effects of the
  words that pass them to each other, and the generic `map`,
  `fold` and `filter` of `todo.generic-words` used at a record, and the two
  cases of `todo.seq-of-seq-records`: a sequence of records that each hold a
  sequence, and a sequence of a variant whose payload holds a sequence, each
  built, indexed, updated and measured for length. VM and reference agree
  on each.
- A quotation applies `dup`, `drop`, `swap`, `dip` and `quote` to a record,
  a variant or a sequence of records that it did not build, as it does to
  an `Int` (`[ quote ]` on a record quotes the whole value), and `call`,
  `dip` and `if` accept such a quotation where the stack holds those
  values. Each of the five atoms and each of the three callers has a test
  with a hand-written expected result and a planted bug, and the lowering
  to kernel atoms is total. This carries the criteria of
  `todo.composite-quotations`; a quotation passed as a parameter is
  `todo.quotation-typed-parameters`.
- The docs describe it (S7 inputs, said in the PR).

## Traceability

`dec.real-software-direction` section 2, superseding the flat erasure of
`dec.typed-records-and-variants`. Carries the open data part of
`todo.language-12-data-and-modules`, the type-parameter criteria of
`todo.generic-types`, the criteria of `todo.composite-quotations` and the
two surface cases of `todo.seq-of-seq-records`. Needs `todo.type-expression-trees`,
`todo.first-class-data` and, for type parameters, `todo.generic-words`.
