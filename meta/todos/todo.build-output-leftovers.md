---
node: firth.toolchain.agent
status: open
created: 2026-12-22
---

# What `firth build` does not guard when it replaces a built program

## Goal

Replacing a built program never lets anybody read or write it who could not
before, never waits for another process and never loses another process's file.
The first two cases below need only the directory's own settings, the others
another process that writes to it. The code is `writeNewFile` and
`writeProgramFile` in `src/agent/Firth/Cli/Pipeline.lean`.

- **A default access control list.** Linux ignores the `umask` in a directory
  that has one, and `build` sets the new file's permissions by `umask`. Tried on
  22 December 2026 at ecdacb6, on ext4: a built program with mode 600, in a
  directory whose default list gives user 1234 read and write, was built again.
  The new file has that list, and is readable and writable by user 1234.
- **A set-group-ID directory.** Its new files get its group, not the old
  file's. No list is needed. A program of mode 640 and group 0, built again in
  such a directory of group 1234, came out with mode 640 and group 1234, which
  can then read it, and the old group no longer can (found in the review of
  #298).
- **A pipe at the temporary name.** A FIFO made under the new file's name before
  the shell opens it blocks `build` until something reads it, since `set -C`
  opens what is not a regular file. Tried with the same script on a FIFO, not
  through `firth build`: it waited until it was stopped after 3 seconds. The
  name holds the process id and the time in nanoseconds, so another process has
  to guess it.
- **The last moment.** A file put at the output between the second look and the
  rename is replaced. On a file system without hard links this is so for a new
  output too. `firth help` says both. Neither was tried.

## The fix

For the first three: open the new file exclusively, with mode 600 in the call that
makes it, write it, then set the old file's group and only then its mode, all
on the one descriptor. An exclusive open never opens a pipe, and the mode in that
call limits what a default list gives: made so in the same directory, the file
gave user 1234 nothing. Neither Lean nor the shell can do this. `firth-vm` can,
so `build` can hand it the bytes.

The group keeps its rights where the new file has the same group and no list.
Where the group cannot be set, or there is a list, whose named users the
group's bits would let in, those rights are left off, and `build` says so on
standard error and in its help. Copying the mode's bits alone does not keep the
set of readers.

The last moment stays a gap. `renameat2` with `RENAME_EXCHANGE` is no whole fix:
it needs both names to exist, so it does nothing for a new output, and it moves
the file it displaces to the temporary name, where `build` would have to look at
it again, and put it back or keep it.

## Acceptance criteria

- A mode 600 built program, built again in a directory with a default access
  control list, can be read and written by nobody else, and a mode 640 one by
  nobody the old file did not let in.
- A mode 640 program of group A, built again in a set-group-ID directory of group
  B, keeps group A and mode 640. Where the group cannot be set, group B gets
  nothing, and `build` says so.
- Each of these tests fails on the code of ecdacb6.
- A FIFO at the new file's name ends the build with 69, without waiting.
- The last moment is closed for a new output and for a replaced one, or a
  decision accepts it.
