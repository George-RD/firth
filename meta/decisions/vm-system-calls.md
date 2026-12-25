---
id: dec.vm-system-calls
nodes: [firth.runtime.vm]
status: accepted
related: [dec.host-languages, dec.vm-host-interface, dec.agent-development-rules]
date: 2026-12-23
---
# The VM reads and sets access control lists through `rustix`

Approved by the coordinating session under the delegation in
`dec.real-software-direction`, 23 December 2026.

## Context

`io.write-file` and `firth build` replace a file by a new one. For nobody to gain
rights the new file needs the old one's group, owner, access control list and
mode, and must lose a list that its directory gives it. Rust's standard library
does all but the lists, and a rename that never replaces a file. The VM had no dependency and forbids `unsafe` code, and
`target-spec.md` asks it to stay dependency-minimal unless a reviewed need is
recorded. This is that record.

## Decision

- (Extended by `dec.run-memory-limit`: the feature `process` too, for `getrlimit`
  and `setrlimit` in `src/runtime/vm/src/memory_limit.rs`.)
- (Extended by `dec.run-memory-limit-macos`: on macOS a crate of our own with `unsafe`
  code for calls that read and for an allocator that counts, which depends on `libc`.)
- The VM uses the crate `rustix`, features `fs` and `std` alone, for five calls:
  `lgetxattr` on the old file; `fgetxattr`, `fsetxattr` and `fremovexattr` on
  the new one, by its descriptor; and `renameat2` with `RENAME_NOREPLACE`, for a
  new file that must not replace one that has appeared meanwhile. All are in `src/runtime/vm/src/replaced.rs`.
- It is a dependency on Linux only, and only of a build with `std`. The library
  without `std` still has none.
- `unsafe_code = "forbid"` stays in the VM's own code. On Linux on x86-64 the
  build holds three crates, `rustix` 1.1.7, `bitflags` 2.13.2 and
  `linux-raw-sys` 0.12.1. `Cargo.lock` pins them and the crates that `rustix`
  names for other systems, and the build uses `--locked`.
- The crates are trusted, and `specs/tcb-boundary.toml` names them. All may be
  used under MIT or Apache-2.0, which `deny.toml` requires.

## Costs

- The first build of the VM fetches the crates, so it needs a network or a
  filled cargo cache. Before, it needed neither.
- Code by others, with `unsafe` in it, is part of the trusted VM. An update of
  `Cargo.lock` is a change to the trusted base and is reviewed as one.
- `firth build` narrowed a program to its owner where `ls` was not GNU's, macOS
  among such systems. It now keeps the mode there, and sees no list, so somebody
  whom only a list of macOS, NFSv4 or SMB kept out can gain. `io.write-file` did
  not look at lists before, so nothing gets worse for it.

## Rejected

- **Ask `ls`** whether there is a list. It needs no crate. But it runs a program
  that the caller's `PATH` names, with the rights of the Firth program; one that
  hangs stops the write; it costs 1.7 ms a write; and it can only say that there
  is a list, not keep it. A 644 file became 600 wherever `ls` was not GNU's.
- **`unsafe` code of our own** for the five calls. No dependency, but the VM's
  code would no longer be free of `unsafe` by the compiler's word, for calls
  that a widely used crate already wraps.
- **Always narrow** a replaced file to its owner. No calls at all, but each
  rewritten 644 file would be taken from all its other readers.

## Not covered

The lists of macOS, of other Unix systems, and of NFSv4 and SMB file systems
(`todo.real-host-limits`).
