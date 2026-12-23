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
- An access control list, for which the new file used to be its owner's alone: the
  old file's POSIX list is kept, and one from the directory is removed. The lists
  of macOS, NFSv4 and SMB are not seen (`todo.real-host-limits`).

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
- **A refused rename in a sticky directory.** Root without `CAP_FOWNER` that
  builds over another user's program there can neither rename the new file,
  which is the old owner's by then, nor remove it, so it stays. `io.write-file`
  takes the file back first; `build` renames in another process than the one that
  made the file. By reading, not tried.
- **macOS.** A question nobody has tested, for `firth build` and
  `io.write-file` alike: whether a list that a new file inherits from its
  directory there lets a user it names in even at mode 600. Neither command looks
  at such lists (`todo.real-host-limits`).

## Acceptance criteria

- The last moment is closed for a new output and for a replaced one, or a
  decision accepts it.
- A killed build's file is removed by a later build, or a decision accepts it.
- Met: a mode 640 program built again in a directory with a default access control
  list can still be read by its group and by nobody the old file did not let in
  (`firthCliTest`, "build: a list a directory gives its new files lets nobody
  into a rebuilt one").
- A build whose rename is refused leaves no file, or a decision accepts it.
- The question about macOS is answered by a test there, and nobody gains, or a
  decision accepts what happens.
