import Firth.SeqLogic
import proofs.Tools.BatchSpec
import exports.Tools.InventoryBatch

/-!
# `batch.allocate` computes what SPEC.md says

The words of `examples/tools/inventory/batch.firth`, from the smallest to
`batch.allocate`, against `BatchSpec.batch`. Every fact holds for any stock, any
quantities and any bytes as IDs: the only premises are one ID for each order and
fewer than 2^63 orders, so that their number is an i64.

The words have their names in the program here: a word that `batch.firth` does not
export has the file's mark (`dec.private-names`).
-/

namespace Firth.Proofs.Tools.Batch
open Firth.Interpreter Firth.Logic
open Firth.Proofs.Inventory
open Firth.Exports.Tools.InventoryBatch
open Firth.Exports.Tools.InventoryBatch renaming
  «batch.refusal..examples!tools!inventory!batch».body → refusalBody,
  «batch.refusal..examples!tools!inventory!batch».entry → refusalEntry,
  «batch.range-refusal..examples!tools!inventory!batch».body → rangeRefusalBody,
  «batch.range-refusal..examples!tools!inventory!batch».entry → rangeRefusalEntry,
  «batch.order-refusal..examples!tools!inventory!batch».body → orderRefusalBody,
  «batch.order-refusal..examples!tools!inventory!batch».entry → orderRefusalEntry,
  «batch.orderable?..examples!tools!inventory!batch».entry → orderableEntry,
  «batch.most-orders..examples!tools!inventory!batch».entry → mostOrdersEntry,
  «batch.most-units..examples!tools!inventory!batch».entry → mostUnitsEntry,
  «batch.repeat-refusal..examples!tools!inventory!batch».body → repeatRefusalBody,
  «batch.repeat-refusal..examples!tools!inventory!batch».entry → repeatRefusalEntry,
  «batch.place-of..examples!tools!inventory!batch».body → placeOfBody,
  «batch.place-of..examples!tools!inventory!batch».entry → placeOfEntry,
  «batch.grant-all..examples!tools!inventory!batch».body → grantAllBody,
  «batch.grant-all..examples!tools!inventory!batch».entry → grantAllEntry,
  «batch.grant-next..examples!tools!inventory!batch».body → grantNextBody,
  «batch.grant-next..examples!tools!inventory!batch».entry → grantNextEntry,
  «batch.grant..examples!tools!inventory!batch».body → grantBody,
  «batch.grant..examples!tools!inventory!batch».entry → grantEntry,
  «seq.fold-from..std!!sequence[Int,@Allocation]».entry → foldFromEntry
open Firth.Proofs.Tools.BatchSpec

/-- The bound every fact here is stated with. -/
abbrev RW (program : Program) (before after : Stack) (steps cost : Nat) : Prop :=
  RunsWithin gamma dictionary defaultCosts program before after steps cost

/-! ## The values the program works on -/

abbrev int (value : Int) : Value := .literal (.int value)

/-- An `Option` of the instance `name`. -/
def option (name : String) : Option Literal → Literal
  | some value => .node name 0 [value]
  | none => .node name 1 []

def policy (wholeOnly : Bool) : Literal := .node "Policy" (if wholeOnly then 1 else 0) []

/-- The reason with a code of `Spec.allocateOne`. `Reason` declares its cases in
that order: fulfilled, partial, out-of-stock, insufficient-stock. -/
def reason (code : Int) : Literal := .node "Reason" code.toNat []

def grant (amount code : Int) : Literal := .node "Grant" 0 [.int amount, reason code]

def allocation (left : Int) (grants : List Literal) : Literal :=
  .node "Allocation" 0 [.int left, .seq (.named "Grant") grants]

def quantitiesValue (quantities : List Int) : Value := .literal (.intSeq quantities)

def idsValue (ids : List Bytes) : Value := .literal (.seq .text (ids.map .text))

def repeatValue (first second : Nat) : Literal := .node "Repeat" 0 [.int first, .int second]

/-- A `Refusal`. -/
def refusal : Blame → Literal
  | .available => .node "Refusal" 0 []
  | .quantity order => .node "Refusal" 1 [.int order]
  | .tooMany order => .node "Refusal" 2 [.int order]
  | .repeated first second => .node "Refusal" 3 [repeatValue first second]

theorem refusal_type (error : Blame) : (refusal error).dataType = .named "Refusal" := by
  cases error <;> rfl

/-! ## The range of the orders -/

/-- The first number from `start` on, of `count`, with a property. -/
def firstFrom (start count : Nat) (p : Nat → Bool) : Option Nat :=
  (List.range' start count).find? p

theorem firstFrom_zero (n : Nat) (p : Nat → Bool) : firstFrom 0 n p = first n p := by
  rw [firstFrom, first, List.range_eq_range']

theorem firstFrom_succ (start count : Nat) (p : Nat → Bool) :
    firstFrom start (count + 1) p = if p start then some start else firstFrom (start + 1) count p := by
  rw [firstFrom, List.range'_succ, List.find?_cons]
  cases h : p start <;> simp [firstFrom]

/-- The blame for order `i`, when it has a range error. -/
def rangeBlame (quantities : List Int) (i : Nat) : Blame :=
  if badQuantity quantities i then .quantity i else .tooMany i

theorem order_refusal (quantities : List Int) (hLength : InInt64 quantities.length)
    (count i : Nat) (hCount : i + count = quantities.length) (hi : i ≤ 64) (below : Stack) :
    RW orderRefusalBody (int i :: quantitiesValue quantities :: below)
      (.literal (option "Option(@Refusal)" ((firstFrom i count fun i =>
        badQuantity quantities i || tooMany i).map fun i => refusal (rangeBlame quantities i))) ::
        below)
      (10 + 34 * min count (65 - i)) (10 + 34 * min count (65 - i)) := by
  have hMap : (quantities.map Literal.int).length = quantities.length := List.length_map ..
  have : InInt64 (quantities.map Literal.int).length := by rwa [hMap]
  induction count generalizing i with
  | zero =>
    data_chain
  | succ count ih =>
    have hLt : i < quantities.length := by omega
    have hItem : (quantities.map Literal.int)[i]? = some (.int quantities[i]) := by simp [hLt]
    have hBad : badQuantity quantities i = decide (¬ QuantityOk quantities[i]) := by
      simp [badQuantity, hLt]
    have later := ih (i + 1) (by omega)
    rw [Int.natCast_add] at later
    rw [firstFrom_succ]
    by_cases h64 : i < 64 <;>
      by_cases hOk : 1 ≤ quantities[i] ∧ quantities[i] ≤ 1000000
    · have hOk' : QuantityOk quantities[i] := hOk
      have := later (by omega)
      data_chain [this.word orderRefusalEntry, orderableEntry,
        mostUnitsEntry, mostOrdersEntry]
      simp [hBad, hOk', tooMany, Nat.not_le.mpr h64]
    all_goals
      data_chain [orderableEntry, mostUnitsEntry, mostOrdersEntry]
      simp_all [option, refusal, rangeBlame, QuantityOk, tooMany]

/-- The range error of a batch, if it has one. -/
def rangeError (available : Int) (quantities : List Int) : Option Blame :=
  if ¬ AvailableOk available then some .available
  else (first quantities.length fun i => badQuantity quantities i || tooMany i).map
    (rangeBlame quantities)

theorem range_refusal (available : Int) (quantities : List Int)
    (hLength : InInt64 quantities.length) (below : Stack) :
    RW rangeRefusalBody (quantitiesValue quantities :: int available :: below)
      (.literal (option "Option(@Refusal)" ((rangeError available quantities).map refusal)) :: below)
      (23 + 34 * min quantities.length 65) (23 + 34 * min quantities.length 65) := by
  have orders := order_refusal quantities hLength quantities.length 0 (by omega) (by omega)
  simp only [firstFrom_zero, Int.natCast_zero, Nat.sub_zero] at orders
  by_cases h : 0 ≤ available ∧ available ≤ 1000000
  · have h' : AvailableOk available := h
    data_chain [(orders _).word orderRefusalEntry, mostUnitsEntry]
    simp [rangeError, h', Option.map_map, Function.comp_def]
  · have h' : ¬ AvailableOk available := h
    data_chain [mostUnitsEntry]
    simp [rangeError, h', option, refusal]

/-! ## Repeated IDs -/

/-- The search for `id` stops at the first place that holds it. The one that asked
for it is such a place, so the search never leaves the sequence. -/
theorem place_of (ids : List Bytes) (id : Bytes) (hLength : InInt64 ids.length)
    (count i : Nat) (hFound : ids[i + count]? = some id)
    (hBefore : ∀ k, i ≤ k → k < i + count → ids[k]? ≠ some id) (below : Stack) :
    RW placeOfBody (int i :: .literal (.text id) :: idsValue ids :: below)
      (int ((i + count : Nat) : Int) :: below) (12 + 14 * count) (12 + 14 * count) := by
  have hBound : i + count < ids.length := (List.getElem?_eq_some_iff.mp hFound).1
  simp only [InInt64] at hLength
  induction count generalizing i with
  | zero =>
    have hItem : (ids.map Literal.text)[i]? = some (.text id) := by simpa using hFound
    data_chain
  | succ count ih =>
    have hLt : i < ids.length := by omega
    have hItem : (ids.map Literal.text)[i]? = some (.text ids[i]) := by simp [hLt]
    have hNot : ¬ ids[i] = id := by simpa [hLt] using hBefore i (by omega) (by omega)
    have later := ih (i + 1) (by rwa [show i + 1 + count = i + (count + 1) by omega]) (fun k h1 h2 =>
      hBefore k (by omega) (by omega)) (by omega)
    rw [Int.natCast_add i 1] at later
    data_chain [later.word placeOfEntry]
    rw [show i + 1 + count = i + (count + 1) by omega]

/-- The cost of looking at `count` orders from place `j` on, each compared with
at most those before it. -/
def scanCost : Nat → Nat → Nat
  | _, 0 => 10
  | j, count + 1 => 37 + 14 * j + scanCost (j + 1) count

/-- Two orders with one ID, as the scan from place `j` finds them. -/
def repeatFrom (ids : List Bytes) (j count : Nat) : Option (Nat × Nat) :=
  (firstFrom j count (repeats ids)).bind fun second =>
    (first second fun i => decide (ids[i]? = ids[second]?)).map (·, second)

theorem repeat_refusal (ids : List Bytes) (hLength : InInt64 ids.length) (count j : Nat)
    (hCount : count = ids.length - j) (below : Stack) :
    RW repeatRefusalBody (int j :: idsValue ids :: below)
      (.literal (option "Option(@Refusal)"
        ((repeatFrom ids j count).map fun p => refusal (.repeated p.1 p.2))) :: below)
      (scanCost j count) (scanCost j count) := by
  have hMap : (ids.map Literal.text).length = ids.length := List.length_map ..
  have hLong : InInt64 (ids.map Literal.text).length := by rwa [hMap]
  have hBits := hLength
  simp only [InInt64] at hBits
  induction count generalizing j with
  | zero =>
    simp only [scanCost]
    data_chain
  | succ count ih =>
    have hLt : j < ids.length := by omega
    have hItem : (ids.map Literal.text)[j]? = some (.text ids[j]) := by simp [hLt]
    have later := ih (j + 1) (by omega)
    rw [Int.natCast_add] at later
    -- The first place of this ID, which is `j` itself when no earlier order has it.
    obtain ⟨place, hPlace⟩ : ∃ place, first (j + 1) (fun i => decide (ids[i]? = some ids[j])) =
        some place := by
      refine Option.isSome_iff_exists.mp (Option.isSome_iff_ne_none.mpr fun h => ?_)
      have := first_eq_none.mp h j (by omega)
      simp [hLt] at this
    obtain ⟨hAt, hHolds, hLeast⟩ := first_eq_some.mp hPlace
    have search := place_of ids ids[j] hLength place 0 (by simpa using hHolds)
      (fun k _ hk => by simpa using hLeast k (by omega))
    simp only [Nat.zero_add, Int.natCast_zero] at search
    simp only [scanCost]
    rw [repeatFrom, firstFrom_succ]
    by_cases hEarlier : place < j
    · have hRepeats : repeats ids j = true := repeats_iff.mpr ⟨place, hEarlier, by
        simpa [hLt] using hHolds⟩
      have hFirst : first j (fun i => decide (ids[i]? = ids[j]?)) = some place :=
        first_eq_some.mpr ⟨hEarlier, by simpa [hLt] using hHolds, fun k hk => by
          simpa [hLt] using hLeast k hk⟩
      data_chain [(search _).word placeOfEntry]
      simp [hRepeats, hFirst, option, refusal, repeatValue]
    · have hRepeats : repeats ids j = false := Bool.eq_false_iff.mpr fun h => by
        obtain ⟨i, hi, he⟩ := repeats_iff.mp h
        have := hLeast i (by omega)
        simp [he, hLt] at this
      have hSame : place = j := by omega
      data_chain [(search _).word placeOfEntry, later.word repeatRefusalEntry]

/-- The sum of the numbers below `n`. -/
def pairs : Nat → Nat
  | 0 => 0
  | n + 1 => pairs n + n

theorem scanCost_eq (j count : Nat) :
    scanCost j count + 14 * pairs j = 10 + 37 * count + 14 * pairs (j + count) := by
  induction count generalizing j with
  | zero => simp [scanCost]
  | succ count ih =>
    have := ih (j + 1)
    rw [show j + (count + 1) = j + 1 + count by omega]
    simp only [scanCost, pairs] at this ⊢
    omega

/-- A scan that starts at the second order finds what one from the first would:
no order comes before the first. -/
theorem repeatFrom_one (ids : List Bytes) :
    repeatFrom ids 1 (ids.length - 1) = (first ids.length (repeats ids)).bind fun second =>
      (first second fun i => decide (ids[i]? = ids[second]?)).map (·, second) := by
  rw [repeatFrom, ← firstFrom_zero]
  cases ids with
  | nil => rfl
  | cons id rest =>
    have : repeats (id :: rest) 0 = false := by simp [repeats]
    rw [List.length_cons, firstFrom_succ, this]
    simp

/-! ## The refusal -/

theorem blame_eq (available : Int) (ids : List Bytes) (quantities : List Int) :
    blame available ids quantities = (rangeError available quantities).or
      ((repeatFrom ids 1 (ids.length - 1)).map fun p => .repeated p.1 p.2) := by
  rw [repeatFrom_one]
  unfold blame rangeError
  by_cases h : AvailableOk available
  · simp only [h, not_true, if_false]
    cases first quantities.length fun i => badQuantity quantities i || tooMany i with
    | some i => simp [rangeBlame]
    | none =>
      cases first ids.length (repeats ids) with
      | none => simp
      | some j => simp [Option.map_map, Function.comp_def]
  · simp [h]

/-- The bound of `batch.refusal` on `n` orders. The first order is compared with none. -/
def refusalCost (n : Nat) : Nat := 46 + 34 * n + 37 * (n - 1) + 14 * pairs n

theorem refusal_rule (available : Int) (ids : List Bytes) (quantities : List Int)
    (hLen : ids.length = quantities.length) (hLength : InInt64 quantities.length) (below : Stack) :
    RW refusalBody
      (quantitiesValue quantities :: idsValue ids :: int available :: below)
      (.literal (option "Option(@Refusal)" ((blame available ids quantities).map refusal)) :: below)
      (refusalCost quantities.length) (refusalCost quantities.length) := by
  have range := range_refusal available quantities hLength
  have hType := refusal_type
  rw [blame_eq]
  unfold refusalCost
  cases hr : rangeError available quantities with
  | some error =>
    have hType := hType error
    rw [hr] at range
    simp only [Option.map_some, option] at range
    data_chain [(range _).word rangeRefusalEntry]
  | none =>
    have scan := repeat_refusal ids (hLen ▸ hLength) (ids.length - 1) 1 rfl
    have hCost := scanCost_eq 1 (ids.length - 1)
    simp only [pairs, Nat.add_zero, Nat.mul_zero] at hCost
    have hPairs : pairs (1 + (ids.length - 1)) = pairs quantities.length := by
      rw [← hLen]
      cases ids.length with
      | zero => rfl
      | succ n => rw [Nat.add_comm, Nat.add_sub_cancel]
    rw [hPairs] at hCost
    rw [hr] at range
    simp only [Option.map_none, option] at range
    cases hs : repeatFrom ids 1 (ids.length - 1) with
    | none =>
      simp only [hs, Option.map_none, option] at scan
      data_chain [(range _).word rangeRefusalEntry, (scan _).word repeatRefusalEntry]
      all_goals first | omega | simp
    | some p =>
      have hMore : ids.length - 1 ≠ 0 := fun h => by
        rw [h] at hs; simp [repeatFrom, firstFrom] at hs
      simp only [hs, Option.map_some, option] at scan
      data_chain [(range _).word rangeRefusalEntry, (scan _).word repeatRefusalEntry]
      all_goals first | omega | simp

/-! ## The grants -/

theorem grant_rule (wholeOnly : Bool) {left wanted : Int} (hLeft : 0 ≤ left) (hWanted : 1 ≤ wanted)
    (below : Stack) :
    RW grantBody
      (.literal (policy wholeOnly) :: int wanted :: int left :: below)
      (.literal (grant (Spec.allocateOne wholeOnly left wanted).2.1
        (Spec.allocateOne wholeOnly left wanted).2.2) :: below) 27 27 := by
  have hZero : ¬ wanted = 0 := by omega
  by_cases h0 : left = 0
  · subst h0
    have h1 : ¬ wanted ≤ 0 := by omega
    have h2 : ¬ 0 = wanted := by omega
    data_chain
    cases wholeOnly <;> simp [grant, reason, Spec.allocateOne, Int.min_def, h1, h2] <;> omega
  · by_cases hle : wanted ≤ left
    · data_chain
      cases wholeOnly <;> simp [grant, reason, Spec.allocateOne, Int.min_def, hle] <;> omega
    · have h1 : 0 < left := by omega
      have h2 : ¬ left = wanted := by omega
      have h3 : ¬ 0 = wanted := by omega
      have h4 : left ≤ wanted := by omega
      cases wholeOnly <;> data_chain <;>
        simp [grant, reason, Spec.allocateOne, Int.min_def, hle, h0, h1, h2, h3, h4]

theorem grant_next (wholeOnly : Bool) {left wanted : Int} (grants : List Literal)
    (hLeft : 0 ≤ left ∧ left ≤ 1000000) (hWanted : 1 ≤ wanted) (below : Stack) :
    RW grantNextBody
      (.literal (policy wholeOnly) :: int wanted :: .literal (allocation left grants) :: below)
      (.literal (allocation (Spec.allocateOne wholeOnly left wanted).1
        (grants ++ [grant (Spec.allocateOne wholeOnly left wanted).2.1
          (Spec.allocateOne wholeOnly left wanted).2.2])) :: below) 44 44 := by
  have hOne := Spec.one_left (wholeOnly := wholeOnly) hLeft.1 hWanted
  simp only at hOne
  data_chain [(grant_rule wholeOnly hLeft.1 hWanted _).word grantEntry]

/-- One step of the fold, on the values it is run on. -/
def takeOrder (wholeOnly : Bool) : Value → Literal → Value
  | .literal (.node _ _ [.int left, .seq _ grants]), .int wanted =>
      .literal (allocation (Spec.allocateOne wholeOnly left wanted).1
        (grants ++ [grant (Spec.allocateOne wholeOnly left wanted).2.1
          (Spec.allocateOne wholeOnly left wanted).2.2]))
  | value, _ => value

/-- The grants of a result of `Spec.allocateAll`, one for each order. -/
def grantsOf (amounts reasons : List Int) : List Literal := List.zipWith grant amounts reasons

theorem foldl_takeOrder (wholeOnly : Bool) (quantities : List Int) :
    ∀ (left : Int) (grants : List Literal),
      (quantities.map Literal.int).foldl (takeOrder wholeOnly) (.literal (allocation left grants)) =
        .literal (allocation (Spec.allocateAll wholeOnly left quantities).1
          (grants ++ grantsOf (Spec.allocateAll wholeOnly left quantities).2.1
            (Spec.allocateAll wholeOnly left quantities).2.2)) := by
  induction quantities with
  | nil => intro left grants; simp [Spec.allocateAll, grantsOf]
  | cons wanted later ih =>
    intro left grants
    simp only [List.map_cons, List.foldl_cons]
    refine (ih _ _).trans ?_
    simp [Spec.allocateAll, grantsOf]

theorem grant_all (wholeOnly : Bool) (available : Int) (quantities : List Int)
    (hAvailable : 0 ≤ available ∧ available ≤ 1000000) (hQuantities : Spec.Positive quantities)
    (hLength : InInt64 quantities.length) (below : Stack) :
    RW grantAllBody
      (quantitiesValue quantities :: .literal (policy wholeOnly) :: int available :: below)
      (.literal (allocation (Spec.allocateAll wholeOnly available quantities).1
        (grantsOf (Spec.allocateAll wholeOnly available quantities).2.1
          (Spec.allocateAll wholeOnly available quantities).2.2)) :: below)
      (25 + 78 * quantities.length) (25 + 74 * quantities.length) := by
  have fold := (fold_rule (usage := .many) (element := .int) (decls := types) rfl
    foldFromEntry
    (f := .cons (.push (.literal (policy wholeOnly))) (.cons (.word "batch.grant-next..examples!tools!inventory!batch") .empty))
    (items := quantities.map .int) (by simpa using hLength) (steps := 46) (cost := 45)
    (fun _ value => ∃ left grants, value = .literal (allocation left grants) ∧
      0 ≤ left ∧ left ≤ 1000000)
    (takeOrder wholeOnly) (start := .literal (allocation available [])) ⟨_, _, rfl, hAvailable⟩ (by
      rintro i item acc hItem ⟨left, grants, rfl, hLeft⟩
      obtain ⟨wanted, hGet, rfl⟩ : ∃ wanted, quantities[i]? = some wanted ∧ .int wanted = item := by
        simpa using hItem
      have hWanted := hQuantities wanted (List.mem_of_getElem? hGet)
      have hOne := Spec.one_left (wholeOnly := wholeOnly) hLeft.1 hWanted
      simp only at hOne
      refine ⟨fun below => ?_, _, _, rfl, by omega, by omega⟩
      data_chain [(grant_next wholeOnly grants hLeft hWanted _).word grantNextEntry])).1
  rw [foldl_takeOrder] at fold
  simp only [List.length_map, List.nil_append] at fold
  data_chain [(fold _).word «seq.fold[Int,@Allocation]».entry]

/-! ## `batch.allocate` -/

/-- The `Result` that stands for what a batch comes to. -/
def resultValue : Except Blame (Int × List Int × List Int) → Literal
  | .ok (left, amounts, reasons) =>
      .node "Result(@Allocation,@Refusal)" 0 [allocation left (grantsOf amounts reasons)]
  | .error error => .node "Result(@Allocation,@Refusal)" 1 [refusal error]

/-- The bounds of `batch.allocate` on `n` orders. An order wanting more than is left
under `all-or-nothing`, with an ID of its own, costs the most, and a batch of such
orders costs exactly this (`BatchCheck.lean`). -/
def batchSteps (n : Nat) : Nat := 88 + 112 * n + 37 * (n - 1) + 14 * pairs n
def batchCost (n : Nat) : Nat := 88 + 108 * n + 37 * (n - 1) + 14 * pairs n

/-- **`batch.allocate` leaves what SPEC.md says**, for every stock, policy, IDs and
quantities with one ID for each quantity. -/
theorem allocate (available : Int) (wholeOnly : Bool) (ids : List Bytes) (quantities : List Int)
    (hLen : ids.length = quantities.length) (hShort : quantities.length < 2 ^ 63)
    (below : Stack) :
    RW «batch.allocate».body
      (quantitiesValue quantities :: idsValue ids :: .literal (policy wholeOnly) ::
        int available :: below)
      (.literal (resultValue (batch available wholeOnly ids quantities)) :: below)
      (batchSteps quantities.length) (batchCost quantities.length) := by
  have hLength : InInt64 quantities.length := by simp only [InInt64]; omega
  have refused := refusal_rule available ids quantities hLen hLength
  unfold batch batchSteps batchCost
  unfold refusalCost at refused
  cases hb : blame available ids quantities with
  | some error =>
    have hType := refusal_type error
    simp only [hb, Option.map_some, option] at refused
    data_chain [(refused _).word refusalEntry]
  | none =>
    obtain ⟨⟨h0, h1, -, hq⟩, -⟩ := blame_none.mp hb
    simp only [hb, Option.map_none, option] at refused
    have grants := grant_all wholeOnly available quantities ⟨h0, h1⟩ (fun q hm => (hq q hm).1) hLength
    data_chain [(refused _).word refusalEntry, (grants _).word grantAllEntry]

/-! ## The cost -/

theorem pairs_eq (n : Nat) : pairs n = n * (n - 1) / 2 := by
  have : 2 * pairs n = n * (n - 1) := by
    induction n with
    | zero => rfl
    | succ n ih =>
      cases n with
      | zero => rfl
      | succ k =>
        have e : (k + 1 + 1) * (k + 1) = (k + 1) * k + 2 * (k + 1) := by
          rw [Nat.add_mul (k + 1) 1, Nat.mul_add (k + 1) k 1]; omega
        rw [pairs, Nat.mul_add, ih, Nat.add_sub_cancel, Nat.add_sub_cancel, e]
  omega

/-- The bound is no higher than the one SPEC.md asks for, for any number of orders. -/
theorem batchCost_le (n : Nat) : batchCost n ≤ 165 + 202 * n + 163 * (n * (n - 1) / 2) := by
  rw [batchCost, pairs_eq]; omega

/-- At 64 orders, the most a batch may have. -/
theorem batchCost_64 : batchCost 64 = 37555 := by decide

/-! ## The contract -/

/-- What `batch.allocate` is given: the stock, the policy (`true` for
`all-or-nothing`), the bytes of the order IDs and the quantities. -/
structure Args where
  available : Int
  wholeOnly : Bool
  ids : List Bytes
  quantities : List Int

/-- The contract of `batch.allocate`, for IDs of any bytes. It asks for one ID for
each quantity and fewer than 2^63 of them, and nothing of the IDs, the stock or the
quantities. The property is what the answer is for: the result is a refusal for a
repeated ID exactly when the batch is in range and two orders have the same ID, one
for the range exactly when it is out of range, and otherwise a grant for each order,
as `Granted` says. A repeated ID is reported by its first two places. The last line is
row 18 of SPEC.md's table.
Which range error is given is fixed by `output`. -/
def allocateContract : WordContract where
  Args := Args
  pre a := a.ids.length = a.quantities.length ∧ a.quantities.length < 2 ^ 63
  input a := [quantitiesValue a.quantities, idsValue a.ids, .literal (policy a.wholeOnly),
    int a.available]
  output a := [.literal (resultValue (batch a.available a.wholeOnly a.ids a.quantities))]
  steps a := batchSteps a.quantities.length
  cost a := batchCost a.quantities.length
  witness := ⟨⟨0, false, [], []⟩, rfl, by decide⟩
  property a left := ∃ result, left = [.literal (resultValue result)] ∧
    ((view result).1 = 1 ↔ ¬ Spec.InRange a.available a.quantities) ∧
    ((view result).1 = 2 ↔ Spec.InRange a.available a.quantities ∧ HasDuplicate a.ids) ∧
    (∀ i j, result = .error (.repeated i j) → FirstRepeat a.ids i j) ∧
    (∀ stock amounts reasons, result = .ok (stock, amounts, reasons) →
      Granted a.available a.wholeOnly a.ids.length a.quantities stock amounts reasons) ∧
    let n := a.quantities.length
    batchCost n ≤ 165 + 202 * n + 163 * (n * (n - 1) / 2)
  property_holds a h := ⟨_, rfl, code_one_iff, code_two_iff,
    fun _ _ => batch_repeated, fun _ _ _ => batch_ok h.1, batchCost_le _⟩

theorem allocate_contract :
    allocateContract.Holds gamma dictionary defaultCosts «batch.allocate».body :=
  fun a below h => allocate a.available a.wholeOnly a.ids a.quantities h.1 h.2 below

end Firth.Proofs.Tools.Batch
