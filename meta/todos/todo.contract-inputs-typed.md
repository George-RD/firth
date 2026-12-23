---
node: firth.toolchain.compiler
status: open
created: 2026-12-23
---

Requires: language-06b-program-property-proofs

## Goal

A recorded contract is about stacks the word can be given. A `WordContract`
says what its input is, and nothing compares it with the word's type: the
interpreter runs a word on any stack, so a contract that puts `Int`s where
`first[Text]` takes `Text`, or a node of an undeclared type, is accepted by the
proof audit. The record is true and says nothing of the word's use. Until this
is done `src/proofs/README.md` tells the reader to compare the two.

## Acceptance criteria

- For every recorded contract Lean checks, for every argument that meets
  `pre`, that the values of `input` have the types of the word's erased input,
  and are well typed inside under the program's declarations
  (`Literal.wellTyped`). The audit builds that statement itself from the
  export, as it does the contract's.
- The proof is part of what the record rests on, and every contract in
  `src/proofs/contracts.json` has it. None is weakened to get it.
- Planted refusals: a contract for `first[Text]` over sequences of `Int`, and
  one whose input is a node of a type the program does not declare.

## Traceability

The independent review of the PR that adds `dec.proofs-over-declared-types`,
which states the limit.
