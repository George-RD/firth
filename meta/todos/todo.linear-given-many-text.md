---
node: firth.toolchain.agent
status: open
created: 2026-12-25
---

# A `many` quotation given where a `^linear` one is wanted is called copied or dropped

`firth check` refuses this word, as the kernel's rules do, at `call`:

```
: w (forall ρ; ρ a:[ ρ -- ρ ] g:[ ρ c:[ ρ -- ρ ]^linear -- ρ ] -- ρ) call ;
```

The message is wrong: "`call` in `w` copies or drops a value that must be used
exactly once", with the hint "Linear values cannot be duplicated or dropped; pass
them on instead." Nothing is copied or dropped. `a` may be copied, and `g` takes a
quotation that must be used exactly once, so the two types differ. Found while
repairing `todo.linear-meet-unsolved`, which gave the same case behind a
`compose` a message of its own (`ofComposed`).

## Acceptance criteria

- The report says that `g` takes a `^linear` quotation and is given one that is not,
  and the hint says to declare one of them otherwise.
- A test in `ElaboratorDiagnosticsTest.lean` has the word above, and the reports of
  values that are copied or dropped do not change.

## Traceability

`dec.kernel-quotation-usage`.
