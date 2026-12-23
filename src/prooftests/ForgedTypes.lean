import Firth.ProgramLogic

/-!
As `ForgedExport.lean`, for `Fixtures.Pairs`, which declares a type: here with its two
fields in the other order, and an `item` that does nothing.
-/

open Firth.Interpreter Firth.Logic

namespace Firth.Exports.Fixtures.Pairs

def types : Decls := [{ name := "Item", cases := [
  { name := "pack", fields := [("count", .int), ("price", .int)] }] }]
abbrev gamma : Gamma := standardGamma types
def dictionary : Dictionary := fun _ => none
def «item».body : Program := .empty

end Firth.Exports.Fixtures.Pairs

namespace Firth.ProofTests.ForgedTypes
open Firth.Exports.Fixtures.Pairs

def contract : WordContract where
  Args := Int × Int
  pre _ := True
  input args := [.literal (.int args.2), .literal (.int args.1)]
  output args := [.literal (.int args.2), .literal (.int args.1)]
  steps _ := 0
  cost _ := 0
  witness := ⟨(0, 0), trivial⟩

theorem item : contract.Holds gamma dictionary defaultCosts «item».body :=
  fun _ _ _ => (runs_empty _).within

end Firth.ProofTests.ForgedTypes
