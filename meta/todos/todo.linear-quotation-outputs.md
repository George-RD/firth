---
node: firth.language.types
status: open
created: 2026-12-22
---

# A word cannot return its `^linear` quotation parameter

A `^linear` quotation parameter is `many` at one call and `linear` at another
(`dec.linear-quotation-parameters`), and an output's usage is fixed by the
stack effect. So a word that takes one and returns it, or returns it composed
with another, is refused with `firth.linearity.usage-mismatch`:

```
: then (forall ρ; ρ f:[ x:Int -- y:Int ]^linear g:[ x:Int -- y:Int ]^linear
    -- ρ h:[ ρ x:Int -- ρ y:Int ]^linear) compose;
```

## Acceptance criteria

- A decision on how an output's usage says that it follows from the inputs'
  (for `compose`, linear when either is), and how it is written.
- `then` as above accepts quotations that captured a linear value and ones
  that did not, with hand-written expected results for both.
- A word whose output does not follow the declared rule is refused, with a
  planted case.

## Traceability

`dec.generic-words`, `dec.linear-quotation-parameters`.
