---
node: firth.runtime.vm
status: open
created: 2026-12-26
---

# A slice of a long sequence keeps up to one block that it does not need

`seq.slice` from `start` on a sequence that is held once and longer than one block
(`dec.sequence-blocks`) cuts the tree and leaves the items before `start` hidden in the first
leaf: up to 255 places of 16 bytes, or 1,023 integers of 8. The items themselves are let go
of, and only their places stay.

For one sequence that is little. A program that keeps many of them, each a little longer than
a block, can need much more than when a sequence was one `Vec`. A random program that keeps
20,000 slices of about 740 items held 276 MiB in place of 234, on Linux on 26 December 2026.
So a program near its limit of memory can end for want of it where it completed before.

A likely mend is in `Chunks::cut` in `src/runtime/vm/src/chunks.rs`: copy a slice of up to 128
KiB to blocks of its own once what it hides is more than a sixteenth of it. A loop that takes
one item from the front at each turn then copies 16 for each, and does not copy all at each
turn. It changes `copied_bytes`, which is 0 for a slice of a value held once.

## Acceptance criteria

- A program that keeps 20,000 slices of about 740 items, each from a place inside a block,
  holds at most 8 MiB more than one that keeps as many sequences made of their items alone,
  in a test that fails on the VM of today.
- The queue that takes one item from the front of 10^6 at each turn is no slower than now
  beyond the noise.

## Traceability

`dec.sequence-blocks`, `dec.run-memory-limit`. Found with
`todo.sequence-worst-case-time`.
