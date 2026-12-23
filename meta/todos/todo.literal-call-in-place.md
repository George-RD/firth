---
node: firth.toolchain.elaborator
status: open
created: 2026-12-22
---

# `[ ... ] call` and `[ ... ] dip` still build a closure

The branches of a literal `if` find the locals on the stack
(`dec.if-in-place`). A quotation written just before `call` or `dip` runs
where it is written too, and is still closed over each local it uses, with a
`quote` and a `compose` for each. It is rare in loops, so it costs little
today. It also keeps a `World` named as a local and used there outside the
compiler theorem (`todo.compiler-linear-captures`).

## Done when

- A quotation literal just before `call` or `dip` is erased against the stack
  it runs on, and its kernel program has no `quote` or `compose` for a local.
- `check_locals_erasure.py` checks that, with a planted bug.
