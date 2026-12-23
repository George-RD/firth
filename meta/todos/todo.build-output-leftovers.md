---
node: firth.toolchain.agent
status: open
created: 2026-12-22
---

# What `firth build` does not guard when it replaces a built program

## Goal

Replacing a built program never lets anybody read or write it who could not
before, never waits for another process, never loses another process's file and
leaves no other file behind. What is open below keeps this from being true.
The code is `writeProgramFile` in `src/agent/Firth/Cli/Pipeline.lean` and
`firth-vm write-replacement` (`src/runtime/vm/src/replacement.rs` and `replaced.rs`).

## Done

Each has a test in `builds` (`src/agent/FirthCliTest.lean`) that failed on a
planted defect; the first two failed on the code of ecdacb6 too.

- A directory with a default access control list, which gave the new file to the
  users the list names.
- A set-group-ID directory, which gave it to the directory's group.
- A pipe at the new file's name, which blocked the build.

## Open

- **The last moment.** A file put at the output between the second look and the
  rename is replaced. On a file system without hard links this is so for a new
  output too. `firth help` says both. Neither was tried. Permissions that the
  old file's owner takes away in that moment are lost in the same way: the new
  file has those of the second look. `renameat2` with
  `RENAME_EXCHANGE` is no whole fix: it needs both names to exist, so it does
  nothing for a new output, and it moves the file it displaces to the temporary
  name, where `build` would have to look at it again, and put it back or keep it.
- **A killed build.** `SIGKILL` of `firth` while it writes leaves the old file
  and one `.firth-build-<process>-<time>.tmp` beside it (seen in the review of
  #299), which nothing removes later.
- **Rights that are lost.** Where the old or the new file has an access control
  list, or `ls` is not GNU's and cannot say, the new file is its owner's alone,
  so a group that could read the old one no longer can. `build` says so. To keep
  them, the list has to be read, and copied or removed, which Rust's standard
  library cannot do without `unsafe` or another crate.
- **macOS.** A question nobody has tested, for `firth build` and
  `io.write-file` alike: whether a list that a new file inherits from its
  directory there lets a user it names in even at mode 600. An old file of mode
  600 is not asked about its list at all.

## Acceptance criteria

- The last moment is closed for a new output and for a replaced one, or a
  decision accepts it.
- A killed build's file is removed by a later build, or a decision accepts it.
- A mode 640 program built again in a directory with a default access control
  list can still be read by its group and by nobody the old file did not let in,
  or a decision accepts that it is its owner's alone.
- The question about macOS is answered by a test there, and nobody gains, or a
  decision accepts what happens.
