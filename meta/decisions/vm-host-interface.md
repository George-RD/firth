---
id: dec.vm-host-interface
nodes: [firth.runtime.vm]
status: accepted
related: [dec.real-software-direction, dec.world-primitives, dec.agent-development-rules]
date: 2026-12-21
---
# The VM performs I/O through a host, and a failing host is a trap of its own

## Context

`dec.real-software-direction` section 4 has the VM perform a program's effects
through a host interface with a real and a scripted implementation, and
`dec.world-primitives` put the eight I/O primitives in the reference `Γ`. The
VM's registry did not have them. This is stage IO-2 of `todo.world-io`. The
contract is in `src/runtime/vm/target-spec.md`, "Host interface" and "Running
a program"; this record says what was chosen and why.

## Decision

1. The eight primitives join the VM's registry under the reference's names,
   types and costs. The registry versions move to 12 and "0.12" on every side,
   so a request or image made for the registry without them is refused.
2. `World` on the VM's stack is a marker. Its state is the host's, so an image
   or an initial stack that holds one is refused: it could not say which state
   it stands for.
3. The `World` stays in the final stack the VM reports. It used to be left
   out. A program hands its `World` back, and a report without it could not
   tell a program that did from one that lost it.
4. The results of an I/O primitive are paid for before the host is called, and
   the host is called once. When an I/O instruction itself is reported as a
   stack, type or allocation fault, its effect did not happen. This is not true
   of a call around it: an allocation failure later in a called quotation is
   rolled back to the call, and the conformance executor then reports the stack
   from before effects that did happen. The effects are not hidden, since no
   rollback lowers the count of host calls (`io_ops`).
5. A host that fails is the trap `host-error`, which the kernel does not have.
   The program cannot continue after a write that was lost, and giving it a
   flag would change the primitives' types in `Γ`. The host uses the
   process's descriptors themselves, since the standard library's handles call
   a write to an unwritable one a success. A descriptor closed before the start
   is the exception: Rust's runtime has put the null device there, and nothing
   tells it afterwards from a null device the caller chose. Code that runs
   before the runtime could, and needs `unsafe`, which the crate forbids.
6. The real host replaces a file by writing a new one and renaming it. A
   failed write then leaves the old contents, which is what the reference says
   of a write that returns `false`. What is not a regular file is written to
   directly, and so is the file standard output or standard error is open on:
   renaming over that one would lose everything else the program writes to the
   stream. In both, `false` may follow some of the bytes. `target-spec.md`
   lists what a replacement costs.
7. `vm-run` takes an optional `world` and reports `world_observation` as
   `{"states": [...]}`, the reference runner's form. The adapter becomes
   `firth.vm-run.v2`.
8. `firth-vm exec` runs a program. What it fixes is hard to change once
   scripts rely on it:
   - A program is a word of type `World -- World` or `World -- World Int`,
     `main` unless named. The declared type decides whether there is a status,
     not what is left on the stack, so a program cannot return one by accident.
   - A program's status is 0 to 63. 64 and up are the tool's, so a script can
     tell a program that said no from one that could not run; 64, 65 and 74
     are those of `sysexits.h`. A larger status is a failure,
     not cut to eight bits, which would turn 256 into success. Reaching a limit
     shares 70 with a trap: in both the program did not finish.
   - 141 is what a shell reports for a program ended by a closed pipe. It is
     silent because `yes | head -1` is no mistake.
   - There is no step limit unless `--fuel` gives one. A filter or a server
     has no natural bound, and whoever runs it can stop it.
   - A file primitive's flag is a bare `Bool`. It does not say whether the file
     was missing, forbidden or the disk full. A result with a cause needs
     variants and a change to `Γ` (`dec.world-primitives`).

## Consequences

- The Lean target semantics does not have the primitives and still leaves
  `World` out of the final stack. No compiled program reaches either
  difference until source can name `World` (stage IO-4), and stage IO-3 closes
  both (`todo.world-io`).
- Agreement with the reference is claimed for a scripted host. The real one is
  trusted (`specs/tcb-boundary.toml`, part `rust-vm-real-host`).

## Alternatives rejected

- Calling the host first and allocating afterwards. It is shorter, and an
  allocation failure would then report a stack from before an effect that
  happened.
- Writing a file in place. It keeps hard links and ownership, and a full disk
  loses the old contents while the program is told that nothing changed.
- Refusing (`false`) to write the file a standard stream is open on.
  `/dev/stdout` would then work through a pipe and fail when redirected to a
  file.
- Reporting an error when a standard stream is the null device opened for
  reading and writing, as the runtime opens it. Service managers and parent
  processes pass the same thing on purpose.
- Keeping `{"bytes": [0]}` as the report of a run without a world. It would
  need no change in the gates, and two forms for one member for good.

## Approval

Approved by the coordinator under the delegation in
`dec.real-software-direction`. The maintainer can reverse it.
