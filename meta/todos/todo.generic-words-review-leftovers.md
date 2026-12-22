---
node: firth.toolchain.agent
status: open
created: 2026-12-22
---

## Goal

Two reports that need the code of PR #283 are wrong.

1. A word whose declared output differs from what its body leaves only in the
usage of a `World` gets a report about an operation.

`: g ( w:World -- w:World^linear ) ;` is told that "this operation in `g`
takes a `World^linear`". Nothing in `g` is an operation: the declaration is at
fault. In `explain` (`src/agent/Firth/Agent/ElaboratorDiagnostics.lean`), the
case `firth.linearity.usage-mismatch` chooses the `World` wording even where
`diagnostic.subject` is none. The code arrives with the I/O primitives in
source (PR #283), and the report there is cubic's comment 5016614211.

2. A reordering hint can change the value of a string. In `withCallAccount`
(`src/elaborator/Firth/Pipeline.lean`) the local `collapse` squeezes spaces
inside string literals too. In

    : g (forall ρ; ρ n:Int t:Text -- ρ t:Text) swap drop ;
    : f (w:World^linear -- w:World^linear) "a  b" 1 g swap prim io.write-out ;

the hint offers `1 "a b"` in place of `1 "a  b"`, with one space where the
author wrote two (CodeRabbit's comment 5016703389 on #283).

## Acceptance criteria

- With a subject, the `World` wording stays. Without one, the message is
  "declares that it leaves ... but its body leaves ...", and the hint says to
  write `World^linear` where the plain `World` stands. It never advises
  declaring an output with the usage of a `World` that may be copied.
- Both directions, a plain `World` as the input and as the output, have a test
  with the exact text, and the program is accepted once the hint is followed.
- The hint for the program above keeps both spaces, with a test of the exact
  text. No edit is offered where joining lines would put code behind a `\`
  comment, as `oneLine` does elsewhere.

## Traceability

PR #283; the other findings of the review of #285 are fixed.
