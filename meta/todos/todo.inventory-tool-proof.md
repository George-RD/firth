---
node: firth.toolchain.interpreter
status: done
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

B1 to B15 are proved and recorded in `src/proofs/records.json`. B1 to B14 are in two
records about `batch.allocate`, one on IDs of any bytes and one on ID strings; B1 to B8
are lemmas under them. B15 is in the record about `main` of `inventory.firth`. The records
bind the digests of the words they cover.

| | Where, in `src/proofs/Tools/` |
| --- | --- |
| B1 to B3, the grants | `grant_rule`, `grant_next` and `grant_all` in `Batch.lean` |
| B4 to B8, the refusal | `order_refusal`, `range_refusal`, `place_of`, `repeat_refusal` and `refusal_rule` in `Batch.lean` |
| B9, the word returns what `SPEC.md` says | `allocate` and `allocate_contract` in `Batch.lean`, over `batch` in `BatchSpec.lean` |
| B10, that is what `hostSpec` states | `allocate_strings_contract` and `view_batch_hostSpec` in `BatchHost.lean` |
| B11, code 2 means `HasDuplicate ids` | `code_two_iff` in `BatchSpec.lean`, `hasDuplicate_utf8` in `BatchHost.lean`; in the `property` of both contracts |
| B12, one grant for each ID, in order | `batch_ok` in `BatchSpec.lean`; in the `property` of both contracts |
| B13, the target, unless a run goes past 256 call frames | `allocate_target` and `allocate_strings_target` in `BatchTarget.lean` |
| B14, the cost | `batchCost_le` in `Batch.lean`; in the `property` of both contracts |
| B15, what the program prints | `main_contract` and `main_target` in `Inventory/Contract.lean`, over `Printed` in `ReportSpec.lean`; `printed_unique` in `Inventory/Meaning.lean` says that it leaves one output |

The proved bound is `88 + 108n + 37(n-1) + 14n(n-1)/2`, which runs reach exactly at 0,
1, 2, 3, 10 and 64 orders (`BatchCheck.lean`).

B15 says more than its line: with status 0 the whole of standard output is what `SPEC.md`
gives for the input, and with any other status the input has no output. What a refused run
writes to standard error, which status it has and how much of standard input it has read is
tested, not proved. No criterion asks for a proof of it.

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
