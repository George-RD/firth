---
id: dec.r8-trial-readings
nodes: [firth.toolchain.agent]
status: proposed
related: [dec.real-software-direction, dec.agent-development-rules]
date: 2026-12-23
---
# How the acceptance criteria of the R8 author trial are read

Proposed to the coordinator, who can accept it under the delegation in
`dec.real-software-direction` after an independent review. It is accepted before
the first pool sample or not used. When it was written no model had been given a
task of this trial.

## Context

`todo.s7-real-software-tier` says how the author trial for R8 is to be run. Some
of its lines can be taken in two ways, and some of October's protocol
(`eval/s7/harder/scored-run/preregistration.md`) does not fit programs that one
author writes whole. Rule 2 asks for a record where a criterion is read or
changed. Points 1 and 2 are readings. Point 6 changes a criterion.

"Pool" is a set of calibration tasks, apart from the scored set. A rate is that
of tasks passed within two rounds, unless it says otherwise. The **ceiling** is
11 of 12 (0.917), as in October.

## Decision

1. **"Before any trial" means before any scored sample, for the hidden cases
   and references.** The todo puts the pool before the freeze, so the pool is not
   the trial that the set must come before. The specifications, the sample count
   and the rule for comparing the languages are written and hashed before the
   first pool sample as well. If the difficulty changes (point 3), the changed
   specifications are hashed before the first sample of the second pool.
2. **"With the pass rate retained" in R8 means kept on record**, with the
   transcripts. The roadmap uses the word so elsewhere, and no earlier rate exists
   for programs of this kind. R8 may be proposed when the scored run is complete,
   its rate and transcripts are committed, and at least one Firth sample passed in
   each of the five shapes, one of them on a task whose reference is over 500
   lines. The row states the rate, however low.
3. **A line for headroom, below the ceiling.** "Materially higher" needs a gap of
   1/6, which cannot exist above a Python rate of 0.833. So the pool's Python arm,
   24 samples, must pass **at most 18**.
   - On a miss the scored set is made harder once, in ways written down
     beforehand, and a second pool of new tasks of the changed kind checks it:
     at most 13 of 18 in Python.
   - The Firth arm runs on the last pool used, at the freeze. At its ceiling (22
     of 24, or 17 of 18) it counts as a miss too. There is one change of
     difficulty and one second pool in all, whichever language causes it.
   - **After a second miss the trial does not stop.** R8 asks for a rate, which
     needs no room above Python. The set is frozen and run as it is. A search that
     goes on until Python fails would choose the result.
   - The pre-registration and the report then say, before any scored sample, that
     the set was not shown to have headroom, that it is not expected to show Firth
     materially higher, and that it cannot if the scored Python rate is above
     0.833. The rule of comparison stays the same.
   - If a language was at the ceiling in the last pool, the todo's line on the
     calibration pool is reported as not met. If one is at the ceiling in the
     scored run, the todo's line on the ceiling stays unmet until a further set, as
     it says.
4. **The primary subject is Sonnet 5.5, by its exact id**
   (`claude-sonnet-5-5`), if the probe before the pool shows that id in the
   transcript. If it cannot be had, another subject needs a record of its own,
   accepted before the first pool sample. Haiku 4.5 goes by its exact id too; if
   it cannot be run, that line of the todo stays open.
5. **Authors get no tool to check or run a program.** They read and write files,
   as in October, and see the text of `firth check` in the feedback round. The
   report says that nothing was measured about an author who runs its own tests.
   Each author writes one program, and each task has **3 authors for each language
   and subject**.
6. **Departures from October's protocol.** The todo asks for the existing
   protocol "applied as written". This record changes that line for the points
   below and for nothing else. The pre-registration states each one.

   | Departure | Side it could favour |
   | --- | --- |
   | Only the last successful write of an answer file is compared with the kept copy. The todo allows this change | Firth: its answers are longer and are written in pieces more often, and both samples that the old rule voided were Firth's |
   | An author that stops, or runs out of output, without a complete answer is a failed sample. October replaced it as a crash. An API or infrastructure error is still a crash | Python: in October the output limit reached 7 of 8 Sonnet authors in Firth, who all went on, and none in Python |
   | `AGENTS.md` is not in the authors' directory | Python, slightly: the file has some facts about Firth and its commands, though the public documents have them too. It also tells an author that Firth is being measured, and which way that worked is not known |
   | The verdict comes from `firth run`, with no step limit, and both languages have the same limits on time, memory and output | Firth: only Firth had a step limit in October |
   | Scoring stops at a toolchain failure, as before. It goes on at the same pin if a known good program still runs; the failure then counts against the program that met it | Python: a defect of Firth's own tools can fail a Firth sample |
   | One author writes one program and not the whole set | Neither, as far as is known |

7. **A freeze for the trial.** One commit of `main` fixes the language, the
   library, the public documents, the prompts and the author type until the last
   answer is scored. No Firth program for a scored task is written before it. A
   gap that one meets later becomes a todo and is fixed after the run. The report
   lists what changed in `src/`, `stdlib/` and the documents between the day the
   task list was written and the freeze, with the cause.

8. **Sessions and tokens.** About ten separate sessions, each with only its
   driver and its authors, and at most 8 million output tokens for the subjects of
   the pool and the scored run together, voids and crashes counted. The estimate is
   made again from the pool's measured figures before the scored run starts. If it
   is above the limit, the coordinating session decides again before the run, not
   during it. Today's estimate, which may be off by a factor of two, is 5.4 million
   for the primary subject with both pools, and 9.2 million with Haiku 4.5 if it
   writes as much. So this decision may well be needed.

## Consequences

- The trial can end with a rate for R8 and no answer on S7. That is worth its
  cost only because R8 asks for the rate.
- A pool that clears the line makes headroom likely and not certain: a true Python
  rate of 0.85 passes at most 18 of 24 in 14 runs of 100, and one of 0.75 in 58.
- `todo.s7-real-software-tier` says from now on that DeepSeek Flash is left out,
  as it asks when that subject cannot be reached.
- S7, R8 and the MVP row change only in their own PRs.

## Alternatives rejected

- **Stop after a second miss.** It saves the cost of a run that may not decide
  S7, and leaves R8 without the rate it asks for.
- **Change the tasks until Python misses enough.** Each further pool also raises
  the odds of clearing the line by luck.
- **The ceiling as the pool's only line.** A pool at 21 of 24 would pass and leave
  no room for a gap of 1/6.
- **Take the `sonnet` alias.** It is the easier way. The alias moved from 5.5 to
  5.6 on 22 December, so the subject would change with no decision.
- **October's protocol without change.** Its rules on crashes and on repeated
  writes would each take samples from the longer language only.
