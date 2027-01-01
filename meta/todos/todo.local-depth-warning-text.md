---
node: firth.toolchain.agent
status: open
created: 2027-01-01
---

# The warning on more than four locals takes most of what `firth check` prints

In the run with the diagnostics loop of 1 January 2027 (`eval/s7/loop/results-2027-01-01.md`) the
final program of each of the 60 authors had `firth.elaboration.local-depth`, 13 times at the median
and up to 45. `firth check` prints five or six lines for each, at every run. They were 84% of all
characters that the loop showed (2,286,000 of 2,707,984). It is not shown that this failed a program.

## Acceptance criteria

- `firth check` shows the same warning on many blocks in a short form, such as one line for each
  place and the hint once. `--json` still has each in full.
- An error is never shortened or hidden by it.
- A test with the exact expected text covers a file with several such blocks and one error, and it
  fails on the code as it is now.

## Traceability

When the warning is given at all is `todo.stack-depth-lint-threshold`.
