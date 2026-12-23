---
node: firth.toolchain.elaborator
status: open
created: 2026-12-23
---

## Goal

A type refused for its size (`firth.type.type-size`) is reported with every
reason that made it large.

## State

The name of a private word or type has its file's path in it, and a name of
more than 60 bytes counts once for each 60 (`dec.private-names`). The report says
that the path counts only when the word or type it names is itself private. It
names the outermost type, so for `Box (Pair)` with an exported `Box` and a
private `Pair` in a file of a long path, it gives the limit and not the path's
part in it. The author sees a type of few names called too large.

## Acceptance criteria

- The report says that the path counts whenever a private name in the type
  counts for more than its written name would.
- It does not say so when no name in the type does.
- A test has both cases, with an exported outer type.

## Traceability

`dec.private-names`, the review of `claude/private-names`.
