---
node: firth.language.types
status: open
created: 2026-10-13
---

## Goal

Replaced on 15 December 2026 by `todo.generic-words` (generic words) and
`todo.data-declarations-and-match` (type parameters on declarations, the
arity and unknown-parameter errors, the linear-parameter refusal and the
two-instantiation examples) (`dec.real-software-direction`). This file is
kept as the record of where the need was found. The work and its acceptance
criteria are in the new todos, and this one closes with them.

Let a program write a result or optional type once and use it at several
types, e.g. `Result Int Int` and `Result (Seq Int) Int`, in place of one
`variant` declaration per instantiation.

## Acceptance criteria

- Type parameters on `record` and `variant` declarations, and type
  application in stack effects, with a total erasure to the same flat form
  `dec.typed-records-and-variants` defines (one erased layout per
  instantiation).
- Linear type arguments handled: a parameter used as a variant payload is
  refused for a linear argument, as a non-generic payload is.
- Stable errors for the wrong number of arguments and for unknown parameters,
  each with a planted-bug test.

## Traceability

Deferred by `dec.typed-records-and-variants` (rejected alternative: a fixed
`Result T E`). `todo.language-12` does not wait for it.
