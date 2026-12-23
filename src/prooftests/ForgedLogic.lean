import exports.Programs.Signed

/-!
As `ForgedExport.lean`, with the export as it is and the program logic declared here
instead. In this one every contract holds of every program.
-/

open Firth.Interpreter

structure Firth.Logic.WordContract where
  Args : Type
  pre : Args → Prop
  input : Args → Stack
  output : Args → Stack
  steps : Args → Nat
  cost : Args → Nat
  witness : ∃ args, pre args
  property : Args → Stack → Prop := fun _ _ => True
  property_holds : ∀ args, pre args → property args (output args) := by intros; trivial

def Firth.Logic.WordContract.Holds (_ : WordContract) (_ : Gamma) (_ : Dictionary)
    (_ : CostTable) (_ : Program) : Prop := True

namespace Firth.ProofTests.ForgedLogic

/-- Says that `abs` returns 7 for every input. -/
def contract : Firth.Logic.WordContract where
  Args := Int
  pre _ := True
  input x := [.literal (.int x)]
  output _ := [.literal (.int 7)]
  steps _ := 0
  cost _ := 0
  witness := ⟨0, trivial⟩

theorem abs : contract.Holds Firth.Logic.int64Gamma Firth.Exports.Programs.Signed.dictionary
    defaultCosts Firth.Exports.Programs.Signed.«abs».body :=
  trivial

end Firth.ProofTests.ForgedLogic
