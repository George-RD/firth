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
- A calibration pool, separate from the scored set, is used before the set
  is frozen to check that the primary subject is not at the ceiling in
  Python or in Firth. No scored task is run in calibration, so no task is
  swapped after a ceiling result.
- Before the set is frozen each task's hidden cases are checked against its
  description. The automated bounds check covers sizes, value ranges and
  order constraints (such as which operation a cancel may name), with a
  planted out-of-bounds case it rejects. Each description is also read for
  the two wording gaps found in calibration pool 3: a bound that does not
  say whether it is on the absolute value, and a rule stated for some
  operators that the hidden cases apply to others.
- Sonnet 5.5 is the planned primary subject (roadmap, "Subject models"),
  and the choice is confirmed before the scored set is frozen. Haiku 4.5
  stays as a secondary check of how learnable the language is for a small
  model. A run on Haiku 5.5 does not meet that (recorded in
  `todo.s7-harder-task-tier`); if Haiku 4.5 cannot be run, the report says
  so and this stays open. It is left out of the scored run for its cost
  (`dec.r8-trial-readings`, 26 December 2026, point F), so this stays open.
  A cheap non-Anthropic subject (DeepSeek Flash) is
  added only if it can be reached without new credentials. If it cannot,
  say so here and leave it out. It is left out: the environment "firth" has
  no network secret for it and does not allow its host (`ollama.com`,
  `eval/s7/harder/deepseek.py`), checked with `get_environment` on 23
  December 2026.
- The same tasks in Python as the baseline, by the same subject models,
  scored by the same cases, over several independent samples per task and
  language. The sample count and the rule for comparing the two languages
  are written down before any trial.
- The protocol is the existing one, applied as written: fresh context, the
  public documents only, an audit of every tool call, a run with a flagged
  call void, a toolchain failure stops scoring. Amended by
  `dec.r8-trial-readings`, point 6.
- The pre-registration, written before any trial, also states:
  - what each author sees beyond the prompt. Project messages are kept out
    (fresh context). A harness item known to be injected (a hook's error
    text, the continuation notices after an output cut-off) is listed, with
    whether a sample shown one still counts.
  - how the authors are labelled for the cross-author context check, with
    the labels of `eval/s7/context_seen.py` (`LABEL`) extended to match and
    a planted case.
  - the audit's rule for an answer file written more than once. Today it
    flags each successful write that differs from the kept copy. That rule
    is either stated as it stands or changed to compare only the last
    write, with a planted case.
  - if a DeepSeek subject is used, what its author sees and the cut-off and
    void-sample rules of `eval/s7/harder/README.md` ("DeepSeek").
- Where authors may run the checker, they see the text `firth check` prints
  (`todo.firth-command`). The harness passes it on and does not rebuild its
  own view of the diagnostics, so a result describes the command line an
  author outside the eval would meet. This carries the harness point of
  `todo.checker-cli-text-output`.
- The scored set is one where the primary subject does not sit at the
  ceiling in Python or in Firth. If a frozen set lands at the ceiling in
  either language anyway, it is kept and its result reported as it stands,
  not edited or replaced, and this criterion stays unmet until a further
  frozen set of larger programs, written before any of its trials, on which
  the primary subject is at the ceiling in neither language, is reported
  alongside it. This carries the ceiling rule of
  `todo.s7-harder-task-tier`.
- Reported: correct on the first answer and within two rounds, per language
  and model, over the declared samples, with retained transcripts that
  name the model and date, and the time taken (`dec.r8-kept-logs` says what is
  kept of a transcript). The report says whether
  Firth's pass rate is materially higher than Python's (the S7 criterion,
  as written). It lists what Firth's checker gives that Python does not
  (checked types, stack effects, linear ownership, declared effects; a cost
  measured per run by the runner, not the checker, and a cost bound proved
  only where a Lean proof exists), and says for each one whether the runs
  showed it catching a real error. It gives a stated answer to whether
  Firth is worth reaching for over Python for agent-written code a host
  runs unread: parity with Python plus guarantees is reported but is not a
  pass, and a loss is an acceptable result (the question of
  `todo.s7-python-baseline`). A low rate is a result; it is reported as it
  is.
- The documents the authors saw are named by commit.
- Before the first scored sample a dated addition says what follows if a runner that
  proves wrong is fixed, and the second scoring moves a pool across the line at which it
  clears (`dec.r8-trial-readings`, 25 December 2026, point A). Point H of that record
  and the addition for the scored run settle it.
- S7 and the MVP authoring row change status only in their own PRs (rule 1).

## Progress

The trial ran from 27 to 31 December 2026 with `claude-sonnet-5-5` and is
reported in `eval/s7/programs/results-2026-12-31.md`. Within two rounds 44 or 43
of 60 programs passed in Firth and 30 of 60 in Python, on the first answer 29
and 27. The stated answer is "Yes, for programs of this kind". The lead rests on
one slip of the Python programs, and the report says so beside the answer.

Done, with the evidence in that report and in `pre-registration.md`: the set and
the pool, the checks of the cases, the pre-registration, the protocol, the rule
for a repaired runner, the report with its list of what the checker caught, and
todos for the 13 gaps that the authors of the Firth references met (section 11
there). Neither language was at the ceiling.

Left, so this stays open:

- Haiku 4.5 was not run, for its cost. Nor was it in the run with the diagnostics loop
  of 1 January 2027 (`eval/s7/loop/results-2027-01-01.md`), which has one model too.
- Authors could not run the checker in this trial. Those of the run of 1 January could,
  in Firth alone. `todo.s7-further-set` names authors that run their own programs as the
  alternative to equal effort.
- The extracts, the programs, the pages of the tasks, the references and the
  hidden cases are only in archives on branches that are not merged: every
  `claude/r8-run-*` and `claude/r8-set*`. `claude/r8-authors` (c67f2b9), the pinned
  commit in which the authors start, is not merged either. The same holds for the run
  of 1 January: `claude/mvp-loop-run` (its archives), `claude/mvp-loop-steps` (its prompts
  as sent) and `claude/mvp-loop-authors`. Row R8 asks for a rate that is retained, and the
  row "MVP agent authoring" for retained transcripts. Give each of them a place that does
  not go when a branch is deleted, such as a tag or a directory on `main`, and name it in
  the report. Until then none of these branches is deleted.
- Row R8 of `docs/roadmap.md` is Met on this trial, with the lines above as gaps.
  The rows of S7 and the MVP authoring change only in pull requests of their own.

## Traceability

`dec.real-software-direction` section 1 (R8) and section 9. Follows
`todo.real-programs` and `todo.standard-library`. Replaces
`todo.s7-harder-task-tier` and `todo.s7-python-baseline` as the next
measurement, and carries their rules for a later run: calibration apart
from scoring, the ceiling rule, the subject models, the description check,
what the pre-registration states, and the per-guarantee report. Their runs
stay as the record in `eval/s7/`. Calibration 4 is not run, and the next
measurement is this one (`dec.real-software-direction` section 9).
