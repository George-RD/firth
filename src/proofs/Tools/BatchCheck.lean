import proofs.Tools.Batch

/-!
Runs of `batch.allocate` by the reference interpreter, with results worked out by
hand from SPEC.md. They check that the values `Batch.lean` states its theorems
over are the ones the program works on: a theorem about a badly written input
would hold and say nothing. The last guards are planted wrong expectations.

Like the theorems, these are about the stand-in export (`BatchStandIn.lean`).
-/

namespace Firth.Proofs.Tools.BatchCheck
open Firth.Interpreter
open Firth.Proofs.Tools.BatchStandIn
open Firth.Proofs.Tools.BatchSpec
open Firth.Proofs.Tools.Batch

/-- What `batch.allocate` leaves, with its cost. -/
def outcome (available : Int) (wholeOnly : Bool) (ids : List Bytes) (quantities : List Int) :
    Option (Stack × Nat) :=
  match run gamma dictionary defaultCosts 1000000
      { stack := allocateContract.input ⟨available, wholeOnly, ids, quantities⟩,
        program := «batch.allocate».body } with
  | .terminal final _ cost => some (final.stack, cost)
  | _ => none

private def a : Bytes := [65]
private def b : Bytes := [66]

/-- An allocated batch, written out as the program's own values. -/
private def allocated (left : Int) (grants : List (Int × Nat)) : Stack :=
  [.literal (.node "Result(@Allocation,@Refusal)" 0 [.node "Allocation" 0 [.int left,
    .seq (.named "Grant") (grants.map fun (amount, reason) =>
      .node "Grant" 0 [.int amount, .node "Reason" reason []])]])]

private def refused (case : Nat) (fields : List Literal) : Stack :=
  [.literal (.node "Result(@Allocation,@Refusal)" 1 [.node "Refusal" case fields])]

-- On an empty batch the cost is exactly the bound, so its constant cannot be lowered.
#guard outcome 5 false [] [] == some (allocated 5 [], 108) && batchCost 0 == 108
-- `bolt 5`, `A bolt 7` and `B bolt 3`: reasons 0 fulfilled, 1 partial, 2 out-of-stock,
-- 3 insufficient-stock.
#guard (outcome 5 false [a, b] [7, 3]).map (·.1) == some (allocated 0 [(5, 1), (0, 2)])
#guard (outcome 5 true [a, b] [7, 3]).map (·.1) == some (allocated 2 [(0, 3), (3, 0)])
#guard (outcome (-1) false [a] [1]).map (·.1) == some (refused 0 [])
#guard (outcome 5 false [a, a, b] [1, 1, 0]).map (·.1) == some (refused 1 [.int 2])
#guard (outcome 5 false (.replicate 65 a) (.replicate 65 1)).map (·.1) ==
  some (refused 2 [.int 64])
#guard (outcome 5 false [b, a, a, a] [1, 1, 1, 1]).map (·.1) ==
  some (refused 3 [.node "Repeat" 0 [.int 1, .int 2]])
-- 64 orders with 64 different IDs, all of them refused for want of stock.
#guard (outcome 1 true ((List.range 64).map fun i => [UInt8.ofNat i]) (.replicate 64 2)).any
  fun r => r.2 ≤ batchCost 64 && batchCost 64 ≤ r.2 + 40

/--
error: Expression
  Option.map (fun x => x.fst) (outcome 5 false [a, b] [7, 3]) == some (allocated 0 [(5, 0), (0, 2)])
did not evaluate to `true`
-/
#guard_msgs in
#guard (outcome 5 false [a, b] [7, 3]).map (·.1) == some (allocated 0 [(5, 0), (0, 2)])
/--
error: Expression
  Option.map (fun x => x.fst) (outcome 5 false [b, a, a, a] [1, 1, 1, 1]) ==
    some (refused 3 [Literal.node "Repeat" 0 [Literal.int 2, Literal.int 1]])
did not evaluate to `true`
-/
#guard_msgs in
#guard (outcome 5 false [b, a, a, a] [1, 1, 1, 1]).map (·.1) ==
  some (refused 3 [.node "Repeat" 0 [.int 2, .int 1]])

end Firth.Proofs.Tools.BatchCheck
