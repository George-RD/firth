import proofs.Inventory.Spec

/-!
# What one batch of `examples/tools/inventory` must come to

One product and its orders are a batch. This file says what the batch comes to
from `examples/tools/inventory/SPEC.md` alone, over the bytes of the order IDs,
and depends on no program. The calculation itself is `Spec.allocateAll`, the
rule already proved about for v1, which SPEC.md keeps ("The v1 contract, kept",
rows 6 and 12 to 15).

An order is named by its place in the batch, from 0. SPEC.md gives line numbers,
which the caller has.
-/

namespace Firth.Proofs.Tools.BatchSpec
open Firth.Proofs.Inventory

/-- The bytes of an order ID. "Names are equal only when their bytes are." -/
abbrev Bytes := List UInt8

/-- The first number below `n` with a property. -/
def first (n : Nat) (p : Nat → Bool) : Option Nat := (List.range n).find? p

theorem first_eq_some {n i : Nat} {p : Nat → Bool} :
    first n p = some i ↔ i < n ∧ p i = true ∧ ∀ j < i, p j = false := by
  simp only [first, List.find?_range_eq_some, List.mem_range, Bool.not_eq_true']
  exact ⟨fun h => ⟨h.2.1, h.1, h.2.2⟩, fun h => ⟨h.2.1, h.1, h.2.2⟩⟩

theorem first_eq_none {n : Nat} {p : Nat → Bool} :
    first n p = none ↔ ∀ i < n, p i = false := by
  simp [first]

/-! ## The errors of a batch

They are the rows of SPEC.md's table that a batch can have once its lines are
read. -/

/-- `available must be 0 to 1000000`. -/
def AvailableOk (available : Int) : Prop := 0 ≤ available ∧ available ≤ 1000000
/-- `quantity must be 1 to 1000000`. -/
def QuantityOk (quantity : Int) : Prop := 1 ≤ quantity ∧ quantity ≤ 1000000

instance : DecidablePred AvailableOk := fun _ => by unfold AvailableOk; infer_instance
instance : DecidablePred QuantityOk := fun _ => by unfold QuantityOk; infer_instance

/-- Order `i` has a quantity outside the range. -/
def badQuantity (quantities : List Int) (i : Nat) : Bool :=
  quantities[i]?.any fun quantity => decide (¬ QuantityOk quantity)

/-- "64 or more earlier lines name this product." -/
def tooMany (i : Nat) : Bool := decide (64 ≤ i)

/-- "An earlier line has the same ID and the same product." -/
def repeats (ids : List Bytes) (j : Nat) : Bool :=
  (List.range j).any fun i => decide (ids[i]? = ids[j]?)

/-- Why a batch is refused, and which orders are to blame. -/
inductive Blame where
  | available
  | quantity (order : Nat)
  | tooMany (order : Nat)
  | repeated (first second : Nat)
  deriving DecidableEq, Repr

/-- The one error reported. A range error hides every `duplicate-id`. Within a
code the first line in error is reported, the stock line before every order, and
of two errors of one line the one higher in the table. A repeated ID is reported
with the first line that has it. -/
def blame (available : Int) (ids : List Bytes) (quantities : List Int) : Option Blame :=
  if ¬ AvailableOk available then some .available
  else match first quantities.length fun i => badQuantity quantities i || tooMany i with
    | some i => some (if badQuantity quantities i then .quantity i else .tooMany i)
    | none => match first ids.length (repeats ids) with
      | some j => (first j fun i => decide (ids[i]? = ids[j]?)).map fun i => .repeated i j
      | none => none

/-- What a batch comes to: an error, or what is left of the stock with the
amount and the reason code of each order in order (`Spec.allocateAll`). -/
def batch (available : Int) (wholeOnly : Bool) (ids : List Bytes) (quantities : List Int) :
    Except Blame (Int × List Int × List Int) :=
  match blame available ids quantities with
  | some error => .error error
  | none => .ok (Spec.allocateAll wholeOnly available quantities)

/-! ## The statement on duplicates -/

/-- "Exactly when there are `i < j` with `ids[i] = ids[j]`." -/
def HasDuplicate {α : Type} (ids : List α) : Prop :=
  ∃ i j, i < j ∧ j < ids.length ∧ ids[i]? = ids[j]?

theorem repeats_iff {ids : List Bytes} {j : Nat} :
    repeats ids j = true ↔ ∃ i < j, ids[i]? = ids[j]? := by
  simp [repeats]

theorem first_repeats_none {ids : List Bytes} :
    first ids.length (repeats ids) = none ↔ ¬ HasDuplicate ids := by
  rw [first_eq_none]
  constructor
  · rintro h ⟨i, j, hij, hj, he⟩
    have := repeats_iff.mpr ⟨i, hij, he⟩
    rw [h j hj] at this; contradiction
  · intro h j hj
    refine Bool.eq_false_iff.mpr fun hr => h ?_
    obtain ⟨i, hij, he⟩ := repeats_iff.mp hr
    exact ⟨i, j, hij, hj, he⟩

/-- The orders are within the bounds exactly when none has a range error. -/
theorem first_range_none {quantities : List Int} :
    (first quantities.length fun i => badQuantity quantities i || tooMany i) = none ↔
      quantities.length ≤ 64 ∧ ∀ q ∈ quantities, QuantityOk q := by
  simp only [first_eq_none, Bool.or_eq_false_iff, tooMany, decide_eq_false_iff_not]
  constructor
  · intro h
    refine ⟨?_, fun q hq => ?_⟩
    · refine Nat.le_of_not_lt fun hlt => (h 64 hlt).2 (Nat.le_refl _)
    · obtain ⟨i, hi, rfl⟩ := List.getElem_of_mem hq
      have := (h i hi).1
      rw [badQuantity, List.getElem?_eq_getElem hi] at this
      simpa using this
  · rintro ⟨hLen, hAll⟩ i hi
    refine ⟨?_, by omega⟩
    rw [badQuantity, List.getElem?_eq_getElem hi]
    simpa using hAll _ (List.getElem_mem hi)

/-- The error a v1 code stands for: 1 `invalid-range`, 2 `duplicate-id`. -/
def Blame.code : Blame → Int
  | .repeated .. => 2
  | _ => 1

/-- What a batch comes to in v1's form: the code (0 when it is allocated), the
stock left, the amounts and the reasons. -/
def view : Except Blame (Int × List Int × List Int) → Int × Int × List Int × List Int
  | .error error => (error.code, 0, [], [])
  | .ok result => (0, result.1, result.2.1, result.2.2)

theorem inRange_iff {available : Int} {quantities : List Int} :
    Spec.InRange available quantities ↔
      AvailableOk available ∧ quantities.length ≤ 64 ∧ ∀ q ∈ quantities, QuantityOk q := by
  simp only [Spec.InRange, AvailableOk, QuantityOk, and_assoc]

/-- A batch is not refused exactly when it is in range and no ID repeats. -/
theorem blame_none {available : Int} {ids : List Bytes} {quantities : List Int} :
    blame available ids quantities = none ↔
      Spec.InRange available quantities ∧ ¬ HasDuplicate ids := by
  rw [inRange_iff, ← first_range_none, ← first_repeats_none]
  unfold blame
  by_cases h : AvailableOk available
  · simp only [h, not_true, if_false, true_and]
    cases hr : first quantities.length fun i => badQuantity quantities i || tooMany i with
    | some i => simp
    | none =>
      cases hd : first ids.length (repeats ids) with
      | none => simp
      | some j =>
        have ⟨_, hj, _⟩ := first_eq_some.mp hd
        obtain ⟨i, hij, he⟩ := repeats_iff.mp hj
        simp only [Option.map_eq_none_iff, first_eq_none]
        refine ⟨fun h => ?_, fun h => absurd h.2 (by simp)⟩
        simpa [he] using h i hij
  · simp [h]

/-- The code is 2 exactly when the batch is in range and two orders have the same
ID, and 1 exactly when it is out of range. -/
theorem blame_code {available : Int} {ids : List Bytes} {quantities : List Int} {error : Blame}
    (h : blame available ids quantities = some error) :
    error.code = if Spec.InRange available quantities then 2 else 1 := by
  have hRange := first_range_none (quantities := quantities)
  unfold blame at h
  split at h
  · rename_i ha
    cases h
    rw [if_neg (fun hr => ha (inRange_iff.mp hr).1)]; rfl
  · rename_i ha
    split at h
    · rename_i i hi
      have : ¬ Spec.InRange available quantities := fun hr => by
        rw [hRange.mpr (inRange_iff.mp hr).2] at hi; cases hi
      rw [if_neg this]
      cases h
      split <;> rfl
    · rename_i hn
      rw [if_pos (inRange_iff.mpr ⟨Decidable.not_not.mp ha, hRange.mp hn⟩)]
      split at h
      · obtain ⟨_, _, rfl⟩ := Option.map_eq_some_iff.mp h; rfl
      · cases h

open Classical in
/-- **The v1 answer.** `batch` is v1's rule with "two IDs have the same bytes" for
its duplicates. -/
theorem view_batch (available : Int) (wholeOnly : Bool) (ids : List Bytes)
    (quantities : List Int) :
    view (batch available wholeOnly ids quantities) =
      if Spec.InRange available quantities then
        if HasDuplicate ids then (2, 0, [], [])
        else (0, (Spec.allocateAll wholeOnly available quantities).1,
          (Spec.allocateAll wholeOnly available quantities).2.1,
          (Spec.allocateAll wholeOnly available quantities).2.2)
      else (1, 0, [], []) := by
  have hNone := blame_none (available := available) (ids := ids) (quantities := quantities)
  unfold batch
  cases hb : blame available ids quantities with
  | none =>
    obtain ⟨hr, hd⟩ := hNone.mp hb
    simp only [view, if_pos hr, if_neg hd]
  | some error =>
    have hc := blame_code hb
    simp only [view, hc]
    by_cases hr : Spec.InRange available quantities
    · have hd : HasDuplicate ids := Classical.byContradiction fun hd => by
        rw [hNone.mpr ⟨hr, hd⟩] at hb; cases hb
      simp only [if_pos hr, if_pos hd]
    · simp only [if_neg hr]

/-- The code is 1 exactly when the batch is out of range. -/
theorem code_one_iff {available : Int} {wholeOnly : Bool} {ids : List Bytes}
    {quantities : List Int} :
    (view (batch available wholeOnly ids quantities)).1 = 1 ↔
      ¬ Spec.InRange available quantities := by
  rw [view_batch]
  repeat' split
  all_goals simp_all

/-- **Code 2 means a repeated ID.** The code is 2 exactly when the batch is in range
and two orders have the same ID. -/
theorem code_two_iff {available : Int} {wholeOnly : Bool} {ids : List Bytes}
    {quantities : List Int} :
    (view (batch available wholeOnly ids quantities)).1 = 2 ↔
      Spec.InRange available quantities ∧ HasDuplicate ids := by
  rw [view_batch]
  repeat' split
  all_goals simp_all

/-- `j` is the first order whose ID an earlier order has, and `i` is the first order
with that ID. -/
def FirstRepeat (ids : List Bytes) (i j : Nat) : Prop :=
  i < j ∧ j < ids.length ∧ ids[i]? = ids[j]? ∧ (∀ k < i, ids[k]? ≠ ids[j]?) ∧
    ∀ m < j, ∀ k < m, ids[k]? ≠ ids[m]?

/-- What a repeated ID is reported as. -/
theorem batch_repeated {available : Int} {wholeOnly : Bool} {ids : List Bytes}
    {quantities : List Int} {i j : Nat}
    (h : batch available wholeOnly ids quantities = .error (.repeated i j)) :
    FirstRepeat ids i j := by
  have h : blame available ids quantities = some (.repeated i j) := by
    unfold batch at h
    split at h
    · rename_i hb; cases h; exact hb
    · cases h
  unfold blame at h
  split at h
  · cases h
  · split at h
    · split at h <;> cases h
    · split at h
      · rename_i j' hj
        obtain ⟨i', hi, he⟩ := Option.map_eq_some_iff.mp h
        cases he
        obtain ⟨hlt, -, hBefore⟩ := first_eq_some.mp hj
        obtain ⟨hij, hEq, hLeast⟩ := first_eq_some.mp hi
        refine ⟨hij, hlt, by simpa using hEq, fun k hk => by simpa using hLeast k hk, ?_⟩
        intro m hm k hk he
        have := repeats_iff.mpr ⟨k, hk, he⟩
        rw [hBefore m hm] at this; contradiction
      · cases h

/-- **Each order its own grant.** There is one amount and one reason for each of the
`count` IDs, in the order of the IDs, and the amount and reason at place `i` are the
ones SPEC.md's rule gives order `i` on the stock then left (`before`). What is left and
what was granted make the stock there was. The reasons are v1's codes: 0 fulfilled,
1 partial, 2 out-of-stock and 3 insufficient-stock. -/
def Granted (available : Int) (wholeOnly : Bool) (count : Nat) (quantities : List Int)
    (left : Int) (amounts reasons : List Int) : Prop :=
  amounts.length = count ∧ reasons.length = count ∧ 0 ≤ left ∧ left + amounts.sum = available ∧
    ∀ i (hi : i < quantities.length),
      let before := available - (amounts.take i).sum
      ∃ take reason, amounts[i]? = some take ∧ reasons[i]? = some reason ∧
        0 ≤ take ∧ take ≤ quantities[i] ∧ take ≤ before ∧
        (wholeOnly = true → take = if quantities[i] ≤ before then quantities[i] else 0) ∧
        (wholeOnly = false → take = min before quantities[i] ∧ reason ≠ 3) ∧
        (reason = 0 ↔ take = quantities[i]) ∧
        (reason = 1 ↔ 0 < take ∧ take < quantities[i]) ∧
        (reason = 2 ↔ take = 0 ∧ before = 0) ∧
        (reason = 3 ↔ take = 0 ∧ 0 < before)

theorem batch_ok {available : Int} {wholeOnly : Bool} {ids : List Bytes} {quantities : List Int}
    {left : Int} {amounts reasons : List Int} (hLen : ids.length = quantities.length)
    (h : batch available wholeOnly ids quantities = .ok (left, amounts, reasons)) :
    Granted available wholeOnly ids.length quantities left amounts reasons := by
  unfold batch at h
  split at h
  · cases h
  · rename_i hNone
    obtain ⟨⟨h0, -, -, hq⟩, -⟩ := blame_none.mp hNone
    have hPos : Spec.Positive quantities := fun q hm => (hq q hm).1
    simp only [Except.ok.injEq] at h
    have hl := Spec.allocateAll_length (wholeOnly := wholeOnly) available quantities
    have hc := Spec.allocateAll_conserves (wholeOnly := wholeOnly) h0 hPos
    have he := fun i hi => Spec.allocateAll_each (wholeOnly := wholeOnly) h0 hPos i hi
    rw [h] at hl hc he
    exact ⟨by rw [hLen]; exact hl.1, by rw [hLen]; exact hl.2, hc.1, hc.2, he⟩

/-! ## Known values, worked out by hand from SPEC.md -/

private def a : Bytes := [65]
private def b : Bytes := [66]
private def isError (result : Except Blame (Int × List Int × List Int)) (error : Blame) : Bool :=
  match result with | .error found => found == error | .ok _ => false
private def isOk (result : Except Blame (Int × List Int × List Int))
    (expected : Int × List Int × List Int) : Bool :=
  match result with | .error _ => false | .ok found => found == expected

-- SPEC.md's example: `bolt 5`, `A bolt 7` and `B bolt 3`.
#guard isOk (batch 5 false [a, b] [7, 3]) (0, [5, 0], [1, 2])
#guard isOk (batch 5 true [a, b] [7, 3]) (2, [0, 3], [3, 0])
#guard isOk (batch 5 false [] []) (5, [], [])
#guard isError (batch 1000001 false [a, a] [0, 1]) .available
-- A range error hides a repeated ID, and the first line in error is reported.
#guard isError (batch 5 false [a, a, b] [1, 1, 0]) (.quantity 2)
#guard isError (batch 5 false [a, b, a, b] [1, 1, 1, 1]) (.repeated 0 2)
#guard isError (batch 5 false [b, a, a, a] [1, 1, 1, 1]) (.repeated 1 2)
-- The 65th order is one too many, unless its quantity is also out of range.
#guard isError (batch 5 false (.replicate 65 a) (.replicate 65 1)) (.tooMany 64)
#guard isError (batch 5 false (.replicate 65 a) (.replicate 64 1 ++ [0])) (.quantity 64)

/-! Known-bad expectations: each guard must be rejected. -/

/--
error: Expression
  isError (batch 5 false [a, b, a, b] [1, 1, 1, 1]) (Blame.repeated 1 3)
did not evaluate to `true`
-/
#guard_msgs in
#guard isError (batch 5 false [a, b, a, b] [1, 1, 1, 1]) (.repeated 1 3)
/--
error: Expression
  isOk (batch 5 true [a, b] [7, 3]) (5, [0, 0], [3, 3])
did not evaluate to `true`
-/
#guard_msgs in
#guard isOk (batch 5 true [a, b] [7, 3]) (5, [0, 0], [3, 3])

end Firth.Proofs.Tools.BatchSpec
