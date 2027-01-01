# Status of Firth

What the language can do today, what is proved and what is only tested, how
well models write it, and what is missing. The [README](../README.md) has the
short form. The [roadmap](roadmap.md) decides which goals are met; this page
does not.

## What Firth can do today

A Firth program is a set of words. Each word declares its stack effect, and
the checker holds it to that. This one sums 1 to n with a tail-recursive
loop (`examples/programs/sum-to.firth`):

```firth
: sum-to
  (forall ρ; ρ n:Int^many -- ρ r:Int^many)
  0 swap sum-acc;

: sum-acc
  (forall ρ; ρ acc:Int^many n:Int^many -- ρ r:Int^many)
  dup 0 prim =
  [ drop ]
  [ dup 1 prim - [ prim + ] dip sum-acc ] if;
```

Run it with `firth run examples/programs/sum-to.firth --entry sum-to --stack '[100]'`
and you get `[5050]`. It is also proved correct in Lean for every `n` of at least
0 whose sum fits in an i64 (`src/proofs/records.json`).

What works, and where to check it:

- **Values.** Signed 64-bit `Int`, `Bool`, `Unit` (its one value is `unit`),
  `Text`, and sequences of any type of data. The primitives are `prim +`, `-`, `*`, `div` and `mod`
  (Euclidean; a zero divisor traps), the comparisons `<`, `<=`, `>`, `>=`
  and `=`, and `and`, `or` and `not`. A result outside 64 bits traps.
  Sequences have `empty`, `len`, `at`, `push`, `set`, `slice` and `concat`. The
  support table is in
  [Getting started](getting-started.md#supported-execution-profile).
- **Structure.** Words, qualified vocabulary names, quotations, `call`,
  `dip`, `if`, and recursion. Tail calls run in constant frames. Named
  `locals` compile to the kernel's `pick` and `roll`, and a `locals` block
  that opens a word must bind its inputs in stack-effect order.
  A word can take or return a quotation, declared in its stack effect
  (`f:[ x:Int -- y:Int ]`), so `each`, `fold` and `map-int` are ordinary
  words (`examples/programs/callbacks.firth`). A quotation held in a local can
  be used more than once (`examples/programs/reused-quotation.firth`). A word can bind type variables
  (`forall ρ T;`) and be used at every type its body allows
  (`examples/programs/generic-seqs.firth`).
- **Data.** `record` and `variant` declarations, with type parameters and
  recursion, `match` with an arm for every case, and sequences of any type of
  data (`examples/programs/expression.firth`, `examples/programs/orders.firth`).
  A `Result Unit Text` is a success with nothing to return, and a `Map Text Unit`
  a set (`examples/programs/unit.firth`).
- **Input and output.** A program takes the `World` and gives it back, and
  reads and writes standard streams, arguments and whole files
  (`examples/io/`, `examples/tools/`).
- **Files and a library.** Programs of several files work through `import` and
  `export` (`dec.multi-file-imports`). The standard library, written in Firth, is
  imported by name (`import "std:decimal.firth";`), not loaded automatically.
- **Diagnostics.** The checker reports the first error in each word it
  checks, not just the first in the program, and names the word. Where it
  can, a hint states an edit the checker has applied and rechecked. For a
  closing bracket that does not fit, the report usually names the bracket that is
  open, if one is, and not which bracket to change. A
  syntax error still stops the file there, and a word that calls one with
  an invalid signature is reported as unchecked
  ([the guide's section on diagnostics](firth-agent-guide.md#6-deterministic-diagnostics)).
- **Example programs.** `firth test examples/programs/cases.json` runs 397 cases
  of the small programs, including sort, sieve, gcd, Fibonacci and factorial:
  322 expected values, 33 expected traps, and 42 programs that the checker must
  refuse. The five tools under `examples/tools/` (`calc`, `json`, `csv`,
  `inventory` and `count`) read input and write output, each with a specification
  and its own cases. The earlier inventory allocator (`examples/inventory/`) passes all
  53 cases of its fixed contract: 30 run on the VM and the reference interpreter,
  and 23 are invalid inputs its host must reject
  (`python3 examples/inventory/run_cases.py`).
- **Proofs about programs.** `src/proofs/records.json` lists each contract that is
  proved in Lean over the reference interpreter, and the words it covers. One of
  them is the whole of that allocator: conservation, no over-allocation, the
  fulfilment policy, i64 range and a cost bound. That meets goal S5 in the
  [roadmap](roadmap.md). The allocator host's ID encoding and the way it attaches
  results to IDs are proved too and run from Lean; its JSON handling (the Python
  checks and transport, and the Lean executable's JSON glue) is tested, not proved.
  Two more contracts are about `batch.allocate`, the allocation word of the newer
  tool in `examples/tools/inventory/`, which takes the order IDs as text. They are
  about `batch.firth` compiled by itself. One is about `main` of the whole tool: with
  status 0 it has written to standard output the one output that its page gives for the
  input, and with any other status it has written nothing there, and the input has no
  output. Which error it then reports, and with which status, is tested, not proved. The
  other four tools are tested only.
  Two contracts are about `map.get` and `map.put` of the standard library, for a
  map from `Text` to `Int`: a key that was put has its value and any other key what it
  had. Two are about `text.lines` and `text.words`, which leave the lines and the words
  of a text. Two are about `decimal.show` and `decimal.parse`: every `Int` is written,
  and every text that writes one is read. One is about `seq.sort` for integers: for any
  test that uses only the two integers it is given, answers for the integers of the
  sequence and is an order, it leaves the same integers in that order, and it is stable.
  Four are about `seq.fold`, `seq.map`, `seq.filter` and `seq.find` for integers and any
  quotation that does, within some bound and with its arguments alone, what a function
  says of the elements. These five records do not cover a test or a quotation that calls
  a word of the importing program.
  `core.min-int` and `core.max-int` have contracts too. The other words of the library have none of their
  own, and are tested (`todo.standard-library`).

## Verification and its limits

Lean mechanises the core kernel metatheory, including determinism, preservation
and progress. Preservation and progress are proved for well-typed configurations
under a well-typed dictionary, as the specification states them
(`spec_preservation` and `spec_progress` in
`src/interpreter/Firth/SpecTyping.lean`); a primitive declared partial may stop a
run. The specification's typing and reduction rules, restated in
`src/interpreter/Firth/SpecRules.lean`, are proved equal to the mechanised ones,
and, under a well-typed dictionary, no run of the reference `Γ` from a well-typed
configuration duplicates a linear value or consumes one twice
(`standardGamma_run_linear`).
Goal S1 in the [roadmap](roadmap.md) is met on this evidence, and its row lists
the gaps that remain. The compiler types every word again by the kernel's rules,
with a checker that is proved sound, before it makes an image: the words of every
image that the compiler makes are well typed in the kernel
(`compileWords_wellTyped` in `src/compiler/Firth/LoweringFacts.lean`). An image
made before and given to `firth run <image>` is not checked. `firth check`
compiles, so it does so too. The starting stack of `firth run` and `firth test` is
typed by the same rules before anything runs, and so is that of a request to
`firthReferenceRun` that gives the declared types. A run of the reference runner from
there ends with a stack of the output that the word declares, or at a fault of a
primitive declared partial, or when its fuel is spent (`compileWords_start_safe`). The VM's own adapter,
`vm-run`, takes a stack of any types (`todo.kernel-checked-elaboration`), and a
generic word is typed only at the types it is used at. The program proofs above run
over the reference interpreter, and `src/proofs/records.json` binds each one to the digests of
the word bodies it covers.

The compiler's lowering is proved to simulate the
reference interpreter on the target semantics, a Lean model of the VM's
contract (`compileWords_correct` in
`src/compiler/Firth/LoweringSimulation.lean`), and a proof record can name a
target theorem that carries its contract to the compiled image
(`src/compiler/Firth/ContractTarget.lean`), for the kernel cost only and
except where the target exceeds its 256-frame call-depth bound. The contracts
of `allocate-batch`, the earlier allocator's word, of `batch.allocate`, of `main` of
the `inventory` tool, and of
`map.get`, `map.put`, `text.lines`, `text.words`, `decimal.show`, `decimal.parse`,
`seq.fold`, `seq.map`, `seq.filter`, `seq.find` and `seq.sort` are carried to that model
this way. For a
well-typed program, a run that holds the `World` is covered too, unless it
quotes the `World` (`todo.compiler-linear-captures`): in source, a `World`
named as a local and used inside a quotation run by `call` or `dip`, or an
explicit `quote`, inside an `if` branch as anywhere else.

The Rust VM is not proved: it is tested against the target semantics and the
reference interpreter, and `specs/tcb-boundary.toml` lists the parts that stay
trusted. The VM has two executors. `firth run` uses the production executor, which
is tested against the other one and the reference, and which no theorem is about.

`firth test` compares four executors, byte for byte where a program writes
something ([Getting started](getting-started.md#saved-regression-tests)). Two of
them, the VM's second executor and the Lean model of its instructions, stop at 256
nested calls and at 1,000,000 steps. A case past that is decided by the reference
and the production executor, and its line says so. The
older portable runner, `tools/loop/firth_run.py`, compares successful terminal
outcomes, final stacks and kernel-comparable cost. It validates finite trace
bounds but does **not** claim full trace equivalence, and it refuses a run over a
`World`. VM administration is reported separately from kernel cost. Fuel
exhaustion and integer overflow are failures, not successful comparisons.

CI builds Lean, runs its suites, the proof escape-hatch audit and the
proof-pin checks, and checks the Rust VM. It then executes the authored corpus,
the documented multiword examples, the example programs against their expected
results, the cases of the tools under `examples/tools/`, `count` on the inputs of
megabytes that its specification names, the earlier inventory allocator's fixed
acceptance corpus and cost bound, and a seeded differential campaign.
Python regressions exercise request wiring and provenance tampering. The examples are implementation fixtures, not evidence of
independent agent authorship; that is what the S7 eval measures. Passing the
finite corpus is not a universal compiler proof.

## How well models write it

The S7 eval ([eval/s7/README.md](../eval/s7/README.md)) gives a model the docs
and fixed tasks, then scores its answers against hidden tests. In some runs, not in
the newest, the same tasks in Python are the baseline. Of the scored runs only the two
newest, which share their tasks, measured Firth with records, input and output, and most
of its standard library.

### The run with the diagnostics loop, 1 January 2027

`claude-sonnet-5-5` wrote the 20 programs of December's trial (next section) again, in
Firth alone, with three fresh authors for each. Each could check and run its own program
as often as it liked, and **55 of 60 passed**
([results](../eval/s7/loop/results-2027-01-01.md)). Of the first programs that the authors
ran, some of them only probes or parts, 21 of 60 would have passed. Its limits:

- It is one model. Without the loop two others passed far less in Firth, on smaller
  tasks (below).
- The tasks are about bytes and integers and were chosen in December so that Python
  sometimes fails. They were chosen for this run after December's results on them were
  known.
- There is no comparison with Python. Nor does the run show what the loop is worth:
  the prompt and the language had changed since December too.
- The hidden cases are public. A hook refused every call of an author to a file that is
  not its own, but there was no sandbox around the authors
  (`todo.s7-author-enforced-allowlist`).
- Agents of this project prepared, ran and scored it, and nobody else has checked it.

### The trial of whole programs, 27 to 31 December 2026

`claude-sonnet-5-5` wrote 20 programs in each language, three fresh authors for each
task and language ([results](../eval/s7/programs/results-2026-12-31.md)). The programs
read input, hold data and write output. For 15 of the 20 tasks the reference in Firth
has over 500 lines. An author could neither check nor run its program. If its first
answer failed a visible case, it saw the outcome and answered once more. "Passed" means
that every visible and hidden case passed, not that the program is right.

| Passed, of 60 | Firth | Python | By the rule fixed beforehand |
| --- | --- | --- | --- |
| First answer | 29 | 27 | no difference shown |
| Within two rounds | 44 or 43 | 30 | Firth materially higher |
| Within two rounds, error text not compared | 46 or 45 | 48 | no difference shown |
| Within two rounds, without the cases marked for bytes, text mode and 64-bit limits | 44 or 43 | 47 | no difference shown |

One Firth program is withheld and was not scored, so it is counted both ways. The
report's answer to whether Firth is worth reaching for over Python, for code that a host
runs unread, is "Yes, for programs of this kind". Its limits:

- The tasks are about bytes and integers and were chosen so that Python sometimes
  fails. They say nothing about ordinary work.
- In 15 of the 30 Python programs that failed, the only mistake was a byte that is
  not UTF-8, printed as an escape in an error message.
- The lead comes from second tries. Firth's authors got 27, each after a refusal by the
  checker. Python's got 4: 29 of its 30 failed programs had passed every visible
  case at the first answer.
- With error text not compared, the first answers are 30 in Firth and 44 in Python,
  which the same rule would call materially higher in Python (not planned
  beforehand).
- With the withheld program as failed, leaving out any one of 11 tasks changes the
  answer to "not shown" (not planned beforehand).
- The runs do not show that the checker caused the lead. No rule of Firth would have
  prevented a Python failure outright. Two readers, both models, judged that 26 of
  the checker's 34 refusals caught no real error; 20 of these were a wrong count of closing
  brackets.
- An author wrote 140,742 output tokens on average in Firth and 12,632 in Python,
  about 11 times as many.
- Haiku 4.5 was left out, for its cost. That favours Firth in what is reported.

Goal S7 is open in the [roadmap](roadmap.md). Still to be measured are tasks not
chosen for a weakness of Python, and both languages under equal conditions with authors
that check and run their own programs (`todo.s7-further-set`). The run of 1 January had
such authors in Firth alone.

### The scored trial of 11 October 2026

Six tasks, larger than those of the earlier runs but smaller than those of December,
on a Firth without records or input and output. There was one round of feedback, and
the comparison was fixed before the run
([results](../eval/s7/harder/runs/2026-10-11-scored/results.md)). The table counts
tasks passed.

| Model | First attempt, Firth | First attempt, Python | Within two, Firth | Within two, Python |
| --- | --- | --- | --- | --- |
| Sonnet 5.5, 8 authors a language | 35 of 48 | 46 of 48 | 44 of 48 | 48 of 48 |
| DeepSeek v4.1 Flash, 8 authors a language | 0 of 48 | 43 of 48 | 0 of 48 | 48 of 48 |
| Haiku 5.5, 2 authors in Firth and 5 in Python (incomplete, not a result) | 0 of 12 | 30 of 30 | 0 of 12 | 30 of 30 |

By the rule set beforehand, Python was materially better for Sonnet at the first
attempt and for DeepSeek on both measures. Sonnet within two attempts counts as
parity, because both languages were near the ceiling. Goal S7 asks for a
materially higher pass rate in Firth, and in this trial no model showed one.

### The earlier runs, on 20 smaller tasks

Sub-agent authors also see `AGENTS.md`. Both models scored 20 of 20 in Python in
run 4 (28 September 2026).

Claude Sonnet 5 wrote these in Firth about as reliably as in Python: 19 of 20 on
its first answers in run 4, and 20 of 20 after feedback. It was much slower,
though. In run 4 its first answer took about 6 minutes, against 11 seconds
in Python.

Claude Haiku 4.5 mostly failed. Runs 5 to 13 were Haiku only, and each sample
gets two rounds of checker feedback:

| Haiku 4.5 runs | Samples | Tasks passed per sample, after feedback |
| --- | --- | --- |
| Runs 4 to 8 | 1 to 4 a run | 0 to 8 of 20 |
| Run 9 | 4 | 3, 12, 17 and 0 of 20 |
| Run 10 (control) | 10 per arm | 0 to 13 of 20 |
| Run 11 | 20 per arm | 0 to 17 of 20 |

Run 9 looked like a jump, but run 10 re-ran its build and run 8's side by
side and the gain didn't reproduce. That fits sample-to-sample variance
better than an effect of the multi-error feedback. Run 11 told arm B to use
`locals` instead of stack shuffling. Authors did as asked (shuffle words
fell from 37% of first answers to 6%), but tasks passed were 154 against 177
across 20 samples an arm, which isn't significant. Runs 12 and 13 let
authors run the checker themselves. Both stopped early without a result.
Most authors given the checker made calls the protocol doesn't allow, such
as extra pipes after the check command or reads of its saved output, and
each of those voids the sample.

So on these tasks Haiku could not write Firth reliably, and even Sonnet was slow.
Haiku 4.5 has not been measured since. Sonnet 5.5 was still slow in December: its
first answer took 11 minutes in Firth and 1 in Python, at the median. Each run's
full results are in the eval README.

## Known gaps

- Records and variants hold data only, not a quotation or the `World`, and
  `tools/loop/firth_run.py` does not read or print values of one; the `firth`
  command does (`todo.first-class-data`, `todo.data-declarations-and-match`).
- There is no network. A file is read or written whole. Source refinement
  annotations are rejected rather than checked.
- `firth run` has no limit of steps or time unless `--fuel` gives a number of steps,
  so a loop that never ends runs until you interrupt it.
- Memory limits a run: 7/8 of what is free when it starts, or what `--memory` gives, or
  less if `ulimit -v` or `ulimit -d` says so. A recursion that never ends stops there with
  status 70, after it has taken that memory. Several such runs at once can use up the
  machine. `firth test` stops a case at its `fuel` too.
- On macOS a run has the same limit, and is stopped and reported before what macOS
  charges it for, or what the VM has allocated, passes it by more than about 5 %. One case
  is not covered: a program that drops many values and keeps a few small ones among them
  can hold whole pages that neither number shows. In the worst case measured, a process
  held 2.9 times the most that had been counted at any time before, and more rounds would hold more
  (`todo.macos-uncharged-pages`).
- No package manager or language server. The standard library is small:
  [the agent guide's section 2](firth-agent-guide.md#2-lexical-rules-and-source-files)
  lists all of it.
- Linux is tested in full, in CI on Ubuntu 24.04. On macOS 15 CI tests the VM, the `firth`
  command (`firthCliTest`) and some programs, without blocking a merge. Of the
  case files of `stdlib/` it runs that of `decimal`, and none of `examples/library/` or
  of the tools other than calc. It does not test what only Linux has either: `ulimit -v`,
  access control lists of its kind, and files of another owner. An argument after `--`
  that is not UTF-8, or holds U+FFFD, is refused on macOS (`todo.real-host-limits`).
- Most of the PRD's goals S1 to S7 are open, among them S2 (sustained differential
  fuzzing), S3 (live patching), S6 (a third-party VM) and S7 (measured machine authorship
  against a mainstream-language baseline). The [roadmap](roadmap.md) has the status of all.
