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
   the host is called once. No failure the VM reports as undone follows an
   effect.
5. A host that fails is the trap `host-error`, which the kernel does not have.
   The program cannot continue after a write that was lost, and giving it a
   flag would change the primitives' types in `Γ`.
6. The real host replaces a file by writing a new one and renaming it. A
   failed write then leaves the old contents, which is what the reference says
   of a write that returns `false`.
7. `vm-run` takes an optional `world` and reports `world_observation` as
   `{"states": [...]}`, the reference runner's form. The adapter becomes
   `firth.vm-run.v2`.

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
- Keeping `{"bytes": [0]}` as the report of a run without a world. It would
  need no change in the gates, and two forms for one member for good.

## Approval

Approved by the coordinator under the delegation in
`dec.real-software-direction`. The maintainer can reverse it.
