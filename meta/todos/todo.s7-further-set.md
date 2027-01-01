---
node: firth.toolchain.agent
status: open
created: 2026-12-31
---

## Goal

Find out whether Firth's lead in the trial of whole programs holds when it does
not rest on one slip. In that trial (`eval/s7/programs/results-2026-12-31.md`)
15 of the 30 Python failures were only a byte that is not UTF-8, printed as an
escape on standard error. No visible case showed the rule, and none showed the
other slips, so 29 of the 30 authors never learned that their program was wrong.
With error text not compared, or without the marked cases, no difference was
shown. The tasks were chosen so that Python fails some of the time, and Firth's
authors wrote about 11 times the tokens.

This is what keeps goal S7 open (`docs/roadmap.md`): the lead is
shown only on tasks chosen so, and the other scored trial of the same model, on 11
October 2026 and on an earlier Firth, showed none. There it was parity at the ceiling
within two rounds, and Python materially higher on the first answer. Row S7 also names
the row "MVP agent authoring", on which it builds. That one is Met since 1 January 2027,
on a run in Firth alone, so row S7 now names as missing a comparison of both languages
with the diagnostics loop. Of the two ways in the criterion on effort below only the
second, authors that run their own programs, would give it. If the set is run the first
way, that comparison gets a todo of its own before this one closes.

In the criterion on effort below, equal effort is the design of this trial and no bar
that S7 sets. Authors that check and run their own programs are more than that. The run
of 1 January 2027 (`eval/s7/loop/results-2027-01-01.md`) had such authors, in Firth alone
and on the tasks of December. So it is no comparison with Python and not this further
set.

## Acceptance criteria

- A further set of whole programs, written and pinned before any of its trials,
  whose tasks are not chosen for a weakness of Python. How they were chosen is
  written down, and somebody who did not write them checks it.
- For each task the visible cases show every rule of its page about bytes: bytes
  that are not UTF-8 in the output and in each kind of error message, the bytes
  that separate fields, and carriage returns.
- Holes in the hidden cases are looked for with as many planted slips in Firth
  as in Python.
- Effort is equal, or authors in both languages can run their own programs on the
  visible cases, with `firth check` for Firth. The pre-registration says which,
  and how equal effort is measured.
- Tasks, samples and the rule of comparison are fixed beforehand. The first
  answer, the final one and the tokens stand in one table.
- The report says beside its answer whether the lead of 31 December held, and gives
  the results of all scored trials of the same model together.

## Traceability

`dec.real-software-direction` section 1 (R8). Follows
`todo.s7-real-software-tier`. `todo.s7-author-enforced-allowlist` has what an
author who may run the checker needs.
