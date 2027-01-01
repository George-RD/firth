---
id: dec.mvp-row-task-set
nodes: [firth.toolchain.agent]
status: accepted
related: [dec.r8-trial-readings, dec.r8-kept-logs, dec.real-software-direction, dec.agent-development-rules]
date: 2026-12-31
---
# The row "MVP agent authoring" is measured on the tasks of December's trial

Accepted on 31 December 2026 by the coordinating session (`https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K`), under the delegation
that `dec.real-software-direction` records. Drafted by the agent that prepares the run, which did not approve it. The independent reviewer of the pull request that adds
this record checks the decision as well as the diff (rule 14). **Everything here was decided after the results of December's trial were known, and before any author of this run had started.**

## Context

The row asks for "a fixed task set written before any trial (about 20 tasks, several at allocator weight)". It names no
set. `eval/s7/README.md` names `eval/s7/mvp_tasks.py`, frozen on 28 September 2026 with five tasks at that weight:
"several cooperating words, nested loops or rebuilding a sequence, and more than one output".

The library has grown since. With `std:sequence.firth`, `sort` and `merge-sorted` are one line each, `histogram` is four lines
in one word, and `ledger` is eight lines without a nested loop or a rebuilt sequence. These four versions stand at the end of this record. Only `allocate-batch` still
fits the description. **One is not several, so a run on that set cannot meet the row as written.** This was seen before
any author of the run had started.

## Decision

1. **The set of the run is the twenty scored tasks of the trial of whole programs** (`eval/s7/programs/`), with their
   specifications, visible cases, hidden cases and references byte for byte as they were scored. The row's words do not change.
2. **How the words are read.** "Written before any trial": the specifications were committed, encrypted, before any model was
   given a task of the trial, and the hidden cases before the first scored author. The set has since had one trial, in
   December. It was not written or changed in the light of one. "Several at allocator weight": four tasks are allocations, and 15 of the 20 Firth
   references have over 500 lines, where the inventory allocator has 115.
3. **A pass** is the trial's: the checker accepts the program, it runs, and output, error output, exit status and files are right byte
   for byte in every visible and every hidden case.
4. **Nothing is left out.** `r8-013`, whose text was withheld in December, was an answer and not a task, so all twenty tasks stay.
   December's rate is given beside the new one in both counts, 44 and 43 of 60, as a description and without a test.
5. **The language is `b5a8759` of `main`.** It leaves out #394, new reports on brackets, which was an open pull request on 31 December 2026. They were designed from the refused
   answers of December's authors, on these same tasks. The report says whether it had merged by the time of the run.
6. **The prompt has three documents and not the library's source:** `docs/getting-started.md`, `docs/firth-agent-guide.md` and `examples/programs/README.md`. The row says "only the
   guide", the README of the evaluation names these three for this row, and the guide lists every word of the library with its effect. December's prompt had the
   source as well, so the two rates differ in that too.
7. **One model:** `claude-sonnet-5-5` at medium effort, 60 authors, three for each task. A second run with Haiku 5.5 was planned and is dropped before any author: at this size it
   would double a cost of about 8 million output tokens and add nothing that the row asks.
8. **Three readings of the row** (rule 2). (a) Its "retained transcripts" are the extracts of `dec.r8-kept-logs`, for the reason given there: a raw log holds private text. They hold every call of the
   author's (of a stopped one the tool and a digest of its input) and every program that it ran with its result, and name the model and the date. (b) Reading `result.txt` takes the place of `./try`, the loop that the README defines for this row. It does the same: it checks and runs
   the program on the visible cases or the author's own input, as often as the author likes. What isolation there is: every program runs in the sandbox of `isolate.py`, and the author has three tools and a hook that
   stops every other call and file. What there is not: a sandbox around the author, which the README describes as enforced. The hidden cases are kept from it by refused calls. (c) No rate in Python is taken, though the README has one beside Firth's: the row does not ask for it.
9. `mvp_tasks.py` stays as it is, a regression set and the set of the earlier runs. `eval/s7/README.md` no longer calls it the set for the row.

## What was rejected

- **To run the old set and read the weight as it was in September.** Easier, and it narrows the row (rule 2).
- **To write at least four new tasks and add them to the old set.** It would give tasks that nobody has seen, and it would leave 19 small tasks that were
  tuned on for months to decide the rate. It costs new specifications, cases, references and their review. It is the way to take if this record is refused.
- **To wait for #394 and pin the language after it.** It would measure what a user gets, with a gain on this set that may not hold elsewhere: 20 of the 34 refusals in December were a
  wrong count of closing brackets.
- **To keep the library's source in the prompt,** as in December. It would make the two rates easier to compare, and it is more than the row gives an author.

## Consequences

- The set and its results were known when it was chosen. The rate of a run with the loop is likely to be higher than December's, and this was
  known too. The report says both, and says that the choice was made after the results.
- Changes to `main` between the freeze of December (`9c65acb`) and `b5a8759` were made by agents that could know the tasks. The report lists them.
- The programs read files and arguments. So the loop runs every program in the sandbox of `isolate.py`, as scoring does.
- An author costs much more than on the old set. December's authors in Firth wrote 140,742 output tokens on average, without a loop.

## The four short versions

Written on 31 December 2026 by the agent that prepares the run. `harness.score`, the function behind `eval/s7/harness.py score --lang firth --tier mvp`, passed all four on every visible and hidden case, with the packaged tools of `9fbe82a`.

```firth
import "std:sequence.firth";
: main ( xs:Seq Int -- sorted:Seq Int ) [ prim < ] seq.sort;
```

```firth
import "std:sequence.firth";
: main ( xs:Seq Int ys:Seq Int -- merged:Seq Int ) swap [ prim seq.push ] seq.fold [ prim < ] seq.sort;
```

```firth
import "std:sequence.firth";
: main ( xs:Seq Int k:Int -- counts:Seq Int )
  locals { xs k }
  { 0 k seq.range
    [ locals { v } { xs [ v prim = ] seq.filter prim seq.len } ] seq.map };
```

```firth
import "std:sequence.firth";
: step ( balance:Int rejected:Int tx:Int -- balance:Int rejected:Int )
  locals { balance rejected tx }
  { balance tx prim + 0 prim < [ balance rejected 1 prim + ] [ balance tx prim + rejected ] if };
record Books { balance:Int rejected:Int }
: main ( start:Int txs:Seq Int -- balance:Int rejected:Int )
  locals { start txs }
  { txs start 0 Books.pack
    [ locals { b tx } { b Books.unpack tx step Books.pack } ] seq.fold Books.unpack };
```

## Note of 1 January 2027

Point 2 says that the set "was not written or changed in the light of" a trial. That says too much. The hidden cases were written after the calibration
of December's trial, on eight other tasks, had been scored (`eval/s7/programs/pre-registration.md`, addition of 26 December 2026 on the scored run, "What was known by then").
The specifications and visible cases were fixed before any model was given a task of that trial, and no author of a trial had been given a task of this set before its
hidden cases were final. The agents that wrote the references had solved the tasks by then, and the last changes to the hidden cases were asked for by arbiters who had
seen those references. The decision does not change.
