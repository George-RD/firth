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

1. **Layout** (`src/runtime/vm/src/chunks.rs`). A sequence of the production executor of up
   to 1,024 integers, 8,192 booleans or 256 other items is one block, as before. A longer
   one has leaves of that size under a tree with 128 children to a branch, and a last block
   that appends fill. Leaves and branches have reference counts. An append moves at most
   one leaf, and a write copies at most one leaf and its path. Where something else holds
   the sequence, either first copies the last block and the root too. A slice of a sequence
   held once shares the leaves inside it and holds no item outside it, but for numbers. So
   does a slice of all of a shared one, or of more than 128 KiB of it. A shorter one is
   copied (up to 16,384 integers, 131,072 booleans or 8,192 other items): it would
   otherwise keep up to a leaf and some branches that it does not need. The places before a
   slice in its first leaf stay, hidden, and each version of it copies them too. So a slice
   of which they would be more than one for 16 items, which has fewer than 16 leaves, is
   moved to blocks of its own, also where it was held once. Then nothing is hidden, and
   before the next such move more than one item was cut off for each 16 that this one
   moved: a queue that takes one at a time from its front moves 16 for each.
2. **Freeing** (`src/runtime/vm/src/garbage.rs`). A drop frees about 256 parts and lists
   what is left. While anything waits, a step that allocates `b` bytes first frees `b / 16`
   parts of at least 16 bytes, one that allocates little frees 24, and the run frees 256
   more after every 1,024 steps. Whether a part is the program's own is looked at when each
   reference to it is let go of. So what a program holds and what waits are together no
   more than what the program held at one time and 7 KiB, however its values share their
   parts. The argument is point 3 at the head of the file.
3. **Where memory seems to be out** all that waits is freed, and free memory is given back
   to the system, before the run ends with its limit. That step takes time with the size of
   both. A run ends for want of memory only when nothing waits.
4. **A second small crate with `unsafe` code**, `src/runtime/vm/glibc-memory`, calls
   `mallopt` and `malloc_trim` of glibc, on Linux only. By default glibc gives memory back
   to the system in whichever `free` finds enough of it at the end of the heap, which takes
   time with its size, and that step would then not be constant. "Measured" has a program
   for each of the two settings. The VM also has glibc join small freed blocks a few at a
   time, by asking it for 4 KiB: it would otherwise join all of them in one step, some time
   later. `rustix` has no such calls, and the main crate forbids `unsafe` code, so a crate
   of its own keeps that ban, as `macos-memory` does. It has no dependency. A second
   allocator in it, only with a feature that the tests ask for, counts what they allocate.
5. **Freed memory stays with the process** of `firth-vm` while a program runs, until the
   run ends or memory is short. Blocks of 32 MiB or more (512 KiB where a pointer has 32
   bits) that glibc maps by themselves go back when they are freed. That is how glibc
   places a new block and not a promise: one that it puts in a place that is free already
   stays, as smaller ones do. When the last run of the process ends, by a panic of its host
   too, the allocator gives back what is free, and from then on frees as glibc does at
   first, before the stack is written out. Thresholds that the user set in the environment
   (`MALLOC_TRIM_THRESHOLD_`, `MALLOC_MMAP_THRESHOLD_`) are lost. Only the program
   `firth-vm` and the benches ask for this (`keep_freed_memory`): a library must not change
   the allocator of its host.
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

- The longest step is given by `examples/step_times`, which CI runs. It must stay under 1
  ms, or under ten times the time at 2^14 items, at 2^20. CI also runs it on seven VMs
  with a defect, which must fail: sequences that double (an append of 5.6 ms at 2^22),
  drops that free at once (a read of 39 to 51 ms), the same for a value that one leaf
  holds many times (a replacement of 40 ms), one that keeps the settings of the allocator
  (a drop of 3.3 ms), and three where glibc joins freed blocks when it sees fit: small
  ones (an append of 19 to 28 ms), leaves (a drop of 6.4 ms), and those that steps free
  one at a time (a pause of 2.5 ms).
- A step is counted at the fastest of its times in five processes. That assumes that a run
  does the same work at the same step each time. It does: nothing in it depends on a
  clock, an address or a random number.
- `src/runtime/vm/src/tests_chunks.rs` counts the bytes moved and the parts freed in each
  step: at most one bound at every length from 255 to 2^20 items.
- No append, replacement, read, drop or pause took more than 288 microseconds up to 2^22
  items in twelve programs, on one element or not. At 3735328 it was 443 milliseconds in
  the eight that it was measured with. What took longest is a drop of a sequence that
  holds 2,048 others, whose parts lie far apart in memory: 9 microseconds for 8 of them,
  202 for 512 and 288 for 2,048, for at most 256 parts each time. No append took more than
  74, no replacement more than 96. Of the steps that touch no sequence one took 176: the
  call that doubles the list of the frames.
- One of the two programs that are new since 410116a shows a delay that it had: leaves of
  numbers did not count when the VM decided whether to have glibc join freed blocks. A pause then
  took 1.2 ms at 2^20 and 1.5 at 2^22, and takes 10 to 12 microseconds now.
- `an_operation_on_a_sequence_counts_what_it_asks_for` compares what the allocator was
  asked for with what the VM counted, in 12,000 rounds of random appends, writes, slices, copies and
  concatenations for each kind of item, on sequences with a level of branches. It rejects
  a VM that does not count the branches that a cut copies, or the list of the root.
- Three queues of 10^6 items that lose one from the front at each turn took 0.98 to 1.08
  times as long as at 410116a, which moved nothing for that, and three that stay at 1,000
  to 3,000 items 0.95 to 1.17 times. The longest step of the latter took 17 microseconds.
- On macOS two jobs ran it up to 2^22 items: 160464288946 on the first version of this
  change, and 160580168365 on 410116a, the version before this one. The longest append
  took 54 and 78 microseconds, read 16 and 23, drop 18 and 25, pause 15 and 42. The
  present version has not run there.
- The first write to a row of n integers that n dropped rows held took 63, 72 and 122
  there at 2^14, 2^20 and 2^22, and then 61, 69 and 187. The last is the largest both
  times, so it is not noise alone. On Linux it took 73, 80 and 96 here and 150 at 2^23
  with other programs running, and in the review of 410116a 75, 92, 106 and 107 at 2^14,
  2^20, 2^22 and 2^23. By count that step does the same work at each size, but for the one
  more level of the tree: 16 KiB copied and 1,800 parts freed at 2^14 and at 2^17, 18 KiB
  and 2,057 at 2^20. So the likely cause is that the parts are not in the cache when there
  are more of them. A miss for each of 2,000 parts at about 90 nanoseconds would be 0.2
  ms, and the time would then stay. This was not shown: no cache miss was counted. The
  macOS job now runs 2^23 too. If the time there keeps growing, the row is not met.
- On macOS a step that freed part of a long text took 0.75 to 0.91 ms, for a text of 16
  MiB and one of 64. The cause is not known. 410116a freed the last 8 MiB in one piece
  there, and the step took 0.78 ms at both sizes. That special case had no effect that
  shows, so it is gone.
- The settings of glibc: the drop of a small block above 143 MiB of free memory took 3.3
  to 4.7 ms without the trim threshold, and 7 to 8 microseconds with it (one call of
  `brk`, seen with `strace`). A program that makes and drops a text of 900 KB 3,000 times
  took 0.48 s without the mapping threshold and 0.09 s with it, as at 3735328.
- 567 random programs, run on 410116a, that share values (`dup`, `pick`, slices of slices,
  an item many times, captures, nesting to 10^6 levels, versions in a ring) were run by
  the VM of 3735328, by this one, and by this one with drops that free at once. The
  results were the same, but for 15 that ran out of 3 GB at 3735328 and completed here.
  The most bytes held were at most 3,952 more than with drops that free at once, and the
  longest step on an element, drop or pause was under 0.5 ms at the fastest of five times.
  No program of the script is in the repository. 290 new ones on the present version: 273
  gave the results of 3735328, 15 ran out of 3 GB there and completed here, and two took
  more than the 60 seconds of the script here, on a busy machine: one of them gave the
  same when it had more time (40 seconds against 25, with the clock of `step_times` in the
  one alone), and the other with fewer turns. At most 4,096 bytes more than with drops
  that free at once, and at most 0.6 MiB more than at 3735328.
- On 410116a the programs of `examples/production_bench` other than the scalar loop took
  0.7 to 1.0 times as long as at 3735328, and 0.7 to 1.1 now (the fastest of 3 runs, or of
  7 where those were further apart, on a busy machine). The scalar loop, run 24 times by
  turns with each, had medians of 83.2 million steps a second then and 80.4 now, in runs
  that spread from 70 to 100. A loop that reads one item of a kept sequence took 123 to
  134 nanoseconds a turn, then 117 to 118.
- Nine programs were run by `firth-vm exec` with less and less memory, on sequences of up
  to 2^24 items. The least `ulimit -v` with which they completed was at most 0.7 MiB more
  than at 3735328, and the least `--memory` never more, and up to 91 MiB less.
  `memory_that_was_let_go_is_there_when_it_is_needed` holds six programs to 8 MiB more.

## Consequences

- Copying and dropping whole sequences of shared items is slower. It begins at some tens
  of items: 30 took 1.14 to 1.23 times as long as at 3735328 in the review, and a program
  that does little else with a few hundred 1.8 times. Dropping 500,000 quotations, one in
  the other, took about 1.2 times as long.
- **A slice can hide one place for each 16 of its items.** Until the version after 410116a
  it could hide up to a block, whatever its length: 100,000 kept versions of 8 integers
  that were cut from inside a block held 832,776 KiB, and hold 22,000 now, as many as
  versions of 8 integers that were never part of another sequence.
  `a_slice_needs_no_more_than_its_items` holds such programs to 8 MiB more than ones made
  of the items alone. What is left above that rule: kept slices of about one to sixteen
  blocks can each take 1/16 more than their items, so a program that keeps more than about
  128 MiB of them can need more than 8 MiB more.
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
- **Address space can be needed twice.** The leaves of a long sequence lie among other
  blocks. Where small values that are still held lie between them, their address space
  cannot serve one large block after they are freed, as the one block of before could. A
  limit on address space (`ulimit -v`, which `firth run` sets to 7/8 of the free memory on
  Linux) counts that. So a program can need as much address space as its values took and
  the largest blocks that it asks for later, together. One that fills 2^24 integers, keeps
  a small row for every 1,024th, and then builds a text needs 244 to 260 MiB, and needed
  180 to 190. `address_space_between_kept_values_is_needed_once_more` holds such a program
  to that sum. With `--memory`, which counts pages, it needs less than before (42 MiB in
  place of 50 or more at 2^21).
- Freeing costs the steps that come after: up to about 0.13 ms in one of them while much
  waits.
- Without `std` there is no list, and everything is freed at once as before.
- Not covered: a step at which a check finds too little memory (point 3). Nor is what is
  still one block, which doubles: a text, the value stack and the frames. And the end of a
  run frees all (`todo.step-time-outside-sequences`).
- Without `keep_freed_memory`, or with another allocator than those of glibc and macOS,
  the time of a step is not measured. That is so for a library in another program.

## Alternatives rejected

- **Say that constant on average is enough.** No code, but the row says constant time, and
  a decision to read it so would narrow the goal to what was built (rule 2). One append
  to 2^26 integers took 1.9 ms (Rust's `Vec` alone), and it would have come back with the
  first program that has a deadline.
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
- **Look at who owns the parts of a group once, before all of it is freed.** Fewer looks,
  and the first version did so. A value that a group held twice was then freed whole in
  that step, by a call for each level, which ended the process at 150,000 levels.
