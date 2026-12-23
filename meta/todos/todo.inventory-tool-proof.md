---
node: firth.toolchain.interpreter
status: open
created: 2026-12-23
---

# Prove the allocation word of the inventory tool

## Goal

`batch.allocate` in `examples/tools/inventory/batch.firth` has the contract that
is proved today of `allocate-batch` in `examples/inventory/allocator.firth`,
stated on ID strings with no encoding between.

## State

Nothing about the tool is proved. `batch.allocate` passes the 30 cases of
`specs/inventory-allocation-cases.json` that reach the allocation word, with their
frozen results (`batch.cases.json`).

It takes the stock, a `Policy`, a `Seq Text` of IDs and a `Seq Int` of
quantities, and leaves a `Result Allocation Refusal`: records and variants where
`allocate-batch` has numbers, and a refusal that also says which order is to
blame. It calls the library's `seq.fold`.

Its cost is measured, not proved. Every size measured is under the bound of the
last criterion, for example 196 against 367 for one order and 37,555 against
341,701 for 64. That bound is the one `allocate-batch` had on the day `SPEC.md`
was written. `allocate-batch` has become cheaper since
(`89 + 101n + 130n(n-1)/2`, `dec.if-in-place`), and against that the word costs 6
more for one order, 196 against 190, and less at every measured size from two on.
The table is in `examples/tools/inventory/README.md`.

## Acceptance criteria

Those of `examples/tools/inventory/SPEC.md`, "The v1 contract, kept":

- For every input with as many IDs as quantities, `batch.allocate` is proved to
  return what `hostSpec` in `src/proofs/Inventory/Host.lean` states on ID
  strings, with every value in 64 bits. A statement says which `Result` stands
  for which tuple of `hostSpec`. The precondition loses `ValidId` and gains
  nothing.
- The properties in `Spec.lean`, the order and pairing of IDs with results, and
  the target theorem are restated for the new word and recorded in
  `src/proofs/records.json`, bound to the digests of the words it covers.
- Code 2 is proved to mean `HasDuplicate ids`, in place of the theorems about the
  encoding.
- The proved bound is no higher than `165 + 202n + 163n(n-1)/2` for `n` orders.

## Traceability

`todo.real-programs` item 5, `todo.inventory-host-proof`, `dec.if-in-place`.
