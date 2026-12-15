---
node: firth.language.types
status: open
created: 2026-12-15
---

## Goal

Decide whether a data value may hold a quotation or a linear value, and
build it if so. `dec.real-software-direction` section 2 leaves both out: a
data value is an immutable tree of integers, booleans, texts, sequences and
nodes, always `many`.

That rules out a sequence of callbacks, a record with a function field (a
table of handlers, an object-like value) and a record that owns the world or
another linear resource.

## Acceptance criteria

- A decision record that says whether data may hold quotations, linear
  values, both or neither, with the cost to value typing (a data value would
  no longer always be `many`), to structural equality (a quotation has none)
  and to the compiler proof's value relation.
- If quotations in data are accepted: the kernel `Γ` change, the theorems
  re-proved, and a dispatch-table example with hand-written expected
  results. If declined: the docs say what to write instead (a variant of
  cases and a `match`, in place of a table of quotations).
- If linear values in data are accepted: the kernel `Γ` change, the
  linearity theorems re-proved for data that is no longer always `many`,
  and an example of a record that owns a resource, with hand-written
  expected results. If declined: the docs say how a program carries a
  resource beside its data (on the stack, threaded through its words).

## Traceability

A stated limit of `dec.real-software-direction` section 2. Not on the M4
work order; picked up when an R6 program needs it.
