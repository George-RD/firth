---
id: dec.run-memory-limit-macos
nodes: [firth.runtime.vm, firth.toolchain.agent]
status: accepted
related: [dec.run-memory-limit, dec.vm-system-calls, dec.real-software-direction]
date: 2026-12-25
---
# On macOS, and with `--memory`, the VM measures the memory it holds

Approved by the coordinating session
(https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K) under
`dec.real-software-direction`, 25 December 2026, after an independent review of 42944d1,
which found the mechanism right and whose findings are in this text.

## Context

`dec.run-memory-limit` makes memory the limit of a run, through `setrlimit`, and leaves
macOS with 2^20 frames, 2^22 values and no limit of memory
(`todo.run-memory-limit-elsewhere`). `setrlimit` cannot do it there. macOS has enforced
a limit of address space since version 12, but refuses one below the present size of the
process's map, which on Apple silicon is hundreds of GB. The lowest it took on the
runners of CI was 401,126 MiB on macOS 15 (job 159767172526) and 425,130 MiB on macOS 26
(job 159767172506).

## Decision

1. **What is limited.** On macOS, and wherever `--memory` is given, the limit is on real
   memory, which the VM reads itself: the pages of the process that are resident or
   swapped out on Linux, and on macOS the larger of its footprint and of what it has
   allocated (point 4). Without `--memory` Linux stays as `dec.run-memory-limit` has it:
   7/8 of the free memory, as address space, through `setrlimit`, with the same message.
2. **When it is read.** At each check that `src/runtime/vm/src/memory.rs` makes already,
   after 32,768 steps or 7 MiB counted, and before any growth to 1 MiB or more. A write
   of more than 256 bytes into room that was there already is now counted too, and one of
   1 MiB or more is checked first: real memory is taken when it is written to, not when
   it is allocated. A run ends when what it holds and the 16 MiB that a check keeps free
   do not fit.
3. **What is promised on macOS.** Two numbers are watched: what macOS charges the process
   for, and what the VM has allocated. A program is stopped and reported before the larger
   one passes the limit by more than about 5 %. One case is not covered: a program that
   drops many values and keeps a few small ones among them can hold whole pages that
   neither number shows. In the worst case measured, a process held 2.9 times the
   most that had been counted at any time before, and more rounds would hold more (see "Consequences"). The worst of the two
   numbers seen in programs is 1.000 of the limit. The tests hold the footprint to 1.05.
   They bound what is allocated only by a number of steps, at about 1.6 times the limit.
4. **What the VM has allocated is counted**, by an allocator that passes every call on to
   the system's and adds up the sizes. This replaces the earlier condition of the design
   review that the crate of point 8 has no allocator; the coordinating session changed it
   after the measurements below. A size above 32 KiB counts as whole pages of 16 KiB,
   which is what the allocator gives such a block: a text of 33,000 bytes takes 48 KiB.
   The footprint alone is no limit. The system's allocator gives the pages of freed blocks
   back with `MADV_FREE_REUSABLE`, which takes them off the footprint, and for most sizes
   it never says that it uses them again (`MADV_FREE_REUSE`), so the kernel does not
   charge for them again (`mvm_madvise_free` and `xzm_madvise` in Apple's libmalloc). A
   program that drops memory and takes it again then had up to 5.3 times its limit
   allocated, and did not stop. The count alone is no limit either: it misses pages held
   by small blocks, which the footprint has unless they were given back before.
5. **The default on macOS.** `firth-vm exec` takes 7/8 of what is free: free pages, those
   that hold files and purgeable ones. Swap, the compressor and inactive memory that
   holds no file are left out. The kernel may answer with numbers up to about a second
   old. The limits of frames and values then go, as on Linux.
6. **`--memory <MiB>`** on `firth-vm exec` and `firth-vm vm-run`, a whole number from 32.
   It replaces the 7/8, up or down. The VM then sets no limit with `setrlimit`, and one
   that the process had already (`ulimit`) still holds. On `vm-run` it holds for the
   production executor. This takes up the option that `dec.run-memory-limit` rejected for
   the time being. `firth run --memory` passes it on, for a program and for a word on a
   stack, and the message at the limit names it in both. For a word on a stack
   and a VM given with `--vm` it says that this is the most, since that VM can set less.
7. **Where nothing can be read.** If the free memory or what the process holds cannot be
   read at the start, the counts of 2^20 frames and 2^22 values stay. If what the process
   holds cannot be read, `--memory` is refused (69, and 1 for `vm-run`), since it could
   not be kept. If a later reading fails, the run ends as one at its limit, and never goes
   on without one. On Linux `a_reading_that_fails_ends_the_run` tests that and the
   refusal, with too few file descriptors to read. That the counts stay on macOS is not
   tested.
8. **`unsafe` code of our own**, in a crate of its own, `src/runtime/vm/macos-memory`. It
   is compiled for macOS alone, and depends on `libc` 0.2.192. It has two calls that only
   read (`proc_pid_rusage` and `host_statistics64`, with `sysconf` for the size of a page)
   and the allocator of point 4, whose four functions call Rust's `System` with what they
   were given. Since 26 December 2026 it also gives the end of a long text back, page by page,
   with `mmap` (`dec.sequence-blocks`), and the count of point 4 leaves those pages out.
   A test of that crate, which passes on macOS (run 52000537457, a9fa75d), checks the count, the
   footprint and the bytes that are left.
   `firth-vm` itself keeps `unsafe_code = "forbid"`, and the library without
   `std` keeps no dependency. `dec.vm-system-calls` rejected `unsafe` code of our own
   because a widely used crate already wraps those calls. Here none that fits does (see
   "Rejected"). `libc` marks `mach_host_self` as deprecated in favour of another crate;
   the attribute that allows it stands on that one function, since the other crate would
   be one more to trust for the same call.
9. **What `firth` knows on macOS.** For a word on a stack `firth` chooses the limit, and
   macOS does not tell it what is free. It asks the VM, with `firth-vm free-memory`, and
   gives `vm-run` 7/8 of that as `--memory`, in whole MiB. Where the VM has no such command
   the counts stay. On Linux `firth` reads the numbers itself, as before. Since 25 December
   2026 it asks for the size of an answer too (`dec.run-memory-limit`, "Amendment").

## Evidence

All on Apple silicon, on the runners of CI, from the branch `claude/macos-job`.

- **The footprint misses memory that is used again.** A C program wrote a pattern to
  384 MiB, freed it, took 192 MiB again with a new pattern and kept it, six times, and
  read all of it back at the end. It then held 1,152 MiB. In blocks of 16 MiB the
  footprint was 2 MiB on macOS 15, in blocks of 100 KiB 452 MiB, and in blocks of 512
  bytes to 20 KiB it was right. On macOS 26 it was 909 to 1,060 MiB in blocks of
  512 bytes to 20 KiB, and with `MallocLargeCache=0` it was 7 to 49 MiB in all blocks
  from 512 bytes to 1 MiB (3b202bf, jobs 159958051009 and 159958051379).
- **With the footprint alone** a program that fills 40 MiB, drops them and keeps 20, in a
  loop, had up to 4.0 times its limit of 128 MiB allocated on macOS 15. On macOS 26 it was 1.25
  times, but with `MallocLargeCache=0`, which `firth` was to set, 5.3 times when its
  steps ended (the same jobs).
- **With the larger of the two** 29 programs, at 128 MiB, 256 MiB and 1 GiB, with
  `MallocLargeCache=0` and without, ended at their limit or with their result, but for
  one, `large`, which ran out of steps at 1 GiB, at 0.56 to 0.60 of the limit, and shows
  nothing there. The larger of footprint and allocated bytes was at most 1.000 of the
  limit (f5ef459, jobs 159996643968 on macOS 15 and 159996644513 on macOS 26). They are
  the fifteen endless ones of `src/runtime/vm/tests/endless/mod.rs`, eleven that use
  memory again, two made of short texts of which a few are kept, and one that writes into
  spare room of texts of 1 MiB. Sizes were then counted to 16 bytes, not to pages.
- **A block above 32 KiB takes whole pages.** The same C program kept every block. In
  blocks of 33,000 bytes that held 1,152 MiB it had 1,716 MiB of pages in use on macOS 15:
  1.49 times the larger of the footprint and the bytes asked for. With such sizes counted
  as whole pages it is at most 1.00, and so for eight other sizes from 32,769 bytes to 16 MiB,
  with `MallocLargeCache=0` and without, on macOS 15 and 26 (6e6cb66, jobs 160035963788
  and 160042235661).
  The unit test of the count in `macos-memory/src/lib.rs` tests it. A program of large
  texts (`the_pages_of_a_large_text_count`) ends at its limit of 128 MiB too, but shows
  less. It ran 20 times with whole pages not counted (3575516), where at most 93 MiB
  counted as allocated, too little to end it. On macOS 26 the footprint reached 113 MiB
  and ended it each time, and only its second run, with `MallocLargeCache=0`, showed the
  defect (job 160116026023). On macOS 15 the footprint stayed at 104 MiB in 18 rounds,
  was 109 in one, and 117 in one, which ended the run (job 160116025688).
- **The count costs little**: by the fastest of 15 runs, four programs took between 5 %
  less and 3 % more user time, and one that makes many small quotations 3 to 6 % more (the
  same jobs).
- One reading of the footprint takes 0.3 to 1.0 microseconds (jobs 159958051009 and
  159958051379), and one of the free memory 3 to 12 (jobs 159767172526 and 159767172506).
- A program that frees nearly half of its memory and takes it again needs a limit of at
  most 1.15 times what it holds, so it is not stopped below 3/4 of the limit.
  `memory_that_was_given_back_can_be_taken_again` tests it.
- 1,100,000 levels end with their result, in at most 0.17 seconds and 43 MiB (474c562).

On Linux the fifteen programs, `--memory 128`, held at most 0.91 of the limit in resident
pages. The fastest of 15 runs of three programs that compute took between 3.4 % less and
1.8 % more time than with the VM before this change, and with `--memory` up to 2.3 % more,
which is within the noise. The allocator is not compiled there.

`src/runtime/vm/tests/held_memory.rs` has the bound of 1.05 and runs on both systems.
`held_memory_planted.py` puts defects into a copy of the VM, one at a time, which a test
must reject. Three are for both, and that test rejects them: a limit that is not set, a
check that does not look at real memory, and a file read whole before it is counted. Two
are for macOS: the footprint alone, and a large block that counts without the rest of its
last page. Unit tests reject these, since the footprint can end a run in place of the
count: `memory_that_is_allocated_and_not_written_is_held` in `src/memory_limit.rs`, and
that of the count in `macos-memory/src/lib.rs`. Four are for Linux, for that test again: a failed reading that is taken for one that fits, a large growth that is not
checked first, a write into room that was there already and is not counted, and a large
one that is not checked first. On macOS room is counted when it is made, so the last three
hardly matter there, and the test does not see them on macOS 15.

## Consequences

- Two mechanisms remain, `setrlimit` and the reading. One of them for both systems was
  rejected: `setrlimit` does not work on macOS, and the reading on Linux would change what
  a run may take there, and its message, for no gain. Linux tests what macOS rests on,
  since `--memory` works there.
- Not covered, as before: loading the image (its file is at most 2 MiB); the arguments,
  whose file is at most 16 MiB but which took up to 466 MiB in memory when nearly all of
  them were empty or one byte long; and the request of `vm-run` (`--max-request`) and its
  answer (`--max-response`). Nor is the room that dropping a value takes for the list of
  what is still to be dropped. It is given back at once and hardly written to: in one run
  the allocated bytes were 1.32 times the limit for that time, and the resident ones 0.72.
  A check that takes only the room needed was rejected: near the limit a long list would
  be copied again for each value dropped. A file that a program reads is now counted
  before each piece of it is written, where it was read whole first.
- **Not covered on macOS:** pages that small blocks hold and that are not charged again.
  Rounds that filled 384 MiB with blocks of 48 to 4,096 bytes, freed them and then kept
  one of 4, 16 or 64 held at most 1.02 times the most that was allocated or charged
  before. But where the blocks were of another size in each round, so that no hole could
  be used again, it was 2.9 times after six rounds on macOS 15, and more rounds would
  hold more. On macOS 26 it was within what was charged, unless `MallocLargeCache=0` was
  set (8883cbc, jobs 159978885981 on macOS 15, which was cancelled after these lines, and
  159978887917 on macOS 26). Such a program can use more of the machine than its limit says
  (`todo.macos-uncharged-pages`).
- As before, a run may stop with memory left, since a vector that grows doubles, and runs
  that start together are each promised the same 7/8.
- `firth-vm-macos-memory` and `libc` join the trusted base on macOS
  (`specs/tcb-boundary.toml`).
- macOS is tested by a job that blocks nothing, since a runner is not always to be had.
  It stays so when `firth run --memory` lands.
  The ordinary CI on Linux lints the code for macOS, so a change that does not compile
  there is stopped.

## Rejected

- **`vm-run` choosing its own limit** where it is given none, in place of the question. It
  is one start of the VM less, but the limit is then unknown to `firth`, whose message
  names it, unless every answer of `vm-run` carries it.
- **An allocator that counts, as the only measure.** It counts what the program asked for
  and not what the process holds: small values kept among many that are dropped keep
  whole pages in use, and one such program held 2.44 times its limit (on Linux).
- **`malloc_zone_statistics` instead of the count.** It is one more call that only reads,
  and closes the gap as well. But it takes the locks of the allocator, and on macOS 26 it
  walks every piece of 16 KiB or more: 1 to 2 milliseconds for each GiB, at each check. A
  program with 1 GiB of texts took half as long again. On macOS 15 it takes 3
  microseconds, but up to a millisecond with small blocks.
- **The resident size**, or the footprint and the reusable pages together. Both need one
  call and miss nothing, but they count freed pages until the system is short of memory.
  Programs that free half of their memory and take it again were stopped even with 1.5
  times what they held.
- **`MallocLargeCache=0`**, set by `firth` for the VM. It was meant to make macOS 26 give
  large blocks back at once, and took the worst footprint there from 1.036 of the limit to
  0.987. But it makes the footprint miss far more of what is used again, and with the
  count the worst is 1.000 without it.
- **A larger margin than 16 MiB**, for what is not covered. It would take memory from
  every run and still not bound it.
- **The crates `memory-stats`, `libproc` and `sysinfo`.** `memory-stats` reports resident
  memory, which leaves out what macOS has compressed, so it misleads when memory is
  short. `libproc` has the footprint, but its build runs `bindgen` against the SDK of
  macOS. `sysinfo` counts inactive memory as available, which point 5 leaves out, and is
  a large crate.
