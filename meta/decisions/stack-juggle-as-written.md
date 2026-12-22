---
id: dec.stack-juggle-as-written
nodes: [firth.language.surface, firth.toolchain.elaborator]
status: accepted
related: [dec.quotation-parameter-rows, dec.typed-records-and-variants, dec.agent-development-rules, dec.real-software-direction]
date: 2026-12-22
---
# The stack juggling lint counts what the author wrote

Approved by the coordinator under the delegation in
`dec.real-software-direction`.

## Context

`spec/surface/syntax.md` section 5.1 had the linter report `STACK_JUGGLE` when
a word's expansion contains more than four consecutive structural atoms
(`dup`, `drop`, `swap`, `pick`, `roll`, `dip`). The expansion includes the
atoms that erasure generates to move the value of a local. PR #279 changed the
implementation to count the operations in the source, and recorded no decision
and left the specification as it was. This record settles the rule, and the
specification follows it.

## Decision

`STACK_JUGGLE` is reported when a body, outside its quotations, has more than
four stack operations (`dup`, `drop`, `swap`, `dip`) in a row as the author
wrote them. A `locals` block does not interrupt a run, and its body counts as
part of the word's. A literal, a word, a primitive, a quotation or the name of
a local does interrupt it.

Atoms generated for a local do not count. The author did not write them and
cannot change them, so a warning on them teaches nothing. Named locals are
also the refactoring that PRD R14 sanctions for deep stack manipulation, and
the lint must not warn about its own remedy. `pick` and `roll` leave the list
because they are not source syntax: only a local produces them
(`dec.typed-records-and-variants`).

This amends the `STACK_JUGGLE` sentence of `spec/surface/syntax.md` section
5.1. The limit of four, its place as a warning and not a typing rule, and
`LOCAL_DEPTH` are unchanged. The configurable threshold that R14 asks for is
still open (`todo.stack-depth-lint-threshold`).

## Rejected

Counting the expansion, as the specification said. It warns on ordinary use of
locals: one block that binds several values and uses them can expand to a long
run although the author wrote no stack operation.

## Consequences

A program that was warned before may not be now: one whose long run came from
moving the values of locals. No program is accepted or refused differently,
and the erased program is the same. `FirthQuotationTest` holds a run of five
written operations that is warned about, a run of four that is not, and a
block of five locals that gets `LOCAL_DEPTH` alone.
