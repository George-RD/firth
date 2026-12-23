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
  no line, column, caret or hint (`todo.compile-error-location`), and
  `firth.elaboration.unsupported-literal` has no message
  (`todo.unsupported-literal-message`). `--json` prints the same content as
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
  killed with `SIGKILL` when the VM exits, after 60 seconds, or once its
  answer or error output passes 64 MiB; `firth` goes on once the group is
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
  `--fuel` as `limits.steps` (default 100,000, so a run is bounded in
  steps), checks the production answer's shape (exactly the spec's members,
  `executor`, `status`, `stack`, `cost`, and the nulls, trap, location and
  limit each status allows), and exits 0, 70 for a trap or a limit, or 69
  for a malformed answer. Summing a 2,000-element sequence answers in 527
  bytes, where the conformance executor's answer is 97,255,640 bytes, over
  the 64 MiB output limit (firthCliTest "run sum over 2000 elements").
- Open: `firth test` keeps the conformance executor, which it needs: it
  compares traces. Its answer holds up to 4096 trace events, each with the
  whole stack and the frames, so it grows with events times (stack plus
  frames), and a case over a large stack can pass the 64 MiB limit
  (`todo.reference-trace-residual-program`).
- Open: callers of `firth_run.py` (the S7 eval harness, the inventory runner,
  `check_language_examples.py`) still use it; it keeps working, and moving
  them is follow-up work.
- Open: when quotation-typed word boundaries land
  (`todo.quotation-typed-parameters`), `firth run` refuses before running,
  with 64, an entry whose declared output holds a quotation ("this entry
  returns a quotation, which firth run cannot print"), decided from the
  type. Today a quotation on a successful run's final stack can only come
  from a VM answer that contradicts the entry's checked type, and is a tool
  failure (69); a quotation on a trap stack is shown as a marker (70).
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
  VM's 4096-event trace limit cannot be compared (the gate cannot either;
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
- Open: under `firth test`, non-tail recursion is a tool failure well
  before the conformance executor's 256-frame fault, because each VM trace
  event carries the frames: `tri` (`src/agent/cli-fixtures/limits.firth`)
  passes at depth 232 and passes the 64 MiB answer limit at depth 233
  (measured 17 December 2026). Under `firth run` it reaches depth 300 and
  beyond (`[45150]` on `[300]`). See `todo.reference-trace-residual-program`.
- Open, small (review of 8ba627c): answer validation still accepts a null
  `trap_subcode` on a trap, junk quotation envelopes on a trap stack, and a
  trap named `fuel-exhausted` from the production executor. A VM trace
  event's `word`, `pc`, `image_version` and `frames` are not type-checked,
  and a malformed non-quotation value in a trace stack (as opposed to the
  final stack, which `expectRun` validates since the #267 follow-ups) gives
  a disagreement (67) rather than a tool failure (69); a trace holding a
  quotation is not compared, so a junk quotation envelope there is never
  examined. The production
  `verification` must be an object with the `firth.vm-verification.v1`
  schema; its other members are not checked. Under `firth test`, an
  out-of-range integer on a final stack is left to the comparison, which
  reports a disagreement; `firth run` refuses it (69). The Python MVP gate
  still judges a truncated trace by 4096 events alone, so it labels a run of
  exactly 4096 steps as a prefix where `firth test` compares it in full.
- Open: the VM has no memory limit (`target-spec.md`), so a run that builds
  ever larger values ends with the system's out-of-memory kill rather than a
  status. `firth` could cap the VM's address space in `vmScript` (`ulimit
  -v`) so that such a run ends with 69; not done yet.
- Open: `firth test` needs memory that grows with trace events times
  (residual program plus stack size), quadratic in a body's length up to the
  4096-event cap, because each reference trace event carries the residual
  program and the whole stack, quotation bodies included
  (`todo.reference-trace-residual-program`, with measurements).
- Open: only Linux is tested, in CI and by hand, though
  `docs/getting-started.md` tells a macOS user what to install. The commands need
  `/bin/sh`, `mktemp`, `mkfifo`, `rm`, `ls` and `cat`, and `/dev/fd`. Done is
  `firthCliTest`, or a part of it that covers all four commands, passing on
  macOS, or a statement that only Linux is supported.
- Open: `firth test` stops a case after 60 seconds on the VM, and no option
  changes that.
- Open: what `firth build` does not guard when it replaces a file
  (`todo.build-output-leftovers`).
- Gaps found: `todo.reference-trace-residual-program`,
  `todo.compile-error-location`, `todo.unsupported-literal-message`, and
  `todo.checker-scaling` (checking time on very large inputs).
