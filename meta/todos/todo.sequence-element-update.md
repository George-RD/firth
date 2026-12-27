---
node: firth.language.surface
status: open
created: 2026-12-22
---

## Goal

A word changes one element of a sequence from its old value while the sequence
does not hold that element, as `R.update-f` does for a field of a record.

`xs i xs i prim seq.at [ l prim seq.push ] Order.update-lines prim seq.set`
(`add-line` in `examples/programs/orders.firth`) changes an order that `xs`
still holds. So the order and its lines are copied at each call: all lines up to 256,
and above that the last block of up to 256 and the path to it (`dec.sequence-blocks`).
Adding `n` lines to one order takes time that grows as `n` squared up to that length, and
then `n` times a fixed amount, which is still far more than an append in place. There is no way to
take an element out: `prim seq.set` needs another value of the type to put in
its place.

## Acceptance criteria

- A decision chooses a form, such as an update by index with a quotation, and
  says whether it is a primitive, a generated word or a library word, and what
  the quotation may do to the stack below.
- It says what the sequence holds at that index while the quotation runs, and
  what a fault inside it leaves.
- `add-line` copies no lines, measured with the VM's `copied_bytes`.

## Traceability

`dec.data-and-match-syntax`, `dec.generic-words`, `todo.nested-record-update`.
