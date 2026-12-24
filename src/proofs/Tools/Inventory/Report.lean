import proofs.Tools.Inventory.Batches
import proofs.Tools.ReportSpec

/-!
# How `inventory` writes its report

What `report-of` leaves is `reportOf`, in the terms of `ReportSpec`: a line for each order,
with the grant that stands at the order's place in its batch, and a line for each product.
-/

namespace Firth.Proofs.Tools.Inventory
section
open Firth.Proofs.Stdlib.Decimal (showOf digits)
open Firth.Proofs.Tools.ReportSpec (decimal)

theorem loop_eq (bytes : ByteArray) (i : Nat) (r : List UInt8) (h : i ≤ bytes.size) :
    ByteArray.toList.loop bytes i r = r.reverse ++ bytes.data.toList.drop i := by
  have hs : bytes.size = bytes.data.toList.length := Array.length_toList.symm
  induction hk : bytes.size - i generalizing i r with
  | zero =>
    unfold ByteArray.toList.loop
    rw [if_neg (by omega), List.drop_of_length_le (by omega), List.append_nil]
  | succ k ih =>
    unfold ByteArray.toList.loop
    have hlt : i < bytes.size := by omega
    rw [if_pos hlt, ih (i + 1) _ hlt (by omega), List.drop_eq_getElem_cons (i := i) (by omega)]
    have : bytes.get! i = bytes.data.toList[i]'(by omega) := by
      have hi : i < bytes.data.size := hlt
      show bytes.data[i]! = _
      rw [getElem!_pos bytes.data i hi, Array.getElem_toList]
    simp [this]

theorem toList_eq (bytes : ByteArray) : bytes.toList = bytes.data.toList := by
  unfold ByteArray.toList; rw [loop_eq _ _ _ (Nat.zero_le _)]; simp

theorem utf8_append (s t : String) :
    (s ++ t).toUTF8.toList = s.toUTF8.toList ++ t.toUTF8.toList := by
  simp [toList_eq, String.toUTF8_eq_toByteArray]

theorem digit_utf8 (d : Nat) (h : d < 10) :
    (String.singleton d.digitChar).toUTF8.toList = [UInt8.ofNat (48 + d)] := by
  revert h; revert d; decide +kernel

theorem digits_repr (m : Nat) : digits m = (Nat.repr m).toUTF8.toList := by
  induction m using Nat.strongRecOn with
  | _ m ih =>
  rw [digits]
  split
  · rename_i h
    have : Nat.repr m = String.singleton m.digitChar := by
      rw [Nat.repr, Nat.toDigits_of_lt_base h]; rfl
    rw [this, digit_utf8 m h, Nat.mod_eq_of_lt h]; rfl
  · rename_i h
    have : Nat.repr m = Nat.repr (m / 10) ++ String.singleton (m % 10).digitChar := by
      rw [Nat.repr, Nat.repr, Nat.toDigits_of_base_le (by omega) (by omega)]
      simp [String.ofList_append]
    rw [this, utf8_append, digit_utf8 _ (by omega), ih _ (by omega)]

theorem showOf_eq (n : Int) : showOf n = decimal n := by
  unfold showOf decimal
  cases n with
  | ofNat m =>
    rw [if_neg (by simp)]
    exact digits_repr m
  | negSucc m =>
    rw [if_pos (Int.negSucc_lt_zero m)]
    show 45 :: digits (m + 1) = ("-" ++ Nat.repr (m + 1)).toUTF8.toList
    rw [utf8_append, ← digits_repr, show "-".toUTF8.toList = [45] by decide +kernel]; rfl

end

section
open Firth.Interpreter Firth.Logic Firth.MapModel Firth.Exports.Tools.Inventory
open Firth.Proofs.Inventory (Spec.allocateAll Spec.allocateOne Host.reasonName)
open Firth.Proofs.Stdlib.Decimal (showOf)
open Firth.Proofs.Tools.ReportSpec (Grant Order Product orderLine remainingLine)
open Firth.Proofs.Tools.Batch (grantsOf allocation)

/-! ## The report -/

/-- The bytes of a reason's name. -/
def reasonBytes (code : Int) : Bytes := ((Host.reasonName code).getD "").toUTF8.toList

theorem reason_word {code : Int} (h : 0 ≤ code ∧ code ≤ 3) :
    Call "reason-word" [.literal (Batch.reason code)] [text (reasonBytes code)] 30 30 :=
  fun below => by
    have : code = 0 ∨ code = 1 ∨ code = 2 ∨ code = 3 := by omega
    have r0 : reasonBytes 0 = [102, 117, 108, 102, 105, 108, 108, 101, 100] := by decide +kernel
    have r1 : reasonBytes 1 = [112, 97, 114, 116, 105, 97, 108] := by decide +kernel
    have r2 : reasonBytes 2 = [111, 117, 116, 45, 111, 102, 45, 115, 116, 111, 99, 107] := by
      decide +kernel
    have r3 : reasonBytes 3 = [105, 110, 115, 117, 102, 102, 105, 99, 105, 101, 110, 116, 45, 115,
        116, 111, 99, 107] := by
      decide +kernel
    rcases this with rfl | rfl | rfl | rfl
    · rw [r0]; simp only [Batch.reason]; data_chain [«reason-word».entry]
    · rw [r1]; simp only [Batch.reason]; data_chain [«reason-word».entry]
    · rw [r2]; simp only [Batch.reason]; data_chain [«reason-word».entry]
    · rw [r3]; simp only [Batch.reason]; data_chain [«reason-word».entry]

/-- What is so of an allocation of `n` orders. -/
structure GotOk (n : Nat) (g : Got) : Prop where
  left : InInt64 g.1
  amounts : g.2.1.length = n
  reasons : g.2.2.length = n
  small : ∀ a ∈ g.2.1, InInt64 a
  named : ∀ r ∈ g.2.2, 0 ≤ r ∧ r ≤ 3

theorem gotOk_allocateAll (wholeOnly : Bool) {quantities : List Int}
    (hq : ∀ q ∈ quantities, 1 ≤ q ∧ q ≤ 1000000) {available : Int}
    (h : 0 ≤ available ∧ available ≤ 1000000) :
    GotOk quantities.length (Spec.allocateAll wholeOnly available quantities) := by
  induction quantities generalizing available with
  | nil =>
    exact ⟨by simp only [Spec.allocateAll, InInt64]; omega, rfl, rfl, fun _ h => (by cases h),
      fun _ h => (by cases h)⟩
  | cons q rest ih =>
    have hq1 := hq q (by simp)
    have one : 0 ≤ (Spec.allocateOne wholeOnly available q).1 ∧
        (Spec.allocateOne wholeOnly available q).1 ≤ 1000000 ∧
        0 ≤ (Spec.allocateOne wholeOnly available q).2.1 ∧
        (Spec.allocateOne wholeOnly available q).2.1 ≤ 1000000 ∧
        0 ≤ (Spec.allocateOne wholeOnly available q).2.2 ∧
        (Spec.allocateOne wholeOnly available q).2.2 ≤ 3 := by
      unfold Spec.allocateOne
      dsimp only
      refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩ <;> repeat' split
      all_goals omega
    have later := ih (fun x hx => hq x (by simp [hx])) ⟨one.1, one.2.1⟩
    simp only [Spec.allocateAll]
    refine ⟨later.left, by simp [later.amounts], by simp [later.reasons], fun a ha => ?_, fun r hr
        => ?_⟩
    · rcases List.mem_cons.mp ha with rfl | ha
      · simp only [InInt64]; omega
      · exact later.small a ha
    · rcases List.mem_cons.mp hr with rfl | hr
      · exact ⟨one.2.2.2.2.1, one.2.2.2.2.2⟩
      · exact later.named r hr

theorem got_ok {wholeOnly : Bool} {p : Good} {b : Batch} {g : Got}
    (same : b.quantities.length = b.ids.length)
    (h : allocateProduct wholeOnly p b = .ok g) : GotOk b.ids.length g := by
  unfold allocateProduct at h
  split at h
  · rename_i got hb
    cases h
    unfold BatchSpec.batch at hb
    split at hb
    · cases hb
    · rename_i none
      cases hb
      obtain ⟨⟨h0, h1, -, hq⟩, -⟩ := BatchSpec.blame_none.mp none
      exact same ▸ gotOk_allocateAll wholeOnly hq ⟨h0, h1⟩
  · cases h

/-- The grant for an order, which `allocate-all` has put at the order's place. -/
def grantAt (all : List Got) (p : Placed) : Grant :=
  let got := all[p.product]?.getD (0, [], [])
  ⟨got.2.1[p.place]?.getD 0, got.2.2[p.place]?.getD 0⟩

/-- The order that a placed order stands for, but for its quantity. -/
def nameAt (s : Stock) (product : Nat) : Bytes := (s.products[product]?.map (·.name)).getD []

/-- `order ID PRODUCT ALLOCATED REASON` -/
def lineOf (s : Stock) (all : List Got) (p : Placed) : Bytes :=
  orderLine ⟨p.id, nameAt s p.product, 0⟩ (grantAt all p)

/-- `remaining PRODUCT LEFT` -/
def leftLine (p : Good) (g : Got) : Bytes := remainingLine ⟨p.name, p.available⟩ g.1

theorem orderText : "order ".toUTF8.toList = [111, 114, 100, 101, 114, 32] := by decide +kernel
theorem remainingText : "remaining ".toUTF8.toList =
    [114, 101, 109, 97, 105, 110, 105, 110, 103, 32] := by decide +kernel

/-- The allocations answer the stock and the orders. -/
structure AllOk (s : Stock) (o : Orders) (all : List Got) : Prop where
  same : all.length = s.products.length
  placed : ∀ p ∈ o.orders, ∃ g n, all[p.product]? = some g ∧ GotOk n g ∧ p.place < n
  left : ∀ g ∈ all, InInt64 g.1

theorem add_order_line {s : Stock} {o : Orders} {all : List Got} (ok : AllOk s o all)
    {p : Placed} (hp : p ∈ o.orders) (report : Bytes) :
    Call "add-order-line" [.literal (.seq (.named "Allocation") (all.map gotLiteral)),
        .literal s.literal, .literal p.literal, text report]
      [text (report ++ lineOf s all p)] 1000 1000 := fun below => by
  obtain ⟨g, n, hg, gok, place⟩ := ok.placed p hp
  have hi : p.product < s.products.length := ok.same ▸ (List.getElem?_eq_some_iff.mp hg).1
  have h1 : p.place < g.2.1.length := gok.amounts ▸ place
  have h2 : p.place < g.2.2.length := gok.reasons ▸ place
  have got : (all.map gotLiteral)[p.product]? =
      some (.node "Allocation" 0 [.int g.1, .seq (.named "Grant") (grantsOf g.2.1 g.2.2)]) := by
    rw [List.getElem?_map, hg]; rfl
  have grant : (grantsOf g.2.1 g.2.2)[p.place]? = some (.node "Grant" 0
      [.int g.2.1[p.place], Batch.reason g.2.2[p.place]]) := by
    simp [grantsOf, List.getElem?_zipWith, h1, h2, Batch.grant]
  have product : (s.products.map (·.literal))[p.product]? = some (.node "Product" 0
      [.text s.products[p.product].name, .int s.products[p.product].available,
        .int s.products[p.product].line]) := by
    rw [List.getElem?_map, List.getElem?_eq_getElem hi]; rfl
  have shown := show_call (gok.small _ (List.getElem_mem h1))
  have word := reason_word (gok.named _ (List.getElem_mem h2))
  have value : lineOf s all p = [111, 114, 100, 101, 114, 32] ++ p.id ++ [32] ++
      s.products[p.product].name ++ [32] ++ showOf g.2.1[p.place] ++ [32] ++
      reasonBytes g.2.2[p.place] ++ [10] := by
    rw [lineOf, orderLine, orderText]
    simp [nameAt, grantAt, hg, hi, h1, h2, showOf_eq, reasonBytes]
  rw [value]
  have hs : s.literal = .node "Stock" 0 [.seq (.named "Product") (s.products.map (·.literal)),
    Logic.Map.literal names s.places] := rfl
  rw [hs]
  simp only [Placed.literal]
  data_chain [«add-order-line».entry, shown _, word _]
  all_goals simp only [List.cons_append, List.nil_append, List.append_assoc]
  rfl

theorem remaining_line (p : Good) {g : Got} (h : InInt64 g.1) :
    Call "remaining-line" [.literal (gotLiteral g), .literal p.literal] [text (leftLine p g)]
      900 900 := fun below => by
  have shown := show_call h
  have value : leftLine p g = [114, 101, 109, 97, 105, 110, 105, 110, 103, 32] ++ p.name ++ [32] ++
      showOf g.1 ++ [10] := by
    rw [leftLine, remainingLine, remainingText, showOf_eq]
  rw [value]
  simp only [Good.literal, gotLiteral, allocation]
  data_chain [«remaining-line».entry, shown _]

/-- `report-of` -/
def reportOf (s : Stock) (o : Orders) (all : List Got) : Bytes :=
  (o.orders.map (lineOf s all)).flatten ++ (List.zipWith leftLine s.products all).flatten

theorem line_words : Seq.ZipWords dictionary (.named "Product") (.named "Allocation") .text
    ⟨"seq.zip-with[@Product,@Allocation,Text]", "seq.cut..std!!sequence[@Product]",
      "seq.range", "seq.push-range..std!!sequence", "seq.map[Int,Text]",
      "seq.fold[Int,Seq(Text)]", "seq.fold-from..std!!sequence[Int,Seq(Text)]"⟩ :=
  ⟨⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩⟩

theorem report_of {s : Stock} {o : Orders} {all : List Got} (ok : AllOk s o all)
    (hs : s.products.length < 2 ^ 63) (ho : o.orders.length < 2 ^ 63) :
    Call "report-of" [.literal (.seq (.named "Allocation") (all.map gotLiteral)),
        .literal o.literal, .literal s.literal] [text (reportOf s o all)]
      (250 + 1050 * o.orders.length + 1050 * s.products.length)
      (250 + 1050 * o.orders.length + 1050 * s.products.length) := fun below => by
  have hp : (s.products.map (·.literal)).length = s.products.length := List.length_map ..
  have hl : (o.orders.map (·.literal)).length = o.orders.length := List.length_map ..
  have orders := fun {usage} => fold_states (element := .named "Order") rfl
    (name := "seq.fold[@Order,Text]") (self := "seq.fold-from..std!!sequence[@Order,Text]") rfl rfl
    (f := ((Program.cons (.push (.literal s.literal)) .empty).append
      (.cons (.push (.literal (.seq (.named "Allocation") (all.map gotLiteral)))) .empty)).append
      (.cons .swap <| .cons .swap <| .cons (.word "add-order-line") .empty)) (usage := usage)
    (xs := o.orders.map (·.literal)) (by simp only [InInt64]; omega)
    (fun i => text ((o.orders.take i).map (lineOf s all)).flatten) (steps := 1004) (cost := 1004)
    (by
      intro i x hx below
      simp only [List.getElem?_map, Option.map_eq_some_iff] at hx
      obtain ⟨p, hx, rfl⟩ := hx
      have line := add_order_line ok (List.mem_of_getElem? hx)
        ((o.orders.take i).map (lineOf s all)).flatten
      simp only [List.take_add_one, hx, Option.toList_some, List.map_append, List.map_cons,
        List.map_nil, List.flatten_append, List.flatten_cons, List.flatten_nil, List.append_nil,
        List.cons_append, List.nil_append, Program.append]
      data_chain [line _])
  have lines := fun {usage} below => Seq.zip_call (decls := types) (dictionary := dictionary)
    rfl rfl rfl line_words (f := .cons (.word "remaining-line") .empty) (usage := usage)
    (xs := s.products.map (·.literal)) (ys := all.map gotLiteral)
    (zs := (List.zipWith leftLine s.products all).map .text)
    (by omega) (by simp [ok.same]) (by simp [ok.same])
    (by intro z hz; obtain ⟨t, -, rfl⟩ := List.mem_map.mp hz; rfl) (steps := 900) (cost := 900)
    (by
      intro i x y z hx hy hz below
      simp only [List.getElem?_map, Option.map_eq_some_iff, List.getElem?_zipWith_eq_some]
          at hx hy hz
      obtain ⟨p, hp, rfl⟩ := hx
      obtain ⟨g, hg, rfl⟩ := hy
      obtain ⟨t, ⟨p', g', hp', hg', rfl⟩, rfl⟩ := hz
      rw [hp] at hp'; rw [hg] at hg'; cases hp'; cases hg'
      exact remaining_line p (ok.left g (List.mem_of_getElem? hg)) below) below
  have count : ((List.zipWith leftLine s.products all).map Literal.text).length = s.products.length
      := by
    simp [ok.same]
  have join := fun {usage} => fold_states (element := .text) rfl
    (name := "seq.fold[Text,Text]") (self := "seq.fold-from..std!!sequence[Text,Text]") rfl rfl
    (f := .cons (.prim (.text .concat)) .empty) (usage := usage)
    (xs := (List.zipWith leftLine s.products all).map .text) (by simp only [InInt64]; omega)
    (fun i => text ((o.orders.map (lineOf s all)).flatten ++
      ((List.zipWith leftLine s.products all).take i).flatten)) (steps := 1) (cost := 1)
    (by
      intro i x hx below
      simp only [List.getElem?_map, Option.map_eq_some_iff] at hx
      obtain ⟨t, hx, rfl⟩ := hx
      simp only [List.take_add_one, hx, Option.toList_some, List.flatten_append, List.flatten_cons,
        List.flatten_nil, List.append_nil, ← List.append_assoc, List.cons_append, List.nil_append]
      data_chain)
  rw [hp] at lines
  simp only [hl, List.take_zero, List.map_nil, List.flatten_nil, List.take_length] at orders
  simp only [count, List.take_zero, List.flatten_nil, List.append_nil,
    List.take_of_length_le (show (List.zipWith leftLine s.products all).length ≤ s.products.length
        by simp; omega)] at join
  have hS : s.literal = .node "Stock" 0 [.seq (.named "Product") (s.products.map (·.literal)),
    Logic.Map.literal names s.places] := rfl
  rw [hS] at orders ⊢
  simp only [Orders.literal, reportOf]
  data_chain [«report-of».entry, orders _, lines _, join _]

end

end Firth.Proofs.Tools.Inventory
