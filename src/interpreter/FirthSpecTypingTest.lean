import Firth.SpecTyping

/-!
Lean tests of `Firth.SpecTyping` and of `dec.kernel-quotation-usage`. Each
theorem is checked when this module is built.

The planted cases show what each theorem of `Firth.SpecTyping` is needed for,
and the mutants show that a wrong version of it is refused: each mutant is
defined here and a theorem proves the statement it would need false.
-/

open Firth.Interpreter

namespace SpecTypingTest

abbrev ρ : StackType := .row "ρ"
abbrev α : StackType := .row "α"
abbrev I : ValueType := .base .int .many
abbrev W : ValueType := .base .world .linear

/-- The state in every World here. The typing does not depend on it. -/
abbrev state : Firth.World.State := default

/-! ## The empty stack at any row -/

/-- The planted case: the mechanised stack typing alone refuses the empty
stack at the row `α`, which §4's stack typing gives it. Without
`specTypedConfig_iff`, `preservation` and `progress` would say nothing about a
configuration typed from `α`. -/
theorem empty_not_at_alpha (gamma : Gamma) (dictionary : Dictionary) :
    ¬ StackTyping gamma dictionary [] α ∧ SpecStackTyping gamma dictionary [] α := by
  refine ⟨fun typing => ?_, .empty "α"⟩
  have base : ∀ {stackType : StackType},
      StackTyping gamma dictionary [] stackType → stackType = ρ := by
    intro stackType bottom
    cases bottom
    rfl
  exact absurd (base typing) (by decide)

/-- `call` on the stack `⟦ ⟧`, typed from `α · [α → α]^many`: the row `α` is
the bottom of the stack and the frame of the quotation type. -/
def callConfig : Config :=
  { stack := [.quotation .empty .many], program := .cons .call .empty }

abbrev callType : StackType := .snoc α (.quotation α α .many)

theorem callConfig_specTyped :
    SpecTypedConfig (standardGamma []) emptyDictionary callConfig :=
  ⟨callType, α, .cons (.quotation .empty) (.empty "α"), .cons .call .empty⟩

/-- The mechanised stack typing refuses that stack type, so only the bridge
brings this configuration under `preservation` and `progress`. -/
theorem callConfig_not_at_alpha :
    ¬ StackTyping (standardGamma []) emptyDictionary callConfig.stack callType := by
  intro typing
  cases typing with
  | cons _ tailTyping => exact (empty_not_at_alpha (standardGamma []) emptyDictionary).1 tailTyping

/-- Type safety for it, by `standardGamma_specTypeSafety`. -/
theorem callConfig_safe (costs : CostTable) :
    (∃ next, HasSuccessor (standardGamma []) emptyDictionary costs callConfig next ∧
        SpecTypedConfig (standardGamma []) emptyDictionary next) ∨
      PrimitiveFault (standardGamma []) emptyDictionary costs callConfig :=
  standardGamma_specTypeSafety emptyDictionary costs (fun _ _ found => by cases found)
    callConfig_specTyped (by simp [callConfig])

/-! ### Mutant 1: a bridge that renames only the bottom row

`specTypedConfig_iff` renames every row to `ρ`, inside quotation types too
(`StackType.subst`). A bridge that renamed only the bottom row of the stack
type would keep the stack typing but lose the program's: from
`ρ · [α → α]^many`, `call` has no typing, because its quotation's input must
be the stack beneath it. -/

/-- The mutant renaming: the bottom row becomes `ρ`, quotation types are left
as they are. -/
def renameBottom : StackType → StackType
  | .row _ => ρ
  | .snoc rest type => .snoc (renameBottom rest) type

theorem renameBottom_breaks_bridge :
    StackTyping (standardGamma []) emptyDictionary callConfig.stack (renameBottom callType) ∧
      (∀ output, ¬ ProgramTyping (standardGamma []) emptyDictionary callConfig.program
        (renameBottom callType) output) ∧
      ProgramTyping (standardGamma []) emptyDictionary callConfig.program
        (callType.subst baseRow) ρ := by
  refine ⟨.cons (.quotation .empty) .empty, fun output typing => ?_, .cons .call .empty⟩
  cases typing with
  | cons headTyping _ =>
    have refused : ∀ {input middle : StackType},
        AtomTyping (standardGamma []) emptyDictionary .call input middle →
          input ≠ .snoc ρ (.quotation α α .many) := by
      intro input middle callTyping
      cases callTyping
      intro same
      simp only [StackType.snoc.injEq, ValueType.quotation.injEq] at same
      exact absurd (same.1.symm.trans same.2.1) (by decide)
    exact refused headTyping rfl

/-! ### Mutant 2: a pointwise stack typing that ignores usage

§4 says stack typing preserves usage. A pointwise typing that let a value
stand at its type with any usage would type the World at `World^many`, where
`dup` is allowed, so it would type `dup` on the stack `[World]`. The
specification does not, so `specTypedConfig_iff` is false for the mutant. -/

/-- A value type with its usage replaced. -/
def withUsage : ValueType → Usage → ValueType
  | .base type _, usage => .base type usage
  | .quotation input output _, usage => .quotation input output usage

inductive UsagelessStackTyping (gamma : Gamma) (dictionary : Dictionary) :
    Stack → StackType → Prop where
  | empty (name : String) : UsagelessStackTyping gamma dictionary [] (.row name)
  | cons {value : Value} {tail : Stack} {rest : StackType} {type : ValueType} (usage : Usage)
      (valueType : ValueTyping gamma dictionary value type)
      (tailType : UsagelessStackTyping gamma dictionary tail rest) :
      UsagelessStackTyping gamma dictionary (value :: tail) (.snoc rest (withUsage type usage))

def UsagelessTypedConfig (gamma : Gamma) (dictionary : Dictionary) (config : Config) : Prop :=
  ∃ stackType outputType,
    UsagelessStackTyping gamma dictionary config.stack stackType ∧
      ProgramTyping gamma dictionary config.program stackType outputType

def worldDup : Config := { stack := [.world state], program := .cons .dup .empty }

theorem usageless_breaks_bridge :
    UsagelessTypedConfig (standardGamma []) emptyDictionary worldDup ∧
      ¬ SpecTypedConfig (standardGamma []) emptyDictionary worldDup := by
  refine ⟨⟨.snoc ρ (.base .world .many), _, .cons .many .world (.empty "ρ"),
    .cons (.dup rfl) .empty⟩, fun specTyping => ?_⟩
  obtain ⟨stackType, outputType, stackTyping, programTyping⟩ :=
    specTypedConfig_iff.mp specTyping
  cases stackTyping with
  | cons valueTyping _ =>
    cases valueTyping
    cases programTyping with
    | cons dupTyping _ =>
      cases dupTyping with
      | dup many => cases many

/-! ### Mutant 3: an empty stack at any stack type

Read loosely, "pointwise against `Σ`" might let the empty stack stand at any
stack type, not only a row. Then `drop` on the empty stack would be typed
from `ρ · Int`, and progress would fail: the run is stuck, and not at a
primitive. So `spec_progress` is false for this mutant. -/

inductive LooseStackTyping (gamma : Gamma) (dictionary : Dictionary) :
    Stack → StackType → Prop where
  | empty (stackType : StackType) : LooseStackTyping gamma dictionary [] stackType
  | cons {value : Value} {tail : Stack} {rest : StackType} {type : ValueType}
      (valueType : ValueTyping gamma dictionary value type)
      (tailType : LooseStackTyping gamma dictionary tail rest) :
      LooseStackTyping gamma dictionary (value :: tail) (.snoc rest type)

def emptyDrop : Config := { stack := [], program := .cons .drop .empty }

theorem loose_breaks_progress (costs : CostTable) :
    (∃ stackType outputType,
        LooseStackTyping (standardGamma []) emptyDictionary emptyDrop.stack stackType ∧
          ProgramTyping (standardGamma []) emptyDictionary emptyDrop.program stackType outputType) ∧
      ¬ ((∃ next, HasSuccessor (standardGamma []) emptyDictionary costs emptyDrop next) ∨
        PrimitiveFault (standardGamma []) emptyDictionary costs emptyDrop) := by
  refine ⟨⟨.snoc ρ I, ρ, .empty _, .cons (.drop rfl) .empty⟩, ?_⟩
  rintro (⟨next, cost, stepped⟩ | ⟨name, specification, rest, program, _⟩)
  · simp [step, emptyDrop] at stepped
  · simp [emptyDrop] at program

/-! ## World values: `dec.kernel-world-values`

§2 and §4 had two forms of value, constants and quotation values, and no rule
for the value a `World`-yielding primitive leaves on the stack. The planted
case is that value typing: with only those two rules, preservation fails. -/

/-- §4's value typing before the erratum: a constant at `many` and a
quotation value at the usage of its captures (as `dec.kernel-quotation-usage`
reads it), with no World rule. Bodies are typed by the mechanised program
judgement; the refusal below does not depend on that, since no rule here has a
World value as its subject. -/
inductive OldValueTyping (gamma : Gamma) (dictionary : Dictionary) : Value → ValueType → Prop where
  | literal {literal : Literal} {base : BaseType}
      (h : gamma.literalType literal = some base) :
      OldValueTyping gamma dictionary (.literal literal) (.base base .many)
  | quotation {body : Program} {input output : StackType}
      (h : ProgramTyping gamma dictionary body input output) :
      OldValueTyping gamma dictionary (.quotation body (programUsage body))
        (.quotation input output (programUsage body))

inductive OldStackTyping (gamma : Gamma) (dictionary : Dictionary) : Stack → StackType → Prop where
  | empty (name : String) : OldStackTyping gamma dictionary [] (.row name)
  | cons {value : Value} {tail : Stack} {rest : StackType} {type : ValueType}
      (valueType : OldValueTyping gamma dictionary value type)
      (tailType : OldStackTyping gamma dictionary tail rest) :
      OldStackTyping gamma dictionary (value :: tail) (.snoc rest type)

def OldTypedConfig (gamma : Gamma) (dictionary : Dictionary) (config : Config) : Prop :=
  ∃ stackType outputType,
    OldStackTyping gamma dictionary config.stack stackType ∧
      ProgramTyping gamma dictionary config.program stackType outputType

/-- A registry with a primitive that yields a World from nothing. The
reference `Γ` had one, and has none since `dec.world-primitives`; §4 admits
one in any `Γ`, so the claim about the value rules is made at this one. -/
def yieldingGamma : Gamma :=
  { standardGamma [] with
    primitive := fun name =>
      if name = .named "makeWorld" then
        some { inputs := [], outputs := [W], run := fun _ => some [.world state] }
      else (standardGamma []).primitive name }

def makeWorldConfig : Config := { stack := [], program := .cons (.prim (.named "makeWorld")) .empty }

def madeWorldConfig : Config := { stack := [.world state], program := .empty }

theorem makeWorld_typing :
    ProgramTyping yieldingGamma emptyDictionary makeWorldConfig.program ρ (.snoc ρ W) :=
  .cons (.prim ⟨_, StackType.row, rfl, rfl, rfl⟩) .empty

theorem makeWorld_steps (costs : CostTable) :
    HasSuccessor yieldingGamma emptyDictionary costs makeWorldConfig madeWorldConfig :=
  ⟨_, rfl⟩

/-- With only the old two value rules preservation fails: `⟨· ∣ prim makeWorld⟩`
is typed and steps to `⟨world s ∣ ε⟩`, which is not. -/
theorem oldValueRules_break_preservation (costs : CostTable) :
    ∃ config next, OldTypedConfig yieldingGamma emptyDictionary config ∧
      HasSuccessor yieldingGamma emptyDictionary costs config next ∧
      ¬ OldTypedConfig yieldingGamma emptyDictionary next := by
  refine ⟨makeWorldConfig, madeWorldConfig, ⟨_, _, .empty "ρ", makeWorld_typing⟩,
    makeWorld_steps costs, ?_⟩
  rintro ⟨stackType, outputType, stackTyping, _⟩
  cases stackTyping with
  | cons valueTyping _ => cases valueTyping

/-- With the World rule the same successor is typed, at the output type the
program had: `ρ · World^linear`. -/
theorem madeWorld_typed :
    SpecTypedConfigAt yieldingGamma emptyDictionary madeWorldConfig (.snoc ρ W) :=
  ⟨_, .cons (valueTyping_iff.mpr rfl) (.empty "ρ"), .empty⟩

/-! ## Preservation keeps the output type

`preservation` alone would accept a semantics that steps `lit 1` to the stack
`[true]`: that configuration is well typed. `spec_preservation_output` refuses
it, since the program's output type is `ρ · Int`. -/

def litOne : Config := { stack := [], program := .cons (.lit (.int 1)) .empty }

def wrongResult : Config := { stack := [.literal (.bool true)], program := .empty }

theorem wrongResult_only_weakly_preserved :
    SpecTypedConfigAt (standardGamma []) emptyDictionary litOne (.snoc ρ I) ∧
      SpecTypedConfig (standardGamma []) emptyDictionary wrongResult ∧
      ¬ SpecTypedConfigAt (standardGamma []) emptyDictionary wrongResult (.snoc ρ I) := by
  refine ⟨⟨_, .empty "ρ", .cons (.lit rfl) .empty⟩,
    ⟨_, _, .cons (.literal (base := .bool) rfl) (.empty "ρ"), .empty⟩, ?_⟩
  rintro ⟨stackType, stackTyping, programTyping⟩
  cases programTyping
  cases stackTyping with
  | cons valueTyping _ =>
    obtain ⟨base, found, same⟩ := valueTyping_iff.mp valueTyping
    cases found
    cases same

/-- The output type is kept at a row other than `ρ` too: `callConfig` ends at
`α`, and so does its successor. -/
theorem callConfig_keeps_alpha (costs : CostTable) {next : Config}
    (successor : HasSuccessor (standardGamma []) emptyDictionary costs callConfig next) :
    SpecTypedConfigAt (standardGamma []) emptyDictionary next α :=
  spec_preservation_output (standardGamma []) emptyDictionary costs
    (fun _ _ found => by cases found) (standardGamma_primitivesWellFormed emptyDictionary).1
    ⟨callType, .cons (.quotation .empty) (.empty "α"), .cons .call .empty⟩ successor

/-- `compose` on an input that stores a usage its body does not have stores a
usage the composed body does not have either: here `⟦push (world s)⟧` stores
`many`. Such an input has no type (`staleQuotationValue_untyped`), so
`compose_stores_programUsage` needs its premises. -/
theorem compose_of_stale_input (costs : CostTable) :
    HasSuccessor (standardGamma []) emptyDictionary costs
        { stack := [.quotation .empty .many,
            .quotation (.cons (.push (.world state)) .empty) .many],
          program := .cons .compose .empty }
        { stack := [.quotation (.cons (.push (.world state)) .empty) .many], program := .empty } ∧
      programUsage (.cons (.push (.world state)) .empty) = .linear :=
  ⟨⟨_, rfl⟩, rfl⟩

/-! ## (QUOT) usage: `dec.kernel-quotation-usage`

`[push (world s)]` captures a World. The specification's (QUOT) before the
erratum gave every `[p]` the usage `many`; the mechanised (QUOT) gives it
`programUsage p`, here `linear`, which is §3's `quotationUsage(p, C(p))`
(`programUsage_eq_captures`). -/

def pushWorld : Program := .cons (.push (.world state)) .empty

def quotPushWorldDup : Program := .cons (.quotation pushWorld) (.cons .dup .empty)

theorem pushWorld_captures : Program.captures pushWorld = [.world state] := rfl

theorem pushWorld_usage : programUsage pushWorld = .linear := rfl

/-- The premise of (QUOT) holds for `[push (world s)]`, and `dup` types after
it at the usage `many` the rule as first written gave: so that rule types
`[push (world s)] dup`. -/
theorem quotPushWorldDup_typed_at_many :
    ProgramTyping (standardGamma []) emptyDictionary pushWorld ρ (.snoc ρ W) ∧
      ProgramTyping (standardGamma []) emptyDictionary (.cons .dup .empty)
        (.snoc ρ (.quotation ρ (.snoc ρ W) .many))
        (.snoc (.snoc ρ (.quotation ρ (.snoc ρ W) .many)) (.quotation ρ (.snoc ρ W) .many)) :=
  ⟨.cons (.push .world) .empty, .cons (.dup rfl) .empty⟩

/-- The mechanised (QUOT), which the erratum writes into the specification,
refuses it: `[push (world s)]` is `linear`, and `dup` needs `many`. -/
theorem quotPushWorldDup_untyped (dictionary : Dictionary) (input output : StackType) :
    ¬ ProgramTyping (standardGamma []) dictionary quotPushWorldDup input output := by
  intro typing
  cases typing with
  | cons quotTyping rest =>
    cases quotTyping with
    | quotation _ =>
      cases rest with
      | cons dupTyping _ =>
        cases dupTyping with
        | dup many => cases many

/-- Its run duplicates the World: two steps from the empty stack leave two
quotations, each holding `world s`. -/
theorem quotPushWorldDup_duplicates (costs : CostTable) :
    ∃ middle cost₁ cost₂,
      step (standardGamma []) emptyDictionary costs { stack := [], program := quotPushWorldDup } =
          .stepped middle cost₁ ∧
        step (standardGamma []) emptyDictionary costs middle =
          .stepped { stack := [.quotation pushWorld .linear, .quotation pushWorld .linear],
                     program := .empty } cost₂ :=
  ⟨_, _, _, rfl, rfl⟩

/-- Keeping `many` in (QUOT) would also break preservation: `S-QUOT` stores the
usage `linear`, and the successor `⟨⟦push (world s)⟧ ∣ dup⟩` has no typing. -/
theorem quotPushWorldDup_successor_untyped :
    ¬ TypedConfig (standardGamma []) emptyDictionary
      { stack := [.quotation pushWorld .linear], program := .cons .dup .empty } := by
  rintro ⟨stackType, outputType, stackTyping, programTyping⟩
  cases stackTyping with
  | cons valueTyping _ =>
    cases valueTyping
    cases programTyping with
    | cons dupTyping _ =>
      cases dupTyping with
      | dup many => cases many

/-- Value typing gives a quotation value only the usage it captures: a
`⟦push (world s)⟧` that stored `many` has no type. -/
theorem staleQuotationValue_untyped (dictionary : Dictionary) (type : ValueType) :
    ¬ ValueTyping (standardGamma []) dictionary (.quotation pushWorld .many) type := by
  intro typing
  generalize stored : Value.quotation pushWorld .many = value at typing
  cases typing with
  | literal _ => cases stored
  | world => cases stored
  | quotation _ =>
    simp only [Value.quotation.injEq] at stored
    obtain ⟨rfl, usageEq⟩ := stored
    rw [pushWorld_usage] at usageEq
    cases usageEq

/-- A quotation written in source captures nothing, so (QUOT) still gives it
`many`: `[1 prim +]`. -/
theorem addOne_usage :
    programUsage (.cons (.lit (.int 1)) (.cons (.prim (.int .add)) .empty)) = .many :=
  programUsage_of_captures_nil rfl

end SpecTypingTest

#print axioms SpecTypingTest.empty_not_at_alpha
#print axioms SpecTypingTest.callConfig_safe
#print axioms SpecTypingTest.renameBottom_breaks_bridge
#print axioms SpecTypingTest.usageless_breaks_bridge
#print axioms SpecTypingTest.loose_breaks_progress
#print axioms SpecTypingTest.oldValueRules_break_preservation
#print axioms SpecTypingTest.madeWorld_typed
#print axioms SpecTypingTest.wrongResult_only_weakly_preserved
#print axioms SpecTypingTest.callConfig_keeps_alpha
#print axioms SpecTypingTest.compose_of_stale_input
#print axioms SpecTypingTest.quotPushWorldDup_untyped
#print axioms SpecTypingTest.quotPushWorldDup_duplicates
#print axioms SpecTypingTest.quotPushWorldDup_successor_untyped
#print axioms SpecTypingTest.staleQuotationValue_untyped
#print axioms SpecTypingTest.addOne_usage
