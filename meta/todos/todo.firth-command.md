---
node: firth.toolchain.agent
status: open
created: 2026-12-15
---

## Goal

One command, `firth`, checks, builds, runs and tests a program, with no
Python in the path (`dec.real-software-direction` section 6, work order line
3; roadmap R5). Today the only way to run a program is
`python3 tools/loop/firth_run.py`, which starts five Lean adapters and the
VM and compares three executors on every run.

## Acceptance criteria

- A Lean executable `firth`, built by `lake build`, with four subcommands
  that work on a source file with imports:
  - `firth check <file>` checks it and prints diagnostics a person can read,
    with the source line and a caret, and for each diagnostic its code,
    location (line and column) and message, and its word, expected, actual
    and hint wherever the diagnostic has them (a lexical error has no
    expected stack). `--json` prints the checker's diagnostic envelopes
    unchanged, as JSON; today `tools/loop/firth_run.py check` has no such
    mode and prints their Python repr inside one `error` string. This is
    the text form `todo.checker-cli-text-output` asks for; that todo closes
    when the authorship eval also uses it (`todo.s7-real-software-tier`).
  - `firth build <file> -o <image>` writes the image the VM runs.
  - `firth run <file> --entry <word> [--stack <json>]` builds and runs it on
    the Rust VM and prints the result. It does not run the Lean executors. Until
    `todo.world-io` lands, the starting stack is given as JSON as today.
  - `firth test <cases>` runs a program's cases. The argument is the case
    file, which names its source file; the format is documented, kept beside
    the source and written by hand. A case names an entry word and a
    starting stack and states exactly one expected outcome: a final stack, a
    fault by its name, or a refusal by its diagnostic code (matched exactly).
    Each case that runs is executed on the VM, the Lean target semantics and
    the reference interpreter.
    A wrong result and a disagreement between executors are reported as
    different failures.
- Exit statuses are documented and distinguish a refused program, a failed
  case, an executor disagreement and a tool failure.
- `examples/programs/check_programs.py` and the inventory cases still pass.
  Callers of `firth_run.py` either move to `firth` or keep working through
  it; nothing is left that only half works.
- A planted bug for each new check: a case with a wrong expected stack fails
  `firth test`, and a planted executor disagreement is reported as one.
- `docs/getting-started.md` uses `firth` for its commands. It is an S7 input,
  and the PR says so.

## Traceability

`dec.real-software-direction` section 6. Replaces `todo.checker-cli-text-output`
as the working todo for readable checker output, and carries the open tooling
part of `todo.language-20-agent-workflow`.

## Progress

15-16 December 2026, branch `claude/firth-command` (PR #267). Evidence is
`lake exe firthCliTest` (`src/agent/FirthCliTest.lean`, expected text written
by hand) and `firth test examples/programs/cases.json` unless named.

- Met: `firth` is a Lean executable (`src/agent/FirthCli.lean`, modules in
  `src/agent/Firth/Cli/`), a default target of `lake build`. It calls the
  loader, the elaborate and compile adapters, the Lean target semantics and
  the reference interpreter in process, and starts only `firth-vm vm-run`.
- Partly met: `firth check <file>` checks the program and every file it
  imports and compiles every word, so a compile-time refusal (an integer
  literal outside the signed 64-bit range, also in a later word) is reported. A checker diagnostic is printed with
  its code, file, line and column, the source line and a caret, message and
  hint, and its word, expected and actual where it has them (a lexical error
  has no expected stack). Exact text is tested for a type error, a name
  error, a lexical error, a warning, a duplicate definition, a source
  refinement and a `dup` of a linear value. Not met: a compiler refusal has
  no line, column, caret or hint (`todo.compile-error-location`). `--json` prints the same content as
  the checker's (or compiler's) JSON, compact on stdout, and exits 65 on a
  refusal; `firth_run.py check` has no such mode and prints a Python repr in
  one `error` string. This does not close `todo.checker-cli-text-output`:
  the S7 harness does not use it yet.
- Met: `firth run <file> --entry <word> [--stack <json>]` runs on the VM
  only, checks its answer (a `stack` of portable values on every answer, a
  quotation on a trap stack shown as a marker; `trap` null on success and a
  fault name on a trap; a pure world), prints the final stack on stdout and
  a fault on stderr. The VM runs in its own process group under `/bin/sh`,
  reading and writing files, rather than pipes, in a directory made with
  `mktemp -d` under `$TMPDIR` (else `$TMP`, `$TEMP`, `/tmp`). The group is
  killed with `SIGKILL` when the VM exits, or once its
  answer or error output is larger than the memory allows; `firth` goes on once the group is
  killed and its leader reaped. If `firth` is interrupted while the VM
  runs, a watcher in the group removes the directory and kills the group;
  interrupted just before the VM starts or just after the group is killed,
  `firth` leaves the directory behind (it installs no signal handler). `run`
  uses the VM's production executor (`"executor": "production"`), with
  `--fuel` as `limits.steps`; its limits are stated in `firth help`.
- Met: `firth test <cases>` reads a `firth.cases.v1` case file (documented in
  `docs/getting-started.md` and `src/agent/Firth/Cli/Cases.lean`), which
  names its source; each case has exactly one of `expect`, `expect_trap`,
  `expect_error` (code matched exactly). Each case that compiles runs on the
  VM, the Lean target semantics and the reference interpreter, compared as
  the gate compares them (`src/agent/Firth/Cli/Compare.lean`), with executor
  answers read as the gate reads them (duplicate members refused, integers
  only). Wrong results (`FAIL`), disagreements (`DIFF`, with each executor's
  result) and tool failures (`ERROR`) are reported apart; fuel that runs out
  is inconclusive (`FAIL`) in two cases only: every executor ran out (since
  #276 that covers a budget that ends just before a faulting step, where the
  reference used to reach the fault); or only the reference
  ran out, having spent the whole budget and charged no more than the VM's
  kernel cost, while the VM and the target semantics agree. A run the comparison cannot judge (a quotation on a final
  stack, a fault after the VM's 4096-event trace limit) is a tool failure.
  `examples/programs/cases.json` is a case file: `firth test` passes 244 of
  244, as `check_programs.py` does.
- Met: documented exit statuses, in one table that world mode will share:
  0 success, 64 usage or malformed case file, 65 refused, 66 case failed,
  67 disagreement, 69 tool failure, 70 trapped, 141 standard output closed
  (in every mode; a closed standard error is ignored); each tested, with 69
  over 67 over 66 when a file has several. 1 to 63 and 74 are reserved for
  programs that take the world and are not produced.
- Met: planted bugs: `src/agent/cli-fixtures/planted.cases.json` (wrong
  stack, Bool for Int, wrong refusal code, refusal of an accepted program,
  wrong fault), `fuel.cases.json`, VM wrappers that change the final stack,
  add an exponent or a duplicate member, make the world impure, change a
  literal type, fail on one case or never answer, and perturbed observations
  given to `classify` (cost, trap subcode, trap, trace stack, the faulting
  event's stack, world, a quotation on a trapped VM's stack, one executor
  out of fuel), `diff-fail.cases.json`, `qtrap.cases.json`,
  `long-trap.cases.json`, `qovf.cases.json`, `control-name.cases.json`,
  malformed VM answers on success and on a trap, VMs that never read, exit
  without reading, panic, ignore `SIGTERM`, leave a child in their process
  group (at the deadline and after answering) or outside it, or answer too
  much, `--fuel 1_000`, and closed standard output and standard error.
- Met: `docs/getting-started.md` uses `firth check`, `firth run` and
  `firth test`.
- Met: `firth build <file> [--entry <word>] [-o <image>]` writes a program file
  (`target-spec.md`, "Program file"): the image `firth run` makes, after two
  lines that name the form and the entry. `firth run <image>` and `firth-vm
  exec <image>` run it. It is for programs, words that take the `World`; a word
  that runs on a stack is refused (64). Planted bad files and outputs that must
  not be replaced are in `firthCliTest` (`builds`).
- Met for `run`: `firth run` sends `"executor": "production"` with
  `--fuel` as `limits.steps` (without it no step limit), checks the production answer's shape (exactly the spec's members,
  `executor`, `status`, `stack`, `cost`, and the nulls, trap, location and
  limit each status allows), and exits 0, 70 for a trap or a limit, or 69
  for a malformed answer. Summing a 2,000-element sequence answers in 552
  bytes, where the conformance executor's answer with a trace is 49,435,113
  bytes (firthCliTest "run sum over 2000 elements").
- Done: `firth test` runs the production executor too and asks for no trace
  without `--trace` (`dec.firth-test-executors`), so a deep recursion or a large
  stack is judged, where it was a tool failure or a disagreement. With
  `--trace` an answer holds up to 4096 events, each with the whole stack and the
  frames, and can pass the 64 MiB limit
  (`todo.reference-trace-residual-program`).
- Open: callers of `firth_run.py` (the S7 eval harness, the inventory runner,
  `check_language_examples.py`) still use it; it keeps working, and moving
  them is follow-up work.
- Open: an entry word that leaves a quotation is refused only after it has run
  (`todo.quotation-entry-refused-early`). A quotation on a trap stack is shown as a
  marker (70).
- Open: `firth build` takes only programs that take the `World`, and a built file runs
  only on a `firth-vm` with the same image format and primitives. Both are by design
  (`target-spec.md`, "Program file"). Done is a decision that keeps them, or a file that
  a later `firth-vm` still runs.
- Open, small: a file starting with a byte order mark is refused with an
  invalid token at 1:1, and the caret sits under the invisible mark. A
  process the VM starts that leaves its process group (by `setsid`, say) is
  not killed and may outlive the command; it cannot delay `firth`, which
  reads the VM's answer from a file. Output files must be regular files (a
  FIFO is a tool failure), but a FIFO such a process swaps in after that
  check is beyond what `firth` guards against. Running the VM needs
  `/bin/sh`, `mktemp` and a writable temporary directory, and costs three
  extra processes per run (`mktemp`, the shell and its watcher). The
  group is killed with Lean's `Child.kill`, which sends `SIGKILL` to the
  group in Lean 4.30 although its docstring says `SIGTERM`; firthCliTest
  fails if a toolchain update changes that. A fault after the
  VM's 4096-event trace limit cannot be compared with `--trace` (the gate cannot either;
  a fault on the 4096th step itself is the last event kept and is
  compared, `edge-trap.cases.json`, where the gate, which counts events
  only, still refuses it),
  and is reported as a tool failure. `firth_run.py`'s limits of 128 cases
  and 256 values per stack are not kept: the corpus case file has 244
  cases. The VM accepts a starting stack of at most 4096 values and reports
  more as a trap (`malformed-instruction`, empty stack) before anything
  runs; `firth` refuses a longer `--stack` (64) and treats a longer case
  stack as a malformed case file (64), and
  `todo.vm-admission-refusal` asks the VM to report it as a refusal.
- Open, small (review of 8ba627c): answer validation still accepts a null
  `trap_subcode` on a trap, junk quotation envelopes on a trap stack, and a
  trap named `fuel-exhausted` from the production executor. A VM trace
  event's `word`, `pc`, `image_version` and `frames` are not type-checked,
  and a malformed non-quotation value in a trace stack (as opposed to the
  final stack, which `expectRun` validates since the #267 follow-ups) gives
  a disagreement (67) rather than a tool failure (69); the stacks
  of a trace holding a quotation are not compared (see the entry on `--trace`
  below), so a junk quotation envelope there is never examined. The production
  `verification` must be an object with the `firth.vm-verification.v1`
  schema; its other members are not checked. Under `firth test`, an
  out-of-range integer on a final stack is left to the comparison, which
  reports a disagreement; `firth run` refuses it (69). The Python MVP gate
  still judges a truncated trace by 4096 events alone, so it labels a run of
  exactly 4096 steps as a prefix where `firth test` compares it in full.
- Met: a run that builds ever larger values ends at its memory limit with 70,
  or with 69 under `firth test` (`dec.run-memory-limit`, and for
  macOS `dec.run-memory-limit-macos`, with one gap, `todo.macos-uncharged-pages`).
- Open: under `firth test` with a `ulimit`, a case with a very large stack can end `firth`
  with status 1 and `INTERNAL PANIC: out of memory`, not 69 (a `Seq Int` of 20 MB at
  `ulimit -v 6000000`). An answer may have 64 MiB there whatever `firth` has left, and the
  reference runs in the same process. On macOS, where the system does not say what is
  free, without `--trace` 64 MiB and 12 bytes for each byte of the case's files are the
  most that an answer may have (`largestAnswer`), and `firth test` does not ask the VM.
- Open: `firth` should read an answer in memory near its own size, which makes the
  limits of an answer in `firth run` and `firth test` (a share of the memory, measured
  and not derived) unnecessary. `firth run` held 39 bytes for each
  byte of an answer of the worst shape that was found, so an answer may have 1/100 of the free memory, or 1/320 of what a
  `ulimit` leaves, and a larger one is a tool failure (69; `dec.run-memory-limit`,
  "Amendment"). Most of the 39 is Lean's `Json` and the list of what
  is still to be checked.
- Open: `firth run` checks a value of an answer only against the type that the answer
  itself names, not against the declared outputs of the word. A VM that answered with
  `true`, or with an empty stack, for a word that leaves an `Int` and a record had that
  printed with status 0 (a stand-in VM, 25 December 2026). It needs a faulty VM. Done is a
  tool failure (69).
- Met: `firth run` prints a value of any depth that the memory holds, and on macOS an
  answer may have a share of the free memory in place of 64 MiB. `deep` in
  `src/agent/cli-fixtures/deep-value.firth` ended `firth` with a stack overflow for
  2,500,000 records inside each other, and prints 5,000,000 in `firthCliTest`.
- Open: `firth test` still ends with "Stack overflow detected", status 134, on a case
  whose result is that deep (`deep` for 2,500,000, on Linux, 25 December 2026). It reads
  the answers as `firth run` does, but the reference and the comparison go into a value by
  recursion. Done is a verdict, or a tool failure with a message.
- Open: under a low `ulimit -v` all four commands end at their start with an abort, status
  134, and "failed to create thread", since the stacks of Lean's threads take the address
  space. On a machine with 4 cores `firth run` and `firth test` did so at 4,400,000 KiB
  and ran at 4,500,000, and `firth check` and `firth build` did so at 3,200,000 and ran at
  3,300,000 (Linux, 25 December 2026). `ulimit -d` does the same, at limits a little
  lower. Done is that they run there, or a message that names the limit, with status 69.
- Open: a value that a person gives may nest at most 100,000 levels, a sequence counting
  one and a value of a declared type two (`maxValueNesting` in
  `src/interpreter/Firth/Data.lean`). So a value of `Nest` in
  `src/agent/cli-fixtures/deep-value.firth` may have 33,333 records inside each other.
  (The numbers given for `deep` in this file count its records, not these levels.) This
  holds for `--stack` (64), and for the starting stack and the expected stack of a case
  (66), with the message "a value nests deeper than 100000 levels". So a case whose result is
  deeper cannot pass. A value that a run makes has no such limit, and a sequence written in
  a program stops at 32 levels. On Linux `--stack` ends earlier, since the system takes no
  argument of 128 KiB or more. The limit is by design (`src/runtime/vm/target-spec.md`,
  section 2): the compiler and the Lean runners go into a value by recursion. Done is a
  decision that keeps it, or runners that need no limit.
- Open: a program that `--fuel` stops says only `firth: step-limit`, without the
  number, the option or the place, where a word on a stack says the first two.
- Open: an interrupted run loses the output that the VM still holds, up to 64 KiB.
  `firth-vm exec` could hand it over on SIGINT and SIGTERM.
- Open: `firth test --trace` needs memory that grows with trace events times
  (residual program plus stack size), quadratic in a body's length up to the
  4096-event cap, because each reference trace event carries the residual
  program and the whole stack, quotation bodies included
  (`todo.reference-trace-residual-program`, with measurements).
- Open: in `firth test --trace`, one quotation on any stack of either side's trace turns
  off the comparison of all the trace's stacks (`compareTraces`, `holdsQuotation`), and
  only the charges are compared. So a wrong `Int` in a trace passes as `ok` with the label
  `unsupported-quotation-values`, and so does a VM trace that shows a quotation where the
  reference shows an `Int` (a stand-in VM, 25 December 2026). The final stacks are still
  compared where none holds a quotation. Where one does, the case has no verdict (69; next
  entry). Of the 395 cases in `examples/programs/cases.json`, 230 carry that label. Done
  is a comparison of each event place by place: the same number of values and the same kind
  at each place, every value but a quotation checked and compared, and only a quotation's
  body and captures left out, with a label that says so. A quotation with a `literal` is
  then malformed there as on a final stack (`isQuotation`). Tests: a VM that shows a wrong
  `Int` in an event of a program with a quotation, and one that shows a quotation for an
  `Int`, are both rejected. The Python gate's `compare_traces` has the same rule and
  changes with it, or `Compare.lean` lists the difference.
- Open: `firth test` gives no verdict on a case whose entry word leaves a quotation: a tool
  failure (69), "a final stack holds a quotation". A case cannot say that it expects one, and
  the rest of the stack is not judged. `todo.trap-case-with-quotation` has the same for a
  fault. Done is that a case can expect a quotation at a place and the rest is compared, or
  that such an entry is refused before it runs, as `todo.quotation-entry-refused-early` asks
  of `firth run`.
- Met: `firthCliTest`, which covers the four commands, runs on macOS in a job of CI that
  blocks nothing (`.github/workflows/macos.yml`). It leaves out what only Linux has, and
  says so in lines that start with `skip`: limits with `ulimit -v`, a process that the
  script cannot start, access control lists (`todo.real-host-limits`) and files that only
  root can make. The first trials there (24 December 2026, branch `claude/macos-job`, up
  to b84b087) found four defects, all under bash 3.2, the `/bin/sh` of macOS: a hang with
  a VM without `exec`, output lost with status 0 where standard output is closed, a VM
  that went on after its `firth` was killed, and status 1 for a VM that cannot be started
  the second time. A later one (4b3c79b, jobs 160076629961 and 160076630271) found that
  `firth` waited for a VM that hung, or left a process with its output open, when asked
  how much memory is free, and that such a VM outlived its `firth`. All are fixed. An
  argument after `--` that is not UTF-8 is still refused there
  (`todo.real-host-limits`, "Arguments").
- Open, small: `firth build <file> -o nodir/calc`, where `nodir` is missing, writes
  `firth: cannot write nodir/calc: no such file or directory (error code: 2)\u000a  file:
  nodir/.firth-build-19967-4462258382722.tmp`: a line feed shown as its escape, and the
  name of a temporary file. It should say that the directory `nodir` does not exist.
- Met: a VM that crashes or is killed in the first start that `programScript` gives it is
  no longer reported as an older build without `exec`. The message says what was expected
  and names no cause.
- Met: when the last `exec` of `programScript` fails, `firth` ends with 69 in every shell.
  Bash 3.2, the `/bin/sh` of macOS, gave 1 where the interpreter of the VM's file is
  missing, which a program could return. `shopt -s execfail` lets it go on to an `exit 126`.
- Open, small: a case file that is not JSON gets `case file: not valid JSON`, with no
  line or column.
- Open: `firth run` and `firth test` need programs of the system: both `/bin/sh` and
  `mktemp`; running a program also needs `mkfifo`, `rm` and `/dev/fd`, and the other runs
  use `rm` to clear up when `firth` is interrupted (`programScript`, `execProgram` and
  `vmScript` in `src/agent/Firth/Cli/Pipeline.lean`). `docs/getting-started.md` does not
  name `rm` and `/dev/fd`.
- Open: what `firth build` does not guard when it replaces a file
  (`todo.build-output-leftovers`).
- Gaps found: `todo.reference-trace-residual-program`,
  `todo.compile-error-location` and
  `todo.checker-scaling` (checking time on very large inputs).
