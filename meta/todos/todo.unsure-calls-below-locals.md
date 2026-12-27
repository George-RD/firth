---
node: firth.toolchain.elaborator
status: open
created: 2026-12-27
---

## Goal

Erasure predicts how deep a call reaches, and refuses a word where it cannot,
with `firth.elaboration.untracked-local`. It need not predict there. All locals
in use can be brought above every other value, and the call run beneath them. It
then sees just the stack that the source gives it, whatever it does, and the
locals are on top afterwards, at known places.

This would accept words that are refused today, among them many of
`todo.chosen-quotation-depths`, and could replace much of the reasoning about
the heights of rows in `Erasure.lean`.

## What is known

A prototype in Python made this rule of the whole translation. Of 48,000 random
words with `Int`, `Bool` and quotations it accepted 47,678, all with the right
answer, and refused none that has a type when its locals are typed by name. It
does not cover the inputs that run on the word's own row
(`dec.quotation-parameter-rows`, point 6), and refuses simple words that run
one, which are accepted today.

## Acceptance criteria

- A call whose reach is not known is run beneath all locals in use, and the word
  is accepted if the types allow it.
- Every word accepted before is accepted still, and does the same.
- Each new program passes the check of `dec.locals-placement-check`, which
  stays.
- The kernel programs that change, and what they cost, are listed, and the pins
  regenerated.
