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
worst append, replacement and read up to 2^20 items. In the same file
`filling_a_sequence_moves_a_leaf_at_a_time` rejects a VM whose sequences double, and
`a_drop_frees_a_fixed_number_of_parts` one that frees at once.
`src/runtime/vm/examples/step_times` gives the times beside that, with five defects, and
runs in CI on Linux.

Left:

- **glibc.** The time that it takes to sort a freed block grows with the number of different
  sizes that the large free blocks have, and no request can prevent that. A program with 30,000
  texts of 11,000 to 40,000 bytes, all of different sizes, and a small row after each took 4.1
  ms for one append, and one with 14,000 texts of up to 200,000 bytes 7.5 ms for
  one append and 10 for one pause. So the row is not met on Linux. `dec.sequence-blocks`, "What glibc does", has the reasoning and
  the alternative that was tried, an allocator whose time has a bound (TLSF), with its cost.
  That decision keeps glibc for now: what is left to do is an allocator with a bound that can
  also give memory back, so that the tests of the memory limit pass.
- **macOS.** The first write to a row that dropped rows hold too took 62 to 77 microseconds at
  2^14, 77 to 119 at 2^20, 159 to 343 at 2^22 and 366 to 648 at 2^23, first in its process in
  four runs of the present code for it, the last on a9fa75d (run 52000537457). Plain Rust that
  does the same to memory took 76 to 110 at 2^23 when it was first. By count the step does a
  fixed amount of work. Its freeing hardly grows, and what grows is the time of raising at most
  128 counts for each level of the tree, which lie in blocks far apart: 1 to 2.8 microseconds
  for each at 2^23. Why one takes so long, and why the plain Rust takes less, is not shown. Two
  ways to make it less, neither built:
  - 32 children to a branch in place of 128: at most 64 counts at 2^20 integers and 96 up to
    2^25, not 136 to 256. Each read and write of a long sequence goes through one or two
    more blocks.
  - The counts of the children beside each other, in a block for each branch, and not in the
    leaves. A copy then touches a few lines of memory in place of 128. But a child that two
    branches share has its count in the block of one of them, which has to stay as long as any
    child does, and each reference needs a second word to find it. `Rc` cannot do that, so the VM
    would count by itself, in a table with indices or in `unsafe` code.
- **A long text on macOS, or in any build but one for Linux with glibc.** It is freed in one step,
  which takes time with its size: on macOS 0.65 to 2.6 ms for 48 and 64 MiB, 1.6 to 2.9 for 128
  and 13 to 27 for 1 GiB (run 52000537457, blocks timed alone). So `step_times` prints that step
  there and **does not hold it to its limit of 1 ms**, and says so in its output. All other
  steps are held. `realloc` and `mmap` were tried, and the second hides memory that is held from
  the memory limit (`dec.sequence-blocks`, "Measured"). Two ways are untried: `madvise` with
  `MADV_FREE_REUSABLE` for each piece, alone or before the `mmap`. Either needs a test that
  reads the pages that are resident (`VM_REGION_TOP_INFO`, or the free pages of the machine),
  since the footprint does not show them, and that rejects the `mmap` alone.
- **What is lost where there is no memory for the list of what waits.** This is memory and not
  time. The list grows by blocks of 32 entries, and the children of a branch get a list of their
  own. If the system has no memory for one, as under `ulimit -v`, a value in a slot that may
  hold others (a node, a quotation with captures, a sequence of slots) and a tree of slots are
  never freed (`free_unlisted` and `free_branch` in `src/runtime/vm/src/garbage.rs`). All that
  they alone hold stays with the process until it ends, so the run has less left and can reach
  its limit early, and in a host a later run has less too. Outside a run `queue_dropped` in
  `memory.rs` loses the shorter of two lists in the same way, as it did before there were
  blocks. No program was seen to lose any: the tests plant the failure. A repair needs a list
  that takes no new memory, such as one that goes through the blocks that are being freed, since
  it can grow with the depth of the value and a reserve of fixed size is not enough. Then
  `what_cannot_be_listed_is_freed_at_once` in `tests_chunks.rs` asserts 0 for nested values too.
- **Other builds and hosts.** The times were taken with the allocators of glibc and macOS, in
  programs that call `keep_freed_memory`, as `firth-vm` does, and with pointers of 64 bits. A
  program that uses the VM as a library without that call has steps that take time with the
  size of what is free: `given-back` of `step_times` is one, and its drop took 4.2 ms at 2^20
  on Linux (job 160849278271). With another allocator there is only the trial of TLSF
  (`dec.sequence-blocks`), and nothing is recorded on 32 bits.
  A build without `std` has no list and frees everything at once. Where there is no memory for the
  list, a step frees a long text or a long sequence of numbers at once too (`free_unlisted`).
  Either these get a bound and a time, or a decision says which builds row R4 is about.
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
