import Firth.KernelSafety
import exports.Programs.Factorial

/-!
The kernel type checker applied to an exported dictionary, by the Lean kernel
and not by compiled code: `5 fact` is proved to run safely under the
dictionary that `src/exports/` holds. Its entries have the placeholder type
`ρ -- ρ`, so it is not well typed itself. `fact_bodies` carries the result
from the dictionary with the declared types, written here by hand.
-/

namespace Firth.ProofTests.KernelSafety
open Firth.Interpreter
open Firth.Exports.Programs.Factorial

abbrev ρ : StackType := .row "ρ"
abbrev I : ValueType := .base .int .many

/-- The words of `examples/programs/factorial.firth` at the types it declares. -/
def declared : Entries := [
  ("fact", { type := { rowVariables := ["ρ"], input := .snoc ρ I, output := .snoc ρ I }, body := «fact».body }),
  ("fact-acc", { type := { rowVariables := ["ρ"], input := .snoc (.snoc ρ I) I, output := .snoc ρ I },
                 body := «fact-acc».body })]

/-- For `fact-acc`: the inputs of its two branches and of `[ prim * ]`. -/
def choices : String → Choices
  | "fact-acc" => [.snoc (.snoc ρ I) I, .snoc (.snoc ρ I) I, .snoc (.snoc ρ I) I]
  | _ => []

theorem fact_checked : checkDictionary (standardGamma types) choices declared = .ok () := rfl

theorem fact_wellTyped : DictionaryWellTyped (standardGamma types) declared.dictionary :=
  checkDictionary_sound fact_checked

theorem fact_bodies : dictionary.bodies = declared.dictionary.bodies := by
  funext name
  by_cases first : name = "fact"
  · subst first; rfl
  · by_cases second : name = "fact-acc"
    · subst second; rfl
    · simp [Dictionary.bodies, dictionary, Entries.dictionary, declared, List.lookup,
        beq_eq_false_iff_ne.mpr first, beq_eq_false_iff_ne.mpr second]

def start (value : Literal) : Config := { stack := [.literal value], program := .cons (.word "fact") .empty }

theorem fact_start : checkStart (standardGamma types) declared.dictionary (start (.int 5)) [] = .ok (.snoc ρ I) := rfl

/-- `5 fact` under the exported dictionary, at any fuel and any costs: it ends
with an Int, or is still typed when the fuel is spent, or stops at a fault of a
primitive declared partial, which `prim *` past 64 bits is. -/
theorem fact_safe (costs : CostTable) (fuel : Nat) :
    SafeEnd (standardGamma types) declared.dictionary costs (.snoc ρ I)
      (run (standardGamma types) dictionary costs fuel (start (.int 5))) :=
  checked_run_safe costs fact_checked fact_start fact_bodies fuel

/-- Planted: `true fact` is refused. -/
theorem fact_wrong_start :
    ¬ ∃ output, checkStart (standardGamma types) declared.dictionary (start (.bool true)) [] = .ok output := by
  rintro ⟨output, accepted⟩
  cases accepted

/-- Planted: `fact` declared to give a Bool is refused, whatever the choices. -/
theorem fact_wrong_type (choices : String → Choices) :
    checkDictionary (standardGamma types) choices
      [("fact", { type := { rowVariables := ["ρ"], input := .snoc ρ I, output := .snoc ρ (.base .bool .many) },
                  body := «fact».body }),
       ("fact-acc", ((declared.lookup "fact-acc").getD ⟨⟨[], ρ, ρ⟩, .empty⟩))] ≠ .ok () := by
  intro accepted
  cases accepted

#print axioms fact_safe
#print axioms fact_wrong_type

end Firth.ProofTests.KernelSafety
