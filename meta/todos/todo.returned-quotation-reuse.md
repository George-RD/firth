---
node: firth.toolchain.elaborator
status: open
created: 2026-12-22
---

## Goal

A quotation that a word returned, held in a local, can be run on more than
one stack. Today `3 adder locals { q } { 1 q call 2 q call }` is refused with
`firth.type.occurs-check`: the row of `q` is one unknown, and the second call
has the result of the first below it.

## Acceptance criteria

- The program above is accepted and leaves `4 5`, on the VM and the reference
  interpreter.
- A quotation whose type names the word's row still runs only there.
- Until then the report for such a call says what is wrong and gives the way
  out, a word that takes the quotation as an input, as
  `firth.type.callback-mismatch` already does for a word given one.
