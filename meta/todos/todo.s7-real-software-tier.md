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

- A task set written before any trial and pinned by hash: about twenty
  programs of the R6 kind (read input, hold structured data, write output),
  covering each of the five R6 shapes with fresh tasks that are not in the
  repository, several of them with a Firth reference over 100 lines and at
  least one over 500 lines, each with a specification and hidden cases
  written from it.
- The same tasks in Python as the baseline, by the same subject models,
  scored by the same cases, over several independent samples per task and
  language. The sample count and the rule for comparing the two languages
  are written down before any trial.
- The protocol is the existing one, applied as written: fresh context, the
  public documents only, an audit of every tool call, a run with a flagged
  call void, a toolchain failure stops scoring.
- Reported: correct on the first answer and within two rounds, per language
  and model, over the declared samples, with transcripts retained, and the
  time taken. The report says whether Firth's pass rate is materially
  higher than Python's (the S7 criterion, as written), lists the guarantees
  Firth adds, and says whether the runs showed any of them catching a real
  error. A low rate is a result; it is reported as it is.
- The documents the authors saw are named by commit.
- S7 and the MVP authoring row change status only in their own PRs (rule 1).

## Traceability

`dec.real-software-direction` section 1 (R8) and section 9. Follows
`todo.real-programs` and `todo.standard-library`. Replaces
`todo.s7-harder-task-tier` and `todo.s7-python-baseline` as the next
measurement; their runs stay as the record in `eval/s7/`.
