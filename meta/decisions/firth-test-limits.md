---
id: dec.firth-test-limits
nodes: [firth.toolchain.agent, firth.runtime.vm]
status: accepted
related: [dec.firth-test-executors, dec.real-software-direction]
date: 2026-12-23
---
# What limits a `firth test` case

Approved by the coordinating session
(https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K) under
`dec.real-software-direction`, 23 December 2026, after the independent review of
66139cc.

## Context

Row R2 asks that the VM agree with the reference on scripted worlds.
`firth test` compared them only on a program and world of at most 1 MiB together,
and only up to 2^20 frames and 60 seconds, which are limits of the VM or of
`firth` and not of the reference (`todo.scripted-world-limits`).

## Decision

1. `firth test` gives the VM no limit of frames, of stack values or of time. The
   case's `fuel` ends every run.
2. The memory of the machine limits the size of a world. The need of a case is
   estimated from the size of the files it names and the costliest contents
   measured. A case that may need more than is free is refused before it runs, so
   one can be refused that would have fitted. The VM gets the memory that is free
   when it starts. Where it runs out, or ends by a signal or cannot start under
   that limit, the message names the limit (the cause can still be another). All of these are tool failures, never a
   pass or a disagreement.
   An answer may have 64 MiB and 12 bytes for each byte of the files the case
   names, or 1/60 of the free memory where that is more. The first holds every
   world that the case can expect. The conformance executor and the target semantics
   show no stack where their own limit, or the case's own smaller `fuel`, ended the
   run. So the limit stops only a run
   that leaves far more than its case expects, or one that ends in a fault or runs out of
   fuel with many copies of a large text on its stack, which the two executors that
   decide show. Each is a tool failure after the run.
3. These limits stay:
   - The conformance executor and the target semantics stop at 256 frames and
     1,000,000 steps. Past them the reference and the production executor alone
     judge a case, and the report says so (`dec.firth-test-executors`).
   - A case file is at most 1 MiB, and so is every text written in it. A longer one
     goes in a file of its own.
   - All four executors have to hold a case, so one that only the conformance
     executor has no memory for is not judged.
   - Memory is `MemAvailable` and what the control groups of version 2 leave.
     Swap is not counted. A limit of a control group of version 1 is not seen, and
     there the system can still kill `firth` or the VM (until `dec.run-memory-limit`,
     which sees it, and what `ulimit -v` and `ulimit -d` set).
   - `fuel` is at most 1,000,000,000 steps, about nine minutes of the two
     executors that decide (52 seconds measured for 100,000,000 steps of a loop, at
     f674cfa on a busy container).
     It keeps a mistaken number from running for days. Raising it is one constant
     (`Cases.maxCaseFuel`) and costs nothing else.
   - The program itself keeps the limits of an image: 1 MiB, 4096 words and 4096
     instructions in a body. The compiler refuses a larger one, so no executor,
     and not the reference either, runs it. Removing them changes the image
     format's admission on both sides (`todo.compiled-image-size-bound`).
   - A starting stack is at most 4096 values and 1 MiB. A program has none.
   - The stack at a fault counts towards the limit of an answer (point 2). Removing
     this takes a digest of the stack in place of the values, on all four executors.
   - `--trace` keeps the 64 MiB of an answer, since a trace repeats the stack at
     each step.
   - The reference runs in the process of `firth`. Memory that a program needs
     beyond its world's is not known before the run, so a program that builds much
     larger texts can have `firth` killed by the system instead of refused.
     Removing this takes a process of its own for the reference, with the same
     memory limit as the VM has, at the cost of a copy of the request.
   - Where the system does not say how much memory is free (macOS), nothing is
     refused before it runs, and the VM has no memory limit.

## Consequences

- On Linux the VM and the reference are compared on every scripted world of an
  accepted program that the reference finishes within the largest `fuel`, if the
  estimate of point 2 fits the memory of the machine, except one that faults with a
  stack over the limit of an answer.
- A VM that hangs is no longer stopped after 60 seconds under `firth test`.
  `firth run` on a stack still stops it (until `dec.run-memory-limit`).
- The `vm-run` default limits stay for every other caller.

## Alternatives rejected

- A larger constant for the request. It would move the refusal, and a machine
  that cannot hold it would still fail without a message.
- A deadline that grows with the fuel. A step can take time in the size of a
  text, so no rate is right.
- A binary form of a world beside the JSON. It would make files that are not
  UTF-8 several times cheaper, but it is a second form for three executors to
  agree on.
