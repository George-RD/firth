---
node: firth.toolchain.agent
status: done
created: 2026-09-30
---

Replaced on 15 December 2026 by `todo.s7-real-software-tier`
(`dec.real-software-direction`). This file is kept as the record of where
the need was found.

Closed on 31 December 2026, since its own criteria are met by the trial of whole
programs (`eval/s7/programs/results-2026-12-31.md`):

- The set: 20 tasks harder than the MVP tier, written before any trial, given in both
  languages to `claude-sonnet-5-5`.
- The measures: 29 of 60 in Firth and 27 of 60 in Python on the first answer, 44 or
  43 and 30 within two rounds, with three samples for each task and language and the
  rule fixed beforehand. What is kept of each transcript is an extract
  (`dec.r8-kept-logs`), in archives on branches that are not merged.
- The list of guarantees, and what the runs showed each to catch: section 4 there.
- The stated answer: "Yes, for programs of this kind", with its limits beside it.
- S7 is judged as written in its own row of `docs/roadmap.md`. This todo closes the
  baseline and not that goal, whose further work is `todo.s7-further-set`.

This file said that it closes with the new todo. It closes earlier, since that one
stays open for criteria that are not in this file.

# S7 baseline: the same tasks in Firth and Python

Full S7 needs the same tasks in a mainstream language as the baseline
(`docs/roadmap.md`, "S7 baseline"). Runs 1 to 4 scored Python and it was at the ceiling each time (22/22, 9/9,
20/20, `eval/s7/README.md`); runs 5 to 13 are Firth only. On the latest
Python run (run 4, the MVP tier) both Sonnet and Haiku got 20 of 20, so
those tasks cannot tell the two languages apart.

## Acceptance criteria

- A task set harder than the MVP tier (`todo.s7-harder-task-tier`), written
  before any trial, given in both languages with the same subject model.
- Correct on the first attempt and correct within two attempts, per
  language, with retained transcripts naming the model and date. Each is
  measured over several independent samples per task and language, with the
  number and the comparison rule declared before any trial. One sample per
  task does not discharge this (`eval/s7/README.md`, run 4 caveats).
- A plain list of what Firth's checker gives that Python does not (checked
  types, stack effects, linear ownership, declared effects; a measured cost
  per run by the runner, not the checker, and a proved cost bound only
  where a Lean proof exists), and for
  each one whether the run showed it catching a real error.
- S7 is judged as written: a materially higher Firth pass rate on
  equivalent tasks. Parity with Python plus guarantees is reported but is
  not a pass.
- A stated answer to whether Firth is worth reaching for over Python for
  agent-written code a host runs unread. A loss is an acceptable result.
