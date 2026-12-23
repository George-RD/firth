---
node: firth.toolchain.interpreter
status: open
created: 2026-12-23
---

# Prove the v1 contracts of the inventory tool

## Goal

`batch.allocate` in `examples/tools/inventory/batch.firth` has the contract that
is proved today of `allocate-batch` in `examples/inventory/allocator.firth`,
stated on ID strings with no encoding between. Each `order` line that
`inventory.firth` prints is proved to have its own ID with its own quantity and
reason.

## State

Nothing about the tool is proved. `batch.allocate` passes the 30 cases of
`specs/inventory-allocation-cases.json` that reach the allocation word, with their
frozen results (`batch.cases.json`).

It takes the stock, a `Policy`, a `Seq Text` of IDs and a `Seq Int` of
quantities, and leaves a `Result Allocation Refusal`: records and variants where
`allocate-batch` has numbers, and a refusal that also says which order is to
blame. It calls the library's `seq.fold`.

Its cost is measured, not proved. Every size measured is under the bound of
B14, which `allocate-batch` had on the day `SPEC.md` was written: 196
against 367 for one order, 37,555 against 341,701 for 64. The proved bound of
`allocate-batch` is lower now (`89 + 101n + 130n(n-1)/2`, `dec.if-in-place`):
`batch.allocate` is above it by 6 for one order, and under it at the other sizes.
Measured, `allocate-batch` costs 165 for one order, 294 or 363 for two, 504 or 711
for three and 3,514 or 6,619 for ten, by where the IDs differ; `batch.allocate`
costs 196, 355, 528 and 2,131. The table is in
`examples/tools/inventory/README.md`.

The program landed before its proof, as `dec.proofs-over-declared-types`, "The
order of the inventory proof", allows. A program that declares types can be
exported and have proof records since #317. The program logic that the proof
uses, for declared data and `seq.fold`, is on `claude/library-logic`, which is
a PR of its own.

A draft over a stand-in for the export is on `claude/library-proofs` at
`ff9b320`. It was written before such an export was possible. Its `Batch.lean`
says that its theorems "are not recorded and count as evidence for nothing yet".
It is of `batch.firth` at `952f998`. Since then `batch.refusal` has changed and
`batch.repeat-refusal` has replaced `batch.repeat-from`. Those parts, and what
rests on them up to `batch.allocate`, have to be proved again, and the whole
bound to the real export. B15 is not in the draft.

## Acceptance criteria

B1 to B15 of `dec.proofs-over-declared-types`, "The order of the inventory proof",
are all proved, B15 included, and recorded in `src/proofs/records.json`. That is
what `examples/tools/inventory/SPEC.md`, "The v1 contract, kept", asks for. In
particular:

- B9 and B10: for every input with as many IDs as quantities, `batch.allocate`
  is proved to return what `hostSpec` in `src/proofs/Inventory/Host.lean` states
  on ID strings, with every value in 64 bits. A statement says which `Result`
  stands for which tuple of `hostSpec`. The precondition loses `ValidId` and
  gains nothing.
- B12 and B13: the properties in `Spec.lean`, the order and pairing of IDs with
  results, and the target theorem are restated for the new word and recorded in
  `src/proofs/records.json`, bound to the digests of the words it covers.
- B11: code 2 is proved to mean `HasDuplicate ids`, in place of the theorems
  about the encoding.
- B14: the proved bound is no higher than `165 + 202n + 163n(n-1)/2` for `n`
  orders.
- B15: each `order` line that `inventory.firth` prints has its own ID with its
  own quantity and reason, which is what `hostEncode_ok` was for. It is about
  words outside `batch.firth`, and has a PR of its own after the others.

## Traceability

`todo.real-programs` item 5, `todo.inventory-host-proof`, `dec.if-in-place`,
`dec.proofs-over-declared-types`.
