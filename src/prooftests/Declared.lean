import Firth.ProgramLogic
import compiler.Firth.ContractTarget
import exports.Fixtures.Pairs

/-!
Theorems about a program that declares a type, `src/prooftests/pairs.firth`, for
the proof-record audit: the first section it must accept, the second refuse.
`Refused.lean` has more to refuse, which need another export.
`tools/loop/update_proof_records.py` also exchanges the two fields of `Item` in
the source, exports it again and rebuilds this module. Every body and every
proof here stays as it was, and the records must be withdrawn.
-/

namespace Firth.ProofTests.Declared
open Firth.Interpreter Firth.Logic Firth.ReferenceRun
open Firth.Compiler.ContractTarget
open Firth.Exports.Fixtures.Pairs

/-! ## Accepted -/

/-- `item` makes an `Item` of a price and a count, given in this order. -/
def itemContract : WordContract where
  Args := Int × Int
  pre _ := True
  input args := [.literal (.int args.2), .literal (.int args.1)]
  output args := [.literal (.node "Item" 0 [.int args.1, .int args.2])]
  steps _ := 1
  cost _ := 1
  witness := ⟨(0, 0), trivial⟩
  property args output := ∃ rest, output = [.literal (.node "Item" 0 (.int args.1 :: rest))]
  property_holds _ _ := ⟨_, rfl⟩

/-- `item` runs under any declarations that give `Item` two integers. -/
theorem item_runs {decls : Decls} (fields : decls.fields? "Item" 0 = some [.int, .int])
    (dictionary : Dictionary) :
    itemContract.Holds (standardGamma decls) dictionary defaultCosts «item».body :=
  fun args tail _ => (runs_data (arguments := [.int args.2, .int args.1])
    (results := [.node "Item" 0 [.int args.1, .int args.2]]) tail
    (by simp only [dataPrim, nodePrim, fields, Option.bind_some]; rfl) rfl).within

theorem item_contract : itemContract.Holds gamma dictionary defaultCosts «item».body :=
  item_runs «Item».fields_0 _

/-- `first` at integers. -/
def firstContract : WordContract where
  Args := Int × Int
  pre _ := True
  input args := [.literal (.int args.2), .literal (.int args.1)]
  output args := [.literal (.int args.1)]
  steps _ := 1
  cost _ := 1
  witness := ⟨(0, 0), trivial⟩

theorem first_contract : firstContract.Holds gamma dictionary defaultCosts «first[Int]».body :=
  fun args tail _ => (runs_drop (.literal (.int args.2)) (.literal (.int args.1) :: tail)).within

theorem dictionary_bodies :
    ∀ p ∈ exportPrograms words, ∃ e, dictionary p.1 = some e ∧ e.body = p.2 := by
  intro p hp
  simp only [exportPrograms, words, List.map_cons, List.map_nil, List.mem_cons,
    List.not_mem_nil, or_false] at hp
  rcases hp with rfl | rfl | rfl <;> exact ⟨_, rfl, rfl⟩

theorem item_target : TargetHolds itemContract (exportPrograms words) "item" types :=
  targetHolds_of_holds item_contract dictionary_bodies (by simp [exportPrograms, words])

/-! ## Refused -/

/-- The declaration of `Item` with its two fields exchanged, and the registry it
gives. `item`'s contract holds under it too, since only the names differ, but it
would then be about a count and a price. -/
def exchangedGamma : Gamma :=
  standardGamma [{ name := "Item", cases := [
    { name := "pack", fields := [("count", .int), ("price", .int)] }] }]

theorem exchangedFields : itemContract.Holds exchangedGamma dictionary defaultCosts «item».body :=
  item_runs rfl _

/-- A target theorem over no declarations. It is true and says nothing: no image
publishes `item`, which does not lower without the declaration of `Item`. -/
theorem targetWithoutTypes : TargetHolds itemContract (exportPrograms words) "item" := by
  intro M image _ publishes
  obtain ⟨_, _, _, _, lowers⟩ := publishes ("item", «item».body) (by simp [exportPrograms, words])
  cases lowers

end Firth.ProofTests.Declared
