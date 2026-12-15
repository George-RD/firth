---
node: firth.toolchain.agent
status: open
created: 2026-12-15
---

## Goal

Measure whether a fresh-context model can write real Firth programs from
the public documents (`dec.real-software-direction` section 1 R8, work order
line 10; PRD S7). The tiers run so far measured a language without text,
records, I/O or a library, and their task sets were shaped by a
1,000,000-step budget. They are frozen as a record.

## Acceptance criteria

- A task set written before any trial and pinned by hash: programs of the
  R6 kind (read input, hold structured data, write output), about twenty,
  several over 100 lines, each with a specification and hidden cases written
  from it.
- The same tasks in Python as the baseline, by the same subject models,
  scored by the same cases.
- The protocol is the existing one, applied as written: fresh context, the
  public documents only, an audit of every tool call, a run with a flagged
  call void, a toolchain failure stops scoring.
- Reported: correct on the first answer and within two rounds, per language
  and model, with transcripts retained, and the time taken. A low rate is a
  result; it is reported as it is.
- The documents the authors saw are named by commit.
- S7 and the MVP authoring row change status only in their own PRs (rule 1).

## Traceability

`dec.real-software-direction` section 1 (R8) and section 9. Follows
`todo.real-programs` and `todo.standard-library`. Replaces
`todo.s7-harder-task-tier` and `todo.s7-python-baseline` as the next
measurement; their runs stay as the record in `eval/s7/`.
