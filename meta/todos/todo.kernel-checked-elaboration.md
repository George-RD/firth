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

## Traceability

`dec.real-software-direction` section 3. Needs
`todo.kernel-typing-row-instantiation`. Found by the kernel and elaborator
surveys of 9 to 15 December 2026.
