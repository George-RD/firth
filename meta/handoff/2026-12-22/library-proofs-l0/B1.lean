import L0Batch
import Firth.DataLogic
namespace L0
open Firth.Interpreter Firth.Logic L0Batch
def reason (code : Nat) : Literal := .node "Reason" code []
def policy (whole : Bool) : Literal := .node "Policy" (if whole then 1 else 0) []
def code (whole : Bool) (left want : Int) : Nat :=
  if left = 0 then 2 else if want ≤ left then 0 else if whole then 3 else 1
def amount (whole : Bool) (left want : Int) : Int :=
  if left = 0 then 0 else if want ≤ left then want else if whole then 0 else left
def grant (whole : Bool) (left want : Int) : Literal :=
  .node "Grant" 0 [.int (amount whole left want), reason (code whole left want)]


theorem grant_rule (whole : Bool) (left want : Int) (st : Stack) :
    RunsWithin gamma dictionary defaultCosts «batch.grant».body
      (.literal (policy whole) :: .literal (.int want) :: .literal (.int left) :: st)
      (.literal (grant whole left want) :: st) 27 27 := by
  cases whole <;> data_chain
  all_goals simp_all [grant, amount, code, reason]
  all_goals omega
end L0
