---
id: dec.run-memory-limit-macos
nodes: [firth.runtime.vm, firth.toolchain.agent]
status: proposed
related: [dec.run-memory-limit, dec.vm-system-calls, dec.real-software-direction]
date: 2026-12-25
---
# On macOS, and with `--memory`, the VM measures the memory it holds

Proposed. The mechanism, the option and the limits of the promise were decided by the
coordinating session (https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K) before
the work; the record waits for its approval after an independent review.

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
   memory: the footprint of the process on macOS, its resident pages on Linux. The VM
   reads it itself. Without `--memory` Linux stays as `dec.run-memory-limit` has it: 7/8
   of the free memory, as address space, through `setrlimit`, with the same message.
2. **When it is read.** At each check that `src/runtime/vm/src/memory.rs` makes already,
   after 32,768 steps or 7 MiB counted, and before any growth to 1 MiB or more. A write
   of more than 256 bytes into room that was there already is now counted too, and
   one of 1 MiB or more is checked first: real memory is taken when it is written to, not
   when it is allocated. A run ends when what
   it holds and the 16 MiB that a check keeps free do not fit.
3. **What is promised.** A program is stopped and reported before it holds more than
   about 5 % over its limit. It is not promised that it never holds more than the limit:
   the first condition for this work asked for that, and it is not met on macOS 26, whose
   allocator keeps large blocks that were freed. The worst seen there are 1.036 (at
   256 MiB) and 1.009 (at 1 GiB) of the limit for one endless program (`extended`), and on
   macOS 15 1.001 for another (`frag`). No larger margin is kept to hide that. The tests allow 1.05.
4. **`MallocLargeCache=0`.** `firth` sets this variable for the VM it starts, on macOS
   alone, unless the user has set it. macOS 26 then gives large blocks back at once, and
   the worst seen there through `firth run` is 0.987. It changes nothing for `frag` on
   macOS 15. No manual page names the variable, and a later macOS may drop
   it. Then point 3 holds as it does without it: up to 3.6 % over was seen. Nothing rests
   on it. `firth-vm exec` started by hand does not have it, and does not start itself
   again to get it.
5. **The default on macOS.** `firth-vm exec` takes 7/8 of what is free: free pages, those
   that hold files and purgeable ones. Swap, the compressor and inactive memory that
   holds no file are left out. The kernel may answer with numbers up to about a second
   old. The limits of frames and values then go, as on Linux.
6. **`--memory <MiB>`** on `firth-vm exec` and `firth-vm vm-run`, a whole number from 32.
   It replaces the 7/8, up or down. The VM then sets no limit with `setrlimit`, and one
   that the process had already (`ulimit`) still holds. On `vm-run` it holds for the
   production executor. This takes up the option that `dec.run-memory-limit` rejected for
   the time being. `firth run --memory` follows in a change of its own.
7. **Where nothing can be read.** If the free memory or what the process holds cannot be
   read at the start, the counts of 2^20 frames and 2^22 values stay. If what the process
   holds cannot be read, `--memory` is refused (69, and 1 for `vm-run`), since it could
   not be kept. If a later reading
   fails, the run ends as one at its limit, and never goes on without one.
8. **`unsafe` code of our own**, in a crate of its own, `src/runtime/vm/macos-memory`. It
   is compiled for macOS alone, makes two calls that only read (`proc_pid_rusage` and
   `host_statistics64`, with `sysconf` for the size of a page), and depends on `libc`
   0.2.192. `firth-vm` itself keeps `unsafe_code = "forbid"`, and the library without
   `std` keeps no dependency. `dec.vm-system-calls` rejected `unsafe` code of our own
   because a widely used crate already wraps those calls. Here none that fits does (see
   "Rejected"). `libc` marks `mach_host_self` as deprecated in favour of another crate;
   the attribute that allows it stands on that one function, since the other crate would
   be one more to trust for the same call.

## Evidence

All on Apple silicon, on the runners of CI. "Alone" is `firth-vm exec` started by hand,
and "firth" is the VM started by `firth run`, with point 4. The programs are the fifteen
endless ones of `src/runtime/vm/tests/endless/mod.rs` and `frag`, which drops half of
its short texts and goes on with longer ones, each at 128 MiB, 256 MiB and 1 GiB. Every
one of these runs ended with 70 and the message.

| Peak footprint, share of the limit | alone, worst | firth, worst |
|---|---|---|
| macOS 15 (4ada7c7, job 159899916073) | 0.988 | 1.000 (`frag`, 256 MiB) |
| macOS 26 (4ada7c7, job 159899916438) | 1.035 (`extended`, 256 MiB), 1.009 (1 GiB) | 0.987 |

An earlier trial, with the check patched into the VM (474c562, branch
`claude/macos-job`), gave the 1.036 and the 1.001 of point 3, and these:

- One reading of the footprint takes 0.3 to 0.4 microseconds, and one of the free memory
  7 to 12.
- A program that frees nearly half of its memory and takes it again needs a limit of at
  most 1.2 times what it holds, so it is not stopped below 3/4 of the limit.
  `memory_that_was_given_back_can_be_taken_again` tests it.
- 1,100,000 levels end with their result, in at most 0.17 seconds and 43 MiB.

On Linux the fifteen programs, `--memory 128`, held at most 0.91 of the limit in resident
pages. The fastest of 15 runs of three programs that compute took between 3.4 % less and
1.8 % more time than with the VM before this change, and with `--memory` up to 2.3 % more,
which is within the noise.

`src/runtime/vm/tests/held_memory.rs` has the bound of 1.05 and runs on both systems.
`held_memory_planted.py` puts six defects into a copy of the VM, one at a time, and that
test rejects each on both: a limit that is not set, a check that does not look at real
memory, a large growth that is not checked first, a write into room that was there
already and is not counted, a large one that is not checked first, and a file read whole before it is counted.

## Consequences

- Two mechanisms remain, `setrlimit` and the reading. One of them for both systems was
  rejected: `setrlimit` does not work on macOS, and the reading on Linux would change what
  a run may take there, and its message, for no gain. Linux tests what macOS rests on,
  since `--memory` works there.
- Not covered, as before: loading the image (its file is at most 2 MiB), the file of
  arguments (16 MiB) and the answer of `vm-run` (`--max-response`). A file that a program
  reads is now counted before each piece of it is written, where it was read whole first.
- As before, a run may stop with memory left, since a vector that grows doubles, and runs
  that start together are each promised the same 7/8.
- `firth-vm-macos-memory` and `libc` join the trusted base on macOS
  (`specs/tcb-boundary.toml`).
- macOS is tested by a job that blocks nothing, since a runner is not always to be had.
  The ordinary CI on Linux lints the code for macOS, so a change that does not compile
  there is stopped.

## Rejected

- **An allocator that counts.** It is one place for every allocation, but it counts what
  the program asked for and not what the process holds: small values kept among many that
  are dropped keep whole pages in use, and one such program held 2.44 times its limit.
- **`MallocLargeCache=0` as a condition**, with the VM starting itself again to have it.
  It would rest the limit on something undocumented, and cost every direct run a second
  start.
- **A larger margin than 16 MiB**, so that the footprint stays below the limit on
  macOS 26 too. It would take memory from every run for a few per cent in one.
- **The crates `memory-stats`, `libproc` and `sysinfo`.** `memory-stats` reports resident
  memory, which leaves out what macOS has compressed, so it misleads when memory is
  short. `libproc` has the footprint, but its build runs `bindgen` against the SDK of
  macOS. `sysinfo` counts inactive memory as available, which point 5 leaves out, and is
  a large crate.
