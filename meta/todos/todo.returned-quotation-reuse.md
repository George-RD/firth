---
node: firth.toolchain.elaborator
status: open
created: 2026-12-22
---

## Goal

A quotation held in a local, whether it was written there or a word returned it,
can be run on more than one stack and given to more than one word.

Done (`dec.quotation-in-locals`): uses that lie above different values run on one
stack, with those values moved away and back. `both`, `twice` and `returned` in
`examples/programs/reused-quotation.firth` are accepted, on the VM and the
reference interpreter, and a quotation whose type names the word's row still
runs only there.
Done since: the search for the stacks has a limit on its work, a report of
`firth.type.quotation-two-stacks` that comes from a call names both uses, and
section 5 of `spec/surface/syntax.md` says where the search ends, as the code does.

Done after that (`dec.quotation-copies`): a quotation written in the word is written
again at a use that needs a type of its own. `used-then-returned`, `returned-twice`,
`left-twice` and `two-types` in `examples/programs/copied-quotation.firth` are
accepted, with their results on the VM and the reference interpreter. A word that
would grow by more than 1,000 operations is refused with
`firth.type.quotation-copies`, which names the local. Quotations without such a text,
such as `3 adder locals { q } { 1 q call q }`, are in `todo.uncopied-quotation-uses`.

What remains is the search itself.

The search for the locals to run on one stack does not try every choice, so it can
refuse a word that another choice makes acceptable, and then name two uses that
are not to blame (`dec.quotation-in-locals` has the numbers).

The search also stops at a limit on its work (`spec/surface/syntax.md` section 5),
and a word that reaches it is refused with the checker's first report, which says
so, or at the `match` when it stops at one (`firth.type.match-arm-mismatch`). That
can be a word that was accepted before the limit: one that needs parking and has some hundreds or more values on the stack, such as 8 held and 1,100 values
or 28 held and 400. `dec.quotation-in-locals` has the shapes and sizes, and accepts
their loss. The time of a refusal is still not bounded. The known cases are in
`todo.nested-quotation-checking-time` (erasure is not counted),
`todo.quotation-type-size` (nor is the size of types) and
`todo.uncounted-checking-work` (nor are some checks and values).

A quotation whose effect erasure does not know, such as one chosen by an `if`
whose branches leave quotations of different effects, or one that never
returns, is not covered by the first part either (`todo.chosen-quotation-depths`),
unless the word writes it and a copy does.

## Acceptance criteria

- A word that needs parking is not refused because of the choices tried, or the
  words refused so have a todo of their own.
- No program accepted before changes its result, but for the words that
  `dec.quotation-in-locals` gives up at the limit. One that needs no parking
  keeps its cost, and one that is parked today may only get cheaper.
