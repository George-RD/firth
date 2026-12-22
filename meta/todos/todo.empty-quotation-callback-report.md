---
node: firth.toolchain.agent
status: open
created: 2026-12-22
---

## Goal

`[ ]` given to a word that wants a quotation changing a value's type gets a
false report.

```text
: conv (forall ρ; ρ x:Int f:[ x:Int -- y:Bool ] -- ρ y:Bool) call ;
: m (forall ρ; ρ -- ρ b:Bool) 1 [ ] conv ;
```

says that `conv` "runs `f` on another stack than the one that the quotation it
is given runs on", with a hint about quotations held in locals. The mistake is
that `[ ]` leaves the `Int` it is given and `f` must leave a `Bool`. A generic
word gives the same report, for example an `all` that is handed `[ ]` as the
predicate on a `Seq Int`.

The cause is `callbackReason` in `src/elaborator/Firth/StackEffect.lean`,
which falls to `.elsewhere` when the quotation's own type names fewer values
than the parameter's. A fix to try: when the quotation takes fewer values
than declared, add the declared inputs it does not name to both of its sides
before the comparison.

## Acceptance criteria

- The program above is reported as `firth.type.callback-mismatch` saying that
  `f` must leave `Bool` and `[ ]` leaves `Int`, with a hand-written expected
  message in `ElaboratorDiagnosticsTest`.
- The same for `[ drop ]` against `f:[ x:Int y:Int -- b:Bool ]`, where the
  quotation names some of the values, and for a generic word.
- A quotation that does run on another stack keeps the report it has now.

## Traceability

Found in the review of generic words (`dec.generic-words`); the report comes
from quotation-typed parameters (`dec.quotation-parameter-rows`).
