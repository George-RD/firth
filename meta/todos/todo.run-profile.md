---
node: firth.toolchain.agent
status: open
created: 2026-12-31
---

# Nothing shows which word of a program takes the time

Found while writing about 20 larger programs. When a program is slow, `firth` gives no
help to find out where. `firth run` prints no steps and no times. `firth test`
prints the kernel cost of a case, which is one number for the whole run. `--trace` compares
the first 4,096 steps, and shows none of them when they agree. What is left is to write a
case for each word that is suspected, or to change the program and look again:

```firth
import "std:sequence.firth";
: main (w:World^linear -- w:World^linear)
  0 1000 seq.range [ prim < ] seq.sort prim seq.len locals { n }
  { n 0 prim > [ "done\n" ] [ "none\n" ] if prim io.write-out };
```

Nothing here says how many of the steps are in `seq.sort`, or in which word of it.

## What it would help

A model that writes a program would see the word to change, in place of guessing. A loop
that is quadratic without need, such as the one of `todo.other-value-made-in-advance`,
would show at once.

## Acceptance criteria

- `firth run` has an option that writes, after the run, the steps spent in each word and
  the number of its calls, with the names as the source writes them
  (`helper@lib/math.firth`). It says whether the steps of the words it calls are counted
  in, and how a tail call is counted.
- The program's own output and status do not change, and a run without the option takes no
  more time than before: the executor by `tools/loop/run_production_bench.py`, and the
  whole of `firth run`, with checking and loading, by a timing before and after.
- A test compares the counts of a small program with numbers worked out by hand, and a
  planted fault that charges a step to the caller fails it.

## Traceability

`todo.firth-command`, `todo.program-fault-location` (which names compiled words, not
places in the source).
