---
node: firth.toolchain.agent
status: open
created: 2026-12-22
---

# What `firth build` does not guard when it replaces a built program

## Goal

Replacing a built program never makes it readable to more people, never waits
for another process and never loses another process's file. Each case below
needs an access control list on the directory, or another process that writes
to it. The code is `writeNewFile` and `writeProgramFile` in
`src/agent/Firth/Cli/Pipeline.lean`.

- **A default access control list.** Linux ignores the `umask` in a directory
  that has one, and `build` sets the new file's permissions by `umask`. Tried on
  22 December 2026 at ecdacb6, on ext4: a built program with mode 600, in a directory
  whose default list gives user 1234 read and write, was built again. The new
  file has mode 660 with that list, so user 1234 can read and write it.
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

For the first two: open the new file exclusively, with mode 600 in the call that
makes it, and set the old file's mode on the descriptor afterwards. An exclusive
open never opens a pipe, and the mode in that call limits what a default list
gives: made so in the same directory, the file gave user 1234 nothing. Neither
Lean nor the shell can make that call. `firth-vm` can, and `io.write-file`
already does (`temporary_file`, `src/runtime/vm/src/host_real.rs`), so `build`
can hand it the bytes.

Setting a mode that gives the group rights afterwards lets the named users of
the inherited list in again, up to those rights. So the list has to be removed
too, or the group's rights left off where there is one.

For the last: a rename that exchanges two names (`renameat2`), or a stated
acceptance.

## Acceptance criteria

- A mode 600 built program, built again in a directory with a default access
  control list, can be read by nobody else, and a mode 640 one by nobody the old
  file did not let in. The test fails on the code of ecdacb6.
- A FIFO at the new file's name ends the build with 69, without waiting.
- The last moment is closed, or a decision accepts it.
