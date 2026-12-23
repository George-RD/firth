---
id: dec.run-memory-limit
nodes: [firth.runtime.vm, firth.toolchain.agent]
status: proposed
related: [dec.real-software-direction, dec.vm-system-calls, dec.firth-test-limits]
date: 2026-12-23
---
# Memory, and not a number of calls, limits an ordinary run

## Context

Row R4 of `docs/roadmap.md` asks that an ordinary run have no fixed step or depth
cap. `firth run` stopped at 2^20 frames and 2^22 stack values, and a word on a stack
also at 1,000,000 steps and 60 seconds. The two counts were a safety net: an endless
recursion ended at them within half a second. Text and quotations had no limit, so a
program could still use up the machine, or end the VM with an abort that lost its
buffered output.

## Decision

1. `firth run` has no limit of steps unless `--fuel` gives one, and none of time, for
   a word on a stack, a program and a built file. An endless loop that needs no more
   and more memory runs until it is interrupted.
2. It has no limit of frames or stack values. Its limit is memory: 7/8 of what is
   free when it starts (`MemAvailable`, and what control groups of version 2 leave),
   or the limit of address space that the process has already (`ulimit -v`) if that
   is lower. The eighth is for other programs while a run lasts. `firth-vm exec` sets
   the limit on itself with `setrlimit`, so it holds without `firth` too. For a word
   on a stack `firth` sets it.
3. A run that needs more ends as a limit, with status 70 and a message that names the
   limit, its size and how to change it. What the program wrote before is written
   out. A file is replaced by a rename, so one is whole, old or new. A fault and the
   program's own status are as before.
4. No small allocation, which Rust cannot let fail, meets the end of the memory: each
   one whose size a program chooses can fail and is counted, and after 32,768 steps or
   8 MiB counted the VM checks that 16 MiB can still be had
   (`src/runtime/vm/src/memory.rs` has the argument, and checks its numbers when it
   is compiled).
5. Where the system does not say how much memory is free, as on macOS, the counts of
   2^20 frames and 2^22 values stay, and the memory is not limited. So R4's "no fixed
   depth cap" holds on Linux only (`todo.run-memory-limit-elsewhere`).
6. `vm-run` keeps the two counts by default for its other callers. In `firth test` a
   case that memory ends stays a tool failure (`dec.firth-test-limits`).

## Consequences

- An endless recursion takes longer to end, and takes real memory: 16 seconds and
  8.2 GB on a busy container with 16 GB, of which it could have 12.5 GiB, where it
  took under half a second.
- The limit is on address space. A run may be stopped with some memory left, since a
  vector that grows doubles.
- Memory that others take after the start is not seen beyond the eighth.
- `firth` itself takes about 4.5 GiB of address space, for the stacks of Lean's
  threads, so `ulimit -v` below that ends it at its start. The VM alone runs under
  any limit, and a control group limits both.
- `rustix` is used with its feature `process` too, for `getrlimit` and `setrlimit`.
  No crate is added.

## Alternatives rejected

- **A larger constant.** One line, but the same wall further on, against R4's words,
  and no protection on a machine smaller than the constant assumes.
- **`ulimit` in the shell script of `firth` alone.** No system call in the VM, but
  `firth-vm exec` by itself would have no limit.
- **A count of bytes in the VM.** It would work on every system, but it misses
  whatever is not counted, so every allocation of the VM would have to be.
- **An option `--memory`.** `ulimit -v` and control groups do it already.
