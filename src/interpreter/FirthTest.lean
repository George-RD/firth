import Firth.Interpreter
import Firth.OracleAdapter
import Firth.KernelMetatheory
import Firth.Linearity

open Firth.Interpreter

def testPolicy : PrimitiveOwnershipPolicy where
  authorised := fun name consumed produced =>
    (name ∈ ["addInt", "subInt", "mulInt", "ltInt", "eqInt", "leInt", "gtInt", "geInt", "divInt", "modInt", "andBool", "orBool",
        "notBool", "intSeqEmpty", "intSeqLen", "intSeqAt", "intSeqPush", "intSeqSet",
        "boolSeqEmpty", "boolSeqLen", "boolSeqAt", "boolSeqPush", "boolSeqSet",
        "textLen", "textAt", "textSlice", "textConcat", "textEq", "textLt", "textToBytes",
        "textFromBytes"] ∧
      consumed = [] ∧ produced = []) ∨
    (name == "makeWorld" ∧ consumed = [] ∧ produced.length = 1) ∨
    (name == "consumeWorld" ∧ consumed.length = 1 ∧ produced = [])

abbrev examplePolicy := testPolicy
abbrev exampleGamma := defaultGamma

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
#print axioms annotated_dictionary_self_recursive_witness

example (tag : Tag) (value : Literal) :
    taggedLinearTagsValue (.literal tag value) = [] := by
  rfl

example (tag : Tag) (payload : Nat) :
    taggedLinearTagsValue (.world tag payload) = [tag] := by
  rfl

example (tag : Tag) :
    taggedLinearTagsValue (.quotation tag .empty .many) = [] := by
  rfl

example (tag : Tag) :
    taggedLinearTagsValue (.quotation tag .empty .linear) = [tag] := by
  rfl

example (tag : Tag) :
    ∃ step : InstrumentedStep testPolicy defaultGamma emptyDictionary defaultCosts
        { stack := [.literal tag (.int 7)], program := .cons .dup .empty, nextTag := tag + 1 }
        { stack := [.literal tag (.int 7), .literal tag (.int 7)], program := .empty,
          nextTag := tag + 1 }, True := by
  exact ⟨.dup rfl, trivial⟩

example (tag : Tag) :
    ¬ taggedLinearTagsValue (.world tag 0) = [] := by
  intro h
  cases h

example (tag : Tag) :
    ¬ taggedLinearTagsValue (.quotation tag .empty .linear) = [] := by
  intro h
  cases h

example : InstrumentedStep testPolicy defaultGamma emptyDictionary defaultCosts
    { stack := [.quotation 10 .empty .many, .quotation 11 .empty .many,
        .literal 12 (.bool true)],
      program := .cons .ifThenElse .empty, nextTag := 13 }
    { stack := [], program := .empty, nextTag := 13 } := by
  exact .ifThenElse rfl rfl

example : ∃ (dictionary : Dictionary) (annotated : String → Option AProgram),
    AnnotatedDictionary dictionary annotated :=
  annotated_dictionary_self_recursive_witness

example : PrimitiveStackContract "makeWorld" [] [.world 5 0] :=
  .makeWorld

example : PrimitiveStackContract "consumeWorld" [.world 5 0] [] :=
  .consumeWorld

example : testPolicy.authorised "makeWorld" [] [5] :=
  by simp [testPolicy]

example : testPolicy.authorised "consumeWorld" [5] [] :=
  by simp [testPolicy]

example : ∃ step : InstrumentedStep testPolicy defaultGamma emptyDictionary defaultCosts
    { stack := [], program := .cons (.prim "makeWorld") .empty, nextTag := 0 }
    { stack := [.world 5 0], program := .empty, nextTag := 6 }, True := by
  let specification : PrimitiveSpec :=
    { input := .row "ρ", output := .snoc (.row "ρ") (.base .world .linear),
      delta := makeWorldDelta }
  let contract : PrimitiveTagContract testPolicy defaultGamma "makeWorld" [] [.world 5 0] .empty
      specification [] [.world 0] [] [] [] [5] 0 6 :=
    { name_resolves := by simp [specification, defaultGamma]
      input_erases := by simp [eraseValue]
      delta := rfl
      output_erases := rfl
      input_partition := by simp [taggedLinearTagsValueList]
      output_partition := by intro tag; simp [taggedLinearTagsValueList, taggedLinearTagsValue]
      retained_nodup := by simp
      consumed_nodup := by simp
      produced_nodup := by simp
      retained_exact := by simp [taggedLinearTagsValueList]
      consumed_exact := by simp [taggedLinearTagsValueList]
      produced_exact := by intro tag; simp [taggedLinearTagsValueList, taggedLinearTagsValue]
      retained_unchanged := by simp [taggedLinearTagsValueList]
      consumed_absent := by simp [taggedLinearTagsValueList, taggedLinearTagsProgram]
      produced_fresh := by intro tag htag; simp at htag; subst tag; exact ⟨by decide, by decide⟩
      output_residue_nodup := by simp [taggedLinearTagsValueList, taggedLinearTagsValue,
        taggedLinearTagsProgram]
      frontier_monotone := by decide
      row_tail_retained := by simp
      stack_contract := .makeWorld
      authorised := by simp [testPolicy] }
  exact ⟨.prim (specification := specification) (plainInput := [])
    (plainOutput := [.world 0]) (rowTail := []) (retained := [])
    (consumed := []) (produced := [5])
    ⟨specification, [], [.world 0], [], [], [], [5], contract⟩, trivial⟩

example : ∃ step : InstrumentedStep testPolicy defaultGamma emptyDictionary defaultCosts
    { stack := [.world 0 7], program := .cons (.prim "consumeWorld") .empty, nextTag := 1 }
    { stack := [], program := .empty, nextTag := 1 }, True := by
  let specification : PrimitiveSpec :=
    { input := .snoc (.row "ρ") (.base .world .linear), output := .row "ρ",
      delta := consumeWorldDelta }
  let contract : PrimitiveTagContract testPolicy defaultGamma "consumeWorld" [.world 0 7] [] .empty
      specification [.world 7] [] [] [] [0] [] 1 1 :=
    { name_resolves := by simp [specification, defaultGamma]
      input_erases := by simp [eraseValue]
      delta := rfl
      output_erases := rfl
      input_partition := by intro tag; simp [taggedLinearTagsValueList, taggedLinearTagsValue]
      output_partition := by simp [taggedLinearTagsValueList]
      retained_nodup := by simp
      consumed_nodup := by simp
      produced_nodup := by simp
      retained_exact := by simp [taggedLinearTagsValueList]
      consumed_exact := by intro tag; simp [taggedLinearTagsValueList, taggedLinearTagsValue]
      produced_exact := by simp [taggedLinearTagsValueList]
      retained_unchanged := by simp [taggedLinearTagsValueList, taggedLinearTagsValue,
        ownershipContains]
      consumed_absent := by intro tag htag; simp [taggedLinearTagsValueList,
        taggedLinearTagsValue, taggedLinearTagsProgram, ownershipContains] at htag ⊢
      produced_fresh := by simp
      output_residue_nodup := by simp [taggedLinearTagsValueList, taggedLinearTagsProgram]
      frontier_monotone := by decide
      row_tail_retained := by simp
      stack_contract := .consumeWorld
      authorised := by simp [testPolicy] }
  exact ⟨.prim (specification := specification) (plainInput := [.world 7])
    (plainOutput := []) (rowTail := []) (retained := []) (consumed := [0])
    (produced := []) ⟨specification, [.world 7], [], [], [], [0], [], contract⟩, trivial⟩

def consumedWorldBefore : AConfig :=
  { stack := [.world 0 7], program := .cons (.prim "consumeWorld") .empty,
    nextTag := 1 }

def consumedWorldAfter : AConfig :=
  { stack := [], program := .empty, nextTag := 1 }

example : consumed consumedWorldBefore consumedWorldAfter = [0] := by
  rfl

example : (traceConsumed [consumedWorldBefore, consumedWorldAfter]).Nodup := by
  decide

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
  { stack := [.world 0 7], program := .cons .quote .empty, nextTag := 1 }

def quoteAfter : AConfig :=
  { stack := [.quotation 1 (.cons (.push (.world 0 7)) .empty) .linear],
    program := .empty, nextTag := 2 }

example : InstrumentedTrace testPolicy defaultGamma emptyDictionary defaultCosts
    quoteBefore [quoteAfter] ∧ taggedLinearTags quoteBefore = [0] ∧
      taggedLinearTags quoteAfter = [1, 0] := by
  refine ⟨⟨.quote, trivial⟩, rfl, rfl⟩

example : InstrumentedTrace testPolicy defaultGamma emptyDictionary defaultCosts
    { stack := [.quotation 1 (.cons (.push (.world 0 7)) .empty) .linear],
      program := .cons .call .empty, nextTag := 2 }
    [{ stack := [], program := .cons (.push (.world 0 7)) .empty, nextTag := 2 },
      { stack := [.world 0 7], program := .empty, nextTag := 2 }] ∧
      consumed
        { stack := [.quotation 1 (.cons (.push (.world 0 7)) .empty) .linear],
          program := .cons .call .empty, nextTag := 2 }
        { stack := [], program := .cons (.push (.world 0 7)) .empty, nextTag := 2 } = [1] := by
  refine ⟨⟨.call, ⟨.push, trivial⟩⟩, rfl⟩

example : InstrumentedTrace testPolicy defaultGamma emptyDictionary defaultCosts
    { stack := [.quotation 2 .empty .many, .world 0 7],
      program := .cons .dip .empty, nextTag := 3 }
    [{ stack := [], program := .cons (.push (.world 0 7)) .empty, nextTag := 3 },
      { stack := [.world 0 7], program := .empty, nextTag := 3 }] ∧
      taggedLinearTags
        { stack := [.quotation 2 .empty .many, .world 0 7],
          program := .cons .dip .empty, nextTag := 3 } = [0] ∧
      taggedLinearTags
        { stack := [], program := .cons (.push (.world 0 7)) .empty, nextTag := 3 } = [0] := by
  refine ⟨⟨.dip, ⟨.push, trivial⟩⟩, rfl, rfl⟩

example : InstrumentedTrace testPolicy defaultGamma emptyDictionary defaultCosts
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
    InfiniteInstrumentedTrace testPolicy defaultGamma dictionary defaultCosts run := by
  let entry : WordEntry :=
    { type := { rowVariables := ["ρ"], input := .row "ρ", output := .row "ρ" },
      body := .cons (.word "loop") .empty }
  let dictionary : Dictionary := fun _ => some entry
  let live : AConfig :=
    { stack := [.world 0 7], program := .cons (.word "loop") .empty, nextTag := 1 }
  let run : Nat → AConfig := fun _ => live
  refine ⟨dictionary, run, ?_⟩
  constructor
  · intro n
    exact .word (name := "loop") (body := .cons (.word "loop") .empty)
      (stack := [.world 0 7]) (rest := .empty) (nextTag := 1) (nextTag' := 1) (by
        refine ⟨entry, ?_, ?_⟩
        · simp [dictionary, entry]
        · exact ⟨rfl, Nat.le_refl _, by simp [taggedLinearTagsProgram, taggedLinearTagsAtom]⟩)
  · refine ⟨0, ?_⟩
    intro n
    simp [run, live, taggedLinearTags, taggedLinearTagsValue,
      taggedLinearTagsProgram, taggedLinearTagsAtom]

def makeWorldLiftContractWitness : ∃ output nextTag',
    PrimitiveTagContract testPolicy defaultGamma "makeWorld" [] output .empty
      { input := .row "ρ", output := .snoc (.row "ρ") (.base .world .linear), delta := makeWorldDelta }
      [] [.world 0] [] [] [] [5] 0 nextTag' := by
  let specification : PrimitiveSpec :=
    { input := .row "ρ", output := .snoc (.row "ρ") (.base .world .linear),
      delta := makeWorldDelta }
  let contract : PrimitiveTagContract testPolicy defaultGamma "makeWorld" [] [.world 5 0] .empty
      specification [] [.world 0] [] [] [] [5] 0 6 :=
    { name_resolves := by rfl
      input_erases := rfl
      delta := rfl
      output_erases := rfl
      input_partition := by
        intro tag
        change tag ∈ [] ↔ tag ∈ [] ∨ tag ∈ []
        constructor
        · intro htag; cases htag
        · intro htag; cases htag with
          | inl htag => cases htag
          | inr htag => cases htag
      output_partition := by
        intro tag
        change tag ∈ [5] ↔ tag ∈ [] ∨ tag ∈ [5]
        constructor
        · intro htag; exact Or.inr htag
        · intro htag
          cases htag with
          | inl htag => cases htag
          | inr htag => exact htag
      retained_nodup := List.nodup_nil
      consumed_nodup := List.nodup_nil
      produced_nodup := List.nodup_cons.mpr
        ⟨(by intro htag; cases htag), List.nodup_nil⟩
      retained_exact := by
        intro tag
        change tag ∈ [] ↔ tag ∈ [] ∧ tag ∈ [5]
        constructor
        · intro htag; cases htag
        · intro htag; cases htag.1
      consumed_exact := by
        intro tag
        change tag ∈ [] ↔ tag ∈ [] ∧ tag ∉ [5]
        constructor
        · intro htag; cases htag
        · intro htag; cases htag.1
      produced_exact := by
        intro tag
        change tag ∈ [5] ↔ tag ∈ [5] ∧ tag ∉ []
        constructor
        · intro htag
          exact ⟨htag, fun h => (List.not_mem_nil h).elim⟩
        · intro htag; exact htag.1
      retained_unchanged := by
        change [] = List.filter (fun tag => ownershipContains [5] tag) []
        rfl
      consumed_absent := by
        intro tag htag
        cases htag
      produced_fresh := by
        intro tag htag
        have htag' : tag = 5 := List.mem_singleton.mp htag
        subst tag
        exact ⟨by decide, by decide⟩
      output_residue_nodup := by
        change ([5] ++ []).Nodup
        exact List.nodup_cons.mpr
          ⟨(by intro htag; cases htag), List.nodup_nil⟩
      frontier_monotone := by decide
      row_tail_retained := by
        intro tag htag
        cases htag
      stack_contract := .makeWorld
      authorised := by
        change _ ∨ ("makeWorld" == "makeWorld" ∧ [] = [] ∧ [5].length = 1) ∨ _
        exact Or.inr (Or.inl ⟨rfl, rfl, rfl⟩) }
  exact ⟨[.world 5 0], 6, contract⟩

#print axioms makeWorldLiftContractWitness

theorem filterContainsEqSelf_explicit : ∀ (source candidates : Ownerships),
      (∀ tag, tag ∈ candidates → tag ∈ source) →
      candidates.filter (fun tag => ownershipContains source tag) = candidates := by
    intro source candidates hsubset
    induction candidates with
    | nil => rfl
    | cons head tail ih =>
      have hhead : ownershipContains source head = true :=
        ownershipContains_eq_true_iff_mem.mpr (hsubset head List.mem_cons_self)
      simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.filter, hhead]
      exact congrArg (List.cons head) (ih (by
        intro tag htag
        exact hsubset tag (List.mem_cons_of_mem head htag)))

theorem examplePrimitiveTagLift_addInt :
    PrimitiveTagLift examplePolicy exampleGamma "addInt" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspecification : specification =
      { input := .snoc (.snoc (.row "ρ") (.base .int .many)) (.base .int .many),
        output := .snoc (.row "ρ") (.base .int .many), delta := addIntDelta } :=
    (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, addIntDelta] at hdelta; cases hdelta
  | cons rightValue inputTail =>
    cases rightValue with
    | quotation rightTag body usage => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, addIntDelta] at hdelta; cases hdelta
    | world rightTag payload => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, addIntDelta] at hdelta; cases hdelta
    | literal rightTag rightLiteral =>
      cases rightLiteral with
      | bool right => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, addIntDelta] at hdelta; cases hdelta
      | unit => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, addIntDelta] at hdelta; cases hdelta
      | intSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, addIntDelta] at hdelta; cases hdelta
      | boolSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, addIntDelta] at hdelta; cases hdelta
      | text _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, addIntDelta] at hdelta; cases hdelta
      | int right =>
        cases inputTail with
        | nil => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, addIntDelta] at hdelta; cases hdelta
        | cons leftValue tail =>
          cases leftValue with
          | quotation leftTag body usage => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, addIntDelta] at hdelta; cases hdelta
          | world leftTag payload => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, addIntDelta] at hdelta; cases hdelta
          | literal leftTag leftLiteral =>
            cases leftLiteral with
            | bool left => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, addIntDelta] at hdelta; cases hdelta
            | unit => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, addIntDelta] at hdelta; cases hdelta
            | intSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, addIntDelta] at hdelta; cases hdelta
            | boolSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, addIntDelta] at hdelta; cases hdelta
            | text _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, addIntDelta] at hdelta; cases hdelta
            | int left =>
              simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, addIntDelta] at hdelta
              have hplainOutput := Option.some.inj hdelta
              subst plainOutput
              let tailTags := taggedLinearTagsValueList tail
              have htags :
                  taggedLinearTags
                    { stack := .literal rightTag (.int right) ::
                        .literal leftTag (.int left) :: tail,
                      program := .cons (.prim "addInt") residue,
                      nextTag := nextTag } =
                    tailTags ++ taggedLinearTagsProgram residue := by
                simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, taggedLinearTags, taggedLinearTagsValueList,
                  taggedLinearTagsValue, taggedLinearTagsProgram,
                  taggedLinearTagsAtom, tailTags,
                  taggedLinearTagsValueList_eq_foldr]
              unfold InstrumentedWellFormed at hwellformed
              rw [htags] at hwellformed
              let output : AStack := .literal rightTag (.int (left + right)) :: tail
              refine ⟨output, nextTag, ?_, Nat.le_refl _, ?_, ?_⟩
              · simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, eraseValue]
              · refine ⟨
                  { input := .snoc (.snoc (.row "ρ") (.base .int .many))
                      (.base .int .many),
                    output := .snoc (.row "ρ") (.base .int .many),
                    delta := addIntDelta },
                  .literal (.int right) :: .literal (.int left) :: tail.map eraseValue,
                  .literal (.int (left + right)) :: tail.map eraseValue,
                  tailTags, tailTags, [], [], ?_⟩
                refine
                  { name_resolves := hname
                    input_erases := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, eraseValue]
                    delta := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, addIntDelta, eraseValue]
                    output_erases := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, eraseValue]
                    input_partition := ?_
                    output_partition := ?_
                    retained_nodup := ?_
                    consumed_nodup := List.nodup_nil
                    produced_nodup := List.nodup_nil
                    retained_exact := ?_
                    consumed_exact := ?_
                    produced_exact := ?_
                    retained_unchanged := ?_
                    consumed_absent := by
                      intro tag htag
                      cases htag
                    produced_fresh := by
                      intro tag htag
                      cases htag
                    output_residue_nodup := ?_
                    frontier_monotone := Nat.le_refl _
                    row_tail_retained := by
                      intro tag htag
                      exact htag
                    stack_contract := .addInt
                    authorised := Or.inl ⟨by decide, rfl, rfl⟩ }
                · intro tag
                  simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, taggedLinearTagsValueList, taggedLinearTagsValue, tailTags]
                · intro tag
                  simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
                    tailTags]
                · exact (nodup_append_constructive.mp hwellformed.1).1
                · intro tag
                  constructor
                  · intro htag
                    exact ⟨htag, htag⟩
                  · rintro ⟨htag, _⟩
                    exact htag
                · intro tag
                  constructor
                  · intro htag
                    cases htag
                  · rintro ⟨htag, hnot⟩
                    exact (hnot htag).elim
                · intro tag
                  constructor
                  · intro htag
                    cases htag
                  · rintro ⟨htag, hnot⟩
                    exact (hnot htag).elim
                · exact (filterContainsEqSelf_explicit _ tailTags (by
                    intro tag htag
                    simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList,
                      taggedLinearTagsValue, tailTags] using htag)).symm
                · simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
                    tailTags] using hwellformed.1
              · intro tag htag
                apply hwellformed.2 tag
                simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
                  tailTags] using List.mem_append_left
                    (taggedLinearTagsProgram residue) htag


theorem examplePrimitiveTagLift_subInt :
    PrimitiveTagLift examplePolicy exampleGamma "subInt" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspecification : specification =
      { input := .snoc (.snoc (.row "ρ") (.base .int .many)) (.base .int .many),
        output := .snoc (.row "ρ") (.base .int .many), delta := subIntDelta } :=
    (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, subIntDelta] at hdelta; cases hdelta
  | cons rightValue inputTail =>
    cases rightValue with
    | quotation rightTag body usage => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, subIntDelta] at hdelta; cases hdelta
    | world rightTag payload => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, subIntDelta] at hdelta; cases hdelta
    | literal rightTag rightLiteral =>
      cases rightLiteral with
      | bool right => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, subIntDelta] at hdelta; cases hdelta
      | unit => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, subIntDelta] at hdelta; cases hdelta
      | intSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, subIntDelta] at hdelta; cases hdelta
      | boolSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, subIntDelta] at hdelta; cases hdelta
      | text _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, subIntDelta] at hdelta; cases hdelta
      | int right =>
        cases inputTail with
        | nil => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, subIntDelta] at hdelta; cases hdelta
        | cons leftValue tail =>
          cases leftValue with
          | quotation leftTag body usage => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, subIntDelta] at hdelta; cases hdelta
          | world leftTag payload => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, subIntDelta] at hdelta; cases hdelta
          | literal leftTag leftLiteral =>
            cases leftLiteral with
            | bool left => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, subIntDelta] at hdelta; cases hdelta
            | unit => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, subIntDelta] at hdelta; cases hdelta
            | intSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, subIntDelta] at hdelta; cases hdelta
            | boolSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, subIntDelta] at hdelta; cases hdelta
            | text _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, subIntDelta] at hdelta; cases hdelta
            | int left =>
              simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, subIntDelta] at hdelta
              have hplainOutput := Option.some.inj hdelta
              subst plainOutput
              let tailTags := taggedLinearTagsValueList tail
              have htags :
                  taggedLinearTags
                    { stack := .literal rightTag (.int right) ::
                        .literal leftTag (.int left) :: tail,
                      program := .cons (.prim "subInt") residue,
                      nextTag := nextTag } =
                    tailTags ++ taggedLinearTagsProgram residue := by
                simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, taggedLinearTags, taggedLinearTagsValueList,
                  taggedLinearTagsValue, taggedLinearTagsProgram,
                  taggedLinearTagsAtom, tailTags,
                  taggedLinearTagsValueList_eq_foldr]
              unfold InstrumentedWellFormed at hwellformed
              rw [htags] at hwellformed
              let output : AStack := .literal rightTag (.int (left - right)) :: tail
              refine ⟨output, nextTag, ?_, Nat.le_refl _, ?_, ?_⟩
              · simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, eraseValue]
              · refine ⟨
                  { input := .snoc (.snoc (.row "ρ") (.base .int .many))
                      (.base .int .many),
                    output := .snoc (.row "ρ") (.base .int .many),
                    delta := subIntDelta },
                  .literal (.int right) :: .literal (.int left) :: tail.map eraseValue,
                  .literal (.int (left - right)) :: tail.map eraseValue,
                  tailTags, tailTags, [], [], ?_⟩
                refine
                  { name_resolves := hname
                    input_erases := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, eraseValue]
                    delta := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, subIntDelta, eraseValue]
                    output_erases := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, eraseValue]
                    input_partition := ?_
                    output_partition := ?_
                    retained_nodup := ?_
                    consumed_nodup := List.nodup_nil
                    produced_nodup := List.nodup_nil
                    retained_exact := ?_
                    consumed_exact := ?_
                    produced_exact := ?_
                    retained_unchanged := ?_
                    consumed_absent := by
                      intro tag htag
                      cases htag
                    produced_fresh := by
                      intro tag htag
                      cases htag
                    output_residue_nodup := ?_
                    frontier_monotone := Nat.le_refl _
                    row_tail_retained := by
                      intro tag htag
                      exact htag
                    stack_contract := .subInt
                    authorised := Or.inl ⟨by decide, rfl, rfl⟩ }
                · intro tag
                  simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, taggedLinearTagsValueList, taggedLinearTagsValue, tailTags]
                · intro tag
                  simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
                    tailTags]
                · exact (nodup_append_constructive.mp hwellformed.1).1
                · intro tag
                  constructor
                  · intro htag
                    exact ⟨htag, htag⟩
                  · rintro ⟨htag, _⟩
                    exact htag
                · intro tag
                  constructor
                  · intro htag
                    cases htag
                  · rintro ⟨htag, hnot⟩
                    exact (hnot htag).elim
                · intro tag
                  constructor
                  · intro htag
                    cases htag
                  · rintro ⟨htag, hnot⟩
                    exact (hnot htag).elim
                · exact (filterContainsEqSelf_explicit _ tailTags (by
                    intro tag htag
                    simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList,
                      taggedLinearTagsValue, tailTags] using htag)).symm
                · simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
                    tailTags] using hwellformed.1
              · intro tag htag
                apply hwellformed.2 tag
                simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
                  tailTags] using List.mem_append_left
                    (taggedLinearTagsProgram residue) htag


theorem examplePrimitiveTagLift_mulInt :
    PrimitiveTagLift examplePolicy exampleGamma "mulInt" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspecification : specification =
      { input := .snoc (.snoc (.row "ρ") (.base .int .many)) (.base .int .many),
        output := .snoc (.row "ρ") (.base .int .many), delta := mulIntDelta } :=
    (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, mulIntDelta] at hdelta; cases hdelta
  | cons rightValue inputTail =>
    cases rightValue with
    | quotation rightTag body usage => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, mulIntDelta] at hdelta; cases hdelta
    | world rightTag payload => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, mulIntDelta] at hdelta; cases hdelta
    | literal rightTag rightLiteral =>
      cases rightLiteral with
      | bool right => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, mulIntDelta] at hdelta; cases hdelta
      | unit => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, mulIntDelta] at hdelta; cases hdelta
      | intSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, mulIntDelta] at hdelta; cases hdelta
      | boolSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, mulIntDelta] at hdelta; cases hdelta
      | text _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, mulIntDelta] at hdelta; cases hdelta
      | int right =>
        cases inputTail with
        | nil => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, mulIntDelta] at hdelta; cases hdelta
        | cons leftValue tail =>
          cases leftValue with
          | quotation leftTag body usage => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, mulIntDelta] at hdelta; cases hdelta
          | world leftTag payload => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, mulIntDelta] at hdelta; cases hdelta
          | literal leftTag leftLiteral =>
            cases leftLiteral with
            | bool left => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, mulIntDelta] at hdelta; cases hdelta
            | unit => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, mulIntDelta] at hdelta; cases hdelta
            | intSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, mulIntDelta] at hdelta; cases hdelta
            | boolSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, mulIntDelta] at hdelta; cases hdelta
            | text _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, mulIntDelta] at hdelta; cases hdelta
            | int left =>
              simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, mulIntDelta] at hdelta
              have hplainOutput := Option.some.inj hdelta
              subst plainOutput
              let tailTags := taggedLinearTagsValueList tail
              have htags :
                  taggedLinearTags
                    { stack := .literal rightTag (.int right) ::
                        .literal leftTag (.int left) :: tail,
                      program := .cons (.prim "mulInt") residue,
                      nextTag := nextTag } =
                    tailTags ++ taggedLinearTagsProgram residue := by
                simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, taggedLinearTags, taggedLinearTagsValueList,
                  taggedLinearTagsValue, taggedLinearTagsProgram,
                  taggedLinearTagsAtom, tailTags,
                  taggedLinearTagsValueList_eq_foldr]
              unfold InstrumentedWellFormed at hwellformed
              rw [htags] at hwellformed
              let output : AStack := .literal rightTag (.int (left * right)) :: tail
              refine ⟨output, nextTag, ?_, Nat.le_refl _, ?_, ?_⟩
              · simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, eraseValue]
              · refine ⟨
                  { input := .snoc (.snoc (.row "ρ") (.base .int .many))
                      (.base .int .many),
                    output := .snoc (.row "ρ") (.base .int .many),
                    delta := mulIntDelta },
                  .literal (.int right) :: .literal (.int left) :: tail.map eraseValue,
                  .literal (.int (left * right)) :: tail.map eraseValue,
                  tailTags, tailTags, [], [], ?_⟩
                refine
                  { name_resolves := hname
                    input_erases := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, eraseValue]
                    delta := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, mulIntDelta, eraseValue]
                    output_erases := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, eraseValue]
                    input_partition := ?_
                    output_partition := ?_
                    retained_nodup := ?_
                    consumed_nodup := List.nodup_nil
                    produced_nodup := List.nodup_nil
                    retained_exact := ?_
                    consumed_exact := ?_
                    produced_exact := ?_
                    retained_unchanged := ?_
                    consumed_absent := by
                      intro tag htag
                      cases htag
                    produced_fresh := by
                      intro tag htag
                      cases htag
                    output_residue_nodup := ?_
                    frontier_monotone := Nat.le_refl _
                    row_tail_retained := by
                      intro tag htag
                      exact htag
                    stack_contract := .mulInt
                    authorised := Or.inl ⟨by decide, rfl, rfl⟩ }
                · intro tag
                  simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, taggedLinearTagsValueList, taggedLinearTagsValue, tailTags]
                · intro tag
                  simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
                    tailTags]
                · exact (nodup_append_constructive.mp hwellformed.1).1
                · intro tag
                  constructor
                  · intro htag
                    exact ⟨htag, htag⟩
                  · rintro ⟨htag, _⟩
                    exact htag
                · intro tag
                  constructor
                  · intro htag
                    cases htag
                  · rintro ⟨htag, hnot⟩
                    exact (hnot htag).elim
                · intro tag
                  constructor
                  · intro htag
                    cases htag
                  · rintro ⟨htag, hnot⟩
                    exact (hnot htag).elim
                · exact (filterContainsEqSelf_explicit _ tailTags (by
                    intro tag htag
                    simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList,
                      taggedLinearTagsValue, tailTags] using htag)).symm
                · simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
                    tailTags] using hwellformed.1
              · intro tag htag
                apply hwellformed.2 tag
                simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
                  tailTags] using List.mem_append_left
                    (taggedLinearTagsProgram residue) htag


theorem examplePrimitiveTagLift_ltInt :
    PrimitiveTagLift examplePolicy exampleGamma "ltInt" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspecification : specification =
      { input := .snoc (.snoc (.row "ρ") (.base .int .many)) (.base .int .many),
        output := .snoc (.row "ρ") (.base .bool .many), delta := ltIntDelta } :=
    (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, ltIntDelta] at hdelta; cases hdelta
  | cons rightValue inputTail =>
    cases rightValue with
    | quotation rightTag body usage => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, ltIntDelta] at hdelta; cases hdelta
    | world rightTag payload => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, ltIntDelta] at hdelta; cases hdelta
    | literal rightTag rightLiteral =>
      cases rightLiteral with
      | bool right => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, ltIntDelta] at hdelta; cases hdelta
      | unit => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, ltIntDelta] at hdelta; cases hdelta
      | intSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, ltIntDelta] at hdelta; cases hdelta
      | boolSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, ltIntDelta] at hdelta; cases hdelta
      | text _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, ltIntDelta] at hdelta; cases hdelta
      | int right =>
        cases inputTail with
        | nil => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, ltIntDelta] at hdelta; cases hdelta
        | cons leftValue tail =>
          cases leftValue with
          | quotation leftTag body usage => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, ltIntDelta] at hdelta; cases hdelta
          | world leftTag payload => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, ltIntDelta] at hdelta; cases hdelta
          | literal leftTag leftLiteral =>
            cases leftLiteral with
            | bool left => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, ltIntDelta] at hdelta; cases hdelta
            | unit => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, ltIntDelta] at hdelta; cases hdelta
            | intSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, ltIntDelta] at hdelta; cases hdelta
            | boolSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, ltIntDelta] at hdelta; cases hdelta
            | text _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, ltIntDelta] at hdelta; cases hdelta
            | int left =>
              simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, ltIntDelta] at hdelta
              have hplainOutput := Option.some.inj hdelta
              subst plainOutput
              let tailTags := taggedLinearTagsValueList tail
              have htags :
                  taggedLinearTags
                    { stack := .literal rightTag (.int right) ::
                        .literal leftTag (.int left) :: tail,
                      program := .cons (.prim "ltInt") residue,
                      nextTag := nextTag } =
                    tailTags ++ taggedLinearTagsProgram residue := by
                simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, taggedLinearTags, taggedLinearTagsValueList,
                  taggedLinearTagsValue, taggedLinearTagsProgram,
                  taggedLinearTagsAtom, tailTags,
                  taggedLinearTagsValueList_eq_foldr]
              unfold InstrumentedWellFormed at hwellformed
              rw [htags] at hwellformed
              let output : AStack := .literal rightTag (.bool (decide (left < right))) :: tail
              refine ⟨output, nextTag, ?_, Nat.le_refl _, ?_, ?_⟩
              · simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, eraseValue]
              · refine ⟨
                  { input := .snoc (.snoc (.row "ρ") (.base .int .many))
                      (.base .int .many),
                    output := .snoc (.row "ρ") (.base .bool .many),
                    delta := ltIntDelta },
                  .literal (.int right) :: .literal (.int left) :: tail.map eraseValue,
                  .literal (.bool (decide (left < right))) :: tail.map eraseValue,
                  tailTags, tailTags, [], [], ?_⟩
                refine
                  { name_resolves := hname
                    input_erases := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, eraseValue]
                    delta := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, ltIntDelta, eraseValue]
                    output_erases := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, eraseValue]
                    input_partition := ?_
                    output_partition := ?_
                    retained_nodup := ?_
                    consumed_nodup := List.nodup_nil
                    produced_nodup := List.nodup_nil
                    retained_exact := ?_
                    consumed_exact := ?_
                    produced_exact := ?_
                    retained_unchanged := ?_
                    consumed_absent := by
                      intro tag htag
                      cases htag
                    produced_fresh := by
                      intro tag htag
                      cases htag
                    output_residue_nodup := ?_
                    frontier_monotone := Nat.le_refl _
                    row_tail_retained := by
                      intro tag htag
                      exact htag
                    stack_contract := .ltInt
                    authorised := Or.inl ⟨by decide, rfl, rfl⟩ }
                · intro tag
                  simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, taggedLinearTagsValueList, taggedLinearTagsValue, tailTags]
                · intro tag
                  simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
                    tailTags]
                · exact (nodup_append_constructive.mp hwellformed.1).1
                · intro tag
                  constructor
                  · intro htag
                    exact ⟨htag, htag⟩
                  · rintro ⟨htag, _⟩
                    exact htag
                · intro tag
                  constructor
                  · intro htag
                    cases htag
                  · rintro ⟨htag, hnot⟩
                    exact (hnot htag).elim
                · intro tag
                  constructor
                  · intro htag
                    cases htag
                  · rintro ⟨htag, hnot⟩
                    exact (hnot htag).elim
                · exact (filterContainsEqSelf_explicit _ tailTags (by
                    intro tag htag
                    simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList,
                      taggedLinearTagsValue, tailTags] using htag)).symm
                · simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
                    tailTags] using hwellformed.1
              · intro tag htag
                apply hwellformed.2 tag
                simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
                  tailTags] using List.mem_append_left
                    (taggedLinearTagsProgram residue) htag


theorem examplePrimitiveTagLift_eqInt :
    PrimitiveTagLift examplePolicy exampleGamma "eqInt" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspecification : specification =
      { input := .snoc (.snoc (.row "ρ") (.base .int .many)) (.base .int .many),
        output := .snoc (.row "ρ") (.base .bool .many), delta := eqIntDelta } :=
    (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, eqIntDelta] at hdelta; cases hdelta
  | cons rightValue inputTail =>
    cases rightValue with
    | quotation rightTag body usage => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, eqIntDelta] at hdelta; cases hdelta
    | world rightTag payload => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, eqIntDelta] at hdelta; cases hdelta
    | literal rightTag rightLiteral =>
      cases rightLiteral with
      | bool right => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, eqIntDelta] at hdelta; cases hdelta
      | unit => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, eqIntDelta] at hdelta; cases hdelta
      | intSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, eqIntDelta] at hdelta; cases hdelta
      | boolSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, eqIntDelta] at hdelta; cases hdelta
      | text _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, eqIntDelta] at hdelta; cases hdelta
      | int right =>
        cases inputTail with
        | nil => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, eqIntDelta] at hdelta; cases hdelta
        | cons leftValue tail =>
          cases leftValue with
          | quotation leftTag body usage => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, eqIntDelta] at hdelta; cases hdelta
          | world leftTag payload => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, eqIntDelta] at hdelta; cases hdelta
          | literal leftTag leftLiteral =>
            cases leftLiteral with
            | bool left => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, eqIntDelta] at hdelta; cases hdelta
            | unit => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, eqIntDelta] at hdelta; cases hdelta
            | intSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, eqIntDelta] at hdelta; cases hdelta
            | boolSeq _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, eqIntDelta] at hdelta; cases hdelta
            | text _ => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, eqIntDelta] at hdelta; cases hdelta
            | int left =>
              simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, eqIntDelta] at hdelta
              have hplainOutput := Option.some.inj hdelta
              subst plainOutput
              let tailTags := taggedLinearTagsValueList tail
              have htags :
                  taggedLinearTags
                    { stack := .literal rightTag (.int right) ::
                        .literal leftTag (.int left) :: tail,
                      program := .cons (.prim "eqInt") residue,
                      nextTag := nextTag } =
                    tailTags ++ taggedLinearTagsProgram residue := by
                simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, taggedLinearTags, taggedLinearTagsValueList,
                  taggedLinearTagsValue, taggedLinearTagsProgram,
                  taggedLinearTagsAtom, tailTags,
                  taggedLinearTagsValueList_eq_foldr]
              unfold InstrumentedWellFormed at hwellformed
              rw [htags] at hwellformed
              let output : AStack := .literal rightTag (.bool (decide (left = right))) :: tail
              refine ⟨output, nextTag, ?_, Nat.le_refl _, ?_, ?_⟩
              · simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, eraseValue]
              · refine ⟨
                  { input := .snoc (.snoc (.row "ρ") (.base .int .many))
                      (.base .int .many),
                    output := .snoc (.row "ρ") (.base .bool .many),
                    delta := eqIntDelta },
                  .literal (.int right) :: .literal (.int left) :: tail.map eraseValue,
                  .literal (.bool (decide (left = right))) :: tail.map eraseValue,
                  tailTags, tailTags, [], [], ?_⟩
                refine
                  { name_resolves := hname
                    input_erases := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, eraseValue]
                    delta := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, eqIntDelta, eraseValue]
                    output_erases := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, eraseValue]
                    input_partition := ?_
                    output_partition := ?_
                    retained_nodup := ?_
                    consumed_nodup := List.nodup_nil
                    produced_nodup := List.nodup_nil
                    retained_exact := ?_
                    consumed_exact := ?_
                    produced_exact := ?_
                    retained_unchanged := ?_
                    consumed_absent := by
                      intro tag htag
                      cases htag
                    produced_fresh := by
                      intro tag htag
                      cases htag
                    output_residue_nodup := ?_
                    frontier_monotone := Nat.le_refl _
                    row_tail_retained := by
                      intro tag htag
                      exact htag
                    stack_contract := .eqInt
                    authorised := Or.inl ⟨by decide, rfl, rfl⟩ }
                · intro tag
                  simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, taggedLinearTagsValueList, taggedLinearTagsValue, tailTags]
                · intro tag
                  simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
                    tailTags]
                · exact (nodup_append_constructive.mp hwellformed.1).1
                · intro tag
                  constructor
                  · intro htag
                    exact ⟨htag, htag⟩
                  · rintro ⟨htag, _⟩
                    exact htag
                · intro tag
                  constructor
                  · intro htag
                    cases htag
                  · rintro ⟨htag, hnot⟩
                    exact (hnot htag).elim
                · intro tag
                  constructor
                  · intro htag
                    cases htag
                  · rintro ⟨htag, hnot⟩
                    exact (hnot htag).elim
                · exact (filterContainsEqSelf_explicit _ tailTags (by
                    intro tag htag
                    simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList,
                      taggedLinearTagsValue, tailTags] using htag)).symm
                · simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
                    tailTags] using hwellformed.1
              · intro tag htag
                apply hwellformed.2 tag
                simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
                  tailTags] using List.mem_append_left
                    (taggedLinearTagsProgram residue) htag


theorem examplePrimitiveTagLift_makeWorld :
    PrimitiveTagLift examplePolicy exampleGamma "makeWorld" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspecification : specification =
      { input := .row "ρ",
        output := .snoc (.row "ρ") (.base .world .linear),
        delta := makeWorldDelta } :=
    (Option.some.inj hname).symm
  subst specification
  subst plainInput
  simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, makeWorldDelta] at hdelta
  have hplainOutput := Option.some.inj hdelta
  subst plainOutput
  let inputTags := taggedLinearTagsValueList input
  have htags :
      taggedLinearTags
        { stack := input, program := .cons (.prim "makeWorld") residue,
          nextTag := nextTag } =
        inputTags ++ taggedLinearTagsProgram residue := by
    simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, taggedLinearTags, taggedLinearTagsProgram, taggedLinearTagsAtom,
      inputTags, taggedLinearTagsValueList_eq_foldr]
  unfold InstrumentedWellFormed at hwellformed
  rw [htags] at hwellformed
  have hnextAbsent :
      nextTag ∉ inputTags ++ taggedLinearTagsProgram residue := by
    intro hmem
    exact (Nat.lt_irrefl nextTag) (hwellformed.2 nextTag hmem)
  have hnextInputAbsent : nextTag ∉ inputTags := by
    intro hmem
    exact hnextAbsent (List.mem_append_left _ hmem)
  let output : AStack := .world nextTag 0 :: input
  refine ⟨output, nextTag + 1, ?_, Nat.le_succ _, ?_, ?_⟩
  · simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, eraseValue]
  · refine ⟨
      { input := .row "ρ",
        output := .snoc (.row "ρ") (.base .world .linear),
        delta := makeWorldDelta },
      input.map eraseValue, .world 0 :: input.map eraseValue,
      inputTags, inputTags, [], [nextTag], ?_⟩
    refine
      { name_resolves := hname
        input_erases := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, eraseValue]
        delta := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, makeWorldDelta]
        output_erases := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, eraseValue]
        input_partition := ?_
        output_partition := ?_
        retained_nodup := ?_
        consumed_nodup := List.nodup_nil
        produced_nodup := List.nodup_cons.mpr
          ⟨fun hmem => List.not_mem_nil hmem, List.nodup_nil⟩
        retained_exact := ?_
        consumed_exact := ?_
        produced_exact := ?_
        retained_unchanged := ?_
        consumed_absent := by
          intro tag htag
          cases htag
        produced_fresh := ?_
        output_residue_nodup := ?_
        frontier_monotone := Nat.le_succ _
        row_tail_retained := by
          intro tag htag
          exact htag
        stack_contract := .makeWorld
        authorised := by
          change _ ∨ ("makeWorld" == "makeWorld" ∧ [] = [] ∧ [nextTag].length = 1) ∨ _
          exact Or.inr (Or.inl ⟨rfl, rfl, rfl⟩) }
    · intro tag
      simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, inputTags]
    · intro tag
      simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
        inputTags, or_comm]
    · exact (nodup_append_constructive.mp hwellformed.1).1
    · intro tag
      constructor
      · intro htag
        exact ⟨htag, by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList,
            taggedLinearTagsValue, inputTags, htag]⟩
      · intro htag
        exact htag.1
    · intro tag
      constructor
      · intro htag
        cases htag
      · rintro ⟨hin, hnot⟩
        exact (hnot (by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList,
          taggedLinearTagsValue, inputTags, hin])).elim
    · intro tag
      constructor
      · intro htag
        have htag' : tag = nextTag := List.mem_singleton.mp htag
        subst tag
        exact ⟨by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList,
          taggedLinearTagsValue, inputTags], hnextInputAbsent⟩
      · rintro ⟨hout, hnot⟩
        simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
          inputTags] at hout
        rcases hout with rfl | hin
        · exact List.mem_cons_self
        · exact (hnot hin).elim
    · exact (filterContainsEqSelf_explicit _ inputTags (by
        intro tag htag
        simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
          inputTags, htag])).symm
    · intro tag htag
      have htag' : tag = nextTag := List.mem_singleton.mp htag
      subst tag
      exact ⟨Nat.le_refl _, Nat.lt_succ_self _⟩
    · simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
        inputTags] using List.nodup_cons.2 ⟨hnextAbsent, hwellformed.1⟩
  · intro tag htag
    simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList, taggedLinearTagsValue,
      inputTags] at htag
    rcases htag with rfl | htag
    · exact Nat.lt_succ_self _
    · exact Nat.lt_succ_of_lt
        (hwellformed.2 tag (List.mem_append_left _ htag))


theorem examplePrimitiveTagLift_consumeWorld :
    PrimitiveTagLift examplePolicy exampleGamma "consumeWorld" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspecification : specification =
      { input := .snoc (.row "ρ") (.base .world .linear),
        output := .row "ρ", delta := consumeWorldDelta } :=
    (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, consumeWorldDelta] at hdelta; cases hdelta
  | cons first tail =>
    cases first with
    | literal tag literal => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, consumeWorldDelta] at hdelta; cases hdelta
    | quotation tag body usage => simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, consumeWorldDelta] at hdelta; cases hdelta
    | world worldTag payload =>
      simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, List.map, eraseValue, consumeWorldDelta] at hdelta
      have hplainOutput := Option.some.inj hdelta
      subst plainOutput
      let tailTags := taggedLinearTagsValueList tail
      let residueTags := taggedLinearTagsProgram residue
      have htags :
          taggedLinearTags
            { stack := .world worldTag payload :: tail,
              program := .cons (.prim "consumeWorld") residue,
              nextTag := nextTag } =
            worldTag :: (tailTags ++ residueTags) := by
        simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, taggedLinearTags, taggedLinearTagsValueList,
          taggedLinearTagsValue, taggedLinearTagsProgram,
          taggedLinearTagsAtom, tailTags, residueTags,
          taggedLinearTagsValueList_eq_foldr]
      unfold InstrumentedWellFormed at hwellformed
      rw [htags] at hwellformed
      have hworldAbsent : worldTag ∉ tailTags ++ residueTags :=
        (List.nodup_cons.mp hwellformed.1).1
      have hworldTailAbsent : worldTag ∉ tailTags := by
        intro hmem
        exact hworldAbsent (List.mem_append_left _ hmem)
      have hworldResidueAbsent : worldTag ∉ residueTags := by
        intro hmem
        exact hworldAbsent (List.mem_append_right _ hmem)
      have htailResidueNodup : (tailTags ++ residueTags).Nodup :=
        (List.nodup_cons.mp hwellformed.1).2
      let output : AStack := tail
      refine ⟨output, nextTag, ?_, Nat.le_refl _, ?_, ?_⟩
      · simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output]
      · refine ⟨
          { input := .snoc (.row "ρ") (.base .world .linear),
            output := .row "ρ", delta := consumeWorldDelta },
          .world payload :: tail.map eraseValue, tail.map eraseValue,
          tailTags, tailTags, [worldTag], [], ?_⟩
        refine
          { name_resolves := hname
            input_erases := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, eraseValue]
            delta := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, consumeWorldDelta, eraseValue]
            output_erases := by simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output]
            input_partition := ?_
            output_partition := ?_
            retained_nodup := ?_
            consumed_nodup := List.nodup_cons.mpr
              ⟨fun hmem => List.not_mem_nil hmem, List.nodup_nil⟩
            produced_nodup := List.nodup_nil
            retained_exact := ?_
            consumed_exact := ?_
            produced_exact := ?_
            retained_unchanged := ?_
            consumed_absent := ?_
            produced_fresh := by
              intro tag htag
              cases htag
            output_residue_nodup := by simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, tailTags, residueTags]
              using htailResidueNodup
            frontier_monotone := Nat.le_refl _
            row_tail_retained := by
              intro tag htag
              exact htag
            stack_contract := .consumeWorld
            authorised := by
              change _ ∨ _ ∨
                ("consumeWorld" == "consumeWorld" ∧ [worldTag].length = 1 ∧ [] = [])
              exact Or.inr (Or.inr ⟨rfl, rfl, rfl⟩) }
        · intro tag
          simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, taggedLinearTagsValueList, taggedLinearTagsValue,
            tailTags, or_comm]
        · intro tag
          change tag ∈ tailTags ↔ tag ∈ tailTags ∨ tag ∈ ([] : Ownerships)
          constructor
          · intro htag
            exact Or.inl htag
          · intro htag
            cases htag with
            | inl htag => exact htag
            | inr htag => cases htag
        · exact (nodup_append_constructive.mp htailResidueNodup).1
        · intro tag
          constructor
          · intro htag
            refine ⟨?_, htag⟩
            simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, taggedLinearTagsValueList, taggedLinearTagsValue,
              tailTags] using Or.inr htag
          · intro htag
            exact htag.2
        · intro tag
          constructor
          · intro htag
            have heq : tag = worldTag := List.mem_singleton.mp htag
            subst tag
            refine ⟨?_, hworldTailAbsent⟩
            simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, taggedLinearTagsValueList, taggedLinearTagsValue]
          · rintro ⟨hinputTag, houtputAbsent⟩
            have hinputCases : tag = worldTag ∨ tag ∈ tailTags := by
              simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, taggedLinearTagsValueList, taggedLinearTagsValue,
                tailTags] using hinputTag
            rcases hinputCases with heq | htail
            · exact List.mem_singleton.mpr heq
            · exact (houtputAbsent htail).elim
        · intro tag
          constructor
          · intro htag
            cases htag
          · rintro ⟨houtputTag, hinputAbsent⟩
            exact (hinputAbsent (by
              simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, taggedLinearTagsValueList,
                taggedLinearTagsValue, tailTags] using Or.inr houtputTag)).elim
        · have hfilter : List.filter
              (fun tag => ownershipContains tailTags tag) tailTags = tailTags :=
              filterContainsEqSelf_explicit tailTags tailTags (fun _ htag => htag)
          have hworldContainsFalse : ownershipContains tailTags worldTag = false := by
            cases hcontains : ownershipContains tailTags worldTag with
            | false => rfl
            | true =>
              exact (hworldTailAbsent
                (ownershipContains_eq_true_iff_mem.mp hcontains)).elim
          change tailTags = List.filter
            (fun tag => ownershipContains tailTags tag) (worldTag :: tailTags)
          rw [List.filter, hworldContainsFalse, hfilter]
        · intro tag htag
          have htag' : tag = worldTag := List.mem_singleton.mp htag
          subst tag
          exact ⟨hworldTailAbsent, hworldResidueAbsent⟩
      · intro tag htag
        exact hwellformed.2 tag (List.mem_cons_of_mem _
          (List.mem_append_left residueTags (by simpa only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, output, tailTags] using htag)))


/-- A primitive that replaces literal values on top of the stack by literal
values touches no linear tag: every tag below is retained unchanged, none is
consumed and none is produced. The sequence primitives are instances. -/
theorem literalPrimitiveTagLift {name : Prim} {specification : PrimitiveSpec}
    {top out tail : AStack} {residue : AProgram} {nextTag : Tag}
    (hname : exampleGamma.primitive name = some specification)
    (htop : taggedLinearTagsValueList top = [])
    (hout : taggedLinearTagsValueList out = [])
    (hdelta : specification.delta ((top ++ tail).map eraseValue) =
      some ((out ++ tail).map eraseValue))
    (hcontract : PrimitiveStackContract name (top ++ tail) (out ++ tail))
    (hauthorised : examplePolicy.authorised name [] [])
    (hwellformed : InstrumentedWellFormed
      { stack := top ++ tail, program := .cons (.prim name) residue, nextTag := nextTag }) :
    ∃ output nextTag',
      output.map eraseValue = (out ++ tail).map eraseValue ∧ nextTag ≤ nextTag' ∧
      (∃ specification plainInput plainOutput rowTail retained consumed produced,
        PrimitiveTagContract examplePolicy exampleGamma name (top ++ tail) output residue
          specification plainInput plainOutput rowTail retained consumed produced
          nextTag nextTag') ∧
      (∀ tag, tag ∈ taggedLinearTagsValueList output → tag < nextTag') := by
  have happend : ∀ a b : AStack, taggedLinearTagsValueList (a ++ b) =
      taggedLinearTagsValueList a ++ taggedLinearTagsValueList b := by
    intro a b
    simp [taggedLinearTagsValueList_eq_flatMap, List.flatMap_append]
  let tailTags := taggedLinearTagsValueList tail
  have hin : taggedLinearTagsValueList (top ++ tail) = tailTags := by
    rw [happend, htop]; rfl
  have hout' : taggedLinearTagsValueList (out ++ tail) = tailTags := by
    rw [happend, hout]; rfl
  have htags : taggedLinearTags
      { stack := top ++ tail, program := .cons (.prim name) residue, nextTag := nextTag } =
      tailTags ++ taggedLinearTagsProgram residue := by
    simp only [taggedLinearTags, taggedLinearTagsProgram, taggedLinearTagsAtom,
      List.nil_append]
    rw [← taggedLinearTagsValueList_eq_foldr, hin]
  unfold InstrumentedWellFormed at hwellformed
  rw [htags] at hwellformed
  refine ⟨out ++ tail, nextTag, rfl, Nat.le_refl _, ?_, ?_⟩
  · refine ⟨specification, (top ++ tail).map eraseValue, (out ++ tail).map eraseValue,
      tailTags, tailTags, [], [], ?_⟩
    exact
      { name_resolves := hname
        input_erases := rfl
        delta := hdelta
        output_erases := rfl
        input_partition := by intro tag; rw [hin]; simp
        output_partition := by intro tag; rw [hout']; simp
        retained_nodup := (nodup_append_constructive.mp hwellformed.1).1
        consumed_nodup := List.nodup_nil
        produced_nodup := List.nodup_nil
        retained_exact := by intro tag; rw [hin, hout']; simp
        consumed_exact := by intro tag; rw [hin, hout']; simp
        produced_exact := by intro tag; rw [hin, hout']; simp
        retained_unchanged := by
          rw [hin, hout']
          exact (filterContainsEqSelf_explicit _ tailTags (fun tag htag => htag)).symm
        consumed_absent := by intro tag htag; cases htag
        produced_fresh := by intro tag htag; cases htag
        output_residue_nodup := by rw [hout']; exact hwellformed.1
        frontier_monotone := Nat.le_refl _
        row_tail_retained := fun tag htag => htag
        stack_contract := hcontract
        authorised := hauthorised }
  · intro tag htag
    rw [hout'] at htag
    exact hwellformed.2 tag (List.mem_append_left _ htag)

theorem examplePrimitiveTagLift_intSeqEmpty :
    PrimitiveTagLift examplePolicy exampleGamma "intSeqEmpty" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  simp [intSeqEmptyDelta] at hdelta
  subst hdelta
  exact literalPrimitiveTagLift (top := []) (tail := input)
    (out := [.literal nextTag (.intSeq [])]) hname rfl rfl
    (by simp [intSeqEmptyDelta, eraseValue]) .intSeqEmpty (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_intSeqLen :
    PrimitiveTagLift examplePolicy exampleGamma "intSeqLen" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [intSeqLenDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [intSeqLenDelta, eraseValue] at hdelta
    | world => simp [intSeqLenDelta, eraseValue] at hdelta
    | literal tag lit =>
      cases lit <;> simp [intSeqLenDelta, eraseValue] at hdelta
      rename_i values
      subst hdelta
      exact literalPrimitiveTagLift (top := [.literal tag (.intSeq values)])
        (out := [.literal tag (.int values.length)]) hname rfl rfl
        (by simp [intSeqLenDelta, eraseValue]) .intSeqLen (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_intSeqAt :
    PrimitiveTagLift examplePolicy exampleGamma "intSeqAt" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [intSeqAtDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [intSeqAtDelta, eraseValue] at hdelta
    | world => simp [intSeqAtDelta, eraseValue] at hdelta
    | literal topTag topLiteral =>
      cases tail with
      | nil => cases topLiteral <;> simp [intSeqAtDelta, eraseValue] at hdelta
      | cons below tail =>
        cases below with
        | quotation => cases topLiteral <;> simp [intSeqAtDelta, eraseValue] at hdelta
        | world => cases topLiteral <;> simp [intSeqAtDelta, eraseValue] at hdelta
        | literal seqTag seqLiteral =>
          cases topLiteral <;> cases seqLiteral <;>
            first | (simp [intSeqAtDelta, eraseValue] at hdelta; done) | skip
          rename_i top values
          simp only [intSeqAtDelta, eraseValue, List.map, Option.map_eq_some_iff] at hdelta
          obtain ⟨value, hfound, hout⟩ := hdelta
          subst hout
          exact literalPrimitiveTagLift
            (top := [.literal topTag (.int top), .literal seqTag (.intSeq values)])
            (out := [.literal topTag (.int value)]) hname rfl rfl
            (by simp [intSeqAtDelta, eraseValue, hfound]) (.intSeqAt hfound)
            (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_intSeqPush :
    PrimitiveTagLift examplePolicy exampleGamma "intSeqPush" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [intSeqPushDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [intSeqPushDelta, eraseValue] at hdelta
    | world => simp [intSeqPushDelta, eraseValue] at hdelta
    | literal topTag topLiteral =>
      cases tail with
      | nil => cases topLiteral <;> simp [intSeqPushDelta, eraseValue] at hdelta
      | cons below tail =>
        cases below with
        | quotation => cases topLiteral <;> simp [intSeqPushDelta, eraseValue] at hdelta
        | world => cases topLiteral <;> simp [intSeqPushDelta, eraseValue] at hdelta
        | literal seqTag seqLiteral =>
          cases topLiteral <;> cases seqLiteral <;> simp [intSeqPushDelta, eraseValue] at hdelta
          rename_i top values
          subst hdelta
          exact literalPrimitiveTagLift
            (top := [.literal topTag (.int top), .literal seqTag (.intSeq values)])
            (out := [.literal topTag (.intSeq (values ++ [top]))]) hname rfl rfl
            (by simp [intSeqPushDelta, eraseValue]) .intSeqPush
            (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_intSeqSet :
    PrimitiveTagLift examplePolicy exampleGamma "intSeqSet" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [intSeqSetDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [intSeqSetDelta, eraseValue] at hdelta
    | world => simp [intSeqSetDelta, eraseValue] at hdelta
    | literal topTag topLiteral =>
      cases tail with
      | nil => cases topLiteral <;> simp [intSeqSetDelta, eraseValue] at hdelta
      | cons middle tail =>
        cases middle with
        | quotation => cases topLiteral <;> simp [intSeqSetDelta, eraseValue] at hdelta
        | world => cases topLiteral <;> simp [intSeqSetDelta, eraseValue] at hdelta
        | literal indexTag indexLiteral =>
          cases tail with
          | nil => cases topLiteral <;> cases indexLiteral <;> simp [intSeqSetDelta, eraseValue] at hdelta
          | cons below tail =>
            cases below with
            | quotation => cases topLiteral <;> cases indexLiteral <;> simp [intSeqSetDelta, eraseValue] at hdelta
            | world => cases topLiteral <;> cases indexLiteral <;> simp [intSeqSetDelta, eraseValue] at hdelta
            | literal seqTag seqLiteral =>
              cases topLiteral <;> cases indexLiteral <;> cases seqLiteral <;>
                first | (simp [intSeqSetDelta, eraseValue] at hdelta; done) | skip
              rename_i top index values
              simp only [intSeqSetDelta, eraseValue, List.map, Option.map_eq_some_iff] at hdelta
              obtain ⟨updated, hreplaced, hout⟩ := hdelta
              subst hout
              exact literalPrimitiveTagLift
                (top := [.literal topTag (.int top), .literal indexTag (.int index),
                  .literal seqTag (.intSeq values)])
                (out := [.literal topTag (.intSeq updated)]) hname rfl rfl
                (by simp [intSeqSetDelta, eraseValue, hreplaced]) (.intSeqSet hreplaced)
                (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_boolSeqEmpty :
    PrimitiveTagLift examplePolicy exampleGamma "boolSeqEmpty" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  simp [boolSeqEmptyDelta] at hdelta
  subst hdelta
  exact literalPrimitiveTagLift (top := []) (tail := input)
    (out := [.literal nextTag (.boolSeq [])]) hname rfl rfl
    (by simp [boolSeqEmptyDelta, eraseValue]) .boolSeqEmpty (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_boolSeqLen :
    PrimitiveTagLift examplePolicy exampleGamma "boolSeqLen" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [boolSeqLenDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [boolSeqLenDelta, eraseValue] at hdelta
    | world => simp [boolSeqLenDelta, eraseValue] at hdelta
    | literal tag lit =>
      cases lit <;> simp [boolSeqLenDelta, eraseValue] at hdelta
      rename_i values
      subst hdelta
      exact literalPrimitiveTagLift (top := [.literal tag (.boolSeq values)])
        (out := [.literal tag (.int values.length)]) hname rfl rfl
        (by simp [boolSeqLenDelta, eraseValue]) .boolSeqLen (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_boolSeqAt :
    PrimitiveTagLift examplePolicy exampleGamma "boolSeqAt" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [boolSeqAtDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [boolSeqAtDelta, eraseValue] at hdelta
    | world => simp [boolSeqAtDelta, eraseValue] at hdelta
    | literal topTag topLiteral =>
      cases tail with
      | nil => cases topLiteral <;> simp [boolSeqAtDelta, eraseValue] at hdelta
      | cons below tail =>
        cases below with
        | quotation => cases topLiteral <;> simp [boolSeqAtDelta, eraseValue] at hdelta
        | world => cases topLiteral <;> simp [boolSeqAtDelta, eraseValue] at hdelta
        | literal seqTag seqLiteral =>
          cases topLiteral <;> cases seqLiteral <;>
            first | (simp [boolSeqAtDelta, eraseValue] at hdelta; done) | skip
          rename_i top values
          simp only [boolSeqAtDelta, eraseValue, List.map, Option.map_eq_some_iff] at hdelta
          obtain ⟨value, hfound, hout⟩ := hdelta
          subst hout
          exact literalPrimitiveTagLift
            (top := [.literal topTag (.int top), .literal seqTag (.boolSeq values)])
            (out := [.literal topTag (.bool value)]) hname rfl rfl
            (by simp [boolSeqAtDelta, eraseValue, hfound]) (.boolSeqAt hfound)
            (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_boolSeqPush :
    PrimitiveTagLift examplePolicy exampleGamma "boolSeqPush" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [boolSeqPushDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [boolSeqPushDelta, eraseValue] at hdelta
    | world => simp [boolSeqPushDelta, eraseValue] at hdelta
    | literal topTag topLiteral =>
      cases tail with
      | nil => cases topLiteral <;> simp [boolSeqPushDelta, eraseValue] at hdelta
      | cons below tail =>
        cases below with
        | quotation => cases topLiteral <;> simp [boolSeqPushDelta, eraseValue] at hdelta
        | world => cases topLiteral <;> simp [boolSeqPushDelta, eraseValue] at hdelta
        | literal seqTag seqLiteral =>
          cases topLiteral <;> cases seqLiteral <;> simp [boolSeqPushDelta, eraseValue] at hdelta
          rename_i top values
          subst hdelta
          exact literalPrimitiveTagLift
            (top := [.literal topTag (.bool top), .literal seqTag (.boolSeq values)])
            (out := [.literal topTag (.boolSeq (values ++ [top]))]) hname rfl rfl
            (by simp [boolSeqPushDelta, eraseValue]) .boolSeqPush
            (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed


theorem examplePrimitiveTagLift_boolSeqSet :
    PrimitiveTagLift examplePolicy exampleGamma "boolSeqSet" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [boolSeqSetDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [boolSeqSetDelta, eraseValue] at hdelta
    | world => simp [boolSeqSetDelta, eraseValue] at hdelta
    | literal topTag topLiteral =>
      cases tail with
      | nil => cases topLiteral <;> simp [boolSeqSetDelta, eraseValue] at hdelta
      | cons middle tail =>
        cases middle with
        | quotation => cases topLiteral <;> simp [boolSeqSetDelta, eraseValue] at hdelta
        | world => cases topLiteral <;> simp [boolSeqSetDelta, eraseValue] at hdelta
        | literal indexTag indexLiteral =>
          cases tail with
          | nil => cases topLiteral <;> cases indexLiteral <;> simp [boolSeqSetDelta, eraseValue] at hdelta
          | cons below tail =>
            cases below with
            | quotation => cases topLiteral <;> cases indexLiteral <;> simp [boolSeqSetDelta, eraseValue] at hdelta
            | world => cases topLiteral <;> cases indexLiteral <;> simp [boolSeqSetDelta, eraseValue] at hdelta
            | literal seqTag seqLiteral =>
              cases topLiteral <;> cases indexLiteral <;> cases seqLiteral <;>
                first | (simp [boolSeqSetDelta, eraseValue] at hdelta; done) | skip
              rename_i top index values
              simp only [boolSeqSetDelta, eraseValue, List.map, Option.map_eq_some_iff] at hdelta
              obtain ⟨updated, hreplaced, hout⟩ := hdelta
              subst hout
              exact literalPrimitiveTagLift
                (top := [.literal topTag (.bool top), .literal indexTag (.int index),
                  .literal seqTag (.boolSeq values)])
                (out := [.literal topTag (.boolSeq updated)]) hname rfl rfl
                (by simp [boolSeqSetDelta, eraseValue, hreplaced]) (.boolSeqSet hreplaced)
                (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_andBool :
    PrimitiveTagLift examplePolicy exampleGamma "andBool" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [andBoolDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [andBoolDelta, eraseValue] at hdelta
    | world => simp [andBoolDelta, eraseValue] at hdelta
    | literal rightTag rightLiteral =>
      cases tail with
      | nil => cases rightLiteral <;> simp [andBoolDelta, eraseValue] at hdelta
      | cons below tail =>
        cases below with
        | quotation => cases rightLiteral <;> simp [andBoolDelta, eraseValue] at hdelta
        | world => cases rightLiteral <;> simp [andBoolDelta, eraseValue] at hdelta
        | literal leftTag leftLiteral =>
          cases rightLiteral <;> cases leftLiteral <;> simp [andBoolDelta, eraseValue] at hdelta
          rename_i right left
          subst hdelta
          exact literalPrimitiveTagLift
            (top := [.literal rightTag (.bool right), .literal leftTag (.bool left)])
            (out := [.literal rightTag (.bool (left && right))]) hname rfl rfl
            (by simp [andBoolDelta, eraseValue]) .andBool
            (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_orBool :
    PrimitiveTagLift examplePolicy exampleGamma "orBool" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [orBoolDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [orBoolDelta, eraseValue] at hdelta
    | world => simp [orBoolDelta, eraseValue] at hdelta
    | literal rightTag rightLiteral =>
      cases tail with
      | nil => cases rightLiteral <;> simp [orBoolDelta, eraseValue] at hdelta
      | cons below tail =>
        cases below with
        | quotation => cases rightLiteral <;> simp [orBoolDelta, eraseValue] at hdelta
        | world => cases rightLiteral <;> simp [orBoolDelta, eraseValue] at hdelta
        | literal leftTag leftLiteral =>
          cases rightLiteral <;> cases leftLiteral <;> simp [orBoolDelta, eraseValue] at hdelta
          rename_i right left
          subst hdelta
          exact literalPrimitiveTagLift
            (top := [.literal rightTag (.bool right), .literal leftTag (.bool left)])
            (out := [.literal rightTag (.bool (left || right))]) hname rfl rfl
            (by simp [orBoolDelta, eraseValue]) .orBool
            (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_notBool :
    PrimitiveTagLift examplePolicy exampleGamma "notBool" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [notBoolDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [notBoolDelta, eraseValue] at hdelta
    | world => simp [notBoolDelta, eraseValue] at hdelta
    | literal tag lit =>
      cases lit <;> simp [notBoolDelta, eraseValue] at hdelta
      rename_i value
      subst hdelta
      exact literalPrimitiveTagLift (top := [.literal tag (.bool value)])
        (out := [.literal tag (.bool (!value))]) hname rfl rfl
        (by simp [notBoolDelta, eraseValue]) .notBool (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_divInt :
    PrimitiveTagLift examplePolicy exampleGamma "divInt" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [divIntDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [divIntDelta, eraseValue] at hdelta
    | world => simp [divIntDelta, eraseValue] at hdelta
    | literal rightTag rightLiteral =>
      cases tail with
      | nil => cases rightLiteral <;> simp [divIntDelta, eraseValue] at hdelta
      | cons below tail =>
        cases below with
        | quotation => cases rightLiteral <;> simp [divIntDelta, eraseValue] at hdelta
        | world => cases rightLiteral <;> simp [divIntDelta, eraseValue] at hdelta
        | literal leftTag leftLiteral =>
          cases rightLiteral <;> cases leftLiteral <;>
            first | (simp [divIntDelta, eraseValue] at hdelta; done) | skip
          rename_i right left
          by_cases hzero : right = 0
          · simp [divIntDelta, eraseValue, hzero] at hdelta
          · simp only [divIntDelta, eraseValue, List.map, hzero, if_false, Option.some.injEq] at hdelta
            subst hdelta
            exact literalPrimitiveTagLift
              (top := [.literal rightTag (.int right), .literal leftTag (.int left)])
              (out := [.literal rightTag (.int (left / right))]) hname rfl rfl
              (by simp [divIntDelta, eraseValue, hzero]) (.divInt hzero)
              (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_modInt :
    PrimitiveTagLift examplePolicy exampleGamma "modInt" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [modIntDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [modIntDelta, eraseValue] at hdelta
    | world => simp [modIntDelta, eraseValue] at hdelta
    | literal rightTag rightLiteral =>
      cases tail with
      | nil => cases rightLiteral <;> simp [modIntDelta, eraseValue] at hdelta
      | cons below tail =>
        cases below with
        | quotation => cases rightLiteral <;> simp [modIntDelta, eraseValue] at hdelta
        | world => cases rightLiteral <;> simp [modIntDelta, eraseValue] at hdelta
        | literal leftTag leftLiteral =>
          cases rightLiteral <;> cases leftLiteral <;>
            first | (simp [modIntDelta, eraseValue] at hdelta; done) | skip
          rename_i right left
          by_cases hzero : right = 0
          · simp [modIntDelta, eraseValue, hzero] at hdelta
          · simp only [modIntDelta, eraseValue, List.map, hzero, if_false, Option.some.injEq] at hdelta
            subst hdelta
            exact literalPrimitiveTagLift
              (top := [.literal rightTag (.int right), .literal leftTag (.int left)])
              (out := [.literal rightTag (.int (left % right))]) hname rfl rfl
              (by simp [modIntDelta, eraseValue, hzero]) (.modInt hzero)
              (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_leInt :
    PrimitiveTagLift examplePolicy exampleGamma "leInt" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [leIntDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [leIntDelta, eraseValue] at hdelta
    | world => simp [leIntDelta, eraseValue] at hdelta
    | literal rightTag rightLiteral =>
      cases tail with
      | nil => cases rightLiteral <;> simp [leIntDelta, eraseValue] at hdelta
      | cons below tail =>
        cases below with
        | quotation => cases rightLiteral <;> simp [leIntDelta, eraseValue] at hdelta
        | world => cases rightLiteral <;> simp [leIntDelta, eraseValue] at hdelta
        | literal leftTag leftLiteral =>
          cases rightLiteral <;> cases leftLiteral <;>
            first | (simp [leIntDelta, eraseValue] at hdelta; done) | skip
          rename_i right left
          simp only [leIntDelta, eraseValue, List.map, Option.some.injEq] at hdelta
          subst hdelta
          exact literalPrimitiveTagLift
            (top := [.literal rightTag (.int right), .literal leftTag (.int left)])
            (out := [.literal rightTag (.bool (decide (left ≤ right)))]) hname rfl rfl
            (by simp [leIntDelta, eraseValue]) .leInt
            (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_gtInt :
    PrimitiveTagLift examplePolicy exampleGamma "gtInt" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [gtIntDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [gtIntDelta, eraseValue] at hdelta
    | world => simp [gtIntDelta, eraseValue] at hdelta
    | literal rightTag rightLiteral =>
      cases tail with
      | nil => cases rightLiteral <;> simp [gtIntDelta, eraseValue] at hdelta
      | cons below tail =>
        cases below with
        | quotation => cases rightLiteral <;> simp [gtIntDelta, eraseValue] at hdelta
        | world => cases rightLiteral <;> simp [gtIntDelta, eraseValue] at hdelta
        | literal leftTag leftLiteral =>
          cases rightLiteral <;> cases leftLiteral <;>
            first | (simp [gtIntDelta, eraseValue] at hdelta; done) | skip
          rename_i right left
          simp only [gtIntDelta, eraseValue, List.map, Option.some.injEq] at hdelta
          subst hdelta
          exact literalPrimitiveTagLift
            (top := [.literal rightTag (.int right), .literal leftTag (.int left)])
            (out := [.literal rightTag (.bool (decide (right < left)))]) hname rfl rfl
            (by simp [gtIntDelta, eraseValue]) .gtInt
            (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_geInt :
    PrimitiveTagLift examplePolicy exampleGamma "geInt" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [geIntDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [geIntDelta, eraseValue] at hdelta
    | world => simp [geIntDelta, eraseValue] at hdelta
    | literal rightTag rightLiteral =>
      cases tail with
      | nil => cases rightLiteral <;> simp [geIntDelta, eraseValue] at hdelta
      | cons below tail =>
        cases below with
        | quotation => cases rightLiteral <;> simp [geIntDelta, eraseValue] at hdelta
        | world => cases rightLiteral <;> simp [geIntDelta, eraseValue] at hdelta
        | literal leftTag leftLiteral =>
          cases rightLiteral <;> cases leftLiteral <;>
            first | (simp [geIntDelta, eraseValue] at hdelta; done) | skip
          rename_i right left
          simp only [geIntDelta, eraseValue, List.map, Option.some.injEq] at hdelta
          subst hdelta
          exact literalPrimitiveTagLift
            (top := [.literal rightTag (.int right), .literal leftTag (.int left)])
            (out := [.literal rightTag (.bool (decide (right ≤ left)))]) hname rfl rfl
            (by simp [geIntDelta, eraseValue]) .geInt
            (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_textLen :
    PrimitiveTagLift examplePolicy exampleGamma "textLen" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [textLenDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [textLenDelta, eraseValue] at hdelta
    | world => simp [textLenDelta, eraseValue] at hdelta
    | literal tag lit =>
      cases lit <;> simp [textLenDelta, eraseValue] at hdelta
      rename_i v
      subst hdelta
      exact literalPrimitiveTagLift (top := [.literal tag (.text v)])
        (out := [.literal tag (.int v.length)]) hname rfl rfl
        (by simp [textLenDelta, eraseValue]) .textLen (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_textAt :
    PrimitiveTagLift examplePolicy exampleGamma "textAt" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [textAtDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [textAtDelta, eraseValue] at hdelta
    | world => simp [textAtDelta, eraseValue] at hdelta
    | literal rightTag rightLiteral =>
      cases tail with
      | nil => cases rightLiteral <;> simp [textAtDelta, eraseValue] at hdelta
      | cons below tail =>
        cases below with
        | quotation => cases rightLiteral <;> simp [textAtDelta, eraseValue] at hdelta
        | world => cases rightLiteral <;> simp [textAtDelta, eraseValue] at hdelta
        | literal leftTag leftLiteral =>
          cases rightLiteral <;> cases leftLiteral <;>
            first | (simp [textAtDelta, eraseValue] at hdelta; done) | skip
          rename_i right left
          simp only [textAtDelta, eraseValue, List.map, Option.map_eq_some_iff] at hdelta
          obtain ⟨w, hfound, hout⟩ := hdelta
          subst hout
          exact literalPrimitiveTagLift
            (top := [.literal rightTag (.int right), .literal leftTag (.text left)])
            (out := [.literal rightTag (.int w.toNat)]) hname rfl rfl
            (by simp [textAtDelta, eraseValue, hfound]) (.textAt hfound)
            (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_textSlice :
    PrimitiveTagLift examplePolicy exampleGamma "textSlice" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [textSliceDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [textSliceDelta, eraseValue] at hdelta
    | world => simp [textSliceDelta, eraseValue] at hdelta
    | literal topTag topLiteral =>
      cases tail with
      | nil => cases topLiteral <;> simp [textSliceDelta, eraseValue] at hdelta
      | cons middle tail =>
        cases middle with
        | quotation => cases topLiteral <;> simp [textSliceDelta, eraseValue] at hdelta
        | world => cases topLiteral <;> simp [textSliceDelta, eraseValue] at hdelta
        | literal startTag startLiteral =>
          cases tail with
          | nil => cases topLiteral <;> cases startLiteral <;> simp [textSliceDelta, eraseValue] at hdelta
          | cons below tail =>
            cases below with
            | quotation => cases topLiteral <;> cases startLiteral <;> simp [textSliceDelta, eraseValue] at hdelta
            | world => cases topLiteral <;> cases startLiteral <;> simp [textSliceDelta, eraseValue] at hdelta
            | literal textTag textLiteral =>
              cases topLiteral <;> cases startLiteral <;> cases textLiteral <;>
                first | (simp [textSliceDelta, eraseValue] at hdelta; done) | skip
              rename_i stop start bytes
              simp only [textSliceDelta, eraseValue, List.map, Option.map_eq_some_iff] at hdelta
              obtain ⟨sliced, hfound, hout⟩ := hdelta
              subst hout
              exact literalPrimitiveTagLift
                (top := [.literal topTag (.int stop), .literal startTag (.int start),
                  .literal textTag (.text bytes)])
                (out := [.literal topTag (.text sliced)]) hname rfl rfl
                (by simp [textSliceDelta, eraseValue, hfound]) (.textSlice hfound)
                (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_textConcat :
    PrimitiveTagLift examplePolicy exampleGamma "textConcat" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [textConcatDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [textConcatDelta, eraseValue] at hdelta
    | world => simp [textConcatDelta, eraseValue] at hdelta
    | literal rightTag rightLiteral =>
      cases tail with
      | nil => cases rightLiteral <;> simp [textConcatDelta, eraseValue] at hdelta
      | cons below tail =>
        cases below with
        | quotation => cases rightLiteral <;> simp [textConcatDelta, eraseValue] at hdelta
        | world => cases rightLiteral <;> simp [textConcatDelta, eraseValue] at hdelta
        | literal leftTag leftLiteral =>
          cases rightLiteral <;> cases leftLiteral <;>
            first | (simp [textConcatDelta, eraseValue] at hdelta; done) | skip
          rename_i right left
          simp only [textConcatDelta, eraseValue, List.map, Option.some.injEq] at hdelta
          subst hdelta
          exact literalPrimitiveTagLift
            (top := [.literal rightTag (.text right), .literal leftTag (.text left)])
            (out := [.literal rightTag (.text (left ++ right))]) hname rfl rfl
            (by simp [textConcatDelta, eraseValue]) .textConcat
            (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_textEq :
    PrimitiveTagLift examplePolicy exampleGamma "textEq" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [textEqDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [textEqDelta, eraseValue] at hdelta
    | world => simp [textEqDelta, eraseValue] at hdelta
    | literal rightTag rightLiteral =>
      cases tail with
      | nil => cases rightLiteral <;> simp [textEqDelta, eraseValue] at hdelta
      | cons below tail =>
        cases below with
        | quotation => cases rightLiteral <;> simp [textEqDelta, eraseValue] at hdelta
        | world => cases rightLiteral <;> simp [textEqDelta, eraseValue] at hdelta
        | literal leftTag leftLiteral =>
          cases rightLiteral <;> cases leftLiteral <;>
            first | (simp [textEqDelta, eraseValue] at hdelta; done) | skip
          rename_i right left
          simp only [textEqDelta, eraseValue, List.map, Option.some.injEq] at hdelta
          subst hdelta
          exact literalPrimitiveTagLift
            (top := [.literal rightTag (.text right), .literal leftTag (.text left)])
            (out := [.literal rightTag (.bool (decide (left = right)))]) hname rfl rfl
            (by simp [textEqDelta, eraseValue]) .textEq
            (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_textLt :
    PrimitiveTagLift examplePolicy exampleGamma "textLt" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [textLtDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [textLtDelta, eraseValue] at hdelta
    | world => simp [textLtDelta, eraseValue] at hdelta
    | literal rightTag rightLiteral =>
      cases tail with
      | nil => cases rightLiteral <;> simp [textLtDelta, eraseValue] at hdelta
      | cons below tail =>
        cases below with
        | quotation => cases rightLiteral <;> simp [textLtDelta, eraseValue] at hdelta
        | world => cases rightLiteral <;> simp [textLtDelta, eraseValue] at hdelta
        | literal leftTag leftLiteral =>
          cases rightLiteral <;> cases leftLiteral <;>
            first | (simp [textLtDelta, eraseValue] at hdelta; done) | skip
          rename_i right left
          simp only [textLtDelta, eraseValue, List.map, Option.some.injEq] at hdelta
          subst hdelta
          exact literalPrimitiveTagLift
            (top := [.literal rightTag (.text right), .literal leftTag (.text left)])
            (out := [.literal rightTag (.bool (bytesLt left right))]) hname rfl rfl
            (by simp [textLtDelta, eraseValue]) .textLt
            (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_textToBytes :
    PrimitiveTagLift examplePolicy exampleGamma "textToBytes" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [textToBytesDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [textToBytesDelta, eraseValue] at hdelta
    | world => simp [textToBytesDelta, eraseValue] at hdelta
    | literal tag lit =>
      cases lit <;> simp [textToBytesDelta, eraseValue] at hdelta
      rename_i v
      subst hdelta
      exact literalPrimitiveTagLift (top := [.literal tag (.text v)])
        (out := [.literal tag (.intSeq (v.map fun byte => (byte.toNat : Int)))]) hname rfl rfl
        (by simp [textToBytesDelta, eraseValue]) .textToBytes (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_textFromBytes :
    PrimitiveTagLift examplePolicy exampleGamma "textFromBytes" := by
  intro input residue nextTag specification plainInput plainOutput
    hname hinput hdelta hwellformed
  have hspec := (Option.some.inj hname).symm
  subst specification
  subst plainInput
  cases input with
  | nil => simp [textFromBytesDelta] at hdelta
  | cons top tail =>
    cases top with
    | quotation => simp [textFromBytesDelta, eraseValue] at hdelta
    | world => simp [textFromBytesDelta, eraseValue] at hdelta
    | literal tag lit =>
      cases lit <;> first | (simp [textFromBytesDelta, eraseValue] at hdelta; done) | skip
      rename_i v
      simp only [textFromBytesDelta, eraseValue, List.map, Option.map_eq_some_iff] at hdelta
      obtain ⟨w, hfound, hout⟩ := hdelta
      subst hout
      exact literalPrimitiveTagLift (top := [.literal tag (.intSeq v)])
        (out := [.literal tag (.text w)]) hname rfl rfl
        (by simp [textFromBytesDelta, eraseValue, hfound]) (.textFromBytes hfound) (Or.inl ⟨by decide, rfl, rfl⟩) hwellformed

theorem examplePrimitiveTagLift_unknown (name : Prim)
    (haddInt : name ≠ "addInt")
    (hsubInt : name ≠ "subInt")
    (hmulInt : name ≠ "mulInt")
    (hltInt : name ≠ "ltInt")
    (heqInt : name ≠ "eqInt")
    (hmakeWorld : name ≠ "makeWorld")
    (hconsumeWorld : name ≠ "consumeWorld")
    (hintSeqEmpty : name ≠ "intSeqEmpty")
    (hintSeqLen : name ≠ "intSeqLen")
    (hintSeqAt : name ≠ "intSeqAt")
    (hintSeqPush : name ≠ "intSeqPush")
    (hboolSeqEmpty : name ≠ "boolSeqEmpty")
    (hboolSeqLen : name ≠ "boolSeqLen")
    (hboolSeqAt : name ≠ "boolSeqAt")
    (hboolSeqPush : name ≠ "boolSeqPush")
    (handBool : name ≠ "andBool") (horBool : name ≠ "orBool") (hnotBool : name ≠ "notBool")
    (hdivInt : name ≠ "divInt") (hmodInt : name ≠ "modInt")
    (hintSeqSet : name ≠ "intSeqSet") (hboolSeqSet : name ≠ "boolSeqSet")
    (hleInt : name ≠ "leInt") (hgtInt : name ≠ "gtInt") (hgeInt : name ≠ "geInt")
    (htextLen : name ≠ "textLen") (htextAt : name ≠ "textAt") (htextSlice : name ≠ "textSlice") (htextConcat : name ≠ "textConcat") (htextEq : name ≠ "textEq") (htextLt : name ≠ "textLt") (htextToBytes : name ≠ "textToBytes") (htextFromBytes : name ≠ "textFromBytes") :
    PrimitiveTagLift examplePolicy exampleGamma name := by
  intro input residue nextTag specification plainInput plainOutput hname
    hinput hdelta hwellformed
  have hnone : exampleGamma.primitive name = none := by
    simp only [List.foldr, List.singleton_append, List.cons_append, List.append_assoc, or_false, false_or, and_true, true_and, or_true, true_or, false_and, not_false_eq_true, eq_self, List.map, List.append_nil, List.nil_append, List.mem_append, List.mem_cons, List.not_mem_nil, Bool.false_eq_true, if_true, if_false, exampleGamma, defaultGamma, haddInt, hsubInt, hmulInt, hltInt, heqInt, hmakeWorld, hconsumeWorld,
      hintSeqEmpty, hintSeqLen, hintSeqAt, hintSeqPush, hboolSeqEmpty, hboolSeqLen, hboolSeqAt, hboolSeqPush,
      handBool, horBool, hnotBool, hdivInt, hmodInt, hintSeqSet, hboolSeqSet, hleInt, hgtInt,
      hgeInt, htextLen, htextAt, htextSlice, htextConcat, htextEq, htextLt, htextToBytes, htextFromBytes]
  rw [hnone] at hname
  cases hname

theorem examplePrimitiveTagLift :
    ∀ name, PrimitiveTagLift examplePolicy exampleGamma name := by
  intro name
  by_cases haddInt : name = "addInt"
  · subst name
    exact examplePrimitiveTagLift_addInt
  · by_cases hmakeWorld : name = "makeWorld"
    · subst name
      exact examplePrimitiveTagLift_makeWorld
    · by_cases hconsumeWorld : name = "consumeWorld"
      · subst name
        exact examplePrimitiveTagLift_consumeWorld
      · by_cases hsubInt : name = "subInt"
        · subst name
          exact examplePrimitiveTagLift_subInt
        · by_cases hmulInt : name = "mulInt"
          · subst name
            exact examplePrimitiveTagLift_mulInt
          · by_cases hltInt : name = "ltInt"
            · subst name
              exact examplePrimitiveTagLift_ltInt
            · by_cases heqInt : name = "eqInt"
              · subst name
                exact examplePrimitiveTagLift_eqInt
              · by_cases hintSeqEmpty : name = "intSeqEmpty"
                · subst name
                  exact examplePrimitiveTagLift_intSeqEmpty
                · by_cases hintSeqLen : name = "intSeqLen"
                  · subst name
                    exact examplePrimitiveTagLift_intSeqLen
                  · by_cases hintSeqAt : name = "intSeqAt"
                    · subst name
                      exact examplePrimitiveTagLift_intSeqAt
                    · by_cases hintSeqPush : name = "intSeqPush"
                      · subst name
                        exact examplePrimitiveTagLift_intSeqPush
                      · by_cases hboolSeqEmpty : name = "boolSeqEmpty"
                        · subst name
                          exact examplePrimitiveTagLift_boolSeqEmpty
                        · by_cases hboolSeqLen : name = "boolSeqLen"
                          · subst name
                            exact examplePrimitiveTagLift_boolSeqLen
                          · by_cases hboolSeqAt : name = "boolSeqAt"
                            · subst name
                              exact examplePrimitiveTagLift_boolSeqAt
                            · by_cases hboolSeqPush : name = "boolSeqPush"
                              · subst name
                                exact examplePrimitiveTagLift_boolSeqPush
                              · by_cases handBool : name = "andBool"
                                · subst name
                                  exact examplePrimitiveTagLift_andBool
                                · by_cases horBool : name = "orBool"
                                  · subst name
                                    exact examplePrimitiveTagLift_orBool
                                  · by_cases hnotBool : name = "notBool"
                                    · subst name
                                      exact examplePrimitiveTagLift_notBool
                                    · by_cases hdivInt : name = "divInt"
                                      · subst name
                                        exact examplePrimitiveTagLift_divInt
                                      · by_cases hmodInt : name = "modInt"
                                        · subst name
                                          exact examplePrimitiveTagLift_modInt
                                        · by_cases hintSeqSet : name = "intSeqSet"
                                          · subst name
                                            exact examplePrimitiveTagLift_intSeqSet
                                          · by_cases hboolSeqSet : name = "boolSeqSet"
                                            · subst name
                                              exact examplePrimitiveTagLift_boolSeqSet
                                            · by_cases hleInt : name = "leInt"
                                              · subst name
                                                exact examplePrimitiveTagLift_leInt
                                              · by_cases hgtInt : name = "gtInt"
                                                · subst name
                                                  exact examplePrimitiveTagLift_gtInt
                                                · by_cases hgeInt : name = "geInt"
                                                  · subst name
                                                    exact examplePrimitiveTagLift_geInt
                                                  · by_cases htextLen : name = "textLen"
                                                    · subst name
                                                      exact examplePrimitiveTagLift_textLen
                                                    · by_cases htextAt : name = "textAt"
                                                      · subst name
                                                        exact examplePrimitiveTagLift_textAt
                                                      · by_cases htextSlice : name = "textSlice"
                                                        · subst name
                                                          exact examplePrimitiveTagLift_textSlice
                                                        · by_cases htextConcat : name = "textConcat"
                                                          · subst name
                                                            exact examplePrimitiveTagLift_textConcat
                                                          · by_cases htextEq : name = "textEq"
                                                            · subst name
                                                              exact examplePrimitiveTagLift_textEq
                                                            · by_cases htextLt : name = "textLt"
                                                              · subst name
                                                                exact examplePrimitiveTagLift_textLt
                                                              · by_cases htextToBytes : name = "textToBytes"
                                                                · subst name
                                                                  exact examplePrimitiveTagLift_textToBytes
                                                                · by_cases htextFromBytes : name = "textFromBytes"
                                                                  · subst name
                                                                    exact examplePrimitiveTagLift_textFromBytes
                                                                  · exact examplePrimitiveTagLift_unknown name haddInt
                                                                      hsubInt hmulInt hltInt heqInt hmakeWorld
                                                                      hconsumeWorld hintSeqEmpty hintSeqLen hintSeqAt
                                                                      hintSeqPush hboolSeqEmpty hboolSeqLen hboolSeqAt
                                                                      hboolSeqPush handBool horBool hnotBool hdivInt
                                                                      hmodInt hintSeqSet hboolSeqSet hleInt hgtInt
                                                                      hgeInt htextLen htextAt htextSlice htextConcat htextEq htextLt htextToBytes htextFromBytes

#print axioms filterContainsEqSelf_explicit
#print axioms examplePrimitiveTagLift_addInt
#print axioms examplePrimitiveTagLift_makeWorld
#print axioms examplePrimitiveTagLift_consumeWorld
#print axioms literalPrimitiveTagLift
#print axioms examplePrimitiveTagLift_intSeqAt
#print axioms examplePrimitiveTagLift_divInt
#print axioms examplePrimitiveTagLift_modInt
#print axioms examplePrimitiveTagLift_intSeqSet
#print axioms examplePrimitiveTagLift_boolSeqSet
#print axioms examplePrimitiveTagLift_leInt
#print axioms examplePrimitiveTagLift_gtInt
#print axioms examplePrimitiveTagLift_geInt
#print axioms examplePrimitiveTagLift_textSlice
#print axioms examplePrimitiveTagLift_textFromBytes
#print axioms examplePrimitiveTagLift_unknown
#print axioms examplePrimitiveTagLift

theorem example_backward_adequacy_primitive_step :
    ∃ annotatedAfter,
      InstrumentedStep examplePolicy exampleGamma emptyDictionary defaultCosts
        { stack := [.literal 0 (.int 3), .literal 1 (.int 4)],
          program := .cons (.prim "addInt") .empty, nextTag := 2 }
        annotatedAfter ∧
      eraseAConfig annotatedAfter =
        { stack := [.literal (.int (4 + 3))], program := .empty } ∧
      InstrumentedWellFormed annotatedAfter := by
  let annotatedBefore : AConfig :=
    { stack := [.literal 0 (.int 3), .literal 1 (.int 4)],
      program := .cons (.prim "addInt") .empty, nextTag := 2 }
  let before : Config :=
    { stack := [.literal (.int 3), .literal (.int 4)],
      program := .cons (.prim "addInt") .empty }
  let after : Config :=
    { stack := [.literal (.int (4 + 3))], program := .empty }
  have hdictionary : AnnotatedDictionary emptyDictionary (fun _ => none) := by
    intro name entry frontier hentry
    simp [emptyDictionary] at hentry
  have hwellformed : InstrumentedWellFormed annotatedBefore := by
    change [].Nodup ∧ ∀ tag, tag ∈ [] → tag < 2
    exact ⟨List.nodup_nil, fun _ htag => (List.not_mem_nil htag).elim⟩
  have herases : eraseAConfig annotatedBefore = before := by
    rfl
  have htyped : TypedConfig exampleGamma emptyDictionary before := by
    refine ⟨
      .snoc (.snoc (.row "ρ") (.base .int .many)) (.base .int .many),
      .snoc (.row "ρ") (.base .int .many), ?_, ?_⟩
    · exact .cons (.literal rfl) (.cons (.literal rfl) .empty)
    · exact ProgramTyping.cons
        (AtomTyping.prim (name := "addInt")
          (specification :=
            { input := .snoc (.snoc (.row "ρ") (.base .int .many))
                (.base .int .many),
              output := .snoc (.row "ρ") (.base .int .many),
              delta := addIntDelta }) rfl)
        ProgramTyping.empty
  have hstep : HasSuccessor exampleGamma emptyDictionary defaultCosts before after := by
    refine ⟨defaultCosts.primitive "addInt", ?_⟩
    simp only [before, after, exampleGamma, defaultGamma, defaultCosts, step,
      addIntDelta]
  change ∃ annotatedAfter,
    InstrumentedStep examplePolicy exampleGamma emptyDictionary defaultCosts
      annotatedBefore annotatedAfter ∧
    eraseAConfig annotatedAfter = after ∧
    InstrumentedWellFormed annotatedAfter
  exact backward_adequacy (dictionary := emptyDictionary)
      (policy := examplePolicy) (gamma := exampleGamma)
      (costs := defaultCosts) (fun _ => none) hdictionary
      examplePrimitiveTagLift hwellformed herases htyped hstep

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
    resolveKernelProgramDependencies defaultGamma r11Dictionary
      (.cons (.word "one") .empty) =
      some [.word "one" r11WordType] := by
  simp [resolveKernelProgramDependencies, resolveKernelAtomDependencies,
    r11Dictionary, r11WordEntry, r11WordType]

example :
    resolveKernelProgramDependencies defaultGamma r11Dictionary
      (.cons (.push (.quotation (.cons (.word "one") .empty) .many)) .empty) =
      some [.word "one" r11WordType] := by
  simp [resolveKernelProgramDependencies, resolveKernelAtomDependencies,
    resolveKernelValueDependencies, r11Dictionary, r11WordEntry, r11WordType]

example :
    resolveKernelProgramDependencies defaultGamma r11RecursiveDictionary
      (.cons (.word "loop") .empty) =
      some [.word "loop" r11WordType] := by
  simp [resolveKernelProgramDependencies, resolveKernelAtomDependencies,
    r11RecursiveDictionary, r11WordType]

def r11NoPrimitiveGamma : Gamma :=
  { defaultGamma with primitive := fun _ => none }

example :
    resolveKernelProgramDependencies defaultGamma emptyDictionary
      (.cons (.prim "makeWorld") .empty) =
      some [.primitive "makeWorld" (.row "ρ")
        (.snoc (.row "ρ") (.base .world .linear))] := by
  simp [resolveKernelProgramDependencies, resolveKernelAtomDependencies,
    defaultGamma, emptyDictionary]

example :
    resolveKernelProgramDependencies r11NoPrimitiveGamma emptyDictionary
      (.cons (.prim "makeWorld") .empty) = none := by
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
    ProgramTyping defaultGamma reqR9Dictionary reqR9EntryA.body
      reqR9EntryA.type.input reqR9EntryA.type.output := by
  exact ProgramTyping.cons (AtomTyping.lit (by simp [defaultGamma])) ProgramTyping.empty
def reqR9TypingD :
    ProgramTyping defaultGamma reqR9Dictionary reqR9EntryD.body
      reqR9EntryD.type.input reqR9EntryD.type.output := by
  simpa [reqR9EntryD] using reqR9TypingA

def reqR9TypingB :
    ProgramTyping defaultGamma reqR9Dictionary reqR9EntryB.body
      reqR9EntryB.type.input reqR9EntryB.type.output := by
  apply ProgramTyping.cons
  · apply AtomTyping.word
    exact ⟨reqR9EntryA, by rfl, rfl, rfl⟩
  · exact ProgramTyping.empty

def reqR9TypingC :
    ProgramTyping defaultGamma reqR9Dictionary reqR9EntryC.body
      reqR9EntryC.type.input reqR9EntryC.type.output := by
  apply ProgramTyping.cons
  · apply AtomTyping.word
    exact ⟨reqR9EntryB, by rfl, rfl, rfl⟩
  · exact ProgramTyping.empty

def reqR9BoundaryA : KernelEffectBoundary defaultGamma reqR9Dictionary
    reqR9EntryA.body reqR9EntryA.type.input reqR9EntryA.type.output :=
  { dependencies := []
    resolved := by simp [reqR9EntryA, resolveKernelProgramDependencies,
      resolveKernelAtomDependencies]
    typing := reqR9TypingA }

def reqR9BoundaryB : KernelEffectBoundary defaultGamma reqR9Dictionary
    reqR9EntryB.body reqR9EntryB.type.input reqR9EntryB.type.output :=
  { dependencies := [.word "a" reqR9Type]
    resolved := by simp [reqR9EntryB, reqR9EntryA, reqR9Type, reqR9Dictionary,
      resolveKernelProgramDependencies, resolveKernelAtomDependencies]
    typing := reqR9TypingB }

def reqR9BoundaryC : KernelEffectBoundary defaultGamma reqR9Dictionary
    reqR9EntryC.body reqR9EntryC.type.input reqR9EntryC.type.output :=
  { dependencies := [.word "b" reqR9Type]
    resolved := by simp [reqR9EntryC, reqR9EntryB, reqR9EntryA, reqR9Type,
      reqR9Dictionary, resolveKernelProgramDependencies,
      resolveKernelAtomDependencies]
    typing := reqR9TypingC }
def reqR9BoundaryD : KernelEffectBoundary defaultGamma reqR9Dictionary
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
  let gamma := defaultGamma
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
        let result := (kernelPrimitive surface).bind gamma.primitive |>.bind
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
        (.cons (.push (.world 0)) .empty)) .empty }
  runTest "S-QUOT recursive capture footprint is linear" (match nestedCaptureQuotationResult with
    | .terminal { stack := [.quotation body .linear], .. } _ _ =>
        body == .cons (.push (.world 0)) .empty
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
  let capture := .cons (.prim "makeWorld") (.cons .quote .empty)
  let captureResult := run gamma d c 20 { stack := [], program := capture }
  let capturedLinear := match captureResult with
    | .terminal { stack := .quotation body .linear :: _, .. } _ _ =>
        body == .cons (.push (.world 0)) .empty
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
      (.cons (.lit (.int 4)) (.cons (.prim "addInt") .empty))) }))
  runTest "primitive world" (expectTerminalStack []
    (run gamma d c 20 { stack := [], program := (.cons (.prim "makeWorld")
      (.cons (.prim "consumeWorld") .empty)) }))
  runTest "primitive cost" (expectTerminalCost 10
    (run gamma d { c with primitive := fun _ => 5 } 20
      { stack := [], program := (.cons (.prim "makeWorld")
        (.cons (.prim "consumeWorld") .empty)) }))
  let consumedBefore : AConfig :=
    { stack := [.world 0 7], program := .cons (.prim "consumeWorld") .empty,
      nextTag := 1 }
  let consumedAfter : AConfig :=
    { stack := [], program := .empty, nextTag := 1 }
  runTest "finite consumption event" (consumed consumedBefore consumedAfter == [0])
  runTest "finite at-most-once" (decide (traceConsumed [consumedBefore, consumedAfter]).Nodup)
  runTest "finite exact-once event count" (traceConsumed [consumedBefore, consumedAfter] == [0])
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
    { stack := [.world 7, .literal (.int 3)], program := .empty }
  runTest "oracle terminal captures residual and World state"
    (terminalOracle.status == .terminal &&
      terminalOracle.residualStack == [.world 7, .literal (.int 3)] &&
      terminalOracle.residualProgram == .empty &&
      terminalOracle.worldState == [7] &&
      terminalOracle.fuelBudget == 0 &&
      terminalOracle.steps == 0 &&
      terminalOracle.cost == 0)
  let nestedWorldOracle := runOracle gamma d c 0
    { stack := [.quotation (.cons (.push (.world 8)) .empty) .linear], program := .empty }
  runTest "oracle observes Worlds captured in quotations"
    (nestedWorldOracle.worldState == [8])
  let residualProgramWorldOracle := runOracle gamma d c 0
    { stack := [], program := .cons (.push (.world 9)) .empty }
  runTest "oracle observes Worlds in residual programs"
    (residualProgramWorldOracle.status == .fuelExhausted &&
      residualProgramWorldOracle.worldState == [9])
  let differentTraceOracle := runOracle gamma d c 2
    { stack := [.world 7, .literal (.int 3)],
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
      { terminalTarget with worldState := [99] } 9 == .mismatch)
  runTest "target conformance rejects residual mismatch"
    (compareTargetObservation terminalOracle
      { terminalTarget with residualStack := [] } 9 == .mismatch)
  runTest "target conformance rejects kappa mismatch"
    (compareTargetObservation terminalOracle terminalTarget 8 == .mismatch)
  runTest "target conformance rejects explicit target rejection"
    (compareTargetObservation terminalOracle
      { terminalTarget with status := .rejected } 9 == .mismatch)
  let loopLive : AConfig :=
    { stack := [.world 0 7], program := .cons (.word "loop") .empty, nextTag := 1 }
  runTest "loop witness retains live tag"
    (taggedLinearTags loopLive == [0] && taggedLinearTags loopLive == [0])
  let customGamma := { gamma with
    literalType := fun _ => none
    primitive := fun name => if name == "custom" then
      some { input := .row "ρ", output := .snoc (.row "ρ") (.base .int .many),
             delta := fun stack => some (.literal (.int 42) :: stack) }
      else none }
  runTest "Gamma controls literals" (match run customGamma d c 2
    { stack := [], program := .cons (.lit (.int 1)) .empty } with
    | .stuck _ 0 0 => true
    | _ => false)
  runTest "Gamma controls primitive delta" (expectTerminalStack [lit 42]
    (run customGamma d c 2 { stack := [], program := .cons (.prim "custom") .empty }))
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
    let body := .cons (.push (.world 8)) .empty
    let result := adapter (.cons (.quotation body) .empty) [] 1
    result.status == .terminal && result.worldState == [8])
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
        (.cons (.prim "addInt") .empty))) [] tunedCosts 10
    let customResult := runOracleAdapter customGamma d
      (.cons (.prim "custom") .empty) [] c 1
    wordResult.residualStack == [Value.literal (.int 1)] &&
      primitiveResult.residualStack == [Value.literal (.int 7)] &&
      primitiveResult.cost == 11 &&
      customResult.residualStack == [Value.literal (.int 42)])
  runTest "oracle adapter preserves residuals and linear World state" (
    let initial := [Value.world 7]
    let result := runOracleAdapter gamma d .empty initial c 0
    let fuelResult := runOracleAdapter gamma d
      (.cons (.push (.world 9)) .empty) [] c 0
    result.status == .terminal &&
      result.residualStack == initial &&
      result.worldState == [7] &&
      result.fuelBudget == 0 &&
      fuelResult.status == .fuelExhausted &&
      fuelResult.residualProgram == .cons (.push (.world 9)) .empty &&
      fuelResult.worldState == [9])
  let erasureResult ← IO.Process.output { cmd := "lake", args := #["exe", "firthErasureTest"] }
  if erasureResult.exitCode != 0 then throw <| IO.userError erasureResult.stderr
  let stackEffectResult ← IO.Process.output { cmd := "lake", args := #["exe", "firthStackEffectTest"] }
  if stackEffectResult.exitCode != 0 then throw <| IO.userError stackEffectResult.stderr
  let refinementResult ← IO.Process.output { cmd := "lake", args := #["exe", "firthRefinementTest"] }
  if refinementResult.exitCode != 0 then throw <| IO.userError refinementResult.stderr
  IO.println "all interpreter tests passed"
