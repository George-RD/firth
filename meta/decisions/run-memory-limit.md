---
id: dec.run-memory-limit
nodes: [firth.runtime.vm, firth.toolchain.agent]
status: accepted
related: [dec.real-software-direction, dec.vm-system-calls, dec.firth-test-limits]
date: 2026-12-23
---
# Memory, and not a number of calls, limits an ordinary run

Approved by the coordinating session
(https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K) under
`dec.real-software-direction`, 24 December 2026, after the independent review of
9b01fbc.

## Context

Row R4 of `docs/roadmap.md` asks that an ordinary run have no fixed step or depth
cap. `firth run` stopped at 2^20 frames and 2^22 stack values, and a word on a stack
also at 100,000 steps unless `--fuel` gave more, up to 1,000,000, and at 60 seconds.
The two counts were a safety net: an endless recursion ended at them within half a
second. Text and quotations had no limit, so a program could still use up the
machine, or end the VM with an abort that lost its buffered output.

## Decision

1. `firth run` has no limit of steps unless `--fuel` gives one, and none of time, for
   a word on a stack, a program and a built file. An endless loop that needs no more
   and more memory runs until it is interrupted.
2. It has no limit of frames or stack values. Its limit is memory: 7/8 of what is
   free when it starts (`MemAvailable`, and what control groups of version 1 and 2
   leave, with the files the kernel caches counted as free), or the limit of address
   space or of data that the process has already, if that is lower. The eighth is for
   other programs while one run lasts; nothing is reserved. `firth-vm exec` sets
   the limit on itself with `setrlimit`, so it holds without `firth` too. For a word
   on a stack `firth` sets it.
3. A run that needs more ends as a limit, with status 70 and a message that names the
   limit, its size and how to change it. What the program wrote before is written
   out. A file is replaced by a rename, so one is whole, old or new. A fault and the
   program's own status are as before. Three cases differ. A final stack of a word that
   needs more memory to print than the run had is a tool failure (69). An image too
   large for the memory ends the VM before the program starts, with Rust's own
   message. With `--vm` or `$FIRTH_VM` the message for a word on a stack gives neither
   the size nor how to change it, since that VM may have a limit of its own. Apart from
   the run's own memory, an answer of a word on a stack larger than 1/320 of the memory
   that `firth` itself can still take is a tool failure (69), since `firth` needs many
   times the size of an answer to read it; where the system does not say how much
   memory is free, the limit is 64 MiB. The share is measured, not derived: under a
   `ulimit` an answer below it could still end `firth` itself with status 1, though none
   tried did. (The share, and the statement that none did, are changed by
   "Amendment, 25 December 2026" below.)
4. No small allocation, which Rust cannot let fail, meets the end of the memory: each
   one whose size a program chooses during the run can fail and is counted, and after
   32,768 steps or 7 MiB counted the VM checks that 16 MiB can still be had
   (`src/runtime/vm/src/memory.rs` has the argument, and checks its numbers when it
   is compiled). Loading the image comes before this and is not covered.
   (`dec.sequence-blocks`, proposed on 26 December 2026, amends this: a check that finds
   too little first frees what the program let go of, and has free memory given back.)
5. (Changed for macOS, and `--memory` added, by `dec.run-memory-limit-macos`.)
   Where the system does not say how much memory is free, or the limit
   cannot be set, the counts of 2^20 frames and 2^22 values stay, and the memory is not
   limited. Linux and macOS say it.
6. `vm-run` keeps the two counts by default for its other callers. In `firth test` a
   case that memory ends stays a tool failure (`dec.firth-test-limits`). `firth test`
   now counts control groups of version 1 and the limits of `ulimit -v` and `-d` too,
   which amends point 3 of `dec.firth-test-limits`.

## Amendment, 25 December 2026: the size of an answer

This changes the last two sentences of point 3. It is made under the delegation in
`dec.real-software-direction`. The coordinating session agreed to the share on these
conditions:

- The peak of `firth` is measured with the answer's text, the parsed value and the printed
  one alive together, on the worst shapes, and is stated here for each byte of an answer.
- The share leaves room for that peak with a margin: at least 2 for 1/100 on Linux, and at
  least 1.5 for the least that an answer may have on macOS, for a VM that works.
- A reader that needs what the one before needed fails a test.
- Whatever limit then ends such a run ends it with a message and status 69 or 70. (What was
  tried is below, "Under a `ulimit`", with what is known to be outside this.)
- Point 3 is amended by a dated section that says what changed and why.
- The approval holds only once an independent reviewer has agreed.

Approved by the coordinating session
(https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K) under
`dec.real-software-direction` on 25 December 2026, with the conditions as worded here, after
the independent review of fff5ddc.

**What holds now.** An answer of a word on a stack may have

- 1/100 of the memory that is free, or 1/320, as before, of what a `ulimit` leaves `firth`
  itself, whichever is less.
- Where the system says neither (macOS), `firth` asks the VM what is free, as it does for
  the limit of the run (`dec.run-memory-limit-macos` point 9), and an answer may have
  1/100 of that. It may have at least the 64 MiB that it had before, as long as they are
  no more than 1/75 of what is free, and 1/75 where they are more.
- Where the VM does not say it either, it may have 64 MiB.

**Why.** `firth` read an answer by recursion, and made several copies of it. That took up
to 118 bytes for each byte of the answer, and a value 2,500,000 levels deep, an answer of
20 MB, ended `firth` with a stack overflow and no result. It now reads and checks one in
loops that keep what is open on the heap, and writes the printed form in pieces of about
64 KiB, so it never holds all of that. So the depth has no cap but memory, and the share
can be larger. All checks of an answer come before the first piece is written.

**The peak.** This is the most that `firth` held at any time, less the 80 MB or so that it
holds for a small answer, for each byte of the answer. The answer's bytes, the value read
from it and what is printed from that are in it, as far as they are alive together. A
stand-in VM gave the answers, on Linux, 25 December 2026:

| Answer | Before, 17 MB | Now, 17 MB | Now, 67 MB |
| --- | --- | --- | --- |
| A: a record with a field of 30 sequences inside each other, which hold the record again, with an empty sequence beside each (`[X,[]]`) | 109 | 37 | 39 |
| A, refused for a wrong value at the bottom, or shown at a trap | | 37 | 39 |
| B: the same record without the empty sequences | 92, then a stack overflow | 30 | 33 |
| 8 bytes a level (`record Nest { k:Seq Nest }`) | 118 | 30 | 32 |
| `0` in 20 sequences, one in the other, many times | 96 | 24 | 24 |
| `[-1]`, many times | 87 | 24 | 23 |
| `-1`, many times | 32 | 20 | 21 |
| `"a"`, many times | 78 | 19 | 21 |
| `[0]`, many times | 98 | 15 | 17 |
| a text that is not UTF-8, as its bytes | 54 | 10 | 11 |
| one text of U+007F, which is printed as six characters each | 60 | 4 | 4 |
| one text, plain, or all escapes, U+0080 or U+2028 | 50 | at most 6 | |
| from a VM that does not work: arrays inside each other as the `kind` of a value | | 25 | 25 |

A is the worst that was found, of about sixty shapes, printed, refused and shown at a trap.
At 88 MB it took 39 too, and B took 36 at 72 MB. So 1/100 leaves 2.5 times the worst that
was found, and 1/75 leaves 1.9 times. This is measured, not proved, and another shape may
take more.

On macOS 15 and 26 the peak was measured only for an earlier version (38aafa8), which still
held the whole printed form: B took 32 and 37 at 17 and 36 MB, refused 40 and 41, and `Nest` 30 and
34 (jobs 160219156757 and 160219156363 on `claude/macos-job`; the script printed
1,024 times that, since macOS gives a peak in bytes where Linux gives KiB). Answers of
63 MB were refused there, with 3.6 to 3.9 GB free. That version took on Linux what it took
on macOS, to about one byte. The CI job of ba01658 (160326627452) passed `firthCliTest` on macOS
15: A and `[0]` many times, 8 MB each, were read, checked and printed without `ps` showing
more than 440 MiB, which is about 48 bytes for each byte. `ps` gives what is held at the
moment, so a short peak can be missed, and the test forgives one in the first second. So the 1.9 is still expected there and not measured.

`firthCliTest` checks on both systems that two answers of 8 MB, A and `[0]` many times, are
read, checked and printed within about 48 bytes for each byte. The reader before was not.

**Under a `ulimit`** the limit is on address space, and there the allocator (mimalloc)
reserves 1 GiB more for each block of some tens of megabytes that finds no room in what it
has. At 1/100 of what was left, an answer of 13 MB of zeros ended `firth` with "INTERNAL
PANIC: out of memory" and status 1. At 1/320 two others did, before this change too: a text
of the byte 255 and 8,400,000 zeros under `ulimit -v 9000000`, since Lean's printer of `Json`
copies every array it prints, and a text of 7,100,000 characters U+007F under `ulimit -v
5600000`, since its printed form is six times the answer and was held as a whole. `firth` now
reads an answer into room that is made once, decodes a long text in pieces, and holds
neither copy. Both programs, and the second one's text at a trap, are in `firthCliTest`.

What was tried: seventeen shapes, among them texts that grow when printed (U+007F, U+0080,
U+2028, quotes and control characters), sizes just past powers of two and halfway to the
next, from 3.5 to 62 MB under `-v` and to 40 MB under `-d`, each under a limit that just let
it through; and eight shapes at the largest size allowed, for 45 limits upwards from the
least at which `firth` starts. Every size and shape tried was printed with status 0, or
refused with a message and 69 where the limit did not allow it. This says nothing of others.

What is known to be thin or outside this:

- `firth` starts with about 1.1 GB left at the least, and an answer may then have 3.4 MB. The
  first GiB is reserved however small the answer is, so for the smallest answers 1/320
  leaves little room in address space. A copy of `firth` that refuses no answer for its size
  printed U+007F, U+0080 and quotes of 15 to 55 MB with 80 bytes left for each byte, and A
  with 80 to 110.
- Below about 4.5 GB of `ulimit`, `firth` does not start: it ends with an abort, status 134,
  and "failed to create thread", whatever the program ("Consequences").

**Rejected.** A larger native stack: that is one line, but it only moves the depth, and R4
asks for no cap. One share for both kinds of limit: 1/320 refuses answers that fit, and
1/100 can end `firth` under a `ulimit`. A smaller share under a `ulimit`, or one that counts
the printed size, in place of printing in pieces: less code, but it refuses answers there
for copies that nobody needs.

**What is left.** `firth test` reads an answer in the same way, but the reference and the
comparison still go into a value by recursion, so a result some millions of levels deep
ends it with a stack overflow (`todo.firth-command`).

## Consequences

- An endless recursion takes longer to end, and takes real memory: 16 seconds and
  8.2 GB on a busy container with 16 GB, of which it could have 12.5 GiB, where it
  took under half a second. Both numbers grow with the machine.
- The limit is on address space. A run may be stopped with some memory left, since a
  vector that grows doubles.
- Memory that others take after the start is not seen beyond the eighth.
- `firth` itself takes about 4.5 GiB of address space, for the stacks of Lean's
  threads, so `ulimit -v` or `ulimit -d` below that ends it at its start. The VM alone needs about
  20 MiB and what its image takes; a control group limits both.
- Runs that start together are each promised 7/8 of the same memory, so two endless
  recursions can together use up the machine. The system then kills a process, usually one of the runs: status 137,
  no message, and buffered output is lost. Whoever runs programs unattended or side by
  side gives `--fuel` or a limit for each.
- An endless loop that is interrupted loses output not yet handed over, up to 64 KiB.
- `rustix` is used with its feature `process` too, for `getrlimit` and `setrlimit`.
  No crate is added.

## Alternatives rejected

- **A larger constant.** One line, but the same wall further on, against R4's words,
  and no protection on a machine smaller than the constant assumes.
- **A smaller share, such as 1/4.** It is safer when several runs go on at once, but
  it only moves the number of runs that is too many, and a program that needs more
  would stop on a machine that has the memory, which is what R4 forbids.
- **`ulimit` in the shell script of `firth` alone.** No system call in the VM, but
  `firth-vm exec` by itself would have no limit.
- **A count of bytes in the VM.** It would work on every system, but it misses
  whatever is not counted, so every allocation of the VM would have to be.
- **An option `--memory`.** A control group limits `firth` and the VM, and `--vm`
  with a script that sets `ulimit -v` limits the VM alone. `ulimit -v` on `firth`
  itself works only above about 4.5 GiB. It can be added later without changing this
  decision.
