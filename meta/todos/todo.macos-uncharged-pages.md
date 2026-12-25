---
node: firth.runtime.vm
status: open
created: 2026-12-25
---

# On macOS a run can hold pages that no measure shows

## Goal

On macOS a run is limited by the larger of what the system charges it for and what the VM
has allocated (`dec.run-memory-limit-macos`). Both miss one case. When a program drops many
values and keeps a few small ones among them, those few hold whole pages. The system's
allocator had given these pages back when they were free, and the system does not charge
for them again. So neither number shows them, and the program can hold more than its limit:
2.9 times the most that had been counted at any time before, after six rounds with values
of another size in each, in a C program on macOS 15, and more rounds would hold more ("Consequences" in that decision).

## Acceptance criteria

- A Firth program that does this on macOS is written, and what it holds is measured.
- What a run can hold beyond its limit in this way is bounded and tested, or a decision
  says why it is left.

## For the pull request of the roadmap's rows

Rows R4 and R5 of `docs/roadmap.md` still say that a run on macOS stops at 2^20 frames
or 2^22 stack values and that its memory is not limited. That is no longer so. They
will be corrected in a pull request of their own (rule 1 of `AGENTS.md`), with rows R2 and
R5 where they speak of macOS (`todo.real-host-limits`).
