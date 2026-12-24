---
node: firth.runtime.vm
status: open
created: 2026-12-23
---

# Memory is the limit of a run on Linux only

## Goal

An ordinary run has no fixed depth cap on any system `firth` is built for (row R4 of
`docs/roadmap.md`). On Linux its limit is memory (`dec.run-memory-limit`). Where the
system does not say how much memory is free, as on macOS, a run still stops at 2^20
frames or 2^22 stack values, and its memory is not limited.

## Acceptance criteria

- On macOS a recursion of 1,100,000 levels that is no tail call ends with its result
  under `firth run`, on a stack and as a program.
- An endless recursion ends there with status 70, a message that names the limit,
  and what was written before, and does not use up the memory of the machine. macOS
  does not enforce a limit of address space, so this may need a count of the bytes
  the VM holds.
- A test on that system shows both.
