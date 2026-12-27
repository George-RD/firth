---
id: dec.sequence-blocks
nodes: [firth.runtime.vm]
status: accepted
related: [dec.real-software-direction, dec.run-memory-limit, dec.run-memory-limit-macos, dec.generic-sequences]
date: 2026-12-26
---
# A long sequence is a tree of blocks, and what a program lets go of is freed later

Approved by the coordinating session
(https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K) under
`dec.real-software-direction`, 26 December 2026, after three independent reviews, whose
findings are in this text, and on condition that the review of the commit that is merged
passes. It does not say that row R4 is met. It amends `dec.run-memory-limit` (see "What
this changes there").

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
   more than what the program held at one time and 3 KiB, however its values share their
   parts.
   The argument is point 3 at the head of the file. In a build for Linux with glibc a long text
   goes 256 KiB at a time, by `realloc`. In any other, that for macOS too, **it goes at once, in
   a step that takes time with its size** ("Measured" has the ways that were tried there). The
   target decides, not the allocator that is installed. If a host puts another in the place of
   glibc's, a text goes in pieces as long as `realloc` keeps the address, and once it moves the
   block, what is left goes at once. Where there is no memory to list something, texts, numbers
   (a long sequence of them in a slot too) and values without parts are freed at once. Any other
   value in a slot that has parts of its own, and may so be nested, and trees of slots are then
   never freed.
3. **Where memory seems to be out** all that waits is freed, and free memory is given back
   to the system, before the run ends with its limit. That step takes time with the size of
   both. A run ends for want of memory only when nothing waits.
4. **A second small crate with `unsafe` code**, `src/runtime/vm/glibc-memory`, calls
   `mallopt` and `malloc_trim` of glibc, on Linux only. By default glibc gives memory back
   to the system in whichever `free` finds enough of it at the end of the heap, which takes
   time with its size, and that step would then not be constant. "Measured" has a program
   for each of the two settings. The VM also has glibc join small freed blocks a few at a
   time, by a request that is larger than any block can be: it would otherwise join all of
   them in one step, some time later. "What glibc does" says why that request, and where
   this is not enough. `rustix` has no such calls, and the main crate forbids `unsafe` code, so a crate
   of its own keeps that ban, as `macos-memory` does. It has no dependency. A second
   allocator in it, only with a feature that the tests ask for, counts what they allocate,
   and there glibc is asked which blocks it has not joined.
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

## What glibc does, and where that leaves a long step

What is marked S is read in `malloc/malloc.c` of glibc 2.39, the version of the container and
of Ubuntu 24.04. M is measured, and I is inferred.

- S: a freed block of up to about 120 bytes goes to a list of its size, unmerged, once the
  thread keeps 7 of that size (it keeps 7 of each size up to about a kilobyte). Any other is
  merged with free neighbours and goes to one unsorted list.
- M: of 40 blocks freed apart from each other, `malloc_info` gave 33 as unmerged at 100 and 120
  bytes, and none at 121, 200, 500 and 1,000.
- S: a request of a kilobyte or more first merges all the small ones and puts them in the
  unsorted list. It then takes blocks from that list one by one, puts each in the list of
  its size, and **stops at the first of exactly the size that it wants**, or after 10,000.
- S: a list of large blocks is kept in order of size, and to put a block in walks over the
  *different sizes* in it: at most 4 for blocks up to 3 KiB, 32 up to 10, 256 up to 40, 2,048
  up to 160 and 16,384 up to 768, and above that without a bound.
- S: `free` gives memory back to the system when enough is free at the end of the heap, and
  a block above a threshold is mapped by itself. Point 5 sets both.

So four things make a step long:

1. **Many blocks that are not joined.** The VM has glibc join them after every 512 slots that
   it lets go of, a leaf or a branch counting for 16, and at each pause.
2. **A request that is met on the way**, which leaves the rest unjoined. Until this version the
   VM asked for 4 KiB, and rows of 257 to 512 integers have blocks of that size. A pause then
   took 2.1 ms after 100,000 of them (M). A size that no single freed block has is not enough
   either, since merged ones can have any multiple of 16 (I). So the VM asks for 2^63 - 65,537
   bytes, which no block can have. glibc joins and sorts all, and then the system refuses.
   That takes about 0.3 microseconds (M) and holds nothing. The same pause now takes 0.13 ms.
3. **Giving memory back.** Point 5: only for blocks of 32 MiB or more.
4. **Many different sizes of large free blocks.** This is left, and **no request can mend it**. A
   small block that is freed between two large free ones becomes one block with them, which is
   sorted in again. A program that keeps a small row after each of 30,000 texts of 11,000 to
   40,000 bytes, all of different sizes, drops the texts and then the rows in another order:
   its longest append took 4.1 ms, and a pause 1.2 (M, the fastest of three). With 14,000
   texts of 41,000 to 200,000 bytes a pause took 10 ms and an append 7.5. Up to 768 KiB for a
   block the number of sizes has a bound, so the time has one (I), but far above 1 ms.

So with glibc a step is short for programs whose large values have few different sizes, and
**this design does not make it short for every program**. Row R4 is not met by it on Linux.
In a host with several threads a refused request also has glibc try another of its arenas
(S), which may set aside address space for one once. `firth-vm` has one thread.

**The alternative is an allocator whose time has a bound**: TLSF merges at once and finds a
block by two bit maps. It was tried in a scratch copy, with the crate `rlsf` 0.2.3 as the
global allocator and no joining. The two programs above then took at most 0.30 and 0.17 ms,
the 100,000 rows 0.11, and `production_bench` as long as with glibc or less, within the noise.
What it costs: a dependency of 3,100 lines with `unsafe` code in the place where all memory
comes from; it gives nothing back, so a process stays at its largest size to its end; and two
tests of the memory limit fail (`memory_that_was_let_go_is_there_when_it_is_needed` and
`address_space_between_kept_values_is_needed_once_more`), since free memory cannot be given back to make room for a
large block. An allocator of our own could do that, and is a change of its own.

**Chosen: glibc's allocator stays for now**, and row R4 stays Open with this as a reason.
Blocks and late freeing are needed with any allocator, and they stay as they are if it is
replaced. TLSF as it was tried would trade a memory limit that works, and is tested, for
the time of steps in programs with thousands of large values of different sizes. The cost of waiting: such
programs keep steps of several milliseconds until `todo.sequence-worst-case-time` is
done.

## Measured

On Linux, 26 December 2026, a shared container with 4 cores. Tests, not proofs.

- The longest step is given by `examples/step_times`, which CI runs. It must stay under 1
  ms, or under ten times the time at 2^14 items, at 2^20. CI also runs it on five VMs
  with a defect, which must fail. In job 160656256724 they took: sequences that double, an
  append of 5.7 ms at 2^22; drops that free at once, a read of 28 ms; the same for a value
  that one leaf holds many times, a replacement of 28 ms; one that keeps the settings of
  the allocator, a drop of 8.7 ms; and one where glibc joins small freed blocks when it sees
  fit, an append of 9.0 ms.
- Two more defects were timed until that job, and are counted now. One left out the leaves
  when it decided whether to have glibc join freed blocks, and the other joined none at a
  pause. On that machine the second took 0.42 ms, under the bound, and passed.
  `few_freed_blocks_wait_to_be_joined` counts the blocks that are freed and not joined:
  glibc itself says how many they are (`malloc_info`), before the VM has them joined and
  after. Before, there are at most 1,025 small ones, and 32 others for leaves of integers and
  562 for rows of 512 integers. After, there are none. The defects leave 22,232 small ones,
  8,237 others, and 126 where leaves are not counted. A VM that asks for 4 KiB leaves 1,584
  after it asked. No time is looked at.
- A step is counted at the fastest of its times in five processes. That assumes that a run
  does the same work at the same step each time. It does: nothing in it depends on a
  clock, an address or a random number.
- `src/runtime/vm/src/tests_chunks.rs` counts the bytes moved and the parts freed in each
  step: at most one bound at every length from 255 to 2^20 items.
- On 3afa698 the longest step on an element, drop or pause took 232 microseconds up to 2^22
  items, the longest append 70 and replacement 78. On fc84295:
  no append, replacement, read, drop or pause took more than 288 microseconds up to 2^22
  items in twelve programs, on one element or not. At 3735328 it was 443 milliseconds in
  the eight that it was measured with. What took longest is a drop of a sequence that
  holds 2,048 others, whose parts lie far apart in memory: 9 microseconds for 8 of them,
  202 for 512 and 288 for 2,048, for at most 256 parts each time. No append took more than
  74, no replacement more than 96. Of the steps that touch no sequence one took 176: the
  call that doubles the list of the frames.
- 410116a had the first of these two defects. A pause then took 1.2 ms at 2^20 and 1.5 at
  2^22, and takes 10 to 12 microseconds now.

- `an_operation_on_a_sequence_counts_what_it_asks_for` compares what the allocator was
  asked for with what the VM counted, in 12,000 rounds of random appends, writes, slices, copies and
  concatenations for each kind of item, on sequences with a level of branches, of one block,
  and that nothing else holds. It rejects five VMs that leave one count out: the branches that a
  cut copies, the list of the root, what a cut lets go of in one block or in the first leaf, and
  the smaller block that it moves the last items to.
- `a_drop_frees_every_block_of_a_sequence` finds no byte left of sequences with one and two
  levels of branches that share them, and rejects a VM whose freed branches lose a child.
- Three queues of 10^6 items that lose one from the front at each turn took 0.98 to 1.08
  times as long as at 410116a, which moved nothing for that, and three that stay at 1,000
  to 3,000 items 0.95 to 1.17 times. The longest step of the latter took 17 microseconds.
- On macOS three jobs ran it up to 2^22 items: 160464288946 on the first version of this change,
  160580168365 on 410116a and 160656256362 on fc84295. In the last the longest append took 84
  microseconds, read 39, drop 252 (the sequences that hold 2,048 others, as on Linux) and pause
  41. A fourth run, on b94c587, gave 63, 25, 270 and 116, and a fifth, on 17d45f7
  (160737093604), 66, 39, 300 and 162. The sixth, 51989102210, is the same code with a clock in
  the step. The seventh, run 52000537457, is on a9fa75d, which is 37297e4 with one more example
  program and a step of CI for it, and passes: 76, 82, 314 and 36. The 36 is in the program that
  drops a text, which has one step now that frees all of it. The eighth, 160849277320, ran
  522be81, which frees a text at once, and passes: every step that is held to a bound held, and
  the step that frees a whole text took 89 microseconds at 2^20 (16 MiB) and 857 at 2^22 (64 MiB).
- **The first write to a row of n integers that n dropped rows held takes longer with n on
  macOS, in the copying of references, whose number is fixed.** Microseconds at 2^14, 2^20, 2^22
  and 2^23, the fastest of 3 processes, with at most 3 page faults:

  | b94c587, macOS | 2^14 | 2^20 | 2^22 | 2^23 |
  |---|---:|---:|---:|---:|
  | the VM, first in its process | 68 | 86 | 169 | 671 |
  | plain Rust after it | 46 | 67 | 75 | 256 |
  | plain Rust, first in its process | 50 | 64 | 82 | 96 |
  | the VM after it | 67 | 91 | 491 | 621 |

  17d45f7 gave the VM 76, 84, 211 and 366 first and 63, 146, 194 and 493 after the control,
  which took 48, 68, 79 and 98 after the VM and 45, 74, 104 and 88 first. A read of the row took
  up to 62 and 120 at 2^23. a9fa75d (run 52000537457) gave the VM 68, 119, 159 and 592 first and
  72, 141, 174 and 517 after the control, which took 48, 63, 101 and 177 after the VM and 54, 134,
  129 and 97 first. A read took up to 69 and 90. So the VM still grows 5 to 9 times, with fewer
  pages touched (below), and the control 2 to 4 times.

  The plain Rust is `step_times --control`: as many blocks of the same sizes, made in the
  same order, and then as many of them freed, copied and referred to. In these runs it copied
  a branch of 128 counted places at 2^14, where the VM copies a list of 15. It now copies such
  a list too. Two runs on fc84295
  gave the VM 67, 85 and 231 at the first three sizes, and 71 and 339 at 2^14 and 2^23. So
  the VM grew 9 to 10 times and the control 2 to 5.5 times, mostly by its copied references (0.4
  to 191 and 0.5 to 24). It depends on the order. On Linux the VM took 53, 68, 78 and 96 and
  the control 38, 59, 53 and 61. On Linux again, on 849cda6 and a busy machine: the VM
  69, 71, 87 and 151 first and 68, 112, 121 and 106 after the control, which took 42 to 114 and
  55 to 82.
  - **By count** the step touches a fixed amount of memory. Every load and store of it was
    recorded on Linux, by running it one instruction at a time with a scratch program that
    is not in the repository, in units of the line and page sizes of Apple's processors:

    | in the VM's step | 2^14 | 2^20 | 2^22 | 2^23 | 2^24 |
    |---|---:|---:|---:|---:|---:|
    | instructions, b94c587's freeing | 921,343 | 1,044,926 | 1,010,771 | 1,011,300 | |
    | lines of 128 bytes | 2,714 | 3,161 | 3,077 | 3,151 | |
    | pages of 16 KiB | 165 | 233 | 381 | 414 | |
    | instructions, now | 919,697 | 1,043,278 | 1,048,799 | 1,049,504 | 1,051,104 |
    | lines of 128 bytes | 2,596 | 3,043 | 3,088 | 3,165 | 3,224 |
    | pages of 16 KiB | 46 | 114 | 137 | 171 | 233 |
    | areas of 2 MiB | 6 | 11 | 25 | 41 | 72 |

    The lines do not grow from 2^20 on by more than the references that are copied. Those
    raise at most 128 counts for each level of the tree, each in a block of its own, and 2^24
    integers have the most with one level of branches.
  - **What the VM did and the control did not**: it read the counts of all 128 children of a
    freed branch when it listed them, one in each page, for one branch or two. It looks at
    each in its turn now, which are 119 to 244 pages less. The pages of the parts of the
    control's step add up to 219 at 2^23, so the two now touch about as many.
  - **Where the time goes.** The step was timed in parts on 849cda6, whose code for it is that
    of 17d45f7 (run 51989102210, twice; the fastest of 3 processes, the VM first, no more than 3
    page faults):

    | macOS, microseconds | 2^14 | 2^20 | 2^22 | 2^23 |
    |---|---:|---:|---:|---:|
    | the whole step | 62, 77 | 77, 108 | 263, 343 | 489, 648 |
    | all its freeing | 57, 61 | 71, 70 | 87, 82 | 95, 89 |
    | last block and list of the root copied | 3, 10 | 2, 14 | 47, 59 | 129, 153 |
    | branch and leaf copied | 0.6, 0.7 | 3, 23 | 102, 88 | 263, 362 |

    So freeing hardly grows, and the two copies do. Beside 8 KiB each, they raise the counts
    of the 64 branches in the root and of the 128 children of one branch at 2^23, each in a
    block of its own, far from the others. That is a fixed number, and 1 to 2.8
    microseconds for each at 2^23, after the control too.
  - **Inferred, not shown**: why one such access takes so long. A plain one takes about
    0.1. On a virtual machine one that misses every cache of addresses can take 15 to 24
    accesses one after the other, so 2 is possible, but only if nearly all of them miss.
  - **Open**: why the control's references took less, 30, 92 and 115 microseconds for the same
    192 at 2^23 after the VM and 14, 41 and 19 first, in the two rounds of run 51989102210 and
    in 52000537457. They do not grow evenly: in the last, first in its process, they took 62 at
    2^20. By its code it refers to blocks of the same sizes, made in the same order, with as
    many rows made after them, so they are no closer together and were not touched later. The
    addresses on macOS were not compared.
  - `the_first_write_to_a_row_that_garbage_holds_does_a_fixed_amount_of_work` holds the step to
    20,480 bytes copied and 2,584 units freed, at 2^14 to 2^24.
  - Fewer counts could be written with 32 children to a branch: at most 64 at 2^20 integers
    and 96 up to 2^25, in place of 136 to 256. Each read would go through one or two more
    blocks, on every read of a long sequence. It was not built.
- Two other lines of the run on b94c587 grow. "A text of 16 n bytes dropped" has a primitive of
  28, 1,547 and 5,569 microseconds at 2^14, 2^20 and 2^22: that is `text.concat`, which builds
  the text and copies it, and not a step on an element ("Not covered"). "128 n bytes of integers
  freed below a small block" has one of 162 and a pause of 116 at 2^22, from 63 and 20 at 2^20.
  Each frees at most 32 leaves of 8 KiB. Why that takes longer at 2^22 is not known.
- **A long text on macOS goes at once.** Two ways to give it back in pieces were tried, and both
  are gone. Blocks alone, five of each size, were timed by run 52000537457 (a9fa75d, which is
  37297e4 with one more example program; a virtual Apple M1, macOS 15.8.3). In milliseconds:

  | freed at once | up to 8 MiB | 48 and 64 MiB | 128 MiB | 256 MiB | 512 MiB | 1 GiB |
  |---|---:|---:|---:|---:|---:|---:|
  | the whole block | up to 0.25 | 0.65 to 2.6 | 1.6 to 2.9 | 3.6 to 6.3 | 5.8 to 12 | 13 to 27 |

  For comparison, the step of `text.concat` that built the 64 MiB took 5.6.
  - **By `realloc`**, as up to 17d45f7. In six runs a step that freed part of a text of 16 or 64
    MiB took 0.69 to 1.22 ms, and in the last two that failed `step_times`. By its source
    (libmalloc 646.40.3; which version the runner has was not checked) it gives nothing back of
    a block made shorter by less than half. Of a longer one it unmaps the upper half at once,
    and one that comes down to 8 MiB or less from above that it copies to a new place. The run
    shows the copy: in the round whose addresses were printed each block from 9 MiB on moved
    once, there. The fastest of five such pieces took 0.64 to 1.43 ms for blocks of up to 128
    MiB and 1.0 to 2.4 above. The piece that unmapped the upper half of 1 GiB took 7.7.
  - **By new pages in the place of each piece** (`mmap` with `MAP_FIXED`), at 37297e4. No step
    after the drop of a text of 16 or 64 MiB took more than 36 microseconds. It was rejected
    **because it hides memory that is held**. By the source of the kernel (xnu-11417) the old
    pages are only unmapped: they stay in the memory object of the block, one for each 128 MiB,
    until its last piece goes, and by that of libmalloc a block that is freed can stay in a
    cache and keep the object. The footprint of the process and the count of what is allocated
    both miss such pages, so `--memory` would not hold for them. The times agree: from 256 MiB
    on single pieces took 1.1 to 2.4 ms, each where what is left comes to a multiple of 128 MiB,
    and the last free 1.2 to 4.7. This is by source and by time. The pages that are resident
    were not read. The upper half that `realloc` unmaps stays in the same way, by the same
    source.
  - **Not tried**: `madvise` with `MADV_FREE_REUSABLE` for each piece, as libmalloc does itself,
    alone or before the `mmap`. By the source the first would leave a last free that grows with
    the size above 128 MiB, and the second steps of 1 to 5 ms there.
- glibc never copied, by its source (2.39: `mremap` makes a mapped block shorter where it is, and
  another is split) and by the addresses of blocks of 1 MiB to 1 GiB made shorter 256 KiB at a
  time, with its own mapping threshold and with 32 MiB: the longest such step took 23
  microseconds. A whole block freed at once took 0.7 to 2.2 ms at 64 MiB and 21 to 38 at 1 GiB,
  on a busy machine, so that is no way out on Linux.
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
  No program of the script is in the repository. 290 new ones on fc84295: 273
  gave the results of 3735328, 15 ran out of 3 GB there and completed here, and two took
  more than the 60 seconds of the script here, on a busy machine: one of them gave the
  same when it had more time (40 seconds against 25, with the clock of `step_times` in the
  one alone), and the other with fewer turns. At most 4,096 bytes more than with drops
  that free at once, and at most 0.6 MiB more than at 3735328. 240 more on 849cda6: 237 gave
  the results of 3735328 and three ran out of 3 GB there and completed here. None held more
  than with drops that free at once, and none more than 9 KiB above 3735328.
- On 849cda6 the programs of `examples/production_bench` took 0.77 to 1.07 times as
  long as at 3735328 (the fastest of 3 runs, by turns, on a busy machine).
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
  it could hide up to a block, whatever its length: 100,000 kept versions of 8 integers that
  were cut from inside a block held 832,776 KiB, and hold 22,000 now, as many as versions of
  8 integers that were never part of another sequence.
  `a_slice_needs_no_more_than_its_items` holds such programs to 8 MiB more than ones made of
  the items alone. A slice that nothing else holds keeps room in its last block for at most
  four times its items, or for 16 where they are fewer than 4. If it would keep more, it
  gets room for twice as many. Until this version it kept all: 10,000 slices of the last 8
  of 1,024 integers held 82.8 MB, as at 3735328. `a_slice_keeps_no_room_to_spare` compares
  the bytes that a slice asks for and keeps with those of its items alone: where its last
  block is new they are the same.
- **On macOS kept slices can need more**: 277,153 KiB against 267,105 for 20,000 of 740 texts,
  on b94c587, and 277,201 against 267,121 on fc84295. The room to spare that b94c587 took away,
  448 bytes for each, was not the cause: 3,648 bytes and 4,096 are both given as 4,096 there.
  `vmmap` and `heap` say that both programs have the same blocks (40,080 of 4.5 KB and 20,003 of 4
  KB, 254.4 MB in all), and that 11.0 MB lie free between those of the first and 1.1 MB between
  those of the second. The difference of 10,048 KiB is 514 bytes for each slice, and the
  allocator gives out units of 512. That a slice's last block goes where a turn freed a leaf,
  which is one unit longer, is inferred. The test allows for one such unit for each slice on
  macOS, beside the 8 MiB: 9.8 MiB. Slices that kept the 200 places before them would hold 61
  MiB more, by calculation.
- What is left above the rule of one in 16: kept slices of about one to sixteen blocks can each
  take 1/16 more than their items, so a program that keeps more than about 128 MiB of them can
  need more than 8 MiB more.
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
- Freeing costs the steps that come after, by what they allocate: up to about 0.5 ms for an
  append to a sequence that is held once or shared, and 1.4 to 2.0 ms for a slice, which copies up to
  128 KiB, while much waits. The blocks lie apart in memory then.
- Without `std` there is no list, and everything is freed at once as before.
- Not covered: a step at which a check finds too little memory (point 3). Nor is what is
  still one block, which doubles: a text, the value stack and the frames. And the end of a
  run frees all (`todo.step-time-outside-sequences`).
- Without `keep_freed_memory` a step can take longer with glibc. `step_times --planted
  given-back`, the VM without that call, had a drop of 8.7 ms in job 160656256724 and of 4,174
  microseconds at 2^20 in job 160849278271 (522be81), both on Linux. That is so for a library in
  another program.
- With another allocator than those of glibc and macOS, the time of a step is not measured.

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
- **Free a long text at once on every system.** It is the least code. With glibc it takes 0.7 to
  2.2 ms for 64 MiB and 21 to 38 for 1 GiB, where pieces take 23 microseconds at most.
- **Leave the allocator alone.** No second `unsafe` crate, but the step that frees the last
  block before a large free area took time with that area, in the program with a small
  block above it.
- **Look at who owns the parts of a group once, before all of it is freed.** Fewer looks,
  and the first version did so. A value that a group held twice was then freed whole in
  that step, by a call for each level, which ended the process at 150,000 levels.
