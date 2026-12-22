---
node: firth.toolchain.elaborator
status: open
created: 2026-12-22
---

# Most steps of a compiled loop build closures for `if`

Found while making reads of kept values constant time
(`todo.seq-read-without-copy`). A local used in a branch of `if` is captured:
each branch is built with a `quote` and a `compose` for every local it uses,
and the branch that runs pushes them back. Both branches are built each time
round, though one of them is dropped.

Measured on `examples/io/wc.firth` over 2,000 bytes on the production executor
(branch `claude/shared-values`): 225,331 steps, about 112 a byte. `quote`
(31,333), `compose` (31,333), `PUSH_CAPTURE` (21,314) and `PUSH_QUOTE`
(19,333) are 46 per cent of them, and the `pick` or `roll` that brings each
captured value to the top is another 14 per cent. On the 3 MB input the run
takes 19 s of processor time, about 58 ns a step. An instruction profile
(callgrind, 2,000 bytes) puts about a quarter of the instructions in the
allocator and `memcpy`, nearly all of it for closures.

## Candidate fixes

- Lower a local that a branch uses as a value on the stack below the
  condition, which both branches find there, rather than as a capture. The
  branches are then literal quotations, which cost one step each and allocate
  nothing. This changes the kernel term that `locals` erases to, and so its
  cost, the proofs about it and the pinned exports.
- Make closures cheaper in the production executor, for example with a few
  captures stored inline. That leaves the steps, and so the kernel cost, as
  they are.

## Done when

The steps a byte of `wc.firth` and its time on 1 MB are measured before and
after, and a loop over a text with three locals allocates nothing per turn or
the todo says why it must.
