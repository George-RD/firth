---
id: dec.inventory-proof-order
nodes: [firth.ecosystem.specs]
status: accepted
related: [dec.real-software-direction, dec.agent-development-rules, dec.if-in-place]
date: 2026-12-23
---
# The inventory tool lands before its proof

Approved by the coordinating session under the delegation in
`dec.real-software-direction`.

## Context

`examples/tools/inventory/SPEC.md`, "The v1 contract, kept", said of the Lean
contracts: "The PR that adds the program has to carry them over". The program
and its cases are finished. The proof needs two PRs that are not merged
(`claude/proofs-over-declared-types`, `claude/library-logic`). It exists over a
stand-in export (`claude/library-proofs` at `ff9b320`), since the exporter
refuses declared types today.

## Decision

1. Two PRs. The first adds the program. The PR after it carries the contracts
   over, with the proof bound to the real `batch.allocate`.
2. Nothing that has to be proved is dropped or weakened. Of what `SPEC.md`
   asks for, only the words quoted above change, and every obligation stays word
   for word. `todo.inventory-tool-proof` holds the work.
3. Row R6 of `docs/roadmap.md` may not count the inventory program as done
   before the proof has landed.

## Alternatives rejected

- **Strike the demand from the page.** This was the easier option. It would
  narrow what the page asks for to what was built.
- **Hold the program back until the proof is in.** That would keep a finished
  program and its cases off `main`, and test the proof against a word that can
  still change.
