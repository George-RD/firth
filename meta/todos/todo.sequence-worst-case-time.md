---
node: firth.runtime.vm
status: open
created: 2026-12-25
---

# One append, replacement or read can take more than constant time

## Goal

Row R4 of `docs/roadmap.md` says that reading, replacing or appending one element of a
sequence the program holds once costs constant time. Until `dec.sequence-blocks`
(26 December 2026) three cases did not. What was done and what is left is
under "State" below.

**Append.** `seq.push` did so on average only. When the memory of the sequence was
full, `grow` in `src/runtime/vm/src/memory.rs` asked for twice as much, and the
allocator could copy what is there. So `n` appends took time in proportion to `n`, but
one of them could take time in proportion to the length.

Neither `copied_bytes` nor the bench showed it: the first does not count that move, and
the second gives the average over a million appends. Rust's `Vec`, which the VM used,
was timed alone on Linux on 25 December 2026 (a shared container, the fastest of
five): the append that doubles took 0.4 microseconds at 2^20 integers, 236 at 2^23 and
1,905 at 2^26, and the next one under 0.1 at each. In the VM it was not timed.

**Replace.** `seq.set` drops the old element. If that was large, such as a sequence of
many texts, and nothing else held it, all of it was freed in that step. This was found
by reading `queue_dropped` in the same file and was not timed. It does not grow with
the length of the sequence that is changed, and an integer or a boolean costs nothing
to drop.

**Read.** `seq.at` takes the sequence. Where the program keeps another copy it frees
nothing, but a read that is the last use of a sequence freed all of it in that step
(`seq_at` in `src/runtime/vm/src/primitives.rs`, and `*sequence = item` in
`production_fast.rs`). That can take time that grows with the length. Texts, sequences
and nodes are freed one by one. Integers and booleans are freed as one block, but giving
its pages back takes time too: Rust's `Vec<i64>` alone, timed as above, took 0.3
microseconds at 2^20, 1,150 at 2^23 and 8,200 at 2^26. In the VM it was not timed.

## State

The production executor keeps a long sequence in blocks and frees what is let go of by and
by (`dec.sequence-blocks`). `a_step_does_a_fixed_amount_of_work` in
`src/runtime/vm/src/tests_chunks.rs` counts the bytes moved and the parts freed in the
worst append, replacement and read up to 2^20 items, and rejects a VM whose sequences
double and one that frees at once. `src/runtime/vm/examples/step_times` gives the times
beside that, with five defects, and runs in CI on Linux.

Left:

- **glibc.** The time that it takes to sort a freed block grows with the number of different
  sizes that the large free blocks have, and no request can prevent that. A program with 30,000
  texts of 11,000 to 40,000 bytes, all of different sizes, and a small row after each took 4.1
  ms for one append, and one with 14,000 texts of up to 200,000 bytes 10 ms for one pause. So
  the row is not met on Linux. `dec.sequence-blocks`, "What glibc does", has the reasoning and
  the alternative that was tried, an allocator whose time has a bound (TLSF), with its cost.
  That decision keeps glibc for now: what is left to do is an allocator with a bound that can
  also give memory back, so that the tests of the memory limit pass.
- **macOS.** The first write to a row that dropped rows hold too took 68, 86, 169 and 671
  microseconds at 2^14, 2^20, 2^22 and 2^23 first in its process, and 67, 91, 491 and 621 after
  plain Rust that does the same to memory. That took 46, 67, 75 and 256 after the VM, and 50, 64,
  82 and 96 first. By count the step touches a fixed amount of memory, on Linux: about 3,100
  lines of 128 bytes from 2^20 on, in 114 to 233 pages of 16 KiB up to 2^24, by the counts of at
  most 128 references for each level of the tree. It touched up to 414 before, and 17d45f7, which
  touches those, took 76, 84, 211 and 366 first and 63, 146, 194 and 493 after the plain Rust,
  which took 48 to 98 and 45 to 104. Why the time grows and depends on the order is not
  explained. And a step that freed part of a long text took 0.69 to 1.0 ms there. The VM gives
  such a text back in another way now (`dec.sequence-blocks`, "Evidence"), which has not run on
  macOS.
- **The row.** A PR of its own moves R4, with this evidence, if it meets the row.

## Acceptance criteria

One of the two:

- No append on a sequence held once takes time that grows with its length, no
  replacement time that grows with the old element, and no read time that grows with
  what it frees, shown by a count of the bytes moved in the worst append and freed in
  the worst replacement and read at several sizes, or by their time, on Linux and
  macOS. A count of bytes needs a time beside it for the read, the replacement and the
  append, since it does not show a search for the element. The count rejects a VM whose sequences double, and one that frees an old
  element, or a sequence after its last read, in one step.
- A decision, approved as rule 2 of `AGENTS.md` asks, says that the row means constant
  time on average, with what is freed charged to the steps that made it, and why that
  is enough. The row then says so.

## Traceability

Roadmap R4, `dec.real-software-direction` section 1.
