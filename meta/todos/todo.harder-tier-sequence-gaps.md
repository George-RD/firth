---
node: firth.language.surface
status: open
created: 2026-10-02
---

# Gaps found writing the harder S7 tier's references

Writing the Firth reference solutions for the harder S7 tier's calibration
pool (`eval/s7/harder/reference/calibration/firth/`) needed these, which
Firth does not have. Each was written by hand in the program; none blocked
a task.

- No equality on `Bool`: `prim =` takes two `Int`s
  (`firth.type.primitive-input-mismatch`), so "do the signs differ" in
  `rpn` became nested `if`s. In calibration, Sonnet's first `rpn` answer
  in Firth failed on exactly this (sonnet-firth-1, `eval/s7/harder/README.md`).
- No way to shorten or splice a sequence: no pop, remove-at, insert-at or
  slice. A stack (`rpn`), a cache with removal (`lru`) and insertion into a
  sorted sequence (`merge-ranges`) each rebuild the sequence element by
  element, which is O(n) per step and several helper words each.
- No `abs`, `min`, `max`, or quotient rounded toward zero; each program
  defines its own.

Writing the second calibration pool's references
(`eval/s7/harder/reference/calibration2/firth/`, 2 October 2026) hit these
as well, again written by hand in each program:

- No bitwise operations: the `elevator` reference keeps a set of floors as
  an `Int` mask through `div` and `mod` by a table of powers of two.
- No records, tuples or sequences of sequences, so state with several
  fields travels as separate stack arguments or is packed into one `Int`
  (`elevator`), and a loop over many named values pays for each name on
  every step. The `elevator` reference went through four designs to fit
  the step budget.
- The same `zeros` and `add-at` helpers are written again in several
  files.

Writing the third calibration pool's references
(`eval/s7/harder/reference/calibration3/firth/`, October 2026), much larger
programs, hit these as well, again written by hand in each program:

- No multi-way branch: `mini-cpu` dispatches 25 opcodes through a tree of
  nested `if`s.
- No early exit or error result: `blackjack` voids a round when the shoe
  runs out by having the draw word set the position past the end of the
  shoe, every drawing loop test that position, and both arms of every `if`
  on the way return the same shape with dummy values.
  Since 22 December 2026 the standard library has `Result`, and
  `result.and-then` runs a step only if the one before it succeeded. What is
  left was met in the CSV aggregator: `add-rows` in
  `examples/tools/csv/totals.firth` reads a row and adds it to its group, and
  either can fail. `result.and-then` passes one value on, so the two steps leave
  a record, `Step`, with the groups and the next place, declared for this word
  alone. The first version had no `Step`: one `match` stood inside the other,
  and both had an arm that reported the error.
- No records still costs most here: `mini-cpu` packs its whole machine
  (registers, memory, two stacks, flags, status, program, output) into one
  `Seq Int` with named slot offsets; `bank-days` and `blackjack` pack
  transactions and hands into flat sequences with a fixed stride.
- No fixed-width arithmetic or shifts: 32-bit wrapping is written as add
  2^31, `mod` 2^32, subtract 2^31, and shifts through a 32-entry table of
  powers of two.
- No sequence fill or concatenate: `repeat`, `append`, `slice` and
  zero-fill are hand-written loops in several files.
- An identifier cannot contain `_`, so task input names such as
  `credit_ppm` must be renamed (`firth.syntax.unexpected-token`).
- Words with many locals cost many kernel steps per call
  (`LOCAL_DEPTH` warnings at 15 to 20 locals); `bank-days` had to skip
  quiet days in a tight loop to fit its first, larger bounds.

Writing the scored set's references
(`eval/s7/harder/reference/scored/firth/`, 10 October 2026) hit most of
the above again (no records, no bitwise operations, no fill or slice, no
`min` or `max`, no multi-way branch, many-locals cost), and these as well:

- `prim and` and `prim or` evaluate both sides, so a bounds test cannot
  guard the read it protects: `p < n and pat[p] = c` traps when `p` is out
  of range, and every guarded `seq.at` becomes a nested `if` (`regex`,
  `checkers`, `warehouse`, `cache-sim`). An author of the run with the diagnostics
  loop failed on it on 1 January 2027 (`mvp-019`, `eval/s7/loop/results-2027-01-01.md`): it tests
  that a text has at least two bytes and cuts out the first two, on both sides of one `prim and`, and
  a shorter text traps. None of the three documents that it was given says that both
  sides run.
- No bitwise operations cost most in `regex`: its first reference kept
  position sets as `Seq Bool` and ran past the 1,000,000-step budget on
  inputs within the drafted bounds
  (`eval/s7/harder/runs/2026-10-10-regex-seq-bool/drafted.tsv`); the kept one
  holds a set as bits of one `Int` and ORs
  through a 1,024-entry literal table five bits at a time.
- No pop or shrink: `sokoban`'s undo history keeps a separate depth and
  overwrites stale slots.
- `use` is a keyword, so it cannot name a word (`cache-sim`).

Writing about 20 larger programs in December 2026 met the bits again. `6 3 prim and` is
refused with `firth.type.primitive-input-mismatch`, since `prim and` and `prim or` take
Booleans alone. So the union of many small sets of small integers goes element by element:

```firth
import "std:sequence.firth";
: union ( a:Seq Int b:Seq Int -- c:Seq Int )
  [ locals { all x }
    { all [ x prim = ] seq.any? [ all ] [ all x prim seq.push ] if } ] seq.fold;
```

which searches the union so far for each element of `a`. With lengths `n` and `m` that is up
to `n * (n + m)` comparisons, where one operation on two `Int`s would
do for up to 64 members. Primitives for this change `Γ`, so they need an accepted decision
and the theorems proved again in the same PR (rule 7 of `AGENTS.md`). The decision says how a
negative `Int` is read and what a shift by less than 0 or more than 63 does. A set of small
integers in the library, kept in a `Seq Int`, would need neither, and should be measured
beside it.

## Acceptance criteria

- For each gap, either a primitive or library word with a stated stack
  effect, checked on both hosts with expected results written independently,
  or a decision record saying why it stays out and what an author writes
  instead, reflected in the agent docs.
- The agent guide says that `prim and` and `prim or` run both sides, and shows the form that is
  safe: an `if`, or a word such as `text.starts-with?`.
- Any change to an S7 input (the agent guide, getting-started, the examples
  README) lands outside a run's authoring window, per the S7 rules.
