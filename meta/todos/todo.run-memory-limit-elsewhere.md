---
node: firth.runtime.vm
status: open
created: 2026-12-23
---

# Memory is the limit of a run on Linux only

## Goal

An ordinary run has no fixed depth cap on any system `firth` is built for (row R4 of
`docs/roadmap.md`). On Linux its limit is memory (`dec.run-memory-limit`). Where the
system does not say how much memory is free, as on macOS, a run still stops at 2^20
frames or 2^22 stack values, and its memory is not limited.

## Acceptance criteria

- On macOS a recursion of 1,100,000 levels that is no tail call ends with its result
  under `firth run`, on a stack and as a program.
- An endless recursion ends there with status 70, a message that names the limit,
  and what was written before, and does not use up the memory of the machine. A limit
  of address space does not do on every version. macOS has enforced one since version 12, but
  `setrlimit` refuses a value below the present size of the process's map, which on
  Apple silicon is hundreds of GB. So this needs a measure of the memory the VM really
  holds. From Apple's source: `vm_map_enter` and `vm_map_set_size_limit` in
  `osfmk/vm/vm_map.c`, and `RLIMIT_AS` in `bsd/kern/kern_resource.c`, of xnu-8019.41.5
  (xnu-7195.141.2 has no such limit). Seen on the runners of CI, on the branch
  `claude/macos-job`: the lowest limit accepted was 401,126 MiB on macOS 15 (job
  159767172526) and 425,130 MiB on macOS 26 (job 159767172506), `ulimit -v 6000000` gave
  "Invalid argument", and with the lowest limit and 1 GiB more, `malloc` failed after
  0.7 to 1 GiB on macOS 15, but on macOS 26 a process still got the 3 GiB it asked for
  in blocks of up to 40,000 bytes.
- A test on that system shows both.
