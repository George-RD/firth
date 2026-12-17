import Firth.Progress

namespace Firth.Interpreter

/-! # The kernel judgements as the specification states them

Two places where the mechanised judgements of `Firth/Interpreter.lean` are not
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
   `spec_preservation`, `spec_progress` and `defaultGamma_specTypeSafety`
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

What "matches the specification" means here: value typing and the program
judgement are the mechanised `ValueTyping` and `ProgramTyping`, whose rules
are §4's rules (with the errata of `dec.real-software-direction` §3,
`dec.kernel-row-instantiation` and `dec.kernel-quotation-usage`); this module
does not restate them. What it states anew is only what the mechanised
definitions do not say literally: the stack typing of §4, the well-typed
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
theorem defaultGamma_specTypeSafety (dictionary : Dictionary) (costs : CostTable)
    (dictionaryWellTyped : DictionaryWellTyped defaultGamma dictionary) {config : Config}
    (configTyping : SpecTypedConfig defaultGamma dictionary config)
    (nonterminal : config.program ≠ .empty) :
    (∃ next, HasSuccessor defaultGamma dictionary costs config next ∧
      SpecTypedConfig defaultGamma dictionary next) ∨
      PrimitiveFault defaultGamma dictionary costs config := by
  rcases defaultGamma_typeSafety dictionary costs dictionaryWellTyped
      (specTypedConfig_iff.mp configTyping) nonterminal with
    ⟨next, successor, nextTyping⟩ | fault
  · exact .inl ⟨next, successor, specTypedConfig_iff.mpr nextTyping⟩
  · exact .inr fault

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

end Firth.Interpreter
