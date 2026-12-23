import Firth.ProgramLogic

/-!
A module that declares names of the `Programs.Fib` export itself, since it does not
import the export. The theorem has the name and shape of one about `fib`, and says
that `fib` returns its input at no cost. The audit once recorded it as such, under
the digests of the real `fib`. It must refuse the module.
-/

open Firth.Interpreter Firth.Logic

def Firth.Exports.Programs.Fib.dictionary : Dictionary := fun _ => none
def Firth.Exports.Programs.Fib.«fib».body : Program := .empty

namespace Firth.ProofTests.ForgedExport

def contract : WordContract where
  Args := Int
  pre _ := True
  input n := [.literal (.int n)]
  output n := [.literal (.int n)]
  steps _ := 0
  cost _ := 0
  witness := ⟨0, trivial⟩

theorem fib : contract.Holds int64Gamma Firth.Exports.Programs.Fib.dictionary defaultCosts
    Firth.Exports.Programs.Fib.«fib».body :=
  fun _ _ _ => (runs_empty _).within

end Firth.ProofTests.ForgedExport
