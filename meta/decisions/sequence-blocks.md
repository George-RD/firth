---
id: dec.sequence-blocks
nodes: [firth.runtime.vm]
status: proposed
related: [dec.real-software-direction, dec.run-memory-limit, dec.run-memory-limit-macos, dec.generic-sequences]
date: 2026-12-26
---
# A long sequence is a tree of blocks, and what a program lets go of is freed later

Proposed under the delegation in `dec.real-software-direction`. It is not approved: the
coordinating session decides after the independent review. It amends
`dec.run-memory-limit` (see "What this changes there").

## Context

Row R4 of `docs/roadmap.md` asks that reading, replacing or appending one element of a
sequence held once cost constant time. In the VM a sequence was one `Vec`. An append that
found it full moved all of it, a replacement freed all of the old element, and a last read
all of the sequence (`todo.sequence-worst-case-time`). Constant time on average was the
other choice that the todo names. It would have changed the row, and not the VM.

## Decision

1. **Layout** (`src/runtime/vm/src/chunks.rs`). A sequence of the production executor of
   up to 1,024 integers, 8,192 booleans or 256 other items is one block, as before. A
   longer one has leaves of that size under a tree with 128 children to a branch, and a
   last block that appends fill. Leaves and branches have reference counts. An append
   moves at most one leaf, and a write copies at most one path, for a shared sequence too.
   A slice shares the leaves inside it and holds no item outside it, but for numbers.
2. **Freeing** (`src/runtime/vm/src/garbage.rs`). A drop frees about 256 parts and lists
   what is left. While anything waits, a step that allocates `b` bytes first frees `b / 16`
   parts of at least 16 bytes, one that allocates little frees 24, and the run frees 256
   more after every 1,024 steps. So what a program holds and what waits are together no
   more than the program held at one time, apart from partly emptied blocks.
3. **Where memory seems to be out** all that waits is freed, and free memory is given
   back to the system, before the run ends with its limit. That step takes time with the
   size of both. A run ends for want of memory only when nothing waits.
4. **A second small crate with `unsafe` code**, `src/runtime/vm/glibc-memory`, calls
   `mallopt` and `malloc_trim` of glibc, on Linux only. By default glibc gives memory back
   to the system in whichever `free` finds enough of it at the end of the heap, which
   takes time with its size, and that step would then not be constant. `rustix` has no
   such calls, and the main crate forbids `unsafe` code, so a crate of its own keeps that
   ban, as `macos-memory` does. It has no dependency.
5. **Freed memory stays with the process** of `firth-vm` while a program runs, but for
   single blocks of 32 MiB or more, until the run ends or memory is short. When the run
   ends the allocator goes back to its first settings and gives back what is free, before
   the stack is written out. Only the program `firth-vm` and the benches ask for this
   (`keep_freed_memory`): a library must not change the allocator of its host.
6. **An allocation of a leaf cannot fail in Rust.** An operation therefore counts all that
   it will make first, and where a check is due asks for that much and the 16 MiB. The
   argument is at the head of `src/runtime/vm/src/memory.rs`.

## What this changes in `dec.run-memory-limit`

Point 4: a check that finds too little first frees what waits and gives memory back, and
only then ends the run. The other points stay: what limits a run, its statuses and its
messages. A process may now hold pages that its program has let go of, up to the most that
it held, until a check needs them.

## Measured

On Linux, 26 December 2026, a shared container with 4 cores. Tests, not proofs.

- The longest step is given by `examples/step_times`, which CI runs. It must stay under
  1 ms, or under ten times the time at 2^14 items, at 2^20. CI also runs it with sequences
  that double and with drops that free at once, and both must fail.
- `src/runtime/vm/src/tests_chunks.rs` counts the bytes moved and the parts freed in each
  step: at most one bound at every length from 255 to 2^20 items.
- The longest append, replacement, read, drop or pause in eight programs took 125
  microseconds up to 2^22 items, and the longest step that made a quotation 135. At 3735328 it was 443 milliseconds. What took longest is
  the first write to a row that dropped values hold too, and a step or a pause that frees
  part of what waits.
- No program of `examples/production_bench` was slower than at 3735328 beyond the noise. The
  scalar loop, run 24 times by turns with each, had medians of 104.0 and 102.7 million
  steps a second.
- Nine programs were run by `firth-vm exec` with less and less memory, on sequences of up to
  2^24 items. The least `ulimit -v` with which they completed was at most 0.7 MiB more than
  at 3735328, and the least `--memory` never more, and up to 91 MiB less.
  `memory_that_was_let_go_is_there_when_it_is_needed` holds six programs to 8 MiB more.

## Consequences

- A long sequence takes 0.6 % more memory for integers and 1.2 % for other items, for the
  counts, the branches and the allocator. So above about 0.7 GB of them a program can need
  more than 8 MiB more. An append no longer needs the old and the new block together,
  which took far more.
- When a run ends, a sequence of integers or booleans is written into one block for the
  report, and its leaves go as they are copied. For that time the process can hold it
  twice. `vm-run` needs more than that anyway to write the answer: with 2^20 to 2^22
  integers its least limits were at most 1.6 MiB higher than before. A caller of the
  library that takes such a stack out as a `Value` can need the second copy: 113 MiB more
  under `ulimit -v` for 2^24 integers. `firth-vm exec` writes no stack out.
- Freeing costs the steps that come after: up to about 0.13 ms in one of them while much
  waits.
- Without `std` there is no list, and everything is freed at once as before.
- Not covered: a text, the value stack and the frames are still one block each, which
  doubles, and the end of a run frees all (`todo.step-time-outside-sequences`).
- On macOS nothing was measured. Its job prints the step times
  (`todo.sequence-worst-case-time`). A long text is freed in pieces of 256 KiB by shrinking
  it. An allocator that copies a block for that gets the rest back in one call, which takes
  time with the text, and one that keeps the end counts as freed what is not yet.

## Alternatives rejected

- **Say that constant on average is enough.** No code, but the row says constant time, and
  a decision to read it so would narrow the goal to what was built (rule 2). One append
  to 2^26 integers took 1.9 ms (Rust's `Vec` alone), and it would have come back with the first program that
  has a deadline.
- **Two arrays, the old one moved a few items at each append.** Little code and one
  block for most of the time, but each read has to choose between two, a shared sequence is
  still copied whole, the block of twice the size must still be had at once, and freeing
  needs the list of point 2 all the same. The first write to a row that something else
  holds (`todo.nested-element-update`) would have stayed linear and needed this work again.
- **Free in a second thread.** Drops would cost nothing here, but the reference counts would
  have to be atomic, which every `dup` pays, and memory would be freed at a moment that no
  program can rely on near its limit.
- **Leave the allocator alone.** No second `unsafe` crate, but the step that frees the last
  block before a large free area took time with that area, in the program with a small
  block above it.
