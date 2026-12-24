import proofs.Tools.Inventory.Main

/-!
# What `inventory` prints is what `SPEC.md` says

`mainOf_printed` says that what `main` does is what `ReportSpec.Printed` allows. This file
compares two functions with a specification, and runs no program. `report_unique` and
`printed_unique` say that the specification leaves no choice of the output.
-/

namespace Firth.Proofs.Tools.Inventory
section
open Firth.Interpreter Firth.Logic
open Firth.Proofs.Stdlib.Decimal
open Firth.Proofs.Tools.ReportSpec (decimal IsNumber IsName)

/-! ## The fields that the tool takes -/

/-- Digits with no needless zero are the text of the number they write. -/
theorem digits_number {ds : Bytes} (h : Digits ds) (zero : ds.head? = some 48 → ds = [48]) :
    ds = digits (number ds) := by
  suffices ∀ (left : Nat) (ds : Bytes), ds.length = left → Digits ds →
      (ds.head? = some 48 → ds = [48]) → ds = digits (number ds) from this _ ds rfl h zero
  intro left
  induction left with
  | zero => intro ds hl h _; exact absurd (List.length_eq_zero_iff.mp hl) h.1
  | succ left ih =>
    intro ds hl h zero
    obtain ⟨front, b, rfl⟩ : ∃ front b, ds = front ++ [b] :=
      ⟨_, _, (List.dropLast_concat_getLast h.1).symm⟩
    have hb := h.2 b (by simp)
    rw [UInt8.le_iff_toNat_le, UInt8.le_iff_toNat_le] at hb
    have hb : 48 ≤ b.toNat ∧ b.toNat ≤ 57 := hb
    have value : number (front ++ [b]) = 10 * number front + (b.toNat - 48) := by
      simp [number, List.foldl_append]
    have last : UInt8.ofNat (48 + (b.toNat - 48)) = b := by
      rw [show 48 + (b.toNat - 48) = b.toNat by omega, UInt8.ofNat_toNat]
    by_cases none : front = []
    · subst none
      rw [value, digits, show number [] = 0 from rfl, if_pos (by omega),
        show (10 * 0 + (b.toNat - 48)) % 10 = b.toNat - 48 by omega, last]
    · have hf : Digits front := ⟨none, fun c hc => h.2 c (by simp [hc])⟩
      have head : front.head? ≠ some 48 := by
        intro hh
        have one : (front ++ [b]).length = 1 := by
          rw [zero (by simp [List.head?_append, hh])]; rfl
        have := List.length_pos_iff.mpr none
        rw [List.length_append, List.length_cons, List.length_nil] at one
        omega
      have same := ih front (by simpa using hl) hf fun hh => absurd hh head
      have positive : number front ≠ 0 := by
        intro hz
        rw [hz] at same
        rw [same] at head
        exact head (by decide +kernel)
      rw [value, digits, if_neg (by omega),
        show (10 * number front + (b.toNat - 48)) / 10 = number front by omega,
        show (10 * number front + (b.toNat - 48)) % 10 = b.toNat - 48 by omega, last, ← same]

theorem leading_iff {ds : Bytes} : (ds.head? = some 48 → ds = [48]) ↔
    (decide (1 < ds.length) && ds.head? == some 48) = false := by
  cases ds with
  | nil => simp
  | cons a ds =>
    cases ds with
    | nil => simp
    | cons b ds => simp

theorem not_minus {ds : Bytes} (h : Digits ds) : ds.head? ≠ some 45 := fun hh =>
  absurd (h.2 45 (List.mem_of_mem_head? hh)).1 (by decide)

/-- A field is a number of SPEC.md's grammar when it writes one and has no needless zero. -/
theorem isNumber_iff {f : Bytes} {n : Int} :
    IsNumber f n ↔ Writes f n ∧ leadingZero f = false := by
  unfold IsNumber
  rw [← showOf_eq, show "-0".toUTF8.toList = [45, 48] by decide +kernel]
  constructor
  · rintro (rfl | ⟨rfl, rfl⟩)
    · have hd := digits_digits n.natAbs
      have hz := leading_iff.mp (head_digits n.natAbs)
      unfold showOf
      split
      · exact ⟨⟨_, hd, .inr ⟨rfl, by rw [number_digits]; omega⟩⟩, by simpa [leadingZero] using hz⟩
      · exact ⟨⟨_, hd, .inl ⟨rfl, by rw [number_digits]; omega⟩⟩,
          by simpa [leadingZero, not_minus hd] using hz⟩
    · exact ⟨⟨[48], ⟨by simp, by decide⟩, .inr ⟨rfl, rfl⟩⟩, by decide⟩
  · rintro ⟨⟨ds, hd, ⟨rfl, rfl⟩ | ⟨rfl, rfl⟩⟩, hz⟩
    · left
      rw [leadingZero, if_neg (not_minus hd)] at hz
      rw [showOf, if_neg (by omega), Int.natAbs_natCast]
      exact digits_number hd (leading_iff.mpr hz)
    · have hz : (decide (1 < ds.length) && ds.head? == some 48) = false := by
        simpa [leadingZero] using hz
      have same := digits_number hd (leading_iff.mpr hz)
      by_cases zero : number ds = 0
      · right
        rw [zero] at same
        rw [same]
        exact ⟨by decide +kernel, by decide +kernel⟩
      · left
        rw [showOf, if_pos (by omega), Int.natAbs_neg, Int.natAbs_natCast, ← same]

theorem isNumber_unique {f : Bytes} {m n : Int} (hm : IsNumber f m) (hn : IsNumber f n) : m = n :=
  writes_unique (isNumber_iff.mp hm).1 (isNumber_iff.mp hn).1

/-- What the tool takes for a number that no `Int` holds. -/
def held (n : Int) : Int := if InInt64 n then n else -1

theorem numberOf_ok {f : Bytes} {m : Int} :
    numberOf f = .ok m ↔ ∃ n, IsNumber f n ∧ m = held n := by
  have right := answers_parseOf f
  simp only [isNumber_iff]
  unfold numberOf
  cases hz : leadingZero f with
  | true => simp
  | false =>
    simp only [Bool.false_eq_true, if_false, and_true]
    cases hp : parseOf f with
    | ok n =>
      rw [hp] at right
      constructor
      · intro h; cases h; exact ⟨_, right.1, by rw [held, if_pos right.2]⟩
      · rintro ⟨n', hn, rfl⟩
        rw [writes_unique hn right.1, held, if_pos right.2]
    | malformed =>
      rw [hp] at right
      constructor
      · intro h; cases h
      · rintro ⟨n, hn, -⟩; exact absurd ⟨n, hn⟩ right
    | tooLarge =>
      rw [hp] at right
      obtain ⟨n, hn, large⟩ := right
      constructor
      · intro h; cases h; exact ⟨n, hn, by rw [held, if_neg large]⟩
      · rintro ⟨n', hn', rfl⟩
        rw [writes_unique hn' hn, held, if_neg large]

theorem name_iff {f : Bytes} (h : f ≠ []) : nameField f = true ↔ IsName f := by
  have := List.length_pos_iff.mpr h
  simp only [nameField, IsName, nameByte, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true,
    Bool.or_eq_true, beq_iff_eq, or_assoc]
  exact ⟨fun h => ⟨this, h.1, h.2⟩, fun h => ⟨h.2.1, h.2.2⟩⟩

end

section
open Firth.Interpreter Firth.Logic
open Firth.Logic.Seq (tryAll)
open Firth.Proofs.Stdlib.Text (linesOf wordsOf isSpace lines_linesOf)
open Firth.Proofs.Tools.ReportSpec (decimal IsNumber IsName rows Each Reads Product Order)

/-! ## The rows of a text -/

theorem splitOnP_congr {p q : UInt8 → Bool} : ∀ {t : Bytes}, (∀ b ∈ t, p b = q b) →
    t.splitOnP p = t.splitOnP q
  | [], _ => rfl
  | b :: t, h => by
    rw [List.splitOnP_cons_eq_if_modifyHead, List.splitOnP_cons_eq_if_modifyHead, h b (by simp),
      splitOnP_congr fun c hc => h c (by simp [hc])]

/-- The fields of a line. -/
theorem words_line {line : Bytes} (h : 10 ∉ line) : wordsOf line =
    (line.splitOnP fun b => b == 9 || b == 13 || b == 32).filter (· ≠ []) := by
  unfold wordsOf
  rw [splitOnP_congr (q := fun b => b == 9 || b == 13 || b == 32)]
  intro b hb
  have : b ≠ 10 := fun e => h (e ▸ hb)
  rw [Bool.eq_iff_iff]
  simp only [isSpace, Bool.or_eq_true, beq_iff_eq]
  constructor
  · rintro (((h | h) | h) | h)
    · exact .inr h
    · exact .inl (.inl h)
    · exact .inl (.inr h)
    · exact absurd h this
  · rintro ((h | h) | h)
    · exact .inl (.inl (.inr h))
    · exact .inl (.inr h)
    · exact .inl (.inl (.inl h))

theorem rows_eq (t : Bytes) : rows t = ((linesOf t).map wordsOf).filter (· ≠ []) := by
  have whole := (lines_linesOf t).whole
  rw [show (linesOf t).map wordsOf = (linesOf t).map fun line =>
      (line.splitOnP fun b => b == 9 || b == 13 || b == 32).filter (· ≠ []) from
    List.map_congr_left fun line h => words_line (whole line h)]
  unfold rows linesOf
  by_cases none : t = []
  · subst none; simp
  · rw [if_neg none]
    split
    · rename_i last
      obtain ⟨start, rfl⟩ := List.getLast?_eq_some_iff.mp last
      rw [List.dropLast_concat, List.splitOnP_append_cons start [] (sep := 10) (by rfl)]
      simp
    · rfl

theorem rows_fields {t : Bytes} {row : List Bytes} (h : row ∈ rows t) :
    row ≠ [] ∧ ∀ f ∈ row, f ≠ [] := by
  rw [rows_eq] at h
  obtain ⟨h, some⟩ := List.mem_filter.mp h
  obtain ⟨line, -, rfl⟩ := List.mem_map.mp h
  exact ⟨by simpa using some, fun f hf => word_some hf⟩

/-- Reading line by line is a fold over the rows, for what does not depend on the numbers
of the lines. -/
theorem eachLine_fold {σ V : Type} {add : σ → List Bytes → Int → Except Problem σ} (view : σ → V)
    (step : V → List Bytes → Option V)
    (h : ∀ s row line, row ≠ [] → (∀ f ∈ row, f ≠ []) →
      (add s row line).toOption.map view = step (view s) row) (s : σ) (t : Bytes) :
    (eachLine add s t).toOption.map view = (rows t).foldlM step (view s) := by
  rw [rows_eq]
  unfold eachLine
  suffices ∀ (lines : List Bytes) (i : Nat) (s : σ),
      (tryAll (withFields add) i s (lines.map .text)).toOption.map view =
        ((lines.map wordsOf).filter (· ≠ [])).foldlM step (view s) from this _ 0 s
  intro lines
  induction lines with
  | nil => intro i s; rfl
  | cons line lines ih =>
    intro i s
    simp only [List.map_cons, tryAll, withFields, bytesOf]
    cases hw : wordsOf line with
    | nil => simpa using ih (i + 1) s
    | cons f fs =>
      have one := h s (wordsOf line) (i + 1) (by rw [hw]; simp) fun f hf => word_some hf
      rw [hw] at one
      rw [List.filter_cons_of_pos (by simp), List.foldlM_cons, ← one]
      cases hs : add s (f :: fs) (i + 1) with
      | ok s' => simp only [hs]; exact ih (i + 1) s'
      | error e => simp only [hs]; rfl

/-! ## What the texts say, as a function -/

open Classical in
/-- The number of a field. -/
noncomputable def num (f : Bytes) : Option Int :=
  if h : ∃ n, IsNumber f n then some h.choose else none

theorem num_iff {f : Bytes} {n : Int} : num f = some n ↔ IsNumber f n := by
  unfold num
  split
  · rename_i h
    rw [Option.some.injEq]
    exact ⟨fun e => e ▸ h.choose_spec, fun hn => isNumber_unique h.choose_spec hn⟩
  · rename_i h
    exact ⟨fun e => (by cases e), fun hn => absurd ⟨n, hn⟩ h⟩

theorem numberOf_num (f : Bytes) : (numberOf f).toOption = (num f).map held := by
  cases h : numberOf f with
  | ok m =>
    obtain ⟨n, hn, rfl⟩ := numberOf_ok.mp h
    rw [num_iff.mpr hn]; rfl
  | error e =>
    cases hn : num f with
    | none => rfl
    | some n =>
      have := numberOf_ok.mpr ⟨n, num_iff.mp hn, rfl⟩
      rw [h] at this; cases this

instance (f : Bytes) : Decidable (IsName f) := by unfold IsName; infer_instance

noncomputable def stockRow : List Bytes → Option Product
  | [name, number] => if IsName name then (num number).map (⟨name, ·⟩) else none
  | _ => none

noncomputable def orderRow : List Bytes → Option Order
  | [id, product, number] => if IsName id then (num number).map (⟨id, product, ·⟩) else none
  | _ => none

theorem stockRow_iff {row : List Bytes} {p : Product} : stockRow row = some p ↔
    ∃ number, row = [p.name, number] ∧ IsName p.name ∧ IsNumber number p.available := by
  constructor
  · intro h; unfold stockRow at h
    split at h
    · split at h
      · obtain ⟨n, hn, rfl⟩ := Option.map_eq_some_iff.mp h
        exact ⟨_, rfl, by assumption, num_iff.mp hn⟩
      · cases h
    · cases h
  · rintro ⟨b, rfl, hn, hb⟩
    simp [stockRow, hn, num_iff.mpr hb]

theorem orderRow_iff {row : List Bytes} {o : Order} : orderRow row = some o ↔
    ∃ number, row = [o.id, o.product, number] ∧ IsName o.id ∧ IsNumber number o.quantity := by
  constructor
  · intro h; unfold orderRow at h
    split at h
    · split at h
      · obtain ⟨n, hn, rfl⟩ := Option.map_eq_some_iff.mp h
        exact ⟨_, rfl, by assumption, num_iff.mp hn⟩
      · cases h
    · cases h
  · rintro ⟨b, rfl, hn, hb⟩
    simp [orderRow, hn, num_iff.mpr hb]

theorem each_iff {α β : Type} {f : α → Option β} {R : α → β → Prop}
    (h : ∀ {a b}, f a = some b ↔ R a b) : ∀ {as : List α} {bs : List β},
      Each R as bs ↔ as.mapM f = some bs
  | [], [] => by simp [Each]
  | [], _ :: _ => by simp [Each]
  | a :: as, [] => by
    simp only [Each, List.mapM_cons, false_iff]
    cases f a <;> cases as.mapM f <;> simp
  | a :: as, b :: bs => by
    have ih := each_iff (R := R) h (as := as) (bs := bs)
    simp only [Each, List.mapM_cons, ih, ← h]
    cases f a <;> cases as.mapM f <;> simp

/-! ## The stock -/

def stockView (s : Stock) : List (Bytes × Int) := s.products.map fun p => (p.name, p.available)

noncomputable def stockStep (v : List (Bytes × Int)) (row : List Bytes) :
    Option (List (Bytes × Int)) :=
  match stockRow row with
  | some p => if p.name ∈ v.map (·.1) then none else some (v ++ [(p.name, held p.available)])
  | none => none

theorem placeOf_none {products : List Good} {name : Bytes} :
    placeOf products name = none ↔ name ∉ products.map (·.name) := by
  simp only [placeOf, List.findIdx?_eq_none_iff, List.mem_map, not_exists, not_and]
  constructor
  · intro h p hp e; simpa [e] using h p hp
  · intro h p hp; simpa using h p hp

theorem add_view (s : Stock) (row : List Bytes) (line : Int) (some : ∀ f ∈ row, f ≠ []) :
    (addProduct s row line).toOption.map stockView = stockStep (stockView s) row := by
  unfold addProduct stockStep
  match row with
  | [name, number] =>
    have hn := name_iff (some name (by simp))
    have value := numberOf_num number
    simp only [stockRow, productFrom]
    by_cases named : IsName name
    · rw [if_pos named, if_pos (hn.mpr named)]
      have names : (stockView s).map (·.1) = s.products.map (·.name) := by simp [stockView]
      cases place : placeOf s.products name with
      | none =>
        have new := placeOf_none.mp place
        cases h : numberOf number with
        | ok m =>
          rw [h] at value
          obtain ⟨n, hn, rfl⟩ := Option.map_eq_some_iff.mp value.symm
          rw [← names] at new
          rw [hn, Option.map_some]
          dsimp only
          rw [if_neg new]
          simp [Except.toOption, stockView, Stock.put]
        | error e =>
          rw [h] at value
          rw [Option.map_eq_none_iff.mp value.symm]; rfl
      | some i =>
        have old : name ∈ s.products.map (·.name) := Classical.byContradiction fun h => by
          rw [placeOf_none.mpr h] at place; cases place
        cases num number <;> simp [names, old, Except.toOption]
    · rw [if_neg named, if_neg (fun h => named (hn.mp h))]; rfl
  | [] | [_] | _ :: _ :: _ :: _ => rfl

theorem stock_fold : ∀ (rows : List (List Bytes)) (v : List (Bytes × Int)), (v.map (·.1)).Nodup →
    rows.foldlM stockStep v = match rows.mapM stockRow with
      | some ps => if (v.map (·.1) ++ ps.map (·.name)).Nodup then
          some (v ++ ps.map fun p => (p.name, held p.available)) else none
      | none => none
  | [], v, hv => by simp [hv]
  | row :: rows, v, hv => by
    rw [List.foldlM_cons, List.mapM_cons, stockStep]
    cases h : stockRow row with
    | none => rfl
    | some p =>
      dsimp only
      by_cases old : p.name ∈ v.map (·.1)
      · rw [if_pos old]
        cases rows.mapM stockRow with
        | none => rfl
        | some ps =>
          symm
          refine if_neg fun h => ?_
          exact (List.nodup_append.mp h).2.2 _ old _ (by simp) rfl
      · rw [if_neg old]
        have next := stock_fold rows (v ++ [(p.name, held p.available)]) (by
          rw [List.map_append]
          refine List.nodup_append.mpr ⟨hv, by simp, ?_⟩
          intro a ha b hb e
          simp only [List.map_cons, List.map_nil, List.mem_singleton] at hb
          exact old (hb ▸ e ▸ ha))
        refine Eq.trans next ?_
        cases rows.mapM stockRow with
        | none => rfl
        | some ps => simp [List.append_assoc]

/-- **The stock file is read as SPEC.md says**, but for the numbers of the lines and a
number that no `Int` holds. -/
theorem readStock_view (t : Bytes) : (readStock t).toOption.map stockView =
    match (rows t).mapM stockRow with
      | some ps => if (ps.map (·.name)).Nodup then
          some (ps.map fun p => (p.name, held p.available)) else none
      | none => none := by
  unfold readStock
  rw [eachLine_fold stockView stockStep fun s row line _ h => add_view s row line h]
  simpa using stock_fold (rows t) [] (by simp)

end

section
open Firth.Interpreter Firth.Logic
open Firth.Proofs.Stdlib.Text (linesOf wordsOf)
open Firth.Proofs.Tools.ReportSpec (IsNumber IsName rows Product Order)

/-! ## The orders -/

/-- A batch without the numbers of its lines. -/
abbrev Lot := List Bytes × List Int

def ordersView (o : Orders) : List Placed × List Lot :=
  (o.orders, o.batches.map fun b => (b.ids, b.quantities))

/-- The place of a name. -/
def index (names : List Bytes) (name : Bytes) : Option Nat := names.findIdx? (· = name)

/-- An order added, for the product at `k`. -/
def putView (v : List Placed × List Lot) (id : Bytes) (k : Nat) (quantity : Int) :
    List Placed × List Lot :=
  let lot := v.2[k]?.getD ([], [])
  (v.1 ++ [⟨id, k, lot.1.length⟩], v.2.set k (lot.1 ++ [id], lot.2 ++ [quantity]))

noncomputable def orderStep (names : List Bytes) (v : List Placed × List Lot) (row : List Bytes) :
    Option (List Placed × List Lot) :=
  match orderRow row with
  | some o => (index names o.product).map fun k => putView v o.id k (held o.quantity)
  | none => none

theorem put_view (o : Orders) (w : Want) :
    ordersView (o.put w) = putView (ordersView o) w.id w.product w.quantity := by
  simp only [ordersView, Orders.put, putView, List.map_set, Batch.put, List.getElem?_map]
  cases o.batches[w.product]? <;> rfl

theorem order_view (s : Stock) (o : Orders) (row : List Bytes) (line : Int)
    (some : ∀ f ∈ row, f ≠ []) : (addOrder s o row line).toOption.map ordersView =
      orderStep (s.products.map (·.name)) (ordersView o) row := by
  unfold addOrder orderStep
  match row with
  | [id, name, number] =>
    have hn := name_iff (some id (by simp))
    have value := numberOf_num number
    have place : placeOf s.products name = index (s.products.map (·.name)) name := by
      rw [placeOf, index, List.findIdx?_map]; rfl
    simp only [orderRow, orderFrom, place]
    by_cases named : IsName id
    · rw [if_pos named, if_pos (hn.mpr named)]
      cases at_ : index (s.products.map (·.name)) name with
      | none =>
        cases num number with
        | none => rfl
        | some n => simp only [Option.map_some, at_]; rfl
      | some k =>
        cases h : numberOf number with
        | ok m =>
          rw [h] at value
          obtain ⟨n, hn, rfl⟩ := Option.map_eq_some_iff.mp value.symm
          rw [hn]
          simp only [Except.toOption, Option.map_some, put_view, at_]
        | error e =>
          rw [h] at value
          rw [Option.map_eq_none_iff.mp value.symm]; rfl
    · rw [if_neg named, if_neg (fun h => named (hn.mp h))]; rfl
  | [] | [_] | [_, _] | _ :: _ :: _ :: _ :: _ => rfl

/-- The orders for a product. -/
def mine (orders : List Order) (name : Bytes) : List Order := orders.filter (·.product = name)

/-- Each of `orders`, after those `before`, with the place of its product and its own place
among the orders for that. -/
def placedFrom (names : List Bytes) : List Order → List Order → List Placed
  | _, [] => []
  | before, o :: orders =>
    ⟨o.id, (index names o.product).getD 0, (mine before o.product).length⟩ ::
      placedFrom names (before ++ [o]) orders

theorem placedFrom_append (names : List Bytes) (o : Order) : ∀ (orders before : List Order),
    placedFrom names before (orders ++ [o]) = placedFrom names before orders ++
      [⟨o.id, (index names o.product).getD 0, (mine (before ++ orders) o.product).length⟩]
  | [], before => by simp [placedFrom]
  | first :: orders, before => by
    simp [placedFrom, placedFrom_append names o orders, List.append_assoc]

def lotOf (orders : List Order) (name : Bytes) : Lot :=
  ((mine orders name).map (·.id), (mine orders name).map fun o => held o.quantity)

/-- What the tool has after these orders. -/
def after (names : List Bytes) (orders : List Order) : List Placed × List Lot :=
  (placedFrom names [] orders, names.map (lotOf orders))

theorem index_some {names : List Bytes} {name : Bytes} {k : Nat} (h : index names name = some k) :
    names[k]? = some name := by
  obtain ⟨hk, h, -⟩ := List.findIdx?_eq_some_iff_getElem.mp h
  rw [List.getElem?_eq_getElem hk]
  simpa using h

theorem index_none {names : List Bytes} {name : Bytes} :
    index names name = none ↔ name ∉ names := by
  simp only [index, List.findIdx?_eq_none_iff, decide_eq_false_iff_not]
  exact ⟨fun h hn => h name hn rfl, fun h n hn e => h (e ▸ hn)⟩

theorem index_getElem {names : List Bytes} (different : names.Nodup) {name : Bytes} {k : Nat}
    (h : names[k]? = some name) : index names name = some k := by
  cases hi : index names name with
  | none => exact absurd (List.mem_of_getElem? h) (index_none.mp hi)
  | some i =>
    have := index_some hi
    rw [← h] at this
    have hk := (List.getElem?_eq_some_iff.mp (index_some hi)).1
    exact congrArg some ((List.getElem?_inj hk different).mp this)

theorem after_put {names : List Bytes} (different : names.Nodup) (orders : List Order) {o : Order}
    {k : Nat} (h : index names o.product = some k) :
    putView (after names orders) o.id k (held o.quantity) = after names (orders ++ [o]) := by
  have hk := index_some h
  have lot : (names.map (lotOf orders))[k]? = some (lotOf orders o.product) := by
    rw [List.getElem?_map, hk]; rfl
  simp only [putView, after, lot, Option.getD_some, placedFrom_append, h, List.nil_append,
    Prod.mk.injEq]
  refine ⟨by simp [lotOf], List.ext_getElem? fun i => ?_⟩
  rw [List.getElem?_set]
  split
  · rename_i same
    subst same
    have hl := (List.getElem?_eq_some_iff.mp hk).1
    rw [if_pos (by simpa using hl), List.getElem?_map, hk]
    simp [lotOf, mine, List.filter_append]
  · rename_i other
    rw [List.getElem?_map, List.getElem?_map]
    cases hi : names[i]? with
    | none => rfl
    | some name =>
      have : o.product ≠ name := fun e => other (by
        have := index_getElem different (e ▸ hi)
        rw [h] at this; exact Option.some.inj this)
      simp [lotOf, mine, List.filter_append, this]

theorem order_fold {names : List Bytes} (different : names.Nodup) :
    ∀ (rows : List (List Bytes)) (before : List Order),
    rows.foldlM (orderStep names) (after names before) = match rows.mapM orderRow with
      | some os => if ∀ o ∈ os, o.product ∈ names then some (after names (before ++ os)) else none
      | none => none
  | [], before => by simp
  | row :: rows, before => by
    rw [List.foldlM_cons, List.mapM_cons, orderStep]
    cases h : orderRow row with
    | none => rfl
    | some o =>
      dsimp only
      cases hi : index names o.product with
      | none =>
        cases rows.mapM orderRow with
        | none => rfl
        | some os => exact (if_neg fun h => index_none.mp hi (h o (by simp))).symm
      | some k =>
        refine Eq.trans (b := rows.foldlM (orderStep names) (after names (before ++ [o]))) ?_ ?_
        · rw [← after_put different before hi]; rfl
        · rw [order_fold different rows]
          have : o.product ∈ names := List.mem_of_getElem? (index_some hi)
          cases rows.mapM orderRow with
          | none => rfl
          | some os => simp [this, List.append_assoc]

/-- **The orders are read as SPEC.md says**, each into the batch of its product. -/
theorem readOrders_view (s : Stock) (different : (s.products.map (·.name)).Nodup) (t : Bytes) :
    (readOrders s t).toOption.map ordersView = match (rows t).mapM orderRow with
      | some os => if ∀ o ∈ os, o.product ∈ s.products.map (·.name) then
          some (after (s.products.map (·.name)) os) else none
      | none => none := by
  unfold readOrders
  rw [eachLine_fold ordersView (orderStep (s.products.map (·.name)))
    fun o row line _ h => order_view s o row line h]
  have : ordersView (noOrders s.products.length) = after (s.products.map (·.name)) [] := by
    have none : lotOf [] = fun _ => ([], []) := rfl
    simp only [ordersView, noOrders, after, placedFrom, none, List.map_replicate, List.map_const',
      List.length_map]; rfl
  rw [this]
  simpa using order_fold different (rows t) []

end

section
open Firth.Interpreter Firth.Logic Firth.Exports.Tools.Inventory
open Firth.Proofs.Tools.BatchSpec (batch)
open Firth.Proofs.Tools.ReportSpec
open Firth.Proofs.Inventory (Spec.InRange)

/-! ## The batches -/

theorem held_range {n : Int} {low : Int} (h : 0 ≤ low) :
    (low ≤ held n ∧ held n ≤ 1000000) ↔ (low ≤ n ∧ n ≤ 1000000) := by
  unfold held; split <;> simp only [InInt64] at * <;> omega

theorem held_same {n : Int} (h : 0 ≤ n ∧ n ≤ 1000000) : held n = n :=
  if_pos (by simp only [InInt64]; omega)

/-- A number that no `Int` holds is refused as the number itself is. -/
theorem batch_held (wholeOnly : Bool) (available : Int) (ids : List Bytes) (quantities : List Int) :
    (batch (held available) wholeOnly ids (quantities.map held)).toOption =
      (batch available wholeOnly ids quantities).toOption := by
  have range : Spec.InRange (held available) (quantities.map held) ↔
      Spec.InRange available quantities := by
    simp only [Spec.InRange, List.length_map, List.mem_map, forall_exists_index, and_imp,
      forall_apply_eq_imp_iff₂]
    have a := held_range (n := available) (Int.le_refl 0)
    constructor
    · rintro ⟨h1, h2, h3, h4⟩
      exact ⟨(a.mp ⟨h1, h2⟩).1, (a.mp ⟨h1, h2⟩).2, h3, fun q hq => (held_range (by omega)).mp
          (h4 q hq)⟩
    · rintro ⟨h1, h2, h3, h4⟩
      exact ⟨(a.mpr ⟨h1, h2⟩).1, (a.mpr ⟨h1, h2⟩).2, h3, fun q hq => (held_range (by omega)).mpr
          (h4 q hq)⟩
  have none := BatchSpec.blame_none (available := available) (ids := ids) (quantities := quantities)
  have none' := BatchSpec.blame_none (available := held available) (ids := ids)
    (quantities := quantities.map held)
  rw [range, ← none] at none'
  unfold batch
  cases h : BatchSpec.blame available ids quantities with
  | none =>
    obtain ⟨⟨h1, h2, -, h4⟩, -⟩ := none.mp h
    have same : quantities.map held = quantities := by
      conv => rhs; rw [← List.map_id quantities]
      exact List.map_congr_left fun q hq => held_same ⟨by have := (h4 q hq).1; omega, (h4 q hq).2⟩
    rw [held_same ⟨h1, h2⟩, same, h]
  | some b =>
    cases h' : BatchSpec.blame (held available) ids (quantities.map held) with
    | none => rw [none'.mp h'] at h; cases h
    | some b' => rfl

/-- What the batch of a product comes to. -/
def result (wholeOnly : Bool) (orders : List Order) (p : Product) :
    Except BatchSpec.Blame Got :=
  batch p.available wholeOnly ((mine orders p.name).map (·.id))
    ((mine orders p.name).map (·.quantity))

theorem allocateProduct_ok (wholeOnly : Bool) (p : Good) (b : Batch) :
    (allocateProduct wholeOnly p b).toOption =
      (batch p.available wholeOnly b.ids b.quantities).toOption := by
  unfold allocateProduct; split <;> rename_i h <;> rw [h] <;> rfl

/-- What the tool has read is what the texts say. -/
structure Read (s : Stock) (o : Orders) (ps : List Product) (os : List Order) : Prop where
  stock : stockView s = ps.map fun p => (p.name, held p.available)
  orders : ordersView o = after (ps.map (·.name)) os

theorem results_eq {s : Stock} {o : Orders} {ps : List Product} {os : List Order}
    (h : Read s o ps os) (wholeOnly : Bool) :
    (List.zipWith (allocateProduct wholeOnly) s.products o.batches).map Except.toOption =
      ps.map fun p => (result wholeOnly os p).toOption := by
  have stock := h.stock
  have lots := congrArg Prod.snd h.orders
  simp only [ordersView, after, stockView, List.map_map] at stock lots
  have : (List.zipWith (allocateProduct wholeOnly) s.products o.batches).map Except.toOption =
      List.zipWith (fun (p : Bytes × Int) (lot : Lot) => (batch p.2 wholeOnly lot.1 lot.2).toOption)
        (s.products.map fun p => (p.name, p.available))
        (o.batches.map fun b => (b.ids, b.quantities)) := by
    rw [List.map_zipWith, List.zipWith_map]
    congr 1; funext p b; exact allocateProduct_ok ..
  rw [this, stock, lots, List.zipWith_map, List.zipWith_self]
  refine List.map_congr_left fun p _ => ?_
  have := batch_held wholeOnly p.available ((mine os p.name).map (·.id))
    ((mine os p.name).map (·.quantity))
  rw [List.map_map] at this
  exact this

theorem allocateAll_none {wholeOnly : Bool} {s : Stock} {o : Orders} {e : Problem}
    (h : allocateAll wholeOnly s o = .error e) :
    none ∈ (List.zipWith (allocateProduct wholeOnly) s.products o.batches).map Except.toOption := by
  refine Classical.byContradiction fun no => ?_
  have : ∀ results : List (Except Problem Got), none ∉ results.map Except.toOption →
      ∃ gots : List Got, results = gots.map .ok := by
    intro results
    induction results with
    | nil => intro _; exact ⟨[], rfl⟩
    | cons r results ih =>
      intro h
      rw [List.map_cons, List.mem_cons, not_or] at h
      obtain ⟨gots, rfl⟩ := ih h.2
      cases r with
      | ok g => exact ⟨g :: gots, rfl⟩
      | error e => exact absurd rfl h.1
  obtain ⟨gots, all⟩ := this _ no
  rw [allocateAll_ok.mpr all] at h; cases h

/-! ## The grants -/

theorem own_fst : ∀ {os : List Order} {gs : List Grant} {p : Product}, gs.length = os.length →
    (own os gs p).map (·.1) = mine os p.name
  | [], [], p, _ => rfl
  | o :: os, g :: gs, p, h => by
    have ih := own_fst (os := os) (gs := gs) (p := p) (by simpa using h)
    unfold own mine at *
    simp only [List.zip_cons_cons, List.filter_cons]
    split <;> simp_all

theorem own_result {wholeOnly : Bool} {os : List Order} {gs : List Grant} {p : Product}
    (h : gs.length = os.length) :
    batch p.available wholeOnly ((own os gs p).map (·.1.id)) ((own os gs p).map (·.1.quantity)) =
      result wholeOnly os p := by
  unfold result; rw [← own_fst h]; simp [Function.comp_def]

theorem placedFrom_length (names : List Bytes) : ∀ (os before : List Order),
    (placedFrom names before os).length = os.length
  | [], _ => rfl
  | o :: os, before => by rw [placedFrom, List.length_cons, placedFrom_length names os]; rfl

/-- The grants of a product's orders are its batch's, in order. -/
theorem own_grants {names : List Bytes} {all : List Got} {p : Product} {k : Nat} {g : Got}
    (hk : index names p.name = some k) (hg : all[k]? = some g) : ∀ (os before : List Order),
    (own os ((placedFrom names before os).map (grantAt all)) p).map (·.2) =
      (List.range' (mine before p.name).length (mine os p.name).length).map fun j =>
        ⟨g.2.1[j]?.getD 0, g.2.2[j]?.getD 0⟩
  | [], before => by simp [own, placedFrom, mine]
  | o :: os, before => by
    have ih := own_grants hk hg os (before ++ [o])
    unfold own at ih ⊢
    rw [placedFrom, List.map_cons, List.zip_cons_cons, List.filter_cons]
    by_cases h : o.product = p.name
    · have m : mine (o :: os) p.name = o :: mine os p.name := by simp [mine, h]
      have b : (mine (before ++ [o]) p.name).length = (mine before p.name).length + 1 := by
        simp [mine, List.filter_append, h]
      rw [if_pos (by simpa using h), List.map_cons, ih, m, List.length_cons, List.range'_succ,
        List.map_cons, b, h, hk]
      simp [grantAt, hg]
    · have m : mine (o :: os) p.name = mine os p.name := by simp [mine, h]
      have b : mine (before ++ [o]) p.name = mine before p.name := by
        simp [mine, List.filter_append, h]
      rw [if_neg (by simpa using h), ih, m, b]

theorem range_getD (xs : List Int) :
    (List.range' 0 xs.length).map (fun j => xs[j]?.getD 0) = xs := by
  refine List.ext_getElem (by simp) fun i h1 h2 => ?_
  simp [h2]

theorem lines_eq {names : List Bytes} {s : Stock} {all : List Got}
    (hn : names = s.products.map (·.name)) : ∀ (os before : List Order),
    (∀ o ∈ os, o.product ∈ names) → (placedFrom names before os).map (lineOf s all) =
      List.zipWith orderLine os ((placedFrom names before os).map (grantAt all))
  | [], _, _ => rfl
  | o :: os, before, known => by
    rw [placedFrom, List.map_cons, List.map_cons, List.zipWith_cons_cons,
      lines_eq hn os _ fun o h => known o (by simp [h])]
    congr 1
    cases hk : index names o.product with
    | none => exact absurd (known o (by simp)) (index_none.mp hk)
    | some k =>
      have : nameAt s k = o.product := by
        have := index_some hk
        rw [hn, List.getElem?_map] at this
        rw [nameAt, this]; rfl
      unfold lineOf
      rw [show nameAt s ((some k).getD 0) = o.product from this]
      rfl

/-! ## The answer -/

theorem reads_iff {stock orders : Bytes} {ps : List Product} {os : List Order} :
    Reads stock orders ps os ↔ (rows stock).mapM stockRow = some ps ∧ (ps.map (·.name)).Nodup ∧
      (rows orders).mapM orderRow = some os ∧ ∀ o ∈ os, o.product ∈ ps.map (·.name) := by
  rw [← each_iff stockRow_iff, ← each_iff orderRow_iff]
  exact ⟨fun h => ⟨h.stock, h.different, h.lines, h.known⟩, fun ⟨a, b, c, d⟩ => ⟨a, b, c, d⟩⟩

/-- **What the tool writes belongs to its input, and it refuses only an input to which no
output belongs.** -/
theorem allocateTexts_report (wholeOnly : Bool) (stock orders : Bytes) :
    match allocateTexts wholeOnly stock orders with
    | .ok out => Report wholeOnly stock orders out
    | .error _ => ¬ ∃ out, Report wholeOnly stock orders out := by
  have hs := readStock_view stock
  unfold allocateTexts
  cases h : readStock stock with
  | error e =>
    rintro ⟨out, ps, os, gs, left, reads, -⟩
    obtain ⟨h1, h2, -⟩ := reads_iff.mp reads
    rw [h, h1] at hs; dsimp only at hs; rw [if_pos h2] at hs; cases hs
  | ok s =>
    rw [h] at hs
    split at hs
    case h_2 => cases hs
    rename_i ps hp
    split at hs
    case isFalse => cases hs
    rename_i different
    have hv : stockView s = ps.map fun p => (p.name, held p.available) := Option.some.inj hs
    have names : s.products.map (·.name) = ps.map (·.name) := by
      have := congrArg (List.map (·.1)) hv
      simpa [stockView, Function.comp_def] using this
    have ho := readOrders_view s (names ▸ different) orders
    rw [names] at ho
    dsimp only
    cases h : readOrders s orders with
    | error e =>
      rintro ⟨out, ps', os, gs, left, reads, -⟩
      obtain ⟨h1, -, h3, h4⟩ := reads_iff.mp reads
      rw [hp] at h1; cases h1
      rw [h, h3] at ho; dsimp only at ho; rw [if_pos h4] at ho; cases ho
    | ok o =>
      rw [h] at ho
      split at ho
      case h_2 => cases ho
      rename_i os hos
      split at ho
      case isFalse => cases ho
      rename_i known
      have read : Read s o ps os := ⟨hv, Option.some.inj ho⟩
      have reads : Reads stock orders ps os := reads_iff.mpr ⟨hp, different, hos, known⟩
      have results := results_eq read wholeOnly
      dsimp only
      cases h : allocateAll wholeOnly s o with
      | error e =>
        rintro ⟨out, ps', os', gs, left, reads', hg, hl, h1, -⟩
        obtain ⟨r1, -, r3, -⟩ := reads_iff.mp reads'
        rw [hp] at r1; cases r1
        rw [hos] at r3; cases r3
        have bad := allocateAll_none h
        rw [results] at bad
        obtain ⟨p, hmem, bad⟩ := List.mem_map.mp bad
        obtain ⟨i, hi, rfl⟩ := List.getElem_of_mem hmem
        have := h1 ps[i] (left[i]'(by omega)) (List.mem_iff_getElem.mpr
          ⟨i, by rw [List.length_zip]; omega, by simp⟩)
        rw [own_result hg] at this
        rw [this] at bad; cases bad
      | ok all =>
        rw [allocateAll_ok.mp h, List.map_map] at results
        have same : all.length = ps.length := by simpa using congrArg List.length results
        have got : ∀ (i : Nat) (hi : i < ps.length), result wholeOnly os ps[i] =
            .ok (all[i]'(by omega)) := by
          intro i hi
          have := congrArg (·[i]?) results
          simp only [List.getElem?_map, List.getElem?_eq_getElem hi,
            List.getElem?_eq_getElem (show i < all.length by omega), Option.map_some,
            Function.comp_apply, Option.some.injEq] at this
          cases hr : result wholeOnly os ps[i] with
          | ok g => rw [hr] at this; exact congrArg _ (Option.some.inj this).symm
          | error e => rw [hr] at this; cases this
        have placed : o.orders = placedFrom (ps.map (·.name)) [] os := congrArg Prod.fst read.orders
        have count : ((placedFrom (ps.map (·.name)) [] os).map (grantAt all)).length = os.length :=
            by
          rw [List.length_map, placedFrom_length]
        refine ⟨ps, os, (placedFrom (ps.map (·.name)) [] os).map (grantAt all), all.map (·.1),
          reads, count, by simpa using same, fun p rest hmem => ?_, ?_⟩
        · obtain ⟨i, hi, e⟩ := List.getElem_of_mem hmem
          rw [List.length_zip, List.length_map] at hi
          have hi' : i < ps.length := by omega
          simp only [List.getElem_zip, List.getElem_map, Prod.mk.injEq] at e
          obtain ⟨rfl, rfl⟩ := e
          have ok := got i hi'
          have hk : index (ps.map (·.name)) ps[i].name = some i :=
            index_getElem different (by simp [hi'])
          have hg : all[i]? = some (all[i]'(by omega)) := List.getElem?_eq_getElem (by omega)
          have grants := own_grants hk hg os []
          have size : all[i].2.1.length = (mine os ps[i].name).length ∧
              all[i].2.2.length = (mine os ps[i].name).length := by
            unfold result batch at ok
            split at ok
            · cases ok
            · have := Firth.Proofs.Inventory.Spec.allocateAll_length (wholeOnly := wholeOnly)
                ps[i].available ((mine os ps[i].name).map (·.quantity))
              rw [← Except.ok.inj ok]
              simpa using this
          rw [show (mine [] ps[i].name).length = 0 from rfl] at grants
          have q := congrArg (List.map (·.quantity)) grants
          have r := congrArg (List.map (·.reason)) grants
          simp only [List.map_map, Function.comp_def] at q r
          rw [own_result count, ok]
          have q' := range_getD all[i].2.1
          have r' := range_getD all[i].2.2
          rw [size.1] at q'
          rw [size.2] at r'
          rw [q, r, q', r']
        · unfold reportOf
          rw [placed, lines_eq names.symm os [] known]
          congr 2
          refine List.ext_getElem? fun i => ?_
          have at_ := congrArg (·[i]?) names
          simp only [List.getElem?_map] at at_
          rw [List.getElem?_zipWith, List.getElem?_zipWith, List.getElem?_map]
          cases h1 : s.products[i]? <;> cases h2 : ps[i]? <;> rw [h1, h2] at at_ <;>
            simp only [Option.map_none, Option.map_some, reduceCtorEq, Option.some.injEq] at at_
          · cases all[i]? with
            | none => rfl
            | some g => simp [leftLine, remainingLine, at_]

/-! ## `main` -/

theorem policyNamed_iff {word : Bytes} {wholeOnly : Bool} : policyNamed word = some wholeOnly ↔
    (word = "partial".toUTF8.toList ∧ wholeOnly = false ∨
      word = "all-or-nothing".toUTF8.toList ∧ wholeOnly = true) := by
  have other : "all-or-nothing".toUTF8.toList ≠ "partial".toUTF8.toList := by
    rw [partialText, wholeText]; decide
  unfold policyNamed
  generalize "partial".toUTF8.toList = first at *
  generalize "all-or-nothing".toUTF8.toList = second at *
  by_cases h1 : word = first
  · rw [if_pos h1]; subst h1; simp [Ne.symm other, eq_comm]
  · rw [if_neg h1]
    by_cases h2 : word = second
    · rw [if_pos h2]; subst h2; simp [other, eq_comm]
    · rw [if_neg h2]; simp [h1, h2]

theorem bytes_append (output : World.Output) (bytes : Bytes) :
    (output ++ bytes).bytes = output.bytes ++ bytes := by simp

/-- **What `main` writes to standard output is what SPEC.md says**: the status and the world
that `mainOf` gives are such as `Printed` allows. -/
theorem mainOf_printed (world : World.State) :
    Printed world [int (mainOf world).1, .world (mainOf world).2] := by
  refine ⟨_, _, rfl, ?_⟩
  unfold mainOf
  split
  · rename_i word file hArgs
    have only : ∀ out, Answer world out → ∃ wholeOnly stock, policyNamed word = some wholeOnly ∧
        world.readFile file = (stock, true) ∧ Report wholeOnly stock world.stdin out := by
      rintro out ⟨word', wholeOnly, file', stock, h, hp, hf, hr⟩
      rw [hArgs] at h; cases h
      exact ⟨wholeOnly, stock, policyNamed_iff.mpr hp, hf, hr⟩
    cases hp : policyNamed word with
    | none =>
      refine ⟨rfl, fun h => absurd (show (1 : Int) = 0 from h) (by decide), fun _ => ⟨rfl, ?_⟩⟩
      rintro ⟨out, h⟩
      obtain ⟨_, _, h, -⟩ := only out h
      rw [hp] at h; cases h
    | some wholeOnly =>
      dsimp only
      unfold withStockFile
      split
      · rename_i stock hf
        have right := allocateTexts_report wholeOnly stock world.stdin
        cases h : allocateTexts wholeOnly stock world.stdin with
        | ok out =>
          rw [h] at right
          exact ⟨rfl, fun _ => ⟨rfl, rfl, out,
            ⟨word, wholeOnly, file, stock, hArgs, policyNamed_iff.mp hp, hf, right⟩, rfl⟩,
            fun h => absurd rfl h⟩
        | error e =>
          rw [h] at right
          refine ⟨rfl, fun h => absurd (show (1 : Int) = 0 from h) (by decide), fun _ => ⟨rfl, ?_⟩⟩
          rintro ⟨out, h⟩
          obtain ⟨w, stock', hp', hf', report⟩ := only out h
          rw [hp] at hp'; cases hp'
          rw [hf] at hf'; cases hf'
          exact right ⟨out, report⟩
      · rename_i stock hf
        refine ⟨rfl, fun h => absurd (show (3 : Int) = 0 from h) (by decide), fun _ => ⟨rfl, ?_⟩⟩
        rintro ⟨out, h⟩
        obtain ⟨_, _, -, hf', -⟩ := only out h
        rw [hf] at hf'; cases hf'
  · rename_i other
    refine ⟨rfl, fun h => absurd (show (2 : Int) = 0 from h) (by decide), fun _ => ⟨rfl, ?_⟩⟩
    rintro ⟨out, word, wholeOnly, file, stock, h, -⟩
    exact other word file h

end

section
open Firth.Interpreter Firth.Logic Firth.Exports.Tools.Inventory
open Firth.Proofs.Tools.ReportSpec

/-! ## One output at most -/

theorem grants_unique : ∀ {os : List Order} {as bs : List Grant} (ps : List Product),
    (∀ o ∈ os, o.product ∈ ps.map (·.name)) → as.length = os.length → bs.length = os.length →
    (∀ p ∈ ps, (own os as p).map (·.2) = (own os bs p).map (·.2)) → as = bs
  | [], [], [], _, _, _, _, _ => rfl
  | o :: os, a :: as, b :: bs, ps, known, h1, h2, h => by
    have same : a = b := by
      obtain ⟨p, hp, he⟩ := List.mem_map.mp (known o (by simp))
      have := h p hp
      simp [own, he] at this; exact this.1
    subst same
    rw [grants_unique (os := os) (as := as) (bs := bs) ps (fun o ho => known o (by simp [ho]))
      (by simpa using h1) (by simpa using h2)]
    intro p hp
    have := h p hp
    simp only [own, List.zip_cons_cons, List.filter_cons] at this ⊢
    split at this <;> simp_all

theorem grants_ext : ∀ {as bs : List Grant}, as.map (·.quantity) = bs.map (·.quantity) →
    as.map (·.reason) = bs.map (·.reason) → as = bs
  | [], [], _, _ => rfl
  | [], _ :: _, h, _ | _ :: _, [], h, _ => by simp at h
  | ⟨q, r⟩ :: as, ⟨q', r'⟩ :: bs, h, h' => by
    simp at h h'; obtain ⟨rfl, h⟩ := h; obtain ⟨rfl, h'⟩ := h'; rw [grants_ext h h']

/-- **At most one output belongs to two texts**, so `Printed` leaves no choice of what is
on standard output. -/
theorem report_unique {wholeOnly : Bool} {stock orders a b : Bytes}
    (ha : Report wholeOnly stock orders a) (hb : Report wholeOnly stock orders b) : a = b := by
  obtain ⟨ps, os, gs, left, reads, hg, hl, h1, rfl⟩ := ha
  obtain ⟨ps', os', gs', left', reads', hg', hl', h2, rfl⟩ := hb
  obtain ⟨r1, -, r3, known⟩ := reads_iff.mp reads
  obtain ⟨r1', -, r3', -⟩ := reads_iff.mp reads'
  rw [r1] at r1'; cases r1'
  rw [r3] at r3'; cases r3'
  have both : ∀ (i : Nat) (hi : i < ps.length), left[i]'(by omega) = left'[i]'(by omega) ∧
      (own os gs ps[i]).map (·.2) = (own os gs' ps[i]).map (·.2) := by
    intro i hi
    have e := h1 ps[i] (left[i]'(by omega)) (List.mem_iff_getElem.mpr
      ⟨i, by rw [List.length_zip]; omega, by simp⟩)
    have e' := h2 ps[i] (left'[i]'(by omega)) (List.mem_iff_getElem.mpr
      ⟨i, by rw [List.length_zip]; omega, by simp⟩)
    rw [own_result hg] at e
    rw [own_result hg', e] at e'
    simp only [Except.ok.injEq, Prod.mk.injEq] at e'
    exact ⟨e'.1, grants_ext (by simpa [Function.comp_def] using e'.2.1)
      (by simpa [Function.comp_def] using e'.2.2)⟩
  have : left = left' := List.ext_getElem (by omega) fun i h _ => (both i (by omega)).1
  have : gs = gs' := grants_unique ps known hg hg' fun p hp => by
    obtain ⟨i, hi, rfl⟩ := List.getElem_of_mem hp
    exact (both i hi).2
  simp_all

theorem answer_unique {world : World.State} {a b : Bytes} (ha : Answer world a)
    (hb : Answer world b) : a = b := by
  obtain ⟨w, p, f, s, h1, h2, h3, h4⟩ := ha
  obtain ⟨w', p', f', s', h1', h2', h3', h4'⟩ := hb
  rw [h1] at h1'; cases h1'
  rw [h3] at h3'; cases h3'
  rw [← policyNamed_iff] at h2 h2'
  rw [h2] at h2'; cases h2'
  exact report_unique h4 h4'

/-- **`Printed` leaves no choice** of whether the status is 0, nor of what is on standard
output. -/
theorem printed_unique {world a b : World.State} {s t : Int}
    (ha : Printed world [int s, .world a]) (hb : Printed world [int t, .world b]) :
    (s = 0 ↔ t = 0) ∧ a.stdout = b.stdout := by
  obtain ⟨_, _, h, -, good, bad⟩ := ha; cases h
  obtain ⟨_, _, h, -, good', bad'⟩ := hb; cases h
  by_cases hs : s = 0 <;> by_cases ht : t = 0
  · obtain ⟨-, -, out, h, e⟩ := good hs
    obtain ⟨-, -, out', h', e'⟩ := good' ht
    exact ⟨by simp [hs, ht], by rw [e, e', answer_unique h h']⟩
  · obtain ⟨-, -, out, h, -⟩ := good hs; exact absurd ⟨out, h⟩ (bad' ht).2
  · obtain ⟨-, -, out, h, -⟩ := good' ht; exact absurd ⟨out, h⟩ (bad hs).2
  · exact ⟨by simp [hs, ht], by rw [(bad hs).1, (bad' ht).1]⟩

end

end Firth.Proofs.Tools.Inventory
