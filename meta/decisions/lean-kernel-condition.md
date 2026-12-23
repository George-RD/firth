---
id: dec.lean-kernel-condition
nodes: [firth.toolchain.compiler, firth.ecosystem.specs]
status: accepted
related: [dec.tcb-boundary-inventory, dec.real-software-direction, dec.agent-development-rules]
date: 2026-12-23
---
# What the check that the Lean kernel accepted a proof holds, and what it does not

Approved by the coordinating session
(`https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K`) under the delegation
in `dec.real-software-direction`, 23 December 2026. The independent review of
the PR that adds this checks it.

## Context

The condition of `lean-kernel` in `specs/tcb-boundary.toml` said that the
pinned Lean kernel "checks every accepted theorem, definition, type, and proof
term". It is an acceptance condition, and no check held it. The reviews of #303 and the
one that led to it got a false claim past every gate in these ways, none of which is used on `main`:

- `debug.skipKernelTC`, an option that adds a declaration unchecked, set in the
  source or by a metaprogram;
- a file that starts with `module`, whose proofs are in a part of the build that a
  first version of the replay did not read;
- a constant written straight into the environment, such as a quotient constant of
  type `False`;
- `X._sunfold`, through which Lean's elaborator unfolds `X`, so that a proof of
  `True` was recorded for a false contract;
- an expression whose cached data was forged with an unchecked cast. The kernel
  trusts that data.

## Decision

The condition is the one now in `specs/tcb-boundary.toml`.

1. **What the gate holds.** `firthAxiomAudit` sends the declarations under `src`
   to the kernel again and compares the result with what is stored, except
   `unsafe` and `partial` ones, on which no accepted declaration can rest. The record
   audit takes the kernel's answer for what a theorem states. The modules of the
   pinned toolchain are trusted. `check_zero_admit.py` also refuses the option's
   name and the words an unchecked cast needs (`unsafe`, `unsafeCast`,
   `implemented_by`, `extern`), as written in the source; the replay, the comparison
   with the stored constants and the kernel's answer in the record audit stop the
   other ways.
2. **The one thing it does not hold:** a module whose build-time code sets out to
   defeat it. Code that a build runs (`run_cmd`, `elab`, `initialize`, a macro that
   puts a refused word together) can forge what the kernel reads, or change files.
   The reviewer of the diff reads such code.

This states less than the old sentence did. It lowers no check: each one that ran before
still runs, and the replay is new.

## Rejected

- **Rebuild every stored expression before the replay** and refuse one whose
  cached data differs. It would stop the forged expression found, for about 35
  lines and a pass over every expression. It leaves forged levels, names and
  numbers, and code with `IO`, which can change the audit's own files.
- **Replay in a separate process, from a clean build of the sources alone.** It
  would keep a build's code from changing the audit or files left from an earlier build. It
  does not close the case either: the `.olean` files it reads still come from a
  build that ran that code, forged data included. It would cost a second build in
  CI.
- **Leave the old sentence.** It claimed what no check held.

## Consequences

`dec.tcb-boundary-inventory` is amended: its `lean-kernel` condition is read as
stated here. No goal in `docs/roadmap.md` and no recorded proof changes.
