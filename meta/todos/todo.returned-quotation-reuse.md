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

What remains is a local whose uses need two stacks even so, which is refused with
`firth.type.quotation-two-stacks`:

```
: used-then-returned (forall ρ; ρ x:Int -- ρ y:Int f:[ a:Int -- b:Int ])
  [ 1 prim + ] locals { x q } { x q call q };
```

The way out is to write the quotation again in place of one use, or to call
again the word that returned it.

A quotation whose effect erasure does not know, such as one chosen by an `if`
whose branches leave quotations of different effects, or one that never
returns, is not covered by the first part either (`todo.chosen-quotation-depths`).

## Acceptance criteria

- `used-then-returned` is accepted where the quotation is written in the word:
  it is copied at such a use. It leaves `6` and a quotation that adds 1 for `5`,
  on the VM and the reference interpreter.
- A word that would grow past a stated size by such copies is refused with a
  report that names the local. There is no fall-back to another form.
- A returned quotation, which has no text to copy, keeps the report.
- A decision says what the copy means for section 2.2 of
  `spec/types/type-system.md`, which does not generalise local quotations.
- No program accepted before changes its result or its cost.
