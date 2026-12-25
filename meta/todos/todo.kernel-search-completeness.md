---
node: firth.toolchain.interpreter
status: open
created: 2026-12-25
---

# The search for a kernel typing is not proved to find one

The kernel checker is proved sound and complete for given choices
(`checkProgram_iff`): a typed program is accepted with some choices. The choices come
from `Search.search` (`src/interpreter/Firth/KernelSearch.lean`), and that it finds
them whenever there are some is tested, not proved. So is that it ends without its
limit of steps. Its functions are `partial`, so Lean can prove nothing about them as
they stand. A fault there refuses a right program with
`firth.compile.kernel-check-refused`, which calls it a defect of the toolchain. It
cannot accept a wrong one (`compileWordsWith_wellTyped`).

The evidence is `firthKernelCorpusTest`, which accepts the whole corpus and compares
the checker with the elaborator's on small bodies.

## Acceptance criteria

- A theorem: if a program is typed at its declared type, the search at some limit gives
  choices with which `checkProgram` accepts it. No `sorry`, `admit`, `axiom` or new
  `native_decide`.

A typed program that the search is found to miss is repaired and kept as a test. That
alone does not close this todo.

## Traceability

`dec.kernel-checked-elaboration`, decision 2; row R7 of `docs/roadmap.md`.
