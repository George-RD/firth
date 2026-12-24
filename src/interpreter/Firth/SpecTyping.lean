import Firth.PrimitiveSafety

namespace Firth.Interpreter

/-! # The kernel judgements as the specification states them

Places where the mechanised judgements of `Firth/Interpreter.lean` are not
literally the text of `files/firth-kernel-spec-draft.md`, and the theorems that
make them agree.

1. **Stack typing.** §4 says "Stack typing is the pointwise typing of its
   values against `Σ`, preserving order and usage", and §5 and §6 state
   progress and preservation for well-typed configurations `⟨V ∣ p⟩`, those
   with `Γ;D ⊢ᵥ V : Σ₁` and `Γ;D ⊢ p : Σ₁ → Σ₂` for some `Σ₁` and `Σ₂`.
   Read as written, the empty stack has the type `ρ` for every row variable
   `ρ`, since a pointwise typing of no values is a bare row
   (`Σ ::= ρ | Σ · τ`, §3). The mechanised
   `StackTyping` types the empty stack at the one row `ρ` only
   (`StackTyping.empty`, the canonical base row that
   `dec.kernel-row-instantiation` Decision 5 keeps), so the `TypedConfig` that
   `preservation` and `progress` are stated for is, on its face, narrower.
   `SpecStackTyping` and `SpecTypedConfig` below are §4's stack typing and
   §5's well-typed configurations as written, and `specTypedConfig_iff`
   proves that they type exactly the configurations `TypedConfig` types.
   `spec_preservation`, `spec_progress` and `standardGamma_specTypeSafety`
   are then preservation, progress and type safety for the specification's
   well-typed configurations.

2. **Quotation usage.** §3 defines a quotation's usage as
   `quotationUsage(p, C) = literalUsage(p) ⊓ meet(usage(v) for v in C)`,
   where `C` is what the quotation captures. The mechanised (QUOT) and value
   typing give `[p]` and `⟦p⟧` the usage `programUsage p`.
   `programUsage_eq_captures` proves that this is §3's
   `quotationUsage(p, C(p))`, with `C(p) = p.captures`, the values of the
   `push` atoms of `p` (nested quotation bodies included), `literalUsage(p) =
   many` (every literal is `many`, which `AtomTyping.lit` checks) and
   `usage(v) = quotationUsage v` (`quotationUsage_of_typing`).
   `dec.kernel-quotation-usage` writes this into the specification's (QUOT)
   and value typing.

3. **Value typing.** §2 has three forms of value: a constant, a quotation
   value and a World value. `valueTyping_iff` states §4's value typing one
   form at a time and proves that `ValueTyping` is exactly that. The World
   rule is the erratum of `dec.kernel-world-values`: without it a step of
   a primitive that yields a World leaves a typed configuration for an untyped one
   (`oldValueRules_break_preservation`, `FirthSpecTypingTest.lean`).

4. **The stack type a step keeps.** §6 asks preservation for "an appropriately
   residual stack type". `preservation` concludes only that the successor is
   typed at some stack types. `preservation_output` and
   `spec_preservation_output` keep the output: if the program takes the stack
   to `Σ₂`, the rest of the program takes the successor's stack to the same
   `Σ₂`.

What "matches the specification" means here: value typing and the program
judgement are the mechanised `ValueTyping` and `ProgramTyping`, whose rules
are §4's rules (with the errata of `dec.real-software-direction` §3,
`dec.kernel-row-instantiation`, `dec.kernel-quotation-usage` and
`dec.kernel-world-values`). `Firth/SpecRules.lean` restates those rules and the
reduction rules of §5 from the text, and proves them equal to the mechanised
ones. What this module states anew is only what the mechanised definitions do
not say literally: the value and stack typing of §4, the well-typed
configuration of §5 and §6, and the captured values `C(p)` of §3.
-/

/-! ## Stack typing and well-typed configurations -/

/-- §4's stack judgement `Γ;D ⊢ᵥ V : Σ`, as written: the pointwise typing of
the stack's values against `Σ`, preserving order and usage. The empty stack
has the type `ρ` for every row variable `ρ`; a stack `v :: V` (with `v` on
top) has the type `Σ · τ` when `Γ;D ⊢ᵥ v : τ` (`ValueTyping`, §4's value
judgement) and `Γ;D ⊢ᵥ V : Σ`. It differs from `StackTyping` only in
`empty`, which `StackTyping` gives the row `ρ` alone. -/
inductive SpecStackTyping (gamma : Gamma) (dictionary : Dictionary) : Stack → StackType → Prop where
  | empty (name : String) : SpecStackTyping gamma dictionary [] (.row name)
  | cons {value : Value} {tail : Stack} {rest : StackType} {type : ValueType}
      (valueType : ValueTyping gamma dictionary value type)
      (tailType : SpecStackTyping gamma dictionary tail rest) :
      SpecStackTyping gamma dictionary (value :: tail) (.snoc rest type)

/-- The well-typed configurations of §5 and §6: `⟨V ∣ p⟩` with
`Γ;D ⊢ᵥ V : Σ₁` (§4's stack typing, `SpecStackTyping`) and
`Γ;D ⊢ p : Σ₁ → Σ₂` (`ProgramTyping`) for some `Σ₁` and `Σ₂`. -/
def SpecTypedConfig (gamma : Gamma) (dictionary : Dictionary) (config : Config) : Prop :=
  ∃ stackType outputType,
    SpecStackTyping gamma dictionary config.stack stackType ∧
      ProgramTyping gamma dictionary config.program stackType outputType

/-- The substitution that renames every row variable to the base row `ρ` that
`StackTyping.empty` uses. -/
def baseRow : RowSubst := fun _ => .row "ρ"

/-- A mechanised stack typing is one the specification gives: the row `ρ` is
a row. -/
theorem StackTyping.toSpec {gamma : Gamma} {dictionary : Dictionary} :
    ∀ {stack : Stack} {stackType : StackType},
      StackTyping gamma dictionary stack stackType →
        SpecStackTyping gamma dictionary stack stackType
  | [], _, typing => by
      cases typing
      exact .empty "ρ"
  | _ :: _, _, typing => by
      cases typing with
      | cons valueType tailType => exact .cons valueType (StackTyping.toSpec tailType)

/-- A specification stack typing at `Σ` is a mechanised one at `Σ` with every
row renamed to `ρ`, inside quotation types too: the bottom row becomes the
base row, and each value keeps a typing at its renamed type by the
substitution theorem (`ValueTyping.subst`). -/
theorem SpecStackTyping.toStackTyping {gamma : Gamma} {dictionary : Dictionary}
    {stack : Stack} {stackType : StackType}
    (typing : SpecStackTyping gamma dictionary stack stackType) :
    StackTyping gamma dictionary stack (stackType.subst baseRow) := by
  induction typing with
  | empty _ => exact .empty
  | cons valueType _ tailTyping => exact .cons (ValueTyping.subst baseRow valueType) tailTyping

/-- The specification's well-typed configurations are exactly the mechanised
ones. From a specification typing at `Σ₁ → Σ₂`, renaming every row to `ρ`
gives a mechanised typing at `Σ₁[ρ⃗ := ρ] → Σ₂[ρ⃗ := ρ]`: the stack by
`SpecStackTyping.toStackTyping`, the program by the substitution theorem
(`ProgramTyping.subst`). -/
theorem specTypedConfig_iff {gamma : Gamma} {dictionary : Dictionary} {config : Config} :
    SpecTypedConfig gamma dictionary config ↔ TypedConfig gamma dictionary config := by
  constructor
  · rintro ⟨stackType, outputType, stackTyping, programTyping⟩
    exact ⟨_, _, stackTyping.toStackTyping, programTyping.subst baseRow⟩
  · rintro ⟨stackType, outputType, stackTyping, programTyping⟩
    exact ⟨_, _, stackTyping.toSpec, programTyping⟩

/-- Preservation (§6, obligation 2) for the specification's well-typed
configurations, under the premises of `preservation`. -/
theorem spec_preservation (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable)
    (dictionaryWellTyped : DictionaryWellTyped gamma dictionary)
    (primitivesPreserve : PrimitivesPreserve gamma dictionary) {config next : Config}
    (configTyping : SpecTypedConfig gamma dictionary config)
    (successor : HasSuccessor gamma dictionary costs config next) :
    SpecTypedConfig gamma dictionary next :=
  specTypedConfig_iff.mpr
    (preservation gamma dictionary costs dictionaryWellTyped primitivesPreserve
      (specTypedConfig_iff.mp configTyping) successor)

/-- Progress (§6, obligation 3) for the specification's well-typed
configurations, under the literal, primitive-signature and dictionary
well-formedness premises of `progress`: a non-terminal one steps, or stops at
a primitive declared partial (a primitive fault). -/
theorem spec_progress (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable)
    (literalTypingSound : LiteralTypingSound gamma)
    (dictionaryWellTyped : DictionaryWellTyped gamma dictionary)
    (primitivesWellFormed : PrimitivesWellFormed gamma dictionary) {config : Config}
    (configTyping : SpecTypedConfig gamma dictionary config)
    (nonterminal : config.program ≠ .empty) :
    (∃ next, HasSuccessor gamma dictionary costs config next) ∨
      PrimitiveFault gamma dictionary costs config :=
  progress gamma dictionary costs literalTypingSound dictionaryWellTyped primitivesWellFormed
    (specTypedConfig_iff.mp configTyping) nonterminal

/-- Type safety for the shipped primitive table, for the specification's
well-typed configurations: no premise about primitives remains. -/
theorem standardGamma_specTypeSafety {decls : Decls} (dictionary : Dictionary) (costs : CostTable)
    (dictionaryWellTyped : DictionaryWellTyped (standardGamma decls) dictionary) {config : Config}
    (configTyping : SpecTypedConfig (standardGamma decls) dictionary config)
    (nonterminal : config.program ≠ .empty) :
    (∃ next, HasSuccessor (standardGamma decls) dictionary costs config next ∧
      SpecTypedConfig (standardGamma decls) dictionary next) ∨
      PrimitiveFault (standardGamma decls) dictionary costs config := by
  rcases standardGamma_typeSafety dictionary costs dictionaryWellTyped
      (specTypedConfig_iff.mp configTyping) nonterminal with
    ⟨next, successor, nextTyping⟩ | fault
  · exact .inl ⟨next, successor, specTypedConfig_iff.mpr nextTyping⟩
  · exact .inr fault

/-! ## Preservation that keeps the output stack type

`TypedConfig` hides both stack types of a configuration. Preservation in the
form a program's signature needs fixes the output: running a step of
`⟨V ∣ p⟩` with `p : Σ₁ → Σ₂` and `V : Σ₁` leaves `⟨V' ∣ p'⟩` with
`p' : Σ₁' → Σ₂` and `V' : Σ₁'` for some residual `Σ₁'` and the same `Σ₂`. -/

/-- A mechanised typing of a configuration whose program ends at
`outputType`. -/
def TypedConfigAt (gamma : Gamma) (dictionary : Dictionary) (config : Config)
    (outputType : StackType) : Prop :=
  ∃ stackType, StackTyping gamma dictionary config.stack stackType ∧
    ProgramTyping gamma dictionary config.program stackType outputType

/-- A typing by the specification's stack typing of a configuration whose
program ends at `outputType`. -/
def SpecTypedConfigAt (gamma : Gamma) (dictionary : Dictionary) (config : Config)
    (outputType : StackType) : Prop :=
  ∃ stackType, SpecStackTyping gamma dictionary config.stack stackType ∧
    ProgramTyping gamma dictionary config.program stackType outputType

/-- `compose` stores the meet of the usages its two inputs store. For inputs
that have a type this is the usage of the composed body, §3's
`quotationUsage(q₁ ; q₂, C(q₁ ; q₂))` by `programUsage_eq_captures`. An input
with no type may store any usage, so the premises are needed. -/
theorem compose_stores_programUsage {gamma : Gamma} {dictionary : Dictionary}
    {first second : Program} {usage₁ usage₂ : Usage} {type₁ type₂ : ValueType}
    (firstTyping : ValueTyping gamma dictionary (.quotation first usage₁) type₁)
    (secondTyping : ValueTyping gamma dictionary (.quotation second usage₂) type₂) :
    usageMeet usage₁ usage₂ = programUsage (first.append second) := by
  cases firstTyping
  cases secondTyping
  exact (programUsage_append first second).symm

/-- Preservation with the output stack type kept, for the mechanised stack
typing, under the premises of `preservation`. -/
theorem preservation_output (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable)
    (dictionaryWellTyped : DictionaryWellTyped gamma dictionary)
    (primitivesPreserve : PrimitivesPreserve gamma dictionary) {config next : Config}
    {outputType : StackType}
    (configTyping : TypedConfigAt gamma dictionary config outputType)
    (successor : HasSuccessor gamma dictionary costs config next) :
    TypedConfigAt gamma dictionary next outputType := by
  rcases config with ⟨stack, program⟩
  rcases configTyping with ⟨stackType, stackTyping, programTyping⟩
  rcases successor with ⟨cost, successor⟩
  cases programTyping with
  | empty => cases successor
  | cons headTyping restTyping =>
    cases headTyping with
    | lit h =>
        simp [step, h] at successor
        rcases successor with ⟨rfl, rfl⟩
        exact ⟨_, .cons (.literal h) stackTyping, restTyping⟩
    | push h =>
        simp [step] at successor
        rcases successor with ⟨rfl, rfl⟩
        exact ⟨_, .cons h stackTyping, restTyping⟩
    | quotation h =>
        simp [step] at successor
        rcases successor with ⟨rfl, rfl⟩
        exact ⟨_, .cons (.quotation h) stackTyping, restTyping⟩
    | dup _ =>
        obtain ⟨value, tail, rfl, valueTyping, tailTyping⟩ := stackTyping_snoc_inv stackTyping
        simp [step] at successor
        rcases successor with ⟨rfl, rfl⟩
        exact ⟨_, .cons valueTyping (.cons valueTyping tailTyping), restTyping⟩
    | drop _ =>
        obtain ⟨value, tail, rfl, _, tailTyping⟩ := stackTyping_snoc_inv stackTyping
        simp [step] at successor
        rcases successor with ⟨rfl, rfl⟩
        exact ⟨_, tailTyping, restTyping⟩
    | swap =>
        obtain ⟨second, _, rfl, secondTyping, upper⟩ := stackTyping_snoc_inv stackTyping
        obtain ⟨first, tail, rfl, firstTyping, tailTyping⟩ := stackTyping_snoc_inv upper
        simp [step] at successor
        rcases successor with ⟨rfl, rfl⟩
        exact ⟨_, .cons firstTyping (.cons secondTyping tailTyping), restTyping⟩
    | pick h _ =>
        obtain ⟨value, found, valueTyping⟩ := stackTyping_pickAt stackTyping h
        simp [step, found] at successor
        rcases successor with ⟨rfl, rfl⟩
        exact ⟨_, .cons valueTyping stackTyping, restTyping⟩
    | roll h =>
        obtain ⟨value, tail, found, valueTyping, tailTyping⟩ := stackTyping_rollAt stackTyping h
        simp [step, found] at successor
        rcases successor with ⟨rfl, rfl⟩
        exact ⟨_, .cons valueTyping tailTyping, restTyping⟩
    | call =>
        obtain ⟨_, tail, rfl, quotationTyping, tailTyping⟩ := stackTyping_snoc_inv stackTyping
        obtain ⟨body, rfl, _, bodyTyping⟩ := valueTyping_quotation_unpack quotationTyping
        simp [step] at successor
        rcases successor with ⟨rfl, rfl⟩
        exact ⟨_, tailTyping, programTyping_append body _ bodyTyping restTyping⟩
    | dip =>
        obtain ⟨_, _, rfl, quotationTyping, upper⟩ := stackTyping_snoc_inv stackTyping
        obtain ⟨value, tail, rfl, valueTyping, tailTyping⟩ := stackTyping_snoc_inv upper
        obtain ⟨body, rfl, _, bodyTyping⟩ := valueTyping_quotation_unpack quotationTyping
        simp [step] at successor
        rcases successor with ⟨rfl, rfl⟩
        exact ⟨_, tailTyping, programTyping_append body _ bodyTyping
          (.cons (.push valueTyping) restTyping)⟩
    | compose =>
        obtain ⟨_, _, rfl, secondTyping, upper⟩ := stackTyping_snoc_inv stackTyping
        obtain ⟨_, tail, rfl, firstTyping, tailTyping⟩ := stackTyping_snoc_inv upper
        obtain ⟨second, rfl, rfl, secondBody⟩ := valueTyping_quotation_unpack secondTyping
        obtain ⟨first, rfl, rfl, firstBody⟩ := valueTyping_quotation_unpack firstTyping
        have composed := ValueTyping.quotation (programTyping_append first second firstBody secondBody)
        rw [← compose_stores_programUsage firstTyping secondTyping] at composed
        simp [step] at successor
        rw [← successor.1, compose_usage_runtime_eq]
        exact ⟨_, .cons composed tailTyping, restTyping⟩
    | @quote _ frame _ =>
        obtain ⟨value, tail, rfl, valueTyping, tailTyping⟩ := stackTyping_snoc_inv stackTyping
        simp [step] at successor
        rcases successor with ⟨rfl, rfl⟩
        rw [usageMeet_many_right, ← quotationUsage_of_typing valueTyping] at restTyping
        have quoted := ValueTyping.quotation (push_program_typing (stack := frame) valueTyping)
        simp only [programUsage, atomUsage, usageMeet_many_left] at quoted
        exact ⟨_, .cons quoted tailTyping, restTyping⟩
    | ifThenElse =>
        obtain ⟨_, _, rfl, falseTyping, upper⟩ := stackTyping_snoc_inv stackTyping
        obtain ⟨_, _, rfl, trueTyping, upper⟩ := stackTyping_snoc_inv upper
        obtain ⟨condition, tail, rfl, _, tailTyping⟩ := stackTyping_snoc_inv upper
        obtain ⟨falseBody, rfl, _, falseBodyTyping⟩ := valueTyping_quotation_unpack falseTyping
        obtain ⟨trueBody, rfl, _, trueBodyTyping⟩ := valueTyping_quotation_unpack trueTyping
        cases condition with
        | world _ => simp [step] at successor
        | quotation _ _ => simp [step] at successor
        | literal literal =>
          cases literal with
          | bool condition =>
              simp [step] at successor
              rcases successor with ⟨rfl, rfl⟩
              cases condition
              · exact ⟨_, tailTyping, programTyping_append falseBody _ falseBodyTyping restTyping⟩
              · exact ⟨_, tailTyping, programTyping_append trueBody _ trueBodyTyping restTyping⟩
          | _ => simp [step] at successor
    | word h =>
        obtain ⟨entry, σ, entryEq, rfl, rfl⟩ := h
        simp [step, entryEq] at successor
        rcases successor with ⟨rfl, rfl⟩
        exact ⟨_, stackTyping, programTyping_append entry.body _
          ((dictionaryWellTyped _ entry entryEq).subst σ) restTyping⟩
    | prim h =>
        obtain ⟨specification, σ, h, rfl, rfl⟩ := h
        simp [step, h] at successor
        split at successor
        case h_1 result delta =>
            cases successor
            exact ⟨_, primitivesPreserve _ specification σ _ _ h stackTyping delta, restTyping⟩
        case h_2 => cases successor

/-- The renaming that exchanges the rows `ρ` and `name`. It is its own
inverse (`swapBase_involutive`), which `baseRow` is not: renaming every row to
`ρ` forgets the output type, exchanging two rows does not. -/
def swapBase (name : String) : RowSubst := fun row =>
  if row = "ρ" then .row name else if row = name then .row "ρ" else .row row

theorem swapBase_involutive (name : String) (stackType : StackType) :
    (stackType.subst (swapBase name)).subst (swapBase name) = stackType := by
  rw [StackType.subst_comp]
  refine (StackType.subst_congr stackType fun row _ => ?_).trans (StackType.subst_row stackType)
  by_cases isBase : row = "ρ"
  · subst isBase
    by_cases same : name = "ρ" <;> simp [swapBase, StackType.subst, same]
  · by_cases isName : row = name
    · subst isName
      simp [swapBase, StackType.subst, isBase]
    · simp [swapBase, StackType.subst, isBase, isName]

/-- The row at the bottom of a stack type. -/
def bottomRow : StackType → String
  | .row name => name
  | .snoc rest _ => bottomRow rest

/-- Exchanging the bottom row with `ρ` turns a specification stack typing into
a mechanised one. -/
theorem SpecStackTyping.swapToBase {gamma : Gamma} {dictionary : Dictionary}
    {stack : Stack} {stackType : StackType}
    (typing : SpecStackTyping gamma dictionary stack stackType) :
    StackTyping gamma dictionary stack (stackType.subst (swapBase (bottomRow stackType))) := by
  induction typing with
  | empty name =>
      have base : swapBase name name = .row "ρ" := by
        by_cases same : name = "ρ" <;> simp [swapBase, same]
      simp only [StackType.subst, bottomRow, base]
      exact .empty
  | cons valueType _ tailTyping => exact .cons (ValueTyping.subst _ valueType) tailTyping

/-- Exchanging `ρ` with any row turns a mechanised stack typing into a
specification one. -/
theorem StackTyping.swapToSpec {gamma : Gamma} {dictionary : Dictionary} (name : String) :
    ∀ {stack : Stack} {stackType : StackType},
      StackTyping gamma dictionary stack stackType →
        SpecStackTyping gamma dictionary stack (stackType.subst (swapBase name))
  | [], _, typing => by
      cases typing
      simpa [StackType.subst, swapBase] using SpecStackTyping.empty name
  | _ :: _, _, typing => by
      cases typing with
      | cons valueType tailType =>
          exact .cons (ValueTyping.subst _ valueType) (StackTyping.swapToSpec name tailType)

/-- Preservation (§6, obligation 2) with the residual stack type §6 asks for:
from `V : Σ₁` by §4's stack typing and `p : Σ₁ → Σ₂`, a step of `⟨V ∣ p⟩`
gives `⟨V' ∣ p'⟩` with `V' : Σ₁'` and `p' : Σ₁' → Σ₂` for some `Σ₁'` and the
same `Σ₂`. The premises are those of `preservation`. -/
theorem spec_preservation_output (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable)
    (dictionaryWellTyped : DictionaryWellTyped gamma dictionary)
    (primitivesPreserve : PrimitivesPreserve gamma dictionary) {config next : Config}
    {outputType : StackType}
    (configTyping : SpecTypedConfigAt gamma dictionary config outputType)
    (successor : HasSuccessor gamma dictionary costs config next) :
    SpecTypedConfigAt gamma dictionary next outputType := by
  obtain ⟨stackType, stackTyping, programTyping⟩ := configTyping
  let name := bottomRow stackType
  obtain ⟨residual, residualStack, residualProgram⟩ :=
    preservation_output gamma dictionary costs dictionaryWellTyped primitivesPreserve
      ⟨_, stackTyping.swapToBase, programTyping.subst (swapBase name)⟩ successor
  refine ⟨_, residualStack.swapToSpec name, ?_⟩
  have restored := residualProgram.subst (swapBase name)
  rwa [swapBase_involutive] at restored

/-! ## Quotation usage -/

mutual
  /-- §3's `C(p)`, the values a program captures: the value of each of its
  `push v` atoms, those inside nested quotation bodies `[q]` included, in
  order. A pushed quotation value is one captured value; what it captures in
  turn is in the usage it stores. -/
  def Program.captures : Program → List Value
    | .empty => []
    | .cons head tail => Atom.captures head ++ Program.captures tail

  def Atom.captures : Atom → List Value
    | .push value => [value]
    | .quotation body => Program.captures body
    | _ => []
end

/-- §3's `meet(...)` of a list of usages; the empty meet is `many`. -/
def usageMeetAll (usages : List Usage) : Usage :=
  usages.foldr usageMeet .many

theorem usageMeetAll_append (left right : List Usage) :
    usageMeetAll (left ++ right) = usageMeet (usageMeetAll left) (usageMeetAll right) := by
  induction left with
  | nil => simp [usageMeetAll, usageMeet_many_right]
  | cons head tail ih =>
      simp only [usageMeetAll, List.cons_append, List.foldr_cons] at ih ⊢
      rw [ih, usageMeet_assoc]

mutual
  /-- The mechanised usage of a program is §3's
  `quotationUsage(p, C(p)) = literalUsage(p) ⊓ meet(usage(v) for v in C(p))`,
  with `literalUsage(p) = many` and `usage(v) = quotationUsage v`. -/
  theorem programUsage_eq_captures : (program : Program) →
      programUsage program = usageMeetAll ((Program.captures program).map quotationUsage)
    | .empty => rfl
    | .cons head tail => by
        rw [programUsage, Program.captures, List.map_append, usageMeetAll_append,
          atomUsage_eq_captures head, programUsage_eq_captures tail]

  theorem atomUsage_eq_captures : (atom : Atom) →
      atomUsage atom = usageMeetAll ((Atom.captures atom).map quotationUsage)
    | .push value => by
        simp [atomUsage, Atom.captures, usageMeetAll, usageMeet_many_left]
    | .quotation body => by
        rw [atomUsage, Atom.captures, programUsage_eq_captures body]
    | .lit _ | .dup | .drop | .swap | .pick _ | .roll _ | .dip | .call | .compose | .quote
    | .ifThenElse | .word _ | .prim _ => rfl
end

/-- A quotation that captures nothing is `many`: every program written in
source, since `push` exists only in the semantics (§5). -/
theorem programUsage_of_captures_nil {program : Program}
    (noCaptures : Program.captures program = []) : programUsage program = .many := by
  rw [programUsage_eq_captures, noCaptures]
  rfl

/-! ## Value typing -/

/-- §4's value typing, one case for each form of value in §2: a constant has
the base type `Γ` gives it, at `many`; a quotation value has a program effect
of its body and the usage it stores, which must be `quotationUsage(q, C(q))`;
a World value is `World^linear`. The match has no default case, so a new form
of value does not build until its rule is stated here. -/
theorem valueTyping_iff {gamma : Gamma} {dictionary : Dictionary} {value : Value}
    {type : ValueType} :
    ValueTyping gamma dictionary value type ↔
      match value with
      | .literal constant =>
          ∃ base, gamma.literalType constant = some base ∧ type = .base base .many
      | .quotation body usage =>
          usage = usageMeetAll ((Program.captures body).map quotationUsage) ∧
            ∃ input output, ProgramTyping gamma dictionary body input output ∧
              type = .quotation input output usage
      | .world _ => type = .base .world .linear := by
  constructor
  · intro typing
    cases typing with
    | literal h => exact ⟨_, h, rfl⟩
    | quotation h => exact ⟨programUsage_eq_captures _, _, _, h, rfl⟩
    | world => rfl
  · intro rule
    cases value with
    | literal constant =>
        obtain ⟨base, h, rfl⟩ := rule
        exact .literal h
    | quotation body usage =>
        obtain ⟨stored, input, output, h, rfl⟩ := rule
        rw [← programUsage_eq_captures] at stored
        subst stored
        exact .quotation h
    | world id =>
        cases rule
        exact .world

end Firth.Interpreter
