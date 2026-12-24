import proofs.Tools.Inventory.Orders

/-!
# How `inventory` allocates its batches

What `allocate-all` leaves is `allocateAll`: what `BatchSpec.batch` says of each product's
batch, or the problem to report when a batch is refused.
-/

namespace Firth.Proofs.Tools.Inventory
open Firth.Interpreter Firth.Logic Firth.MapModel Firth.Exports.Tools.Inventory
open Firth.Logic.Seq (outcome)
open Firth.Proofs.Stdlib.Decimal (showOf)
open Firth.Proofs.Tools.BatchSpec (Blame batch blame first repeats)
open Firth.Proofs.Tools.Batch (batchSteps batchCost pairs policy grantsOf allocation)

/-! ## A fold by its states -/

/-- A `fold` whose state after `i` elements is `state i`. -/
theorem fold_states {element : DataType} (known : element.declared types = true)
    {name self : String} {type₁ type₂ : WordType}
    (hFold : dictionary name = some ⟨type₁, Fold.fold self⟩)
    (hSelf : dictionary self = some ⟨type₂, Fold.foldFrom element self⟩)
    {f : Program} {usage : Usage} {xs : List Literal} (hLength : InInt64 xs.length)
    (state : Nat → Value) {steps cost : Nat}
    (hStep : ∀ (i : Nat) x, xs[i]? = some x →
      Callback gamma dictionary f [.literal x, state i] [state (i + 1)] steps cost) :
    Call name [.quotation f usage, state 0, .literal (.seq element xs)] [state xs.length]
      (20 + (32 + steps) * xs.length) (20 + (32 + cost) * xs.length) := fun below => by
  have all := Seq.fold_states known hSelf hLength (usage := usage) (state := state) hStep below
  exact (all.word hFold).weaken (by omega)
    (by have := Nat.mul_le_mul_right xs.length (show 29 + cost ≤ 32 + cost by omega); omega)

/-! ## One batch -/

/-- `rank` -/
def Problem.rank (p : Problem) : Nat := 2 * p.code + p.source

/-- `problem.first` -/
def Problem.first (a b : Problem) : Problem :=
  if (if a.rank = b.rank then decide (b.line < a.line) else decide (b.rank < a.rank)) then b else a

theorem problem_rank (p : Problem) :
    Call "problem.rank..examples!tools!inventory!problem" [.literal p.literal] [int p.rank]
      40 40 := fun below => by
  obtain ⟨code, source, line, what⟩ := p
  match code, source with
  | 0, 0 | 0, 1 | 1, 0 | 1, 1 | 2, 0 | 2, 1 =>
    simp only [Problem.literal, Problem.rank]
    data_chain [«problem.rank..examples!tools!inventory!problem».entry]

theorem problem_first (a b : Problem) :
    Call "problem.first" [.literal b.literal, .literal a.literal] [.literal (a.first b).literal]
      200 200 := fun below => by
  have ra := problem_rank a
  have rb := problem_rank b
  have ha : a.literal = .node "Problem" 0 [.node "Code" a.code [], .node "Source" a.source [],
    .int a.line, .text a.what] := rfl
  have hb : b.literal = .node "Problem" 0 [.node "Code" b.code [], .node "Source" b.source [],
    .int b.line, .text b.what] := rfl
  by_cases same : (a.rank : Int) = b.rank
  · by_cases less : b.line < a.line
    · rw [show a.first b = b by simp [Problem.first, Int.ofNat_inj.mp same, less], ha, hb]
      rw [ha] at ra; rw [hb] at rb
      data_chain [«problem.first».entry, ra _, rb _]
    · rw [show a.first b = a by simp [Problem.first, Int.ofNat_inj.mp same, less], ha, hb]
      rw [ha] at ra; rw [hb] at rb
      data_chain [«problem.first».entry, ra _, rb _]
  · have other : ¬ a.rank = b.rank := fun h => same (congrArg _ h)
    by_cases less : b.rank < a.rank
    · rw [show a.first b = b by simp [Problem.first, other, less], ha, hb]
      rw [ha] at ra; rw [hb] at rb
      data_chain [«problem.first».entry, ra _, rb _]
    · rw [show a.first b = a by simp [Problem.first, other, less], ha, hb]
      rw [ha] at ra; rw [hb] at rb
      data_chain [«problem.first».entry, ra _, rb _]

/-- `explain` -/
def explain (p : Good) (b : Batch) : Blame → Problem
  | .available => ⟨1, 0, p.line, "available must be 0 to 1000000".toUTF8.toList⟩
  | .quantity i => ⟨1, 1, b.lines[i]?.getD 0, "quantity must be 1 to 1000000".toUTF8.toList⟩
  | .tooMany i => ⟨1, 1, b.lines[i]?.getD 0, "more than 64 orders for this product".toUTF8.toList⟩
  | .repeated i j => ⟨2, 1, b.lines[j]?.getD 0,
      "order ID repeats line ".toUTF8.toList ++ showOf (b.lines[i]?.getD 0)⟩

theorem availableText : "available must be 0 to 1000000".toUTF8.toList =
    [97, 118, 97, 105, 108, 97, 98, 108, 101, 32, 109, 117, 115, 116, 32, 98, 101, 32, 48, 32, 116,
        111, 32, 49, 48, 48, 48, 48, 48, 48] := by decide +kernel
theorem quantityText : "quantity must be 1 to 1000000".toUTF8.toList =
    [113, 117, 97, 110, 116, 105, 116, 121, 32, 109, 117, 115, 116, 32, 98, 101, 32, 49, 32, 116,
        111, 32, 49, 48, 48, 48, 48, 48, 48] := by decide +kernel
theorem manyText : "more than 64 orders for this product".toUTF8.toList =
    [109, 111, 114, 101, 32, 116, 104, 97, 110, 32, 54, 52, 32, 111, 114, 100, 101, 114, 115, 32,
        102, 111, 114, 32, 116, 104, 105, 115, 32, 112, 114, 111, 100, 117, 99, 116] := by
            decide +kernel
theorem repeatsText : "order ID repeats line ".toUTF8.toList =
    [111, 114, 100, 101, 114, 32, 73, 68, 32, 114, 101, 112, 101, 97, 116, 115, 32, 108, 105, 110,
        101, 32] := by decide +kernel

theorem line_of {b : Batch} {i : Nat} (h : i < b.lines.length) :
    Call "line-of" [int i, .literal b.literal] [int (b.lines[i]?.getD 0)] 10 10 := fun below => by
  have item : (b.lines.map Literal.int)[i]? = some (.int (b.lines[i]?.getD 0)) := by simp [h]
  simp only [Batch.literal]
  data_chain [«line-of».entry]

/-- The orders that are to blame are orders of the batch. -/
def Within (n : Nat) : Blame → Prop
  | .available => True
  | .quantity i | .tooMany i => i < n
  | .repeated i j => i < n ∧ j < n

theorem blame_within {available : Int} {ids : List Bytes} {quantities : List Int}
    (h : ids.length = quantities.length) {b : Blame}
    (hb : blame available ids quantities = some b) : Within ids.length b := by
  unfold blame at hb
  split at hb
  · cases hb; trivial
  · split at hb
    · rename_i i hi
      have := (BatchSpec.first_eq_some.mp hi).1
      cases hb
      split <;> exact h ▸ this
    · split at hb
      · rename_i j hj
        obtain ⟨i, hi, rfl⟩ := Option.map_eq_some_iff.mp hb
        have := (BatchSpec.first_eq_some.mp hj).1
        have := (BatchSpec.first_eq_some.mp hi).1
        exact ⟨by omega, by omega⟩
      · cases hb

theorem explain_call {p : Good} {b : Batch} {r : Blame} (h : Within b.lines.length r)
    (small : ∀ l ∈ b.lines, InInt64 l) :
    Call "explain" [.literal b.literal, .literal p.literal, .literal (Batch.refusal r)]
      [.literal (explain p b r).literal] 900 900 := fun below => by
  have hp : p.literal = .node "Product" 0 [.text p.name, .int p.available, .int p.line] := rfl
  have hb : b.literal = .node "Batch" 0 [.seq .text (b.ids.map .text),
    .seq .int (b.quantities.map .int), .seq .int (b.lines.map .int)] := rfl
  cases r with
  | available =>
    simp only [explain, Problem.literal, Batch.refusal, availableText, hp]
    data_chain [«explain».entry]
  | quantity i =>
    have line := line_of h
    simp only [explain, Problem.literal, Batch.refusal, quantityText]
    data_chain [«explain».entry, line _]
  | tooMany i =>
    have line := line_of h
    simp only [explain, Problem.literal, Batch.refusal, manyText]
    data_chain [«explain».entry, line _]
  | repeated i j =>
    have line := line_of h.1
    have line' := line_of h.2
    have hi : b.lines[i]?.getD 0 = b.lines[i]'h.1 := by simp [h.1]
    have shown := show_call (small _ (List.getElem_mem h.1))
    rw [← hi] at shown
    simp only [explain, Problem.literal, Batch.refusal, repeatsText, Batch.repeatValue]
    generalize b.lines[i]?.getD 0 = first at *
    generalize b.lines[j]?.getD 0 = second at *
    data_chain [«explain».entry, line _, line' _, shown _]

/-! ## All batches -/

/-- What a batch comes to: what is left, the amounts and the reasons. -/
abbrev Got := Int × List Int × List Int

def gotLiteral (g : Got) : Literal := allocation g.1 (grantsOf g.2.1 g.2.2)

/-- `allocate-product` -/
def allocateProduct (wholeOnly : Bool) (p : Good) (b : Batch) : Except Problem Got :=
  match batch p.available wholeOnly b.ids b.quantities with
  | .ok got => .ok got
  | .error r => .error (explain p b r)

abbrev gotOrProblem : Except Problem Got → Literal :=
  outcome "Result(@Allocation,@Problem)" gotLiteral (·.literal)

/-- What is so of a batch of at most `n` orders. -/
structure Batch.Ok (n : Nat) (b : Batch) : Prop where
  size : b.ids.length ≤ n
  quantities : b.quantities.length = b.ids.length
  lines : b.lines.length = b.ids.length
  small : ∀ l ∈ b.lines, InInt64 l

theorem batch_mono {m n : Nat} (h : m ≤ n) : batchSteps m ≤ batchSteps n ∧ batchCost m ≤ batchCost
    n := by
  have : pairs m ≤ pairs n := by
    rw [Batch.pairs_eq, Batch.pairs_eq]
    exact Nat.div_le_div_right (Nat.mul_le_mul h (by omega))
  simp only [batchSteps, batchCost]; omega

theorem allocate_product (wholeOnly : Bool) (p : Good) {b : Batch} {n : Nat} (hn : n < 2 ^ 63)
    (ok : b.Ok n) :
    Call "allocate-product" [.literal (policy wholeOnly), .literal b.literal, .literal p.literal]
      [.literal (gotOrProblem (allocateProduct wholeOnly p b))]
      (1000 + batchSteps n) (1000 + batchCost n) := fun below => by
  have size := ok.size
  have call := fun below => ((Batch.allocate_contract.imported batch_types batch_words)
    ⟨p.available, wholeOnly, b.ids, b.quantities⟩ below
      ⟨ok.quantities.symm, by have := ok.quantities; simp only; omega⟩).word «batch.allocate».entry
  have mono := batch_mono (m := b.quantities.length) (by rw [ok.quantities]; exact ok.size)
  simp only [Batch.allocateContract, Batch.quantitiesValue, Batch.idsValue, List.cons_append,
    List.nil_append] at call
  have hp : p.literal = .node "Product" 0 [.text p.name, .int p.available, .int p.line] := rfl
  have hb : b.literal = .node "Batch" 0 [.seq .text (b.ids.map .text),
    .seq .int (b.quantities.map .int), .seq .int (b.lines.map .int)] := rfl
  unfold allocateProduct
  cases h : batch p.available wholeOnly b.ids b.quantities with
  | ok got =>
    rw [h] at call
    obtain ⟨left, amounts, reasons⟩ := got
    simp only [Batch.resultValue] at call
    simp only [hp, hb, outcome, gotLiteral]
    data_chain [«allocate-product».entry, call _,
      «result.map-error[@Allocation,@Refusal,@Problem]».entry]
  | error r =>
    rw [h] at call
    simp only [Batch.resultValue] at call
    have blamed : blame p.available b.ids b.quantities = some r := by
      unfold batch at h
      split at h
      · cases h; assumption
      · cases h
    have told := explain_call (p := p) (b := b)
      (ok.lines.symm ▸ blame_within ok.quantities.symm blamed) ok.small
    rw [hp, hb] at told
    simp only [hp, hb, outcome]
    data_chain [«allocate-product».entry, call _,
      «result.map-error[@Allocation,@Refusal,@Problem]».entry, told _]

/-- `gather` -/
def gather : Except Problem (List Got) → Except Problem Got → Except Problem (List Got)
  | .ok done, .ok got => .ok (done ++ [got])
  | .ok _, .error b => .error b
  | .error a, .ok _ => .error a
  | .error a, .error b => .error (a.first b)

abbrev allOrProblem : Except Problem (List Got) → Literal :=
  outcome "Result(Seq(@Allocation),@Problem)"
      (fun all => .seq (.named "Allocation") (all.map gotLiteral))
    (·.literal)

theorem gather_call (all : Except Problem (List Got)) (one : Except Problem Got) :
    Call "gather" [.literal (gotOrProblem one), .literal (allOrProblem all)]
      [.literal (allOrProblem (gather all one))] 300 300 := fun below => by
  cases all with
  | ok done =>
    cases one with
    | ok got =>
      have : (gotLiteral got).dataType = .named "Allocation" := rfl
      simp only [outcome, gather, List.map_append, List.map_cons, List.map_nil]
      data_chain [«gather».entry, «result.map[@Allocation,Seq(@Allocation),@Problem]».entry]
    | error b =>
      simp only [outcome, gather]
      data_chain [«gather».entry, «result.map[@Allocation,Seq(@Allocation),@Problem]».entry]
  | error a =>
    cases one with
    | ok got =>
      simp only [outcome, gather]
      data_chain [«gather».entry]
    | error b =>
      have first := problem_first a b
      simp only [outcome, gather]
      data_chain [«gather».entry, first _]

/-- `allocate-all` -/
def allocateAll (wholeOnly : Bool) (s : Stock) (o : Orders) : Except Problem (List Got) :=
  (List.zipWith (allocateProduct wholeOnly) s.products o.batches).foldl gather (.ok [])

theorem zip_words : Seq.ZipWords dictionary (.named "Product") (.named "Batch")
    (.named "Result(@Allocation,@Problem)")
    ⟨"seq.zip-with[@Product,@Batch,@Result(@Allocation,@Problem)]",
        "seq.cut..std!!sequence[@Product]",
      "seq.range", "seq.push-range..std!!sequence", "seq.map[Int,@Result(@Allocation,@Problem)]",
      "seq.fold[Int,Seq(@Result(@Allocation,@Problem))]",
      "seq.fold-from..std!!sequence[Int,Seq(@Result(@Allocation,@Problem))]"⟩ :=
  ⟨⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩⟩

theorem allocate_all (wholeOnly : Bool) {s : Stock} {o : Orders} {n : Nat} (hn : n < 2 ^ 63)
    (hs : s.products.length < 2 ^ 63) (same : o.batches.length = s.products.length)
    (ok : ∀ b ∈ o.batches, b.Ok n) :
    Call "allocate-all" [.literal o.literal, .literal s.literal, .literal (policy wholeOnly)]
      [.literal (allOrProblem (allocateAll wholeOnly s o))]
      (200 + (1500 + batchSteps n) * s.products.length)
      (200 + (1500 + batchCost n) * s.products.length) := fun below => by
  have hSize : (s.products.map (·.literal)).length = s.products.length := List.length_map ..
  have zip := fun {usage} below => Seq.zip_call (decls := types) (dictionary := dictionary) rfl rfl
      rfl zip_words
    (f := (Program.cons (.push (.literal (policy wholeOnly))) .empty).append
      (.cons (.word "allocate-product") .empty)) (usage := usage)
    (xs := s.products.map (·.literal)) (ys := o.batches.map (·.literal))
    (zs := (List.zipWith (allocateProduct wholeOnly) s.products o.batches).map gotOrProblem)
    (by omega) (by simp [same]) (by simp [same])
    (by
      intro z hz
      obtain ⟨r, -, rfl⟩ := List.mem_map.mp hz
      cases r <;> rfl)
    (steps := 1001 + batchSteps n) (cost := 1001 + batchCost n)
    (by
      intro i x y z hx hy hz below
      simp only [List.getElem?_map, Option.map_eq_some_iff, List.getElem?_zipWith_eq_some]
          at hx hy hz
      obtain ⟨p, hp, rfl⟩ := hx
      obtain ⟨b, hb, rfl⟩ := hy
      obtain ⟨r, ⟨p', b', hp', hb', rfl⟩, rfl⟩ := hz
      rw [hp] at hp'; rw [hb] at hb'; cases hp'; cases hb'
      have call := allocate_product wholeOnly p hn (ok b (List.mem_of_getElem? hb))
      simp only [List.cons_append, List.nil_append, Program.append]
      data_chain [call _]) below
  generalize hr : List.zipWith (allocateProduct wholeOnly) s.products o.batches = results at zip
  have count : results.length = s.products.length := by rw [← hr]; simp [same]
  have count' : (results.map gotOrProblem).length = s.products.length := by simp [count]
  have fold := fun {usage} => fold_states (element := .named "Result(@Allocation,@Problem)") rfl
    (name := "seq.fold[@Result(@Allocation,@Problem),@Result(Seq(@Allocation),@Problem)]")
    (self := "seq.fold-from..std!!sequence[@Result(@Allocation,@Problem),@Result(Seq(@Allocation),@Problem)]")
    rfl rfl (f := .cons (.word "gather") .empty) (usage := usage)
    (xs := results.map gotOrProblem) (by simp only [InInt64]; omega)
    (fun i => .literal (allOrProblem ((results.take i).foldl gather (.ok []))))
    (steps := 300) (cost := 300)
    (by
      intro i x hx below
      simp only [List.getElem?_map, Option.map_eq_some_iff] at hx
      obtain ⟨r, hr, rfl⟩ := hx
      simp only [List.take_add_one, hr, List.foldl_append]
      exact gather_call _ r below)
  rw [hSize] at zip
  simp only [count', List.take_zero, List.foldl_nil, outcome, List.map_nil,
    List.take_of_length_le (Nat.le_of_eq count)] at fold
  have value : allocateAll wholeOnly s o = results.foldl gather (.ok []) := by rw [← hr]; rfl
  rw [value]
  have e1 : (1500 + batchSteps n) * s.products.length = (85 + (1001 + batchSteps n)) *
      s.products.length +
      (32 + 300) * s.products.length + 82 * s.products.length := by
    rw [← Nat.add_mul, ← Nat.add_mul]; congr 1; omega
  have e2 : (1500 + batchCost n) * s.products.length = (85 + (1001 + batchCost n)) *
      s.products.length +
      (32 + 300) * s.products.length + 82 * s.products.length := by
    rw [← Nat.add_mul, ← Nat.add_mul]; congr 1; omega
  have hS : s.literal = .node "Stock" 0 [.seq (.named "Product") (s.products.map (·.literal)),
    Logic.Map.literal names s.places] := rfl
  rw [hS]
  simp only [Orders.literal]
  data_chain [«allocate-all».entry, zip _, fold _]

end Firth.Proofs.Tools.Inventory
