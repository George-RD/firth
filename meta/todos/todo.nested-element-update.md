---
node: firth.runtime.vm
status: open
created: 2026-12-22
---

## Goal

Changing one element of a row costs constant time when the program holds the
rows once.

`rows i seq.at[Seq(Int)]` gives the row while `rows` still holds it, so the row
is shared, and a `seq.set[Int]` on it copies before it writes
(`dec.generic-sequences`): a row of up to 1,024 integers whole, and of a longer one
the leaf that it writes to, the last block and the branches between them
(`dec.sequence-blocks`), at most 16 KiB of items for integers. Putting it back with
`seq.set[Seq(Int)]` copies nothing more. So each update of a cell costs the length of its
row up to a leaf, and a fixed amount above that. The outer
sequence is not copied, and neither are the other rows.

A program can avoid the copy by first putting another value in the row's
place: `rows` and `i` give the row, then `rows i empty seq.set[Seq(Int)]`, and
then the row is held once. That is three primitives in place of one, and a
program has to know to do it.

## Acceptance criteria

- A program changes a cell of rows it holds once with no copy of the row, at
  1e3, 1e4 and 1e5 elements a row, shown by `copied_bytes`.
- The way to write it is in the guide, or the library has a word for it. A new
  primitive (one that exchanges an element, or takes one out) needs a decision
  first.

## Traceability

Roadmap R4. Found while adding sequences of any type
(`todo.first-class-data`).
