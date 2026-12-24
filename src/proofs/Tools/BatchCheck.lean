import proofs.Tools.BatchHost

/-!
Runs of `batch.allocate` by the reference interpreter, with results worked out by
hand from SPEC.md. They check that the values `Batch.lean` states its theorems
over are the ones the program works on: a theorem about a badly written input
would hold and say nothing. The last guards are planted wrong expectations.
-/

namespace Firth.Proofs.Tools.BatchCheck
open Firth.Interpreter
open Firth.Exports.Tools.InventoryBatch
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
#guard outcome 5 false [] [] == some (allocated 5 [], 88) && batchCost 0 == 88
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
-- Orders with different IDs, each of them refused for want of stock, cost exactly the
-- bound, so no part of it can be lowered. Row 18's bound at 1 and 64 is 367 and 341,701.
private def short (n : Nat) : Option (Stack × Nat) :=
  outcome 1 true ((List.range n).map fun i => [UInt8.ofNat i]) (.replicate n 2)
#guard [1, 2, 3, 10, 64].map (fun n => (short n).map (·.2)) ==
  [some 196, some 355, some 528, some 2131, some 37555]
#guard [1, 2, 3, 10, 64].map batchCost == [196, 355, 528, 2131, 37555]
#guard 165 + 202 * 1 + 163 * (1 * 0 / 2) == 367 && 165 + 202 * 64 + 163 * (64 * 63 / 2) == 341701

-- A string goes in as its bytes, and an ID of any length and any characters is taken.
#guard BatchHost.utf8 "A-é" == [65, 45, 195, 169]
#guard (outcome 5 false [BatchHost.utf8 "", BatchHost.utf8 ""] [1, 1]).map (·.1) ==
  some (refused 3 [.node "Repeat" 0 [.int 0, .int 1]])

/-! `reason`, `policy` and `refusal` write a case by its number. These are the cases
`batch.firth` declares, with the names the reasons have in v1. `repeatValue` writes
its two fields by position, and both are numbers, so their names are checked too:
`first` is the earlier place. The fields of `Grant` and `Allocation` differ in type. -/
private def cases (type : String) : List String :=
  (types.filter (·.name == type)).flatMap fun type => type.cases.map (·.name)
private def fieldNames (type : String) : List (List String) :=
  (types.filter (·.name == type)).flatMap fun type => type.cases.map (·.fields.map (·.1))
#guard (cases "Reason").map some == [0, 1, 2, 3].map Inventory.Host.reasonName
#guard cases "Policy" == ["partial", "all-or-nothing"]
#guard cases "Refusal" ==
  ["available-out-of-range", "quantity-out-of-range", "too-many-orders", "repeated-id"]
#guard cases "Result(@Allocation,@Refusal)" == ["ok", "error"]
#guard fieldNames "Repeat" == [["first", "second"]]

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
/--
error: Expression
  fieldNames "Repeat" == [["second", "first"]]
did not evaluate to `true`
-/
#guard_msgs in
#guard fieldNames "Repeat" == [["second", "first"]]

end Firth.Proofs.Tools.BatchCheck
