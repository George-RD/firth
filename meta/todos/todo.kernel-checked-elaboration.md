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
- The starting stack is typed by the same rules at the entry word's declared input
  (`KernelTyping.checkEntry`, `src/compiler/Firth/KernelStart.lean`), before any
  executor starts. `firth run` and `build` ask it before they compile, and `test`
  after that (`Pipeline.checkStart`). `firthReferenceRun` asks it of every request that
  gives the declared types (`typing`), and types the words again too. The Python
  tools give them, and run the reference before the VM (the MVP gate,
  `firth_run.py run`, `src/diffharness/`). Planted: ill typed stacks for the commands,
  the runner and the gate.
- The theorems are about the loop that the reference runner runs
  (`src/interpreter/Firth/ReferenceLoop.lean`): `execute_safe`, and from it
  `startOf_safe` for a request with `typing` and `compileWords_start_safe` for a
  compiled program. Such a run ends with a stack of the output that the entry declares, or
  at a fault of a primitive declared partial, or when its fuel is spent.
- The one word known that the elaborator accepted and the kernel does not type is
  refused by the elaborator (`todo.linear-meet-unsolved`, done).

What is missing:

- Some roads still take a starting stack of any types. `vm-run`, `firthTargetRun` and
  `firth run <image>` run an image, whose words have no kernel types. The last
  always starts it on the `World`, and only if the image gives its entry the type of
  a program. The commands and tools above check the stack before they call the other
  two. `check_vm_executor_agreement.py` starts `vm-run` and no reference, so there the
  stack passes `validate_initial_stack` alone, which no theorem is about.
  `run_production_bench.py` gives the VM's executors stacks that nothing has typed.
  `check_trust_boundaries.py` starts `vm-run` before the reference, or without it, on
  the empty stack. A request
  to `firthReferenceRun` with `"typing": null` is not checked, so that a test can run
  the rules on programs that have no type.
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
  starting stack is checked too, and the reference runner runs the dictionary with the
  declared types, so the row can say that preservation and progress apply to a run of
  a compiled program on the reference runner (`compileWords_start_safe`). "No theorem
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
