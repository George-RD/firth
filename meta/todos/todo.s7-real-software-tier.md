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
- Where authors may run the checker, they see the text `firth check` prints
  (`todo.firth-command`). The harness passes it on and does not rebuild its
  own view of the diagnostics, so a result describes the command line an
  author outside the eval would meet. This carries the harness point of
  `todo.checker-cli-text-output`.
- If the primary subject is at the ceiling in both languages on the scored
  set, the set is kept and its result reported as it stands, not edited or
  replaced, and the measurement is not done until a further frozen set of
  larger programs, written before any of its trials, is reported alongside
  it. This carries the ceiling rule of `todo.s7-harder-task-tier`.
- Reported: correct on the first answer and within two rounds, per language
  and model, over the declared samples, with transcripts retained, and the
  time taken. The report says whether Firth's pass rate is materially
  higher than Python's (the S7 criterion, as written), lists the guarantees
  Firth adds, and says whether the runs showed any of them catching a real
  error. It gives a stated answer to whether Firth is worth reaching for
  over Python for agent-written code a host runs unread: parity with Python
  plus guarantees is reported but is not a pass, and a loss is an
  acceptable result (the question of `todo.s7-python-baseline`). A low rate
  is a result; it is reported as it is.
- The documents the authors saw are named by commit.
- S7 and the MVP authoring row change status only in their own PRs (rule 1).

## Traceability

`dec.real-software-direction` section 1 (R8) and section 9. Follows
`todo.real-programs` and `todo.standard-library`. Replaces
`todo.s7-harder-task-tier` and `todo.s7-python-baseline` as the next
measurement; their runs stay as the record in `eval/s7/`.
