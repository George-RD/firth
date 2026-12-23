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

## Acceptance criteria

- Either the parts of all types on a stack are bounded together, quotations
  included, with a diagnostic at the operation that passes the bound, or the
  checker shares the types it resolves so that this pattern takes polynomial
  time.
- The pattern at 20 and at 31 levels is answered within a time limit in a
  test, and removing the bound or the sharing makes the test fail.
- No program in `examples/` or the evaluation's references is newly refused.

## Traceability

`dec.data-and-match-syntax` (bounds on declared types), AGENTS.md rule 15.
