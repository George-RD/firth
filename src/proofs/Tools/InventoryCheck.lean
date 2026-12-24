import proofs.Tools.Inventory.Contract

/-!
Checks beside the proof about `main` of `inventory`. The exported program runs on small
worlds, with the output written by hand from SPEC.md, and `Printed` refuses outputs that are
nearly right, among them that of a program with a planted fault.
-/

namespace Firth.Proofs.Tools.InventoryCheck
open Firth.Interpreter Firth.Logic
open Firth.Exports.Tools.Inventory
open Firth.Proofs.Tools.Inventory Firth.Proofs.Tools.ReportSpec

private def bytes (s : String) : List UInt8 := s.toUTF8.toList

/-- A world with a policy, a stock file and orders. -/
private def world (policy stock orders : String) : World.State where
  args := [bytes policy, bytes "stock"]
  files := [(bytes "stock", ⟨some (bytes stock), true⟩)]
  stdin := bytes orders
  stdout := ⟨[]⟩
  stderr := ⟨[]⟩

/-- The status and the two outputs that `main` leaves, with its steps and its cost. -/
private def run (dictionary : Dictionary) (world : World.State) :
    Option ((Int × List UInt8 × List UInt8) × Nat × Nat) :=
  match Firth.Interpreter.run gamma dictionary defaultCosts 1000000
      { stack := [.world world], program := «main».body } with
  | .terminal ⟨[.literal (.int status), .world after], _⟩ steps cost =>
    some ((status, after.stdout.bytes, after.stderr.bytes), steps, cost)
  | _ => none

private def prints (dictionary : Dictionary) (world : World.State) (status : Int)
    (out err : String) : Bool :=
  (run dictionary world).any (·.1 == (status, bytes out, bytes err))

/-! ## Runs -/

/-- Two products whose orders lie between each other, and one with no order. -/
private def mixed : World.State :=
  world "partial" "bolt 5\nnut 3\nnail 0\n" "A bolt 4\nA nut 3\nB bolt 4\nC nut 1\n"
private def mixedOut : String :=
  "order A bolt 4 fulfilled\norder A nut 3 fulfilled\norder B bolt 1 partial\n" ++
  "order C nut 0 out-of-stock\nremaining bolt 0\nremaining nut 0\nremaining nail 0\n"
#guard prints dictionary mixed 0 mixedOut ""

private def whole : World.State := world "all-or-nothing" "bolt 1\n" "A bolt 2\nB bolt 1"
private def wholeOut : String :=
  "order A bolt 0 insufficient-stock\norder B bolt 1 fulfilled\nremaining bolt 0\n"
#guard prints dictionary whole 0 wholeOut ""

private def unknown : World.State := world "partial" "bolt 1\n" "A nut 1\n"
#guard prints dictionary unknown 1 ""
  "inventory: invalid-input: orders line 1: product not in stock file\n"

-- The proved bounds are above what these runs take, and loose.
#guard [mixed, whole, unknown].all fun w => (run dictionary w).any fun (_, steps, cost) =>
  steps ≤ mainBound Batch.batchSteps w ∧ cost ≤ mainBound Batch.batchCost w

/-! ## What `Printed` refuses -/

/-- The world after a run that printed `out`. -/
private def after (world : World.State) (out : String) : World.State :=
  { world with stdin := [], stdout := .ofBytes (bytes out) }

example : Printed mixed [int 0, .world (after mixed mixedOut)] := by
  have h := mainOf_printed mixed
  rw [show mainOf mixed = (0, after mixed mixedOut) by decide +kernel] at h
  exact h

private theorem refuses {before after : World.State} {status : Int}
    (h : ¬((status = 0 ↔ (mainOf before).1 = 0) ∧ after.stdout = (mainOf before).2.stdout)) :
    ¬ Printed before [int status, .world after] :=
  fun printed => h (printed_unique printed (mainOf_printed before))

/-- The grants of the two orders for `bolt` exchanged, which leaves every total as it was. -/
private def exchanged : String :=
  "order A bolt 1 partial\norder A nut 3 fulfilled\norder B bolt 4 fulfilled\n" ++
  "order C nut 0 out-of-stock\nremaining bolt 0\nremaining nut 0\nremaining nail 0\n"
example : ¬ Printed mixed [int 0, .world (after mixed exchanged)] :=
  refuses (by decide +kernel)
-- Nothing printed, under status 0; and a refusal of an input that has an output.
example : ¬ Printed mixed [int 0, .world (after mixed "")] := refuses (by decide +kernel)
example : ¬ Printed mixed [int 1, .world mixed] := refuses (by decide +kernel)
-- An output for an input that has none.
example : ¬ Printed unknown [int 0, .world (after unknown "remaining bolt 1\n")] :=
  refuses (by decide +kernel)

/-- The IDs of two orders exchanged, each line keeping its quantity and reason. -/
private def otherIds : String :=
  "order B bolt 4 fulfilled\norder A nut 3 fulfilled\norder A bolt 1 partial\n" ++
  "order C nut 0 out-of-stock\nremaining bolt 0\nremaining nut 0\nremaining nail 0\n"
example : ¬ Printed mixed [int 0, .world (after mixed otherIds)] := refuses (by decide +kernel)

/-- What `Printed` says of the parts of the world other than the output. -/
private theorem parts {before after : World.State} {status : Int}
    (h : Printed before [int status, .world after]) :
    after.files = before.files ∧
      (status = 0 → after.stdin = [] ∧ after.stderr = before.stderr) ∧
      (status ≠ 0 → after.stdout = before.stdout) := by
  obtain ⟨_, _, same, files, ok, refused⟩ := h
  cases same
  exact ⟨files, fun h => ⟨(ok h).1, (ok h).2.1⟩, fun h => (refused h).1⟩

-- The right output, but with a file changed, text on standard error, or input left.
example : ¬ Printed mixed [int 0, .world { after mixed mixedOut with files := [] }] :=
  fun h => absurd (parts h).1 (by decide +kernel)
example : ¬ Printed mixed [int 0, .world { after mixed mixedOut with
    stderr := .ofBytes (bytes "warning\n") }] :=
  fun h => absurd ((parts h).2.1 rfl).2 (by decide +kernel)
example : ¬ Printed mixed [int 0, .world { after mixed mixedOut with stdin := [65] }] :=
  fun h => absurd ((parts h).2.1 rfl).1 (by decide +kernel)
-- A right refusal that has printed something.
example : ¬ Printed unknown [int 1, .world (after unknown "remaining bolt 1\n")] :=
  fun h => absurd ((parts h).2.2 (by decide)) (by decide +kernel)

/-! ## A planted fault -/

/-- `drop Policy.partial Option.some` -/
private def anyPartial : Program :=
  .cons .drop <| .cons (.prim (.node .make "Policy" 0)) <|
  .cons (.prim (.node .make "Option(@Policy)" 0)) .empty

/-- A `policy-named` that takes every word for `partial`. -/
private def alwaysPartial : Dictionary := fun name =>
  (dictionary name).map fun entry =>
    if name = "policy-named" then { entry with body := anyPartial } else entry

private def faulty : String :=
  "order A bolt 1 partial\norder B bolt 0 out-of-stock\nremaining bolt 0\n"
#guard prints alwaysPartial mixed 0 mixedOut ""
#guard prints alwaysPartial whole 0 faulty ""
example : ¬ Printed whole [int 0, .world (after whole faulty)] := refuses (by decide +kernel)

end Firth.Proofs.Tools.InventoryCheck
