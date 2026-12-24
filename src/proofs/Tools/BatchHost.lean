import proofs.Inventory.Host
import proofs.Tools.Batch

/-!
# `batch.allocate` returns what v1's `hostSpec` states on ID strings

SPEC.md, "The v1 contract, kept": the allocation word must return "what
`hostSpec` in `src/proofs/Inventory/Host.lean` states on ID strings". A program
gets the bytes of an ID, in UTF-8, and `hostSpec` is about the string.

`hostSpec` gives a code, the stock left, the amounts and the reason codes.
`BatchSpec.view` says which tuple each answer of a batch stands for, and
`Batch.resultValue` which `Result` of the program: `Result.error` with any refusal
for the range is code 1, `Result.error` with `repeated-id` is code 2, each with
`0, [], []`, and `Result.ok` with an `Allocation` is code 0 with its stock, its
quantities and the codes of its reasons.
-/

namespace Firth.Proofs.Tools.BatchHost
open Firth.Interpreter Firth.Logic
open Firth.Exports.Tools.InventoryBatch
open Firth.Proofs.Inventory
open Firth.Proofs.Tools.BatchSpec
open Firth.Proofs.Tools.Batch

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

/-- What `batch.allocate` is given, with ID strings: the stock, the policy (`true`
for `all-or-nothing`), the order IDs and the quantities. -/
structure StringArgs where
  available : Int
  wholeOnly : Bool
  ids : List String
  quantities : List Int

/-- `batch.allocate`'s contract on ID strings, which carries v1's
`allocateBatchHostContract` over. Its precondition is v1's without `ValidId`. The
property is that the answer is `hostSpec`'s; that code 2 is a repeated ID string in a
batch that is in range; and that an allocated batch has a grant for each ID, in
order, as `Granted` says. The last line is row 18 of SPEC.md's table. -/
def allocateStringsContract : WordContract where
  Args := StringArgs
  pre a := a.ids.length = a.quantities.length ∧ a.quantities.length < 2 ^ 63
  input a := [quantitiesValue a.quantities, idsValue (a.ids.map utf8),
    .literal (policy a.wholeOnly), int a.available]
  output a := [.literal (resultValue (batch a.available a.wholeOnly (a.ids.map utf8)
    a.quantities))]
  steps a := batchSteps a.quantities.length
  cost a := batchCost a.quantities.length
  witness := ⟨⟨0, false, [], []⟩, rfl, by decide⟩
  property a left := ∃ result, left = [.literal (resultValue result)] ∧
    view result = Host.hostSpec a.available a.wholeOnly a.ids a.quantities ∧
    ((view result).1 = 2 ↔
      Spec.InRange a.available a.quantities ∧ Host.HasDuplicate a.ids) ∧
    (∀ stock amounts reasons, result = .ok (stock, amounts, reasons) →
      Granted a.available a.wholeOnly a.ids.length a.quantities stock amounts reasons) ∧
    let n := a.quantities.length
    batchCost n ≤ 165 + 202 * n + 163 * (n * (n - 1) / 2)
  property_holds a h := ⟨_, rfl, view_batch_hostSpec .., by
      rw [code_two_iff, hasDuplicate_utf8], fun _ _ _ hOk => by
      have := batch_ok (by rw [List.length_map]; exact h.1) hOk
      rwa [List.length_map] at this, batchCost_le _⟩

theorem allocate_strings_contract :
    allocateStringsContract.Holds gamma dictionary defaultCosts «batch.allocate».body :=
  fun a below h => allocate a.available a.wholeOnly (a.ids.map utf8) a.quantities
    (by rw [List.length_map]; exact h.1) h.2 below

end Firth.Proofs.Tools.BatchHost
