---
node: firth.toolchain.interpreter
status: open
created: 2026-12-22
---

# The reference interpreter's text primitives take time in the length of the text

## Goal

The reference runs a program of 1,000,000 steps in
seconds when it works over a text of hundreds of kilobytes. A `Text` is a list
of bytes, so `text.len` walks all of it, `text.at` and `text.slice` walk to the
position, and `text.concat` copies its left operand. A trace event also still
shows each text on the stack whole, and each sequence with its items.

This does not stop the cases of the tools in `examples/tools/`: they are small, but
for a field of 60,000 bytes in `csv`, which takes about 40 seconds. The larger inputs
that their pages name under "Sizes" are for `firth run`, which uses only the VM. CI runs
those of `count` so. It does not run the 20,000 rows of `csv`, the two documents of
`json`, the three long inputs of `calc`, its input of 1 MiB with a line of 131,072
bytes, 5,000 variables and 1,000 levels, or the four runs of `inventory`. They were run
by hand.

Measured on 22 December 2026 on a 4-core container that other work kept busy
(load 20 to 40), so the times are upper bounds. A compiled loop called
`Firth.Interpreter.run` with `int64Gamma` and no trace. A round of the loop is
13 to 15 steps, one of them the primitive named. Seconds for 1,000,000 steps:

| In each round | text of 1,000 bytes | 10,000 bytes | 100,000 bytes (from 100,000 steps, times ten) |
|---|---|---|---|
| no text primitive | 1.6 | | |
| `text.len` | 2.8 | 12 | 95 |
| `text.at`, middle | 1.1 | 7.9 | 32 |
| `text.at`, end | 1.5 | 14 | 62 |
| `text.slice`, 16 bytes at the middle | 2.6 | 17 | 124 |
| `text.concat`, one byte after the text | 8.6 | 67 | 670 |
| `text.concat`, one byte before the text | 1.5 | 1.8 | 1.5 |
| `text.eq`, the text with itself | 8.9 | 79 | 840 |

So up to about 1 kB the machine's own steps are a large part of the time, and
from about 10 kB the text primitives are nearly all of it.

## Acceptance criteria

- 1,000,000 steps of each row over a text of 100,000 bytes take under 10
  seconds, or the case limit that makes this unnecessary is stated in
  `docs/getting-started.md`. The meaning of `Text` and the theorems about it stay
  as they are, with no `sorry`.
- A trace of 4096 events with a text of 100,000 bytes on the stack does not
  repeat it in every event, nor one with a sequence of 10,000 elements, and the
  comparison with the VM's trace is no weaker. The VM's conformance trace
  repeats it too (`firth test` reads at most 64 MiB from the VM), so both change
  together.
- A test bounds each, and fails on the code as it is now.
- CI runs each input that a page in `examples/tools/` names under "Sizes" and compares
  the output with what the page gives: under `firth test` where the reference is fast
  enough, or else under `firth run`, as for `count`.
- The evaluation compares the executors only on a case with at most 8,192 bytes of
  standard input and files together (`AGREE_BYTES` in `eval/s7/programs/programs.py`).
  That left out 85 hidden cases of the passing programs in the run of 1 January 2027
  (`eval/s7/loop/results-2027-01-01.md`). Once the reference is fast enough, the limit is
  raised for later runs and those cases are compared, or what still cannot be is stated.

## Traceability

Found while closing `todo.reference-world-cost`. `todo.real-programs`,
`todo.text-values`.
