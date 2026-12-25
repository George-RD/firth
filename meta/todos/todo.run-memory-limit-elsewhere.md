---
node: firth.runtime.vm
status: done
created: 2026-12-23
---

# On macOS memory is not the limit of every run

## Goal

An ordinary run has no fixed depth cap on any system `firth` is built for (row R4 of
`docs/roadmap.md`). On Linux its limit is memory (`dec.run-memory-limit`). On macOS it was
2^20 frames and 2^22 stack values.

## Acceptance criteria

- On macOS a recursion of 1,100,000 levels that is no tail call ends with its result
  under `firth run`, on a stack and as a program.
- An endless recursion ends there with status 70, a message that names the limit,
  and what was written before, and does not use up the memory of the machine. A limit
  of address space does not do it. macOS has enforced one since version 12, but
  `setrlimit` refuses a value below the present size of the process's map, which on
  Apple silicon is hundreds of GB. So this needs a measure of the memory the VM really
  holds, as `--memory` has it. From Apple's source: `vm_map_enter` and
  `vm_map_set_size_limit` in `osfmk/vm/vm_map.c`, and `RLIMIT_AS` in
  `bsd/kern/kern_resource.c`, of xnu-8019.41.5 (xnu-7195.141.2 has no such limit). Seen on the runners of CI, on the branch
  `claude/macos-job`: the lowest limit accepted was 401,126 MiB on macOS 15 (job
  159767172526) and 425,130 MiB on macOS 26 (job 159767172506), `ulimit -v 6000000` gave
  "Invalid argument", and with the lowest limit and 1 GiB more, `malloc` failed after
  0.7 to 1 GiB on macOS 15, but on macOS 26 a process still got the 3 GiB it asked for
  in blocks of up to 40,000 bytes.
- `firth run --memory <MiB>` sets the limit on both systems, and the messages name it.
- What a program can hold beyond its limit in pages that are not charged again is
  bounded, or the decision says why it is left. (Moved to `todo.macos-uncharged-pages`.)
- A test on that system shows both, through `firth run`.

## Outcome

Met (`dec.run-memory-limit-macos`). `firth-vm exec` measures what it holds, and for a word
on a stack `firth` asks the VM how much is free. `firth run --memory` works on both
systems. The step "Run to the limit of memory" of `.github/workflows/macos.yml` runs the
two cases, on a stack and as a program. What stays open is that a program which keeps a few
small values from many large lists can hold more than its limit on macOS
(`todo.macos-uncharged-pages`).

## For the pull request of the roadmap's rows

Rows R4 and R5 of `docs/roadmap.md` still say that a run on macOS stops at 2^20 frames
or 2^22 stack values and that its memory is not limited. That is no longer so. The rows
are corrected in a pull request of their own (rule 1 of `AGENTS.md`).
