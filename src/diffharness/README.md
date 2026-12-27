# Portable differential execution

The driver builds and invokes the real Firth elaborator, Lean reference
interpreter, compiler and Rust VM. Python generates source, coordinates
processes and states what each generated fragment must compute (the oracle
below); it does not run Firth source.

From the repository root with the pinned Lean and Rust toolchains installed:

```sh
python3 src/diffharness/harness.py run --seed 0 --seed 1 --seed 20260909 --cases 24
python3 src/diffharness/harness.py replay .firth-differential/seed-.../original.json
python3 src/diffharness/harness.py shrink .firth-differential/seed-.../original.json --shrink-steps 64
python3 tools/loop/test_diffharness.py
```

The default campaign is 72 cases: 24 per seed, each containing one to six typed
fragments. `--size` changes the maximum fragment count (up to 24). Each index
rotates through a required feature, then composes randomly selected fragments
with independently seeded literals and row inputs. The same seed and index
produce the same recipe for this generator version. Replay checks the saved
source against its recipe and executes those exact bytes, not a new random case.

The profile includes signed integers, Booleans, `unit`, row-polymorphic inputs, both
external conditional branches, multiword calls, qualified names, locals, nested
quotations, quote/call, compose, dip and swap, and the integer primitives `+`,
`-`, `*`, `div` and `mod` with both operand orders. Conditionals are also driven
by `<`, `<=`, `>`, `>=` and `=`, combined with `and`, `or` and `not`. In one
comparison in four the literal is set to the value it is compared with, since
equal values are where `<` and `<=` (or `>` and `>=`) differ; that value is the
oracle's, before the fragment runs. One literal in five is an
edge value (`MIN`, `MAX`, their neighbours, `-1`, `0`, `1`, `2`, `±2^31`,
`±2^32`); the rest are from -50 to 50. Cases therefore reach zero divisors,
`MIN div -1` and signed 64-bit overflow. Every original and reduced source is
re-elaborated.

### Expected results

`expected()` in `harness.py` is an oracle written from the documented meaning
of each fragment, not from either host: division is Euclidean (the remainder is
never negative), a zero divisor faults, and `+`, `-`, `*` or `div` faults when
its result leaves the signed 64-bit range. That meaning is the same on both
hosts: the reference interpreter runs under the checked registry, as the VM
does (`dec.int64-arithmetic`). It gives the final stack, or the fault with the
faulting primitive's two operands left above the row input. Each host must match it
exactly; otherwise the case is `oracle-mismatch`, naming the host. This catches
a bug the reference and the VM share, which host agreement cannot (rule 10 in
`AGENTS.md`). Its hand-worked checks and planted shared bugs (truncating
division, a signed remainder, swapped operands, a reversed `<`, `<=`
computed as `<`, `>` as `>=` and `>=` as `>` at equal values, a VM that
returns 0 for a zero divisor, an unbounded reference, both hosts wrapping on
overflow) are in `tools/loop/test_diffharness.py`.

Two outcomes pass, each only when both hosts match the oracle:

- `agreement`: both succeed, and stacks, kernel cost and traces match.
- `expected-trap`: both fault where the oracle says a zero divisor or an
  overflow faults, and up to the fault the stacks, kernel cost and traces
  match, after the VM's charge for the faulting instruction is removed; both
  cost reports and the world observations are validated as on success. The
  stack at the fault alone cannot tell the right step from an earlier one that
  leaves the same operands: a VM that faults on the `div` of `MAX 1 div 1 +`
  holds the operands both hosts hold at the `+`, and is a
  `kernel-cost-mismatch`.

A fault on one host only, an overflow the reference runs past included, never
passes: `compare` calls it a `trap-mismatch`, and the case is then reported as
`oracle-mismatch`, naming the host that is wrong. Before
`dec.int64-arithmetic` the reference's integers were unbounded and such a run
passed as `expected-portable-overflow`; that class is retired.

Raw VM cost may differ. Both hosts exhausting fuel is
`bounded-fuel-inconclusive`, not agreement. One-sided exhaustion, a trap the
oracle does not predict, checker/compiler rejection, malformed transport and
process failures have separate failure classes and all fail the finite gate.
The oracle does not model cost, traces or fuel; those keep the checks below,
and a fault is compared up to the fault as above.
A process timeout is distinct from interpreter/VM fuel exhaustion. The fuel
budget defaults to 4096 per generated case and is bounded by the gate's
`MAX_FUEL`, the largest budget the VM adapter accepts. Each host records at
most `MAX_TRACE_EVENTS` (4096) trace events.

An agreement also compares the two traces event by event through the gate's
`compare_traces`: both traces are projected onto kernel-charged steps, their
lengths and per-step charges must match, and when no intermediate stack holds
a quotation every projected stack must be equal. A projected event that
differs is the `trace-mismatch` failure class. Every generated case starts
with `[ ] [ dup drop ] if`, so intermediate stacks hold quotations and the
campaign records the label `unsupported-quotation-values` in its summary's
`trace_comparisons` rather than a stack-for-stack agreement; the label is
neither a failure nor agreement.

## Evidence and replay

`--artifacts DIR` selects the output directory; the default is
`.firth-differential/`. Each failed case gets an exclusive subdirectory holding
`original.json` and source, plus a bounded reduction where eligible. JSON
retains every attempted adapter's request, stdout, stderr, exit, decoded
response and failure classification. Output is capped at 4 MiB combined per
adapter; truncated output and invalid UTF-8 are explicit errors. Deadlines
cover stdin, stdout, stderr and inherited pipes. This POSIX runner is exercised
on Linux CI; native Windows support is not claimed.

Records include generator version, seed/index, source and input, fuel, feature
labels, Git revision, Python version, adapter/driver digests and toolchain pins.
Successful campaigns also retain a summary with identities and feature counts.
The driver never rewrites the authored MVP corpus or proof bindings.

Replay builds the local adapters and refuses changed toolchain identities by
default. `--allow-toolchain-drift` permits a deliberate comparison after a fix;
its output is labelled as drifted rather than an identical replay. The output
also states whether the original failure signature was reproduced. Saved
commands and paths are diagnostic data and are never executed. Shrinking does
not proceed when the saved failure signature is not reproduced.

Shrinking removes unused words, whole typed fragments and row inputs before
reducing literals (towards zero, for negative ones too) and branch flags. A reduction must re-elaborate, retain the
same failure kind, stage and traps, and decrease the recipe's complexity.
`--shrink-steps` caps candidate executions (default 32; maximum 256).
`budget-exhausted` is not a minimality claim; `fixed-point` describes only the
implemented reduction rules. Fuel and quotation depth are not independently
minimised in this initial source-fragment shrinker.

Exit 0 means every executed case passed, including a formerly failing replay
that now succeeds. Exit 1 means a mismatch, trap, inconclusive result or other
case failure. Exit 2 means configuration, build or replay validation failed.

## Limits

This is a small, bounded source campaign, not the sustained S2 campaign or a
compiler-correctness proof. Generation uses typed fragment constructors, not
an unrestricted grammar or a full kernel-term generator. Coverage counters
count generated features, not semantic coverage or proof coverage. The trace
comparison covers kernel-charged steps and scalar stacks only: there is no
claim of equivalence for residual programs, quotation-valued stacks, returned
quotations, source refinement proofs or negative target-bytecode fuzzing.
`harness.py` generates neither recursion nor programs that use the `World`;
`worlds.py`, below, does.
Existing trust-boundary and VM suites remain separate gates.

The unit suite deliberately uses fake Python subprocess adapters to test the
driver's plumbing and hostile outputs without requiring Lean/Rust locally.
Those tests are not compiler evidence. CI additionally executes the real
seeded source campaign and retains its diagnostics and failure artefacts.
`check_failure_roundtrip.py` also executes an intentionally zero-fuel case on
the real adapters, shrinks it and replays both original and reduced records.
It requires explicit non-passing exhaustion and matching toolchain identities;
these expected failures are not counted as successful language executions.

## Programs that use the World

`worlds.py` is the same campaign for programs with input and output:

```sh
python3 src/diffharness/worlds.py run --seed 0 --seed 1 --seed 20260909 --cases 24
python3 src/diffharness/worlds.py replay .firth-differential/seed-.../original.json
python3 src/diffharness/worlds.py shrink .firth-differential/seed-.../original.json
python3 src/diffharness/worlds.py plant write-to-other-stream
python3 tools/loop/test_worlds.py
```

A case is a program and the world it starts in. The input is empty, or up to
four lines with or without a last newline, with `\r`, zero bytes, bytes that
are not UTF-8 and a line of 300 bytes. There are up to three arguments, some
empty, and up to four files: readable, read-only, unreadable, or neither
readable nor writable. Programs use the eight `prim io.*` primitives, with
names and indices that are right, wrong or invalid, between integer and text
steps. They do so under `call`, `dip`, `compose`, `quote`, `if`, locals that
hold the `World`, a generic word given a quotation that captured it, a word of
their own, and recursion: over the lines of the input, over the arguments and
over a count, with the recursive call last or not. Only typed programs are
generated.

Every run ends with the six cases of `fixed()`, for rules that the generated
cases of CI's seeds do not reach: a file the program added, written again; a
name with a zero byte; lines ending in `\r\n`; lines with a zero byte; and a
file name and arguments that are not UTF-8. `tools/loop/test_worlds.py` checks that each of
eleven wrong worlds changes what some case of the CI campaign expects, since the
oracle finds a bug that all executors share only then.

Each program runs on four executors: the reference interpreter, the VM's
conformance and production executors, and the Lean target semantics. They are
compared as the gate, `firth test` and `check_vm_executor_agreement.py` compare
them, and must leave the same state of the world: the unread input, the
arguments, every file and both outputs. `World` and `Meaning` in `worlds.py` are the
oracle, written from the I/O table of `files/firth-kernel-spec-draft.md`
section 3 and from `target-spec.md`. All four must match its state and its
stack; at a fault, its state and the operands of the faulting primitive. The
classes added are `world-mismatch` (the reference and the conformance executor),
`production-mismatch`, `semantics-mismatch` and `real-host-mismatch`. The
detail of each names the executors that the oracle finds wrong.

**The real host.** Every second program returns an exit status. When a new
directory can hold its world, `firth run` runs it there, and the exit status,
both streams and every file are compared with the oracle (feature `real-host`
in the summary). Left out are cases whose world starts with something already
written, with a path or `.` as a file name, ones with a zero byte in an argument, which
no system passes, and ones that
write an unreadable file, which the real host leaves unreadable
(`target-spec.md`, "Real host"). Where there is no `/proc/self/cmdline`, such as
on macOS, cases with an argument that is not UTF-8 or holds U+FFFD are left out,
since `firth run` refuses them. As root, for whom modes do not hold, cases
with an unreadable or read-only file are left out too.

**Planted bugs.** `plant` gives executors a changed program while the oracle
reads the unchanged one. `read-drops-newline` and `write-to-other-stream`
change it for all four, and must be an `oracle-mismatch`;
`production-write-to-other-stream` for the production executor only, and must
be a `production-mismatch`. `tools/loop/test_worlds.py` plays the executors
itself, with six bugs in the state (a failed write that changes the file is
one), in all four and in each alone.

## Locals erasure

`check_locals_erasure.py` tests `locals` erasure against the meaning of the
source rather than against a second host. It generates words that use locals
(nested blocks, shadowing, repeated uses, uses inside quotations and `if`
branches, after `call`, `dip` and `compose`, quotations kept in locals) by
running each program as it is built, in a small Python interpreter where a
block takes its values off the stack and a name pushes the value bound to it.
Each program then runs through the real elaborator, compiler and both hosts;
the final stack must equal the interpreter's. A run in which fewer programs are
accepted than refused fails. In all campaigns but `--rows` only the documented
checker limits (`firth.elaboration.untracked-local` and
`firth.elaboration.hidden-local`) are counted as refusals, and any other refusal
of a generated program fails. `--rows` goes by the word and the code, as said
below.

```sh
python3 src/diffharness/check_locals_erasure.py --seed 0 --seed 1 --seed 2 --cases 100 --artifacts /tmp/firth-locals
python3 src/diffharness/check_locals_erasure.py --callbacks --seed 0 --seed 1 --seed 2 --cases 100 --artifacts /tmp/firth-callbacks
python3 src/diffharness/check_locals_erasure.py --callbacks --planted-bug later --seed 0 --cases 30
python3 src/diffharness/check_locals_erasure.py --branches --seed 0 --seed 1 --seed 2 --cases 100 --artifacts /tmp/firth-branches
python3 src/diffharness/check_locals_erasure.py --branches --planted-bug swapped-join --seed 0 --cases 30
python3 src/diffharness/check_locals_erasure.py --reused --seed 0 --seed 1 --seed 2 --cases 100 --artifacts /tmp/firth-reused
python3 src/diffharness/check_locals_erasure.py --reused --planted-bug misplaced-result --seed 0 --cases 30
python3 src/diffharness/check_locals_erasure.py --rows --seed 3 --seed 11 --seed 55 --cases 100 --artifacts /tmp/firth-rows
python3 src/diffharness/check_locals_erasure.py --rows --planted-bug lost-depth --seed 0 --cases 30
python3 src/diffharness/check_locals_erasure.py --planted-bug unequal-units --seed 0 --cases 100
```

With `--callbacks` each word also takes one or two quotations and runs them
with other values and locals on the stack: directly, under `dip`, composed,
inside quotations it builds, and through helper words. A quotation given to a
helper may take fewer values than the helper declares, or one more, and the
branches of an `if` may reach to different depths. `--planted-bug` compiles
one helper (`once` or `later`) with the operands of a subtraction swapped, which still
type-checks, and passes only when the comparison reports a mismatch. The planted
bug `unequal-units`, for the campaign with none of `--callbacks`,
`--branches`, `--reused` and `--rows`, has the Python interpreter take two units to differ.

With `--branches` the words are mostly literal `if`s (`dec.if-in-place`):
nested, under other values, with branches that use, drop and keep different
locals, and with a quotation that must be used once on every path. A word
that builds no quotation of its own fails if its kernel program holds a
`quote` or a `compose`. The planted bug `swapped-join` exchanges two
locals after an `if` when its false branch ran, as if the branches had left
them in different orders.

With `--reused` each word uses a quotation held in a local two or three times,
with the results of earlier uses, other locals and itself below what it takes
(`dec.quotation-in-locals`). It is written there, with or without a local in
it, returned by a word or a quotation, or chosen by an `if`, and it is run,
captured, composed and given to helper words. The planted bug
`misplaced-result` leaves the result of a use in the place of the integer
below it.

With `--rows` the words call other words that run what they are given on the
caller's stack, where it may leave more or fewer values or reach the ones
below: `ap (forall ρ ρ2; ρ f:[ ρ -- ρ2 ] -- ρ2)`, and others that are
recursive, take two quotations with a row between them, run one that a
quotation leaves, or return the one they were given. Two more are made at
random for each program: what quotations they take, at which rows, what those
take, leave and return, and what the word does with them. A quotation may pass
on values it finds as the outputs it declares, and up to two inputs of the
calling word stay on the stack without a name, below what it does. Locals are
used after each call. Now and then a program has something whose effect the
compiler cannot know: a branch that leaves a stack of unknown depth, a returned
quotation that takes a quotation, or a quotation of unknown reach given with a
known one. In others a quotation is chosen from one that returns and one that
never does, by an `if`, a word or a branch, and run in several ways. Where the
second is chosen it adds 1 to the largest integer above the values it took. The
program then has to trap with those values on top, on every host, and a run
that goes on is a mismatch (`Rows.stopping`).

A refusal fails the run, unless each of its reports names a word that does
something of a kind in `KINDS`, which `todo.chosen-quotation-depths`
describes, and has a code that is stated there for that kind. Those are
counted by kind, and more than one program in ten of them fails the run too.
The CI seeds are chosen to show the faults that reviews found: the compiler of
10453f3 gives wrong answers for all three of the kinds first named, and that
of 031a505, which let a quotation that never returns read a local, for three
programs that should trap. The planted bug `lost-depth` binds the names of a
block that follows such a call one place off, so that each has another one's
value, where all have one type.
