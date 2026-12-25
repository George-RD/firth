---
node: firth.language.types
status: open
created: 2026-12-22
---

## Goal

`firth check` answers in bounded time and memory whatever the types of the
quotations in a program.

## State

A type of data has at most 1024 parts (`firth.type.type-size`). A quotation's
type has no such bound: `resolveWithin` in
`src/elaborator/Firth/StackEffect.lean` counts one part for a quotation and
resolves its stacks each with a budget of their own. So a body whose
quotations each hold two copies of the one inside doubles the type at every
level:

    : f (forall ρ; ρ -- ρ) [ [ [ ] dup ] dup ] dup drop drop ;

With the pattern repeated 20 times the check takes about 30 s, and with 24 it
runs out of memory (the review of `claude/data-and-match` at 132ede3). No
declared type is needed, and the pattern is older than that branch.

The search for the stacks of quotations held in locals (`dec.quotation-in-locals`,
point 5) counts operations and not the size of types, so its limit does not bound this
time. This word holds 12 quotations and uses them in a chain in each of two more:

```python
names = [f"q{i}" for i in range(12)]
held = " ".join(f"[ {i} prim + ]" for i in range(12))
chain = "[ x " + " ".join(f"{q} call x prim +" for q in names) + " ] call drop"
print(f": w (forall ρ; ρ x:Int -- ρ) {held} locals {{ x {' '.join(names)} }} {{ {chain} {chain} }};")
```

`firth check` takes 44 to 62 s and 192 MB on it, on a 4-core cloud container on
2026-12-25, and 206 s with `{chain}` four times. The type checker accepts both. The
check of the kernel's own rules then gives up, so they are refused with
`firth.compile.kernel-check-gave-up`.

## Acceptance criteria

- Either the parts of all types on a stack are bounded together, quotations
  included, with a diagnostic at the operation that passes the bound, or the
  checker shares the types it resolves so that this pattern takes polynomial
  time.
- The pattern at 20 and at 31 levels is answered within a time limit in a
  test, and removing the bound or the sharing makes the test fail.
- The word with 12 held quotations and two chains is accepted, or refused with such a
  diagnostic, in under 5 s, and with four chains in under 10 s.
- No program in `examples/` or the evaluation's references is newly refused.

## Traceability

`dec.data-and-match-syntax` (bounds on declared types), AGENTS.md rule 15.
