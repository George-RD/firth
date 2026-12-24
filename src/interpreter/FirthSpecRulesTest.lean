import Firth.SpecRules

/-!
Lean tests of `Firth.SpecRules`. Each theorem is checked when this module is
built.

The theorems there say that the specification's rules, as transcribed, are the
mechanised ones. Each mutant here is the transcription with one rule wrong, and
a theorem proves that it is not the mechanised judgement, so the agreement
could not have been proved of it. `sameRule_agrees` and `sameStep_agrees` are the controls:
with no rule changed, the same construction does agree.
-/

open Firth.Interpreter

namespace SpecRulesTest

abbrev ρ : StackType := .row "ρ"
abbrev I : ValueType := .base .int .many
abbrev W : ValueType := .base .world .linear
abbrev Γ : Gamma := standardGamma []

/-- The state in every World here. The typing does not depend on it. -/
abbrev state : Firth.World.State := default

/-! ## The typing rules, with one changed -/

/-- §4's rules for one atom, but `wrong` for the atoms `changed` picks. -/
def WithRule (changed : Atom → Bool) (wrong : Atom → StackType → StackType → Prop)
    (D : Dictionary) (a : Atom) (S T : StackType) : Prop :=
  if changed a then wrong a S T else SpecAtomRule Γ D a S T

/-- The control: §4's own rules in the changed place are `AtomTyping`. -/
theorem sameRule_agrees (changed : Atom → Bool) {D a S T} :
    WithRule changed (SpecAtomRule Γ D) D a S T ↔ AtomTyping Γ D a S T := by
  simp [WithRule, specAtomRule_iff]

/-- Mutant 1: (QUOTE) at a bare row only, the reading of "fresh row" that
`dec.kernel-row-instantiation` rejects. -/
def quoteAtRow : Atom → StackType → StackType → Prop := fun _ S T =>
  ∃ (R : StackType) (τ : ValueType) (row : String), S = .snoc R τ ∧
    T = .snoc R (.quotation (.row row) (.snoc (.row row) τ) (usageMeet .many τ.usage))

theorem quoteAtRow_disagrees :
    ¬ ∀ a S T, WithRule (· matches .quote) quoteAtRow emptyDictionary a S T ↔
      AtomTyping Γ emptyDictionary a S T := by
  intro agrees
  -- `quote` at the frame `ρ · Int`, which the second `quote` of a two-capture closure needs.
  have mutant := (agrees .quote (.snoc ρ I)
    (.snoc ρ (.quotation (.snoc ρ I) (.snoc (.snoc ρ I) I) .many))).mpr
      (.quote (frame := .snoc ρ I))
  obtain ⟨_, _, _, _, frame⟩ := mutant
  cases frame

/-- `w : ρ → ρ`, with an empty body. -/
def idDictionary : Dictionary
  | "w" => some { type := { rowVariables := ["ρ"], input := ρ, output := ρ }, body := .empty }
  | _ => none

/-- Mutant 2: (WORD) at exactly the declared type, with no row substitution.
S1 was reopened for this rule (#270). -/
def wordAtDeclared : Atom → StackType → StackType → Prop := fun a S T =>
  ∃ w entry, a = .word w ∧ idDictionary w = some entry ∧ S = entry.type.input ∧ T = entry.type.output

theorem wordAtDeclared_disagrees :
    ¬ ∀ a S T, WithRule (· matches .word _) wordAtDeclared idDictionary a S T ↔
      AtomTyping Γ idDictionary a S T := by
  intro agrees
  -- `w` with an `Int` on the stack below it.
  have mutant := (agrees (.word "w") (.snoc ρ I) (.snoc ρ I)).mpr
    (.word ⟨_, fun _ => .snoc ρ I, rfl, rfl, rfl⟩)
  obtain ⟨_, _, same, found, input, _⟩ := mutant
  cases same
  cases found
  cases input

/-- Mutant 3: (QUOT) at `many` whatever the body captures, the rule before
`dec.kernel-quotation-usage`. -/
def quotAtMany (D : Dictionary) : Atom → StackType → StackType → Prop := fun a S T =>
  ∃ p T₁ T₂, a = .quotation p ∧ SpecProgramRule Γ D p T₁ T₂ ∧ T = .snoc S (.quotation T₁ T₂ .many)

theorem quotAtMany_disagrees :
    ¬ ∀ a S T, WithRule (· matches .quotation _) (quotAtMany emptyDictionary) emptyDictionary a S T ↔
      AtomTyping Γ emptyDictionary a S T := by
  intro agrees
  -- `[push (world s)]`, a quotation that captures a `World`, at `many`.
  have mechanised := (agrees (.quotation (.cons (.push (.world state)) .empty)) ρ
    (.snoc ρ (.quotation ρ (.snoc ρ W) .many))).mp
      ⟨_, _, _, rfl, .SEQ (.PUSH .world) .EMPTY, rfl⟩
  generalize output : StackType.snoc ρ (.quotation ρ (.snoc ρ W) .many) = T at mechanised
  cases mechanised
  simp [programUsage, atomUsage, quotationUsage, usageMeet] at output

/-! ## The reduction rules, with one changed -/

/-- §5's rules, but `wrong` for the configurations whose next atom `changed`
picks. -/
def WithStep (changed : Atom → Bool) (wrong : Config → Config → Prop) (c c' : Config) : Prop :=
  match c.program with
  | .cons a _ => if changed a then wrong c c' else SpecStep Γ emptyDictionary c c'
  | .empty => SpecStep Γ emptyDictionary c c'

/-- The control: §5's own rules in the changed place are `HasSuccessor`. -/
theorem sameStep_agrees (changed : Atom → Bool) {costs c c'} :
    WithStep changed (SpecStep Γ emptyDictionary) c c' ↔ HasSuccessor Γ emptyDictionary costs c c' := by
  unfold WithStep
  split <;> simp [specStep_iff (costs := costs)]

/-- Mutant 4: (S-DIP) without `push v`, so the value it buries is lost. -/
def dipLoses : Config → Config → Prop := fun c c' =>
  ∃ V v q u p, c = ⟨.quotation q u :: v :: V, .cons .dip p⟩ ∧ c' = ⟨V, q.append p⟩

theorem dipLoses_disagrees (costs : CostTable) :
    ¬ ∀ c c', WithStep (· matches .dip) dipLoses c c' ↔ HasSuccessor Γ emptyDictionary costs c c' := by
  intro agrees
  -- `7 [ ] dip`, which must leave the 7.
  have mechanised := (agrees ⟨[.quotation .empty .many, .literal (.int 7)], .cons .dip .empty⟩
    ⟨[], .empty⟩).mp ⟨[], _, _, _, _, rfl, rfl⟩
  obtain ⟨_, step⟩ := mechanised
  simp [Firth.Interpreter.step, Program.append] at step

/-! ## §4's condition on primitives -/

/-- A `Γ` whose every primitive declares an `Int` and leaves nothing. -/
def leavesNothing : Gamma where
  literalType := Γ.literalType
  primitive _ := some { inputs := [], outputs := [I], run := fun _ => some [] }

/-- It does not meet the condition, which `standardGamma_specPrimitiveRule`
proves of the reference `Γ`. -/
theorem leavesNothing_refused : ¬ SpecPrimitiveRule leavesNothing emptyDictionary := by
  intro rule
  have typed := (rule (.int .add) _ StackType.row [] rfl (.empty "ρ")).1 [] rfl
  cases typed

end SpecRulesTest

#print axioms specProgramRule_iff
#print axioms specAtomRule_iff
#print axioms specValueRule_iff
#print axioms specStackRule_iff
#print axioms specStep_iff
#print axioms specPrims_wellFormed
#print axioms standardGamma_specPrimitiveRule
#print axioms specStep_deterministic
#print axioms specStep_preservation
#print axioms specStep_progress
#print axioms specStep_standardGamma_safety
#print axioms linear_base_value_is_world
#print axioms SpecRulesTest.sameRule_agrees
#print axioms SpecRulesTest.quoteAtRow_disagrees
#print axioms SpecRulesTest.wordAtDeclared_disagrees
#print axioms SpecRulesTest.quotAtMany_disagrees
#print axioms SpecRulesTest.sameStep_agrees
#print axioms SpecRulesTest.dipLoses_disagrees
#print axioms SpecRulesTest.leavesNothing_refused
