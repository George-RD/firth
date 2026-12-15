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
    with the source line and a caret. `--json` prints the diagnostic envelope
    as today. This closes `todo.checker-cli-text-output`.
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

## Progress

15 December 2026, branch `claude/firth-command`:

- Met: `firth` is a Lean executable (`src/agent/FirthCli.lean`, modules in
  `src/agent/Firth/Cli/`), a default target of `lake build`. It calls the
  loader, the elaborate and compile adapters, the Lean target semantics and
  the reference interpreter in process, and starts only `firth-vm vm-run`.
- Met: `firth check <file>` elaborates and compiles, so a compile-time
  refusal (`prim send`) is reported, and prints file, line, column, the source
  line with a caret, message, hint and code; `--json` prints the adapters'
  JSON unchanged. Exact text tested for a type error, a name error, a lexical
  error (both after `ρ`, a two-byte character) and a warning
  (`src/agent/FirthCliTest.lean`).
- Met: `firth run <file> --entry <word> [--stack <json>]` runs on the VM
  only and prints the final stack, or the fault readably. Today's limits are
  kept and stated in `firth help`.
- Met: `firth test <cases>` reads a `firth.cases.v1` case file (documented in
  `docs/getting-started.md` and `src/agent/Firth/Cli/Cases.lean`), which
  names its source; each case has exactly one of `expect`, `expect_trap`,
  `expect_error` (code matched exactly). Each case that compiles runs on the
  VM, the Lean target semantics and the reference interpreter, compared as
  the gate compares them (`src/agent/Firth/Cli/Compare.lean`). Wrong results
  (`FAIL`), disagreements (`DIFF`, with each executor's result) and tool
  failures (`ERROR`) are reported apart. `examples/programs/cases.json` is
  now a case file: `firth test` passes 182 of 182, as `check_programs.py` does.
- Met: documented exit statuses: 0, 1 refused, 2 trapped, 3 case failed,
  4 disagreement, 5 tool failure, 64 usage; each tested.
- Met: planted bugs in `src/agent/cli-fixtures/planted.cases.json` (wrong
  stack, Bool for Int, wrong refusal code, refusal of an accepted program,
  wrong fault) and a planted disagreement (a VM wrapper that changes the
  final stack, and perturbed observations given to `classify`).
- Met: `docs/getting-started.md` uses `firth check`, `firth run` and
  `firth test`.
- Open: `firth build <file> -o <image>`. It needs a `firth-vm` change (an
  image written from Lean, or the VM writing one from a compiled program),
  which the VM work owns.
- Open: running on the production executor once the VM has one; `firth run`
  uses `vm-run` today.
- Open: callers of `firth_run.py` (the S7 eval harness, the inventory runner,
  `check_language_examples.py`) still use it; it keeps working, and moving
  them is follow-up work.
- Gaps found: `todo.compile-error-location` (a compiler refusal has no source
  position, so `firth check` names only the file and word) and
  `todo.unsupported-literal-message` (that diagnostic has no message).

## Traceability

`dec.real-software-direction` section 6. Replaces `todo.checker-cli-text-output`
as the working todo for readable checker output, and carries the open tooling
part of `todo.language-20-agent-workflow`.
