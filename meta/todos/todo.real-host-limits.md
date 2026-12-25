---
node: firth.runtime.vm
status: open
created: 2026-12-22
---

# What the real host does not do, or does without saying so

## Goal

A program run with `firth run` meets no limit or loss on the real host that it
is not told about. Row R2 of `docs/roadmap.md` names most of
these gaps, which `todo.world-io` left open. `target-spec.md`, "Real host", describes each.

## Acceptance criteria

Each item is done when the gap is closed with a test, or when a decision record
accepts it for good and the row says so.

- **Memory.** `io.read-file` and `io.read-all` hold the whole contents, and
  `io.read-line` a whole line, with no limit of their own. Input that
  never ends stops the run at its memory limit, with a message (`dec.run-memory-limit`,
  `dec.run-memory-limit-macos`). Where the system does not say how much memory is free, or
  takes no limit, a run without `--memory` has no memory limit of its own, and can go
  on until the machine's memory is used up. A program can
  read input in parts, or a stated limit ends the run with a message.
- **Host errors.** The kernel and the reference have no `host-error`, so
  agreement is claimed only for a run whose host does not fail
  (`dec.vm-host-interface`). Either the model gains failure, or the record
  accepts that it has none. A program cannot report one either: `io.read-file`
  leaves `false` when it cannot read, but `io.read-all` leaves no flag, and that
  of `io.read-line` says only whether there was input left. So when standard input
  is a directory, `firth run` stops `examples/tools/count` with status 74 before
  it prints the counts of the files it has read.
- **Streams closed before the start.** Rust's start-up opens the null device in
  their place. What `firth run` writes to a closed standard error is lost and it
  exits 0; `firth-vm exec` loses both streams so. `firth run` ends with 141 when
  standard output is closed. Telling needs code that runs before Rust's runtime,
  which the crate's `forbid(unsafe_code)` rules out, or a test in the shell
  script of `firth run`, as standard output has. Standard input closed before
  the start reads as empty.
- **`io.write-file`.** It does not `fsync`, loses extended attributes other than
  a POSIX access control list, and a killed run can leave
  `.firth-<process>-<n>.tmp`. A replaced file lets nobody but its owner do more than
  before; where the group, the owner or the list cannot be kept, some lose
  rights, and nothing says so. An owner or group shown as 65534, for those the
  system cannot name, is never kept, also where it is the real `nobody` or
  `nogroup`. Permissions that are taken away between the last
  look at the old file and the rename are given back. A file that may be written in a directory that may not gives
  `false`. A device, a pipe, or the file a standard stream is open on is written
  directly, so `false` can follow some of the bytes; in the reference a write
  that gives `false` changes nothing (`State.writeFile_failed`).
- **Other access control lists.** macOS and other Unix systems keep lists in ways
  of their own, and so do NFSv4 and SMB file systems on Linux. `io.write-file` and
  `firth build` neither read nor keep them, so whoever such a list kept out of
  the old file can use the new one, and whoever it let in may not. Done is a
  test on macOS, and one on NFSv4, that nobody gains, or a decision that accepts
  it. Neither was tried.
- **macOS.** Its job in CI (`.github/workflows/macos.yml`) runs the VM's tests and
  `firthCliTest`, and blocks nothing. Not covered there: the programs that
  `src/diffharness/worlds.py` generates; the cases of the tools `count`, `csv`,
  `inventory` and `json` (`examples/tools/`), and `examples/programs/data.cases.json`,
  `calc`'s `deep.cases.json`, and those of `stdlib/`, but for `decimal`, and of
  `examples/library/`, which passed in trials of 24 December 2026 (c2d0d16, job
  159767171998, and 1a37d14, job 159782308874) and have not run there since; the cases of `greet`, `greet-twice` and
  `word-count` in `examples/io/` and of `examples/mvp/choose-increment`, which have never
  run there; and `/dev/fd/<n>` for another descriptor that is open on a file.
- **Names.** Two names can stand for one file (`f` and `./f`, a link), so a
  write to one changes the other. In the reference they are two files. Another hard
  link to a file that is replaced keeps the old contents.
- **Other processes.** They can change a file between two calls. In the
  reference only the program does.
- **Permissions.** A file that cannot be read stays so after `io.write-file`,
  and a new file gets its mode under the umask, which can make it unreadable or
  read-only. The reference can read and write both afterwards.
- **Arguments.** Where there is no `/proc/self/cmdline`, such as on macOS,
  `firth run` refuses an argument that is not UTF-8 or holds U+FFFD (64), and
  the campaign leaves those cases out of its real-host comparison there.
- **Comparison.** The campaign compares `firth run` with the oracle on what a
  new directory can hold. Links, pipes and devices have examples only
  (`tests_host_real.rs`), and a full disk has none for `io.write-file`.
