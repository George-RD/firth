---
node: firth.toolchain.elaborator
status: open
created: 2026-12-25
---

# A generic word that nothing uses is not checked by the kernel's rules

The kernel has no type variables. A generic word has a kernel program only for the
types that a word uses it at, and `Lowering.compileWords` types those programs by the
kernel's rules (`dec.kernel-checked-elaboration`). Of a generic word that nothing in
the program uses, `firth check` says "ok" on the word of the elaborator's own checker,
which no theorem is about. `firth check stdlib/sequence.firth` reports 2 words
compiled and 35 generic words checked.

No program runs such a word, so no run is less safe for it. What is missing is for the
author of a library: a fault of the elaborator that shows in the generic word shows
only when somebody uses it. In this repository every generic word is used at a type by
some file of the corpus or asked for at one by the exports manifest, and `firthKernelCorpusTest` fails for one that is not.

## Acceptance criteria

- Either `firth check` types a generic word that nothing uses by the kernel's rules at
  types chosen for it, and says at which, or a theorem says that a typing of the
  generic word gives a kernel typing of every instance its requirements admit.
- A planted fault of the elaborator that shows only in an unused generic word is
  refused.

## Traceability

`dec.kernel-checked-elaboration`, `dec.generic-words`; row R7 of `docs/roadmap.md`.
