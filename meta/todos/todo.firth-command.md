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
