---
node: firth.toolchain.agent
status: open
created: 2026-12-23
---

# A difference deep in a long text shows two excerpts that are the same

`firth test` cuts a value in a message after 240 characters (`shortly` in
`src/agent/Firth/Cli/Compare.lean`). Where two long texts differ later, as the
contents of a file can since a case may name one (`dec.firth-test-limits`), the
message shows two equal beginnings and only the lengths, or nothing, tell them
apart. The verdict is right. Found in the review of PR #310.

## Acceptance criteria

- A message about two texts that differ shows the position of the first difference
  and what surrounds it on both sides, for a wrong output, a wrong file and a
  disagreement of two executors.
- A test plants a different byte past the first 240 characters.
