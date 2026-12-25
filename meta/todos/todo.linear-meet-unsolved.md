---
node: firth.toolchain.elaborator
status: done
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

## Done

- `StackEffect.lean` keeps an equation between usages with a `compose` in it that
  the usages known do not decide (`InferState.pending`), and looks at all that are
  kept whenever a usage is solved. After each unification it works out whether
  they still have a solution (`lowestUsages`), and refuses the operation that
  leaves none. When the body is done `settleUsages` solves what is left, `many`
  where it can be. `k` is refused at its `call` with
  `firth.linearity.usage-mismatch`, and the message says what the `compose` has to
  do with it (`ElaboratorDiagnosticsTest.lean`).
- `k` with `b` a `^linear` parameter is refused in the same way. A call may choose
  `many` for `b`, and that instance has no kernel typing. Such a `b` handed to `g`
  directly was refused before.
- `k2`, `k3` and the corpus are accepted. So are words with two meets that have to
  be equal, such as `[ pick 1 compose ] dup compose`: the kernel types them, and
  the checker refused them.
- `checkMeets` in `firthKernelCorpusTest` has `k`, `k2`, `k3` and words like them
  with a verdict by hand, which both checkers give, and a planted checker that
  forgets the equation, which it finds.

## Traceability

`dec.kernel-quotation-usage`, `dec.kernel-checked-elaboration`.
