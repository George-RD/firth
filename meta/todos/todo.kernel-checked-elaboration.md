---
node: firth.toolchain.elaborator
status: open
created: 2026-12-15
---

## Goal

The kernel metatheory applies to the programs people run
(`dec.real-software-direction` section 3, work order line 11; roadmap R7).
Today the elaborator checks a program with its own checker
(`src/elaborator/Firth/StackEffect.lean`), which no theorem connects to the
kernel typing judgement, and the reference runner gives every word a dummy
type. So preservation and progress are proved for the calculus, and tested,
not proved, for what the toolchain accepts.

## Acceptance criteria

- A kernel type checker in Lean, a function from a dictionary and a word to
  a typing or a refusal, proved sound for `ProgramTyping`: if it accepts,
  the derivation exists. No `sorry`, `admit`, `axiom` or new
  `native_decide`.
- It checks every word of the dictionary against its declared type, not
  only the entry word, and its soundness theorem gives
  `DictionaryWellTyped`, the premise preservation and progress take. The
  registry premises those theorems also take (`LiteralTypingSound`,
  `PrimitivesWellFormed`) are proved for the registry the program runs
  under, so that no premise of the theorems is left assumed.
- `firth check` runs it on the kernel program the elaborator emits, with the
  word types the elaborator declared. A program the elaborator accepts and
  the kernel checker refuses is reported as a toolchain defect with both
  types, never silently accepted.
- The dictionary the theorems are applied to is the one that runs. Today
  the reference runner and the exported dictionaries give every entry the
  placeholder type `adapterWordType` (`ρ` to `ρ`), which most bodies do not
  have, so `DictionaryWellTyped` does not hold of the dictionary that runs.
  Either the entries carry the declared word types, so that it does, or the
  theorems are applied to a dictionary with the declared types and a
  further theorem, that a run does not depend on an entry's type, carries
  their conclusions to the dictionary that runs.
- The whole example corpus, the standard library and the R6 programs pass
  the kernel checker. A planted elaborator bug (an erased program whose
  declared effect is wrong) is caught by it.
- Signatures with no row (`dec.kernel-row-instantiation`). A source
  signature with no row, such as stdlib `core.example`'s
  `( -- result:Int^many )`, has no kernel stack type, because every kernel
  stack type ends in a row. Under the accepted (WORD) no encoding confines
  such a word to the whole stack: `AtomTyping.word` does not read
  `rowVariables`, and `σ` moves every row. With the free-row encoding of
  `src/interpreter/FirthTypingTest.lean`, the kernel types `5 core.example`
  under a deeper stack (`coreExample_called_deeper`), while the elaborator
  refuses that call with `firth.type.word-input-mismatch`. The checker
  states the mapping it uses for these signatures, and states that the
  kernel is then wider than the elaborator for these words. That is safe:
  preservation and progress hold for the wider judgement. It also states
  what a planted elaborator bug can and cannot show here. An elaborator that
  wrongly accepted a call to such a word under a deeper stack is not
  guaranteed to be caught, because the kernel has a derivation for that
  call. The checker's soundness guarantees a rejection only when the erased
  program has no derivation at the effect checked, so a wrong type that
  leaves the erased program and its declared effect derivable can pass.
  Making the kernel match the elaborator instead would need a kernel change
  under its own decision (AGENTS.md rule 7).
- A run the guarantee covers starts from a typed configuration
  (`TypedConfig`): the starting stack is checked against the entry word's
  declared input before any executor starts, and a stack of other types is
  refused with a diagnostic, shown by a planted ill-typed stack. Today the
  reference adapter validates each starting value on its own and never
  against the entry word's input.
- The roadmap's statement of guarantees (R7) then says, for an accepted
  program started from a stack of its entry word's input type: well typed
  in the kernel by a proved checker, so preservation, progress and
  determinism apply to its runs under the reference semantics.
- Whether the linearity theorem applies in the same way is stated, with a
  todo if it does not.

## Done so far

The checker, its proofs and a run over the corpus (`dec.kernel-checked-elaboration`):

- `checkProgram` and `checkDictionary` (`src/interpreter/Firth/KernelCheck.lean`,
  `KernelSafety.lean`), proved sound: `checkDictionary_sound` gives
  `DictionaryWellTyped`. `checkProgram_iff` proves the checker complete too.
  No registry premise is left: `checked_run_safe` is about `standardGamma decls`
  at any `decls`.
- A run does not read an entry's type: `step_bodies`, `run_bodies`. So
  `checked_run_safe` is about any dictionary with the bodies checked, and
  `src/prooftests/KernelSafety.lean` applies it to an exported one.
- `KernelTyping.check` (`src/compiler/Firth/KernelTyping.lean`) reads the
  declared types and states the mapping of signatures with no row.
  `check_run_safe` gives a safe run from its acceptance.
- `firthKernelCorpusTest`: the examples, the library and the five tools of
  `examples/tools/` (R6) are accepted. Elaborators with a planted fault, and wrong
  programs and declared types made from the corpus, are refused. The checker
  agrees with the elaborator's on small bodies over every kind of atom but a
  call to a word and a pushed value (three primitives stand for all). A generic
  word with no instance fails the test unless it is listed there.
- Linearity applies in the same way (`checked_run_linear`), so it needs no todo.
- `Lowering.compileWords` runs it after `recheckWords`, so every road to an image
  goes through it: `firth check`, `build`, `run` and `test`, `firthCompile` and the
  exports. (`tools/loop/firth_run.py check` only elaborates, and makes no image.)
  `compileWords_wellTyped`
  (`src/compiler/Firth/LoweringFacts.lean`) proves that the words of every image are
  a well typed dictionary. A refusal is reported as a defect of the toolchain with
  both types, and a search that reaches its limit as that, each with its own code
  (`docs/compiler-admission.md`), and planted faults show both.
- The one word known that the elaborator accepted and the kernel does not type is
  refused by the elaborator (`todo.linear-meet-unsolved`, done).

What is missing:

- The starting stack is not checked: `checkStart` is proved
  (`checkStart_sound`) and nothing calls it. The reference runner has a loop of
  its own, not `run`, so `step_keeps` and `typed_safeAt` have to be carried to
  that loop.
- A generic word that nothing uses at a type has no kernel program and is not
  checked. Row R7 has to say so.
- Row R7 of `docs/roadmap.md` has to be put right, and not only added to. It still
  gives as what keeps the row open: "the elaborator's output is not checked against
  the kernel's typing judgement. `firth check` and the compiler both use the
  elaborator's own checker, and the dictionaries that run give each word a
  placeholder type, so preservation and progress are not shown to apply to a
  program that `firth check` accepts". The first statement is no longer true, and
  the second leaves out that `compileWords` now runs the kernel check as well, as
  `docs/status.md` says. The
  reference runner's dictionary still has the placeholder type, and
  `compileWords_run_safe` holds under it, from a stack that `checkStart` accepts:
  what is left of the last statement is the starting stack, above. "No theorem
  connects the checker to the kernel's typing" in the same row stays true of the
  elaborator's own checker, and needs `compileWords_wellTyped` next to it.

The coordinating agent's answers of 25 December 2026 to the questions the first
part left open:

- Row R7 may state the limit on generic words that nothing uses at a type.
- `StackEffect.unifyUsage` (`todo.linear-meet-unsolved`) is repaired in the pull
  request that puts the check into `compileWords`, after #361 has merged. Done so.
- A kernel refusal ends `firth check` with status 65 until the macOS work on the
  command has landed. Status 69 is considered then.

## Traceability

`dec.real-software-direction` section 3. Needs
`todo.kernel-typing-row-instantiation`. Found by the kernel and elaborator
surveys of 9 to 15 December 2026.
