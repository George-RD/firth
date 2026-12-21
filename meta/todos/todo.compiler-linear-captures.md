---
node: firth.toolchain.compiler
status: open
created: 2026-12-21
---

## Goal

The compiler proof covers a program that captures a linear value in a
quotation. Such a program elaborates (a quotation closed over the world is
`linear`), but `compileWords_correct` does not cover it.

## Acceptance criteria

- `compileWords_correct` holds for programs whose quotations capture linear
  values, with no `sorry`, `admit`, `axiom` or new `native_decide`.
- An example with hand-written expected results gives a quotation that
  captured the world to a word that declares it `^linear`, and runs on the
  VM and the reference interpreter.
- `docs/getting-started.md` no longer lists linear captures as unsupported.

## Traceability

`dec.linear-quotation-parameters`; `todo.world-io` brings the first linear
value a portable program can hold.
