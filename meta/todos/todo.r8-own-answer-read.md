---
node: firth.toolchain.agent
status: done
created: 2026-12-26
---

# The trial's scripts take an author's own answer for the harness's words

Found in the Firth arm of pool 1. An author read a part of its own first answer in its second round. The audit voids that sample, and rightly by the
protocol. The search for private words stopped the driver as well, because `extract.py` counts the whole result of a call that is not
allowed as the harness's words. No score or status is touched.

The driver of the trial, which is not in this repository, had a second fault there: it took the stopped round for one that was over, and would
not have archived it. It is repaired in the trial's kit with a planted case.

## Closed

26 December 2026, after pool 1 and before the pin of the scored run. The planted logs are in `extracted` in `eval/s7/programs/test_programs.py`; the first one fails without the
change. The statuses of all 50 samples of pool 1, derived again from the archived files, are the same as before. The addition of that day to the pre-registration and
`dec.r8-kept-logs` say what changed.

## Acceptance criteria

- Rows of a read of the author's own answer are not searched if each is, whole and with its number, a line of the author's last write to that file. The call
  stays not allowed, and the rows are not kept in the extract.
- `test_programs.py` has a planted log that is refused without the change, and logs that stay refused: a note with the same words elsewhere, another
  number, no number, more or less on the line, a reminder beside the rows, a read before the write, another author's file, and an answer that was written again.
- The change goes in before the pin of the scored run, and changes no status of pool 1.
