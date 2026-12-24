---
node: firth.language.kernel
status: done
created: 2026-12-15
---

## Goal

The mechanised kernel typing judgement types the programs the kernel
specification types (`dec.real-software-direction` section 3, work order line
7; roadmap R7 and the gap in S1).

In `src/interpreter/Firth/Interpreter.lean` at df11e2c, `AtomTyping.prim`
types `prim π` only at exactly the primitive's declared input and output,
`AtomTyping.word` types a word only at exactly its entry type, and
`StackTyping.empty` types the empty stack only at the row named `ρ`. There
is no rule that instantiates a row or frames a typing under a deeper stack.
So `1 2 3 prim +` has no derivation, and neither has a call to a word under
a deeper stack than its declared input. The specification's (WORD) rule
instantiates the word's rows; the Lean rule does not. The specification's
(PRIM) rule is written without instantiation and the Lean rule follows it to
the letter. Preservation and progress are proved for the judgement as
mechanised, so they say nothing about such programs. Determinism has no
typing premise (`step_deterministic`) and covers them.

## Acceptance criteria

- `AtomTyping` for `word` instantiates the rows of the declared type, as
  the specification's (WORD) rule does. `AtomTyping` for `prim` instantiates
  the row of the primitive's signature, and the specification's (PRIM) rule
  is corrected to say so (the erratum `dec.real-software-direction` section
  3 approves). Value and stack typing agree with both.
- Preservation, progress, determinism and the linearity theorems are proved
  for the repaired judgement with no `sorry`, `admit`, `axiom` or new
  `native_decide`, for every registry they are proved for today.
- A Lean test derives the typing of programs the old judgement could not
  type (a primitive under a deeper stack, a word called under a deeper
  stack, a recursive word, `1 5 quote call`, and a quotation capturing two
  locals as `Erasure.lean` lowers it in full,
  `x quote y quote compose [ locals { x y } { s } ] compose`), and a planted
  ill-typed program has no derivation, shown by a proof. The reading of
  (QUOTE)'s "fresh row" is settled by an accepted decision record (AGENTS.md
  rule 7), whether or not it changes the rule's text, and is written into
  (QUOTE) in the specification.
- The specification gains the fault erratum the Lean code already has: a
  primitive declared partial may stop a well-typed run, and progress says
  so.
- `AtomTyping.quote` (`Interpreter.lean` lines 717 to 720) gives a quotation
  a bare row variable as its input, so `x quote y quote compose`, the prefix
  of the lowering of a quotation capturing two or more locals
  (`src/elaborator/Firth/Erasure.lean` lines 897 to 904), already has no
  derivation, and neither has `1 5 quote call`. The criterion is that the
  full lowering
  `x quote y quote compose [ locals { x y } { s } ] compose` types. The
  specification's (QUOTE) says only "where Σ' is a fresh row". Settle the
  reading of "fresh row" by an accepted decision record, whether or not the
  rule's text changes, because `dec.real-software-direction` section 3
  approves only the (PRIM) erratum, and require both programs to type under
  the repaired judgement.
- The S1 row of the roadmap is brought up to date in its own PR (rule 1).

## Progress

The PR that adds `dec.kernel-row-instantiation` (branch
`claude/kernel-row-instantiation`) does the following against each
criterion. The last criterion was left for its own PR.

- Rows instantiated: done in that PR. `AtomTyping.word` and
  `AtomTyping.prim` take a row substitution `σ` (`RowSubst`,
  `StackType.subst`, `ValueType.subst`, which substitute inside quotation
  types too), with the equations as premises. `σ` is unrestricted, and
  `word_rule_closed` (`KernelMetatheory.lean`) proves this is the
  specification's `[ρ⃗ := Σ⃗]` on a closed signature. The specification's
  (PRIM) and (WORD) say so. Value typing is closed under substitution
  (`ValueTyping.subst`). `StackTyping.empty` still types the empty stack at
  the row `ρ`, as the decision records.
- Theorems re-proved: done in that PR, by the full `lake build` and
  `check_zero_admit.py`. `ProgramTyping.subst` (the substitution theorem),
  `preservation`, `progress` and `step_deterministic` hold for the repaired
  judgement; `PrimitivesPreserve` and `PrimitivesTotal` quantify over `σ`,
  and `defaultGamma_primitivesWellFormed`,
  `adapterGamma_primitivesWellFormed` and `int64Gamma_primitivesWellFormed`
  are re-proved through `defaultGamma_specification_preserves` and
  `defaultGamma_specification_total` (`Progress.lean`), so every registry
  proved today still is. `backward_adequacy` and `trace_backward_adequacy`
  (`Linearity.lean`) are re-proved.
- Lean tests: done in that PR, in `src/interpreter/FirthTypingTest.lean`.
  `oneTwoThreePlus_typed` (`1 2 3 prim +` under `adapterGamma` and
  `int64Gamma`), `inc_called_deeper`, `factAcc_called_deeper` (the exported
  `fact-acc` and `factorial`), `oneFiveQuoteCall_typed`,
  `fiveOneQuoteCall_typed`, `booleansDictionary_wellTyped` (the exported
  `all-from`, whose body is the full two-capture lowering
  `roll 2 quote roll 2 quote compose [ ... ] compose`),
  `coreDictionary_wellTyped` (`core.min-int` and the rest of the core
  dictionary), `inc_over_world_typed` (a linear `World` beneath the
  arguments) and `twice_called_deeper` (a word whose signature holds a
  quotation type, called under a deeper stack). The planted ill-typed programs `true 1 prim addInt`,
  `true 1 prim +`, `make-world dup` and `true inc` are refuted by proofs
  (`trueOneAddInt_untyped`, `trueOnePlus_untyped`, `makeWorldDup_untyped`,
  `trueInc_untyped`). (Later, `dec.world-primitives` removed `makeWorld`;
  `worldDup_untyped`, for `prim ioReadAll drop dup`, took the place of
  `makeWorldDup_untyped`.) The (QUOTE) reading is settled by
  `dec.kernel-row-instantiation` and written into the specification's
  (QUOTE) as "for any Σ'".
- Fault erratum: done in that PR, in sections 4, 5 and 6 of the
  specification.
- The quotation criterion: done in that PR (`AtomTyping.quote` at any
  frame; `oneFiveQuoteCall_typed`, `fiveOneQuoteCall_typed`,
  `booleansDictionary_wellTyped`).
- The S1 row: done in its own PR (AGENTS.md rule 1), on 24 December 2026.

A check of S1 against #271 at 2048cd1 (17 December 2026) found two places
where the mechanised judgement still differed from the specification's text.
The PR on branch `claude/kernel-spec-agreement` closes both; the todo stays
open for the S1 row PR.

- Stack typing. §4's stack typing is pointwise, so it types the empty stack
  at every row variable; `StackTyping.empty` types it at the row `ρ` only, so
  `preservation` and `progress` were stated for a narrower `TypedConfig`.
  That PR adds `src/interpreter/Firth/SpecTyping.lean`: the specification's
  stack typing and well-typed configurations as written (`SpecStackTyping`,
  `SpecTypedConfig`), `specTypedConfig_iff` (they type exactly the
  configurations `TypedConfig` types, by renaming every row to `ρ` with
  `ValueTyping.subst` and `ProgramTyping.subst`), and `spec_preservation`,
  `spec_progress` and `defaultGamma_specTypeSafety` as corollaries.
  `StackTyping` itself does not change. `src/interpreter/FirthSpecTypingTest.lean`
  holds the planted case (`empty_not_at_alpha`, `callConfig_not_at_alpha`)
  and three mutants refuted by proof (`renameBottom_breaks_bridge`,
  `usageless_breaks_bridge`, `loose_breaks_progress`).
- (QUOT) usage. The specification's (QUOT) gave every `[p]` the usage
  `many`, which types `[push w] dup` for a World `w`; the Lean gives
  `programUsage p`. `dec.kernel-quotation-usage` writes the Lean's usage into
  the specification as §3's `quotationUsage(p, C(p))`, and
  `programUsage_eq_captures` proves the two equal. Tests:
  `quotPushWorldDup_typed_at_many`, `quotPushWorldDup_duplicates`,
  `quotPushWorldDup_untyped`, `quotPushWorldDup_successor_untyped`,
  `staleQuotationValue_untyped`, `addOne_usage`.

The review of that PR found two more points, which the same PR closes
(21 December 2026).

- World values. The specification's value grammar and value typing had no
  World value, so preservation was false for its text (`prim makeWorld`).
  `dec.kernel-world-values` adds the value and its rule, as
  `ValueTyping.world` has it, and `valueTyping_iff` proves that the mechanised
  value typing is the specification's three rules. Planted case:
  `oldValueRules_break_preservation`.
- The residual stack type of §6 obligation 2. `preservation` says only that
  the successor is typed at some stack types. `preservation_output` and
  `spec_preservation_output` keep the output stack type, under the same
  premises. Planted case: `wrongResult_only_weakly_preserved`.

Added on 24 December 2026, in one PR:

- `src/interpreter/Firth/SpecRules.lean` transcribes the rules of §4 and §5 from
  the specification and proves the transcription equal to the mechanised rules
  (`specProgramRule_iff`, `specStackRule_iff`, `specStep_iff`). What rests on
  reading is now the transcription and the definitions both sides share, which
  the header of the file names. Four wrong rules are proved to disagree in
  `FirthSpecRulesTest.lean`. `specPrims_wellFormed` proves that §4's condition on
  primitives gives the premise `PrimitivesWellFormed`.
- The Lean test of the third criterion, a quotation that captures two locals,
  had been lost: since #302 the branches of an `if` build no closure, and
  `all-from`, which was the test, holds no `quote`. `closeTwo_typed` and
  `allFrom_closed` (`FirthTypingTest.lean`) type that shape on its own.
- `standardGamma_run_linear` (`Linearity.lean`) states linearity (§6 obligations 4
  and 5) of any run of the reference `Γ` from a well-typed start under a
  well-typed dictionary. The theorem before it took a tagging
  of the start and of the dictionary as premises, shown for examples only.

The S1 row was the last criterion. The PR that sets goal S1 to Met brings it up to
date, and closes this todo.

## Evidence

A Lean probe against the real modules, checked with `lake env lean` at
276697d (it is not committed; its source and output are in the description of
PR #270): `word_typing_iff`, `prim_typing_iff`,
`inc_not_typed_with_extra_below`, `int64_plus_not_typed_with_extra_below`,
`core_dictionary_not_wellTyped`, `factAcc_body_untyped`, the reviewer's
`one_two_three_plus_untyped_int64` (the exact program `1 2 3 prim +`),
`determinism_covers_untyped`, `one_five_quote_call_untyped` and
`quote_quote_compose_untyped`, with positive controls for the program
shapes (`inc_word_typed_exact`, `one_two_plus_typed_int64`,
`five_quote_call_typed`, `quote_lit_compose_typed`).

## Traceability

Found by the kernel survey of 9 to 15 December 2026, confirmed by reading
`Interpreter.lean` lines 648 to 761. The step after it is
`todo.kernel-checked-elaboration`.
