---
node: firth.toolchain.agent
status: open
created: 2026-12-22
---

## Goal

A word whose declared output differs from what its body leaves only in the
usage of a `World` gets a report about an operation.

`: g ( w:World -- w:World^linear ) ;` is told that "this operation in `g`
takes a `World^linear`". Nothing in `g` is an operation: the declaration is at
fault. In `explain` (`src/agent/Firth/Agent/ElaboratorDiagnostics.lean`), the
case `firth.linearity.usage-mismatch` chooses the `World` wording even where
`diagnostic.subject` is none. The code arrives with the I/O primitives in
source (PR #283), and the report there is cubic's comment 5016614211.

## Acceptance criteria

- With a subject, the `World` wording stays. Without one, the message is
  "declares that it leaves ... but its body leaves ...", and the hint says to
  write `World^linear` where the plain `World` stands. It never advises
  declaring an output with the usage of a `World` that may be copied.
- Both directions, a plain `World` as the input and as the output, have a test
  with the exact text, and the program is accepted once the hint is followed.

## Traceability

PR #283; the other findings of the review of #285 are fixed.
