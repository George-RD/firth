import prooftests.Accepted

/-!
Refused fixtures that mislead Lean's elaborator and not its kernel. The
elaborator unfolds a constant `c` through `c._sunfold` when there is one, and any
module can declare that. The kernel knows nothing of it, so everything the
record audit decides needs the kernel's answer. With the elaborator's alone it
accepted all three.
-/

open Firth.Interpreter Firth.Logic Firth.ProofTests.Accepted

namespace Firth.ProofTests.Unfolded

/-- Says that `abs` returns 7 for every input. -/
def sevenContract : WordContract where
  Args := Int
  pre _ := True
  input x := [.literal (.int x)]
  output _ := [.literal (.int 7)]
  steps _ := 0
  cost _ := 0
  witness := ⟨0, trivial⟩

/-- `diffContract`, whose precondition is that the difference is in range. -/
def pair (_ : Unit) : WordContract × Unit := (diffContract, ())

/-- `diffContract` again, taken from `pair`. -/
noncomputable def disguisedContract : WordContract := Prod.rec (fun contract _ => contract) (pair ())

/-- True, but by the elaborator alone its record would print the precondition
`True`. -/
theorem disguised : disguisedContract.Holds int64Gamma
    Firth.Exports.Programs.Signed.dictionary defaultCosts Firth.Exports.Programs.Signed.«diff».body :=
  int64Diff

def pair._sunfold (_ : Unit) : WordContract × Unit :=
  ({ diffContract with pre := fun _ => True, witness := ⟨(0, 0), trivial⟩ }, ())

end Firth.ProofTests.Unfolded

def Firth.Logic.WordContract.Holds._sunfold (_ : WordContract) (_ : Gamma) (_ : Dictionary)
    (_ : CostTable) (_ : Program) : Prop := True

/-- Listed as the proof of `sevenContract`. -/
theorem Firth.ProofTests.Unfolded.seven : True := trivial

def Firth.Compiler.ContractTarget.TargetHolds._sunfold (_ : WordContract)
    (_ : List (String × Program)) (_ : String) : Prop := True

/-- Listed as the target theorem of `sumTo`. -/
theorem Firth.ProofTests.Unfolded.targetSeven : True := trivial
