---
id: dec.firth-test-limits
nodes: [firth.toolchain.agent, firth.runtime.vm]
status: proposed
related: [dec.firth-test-executors, dec.real-software-direction]
date: 2026-12-23
---
# What limits a `firth test` case

## Context

Row R2 asks that the VM agree with the reference on scripted worlds.
`firth test` compared them only on a program and world of at most 1 MiB together,
and only up to 2^20 frames and 60 seconds, which are limits of the VM or of
`firth` and not of the reference (`todo.scripted-world-limits`).

## Decision

1. `firth test` gives the VM no limit of frames, of stack values or of time. The
   case's `fuel` ends every run.
2. The memory of the machine limits the size of a world and of an answer. A case
   whose files need more than is free is refused before it runs, and the VM gets
   the memory that is free when it starts and says when it runs out. Both are
   tool failures, never a pass or a disagreement.
3. These limits stay:
   - `fuel` is at most 1,000,000,000 steps, about seven minutes of the two
     executors that decide (42 seconds measured for 100,000,000 steps of a loop).
     It keeps a mistaken number from running for days. Raising it is one constant
     (`Cases.maxCaseFuel`) and costs nothing else.
   - The program itself keeps the limits of an image: 1 MiB, 4096 words and 4096
     instructions in a body. The compiler refuses a larger one, so no executor,
     and not the reference either, runs it. Removing them changes the image
     format's admission on both sides (`todo.compiled-image-size-bound`).
   - A starting stack is at most 4096 values and 1 MiB. A program has none.
   - `--trace` keeps the 64 MiB of an answer, since a trace repeats the stack at
     each step.
   - The reference runs in the process of `firth`. Memory that a program needs
     beyond its world's is not known before the run, so a program that builds much
     larger texts can have `firth` killed by the system instead of refused.
     Removing this takes a process of its own for the reference, with the same
     memory limit as the VM has, at the cost of a copy of the request.
   - Where the system does not say how much memory is free (macOS), nothing is
     refused before it runs, and an answer is at most 64 MiB.

## Consequences

- On Linux the VM and the reference are compared on every scripted world of an
  accepted program that the reference finishes within the largest `fuel` and the
  memory of the machine.
- A VM that hangs is no longer stopped after 60 seconds under `firth test`.
  `firth run` on a stack still stops it.
- The `vm-run` default limits stay for every other caller.

## Alternatives rejected

- A larger constant for the request. It would move the refusal, and a machine
  that cannot hold it would still fail without a message.
- A deadline that grows with the fuel. A step can take time in the size of a
  text, so no rate is right.
- A binary form of a world beside the JSON. It would make files that are not
  UTF-8 several times cheaper, but it is a second form for three executors to
  agree on.
