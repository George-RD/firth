import Firth.Interpreter

namespace Firth.Interpreter

/-! The executable interpreter is the single definition of the v0.1 transition
system.  The preservation work uses the shared judgements in
`Firth.Interpreter`; its dictionary and primitive hypotheses are exactly the
well-formedness obligations stated by the frozen kernel specification. -/

def HasSuccessor (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable)
    (config : Config) (next : Config) : Prop :=
  ∃ cost, step gamma dictionary costs config = .stepped next cost

theorem quotationUsage_of_typing {value : Value} {type : ValueType}
    (h : ValueTyping gamma dictionary value type) :
    quotationUsage value = type.usage := by
  cases h <;> rfl

theorem push_program_typing {value : Value} {type : ValueType} {stack : StackType}
    (hv : ValueTyping gamma dictionary value type) :
    ProgramTyping gamma dictionary
      (.cons (.push value) .empty) stack (.snoc stack type) := by
  exact ProgramTyping.cons (AtomTyping.push hv) ProgramTyping.empty

theorem quote_program_typing {value : Value} {type : ValueType} {frame : StackType}
    (hv : ValueTyping gamma dictionary value type) :
    ProgramTyping gamma dictionary
      (.cons (.push value) .empty) frame (.snoc frame type) := by
  exact push_program_typing hv

theorem quotation_capture_footprint {value : Value} {type : ValueType}
    (hv : ValueTyping gamma dictionary value type) :
    quotationUsage value = type.usage := by
  exact quotationUsage_of_typing hv

theorem usageMeet_assoc (a b c : Usage) :
    usageMeet (usageMeet a b) c = usageMeet a (usageMeet b c) := by
  cases a <;> cases b <;> cases c <;> rfl

theorem usageMeet_many_right (usage : Usage) :
    usageMeet .many usage = usage := by
  cases usage <;> rfl

theorem usageMeet_many_left (usage : Usage) :
    usageMeet usage .many = usage := by
  cases usage <;> rfl

theorem programTyping_append (left right : Program) {input middle output : StackType}
    (leftTyping : ProgramTyping gamma dictionary left input middle)
    (rightTyping : ProgramTyping gamma dictionary right middle output) :
    ProgramTyping gamma dictionary (left.append right) input output := by
  cases left with
  | empty =>
      cases leftTyping
      simpa [Program.append] using rightTyping
  | cons head tail =>
      cases leftTyping with
      | cons headTyping tailTyping =>
          exact ProgramTyping.cons headTyping
            (programTyping_append tail right tailTyping rightTyping)

theorem programUsage_append (left right : Program) :
    programUsage (left.append right) = usageMeet (programUsage left) (programUsage right) := by
  cases left with
  | empty => simp [Program.append, programUsage, usageMeet_many_right]
  | cons head tail =>
      simp [Program.append, programUsage,
        programUsage_append tail right, usageMeet_assoc]

theorem stackTyping_snoc_inv {rest : StackType} {type : ValueType} {stack : Stack}
    (hs : StackTyping gamma dictionary stack (.snoc rest type)) :
    ∃ value tail, stack = value :: tail ∧
      ValueTyping gamma dictionary value type ∧
      StackTyping gamma dictionary tail rest := by
  cases hs with
  | cons valueType tailType => exact ⟨_, _, rfl, valueType, tailType⟩

theorem stackTyping_pickAt {stack : Stack} {stackType : StackType}
    (typing : StackTyping gamma dictionary stack stackType) :
    ∀ {depth : Nat} {type : ValueType}, stackType.pickAt depth = some type →
      ∃ value, stack[depth]? = some value ∧ ValueTyping gamma dictionary value type := by
  induction stack generalizing stackType with
  | nil =>
      cases typing
      intro depth type found; simp [StackType.pickAt] at found
  | cons head tail ih =>
      cases typing with
      | cons valueTyping tailTyping =>
        intro depth type found
        cases depth with
        | zero =>
            simp [StackType.pickAt] at found
            subst found
            exact ⟨_, rfl, valueTyping⟩
        | succ depth =>
            simp only [StackType.pickAt] at found
            rcases ih tailTyping found with ⟨value, valueEq, typed⟩
            exact ⟨value, by simpa using valueEq, typed⟩

theorem stackTyping_rollAt {stack : Stack} {stackType : StackType}
    (typing : StackTyping gamma dictionary stack stackType) :
    ∀ {depth : Nat} {rest : StackType} {type : ValueType},
      stackType.rollAt depth = some (rest, type) →
      ∃ value tail, rollOut stack depth = some (value, tail) ∧
        ValueTyping gamma dictionary value type ∧ StackTyping gamma dictionary tail rest := by
  induction stack generalizing stackType with
  | nil =>
      cases typing
      intro depth rest type found; simp [StackType.rollAt] at found
  | cons head tail ih =>
      cases typing with
      | cons valueTyping tailTyping =>
        intro depth rest type found
        cases depth with
        | zero =>
            simp [StackType.rollAt] at found
            rcases found with ⟨rfl, rfl⟩
            exact ⟨_, _, rfl, valueTyping, tailTyping⟩
        | succ depth =>
            simp only [StackType.rollAt, Option.map_eq_some_iff] at found
            rcases found with ⟨⟨remaining, moved⟩, inner, pairEq⟩
            simp only [Prod.mk.injEq] at pairEq
            rcases pairEq with ⟨rfl, rfl⟩
            rcases ih tailTyping inner with ⟨value, rolledTail, rolled, typed, tailTyped⟩
            exact ⟨value, head :: rolledTail, by simp [rollOut, rolled], typed,
              StackTyping.cons valueTyping tailTyped⟩

/-! ### Row substitution

(WORD) and (PRIM) instantiate the rows of a declared signature by a row
substitution, so preservation needs the substitution theorem: a typing
derivation stays a derivation when every row in it is replaced. It is
admissible, not a rule, so the judgement stays syntax directed. Each case is
the same rule at the substituted indices; `word` and `prim` compose the two
substitutions, and `quote` is why (QUOTE) takes any frame: substituting into a
bare row frame gives a frame that is no longer a row. -/

theorem ValueType.usage_subst (σ : RowSubst) (type : ValueType) :
    (type.subst σ).usage = type.usage := by
  cases type <;> rfl

mutual
  theorem ValueType.subst_comp (σ τ : RowSubst) : (type : ValueType) →
      (type.subst σ).subst τ = type.subst (fun name => (σ name).subst τ)
    | .base _ _ => rfl
    | .quotation input output usage => by
        simp only [ValueType.subst, StackType.subst_comp σ τ input,
          StackType.subst_comp σ τ output]

  /-- Substituting twice is substituting once by the composite. -/
  theorem StackType.subst_comp (σ τ : RowSubst) : (stack : StackType) →
      (stack.subst σ).subst τ = stack.subst (fun name => (σ name).subst τ)
    | .row _ => rfl
    | .snoc rest value => by
        simp only [StackType.subst, StackType.subst_comp σ τ rest,
          ValueType.subst_comp σ τ value]
end

mutual
  theorem ValueType.subst_row : (type : ValueType) → type.subst StackType.row = type
    | .base _ _ => rfl
    | .quotation input output usage => by
        simp only [ValueType.subst, StackType.subst_row input, StackType.subst_row output]

  /-- `StackType.row` is the identity substitution. -/
  theorem StackType.subst_row : (stack : StackType) → stack.subst StackType.row = stack
    | .row _ => rfl
    | .snoc rest value => by
        simp only [StackType.subst, StackType.subst_row rest, ValueType.subst_row value]
end

mutual
  theorem ValueType.subst_congr {σ τ : RowSubst} : (type : ValueType) →
      (∀ name, name ∈ type.rows → σ name = τ name) → type.subst σ = type.subst τ
    | .base _ _, _ => rfl
    | .quotation input output usage, agree => by
        simp only [ValueType.subst]
        rw [StackType.subst_congr input
            (fun name found => agree name (by simp [ValueType.rows, found])),
          StackType.subst_congr output
            (fun name found => agree name (by simp [ValueType.rows, found]))]

  /-- A substitution matters only on the rows a type mentions. -/
  theorem StackType.subst_congr {σ τ : RowSubst} : (stack : StackType) →
      (∀ name, name ∈ stack.rows → σ name = τ name) → stack.subst σ = stack.subst τ
    | .row name, agree => agree name (by simp [StackType.rows])
    | .snoc rest value, agree => by
        simp only [StackType.subst]
        rw [StackType.subst_congr rest
            (fun name found => agree name (by simp [StackType.rows, found])),
          ValueType.subst_congr value
            (fun name found => agree name (by simp [StackType.rows, found]))]
end

theorem StackType.pickAt_subst (σ : RowSubst) :
    ∀ {stack : StackType} {depth : Nat} {type : ValueType},
      stack.pickAt depth = some type → (stack.subst σ).pickAt depth = some (type.subst σ)
  | .row _, _, _, found => by simp [StackType.pickAt] at found
  | .snoc _ _, 0, _, found => by
      simp only [StackType.pickAt, Option.some.injEq] at found
      subst found
      rfl
  | .snoc _ _, depth + 1, _, found => by
      simp only [StackType.pickAt] at found
      exact StackType.pickAt_subst σ (depth := depth) found

theorem StackType.rollAt_subst (σ : RowSubst) :
    ∀ {stack rest : StackType} {depth : Nat} {type : ValueType},
      stack.rollAt depth = some (rest, type) →
        (stack.subst σ).rollAt depth = some (rest.subst σ, type.subst σ)
  | .row _, _, _, _, found => by simp [StackType.rollAt] at found
  | .snoc _ _, _, 0, _, found => by
      simp only [StackType.rollAt, Option.some.injEq, Prod.mk.injEq] at found
      rcases found with ⟨rfl, rfl⟩
      rfl
  | .snoc _ top, _, depth + 1, _, found => by
      simp only [StackType.rollAt, Option.map_eq_some_iff] at found
      rcases found with ⟨⟨remaining, moved⟩, inner, pairEq⟩
      simp only [Prod.mk.injEq] at pairEq
      rcases pairEq with ⟨rfl, rfl⟩
      simp only [StackType.subst, StackType.rollAt, StackType.rollAt_subst σ inner,
        Option.map_some]

mutual
  theorem ValueTyping.subst {gamma : Gamma} {dictionary : Dictionary} {value : Value}
      {type : ValueType} (σ : RowSubst)
      (typing : ValueTyping gamma dictionary value type) :
      ValueTyping gamma dictionary value (type.subst σ) := by
    cases typing with
    | literal h => exact .literal h
    | world => exact .world
    | quotation bodyTyping => exact .quotation (ProgramTyping.subst σ bodyTyping)

  theorem AtomTyping.subst {gamma : Gamma} {dictionary : Dictionary} {atom : Atom}
      {input output : StackType} (σ : RowSubst)
      (typing : AtomTyping gamma dictionary atom input output) :
      AtomTyping gamma dictionary atom (input.subst σ) (output.subst σ) := by
    cases typing with
    | lit h => exact .lit h
    | push h => exact .push (ValueTyping.subst σ h)
    | quotation h => exact .quotation (ProgramTyping.subst σ h)
    | dup h => exact .dup (by rw [ValueType.usage_subst]; exact h)
    | drop h => exact .drop (by rw [ValueType.usage_subst]; exact h)
    | swap => exact .swap
    | pick h many =>
        exact .pick (StackType.pickAt_subst σ h) (by rw [ValueType.usage_subst]; exact many)
    | roll h => exact .roll (StackType.rollAt_subst σ h)
    | call => exact .call
    | dip => exact .dip
    | compose => exact .compose
    | @quote stack frame type =>
        have quoted := AtomTyping.quote (gamma := gamma) (dictionary := dictionary)
          (stack := stack.subst σ) (frame := frame.subst σ) (type := type.subst σ)
        rw [ValueType.usage_subst] at quoted
        exact quoted
    | ifThenElse => exact .ifThenElse
    | word h =>
        obtain ⟨entry, τ, entryEq, rfl, rfl⟩ := h
        exact .word ⟨entry, fun name => (τ name).subst σ, entryEq,
          (StackType.subst_comp τ σ _).symm, (StackType.subst_comp τ σ _).symm⟩
    | prim h =>
        obtain ⟨specification, τ, specificationEq, rfl, rfl⟩ := h
        exact .prim ⟨specification, fun name => (τ name).subst σ, specificationEq,
          (StackType.subst_comp τ σ _).symm, (StackType.subst_comp τ σ _).symm⟩

  /-- The substitution theorem: replacing every row of a typing derivation by
  a stack type gives a derivation. -/
  theorem ProgramTyping.subst {gamma : Gamma} {dictionary : Dictionary} {program : Program}
      {input output : StackType} (σ : RowSubst)
      (typing : ProgramTyping gamma dictionary program input output) :
      ProgramTyping gamma dictionary program (input.subst σ) (output.subst σ) := by
    cases typing with
    | empty => exact .empty
    | cons headTyping tailTyping =>
        exact .cons (AtomTyping.subst σ headTyping) (ProgramTyping.subst σ tailTyping)
end

/-- On a closed word type the unrestricted (WORD) rule is the specification's
`(Σ₁ → Σ₂)[ρ⃗ := Σ⃗]`: a typing of `w` is an instance by a substitution that
moves only the declared row variables `ρ⃗`. -/
theorem word_rule_closed {gamma : Gamma} {dictionary : Dictionary} {name : String}
    {entry : WordEntry} {input output : StackType}
    (entryEq : dictionary name = some entry) (closed : entry.type.Closed) :
    AtomTyping gamma dictionary (.word name) input output ↔
      ∃ σ : RowSubst, (∀ row, row ∉ entry.type.rowVariables → σ row = .row row) ∧
        entry.type.input.subst σ = input ∧ entry.type.output.subst σ = output := by
  constructor
  · intro typing
    cases typing with
    | word h =>
      obtain ⟨found, σ, foundEq, foundInput, foundOutput⟩ := h
      rw [entryEq, Option.some.injEq] at foundEq
      subst foundEq
      refine ⟨fun row => if row ∈ entry.type.rowVariables then σ row else .row row,
        fun row outside => by simp [outside], ?_, ?_⟩
      · rw [← foundInput]
        exact StackType.subst_congr _ fun row mentioned => by
          simp [closed row (.inl mentioned)]
      · rw [← foundOutput]
        exact StackType.subst_congr _ fun row mentioned => by
          simp [closed row (.inr mentioned)]
  · rintro ⟨σ, _, entryInput, entryOutput⟩
    exact .word ⟨entry, σ, entryEq, entryInput, entryOutput⟩

theorem step_deterministic (gamma : Gamma) (dictionary : Dictionary)
    (costs : CostTable) (config : Config) :
    ∀ next₁ next₂,
      HasSuccessor gamma dictionary costs config next₁ →
      HasSuccessor gamma dictionary costs config next₂ →
      next₁ = next₂ := by
  intro next₁ next₂ h₁ h₂
  rcases h₁ with ⟨cost₁, h₁⟩
  rcases h₂ with ⟨cost₂, h₂⟩
  rw [h₁] at h₂
  cases h₂
  rfl

def sequenceCost {α : Type} (cost : α → Nat) : List α → Nat
  | [] => 0
  | head :: tail => cost head + sequenceCost cost tail

theorem sequenceCost_append {α : Type} (cost : α → Nat)
    (left right : List α) :
    sequenceCost cost (left ++ right) =
      sequenceCost cost left + sequenceCost cost right := by
  induction left with
  | nil => simp [sequenceCost]
  | cons head tail ih =>
      simp [sequenceCost, ih, Nat.add_assoc]

theorem atomSequenceCost_append (costs : CostTable)
    (left right : List Atom) :
    sequenceCost costs.atom (left ++ right) =
      sequenceCost costs.atom left + sequenceCost costs.atom right :=
  sequenceCost_append costs.atom left right

theorem preservation_lit {literal : Literal} {stack : Stack}
    {stackType output : StackType} {base : BaseType}
    (literalTyping : gamma.literalType literal = some base)
    (stackTyping : StackTyping gamma dictionary stack stackType)
    (restTyping : ProgramTyping gamma dictionary rest
      (.snoc stackType (.base base .many)) output) :
    TypedConfig gamma dictionary
      { stack := .literal literal :: stack, program := rest } := by
  exact ⟨_, _, StackTyping.cons (.literal literalTyping) stackTyping, restTyping⟩

/-- `quote` preserves typing at any frame `Σ'` of the quotation it builds:
the captured value is pushed by the body, which types at every stack. -/
theorem preservation_quote {value : Value} {type : ValueType} {stack : Stack}
    {frame stackType output : StackType}
    (valueTyping : ValueTyping gamma dictionary value type)
    (stackTyping : StackTyping gamma dictionary stack stackType)
    (restTyping : ProgramTyping gamma dictionary rest
      (.snoc stackType (.quotation frame (.snoc frame type)
        (usageMeet .many type.usage))) output) :
    TypedConfig gamma dictionary
      { stack := .quotation (.cons (.push value) .empty) (quotationUsage value) :: stack,
        program := rest } := by
  have usageBridge : quotationUsage value = usageMeet .many type.usage := by
    cases valueTyping with
    | literal h => rfl
    | world => rfl
    | quotation h => cases programUsage _ <;> rfl
  have bodyTyping : ProgramTyping gamma dictionary
      (.cons (.push value) .empty) frame
      (.snoc frame type) := push_program_typing valueTyping
  have quotationTyping : ValueTyping gamma dictionary
      (.quotation (.cons (.push value) .empty) (quotationUsage value))
      (.quotation frame (.snoc frame type)
        (usageMeet .many type.usage)) := by
    simpa [programUsage, atomUsage, usageBridge, usageMeet_many_left,
      usageMeet_many_right, usageMeet_assoc] using
      (ValueTyping.quotation bodyTyping)
  exact ⟨_, _, StackTyping.cons quotationTyping stackTyping, restTyping⟩

theorem valueTyping_quotation_inv {body : Program} {storedUsage typeUsage : Usage}
    {input output : StackType}
    (h : ValueTyping gamma dictionary (.quotation body storedUsage)
      (.quotation input output typeUsage)) :
    storedUsage = programUsage body ∧ typeUsage = programUsage body ∧
      ProgramTyping gamma dictionary body input output := by
  cases h
  exact ⟨rfl, rfl, ‹ProgramTyping gamma dictionary body input output›⟩

theorem valueTyping_quotation_unpack {value : Value} {usage : Usage}
    {input output : StackType}
    (h : ValueTyping gamma dictionary value
      (.quotation input output usage)) :
    ∃ body, value = .quotation body (programUsage body) ∧
      usage = programUsage body ∧
      ProgramTyping gamma dictionary body input output := by
  cases h
  exact ⟨_, rfl, rfl, by assumption⟩

theorem preservation_dup {value : Value} {tail : Stack} {type : ValueType}
    {stackType output : StackType}
    (valueTyping : ValueTyping gamma dictionary value type)
    (tailTyping : StackTyping gamma dictionary tail stackType)
    (restTyping : ProgramTyping gamma dictionary rest
      (.snoc (.snoc stackType type) type) output) :
    TypedConfig gamma dictionary
      { stack := value :: value :: tail, program := rest } := by
  exact ⟨_, _, StackTyping.cons valueTyping (StackTyping.cons valueTyping tailTyping), restTyping⟩

theorem preservation_drop {tail : Stack}
    {stackType output : StackType}
    (tailTyping : StackTyping gamma dictionary tail stackType)
    (restTyping : ProgramTyping gamma dictionary rest stackType output) :
    TypedConfig gamma dictionary { stack := tail, program := rest } :=
  ⟨_, _, tailTyping, restTyping⟩

theorem preservation_swap {first second : Value} {tail : Stack}
    {firstType secondType : ValueType} {stackType output : StackType}
    (firstTyping : ValueTyping gamma dictionary first firstType)
    (secondTyping : ValueTyping gamma dictionary second secondType)
    (tailTyping : StackTyping gamma dictionary tail stackType)
    (restTyping : ProgramTyping gamma dictionary rest
      (.snoc (.snoc stackType secondType) firstType) output) :
    TypedConfig gamma dictionary
      { stack := first :: second :: tail, program := rest } :=
  ⟨_, _, StackTyping.cons firstTyping (StackTyping.cons secondTyping tailTyping), restTyping⟩

theorem preservation_call {body : Program} {tail : Stack}
    {input output resultType : StackType}
    (bodyTyping : ProgramTyping gamma dictionary body input output)
    (tailTyping : StackTyping gamma dictionary tail input)
    (restTyping : ProgramTyping gamma dictionary rest output resultType) :
    TypedConfig gamma dictionary
      { stack := tail, program := body.append rest } := by
  exact ⟨_, _, tailTyping, programTyping_append body rest bodyTyping restTyping⟩

theorem preservation_dip {body : Program} {value : Value}
    {tail : Stack} {input output resultType : StackType} {valueType : ValueType}
    (bodyTyping : ProgramTyping gamma dictionary body input output)
    (valueTyping : ValueTyping gamma dictionary value valueType)
    (tailTyping : StackTyping gamma dictionary tail input)
    (restTyping : ProgramTyping gamma dictionary rest
      (.snoc output valueType) resultType) :
    TypedConfig gamma dictionary
      { stack := tail, program := body.append (.cons (.push value) rest) } := by
  have pushed : ProgramTyping gamma dictionary
      (.cons (.push value) rest) output resultType := by
    exact programTyping_append (.cons (.push value) .empty) rest
      (push_program_typing valueTyping) restTyping
  exact ⟨_, _, tailTyping, programTyping_append body (.cons (.push value) rest)
    bodyTyping pushed⟩

theorem preservation_compose {first second : Program} {usage₁ usage₂ : Usage}
    {tail : Stack} {input middle output stackType resultType : StackType}
    (firstTyping : ProgramTyping gamma dictionary first input middle)
    (secondTyping : ProgramTyping gamma dictionary second middle output)
    (usage₁Eq : usage₁ = programUsage first)
    (usage₂Eq : usage₂ = programUsage second)
    (tailTyping : StackTyping gamma dictionary tail stackType)
    (restTyping : ProgramTyping gamma dictionary rest
      (.snoc stackType (.quotation input output (usageMeet usage₁ usage₂))) resultType) :
    TypedConfig gamma dictionary
      { stack := .quotation (first.append second) (usageMeet usage₁ usage₂) :: tail,
        program := rest } := by
  have composedTyping : ProgramTyping gamma dictionary (first.append second) input output :=
    programTyping_append first second firstTyping secondTyping
  have usageEq : programUsage (first.append second) = usageMeet usage₁ usage₂ := by
    rw [programUsage_append, usage₁Eq, usage₂Eq]
  have composedValueTyping : ValueTyping gamma dictionary
      (.quotation (first.append second) (usageMeet usage₁ usage₂))
      (.quotation input output (usageMeet usage₁ usage₂)) := by
    simpa [usageEq] using (ValueTyping.quotation composedTyping)
  exact ⟨_, _, StackTyping.cons composedValueTyping tailTyping, restTyping⟩

theorem preservation_if {branch : Program}
    {tail : Stack} {input output resultType : StackType}
    (branchTyping : ProgramTyping gamma dictionary branch input output)
    (tailTyping : StackTyping gamma dictionary tail input)
    (restTyping : ProgramTyping gamma dictionary rest output resultType) :
    TypedConfig gamma dictionary
      { stack := tail, program := branch.append rest } :=
  ⟨_, _, tailTyping, programTyping_append branch rest branchTyping restTyping⟩

/-- (S-WORD) preserves typing at every instance of the word's type: the
body is typed at the declared type (`DictionaryWellTyped`), so by the
substitution theorem at the instance the call was typed at. -/
theorem preservation_word {name : String} {entry : WordEntry} {tail : Stack}
    {σ : RowSubst} {middle stackType resultType : StackType}
    (entryEq : dictionary name = some entry)
    (entryInput : entry.type.input.subst σ = stackType)
    (entryOutput : entry.type.output.subst σ = middle)
    (dictionaryWellTyped : DictionaryWellTyped gamma dictionary)
    (tailTyping : StackTyping gamma dictionary tail stackType)
    (restTyping : ProgramTyping gamma dictionary rest middle resultType) :
    TypedConfig gamma dictionary
      { stack := tail, program := entry.body.append rest } := by
  have entryTyping := (dictionaryWellTyped name entry entryEq).subst σ
  subst entryInput
  subst entryOutput
  exact ⟨_, _, tailTyping, programTyping_append entry.body rest entryTyping restTyping⟩

theorem preservation_prim {name : Prim} {specification : PrimitiveSpec} {σ : RowSubst}
    {stack result : Stack} {resultType : StackType}
    (specificationEq : gamma.primitive name = some specification)
    (primitivesPreserve : PrimitivesPreserve gamma dictionary)
    (stackTyping : StackTyping gamma dictionary stack (specification.input.subst σ))
    (deltaEq : specification.delta stack = some result)
    (restTyping : ProgramTyping gamma dictionary rest (specification.output.subst σ) resultType) :
    TypedConfig gamma dictionary { stack := result, program := rest } := by
  exact ⟨_, _, primitivesPreserve name specification σ stack result specificationEq
    stackTyping deltaEq, restTyping⟩

theorem compose_usage_runtime_eq (left right : Usage) :
    (if (left == .linear) = true ∨ (right == .linear) = true then
      .linear else .many) = usageMeet left right := by
  cases left <;> cases right <;> decide

theorem preservation (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable)
    (dictionaryWellTyped : DictionaryWellTyped gamma dictionary)
    (primitivesPreserve : PrimitivesPreserve gamma dictionary) {config next : Config}
    (configTyping : TypedConfig gamma dictionary config)
    (successor : HasSuccessor gamma dictionary costs config next) :
    TypedConfig gamma dictionary next := by
  rcases config with ⟨stack, program⟩
  rcases configTyping with ⟨stackType, outputType, stackTyping, programTyping⟩
  rcases successor with ⟨cost, successor⟩
  cases program with
  | empty =>
      cases successor
  | cons head rest =>
      cases programTyping with
      | cons headTyping restTyping =>
        cases head with
        | lit literal =>
            cases headTyping with
            | lit h =>
                simp [step, h] at successor
                rcases successor with ⟨rfl, rfl⟩
                exact preservation_lit h stackTyping restTyping
        | push value =>
            cases headTyping with
            | push h =>
                simp [step] at successor
                rcases successor with ⟨rfl, rfl⟩
                exact ⟨_, _, StackTyping.cons h stackTyping, restTyping⟩
        | quotation body =>
            cases headTyping with
            | quotation h =>
                simp [step] at successor
                rcases successor with ⟨rfl, rfl⟩
                exact ⟨_, _, StackTyping.cons (ValueTyping.quotation h) stackTyping, restTyping⟩
        | dup =>
            cases headTyping with
            | dup h =>
                rcases stackTyping_snoc_inv stackTyping with ⟨value, tail, rfl, valueTyping, tailTyping⟩
                simp [step] at successor
                rcases successor with ⟨rfl, rfl⟩
                exact preservation_dup valueTyping tailTyping restTyping
        | drop =>
            cases headTyping with
            | drop h =>
                rcases stackTyping_snoc_inv stackTyping with ⟨value, tail, rfl, valueTyping, tailTyping⟩
                simp [step] at successor
                rcases successor with ⟨rfl, rfl⟩
                exact preservation_drop tailTyping restTyping
        | swap =>
            cases headTyping with
            | swap =>
                rcases stackTyping_snoc_inv stackTyping with ⟨second, tail₁, rfl, secondTyping, tailTyping⟩
                rcases stackTyping_snoc_inv tailTyping with ⟨first, tail, rfl, firstTyping, tailTyping⟩
                simp [step] at successor
                rcases successor with ⟨rfl, rfl⟩
                exact preservation_swap firstTyping secondTyping tailTyping restTyping
        | pick depth =>
            cases headTyping with
            | pick h many =>
                rcases stackTyping_pickAt stackTyping h with ⟨value, found, valueTyping⟩
                simp [step, found] at successor
                rcases successor with ⟨rfl, rfl⟩
                exact ⟨_, _, StackTyping.cons valueTyping stackTyping, restTyping⟩
        | roll depth =>
            cases headTyping with
            | roll h =>
                rcases stackTyping_rollAt stackTyping h with
                  ⟨value, tail, found, valueTyping, tailTyping⟩
                simp [step, found] at successor
                rcases successor with ⟨rfl, rfl⟩
                exact ⟨_, _, StackTyping.cons valueTyping tailTyping, restTyping⟩
        | call =>
            cases headTyping with
            | call =>
                rcases stackTyping_snoc_inv stackTyping with ⟨quotation, tail, rfl, quotationTyping, tailTyping⟩
                simp [step] at successor
                cases quotationTyping with
                | quotation bodyTyping =>
                    rcases successor with ⟨rfl, rfl⟩
                    exact preservation_call bodyTyping tailTyping restTyping
        | dip =>
            cases headTyping with
            | dip =>
                rcases stackTyping_snoc_inv stackTyping with ⟨quotation, tail₁, rfl, quotationTyping, tailTyping⟩
                rcases stackTyping_snoc_inv tailTyping with ⟨value, tail, rfl, valueTyping, tailTyping⟩
                simp [step] at successor
                cases quotationTyping with
                | quotation bodyTyping =>
                    rcases successor with ⟨rfl, rfl⟩
                    exact preservation_dip bodyTyping valueTyping tailTyping restTyping
        | compose =>
            cases headTyping with
            | compose =>
                rcases stackTyping_snoc_inv stackTyping with ⟨secondQuotation, tail₁, rfl, secondTyping, tailTyping⟩
                rcases stackTyping_snoc_inv tailTyping with ⟨firstQuotation, tail, rfl, firstTyping, baseTyping⟩
                rcases valueTyping_quotation_unpack secondTyping with
                  ⟨secondBody, rfl, usage₂Eq, secondBodyTyping⟩
                rcases valueTyping_quotation_unpack firstTyping with
                  ⟨firstBody, rfl, usage₁Eq, firstBodyTyping⟩
                simp [step] at successor
                rw [← successor.1]
                rw [compose_usage_runtime_eq]
                rw [← usage₁Eq, ← usage₂Eq]
                exact preservation_compose firstBodyTyping secondBodyTyping usage₁Eq usage₂Eq
                  baseTyping restTyping
        | quote =>
            cases headTyping with
            | quote =>
                rcases stackTyping_snoc_inv stackTyping with ⟨value, tail, rfl, valueTyping, tailTyping⟩
                simp [step] at successor
                rcases successor with ⟨rfl, rfl⟩
                exact preservation_quote valueTyping tailTyping restTyping
        | ifThenElse =>
            cases headTyping with
            | ifThenElse =>
                rcases stackTyping_snoc_inv stackTyping with ⟨falseQuotation, tail₁, rfl, falseTyping, tailTyping⟩
                rcases stackTyping_snoc_inv tailTyping with ⟨trueQuotation, tail₂, rfl, trueTyping, tailTyping⟩
                rcases stackTyping_snoc_inv tailTyping with ⟨conditionValue, tail, rfl, conditionTyping, baseTyping⟩
                cases conditionValue with
                | world id => simp [step] at successor
                | quotation body usage => simp [step] at successor
                | literal literal =>
                  cases literal with
                  | int value => simp [step] at successor
                  | unit => simp [step] at successor
                  | intSeq values => simp [step] at successor
                  | boolSeq values => simp [step] at successor
                  | text bytes => simp [step] at successor
                  | bool condition =>
                    rcases valueTyping_quotation_unpack falseTyping with
                      ⟨falseBody, rfl, falseUsageEq, falseBodyTyping⟩
                    rcases valueTyping_quotation_unpack trueTyping with
                      ⟨trueBody, rfl, trueUsageEq, trueBodyTyping⟩
                    simp [step] at successor
                    rcases successor with ⟨rfl, rfl⟩
                    by_cases chosen : condition = true
                    · simp [chosen]
                      exact preservation_if trueBodyTyping baseTyping restTyping
                    · simp [chosen]
                      exact preservation_if falseBodyTyping baseTyping restTyping
        | word name =>
            cases headTyping with
            | word h =>
                rcases h with ⟨entry, σ, entryEq, entryInput, entryOutput⟩
                simp [step, entryEq] at successor
                rcases successor with ⟨rfl, rfl⟩
                exact preservation_word (middle := _) (resultType := outputType) entryEq entryInput entryOutput
                  dictionaryWellTyped stackTyping restTyping
        | prim name =>
            cases headTyping with
            | prim h =>
                rcases h with ⟨specification, σ, h, rfl, rfl⟩
                simp [step, h] at successor
                split at successor
                case h_1 hdelta =>
                    cases successor
                    exact preservation_prim h primitivesPreserve stackTyping hdelta restTyping
                case h_2 hdelta => cases successor


inductive KernelEffectDependency where
  | word (name : String) (type : WordType)
  | primitive (name : Prim) (input output : StackType)
  deriving BEq, Repr

mutual
  def resolveKernelValueDependencies (gamma : Gamma) (dictionary : Dictionary) :
      Value → Option (List KernelEffectDependency)
    | .literal _ => some []
    | .world _ => some []
    | .quotation body _ => resolveKernelProgramDependencies gamma dictionary body

  def resolveKernelAtomDependencies (gamma : Gamma) (dictionary : Dictionary) :
      Atom → Option (List KernelEffectDependency)
    | .lit _ => some []
    | .push value => resolveKernelValueDependencies gamma dictionary value
    | .quotation body => resolveKernelProgramDependencies gamma dictionary body
    | .dup | .drop | .swap | .pick _ | .roll _ | .dip | .call | .compose | .quote
    | .ifThenElse => some []
    | .word name =>
        match dictionary name with
        | some entry => some [.word name entry.type]
        | none => none
    | .prim name =>
        match gamma.primitive name with
        | some specification => some [.primitive name specification.input specification.output]
        | none => none

  def resolveKernelProgramDependencies (gamma : Gamma) (dictionary : Dictionary) :
      Program → Option (List KernelEffectDependency)
    | .empty => some []
    | .cons head tail =>
        match resolveKernelAtomDependencies gamma dictionary head,
          resolveKernelProgramDependencies gamma dictionary tail with
        | some headDependencies, some tailDependencies =>
            some (headDependencies ++ tailDependencies)
        | _, _ => none
end

structure KernelEffectBoundary (gamma : Gamma) (dictionary : Dictionary)
    (body : Program) (input output : StackType) where
  dependencies : List KernelEffectDependency
  resolved : resolveKernelProgramDependencies gamma dictionary body = some dependencies
  typing : ProgramTyping gamma dictionary body input output

mutual
  theorem valueTyping_resolves_kernel_effect_dependencies
      (typing : ValueTyping gamma dictionary value type) :
      ∃ dependencies,
        resolveKernelValueDependencies gamma dictionary value = some dependencies := by
    cases typing with
    | literal => exact ⟨[], rfl⟩
    | world => exact ⟨[], rfl⟩
    | quotation bodyTyping =>
        exact programTyping_resolves_kernel_effect_dependencies bodyTyping

  theorem atomTyping_resolves_kernel_effect_dependencies
      (typing : AtomTyping gamma dictionary atom input output) :
      ∃ dependencies,
        resolveKernelAtomDependencies gamma dictionary atom = some dependencies := by
    cases typing with
    | lit => exact ⟨[], rfl⟩
    | push valueTyping =>
        exact valueTyping_resolves_kernel_effect_dependencies valueTyping
    | quotation bodyTyping =>
        exact programTyping_resolves_kernel_effect_dependencies bodyTyping
    | dup => exact ⟨[], rfl⟩
    | drop => exact ⟨[], rfl⟩
    | swap => exact ⟨[], rfl⟩
    | pick => exact ⟨[], rfl⟩
    | roll => exact ⟨[], rfl⟩
    | call => exact ⟨[], rfl⟩
    | dip => exact ⟨[], rfl⟩
    | compose => exact ⟨[], rfl⟩
    | quote => exact ⟨[], rfl⟩
    | ifThenElse => exact ⟨[], rfl⟩
    | @word name input output h =>
        rcases h with ⟨entry, _, entryEq, _, _⟩
        refine ⟨[.word name entry.type], ?_⟩
        simp [resolveKernelAtomDependencies, entryEq]
    | @prim name input output h =>
        rcases h with ⟨specification, _, h, _, _⟩
        refine ⟨[.primitive name specification.input specification.output], ?_⟩
        simp [resolveKernelAtomDependencies, h]

  theorem programTyping_resolves_kernel_effect_dependencies
      (typing : ProgramTyping gamma dictionary body input output) :
      ∃ dependencies,
        resolveKernelProgramDependencies gamma dictionary body = some dependencies := by
    cases typing with
    | empty => exact ⟨[], rfl⟩
    | cons headTyping tailTyping =>
        rcases atomTyping_resolves_kernel_effect_dependencies headTyping with
          ⟨headDependencies, headResolved⟩
        rcases programTyping_resolves_kernel_effect_dependencies tailTyping with
          ⟨tailDependencies, tailResolved⟩
        refine ⟨headDependencies ++ tailDependencies, ?_⟩
        simp [resolveKernelProgramDependencies, headResolved, tailResolved]
end

theorem programTyping_has_kernel_effect_boundary
    (typing : ProgramTyping gamma dictionary body input output) :
    Nonempty (KernelEffectBoundary gamma dictionary body input output) := by
  rcases programTyping_resolves_kernel_effect_dependencies typing with
    ⟨dependencies, resolved⟩
  exact ⟨{ dependencies, resolved, typing }⟩
inductive KernelObligationResult where
  | unchecked
  | accepted
  | rejected (reason : String)
  deriving BEq, Repr

structure KernelWordReference where
  name : String
  type : WordType
  deriving BEq, Repr

structure KernelWordObligation where
  private mk ::
  private word : String
  private body : Program
  referencedSignatures : List KernelWordReference
  private requiredPremises : List KernelEffectDependency
  private checker : String
  private status : KernelObligationResult
  private verified : Bool
  private verifiedWord : String
  private verifiedBody : Program
  private verifiedPremises : List KernelEffectDependency
  deriving BEq, Repr
def KernelWordObligation.result
    (obligation : KernelWordObligation) : KernelObligationResult :=
  obligation.status

def KernelEffectDependency.toReference :
    KernelEffectDependency → Option KernelWordReference
  | .word name type => some { name, type }
  | .primitive _ _ _ => none

def kernelWordReferences : List KernelEffectDependency → List KernelWordReference
  | [] => []
  | dependency :: rest =>
      match dependency.toReference with
      | some reference => reference :: kernelWordReferences rest
      | none => kernelWordReferences rest

def checkedKernelWordObligation (name : String) (dictionary : Dictionary)
    (entry : WordEntry) (hlookup : dictionary name = some entry)
    (boundary : KernelEffectBoundary gamma dictionary entry.body
      entry.type.input entry.type.output) : KernelWordObligation :=
  { word := name
    body := entry.body
    referencedSignatures := kernelWordReferences boundary.dependencies
    requiredPremises := boundary.dependencies
    checker := "ProgramTyping"
    status := .accepted
    verified := true
    verifiedWord := name
    verifiedBody := entry.body
    verifiedPremises := boundary.dependencies }
def uncheckedKernelWordObligation (word : String) : KernelWordObligation :=
  { word, body := .empty, referencedSignatures := [], requiredPremises := [],
    checker := "unchecked", status := .unchecked, verified := false,
    verifiedWord := word, verifiedBody := .empty, verifiedPremises := [] }
def rejectedKernelWordObligation (word : String) (reason : String) :
    KernelWordObligation :=
  { word, body := .empty, referencedSignatures := [], requiredPremises := [],
    checker := "rejected", status := .rejected reason, verified := false,
    verifiedWord := word, verifiedBody := .empty, verifiedPremises := [] }


def composeKernelObligationResults :
    List KernelWordObligation → KernelObligationResult
  | [] => .accepted
  | obligation :: rest =>
      match obligation.status with
      | .rejected reason => .rejected reason
      | .unchecked =>
          match composeKernelObligationResults rest with
          | .rejected reason => .rejected reason
          | _ => .unchecked
      | .accepted =>
          if obligation.verified then
            composeKernelObligationResults rest
          else
            .unchecked

structure KernelVocabularyObligation where
  private mk ::
  private entries : List KernelWordObligation
  deriving BEq, Repr

def KernelVocabularyObligation.words
    (vocabulary : KernelVocabularyObligation) : List KernelWordObligation :=
  vocabulary.entries

def KernelVocabularyObligation.result
    (vocabulary : KernelVocabularyObligation) : KernelObligationResult :=
  composeKernelObligationResults vocabulary.entries

def composeKernelObligations
    (words : List KernelWordObligation) : KernelVocabularyObligation :=
  { entries := words }

def kernelNameMember (name : String) : List String → Bool
  | [] => false
  | head :: tail => name == head || kernelNameMember name tail

def kernelReferenceDependsOnAny (names : List String) :
    List KernelWordReference → Bool
  | [] => false
  | reference :: rest =>
      kernelNameMember reference.name names || kernelReferenceDependsOnAny names rest

def kernelObligationDependsOnAny (names : List String)
    (obligation : KernelWordObligation) : Bool :=
  kernelNameMember obligation.word names ||
    kernelReferenceDependsOnAny names
      (kernelWordReferences obligation.requiredPremises)

def kernelAppendName (names : List String) (name : String) : List String :=
  if kernelNameMember name names then names else names ++ [name]

def expandKernelAffectedNames (obligations : List KernelWordObligation)
    (names : List String) : List String :=
  obligations.foldl (fun expanded obligation =>
    if kernelObligationDependsOnAny expanded obligation then
      kernelAppendName expanded obligation.word
    else
      expanded) names

def kernelAffectedNamesFuel (obligations : List KernelWordObligation) :
    Nat → List String → List String
  | 0, names => names
  | fuel + 1, names =>
      let expanded := expandKernelAffectedNames obligations names
      if expanded.length == names.length then
        expanded
      else
        kernelAffectedNamesFuel obligations fuel expanded

def affectedKernelWordNames (changed : String)
    (obligations : List KernelWordObligation) : List String :=
  kernelAffectedNamesFuel obligations obligations.length [changed]

def invalidateKernelWordObligations (changed : String)
    (obligations : List KernelWordObligation) : List KernelWordObligation :=
  let affected := affectedKernelWordNames changed obligations
  obligations.map (fun obligation =>
    if kernelNameMember obligation.word affected then
      { obligation with status := .unchecked, verified := false }
    else
      obligation)

end Firth.Interpreter
