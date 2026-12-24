import compiler.Firth.ContractTarget
import proofs.Tools.Inventory.Meaning

/-!
# The contract of `main` of `inventory`

For every world whose arguments, standard input and files fit an `Int` in length, `main`
leaves what `ReportSpec.Printed` allows. The target theorem carries that to the compiled
image, unless the run goes past 256 call frames, or copies, discards or quotes the `World`.
-/

namespace Firth.Proofs.Tools.Inventory
open Firth.Interpreter Firth.Logic
open Firth.Compiler.ContractTarget Firth.Proofs.Tools.ReportSpec
open Firth.Exports.Tools.Inventory

/-! ## The contract -/

/-- The contract of `main`. Its one premise is `Fits`: the lengths of the arguments, of
standard input and of the named files are below 2^63. The output and the bounds are those
of `mainOf` and `mainBound`, and the property is `Printed`, which says what they mean
without the program. -/
def mainContract : WordContract where
  Args := World.State
  pre world := Fits world
  input world := [.world world]
  output world := [int (mainOf world).1, .world (mainOf world).2]
  steps world := mainBound Batch.batchSteps world
  cost world := mainBound Batch.batchCost world
  witness := ⟨⟨[], [], [], ⟨[]⟩, ⟨[]⟩⟩, by decide, by decide, fun _ h => by cases h⟩
  property world left := Printed world left
  property_holds _ _ := mainOf_printed _

theorem main_contract : mainContract.Holds gamma dictionary defaultCosts «main».body :=
  fun _ below h => main_body h.1 h.2.1 h.2.2 below

/-! ## On the target -/

set_option maxHeartbeats 4000000 in
theorem dictionary_bodies :
    ∀ p ∈ exportPrograms words, ∃ e, dictionary p.1 = some e ∧ e.body = p.2 := by
  intro p hp
  obtain ⟨⟨name, body, _⟩, hw, rfl⟩ := List.mem_map.mp hp
  simp only [words, List.mem_cons, List.not_mem_nil, or_false] at hw
  repeat (rcases hw with hw | hw; · cases hw; exact ⟨_, rfl, rfl⟩)
  cases hw; exact ⟨_, rfl, rfl⟩

theorem main_target : TargetHolds mainContract (exportPrograms words) "main" types :=
  targetHolds_of_holds main_contract dictionary_bodies (by simp [exportPrograms, words])

end Firth.Proofs.Tools.Inventory
