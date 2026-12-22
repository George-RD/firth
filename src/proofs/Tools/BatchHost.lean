import proofs.Inventory.Host
import proofs.Tools.BatchSpec

/-!
# The new batch and v1's `hostSpec` agree on ID strings

SPEC.md, "The v1 contract, kept": the allocation word must return "what
`hostSpec` in `src/proofs/Inventory/Host.lean` states on ID strings". A program
gets the bytes of an ID, in UTF-8, and `hostSpec` is about the string. This file
depends on no program of `examples/tools`.
-/

namespace Firth.Proofs.Tools.BatchHost
open Firth.Proofs.Inventory
open Firth.Proofs.Tools.BatchSpec

/-- The bytes of an ID string. -/
def utf8 (id : String) : Bytes := id.toByteArray.data.toList

theorem utf8_inj {s t : String} (h : utf8 s = utf8 t) : s = t := by
  apply String.toByteArray_inj.mp
  have := Array.toList_inj.mp h
  cases hs : s.toByteArray; cases ht : t.toByteArray
  simp_all

/-- Two orders have the same ID string exactly when they have the same bytes. -/
theorem hasDuplicate_utf8 {ids : List String} :
    BatchSpec.HasDuplicate (ids.map utf8) ↔ Host.HasDuplicate ids := by
  unfold BatchSpec.HasDuplicate Host.HasDuplicate
  have same : ∀ i j : Nat, (ids.map utf8)[i]? = (ids.map utf8)[j]? ↔ ids[i]? = ids[j]? := by
    intro i j
    simp only [List.getElem?_map]
    exact ⟨fun h => Option.map_injective (fun _ _ => utf8_inj) h, fun h => by rw [h]⟩
  simp only [List.length_map, same]

/-- **What `hostSpec` states.** No string is ruled out, where v1 needed `ValidId`. -/
theorem view_batch_hostSpec (available : Int) (wholeOnly : Bool) (ids : List String)
    (quantities : List Int) :
    view (batch available wholeOnly (ids.map utf8) quantities) =
      Host.hostSpec available wholeOnly ids quantities := by
  rw [view_batch, Host.hostSpec]
  by_cases hd : Host.HasDuplicate ids
  · simp only [if_pos (hasDuplicate_utf8.mpr hd), if_pos hd]
  · simp only [if_neg (fun h => hd (hasDuplicate_utf8.mp h)), if_neg hd]

/-- **Code 2 means a repeated ID**: in a batch that is in range, the code is 2
exactly when two orders have the same ID string. -/
theorem code_two_iff {available : Int} {wholeOnly : Bool} {ids : List String}
    {quantities : List Int} (hRange : Spec.InRange available quantities) :
    (view (batch available wholeOnly (ids.map utf8) quantities)).1 = 2 ↔ Host.HasDuplicate ids := by
  rw [view_batch, if_pos hRange, ← hasDuplicate_utf8]
  split <;> simp_all

end Firth.Proofs.Tools.BatchHost
