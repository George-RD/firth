---
node: firth.toolchain.agent
status: open
created: 2026-12-16
---

## Goal

A diagnostic envelope's stacks carry a `lean_repr` field: the Lean `repr`
of the checker's stack, shown to authors in S7 run logs. Since types became
trees (`todo.type-expression-trees`, row A1 of the elaborator design), the
checker's types are `AType.con name args usage`, and a hand-written `Repr`
in `src/elaborator/Firth/Types.lean` prints the old `AType.base "Seq Int"`
form so that `lean_repr` stays byte-identical. That keeps a constructor
that no longer exists alive in output, and a type with no old name (a
nested sequence, a declared type with arguments) prints in a different
form from the rest.

## Acceptance criteria

- The envelope carries the stack as the language writes it (the rendered
  form the messages already use), in place of `lean_repr` or beside it, and
  the hand-written legacy `Repr` is removed.
- The change says that it changes the S7 inputs, and the next S7 run's
  notes record which form its authors saw.
- The exact-text diagnostic tests that read `lean_repr` are updated with
  expected text written by hand.

## Traceability

The elaborator design's open question 6 and the coordinator's answer E5
(held: replaced in a separate PR with the documents rewrite, work-order
line 10). Filed by the types-as-trees PR, which kept `lean_repr`
byte-identical.
