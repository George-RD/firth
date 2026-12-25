---
node: firth.toolchain.elaborator
status: open
created: 2026-12-25
---

# The checker accepts a word that composes `many` quotations into a `linear` one

Found while building the kernel checker (`todo.kernel-checked-elaboration`).
`firth check` accepts this word, and its kernel program has no typing
(`meetBody_untyped`, `src/interpreter/FirthKernelCheckTest.lean`):

```
: k ( forall ρ; ρ a:[ ρ -- ρ ] b:[ ρ -- ρ ] g:[ ρ c:[ ρ -- ρ ]^linear -- ρ ] -- ρ )
  [ compose ] swap compose call ;
```

`[ compose ]` runs on `a` and `b`, which are `many`, so it gives a `many`
quotation, and `g` takes a `linear` one. The checker does not know the usages of
`a` and `b` when it types `[ compose ]`. `unifyUsage`
(`src/elaborator/Firth/StackEffect.lean`) then meets "the meet of two usages is
linear" with one of them unsolved, accepts it (`usageUnsolved`), and never looks
at it again. With both solved it refuses the word.

A many quotation used as a linear one does no harm in a run by our reading of
the rules. It is not proved: preservation and progress say nothing of this word.

`KernelTyping.check` refuses `k` (`firthKernelCorpusTest`). Once the compiler
runs it, `k` is reported as a defect of the toolchain, which is true but no
help to the author.

## Acceptance criteria

- The checker keeps such a constraint and looks at it again when the word is
  done, and refuses `k` with `firth.linearity.usage-mismatch` at an atom of it.
- `k2` and `k3` of `FirthKernelCheckTest.lean`, which are typed, are still
  accepted, and so is the corpus.
- The two checkers agree on `k` and on a hand-written set of words like it, in
  `firthKernelCorpusTest`.

## Traceability

`dec.kernel-quotation-usage`, `dec.kernel-checked-elaboration`.
