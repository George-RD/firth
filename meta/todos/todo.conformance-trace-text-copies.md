---
node: firth.runtime.vm
status: open
created: 2026-12-22
---

## Goal

A traced run of the conformance executor needs memory for what the program
holds, not for every copy of it at every step.

Each trace event has the whole stack, and a text in it is copied. A run of 200
`dup`s of a text of 100 KB took about 2 GB before it was refused (reported by
the author of `dec.declared-data`; not measured again here). The production
executor shares a text and is not affected.

## Acceptance criteria

- The memory of a traced run is bounded by a stated function of the program's
  own values and the number of events, with a test that fails on a copy per
  step.
- The trace, as both hosts compare it, does not change.
- A run that would pass the bound is refused before it takes the memory.

## Traceability

`dec.declared-data`, `todo.first-class-data`.
