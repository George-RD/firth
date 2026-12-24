import Firth.Interpreter
import Firth.OracleAdapter
import Firth.KernelMetatheory
import Firth.Linearity

open Firth.Interpreter

/-- Worlds that differ, for the tests that only need to tell one from
another. -/
def testWorld (id : Nat) : Firth.World.State :=
  { stdin := [], args := List.replicate id [], files := [], stdout := .ofBytes [], stderr := .ofBytes [] }

#print axioms eraseProgram_append
#print axioms usageMeet_decide
#print axioms eraseProgram_if
#print axioms taggedLinearTagsProgram_append
#print axioms ownershipAbsent_of_false
#print axioms ownershipAbsent_of_true
#print axioms taggedLinearTagsValueList_eq_flatMap
#print axioms taggedLinearTagsValueList_eq_foldr
#print axioms taggedLinearTagsValue_mem_foldr
#print axioms taggedLinearTagsValue_mem_foldr_iff
#print axioms mem_filter_bool_iff
#print axioms ownershipContains_eq_true_iff_mem
#print axioms mem_produced_iff
#print axioms nodup_filter_bool
#print axioms filter_complement_disjoint
#print axioms filter_partition_membership
#print axioms filter_absent_eq_nil_of_subset
#print axioms filter_not_contains_self
#print axioms mem_filter_not_contains_self
#print axioms frontier_succ
#print axioms instrumented_frontier_preserved
#print axioms instrumented_step_erases_lit
#print axioms instrumented_step_erases_push
#print axioms instrumented_step_erases_quotation
#print axioms instrumented_step_erases_dup
#print axioms instrumented_step_erases_drop
#print axioms instrumented_step_erases_swap
#print axioms instrumented_step_erases_call
#print axioms instrumented_step_erases_dip
#print axioms instrumented_step_erases_compose
#print axioms instrumented_step_erases_quote
#print axioms instrumented_step_erases_ifThenElse
#print axioms instrumented_step_erases_word
#print axioms instrumented_step_erases_prim
#print axioms instrumented_step_erases
#print axioms step_ownership_from_events
#print axioms perm_mem_constructive
#print axioms perm_nodup_constructive
#print axioms nodup_append_constructive
#print axioms nodup_reorder_three
#print axioms step_ownership_of_tag_permutation
#print axioms step_ownership_of_step
#print axioms instrumented_well_formed_preserved_of_step_ownership
#print axioms consumed_is_not_later
#print axioms instrumented_trace_erases
#print axioms consumed_mem_before
#print axioms mem_consumed_of_contains_false
#print axioms after_mem_before_or_produced
#print axioms consumed_lt_frontier
#print axioms tag_absent_through_trace
#print axioms tag_never_consumed_through_trace
#print axioms finite_trace_at_most_once
#print axioms initial_tag_survives_or_consumed_at
#print axioms exact_once_of_terminating_empty_residue
#print axioms exact_once_of_terminating_empty_residue_all_born
#print axioms trace_produced_ge_frontier
#print axioms born_tags_nodup
#print axioms born_tag_survives_or_consumed
#print axioms divergence_may_leave_linear_live
#print axioms annotation_value_erases
#print axioms annotation_value_advances
#print axioms annotation_program_erases
#print axioms annotation_program_advances
#print axioms annotation_config_erases
#print axioms annotation_config_advances
#print axioms primitive_tag_lift_is_contract
#print axioms many_annotated_value_has_no_linear_tags
#print axioms many_annotated_atom_has_no_linear_tags
#print axioms many_annotated_program_has_no_linear_tags
#print axioms backward_adequacy
#print axioms trace_backward_adequacy
#print axioms tagged_start_exists
#print axioms wordAnnotation_exists
#print axioms standardGamma_run_linear

example (tag : Tag) (value : Literal) :
    taggedLinearTagsValue (.literal tag value) = [] := by
  rfl

example (tag : Tag) (state : Firth.World.State) :
    taggedLinearTagsValue (.world tag state) = [tag] := by
  rfl

example (tag : Tag) :
    taggedLinearTagsValue (.quotation tag .empty .many) = [] := by
  rfl

example (tag : Tag) :
    taggedLinearTagsValue (.quotation tag .empty .linear) = [tag] := by
  rfl

example (tag : Tag) :
    ∃ step : InstrumentedStep standardPolicy (standardGamma []) emptyDictionary defaultCosts
        { stack := [.literal tag (.int 7)], program := .cons .dup .empty, nextTag := tag + 1 }
        { stack := [.literal tag (.int 7), .literal tag (.int 7)], program := .empty,
          nextTag := tag + 1 }, True := by
  exact ⟨.dup rfl, trivial⟩

example (tag : Tag) (state : Firth.World.State) :
    ¬ taggedLinearTagsValue (.world tag state) = [] := by
  intro h
  cases h

example (tag : Tag) :
    ¬ taggedLinearTagsValue (.quotation tag .empty .linear) = [] := by
  intro h
  cases h

example : InstrumentedStep standardPolicy (standardGamma []) emptyDictionary defaultCosts
    { stack := [.quotation 10 .empty .many, .quotation 11 .empty .many,
        .literal 12 (.bool true)],
      program := .cons .ifThenElse .empty, nextTag := 13 }
    { stack := [], program := .empty, nextTag := 13 } := by
  exact .ifThenElse rfl rfl

/-! An I/O primitive moves the `World`: it comes back under the tag it had,
with the next state, and nothing is consumed or produced. -/

def greetWorld : Firth.World.State :=
  { stdin := [104, 105, 10], args := [], files := [], stdout := .ofBytes [], stderr := .ofBytes [] }

def greetedWorld : Firth.World.State := { greetWorld with stdin := [] }

example : ∃ step : InstrumentedStep standardPolicy (standardGamma []) emptyDictionary defaultCosts
    { stack := [.world 0 greetWorld], program := .cons (.prim (.io .readAll)) .empty, nextTag := 2 }
    { stack := [.literal 2 (.text [104, 105, 10]), .world 0 greetedWorld],
      program := .empty, nextTag := 3 }, True := by
  have contract : PrimitiveTagContract standardPolicy (standardGamma []) (.io .readAll)
      [.world 0 greetWorld] [.literal 2 (.text [104, 105, 10]), .world 0 greetedWorld] .empty
      (ioPrim .readAll).toSpec [.world greetWorld]
      [.literal (.text [104, 105, 10]), .world greetedWorld] [] [0] [] [] 2 3 :=
    { name_resolves := rfl
      input_erases := rfl
      delta := rfl
      output_erases := rfl
      input_partition := by simp [taggedLinearTagsValueList, taggedLinearTagsValue]
      output_partition := by simp [taggedLinearTagsValueList, taggedLinearTagsValue]
      retained_nodup := by simp
      consumed_nodup := by simp
      produced_nodup := by simp
      retained_exact := by simp [taggedLinearTagsValueList, taggedLinearTagsValue]
      consumed_exact := by simp [taggedLinearTagsValueList, taggedLinearTagsValue]
      produced_exact := by simp [taggedLinearTagsValueList, taggedLinearTagsValue]
      retained_unchanged := rfl
      consumed_absent := by simp
      produced_fresh := by simp
      output_residue_nodup := by simp [taggedLinearTagsValueList, taggedLinearTagsValue,
        taggedLinearTagsProgram]
      frontier_monotone := by decide
      row_tail_retained := by simp
      stack_contract := .io [] [(2, .text [104, 105, 10])] 0 greetWorld greetedWorld []
      authorised := ⟨rfl, rfl⟩ }
  exact ⟨.prim (specification := (ioPrim .readAll).toSpec) (plainInput := [.world greetWorld])
    (plainOutput := [.literal (.text [104, 105, 10]), .world greetedWorld]) (rowTail := [])
    (retained := [0]) (consumed := []) (produced := [])
    ⟨(ioPrim .readAll).toSpec, _, _, [], [0], [], [], contract⟩, trivial⟩

/-- No primitive swaps the token for a new one: whatever a step leaves in the
place of a `World`, the `World` in it has the tag it had. -/
example (world : Firth.World.State) (output : AStack)
    (contract : PrimitiveStackContract [.world 0 world] output) :
    taggedLinearTagsValueList output = [0] := by
  generalize input : [AValue.world 0 world] = before at contract
  cases contract with
  | data arguments results rest =>
      cases arguments with
      | cons _ _ => simp [taggedLiterals] at input
      | nil =>
          obtain rfl : [AValue.world 0 world] = rest := by simpa [taggedLiterals] using input
          simp [taggedLinearTagsValueList_append, taggedLiterals_no_tags,
            taggedLinearTagsValueList, taggedLinearTagsValue]
  | io arguments results tag _ after rest =>
      cases arguments with
      | cons _ _ => simp [taggedLiterals] at input
      | nil =>
          simp only [taggedLiterals, List.map_nil, List.nil_append, List.cons.injEq,
            AValue.world.injEq] at input
          obtain ⟨⟨rfl, -⟩, rfl⟩ := input
          simp [taggedLinearTagsValueList_append, taggedLiterals_no_tags,
            taggedLinearTagsValueList, taggedLinearTagsValue]

/-- `quote call` on a `World`: the quotation that held it is consumed and the
`World` is not. -/
def quoteCallStart : AConfig :=
  { stack := [.world 0 (testWorld 7)], program := .cons .quote (.cons .call .empty), nextTag := 1 }

def quoteCallTrace : List AConfig :=
  [{ stack := [.quotation 1 (.cons (.push (.world 0 (testWorld 7))) .empty) .linear],
     program := .cons .call .empty, nextTag := 2 },
   { stack := [], program := .cons (.push (.world 0 (testWorld 7))) .empty, nextTag := 2 },
   { stack := [.world 0 (testWorld 7)], program := .empty, nextTag := 2 }]

/-- `exact_once_of_terminating_world_residue` at a run that hands its `World`
back, and what it says there: only the quotation, tag 1, was consumed. -/
example : traceConsumed (quoteCallStart :: quoteCallTrace) = [1] ∧
    (traceConsumed (quoteCallStart :: quoteCallTrace)).Nodup ∧
      (∀ tag, tag ∈ bornTags quoteCallStart quoteCallTrace → tag ≠ 0 →
        tag ∈ traceConsumed (quoteCallStart :: quoteCallTrace)) ∧
      0 ∉ traceConsumed (quoteCallStart :: quoteCallTrace) := by
  refine ⟨rfl, ?_⟩
  exact exact_once_of_terminating_world_residue (policy := standardPolicy) (gamma := standardGamma [])
    (start := quoteCallStart) (configs := quoteCallTrace) (dictionary := emptyDictionary) (costs := defaultCosts)
    (terminal := { stack := [.world 0 (testWorld 7)], program := .empty, nextTag := 2 })
    (by simp [InstrumentedWellFormedAt, FrontierInvariant, quoteCallStart, taggedLinearTags,
      taggedLinearTagsValue, taggedLinearTagsProgram, taggedLinearTagsAtom])
    (show InstrumentedTrace standardPolicy (standardGamma []) emptyDictionary defaultCosts
      quoteCallStart quoteCallTrace from ⟨.quote, .call, .push, trivial⟩)
    (.cons (.cons .single)) rfl

example (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable)
    (before after : AConfig) (hbefore : FrontierInvariant before)
    (hstep : InstrumentedStep policy gamma dictionary costs before after) :
    FrontierInvariant after := by
  exact instrumented_frontier_preserved before after hbefore hstep

example (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable)
    (before after : AConfig)
    (hstep : InstrumentedStep policy gamma dictionary costs before after) :
    HasSuccessor gamma dictionary costs (eraseAConfig before) (eraseAConfig after) := by
  exact instrumented_step_erases hstep

example (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable)
    (config next₁ next₂ : Config) :
    HasSuccessor gamma dictionary costs config next₁ →
      HasSuccessor gamma dictionary costs config next₂ → next₁ = next₂ := by
  exact step_deterministic gamma dictionary costs config next₁ next₂

example (costs : CostTable) (left right : List Atom) :
    sequenceCost costs.atom (left ++ right) =
      sequenceCost costs.atom left + sequenceCost costs.atom right := by
  exact atomSequenceCost_append costs left right

def quoteBefore : AConfig :=
  { stack := [.world 0 (testWorld 7)], program := .cons .quote .empty, nextTag := 1 }

def quoteAfter : AConfig :=
  { stack := [.quotation 1 (.cons (.push (.world 0 (testWorld 7))) .empty) .linear],
    program := .empty, nextTag := 2 }

example : InstrumentedTrace standardPolicy (standardGamma []) emptyDictionary defaultCosts
    quoteBefore [quoteAfter] ∧ taggedLinearTags quoteBefore = [0] ∧
      taggedLinearTags quoteAfter = [1, 0] := by
  refine ⟨⟨.quote, trivial⟩, rfl, rfl⟩

example : InstrumentedTrace standardPolicy (standardGamma []) emptyDictionary defaultCosts
    { stack := [.quotation 1 (.cons (.push (.world 0 (testWorld 7))) .empty) .linear],
      program := .cons .call .empty, nextTag := 2 }
    [{ stack := [], program := .cons (.push (.world 0 (testWorld 7))) .empty, nextTag := 2 },
      { stack := [.world 0 (testWorld 7)], program := .empty, nextTag := 2 }] ∧
      consumed
        { stack := [.quotation 1 (.cons (.push (.world 0 (testWorld 7))) .empty) .linear],
          program := .cons .call .empty, nextTag := 2 }
        { stack := [], program := .cons (.push (.world 0 (testWorld 7))) .empty, nextTag := 2 } = [1] := by
  refine ⟨⟨.call, ⟨.push, trivial⟩⟩, rfl⟩

example : InstrumentedTrace standardPolicy (standardGamma []) emptyDictionary defaultCosts
    { stack := [.quotation 2 .empty .many, .world 0 (testWorld 7)],
      program := .cons .dip .empty, nextTag := 3 }
    [{ stack := [], program := .cons (.push (.world 0 (testWorld 7))) .empty, nextTag := 3 },
      { stack := [.world 0 (testWorld 7)], program := .empty, nextTag := 3 }] ∧
      taggedLinearTags
        { stack := [.quotation 2 .empty .many, .world 0 (testWorld 7)],
          program := .cons .dip .empty, nextTag := 3 } = [0] ∧
      taggedLinearTags
        { stack := [], program := .cons (.push (.world 0 (testWorld 7))) .empty, nextTag := 3 } = [0] := by
  refine ⟨⟨.dip, ⟨.push, trivial⟩⟩, rfl, rfl⟩

example : InstrumentedTrace standardPolicy (standardGamma []) emptyDictionary defaultCosts
    { stack := [.quotation 11 .empty .linear, .quotation 10 .empty .linear],
      program := .cons .compose .empty, nextTag := 12 }
    [{ stack := [.quotation 12 .empty .linear], program := .empty, nextTag := 13 }] ∧
      taggedLinearTags
        { stack := [.quotation 11 .empty .linear, .quotation 10 .empty .linear],
          program := .cons .compose .empty, nextTag := 12 } = [11, 10] ∧
      taggedLinearTags
        { stack := [.quotation 12 .empty .linear], program := .empty, nextTag := 13 } = [12] := by
  refine ⟨⟨.compose, trivial⟩, rfl, rfl⟩

example : ∃ (dictionary : Dictionary) (run : Nat → AConfig),
    InfiniteInstrumentedTrace standardPolicy (standardGamma []) dictionary defaultCosts run := by
  let entry : WordEntry :=
    { type := { rowVariables := ["ρ"], input := .row "ρ", output := .row "ρ" },
      body := .cons (.word "loop") .empty }
  let dictionary : Dictionary := fun _ => some entry
  let live : AConfig :=
    { stack := [.world 0 (testWorld 7)], program := .cons (.word "loop") .empty, nextTag := 1 }
  let run : Nat → AConfig := fun _ => live
  refine ⟨dictionary, run, ?_⟩
  constructor
  · intro n
    exact .word (name := "loop") (body := .cons (.word "loop") .empty)
      (stack := [.world 0 (testWorld 7)]) (rest := .empty) (nextTag := 1) (nextTag' := 1) (by
        refine ⟨entry, ?_, ?_⟩
        · simp [dictionary, entry]
        · exact ⟨rfl, Nat.le_refl _, by simp [taggedLinearTagsProgram, taggedLinearTagsAtom]⟩)
  · refine ⟨0, ?_⟩
    intro n
    simp [run, live, taggedLinearTags, taggedLinearTagsValue,
      taggedLinearTagsProgram, taggedLinearTagsAtom]

/-! ### A primitive that copies a linear value has no lift

The lift is not vacuous: it fails for a primitive that leaves two `World`s
for one, under every ownership policy. -/

/-- A registry with one primitive, which copies the `World` it takes. -/
def copyingGamma : Gamma :=
  { standardGamma [] with
    primitive := fun
      | .named "copyWorld" => some
          { inputs := [.base .world .linear]
            outputs := [.base .world .linear, .base .world .linear]
            run := fun arguments => some (arguments ++ arguments) }
      | _ => none }

theorem copyWorld_has_no_lift (policy : PrimitiveOwnershipPolicy) :
    ¬ PrimitiveTagLift policy copyingGamma (.named "copyWorld") := by
  intro lift
  obtain ⟨output, _, erases, -, ⟨_, _, _, _, _, _, _, contract⟩, -⟩ :=
    lift [.world 0 (testWorld 0)] .empty 1 _ _ [.world (testWorld 0), .world (testWorld 0)]
      rfl rfl rfl (by simp [InstrumentedWellFormed, taggedLinearTags, taggedLinearTagsValue,
        taggedLinearTagsProgram, taggedLinearTagsAtom])
  have length : output.length = 2 := by simpa using congrArg List.length erases
  have shape := contract.stack_contract
  generalize input : [AValue.world 0 (testWorld 0)] = before at shape
  cases shape with
  | data arguments results rest =>
      cases arguments with
      | cons _ _ => simp [taggedLiterals] at input
      | nil =>
          obtain rfl : [AValue.world 0 (testWorld 0)] = rest := by simpa [taggedLiterals] using input
          cases results with
          | nil => simp [taggedLiterals] at length
          | cons result _ => simp [taggedLiterals, eraseValue] at erases
  | io arguments results tag _ after rest =>
      cases arguments with
      | cons _ _ => simp [taggedLiterals] at input
      | nil =>
          simp only [taggedLiterals, List.map_nil, List.nil_append, List.cons.injEq] at input
          obtain ⟨-, rfl⟩ := input
          cases results with
          | nil => simp [taggedLiterals] at length
          | cons result _ => simp [taggedLiterals, eraseValue] at erases

/-! `standardGamma_run_linear` needs a typed start. `dup` on a `World` is a run of
the interpreter that duplicates it, and no tagged run stands for it. -/

def worldDupStart : Config := { stack := [.world (testWorld 0)], program := .cons .dup .empty }

theorem worldDup_runs : Trace (standardGamma []) emptyDictionary defaultCosts worldDupStart
    [{ stack := [.world (testWorld 0), .world (testWorld 0)], program := .empty }] :=
  ⟨⟨_, rfl⟩, trivial⟩

theorem worldDup_has_no_tagged_run (before after : AConfig) (erases : eraseAConfig before = worldDupStart) :
    ¬ InstrumentedStep standardPolicy (standardGamma []) emptyDictionary defaultCosts before after := by
  intro step
  rcases before with ⟨stack, program, nextTag⟩
  simp only [eraseAConfig, worldDupStart, Config.mk.injEq] at erases
  obtain ⟨stackErases, programErases⟩ := erases
  cases step <;> try (simp only [eraseProgram, eraseAtom, Program.cons.injEq, reduceCtorEq, false_and] at programErases; done)
  next value _ _ noTags =>
    have isWorld := (List.cons.inj stackErases).1
    cases value with
    | world => cases noTags
    | literal | quotation => cases isWorld

/-- `unfolded_body_no_tags` needs a body that captures nothing linear. This one is
typed, but it is not a program of the specification's §2, which has no `push`. -/
theorem pushWorld_body_has_tag :
    WordAnnotation (.cons (.push (.world (testWorld 0))) .empty)
        (.cons (.push (.world 5 (testWorld 0))) .empty) 5 6 ∧
      taggedLinearTagsProgram (.cons (.push (.world 5 (testWorld 0))) .empty) = [5] :=
  ⟨⟨rfl, by decide, by simp [taggedLinearTagsProgram, taggedLinearTagsAtom, taggedLinearTagsValue],
    by simp [taggedLinearTagsProgram, taggedLinearTagsAtom, taggedLinearTagsValue]⟩, rfl⟩

#print axioms worldDup_has_no_tagged_run
#print axioms pushWorld_body_has_tag
#print axioms copyWorld_has_no_lift
#print axioms exact_once_of_terminating_world_residue
#print axioms retaining_tag_contract
#print axioms DataPrim.tagLift
#print axioms IoPrim.tagLift
#print axioms standardGamma_primitiveTagLift
#print axioms standardGamma_trace_backward_adequacy

theorem example_backward_adequacy_primitive_step :
    ∃ annotatedAfter,
      InstrumentedStep standardPolicy (standardGamma []) emptyDictionary defaultCosts
        { stack := [.literal 0 (.int 3), .literal 1 (.int 4)],
          program := .cons (.prim (.int .add)) .empty, nextTag := 2 }
        annotatedAfter ∧
      eraseAConfig annotatedAfter =
        { stack := [.literal (.int (4 + 3))], program := .empty } ∧
      InstrumentedWellFormed annotatedAfter := by
  let annotatedBefore : AConfig :=
    { stack := [.literal 0 (.int 3), .literal 1 (.int 4)],
      program := .cons (.prim (.int .add)) .empty, nextTag := 2 }
  let before : Config :=
    { stack := [.literal (.int 3), .literal (.int 4)],
      program := .cons (.prim (.int .add)) .empty }
  let after : Config :=
    { stack := [.literal (.int (4 + 3))], program := .empty }
  have hwellformed : InstrumentedWellFormed annotatedBefore := by
    change [].Nodup ∧ ∀ tag, tag ∈ [] → tag < 2
    exact ⟨List.nodup_nil, fun _ htag => (List.not_mem_nil htag).elim⟩
  have herases : eraseAConfig annotatedBefore = before := by
    rfl
  have htyped : TypedConfig (standardGamma []) emptyDictionary before := by
    refine ⟨
      .snoc (.snoc (.row "ρ") (.base .int .many)) (.base .int .many),
      .snoc (.row "ρ") (.base .int .many), ?_, ?_⟩
    · exact .cons (.literal rfl) (.cons (.literal rfl) .empty)
    · exact ProgramTyping.cons
        (AtomTyping.prim (name := .int .add) ⟨_, StackType.row, rfl, rfl, rfl⟩)
        ProgramTyping.empty
  have hstep : HasSuccessor (standardGamma []) emptyDictionary defaultCosts before after := by
    exact ⟨defaultCosts.primitive (.int .add), rfl⟩
  change ∃ annotatedAfter,
    InstrumentedStep standardPolicy (standardGamma []) emptyDictionary defaultCosts
      annotatedBefore annotatedAfter ∧
    eraseAConfig annotatedAfter = after ∧
    InstrumentedWellFormed annotatedAfter
  exact backward_adequacy (dictionary := emptyDictionary)
      (policy := standardPolicy) (gamma := standardGamma [])
      (costs := defaultCosts) standardGamma_primitiveTagLift hwellformed herases htyped hstep

#print axioms example_backward_adequacy_primitive_step

def expectTerminalStack (expected : Stack) : RunResult → Bool
  | .terminal config _ _ => config.stack == expected
  | _ => false

def expectTerminalCost (expected : Nat) : RunResult → Bool
  | .terminal _ _ cost => cost == expected
  | _ => false

def expectOutOfFuel (result : RunResult) : Bool :=
  match result with
  | .outOfFuel _ _ _ => true
  | _ => false


def r11WordType : WordType :=
  { rowVariables := ["ρ"], input := .row "ρ", output := .row "ρ" }

def r11WordEntry : WordEntry :=
  { type := r11WordType, body := .empty }

def r11Dictionary : Dictionary := fun name =>
  if name == "one" then some r11WordEntry else none

def r11RecursiveDictionary : Dictionary := fun name =>
  if name == "loop" then some
    { type := r11WordType, body := .cons (.word "loop") .empty }
  else none

example :
    resolveKernelProgramDependencies (standardGamma []) r11Dictionary
      (.cons (.word "one") .empty) =
      some [.word "one" r11WordType] := by
  simp [resolveKernelProgramDependencies, resolveKernelAtomDependencies,
    r11Dictionary, r11WordEntry, r11WordType]

example :
    resolveKernelProgramDependencies (standardGamma []) r11Dictionary
      (.cons (.push (.quotation (.cons (.word "one") .empty) .many)) .empty) =
      some [.word "one" r11WordType] := by
  simp [resolveKernelProgramDependencies, resolveKernelAtomDependencies,
    resolveKernelValueDependencies, r11Dictionary, r11WordEntry, r11WordType]

example :
    resolveKernelProgramDependencies (standardGamma []) r11RecursiveDictionary
      (.cons (.word "loop") .empty) =
      some [.word "loop" r11WordType] := by
  simp [resolveKernelProgramDependencies, resolveKernelAtomDependencies,
    r11RecursiveDictionary, r11WordType]

def r11NoPrimitiveGamma : Gamma :=
  { standardGamma [] with primitive := fun _ => none }

example :
    resolveKernelProgramDependencies (standardGamma []) emptyDictionary
      (.cons (.prim (.io .readAll)) .empty) =
      some [.primitive (.io .readAll) (.snoc (.row "ρ") (.base .world .linear))
        (.snoc (.snoc (.row "ρ") (.base .world .linear)) (.base .text .many))] := by
  simp only [resolveKernelProgramDependencies, resolveKernelAtomDependencies]
  rfl

example :
    resolveKernelProgramDependencies r11NoPrimitiveGamma emptyDictionary
      (.cons (.prim (.io .readAll)) .empty) = none := by
  simp [resolveKernelProgramDependencies, resolveKernelAtomDependencies,
    r11NoPrimitiveGamma, emptyDictionary]

#print axioms programTyping_resolves_kernel_effect_dependencies
#print axioms programTyping_has_kernel_effect_boundary

def runTest (name : String) (condition : Bool) : IO Unit :=
  if condition then pure () else throw <| IO.userError s!"test failed: {name}"

def reqR9Type : WordType :=
  { rowVariables := ["ρ"]
    input := .row "ρ"
    output := .snoc (.row "ρ") (.base .int .many) }

def reqR9EntryA : WordEntry :=
  { type := reqR9Type
    body := .cons (.lit (.int 1)) .empty }

def reqR9EntryB : WordEntry :=
  { type := reqR9Type
    body := .cons (.word "a") .empty }

def reqR9EntryC : WordEntry :=
  { type := reqR9Type
    body := .cons (.word "b") .empty }

def reqR9EntryD : WordEntry := reqR9EntryA
def reqR9Dictionary : Dictionary
  | "a" => some reqR9EntryA
  | "b" => some reqR9EntryB
  | "c" => some reqR9EntryC
  | "d" => some reqR9EntryD
  | _ => none

def reqR9TypingA :
    ProgramTyping (standardGamma []) reqR9Dictionary reqR9EntryA.body
      reqR9EntryA.type.input reqR9EntryA.type.output := by
  exact ProgramTyping.cons (AtomTyping.lit rfl) ProgramTyping.empty
def reqR9TypingD :
    ProgramTyping (standardGamma []) reqR9Dictionary reqR9EntryD.body
      reqR9EntryD.type.input reqR9EntryD.type.output := by
  simpa [reqR9EntryD] using reqR9TypingA

def reqR9TypingB :
    ProgramTyping (standardGamma []) reqR9Dictionary reqR9EntryB.body
      reqR9EntryB.type.input reqR9EntryB.type.output := by
  apply ProgramTyping.cons
  · apply AtomTyping.word
    exact ⟨reqR9EntryA, StackType.row, by rfl, rfl, rfl⟩
  · exact ProgramTyping.empty

def reqR9TypingC :
    ProgramTyping (standardGamma []) reqR9Dictionary reqR9EntryC.body
      reqR9EntryC.type.input reqR9EntryC.type.output := by
  apply ProgramTyping.cons
  · apply AtomTyping.word
    exact ⟨reqR9EntryB, StackType.row, by rfl, rfl, rfl⟩
  · exact ProgramTyping.empty

def reqR9BoundaryA : KernelEffectBoundary (standardGamma []) reqR9Dictionary
    reqR9EntryA.body reqR9EntryA.type.input reqR9EntryA.type.output :=
  { dependencies := []
    resolved := by simp [reqR9EntryA, resolveKernelProgramDependencies,
      resolveKernelAtomDependencies]
    typing := reqR9TypingA }

def reqR9BoundaryB : KernelEffectBoundary (standardGamma []) reqR9Dictionary
    reqR9EntryB.body reqR9EntryB.type.input reqR9EntryB.type.output :=
  { dependencies := [.word "a" reqR9Type]
    resolved := by simp [reqR9EntryB, reqR9EntryA, reqR9Type, reqR9Dictionary,
      resolveKernelProgramDependencies, resolveKernelAtomDependencies]
    typing := reqR9TypingB }

def reqR9BoundaryC : KernelEffectBoundary (standardGamma []) reqR9Dictionary
    reqR9EntryC.body reqR9EntryC.type.input reqR9EntryC.type.output :=
  { dependencies := [.word "b" reqR9Type]
    resolved := by simp [reqR9EntryC, reqR9EntryB, reqR9EntryA, reqR9Type,
      reqR9Dictionary, resolveKernelProgramDependencies,
      resolveKernelAtomDependencies]
    typing := reqR9TypingC }
def reqR9BoundaryD : KernelEffectBoundary (standardGamma []) reqR9Dictionary
    reqR9EntryD.body reqR9EntryD.type.input reqR9EntryD.type.output :=
  reqR9BoundaryA


example :
    (checkedKernelWordObligation "b" reqR9Dictionary reqR9EntryB (by rfl)
      reqR9BoundaryB).referencedSignatures =
      [{ name := "a", type := reqR9Type }] := by
  rfl

example :
    (composeKernelObligations [
      checkedKernelWordObligation "a" reqR9Dictionary reqR9EntryA (by rfl)
        reqR9BoundaryA,
      checkedKernelWordObligation "b" reqR9Dictionary reqR9EntryB (by rfl)
        reqR9BoundaryB]).result = .accepted := by
  rfl

example :
    (composeKernelObligations [uncheckedKernelWordObligation "unchecked"]).result =
      .unchecked := by
  rfl

example :
    composeKernelObligationResults [
      uncheckedKernelWordObligation "unchecked",
      rejectedKernelWordObligation "rejected" "bad"] = .rejected "bad" := by
  rfl
def main : IO Unit := do
  let parserResult ← IO.Process.output { cmd := "lake", args := #["exe", "firthParserTest"] }
  if parserResult.exitCode != 0 then throw <| IO.userError parserResult.stderr
  let gamma := standardGamma []
  let d := emptyDictionary
  let c := defaultCosts
  let lit value := Value.literal (.int value)
  let obligationA := checkedKernelWordObligation "a" reqR9Dictionary
    reqR9EntryA (by rfl) reqR9BoundaryA
  let obligationB := checkedKernelWordObligation "b" reqR9Dictionary
    reqR9EntryB (by rfl) reqR9BoundaryB
  let obligationC := checkedKernelWordObligation "c" reqR9Dictionary
    reqR9EntryC (by rfl) reqR9BoundaryC
  let unrelated :=
    checkedKernelWordObligation "d" reqR9Dictionary reqR9EntryD (by rfl)
      reqR9BoundaryD
  let vocabulary := composeKernelObligations
    [obligationA, obligationB, obligationC, unrelated]
  runTest "per-word vocabulary checks compose"
    (vocabulary.result == .accepted)
  -- Every comparison on every pair of edge integers, through the surface
  -- table. The values are written in strictly ascending order, so the
  -- expected answers come from their positions, not from `Int`'s order.
  let ascending : List Int := [-9223372036854775808, -9223372036854775807, -2, -1, 0, 1, 2,
    9223372036854775806, 9223372036854775807]
  for (left, i) in ascending.zipIdx do
    for (right, j) in ascending.zipIdx do
      for (surface, expected) in [("<", decide (i < j)), ("=", i == j), ("<=", decide (i ≤ j)),
          (">", decide (i > j)), (">=", decide (i ≥ j))] do
        let result := (gamma.primitive (.ofSurface surface)).bind
          (·.delta [.literal (.int right), .literal (.int left)])
        runTest s!"{left} {right} prim {surface}"
          (result == some [.literal (.bool expected)])
  let invalidated := invalidateKernelWordObligations "a"
    [obligationA, obligationB, obligationC, unrelated]
  runTest "changed word invalidates transitive dependants"
    (match invalidated with
    | [a, b, c, unaffected] =>
        a.result == .unchecked && b.result == .unchecked &&
          c.result == .unchecked && unaffected.result == .accepted
    | _ => false)
  -- S-LIT, S-DUP, S-DROP, S-SWAP.
  let structural :=
    { stack := ([] : Stack),
      program := .cons (.lit (.int 7)) (.cons (.lit (.int 8)) (.cons .drop .empty)) }
  runTest "structural atoms"
    (expectTerminalStack [lit 7] (run gamma d c 20 structural))
  runTest "dup preserves both values"
    (expectTerminalStack [lit 7, lit 7]
      (run gamma d c 20 { stack := [], program := .cons (.lit (.int 7)) (.cons .dup .empty) }))
  runTest "swap preserves order"
    (expectTerminalStack [lit 7, lit 8]
      (run gamma d c 20 { stack := [], program := (.cons (.lit (.int 7))
        (.cons (.lit (.int 8)) (.cons .swap .empty))) }))
  runTest "parameterised cost"
    (expectTerminalCost 3 (run gamma d { c with atom := fun _ => 3 } 10
      { stack := [], program := .cons (.lit (.int 0)) .empty }))
  -- S-QUOT, S-CALL, and S-PUSH.
  let callResult := run gamma d c 20
    { stack := [], program := .cons (.quotation (.cons (.lit (.int 9)) .empty))
        (.cons .call .empty) }
  runTest "quotation call" (expectTerminalStack [lit 9] callResult)
  let closedQuotationResult := run gamma d c 20
    { stack := [], program := .cons (.quotation .empty) .empty }
  runTest "S-QUOT closed usage is many" (match closedQuotationResult with
    | .terminal { stack := [.quotation .empty .many], .. } _ _ => true
    | _ => false)
  let nestedCaptureQuotationResult := run gamma d c 20
    { stack := [], program := .cons (.quotation
        (.cons (.push (.world (testWorld 0))) .empty)) .empty }
  runTest "S-QUOT recursive capture footprint is linear" (match nestedCaptureQuotationResult with
    | .terminal { stack := [.quotation body .linear], .. } _ _ =>
        body == .cons (.push (.world (testWorld 0))) .empty
    | _ => false)
  -- S-DIP preserves the value by administrative push.
  let dipResult := run gamma d c 20
    { stack := [], program := .cons (.lit (.int 4))
        (.cons (.quotation (.cons (.lit (.int 5)) .empty)) (.cons .dip .empty)) }
  runTest "dip" (expectTerminalStack [lit 4, lit 5] dipResult)
  -- S-COMP, then S-CALL.
  let composed := .cons (.quotation (.cons (.lit (.int 1)) .empty))
    (.cons (.quotation (.cons (.lit (.int 2)) .empty)) (.cons .compose (.cons .call .empty)))
  runTest "compose" (expectTerminalStack [lit 2, lit 1]
    (run gamma d c 30 { stack := [], program := composed }))
  -- S-QUOTE captures a linear World value and records linear ownership.
  let captureResult := run gamma d c 20
    { stack := [.world (testWorld 0)], program := .cons .quote .empty }
  let capturedLinear := match captureResult with
    | .terminal { stack := .quotation body .linear :: _, .. } _ _ =>
        body == .cons (.push (.world (testWorld 0))) .empty
    | _ => false
  runTest "linear quote capture" capturedLinear
  runTest "compose usage meet" (match step gamma d c
    { stack := [.quotation .empty .linear, .quotation .empty .many], program := .cons .compose .empty } with
    | .stepped { stack := [.quotation .empty .linear], program := .empty } 1 => true
    | _ => false)
  runTest "compose many then linear remains linear" (match step gamma d c
    { stack := [.quotation .empty .many, .quotation .empty .linear], program := .cons .compose .empty } with
    | .stepped { stack := [.quotation .empty .linear], program := .empty } 1 => true
    | _ => false)
  runTest "compose many and many remains many" (match step gamma d c
    { stack := [.quotation .empty .many, .quotation .empty .many], program := .cons .compose .empty } with
    | .stepped { stack := [.quotation .empty .many], program := .empty } 1 => true
    | _ => false)
  -- S-IF-T and S-IF-F, with exact selected values.
  let ifProgram condition :=
    .cons (.lit (.bool condition))
      (.cons (.quotation (.cons (.lit (.int 1)) .empty))
        (.cons (.quotation (.cons (.lit (.int 2)) .empty)) (.cons .ifThenElse .empty)))
  runTest "if true" (expectTerminalStack [lit 1]
    (run gamma d c 20 { stack := [], program := ifProgram true }))
  runTest "if false" (expectTerminalStack [lit 2]
    (run gamma d c 20 { stack := [], program := ifProgram false }))
  -- S-WORD and S-PRIM.
  let words : Dictionary := fun name =>
    if name == "one" then some { type := { rowVariables := ["ρ"], input := .row "ρ", output := .snoc (.row "ρ") (.base .int .many) },
                                    body := .cons (.lit (.int 1)) .empty }
    else none
  runTest "dictionary word" (expectTerminalStack [lit 1]
    (run gamma words c 20 { stack := [], program := .cons (.word "one") .empty }))
  runTest "word cost" (expectTerminalCost 5
    (run gamma words { c with unfold := 4 } 20
      { stack := [], program := .cons (.word "one") .empty }))
  runTest "primitive add" (expectTerminalStack [lit 7]
    (run gamma d c 20 { stack := [], program := (.cons (.lit (.int 3))
      (.cons (.lit (.int 4)) (.cons (.prim (.int .add)) .empty))) }))
  runTest "primitive world" (expectTerminalStack
      [.literal (.text [104, 105, 10]), .world greetedWorld]
    (run gamma d c 20 { stack := [.world greetWorld], program := .cons (.prim (.io .readAll)) .empty }))
  runTest "primitive cost" (expectTerminalCost 10
    (run gamma d { c with primitive := fun _ => 5 } 20
      { stack := [.world greetWorld], program := (.cons (.prim (.io .readAll))
        (.cons (.prim (.io .writeOut)) .empty)) }))
  let consumedTrace := quoteCallStart :: quoteCallTrace
  runTest "finite at-most-once" (decide (traceConsumed consumedTrace).Nodup)
  runTest "finite exact-once event count" (traceConsumed consumedTrace == [1])
  -- A recursive word demonstrates that execution may diverge. Fuel is a driver
  -- artefact that keeps this executable total; it is not kernel semantics, and
  -- genuine kernel divergence remains divergence.
  let loopWords : Dictionary := fun name =>
    if name == "loop" then some { type := { rowVariables := ["ρ"], input := .row "ρ", output := .row "ρ" },
                                    body := .cons (.word "loop") .empty }
    else none
  runTest "fuel-bounded divergence"
    (expectOutOfFuel (run gamma loopWords c 12 { stack := [], program := .cons (.word "loop") .empty }))
  let terminalOracle := runOracle gamma d c 0
    { stack := [.world (testWorld 7), .literal (.int 3)], program := .empty }
  runTest "oracle terminal captures residual and World state"
    (terminalOracle.status == .terminal &&
      terminalOracle.residualStack == [.world (testWorld 7), .literal (.int 3)] &&
      terminalOracle.residualProgram == .empty &&
      terminalOracle.worldState == [testWorld 7] &&
      terminalOracle.fuelBudget == 0 &&
      terminalOracle.steps == 0 &&
      terminalOracle.cost == 0)
  let nestedWorldOracle := runOracle gamma d c 0
    { stack := [.quotation (.cons (.push (.world (testWorld 8))) .empty) .linear], program := .empty }
  runTest "oracle observes Worlds captured in quotations"
    (nestedWorldOracle.worldState == [testWorld 8])
  let residualProgramWorldOracle := runOracle gamma d c 0
    { stack := [], program := .cons (.push (.world (testWorld 9))) .empty }
  runTest "oracle observes Worlds in residual programs"
    (residualProgramWorldOracle.status == .fuelExhausted &&
      residualProgramWorldOracle.worldState == [testWorld 9])
  let differentTraceOracle := runOracle gamma d c 2
    { stack := [.world (testWorld 7), .literal (.int 3)],
      program := .cons (.lit (.int 9)) (.cons .drop .empty) }
  runTest "oracle semantic equality ignores execution accounting"
    (compareOracleResults terminalOracle differentTraceOracle == .equivalent)
  let stuckOracle := runOracle gamma d c 0
    { stack := [], program := .cons .drop .empty }
  runTest "oracle stuck preserves residual state"
    (stuckOracle.status == .stuck &&
      stuckOracle.residualStack == [] &&
      stuckOracle.residualProgram == .cons .drop .empty &&
      stuckOracle.worldState == [] &&
      stuckOracle.steps == 0 &&
      stuckOracle.cost == 0)
  let fuelOracle := runOracle gamma loopWords c 2
    { stack := [], program := .cons (.word "loop") .empty }
  runTest "oracle fuel exhaustion preserves residual state"
    (fuelOracle.status == .fuelExhausted &&
      fuelOracle.residualStack == [] &&
      fuelOracle.residualProgram == .cons (.word "loop") .empty &&
      fuelOracle.worldState == [] &&
      fuelOracle.fuelBudget == 2 &&
      fuelOracle.steps == 2 &&
      fuelOracle.cost == 2)
  runTest "oracle comparison accepts equivalent terminal runs"
    (compareOracleResults terminalOracle terminalOracle == .equivalent)
  runTest "oracle comparison marks equal-budget exhaustion inconclusive"
    (compareOracleResults fuelOracle fuelOracle == .inconclusive)
  let otherBudgetFuelOracle := runOracle gamma loopWords c 3
    { stack := [], program := .cons (.word "loop") .empty }
  runTest "oracle comparison rejects unequal exhaustion budgets"
    (compareOracleResults fuelOracle otherBudgetFuelOracle == .mismatch)
  runTest "oracle comparison rejects one-sided exhaustion"
    (compareOracleResults fuelOracle terminalOracle == .mismatch)
  let terminalTarget : TargetObservation :=
    { status := .terminal
      residualStack := terminalOracle.residualStack
      residualProgram := terminalOracle.residualProgram
      worldState := terminalOracle.worldState
      fuelBudget := terminalOracle.fuelBudget
      cost := 9 }
  runTest "target conformance accepts semantic terminal with target kappa cost"
    (compareTargetObservation terminalOracle terminalTarget 9 == .equivalent)
  let stuckTarget : TargetObservation :=
    { status := .stuck
      residualStack := stuckOracle.residualStack
      residualProgram := stuckOracle.residualProgram
      worldState := stuckOracle.worldState
      fuelBudget := stuckOracle.fuelBudget
      cost := 0 }
  runTest "target conformance accepts matching stuck outcome"
    (compareTargetObservation stuckOracle stuckTarget 0 == .equivalent)
  let fuelTarget : TargetObservation :=
    { status := .fuelExhausted
      residualStack := fuelOracle.residualStack
      residualProgram := fuelOracle.residualProgram
      worldState := fuelOracle.worldState
      fuelBudget := fuelOracle.fuelBudget
      cost := 100 }
  runTest "target conformance makes equal-budget fuel inconclusive"
    (compareTargetObservation fuelOracle fuelTarget 100 == .inconclusive)
  runTest "target conformance rejects unequal fuel budgets"
    (compareTargetObservation fuelOracle
      { fuelTarget with fuelBudget := 3 } 100 == .mismatch)
  runTest "target conformance rejects one-sided fuel exhaustion"
    (compareTargetObservation fuelOracle terminalTarget 9 == .mismatch)
  runTest "target conformance rejects a target trap"
    (compareTargetObservation stuckOracle
      { stuckTarget with status := .trap } 0 == .mismatch)
  runTest "target conformance rejects residual program mismatch"
    (compareTargetObservation terminalOracle
      { terminalTarget with residualProgram := .cons .drop .empty } 9 == .mismatch)
  runTest "target conformance rejects World observation mismatch"
    (compareTargetObservation terminalOracle
      { terminalTarget with worldState := [testWorld 99] } 9 == .mismatch)
  runTest "target conformance rejects residual mismatch"
    (compareTargetObservation terminalOracle
      { terminalTarget with residualStack := [] } 9 == .mismatch)
  runTest "target conformance rejects kappa mismatch"
    (compareTargetObservation terminalOracle terminalTarget 8 == .mismatch)
  runTest "target conformance rejects explicit target rejection"
    (compareTargetObservation terminalOracle
      { terminalTarget with status := .rejected } 9 == .mismatch)
  let loopLive : AConfig :=
    { stack := [.world 0 (testWorld 7)], program := .cons (.word "loop") .empty, nextTag := 1 }
  runTest "loop witness retains live tag"
    (taggedLinearTags loopLive == [0] && taggedLinearTags loopLive == [0])
  let customGamma := { gamma with
    literalType := fun _ => none
    primitive := fun name => if name == .named "custom" then
      some { inputs := [], outputs := [.base .int .many],
             run := fun _ => some [.literal (.int 42)] }
      else none }
  runTest "Gamma controls literals" (match run customGamma d c 2
    { stack := [], program := .cons (.lit (.int 1)) .empty } with
    | .stuck _ 0 0 => true
    | _ => false)
  runTest "Gamma controls primitive delta" (expectTerminalStack [lit 42]
    (run customGamma d c 2 { stack := [], program := .cons (.prim (.named "custom")) .empty }))
  -- The elaborator is the rejection point for malformed or ill-typed input;
  -- a stuck result here records that the unchecked driver received such input.
  runTest "malformed input is stuck" (match run gamma d c 2
    { stack := [], program := .cons .drop .empty } with
    | .stuck _ 0 0 => true
    | _ => false)
  runTest "S-PUSH has zero kappa cost" (match step gamma d { c with atom := fun _ => 99 }
    { stack := [], program := .cons (.push (.literal (.int 9))) .empty } with
    | .stepped { stack := [Value.literal (.int 9)], program := .empty } 0 => true
    | _ => false)
  runTest "one transition with one fuel" (expectTerminalStack [lit 1]
    (run gamma d c 1 { stack := [], program := .cons (.lit (.int 1)) .empty }))
  runTest "terminal needs no fuel"
    (match run gamma d c 0 { stack := [], program := .empty } with
     | .terminal _ 0 0 => true
     | _ => false)
  let adapter program stack fuel := runOracleAdapter gamma d program stack c fuel
  runTest "oracle adapter maps literals" (
    (adapter (.cons (.lit (.int 1)) .empty) [] 1).residualStack ==
      [Value.literal (.int 1)])
  runTest "oracle adapter maps quotations and World captures" (
    let body := .cons (.push (.world (testWorld 8))) .empty
    let result := adapter (.cons (.quotation body) .empty) [] 1
    result.status == .terminal && result.worldState == [testWorld 8])
  runTest "oracle adapter maps dup drop and swap" (
    let duplicated := adapter (.cons .dup .empty)
      [Value.literal (.int 3)] 1
    let dropped := adapter (.cons .drop .empty)
      [Value.literal (.int 3)] 1
    let swapped := adapter (.cons .swap .empty)
      [Value.literal (.int 2), Value.literal (.int 1)] 1
    duplicated.residualStack == [Value.literal (.int 3), Value.literal (.int 3)] &&
      dropped.residualStack == [] &&
      swapped.residualStack == [Value.literal (.int 1), Value.literal (.int 2)])
  runTest "oracle adapter maps dip call and compose" (
    let first := .cons (.lit (.int 1)) .empty
    let second := .cons (.lit (.int 2)) .empty
    let dipped := adapter (.cons .dip .empty)
      [.quotation first .many, Value.literal (.int 9)] 10
    let called := adapter (.cons .call .empty)
      [.quotation first .many] 10
    let composed := adapter (.cons .compose (.cons .call .empty))
      [.quotation second .many, .quotation first .many] 10
    dipped.residualStack == [Value.literal (.int 9), Value.literal (.int 1)] &&
      called.residualStack == [Value.literal (.int 1)] &&
      composed.residualStack == [Value.literal (.int 2), Value.literal (.int 1)])
  runTest "oracle adapter maps quote and conditional branches" (
    let trueBranch := .cons (.lit (.int 1)) .empty
    let falseBranch := .cons (.lit (.int 2)) .empty
    let quoted := adapter (.cons .quote .empty)
      [Value.literal (.int 4)] 1
    let branched := adapter (.cons .ifThenElse .empty)
      [.quotation falseBranch .many, .quotation trueBranch .many,
        Value.literal (.bool true)] 2
    quoted.status == .terminal &&
      branched.residualStack == [Value.literal (.int 1)])
  runTest "oracle adapter maps dictionary words and primitives" (
    let wordResult := runOracleAdapter gamma words
      (.cons (.word "one") .empty) [] c 10
    let tunedCosts := { c with
      atom := fun _ => 3
      primitive := fun _ => 5 }
    let primitiveResult := runOracleAdapter gamma d
      (.cons (.lit (.int 3)) (.cons (.lit (.int 4))
        (.cons (.prim (.int .add)) .empty))) [] tunedCosts 10
    let customResult := runOracleAdapter customGamma d
      (.cons (.prim (.named "custom")) .empty) [] c 1
    wordResult.residualStack == [Value.literal (.int 1)] &&
      primitiveResult.residualStack == [Value.literal (.int 7)] &&
      primitiveResult.cost == 11 &&
      customResult.residualStack == [Value.literal (.int 42)])
  runTest "oracle adapter preserves residuals and linear World state" (
    let initial := [Value.world (testWorld 7)]
    let result := runOracleAdapter gamma d .empty initial c 0
    let fuelResult := runOracleAdapter gamma d
      (.cons (.push (.world (testWorld 9))) .empty) [] c 0
    result.status == .terminal &&
      result.residualStack == initial &&
      result.worldState == [testWorld 7] &&
      result.fuelBudget == 0 &&
      fuelResult.status == .fuelExhausted &&
      fuelResult.residualProgram == .cons (.push (.world (testWorld 9))) .empty &&
      fuelResult.worldState == [testWorld 9])
  let erasureResult ← IO.Process.output { cmd := "lake", args := #["exe", "firthErasureTest"] }
  if erasureResult.exitCode != 0 then throw <| IO.userError erasureResult.stderr
  let stackEffectResult ← IO.Process.output { cmd := "lake", args := #["exe", "firthStackEffectTest"] }
  if stackEffectResult.exitCode != 0 then throw <| IO.userError stackEffectResult.stderr
  IO.println "all interpreter tests passed"
