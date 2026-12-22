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
  `io.read-line` a whole line, with no limit of their own. `/dev/zero` ends in a host error or a kill. A program can
  read input in parts, or a stated limit ends the run with a message.
- **Host errors.** The kernel and the reference have no `host-error`, so
  agreement is claimed only for a run whose host does not fail
  (`dec.vm-host-interface`). Either the model gains failure, or the record
  accepts that it has none.
- **Streams closed before the start.** Rust's start-up opens the null device in
  their place. What `firth run` writes to a closed standard error is lost and it
  exits 0; `firth-vm exec` loses both streams so. `firth run` ends with 141 when
  standard output is closed. Telling needs code that runs before Rust's runtime,
  which the crate's `forbid(unsafe_code)` rules out, or a test in the shell
  script of `firth run`, as standard output has. Standard input closed before
  the start reads as empty.
- **`io.write-file`.** It does not `fsync`, loses access control lists and
  extended attributes, gives the old group's permissions to the new file's
  group where the two differ, and a killed run can leave
  `.firth-<process>-<n>.tmp`. The new file belongs to whoever runs the program;
  where that changes the owner or the group, the set-user-ID and set-group-ID
  bits are dropped. A file that may be written in a directory that may not gives
  `false`. A device, a pipe, or the file a standard stream is open on is written
  directly, so `false` can follow some of the bytes; in the reference a write
  that gives `false` changes nothing (`State.writeFile_failed`).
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
