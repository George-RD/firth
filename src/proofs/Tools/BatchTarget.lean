import compiler.Firth.ContractTarget
import proofs.Tools.BatchHost

/-!
The contracts of `batch.allocate` on the target semantics: every image that
publishes the words of `batch.firth` as the compiler lowers them, and carries
its declarations, does what they say, unless it goes past the
VM's 256 call frames. `ContractTarget.lean` says what that covers. No value of
the contracts is a `World`. The Rust VM is tested against the target semantics,
not proved against it.
-/

namespace Firth.Proofs.Tools.BatchTarget
open Firth.Exports.Tools.InventoryBatch
open Firth.Compiler Firth.Compiler.ContractTarget

theorem dictionary_bodies :
    ∀ p ∈ exportPrograms words, ∃ e, dictionary p.1 = some e ∧ e.body = p.2 := by
  intro p hp
  simp only [exportPrograms, words, List.map_cons, List.map_nil, List.mem_cons,
    List.not_mem_nil, or_false] at hp
  rcases hp with rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl |
    rfl | rfl <;> exact ⟨_, rfl, rfl⟩

theorem allocate_member :
    ("batch.allocate", «batch.allocate».body) ∈ exportPrograms words := by
  simp [exportPrograms, words]

theorem allocate_target :
    TargetHolds Batch.allocateContract (exportPrograms words) "batch.allocate" types :=
  targetHolds_of_holds Batch.allocate_contract dictionary_bodies allocate_member

theorem allocate_strings_target :
    TargetHolds BatchHost.allocateStringsContract (exportPrograms words) "batch.allocate" types :=
  targetHolds_of_holds BatchHost.allocate_strings_contract dictionary_bodies allocate_member

/-! The theorem is about images that exist: every word lowers with the
declarations of the program, and without them one does not. -/

private def lowers (types : Firth.Interpreter.Decls) : Bool :=
  match Lowering.nameMapOf (words.map (·.1)) with
  | .error _ => false
  | .ok names => words.all fun (name, body, _) =>
      (Lowering.lowerProgram { word := name, words := names, decls := types } body).toBool

#guard lowers types
/--
error: Expression
  lowers []
did not evaluate to `true`
-/
#guard_msgs in
#guard lowers []

end Firth.Proofs.Tools.BatchTarget
