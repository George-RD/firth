import proofs.Stdlib.SequenceWords

/-!
Checks beside `SequenceWords.lean`. The exported words run on known numbers, with the
expected values written by hand, and the costs are compared with the proved bounds. For
each word, a version with a planted fault leaves an answer that its contract's property
refuses. Each rule is used with a quotation that reads a field of a record, and the
contracts, `try-fold` and `zip-with` with one that does arithmetic that can fault: a premise
that asked about every value of the element's type would leave both out.
-/

namespace Firth.Proofs.Stdlib.SequenceWordsCheck
open Firth.Interpreter Firth.Logic
open Firth.Exports.Stdlib.Sequence Firth.Proofs.Stdlib.SequenceWords

private def outcome (dictionary : Dictionary) (program : Program) (stack : Stack) :
    Option (Literal × Nat × Nat) :=
  match run gamma dictionary defaultCosts 100000 { stack, program } with
  | .terminal ⟨[.literal left], _⟩ steps cost => some (left, steps, cost)
  | _ => none

private def list (values : List Int) : Literal := .seq .int (values.map .int)

/-- `[ prim + ]`, `[ prim - ]`, `[ 2 prim * ]` and `[ 3 prim < ]`. -/
private def add : Program := .cons (.prim (.int .add)) .empty
private def sub : Program := .cons (.prim (.int .sub)) .empty
private def double : Program := .cons (.lit (.int 2)) <| .cons (.prim (.int .mul)) .empty
private def small : Program := .cons (.lit (.int 3)) <| .cons (.prim (.cmp .lt)) .empty

private def foldOf (f : Program) (start : Int) (xs : List Int) : Option Literal :=
  (outcome dictionary «seq.fold[Int,Int]».body [quoted f, int start, ints xs]).map (·.1)
private def mapOf (f : Program) (xs : List Int) : Option Literal :=
  (outcome dictionary «seq.map[Int,Int]».body [quoted f, ints xs]).map (·.1)
private def filterOf (f : Program) (xs : List Int) : Option Literal :=
  (outcome dictionary «seq.filter[Int]».body [quoted f, ints xs]).map (·.1)
private def findOf (f : Program) (xs : List Int) : Option Literal :=
  (outcome dictionary «seq.find[Int]».body [quoted f, ints xs]).map (·.1)

#guard foldOf add 10 [1, 2, 3] == some (.int 16)
#guard foldOf sub 10 [1, 2, 3] == some (.int 4)
#guard foldOf add 10 [] == some (.int 10)
#guard mapOf double [3, 1, 2] == some (list [6, 2, 4])
#guard mapOf double [] == some (list [])
#guard filterOf small [3, 1, 4, 1, 5, 2] == some (list [1, 1, 2])
#guard filterOf small [3, 4] == some (list [])
#guard findOf small [3, 2, 1] == some (.node "Option(Int)" 0 [.int 2])
#guard findOf small [3, 4] == some (.node "Option(Int)" 1 [])

/-- `range` from `start` up to `stop`. -/
private def rangeOf (start stop : Int) : Option Literal :=
  (outcome dictionary «seq.range».body [int stop, int start]).map (·.1)
#guard rangeOf 0 3 == some (list [0, 1, 2])
#guard rangeOf (-1) 3 == some (list [-1, 0, 1, 2])
#guard rangeOf 4 3 == some (list [])

/-! The bodies that `SequenceLogic.lean` has a rule for and no contract. -/

example : «seq.range».body = Seq.range "seq.push-range..std!!sequence" := rfl
example : «seq.push-range..std!!sequence».body = Seq.pushRange "seq.push-range..std!!sequence" :=
  rfl
example : «seq.cut..std!!sequence[Int]».body = Seq.cut .int := rfl

/-! ## The bounds -/

private def within (program : Program) (stack : Stack) (steps cost : Nat) : Bool :=
  (outcome dictionary program stack).any fun (_, s, c) => s ≤ steps ∧ c ≤ cost

#guard [[], [1], [3, 1, 4, 1, 5, 9, 2, 6], List.replicate 50 0].all fun xs =>
  within «seq.fold[Int,Int]».body [quoted add, int 0, ints xs]
      (foldContract.steps ⟨xs, 0, add, (· + ·), 1, 1⟩)
      (foldContract.cost ⟨xs, 0, add, (· + ·), 1, 1⟩) &&
    within «seq.map[Int,Int]».body [quoted double, ints xs]
      (mapContract.steps ⟨xs, double, (· * 2), 2, 2⟩)
      (mapContract.cost ⟨xs, double, (· * 2), 2, 2⟩) &&
    within «seq.filter[Int]».body [quoted small, ints xs]
      (filterContract.steps ⟨xs, small, (· < 3), 2, 2⟩)
      (filterContract.cost ⟨xs, small, (· < 3), 2, 2⟩) &&
    within «seq.find[Int]».body [quoted small, ints xs]
      (findContract.steps ⟨xs, small, (· < 3), 2, 2⟩)
      (findContract.cost ⟨xs, small, (· < 3), 2, 2⟩)

/-! ## Quotations that the contracts take -/

/-- `[ 100 prim * ]` faults on the largest numbers. -/
private def cents : Program := .cons (.lit (.int 100)) <| .cons (.prim (.int .mul)) .empty

/-- `[ 10 prim * 50 prim < ]` -/
private def few : Program :=
  .cons (.lit (.int 10)) <| .cons (.prim (.int .mul)) <| .cons (.lit (.int 50)) <|
  .cons (.prim (.cmp .lt)) .empty

private abbrev Small (xs : List Int) : Prop := ∀ x ∈ xs, 0 ≤ x ∧ x ≤ 1000000

example (xs : List Int) (hLength : xs.length < 2 ^ 63) (small : Small xs) :
    mapContract.pre ⟨xs, cents, (· * 100), 2, 2⟩ := by
  refine ⟨hLength, fun x hx below => ?_⟩
  have := small x hx
  simp only [cents, List.cons_append, List.nil_append]
  data_chain

private theorem few_right {xs : List Int} (small : Small xs) :
    TestArgs.Right ⟨xs, few, fun x => decide (x * 10 < 50), 4, 4⟩ := by
  intro x hx below
  have := small x hx
  simp only [few, List.cons_append, List.nil_append]
  data_chain

example (xs : List Int) (hLength : xs.length < 2 ^ 63) (small : Small xs) :
    filterContract.pre ⟨xs, few, fun x => decide (x * 10 < 50), 4, 4⟩ ∧
      findContract.pre ⟨xs, few, fun x => decide (x * 10 < 50), 4, 4⟩ :=
  ⟨⟨hLength, few_right small⟩,
    ⟨hLength, fun _ x hx _ => few_right small x (List.mem_of_getElem? hx)⟩⟩

/-- `[ locals { n } { 100 n prim div 10 prim > } ]`, which faults on 0, finds 5 before it
comes to the 0. -/
private def overTen : Program :=
  .cons (.lit (.int 100)) <| .cons .swap <| .cons (.prim (.int .div)) <|
  .cons (.lit (.int 10)) <| .cons (.prim (.cmp .gt)) .empty

#guard findOf overTen [50, 5, 0] == some (.node "Option(Int)" 0 [.int 5])
example : findContract.pre ⟨[50, 5, 0], overTen, fun x => decide (100 / x > 10), 5, 5⟩ := by
  refine ⟨by decide, fun i x hx before below => ?_⟩
  match i with
  | 0 | 1 =>
    cases hx
    simp only [overTen, List.cons_append, List.nil_append]
    data_chain
  | 2 => exact absurd (before 5 (by simp)) (by decide)
  | i + 3 => cases hx

/-- `[ prim + ]`, whose sums are all `Int`s here though not for all integers. -/
example : foldContract.pre ⟨[2 ^ 62, 2 ^ 61, 5], 1, add, fun s x => x + s, 1, 1⟩ := by
  refine ⟨by decide, fun i x hx below => ?_⟩
  match i with
  | 0 | 1 | 2 =>
    cases hx
    simp only [add, FoldArgs.state, List.cons_append, List.nil_append, List.take, List.foldl]
    data_chain
  | i + 3 => cases hx

/-! ## Records

`record Card { suit:Text rank:Int }`, in any program that has the words' bodies. -/

section Records

private def cards : Decls := [
  ⟨"Card", [⟨"pack", [("suit", .text), ("rank", .int)]⟩]⟩,
  ⟨"Option(Card)", [⟨"some", [("value", .named "Card")]⟩, ⟨"none", []⟩]⟩,
  ⟨"Result(Int,Text)", [⟨"ok", [("value", .int)]⟩, ⟨"error", [("value", .text)]⟩]⟩]

private def card (c : List UInt8 × Int) : Literal := .node "Card" 0 [.text c.1, .int c.2]
private abbrev hand (cs : List (List UInt8 × Int)) : Value :=
  .literal (.seq (.named "Card") (cs.map card))

private theorem fields : cards.fields? "Card" 0 = some [.text, .int] := rfl

/-- `[ Card.rank ]` and `[ Card.rank 3 prim < ]`. -/
private def getRank : Program := .cons (.prim (.node (.get 1) "Card" 0)) .empty
private def low : Program :=
  .cons (.prim (.node (.get 1) "Card" 0)) <| .cons (.lit (.int 3)) <|
  .cons (.prim (.cmp .lt)) .empty

private def rank : Literal → Int
  | .node _ _ [_, .int rank] => rank
  | _ => 0
private def isLow (x : Literal) : Bool := decide (rank x < 3)

variable {words : Dictionary}

private theorem low_right (cs : List (List UInt8 × Int)) : ∀ x ∈ cs.map card,
    Callback (standardGamma cards) words low [.literal x] [.literal (.bool (isLow x))] 3 3 := by
  intro x hx below
  obtain ⟨c, -, rfl⟩ := List.mem_map.mp hx
  have := fields
  simp only [low, isLow, rank, card, List.cons_append, List.nil_append]
  data_chain

private theorem low_at (cs : List (List UInt8 × Int)) {before : Nat → Prop} :
    ∀ (i : Nat) x, (cs.map card)[i]? = some x → before i →
      Callback (standardGamma cards) words low [.literal x] [.literal (.bool (isLow x))] 3 3 :=
  fun _ x hx _ => low_right cs x (List.mem_of_getElem? hx)

private theorem typed (cs : List (List UInt8 × Int)) :
    ∀ x ∈ cs.map card, x.dataType = .named "Card" := by
  intro x hx
  obtain ⟨c, -, rfl⟩ := List.mem_map.mp hx
  rfl

variable {fromType foldType anyType indexType : WordType}

example {fold from_ : String}
    (hFold : words fold = some ⟨foldType, Fold.fold from_⟩)
    (hFrom : words from_ = some ⟨fromType, Fold.foldFrom (.named "Card") from_⟩)
    (cs : List (List UInt8 × Int)) (h : InInt64 (cs.map card).length) (below : Stack) :
    ∃ s c, RunsWithin (standardGamma cards) words defaultCosts (Seq.filter (.named "Card") fold)
        (.quotation low .many :: hand cs :: below)
        (.literal (.seq (.named "Card") ((cs.map card).filter isLow)) :: below) s c ∧
      RunsWithin (standardGamma cards) words defaultCosts (Seq.map .int fold)
        (.quotation getRank .many :: hand cs :: below)
        (.literal (.seq .int (cs.map (.int ·.2))) :: below) s c := by
  refine ⟨_, _, (Seq.filter_rule rfl hFold hFrom h (typed cs) (low_right cs) below).weaken
      (Nat.le_add_right _ _) (Nat.le_add_right _ _),
    (Seq.map_rule (steps := 1) (cost := 1) rfl rfl hFold hFrom h (by simp)
      (by intro y hy; obtain ⟨_, -, rfl⟩ := List.mem_map.mp hy; rfl) ?_
      below).weaken (Nat.le_add_left _ _) (Nat.le_add_left _ _)⟩
  intro i x y hx hy below
  simp only [List.getElem?_map, Option.map_eq_some_iff] at hx hy
  obtain ⟨c, hc, rfl⟩ := hx
  obtain ⟨c', hc', rfl⟩ := hy
  cases hc.symm.trans hc'
  have := fields
  simp only [getRank, card, List.cons_append, List.nil_append]
  data_chain

example {any index : String}
    (hAny : words any = some ⟨anyType, Seq.any (.named "Card") index⟩)
    (hIndex : words index = some ⟨indexType, Seq.indexFrom (.named "Card") index⟩)
    (cs : List (List UInt8 × Int)) (h : InInt64 (cs.map card).length) (below : Stack) :
    ∃ s c, RunsWithin (standardGamma cards) words defaultCosts
        (Seq.find (.named "Card") "Option(Card)" index) (.quotation low .many :: hand cs :: below)
        (.literal (Seq.optional "Option(Card)" ((cs.map card).find? isLow)) :: below) s c ∧
      RunsWithin (standardGamma cards) words defaultCosts (Seq.any (.named "Card") index)
        (.quotation low .many :: hand cs :: below)
        (.literal (.bool ((cs.map card).any isLow)) :: below) s c ∧
      RunsWithin (standardGamma cards) words defaultCosts (Seq.all any)
        (.quotation low .many :: hand cs :: below)
        (.literal (.bool ((cs.map card).all isLow)) :: below) s c :=
  ⟨_, _, (Seq.find_rule rfl rfl rfl hIndex h (typed cs) (low_at cs) below).weaken
      (Nat.le_add_right _ _) (Nat.le_add_right _ _),
    (Seq.any_rule rfl hIndex h (low_at cs) below).weaken
      (Nat.le_trans (Nat.le_add_right _ _) (Nat.le_add_left _ _))
      (Nat.le_trans (Nat.le_add_right _ _) (Nat.le_add_left _ _)),
    (Seq.all_rule rfl hAny hIndex h (low_at cs) below).weaken
      (Nat.le_trans (Nat.le_add_left _ _) (Nat.le_add_left _ _))
      (Nat.le_trans (Nat.le_add_left _ _) (Nat.le_add_left _ _))⟩

/-- `[ drop Card.rank prim + Result.ok ]` adds up the ranks, and `[ swap Card.rank prim + ]`
adds a rank to a number. Both fault where the sum is no `Int`. -/
private def addRank : Program :=
  .cons .drop <| .cons (.prim (.node (.get 1) "Card" 0)) <| .cons (.prim (.int .add)) <|
  .cons (.prim (.node .make "Result(Int,Text)" 0)) .empty
private def plusRank : Program :=
  .cons .swap <| .cons (.prim (.node (.get 1) "Card" 0)) <| .cons (.prim (.int .add)) .empty

private abbrev Low (cs : List (List UInt8 × Int)) : Prop := ∀ c ∈ cs, 0 ≤ c.2 ∧ c.2 ≤ 1000

example {self : String}
    (hSelf : words self = some ⟨foldType, Seq.tryFoldFrom (.named "Card") "Result(Int,Text)" self⟩)
    (cs : List (List UInt8 × Int)) (h : cs.length < 2 ^ 40) (ranks : Low cs) (below : Stack) :
    ∃ s c, RunsWithin (standardGamma cards) words defaultCosts (Fold.fold self)
      (.quotation addRank .many :: int 0 :: hand cs :: below)
      (.literal (Seq.outcome (ε := List UInt8) "Result(Int,Text)" .int .text
        (Seq.tryAll (fun _ s x => .ok (s + rank x)) 0 0 (cs.map card))) :: below) s c := by
  refine ⟨_, _, Seq.try_fold_rule (steps := 4) (cost := 4) (xs := cs.map card) (s := 0)
    (state := .int) (error := .text) rfl hSelf rfl rfl rfl
    (by simp only [InInt64, List.length_map]; omega) (fun _ => rfl) (fun _ => rfl)
    (step := fun _ s x => .ok (s + rank x)) (invariant := fun i s => 0 ≤ s ∧ s ≤ 1000 * i) ?_
    (by simp) below⟩
  intro i x s hx hs
  have hi : i < cs.length := by
    simpa using (List.getElem?_eq_some_iff.mp hx).1
  simp only [List.getElem?_map, Option.map_eq_some_iff] at hx
  obtain ⟨c, hc, rfl⟩ := hx
  have := ranks c (List.mem_of_getElem? hc)
  constructor
  · intro below
    have := fields
    have ok : cards.fields? "Result(Int,Text)" 0 = some [.int] := rfl
    simp only [addRank, card, rank, Seq.outcome, List.cons_append, List.nil_append]
    data_chain
  · rintro s' h
    cases h
    simp only [card, rank]
    omega

example {n : Seq.ZipNames} (zip : Seq.ZipWords words (.named "Card") .int .int n)
    (cs : List (List UInt8 × Int)) (h : cs.length < 2 ^ 63) (ranks : Low cs) (below : Stack) :
    ∃ s c, RunsWithin (standardGamma cards) words defaultCosts (.cons (.word n.zip) .empty)
      (.quotation plusRank .many :: ints (cs.map fun _ => 7) :: hand cs :: below)
      (ints (cs.map (7 + ·.2)) :: below) s c := by
  refine ⟨_, _, Seq.zip_call (steps := 3) (cost := 3) rfl rfl rfl zip (by simpa using h) (by simp)
    (by simp) (by intro y hy; obtain ⟨_, -, rfl⟩ := List.mem_map.mp hy; rfl) ?_ below⟩
  intro i x y z hx hy hz below
  simp only [List.getElem?_map, Option.map_eq_some_iff] at hx hy hz
  obtain ⟨c, hc, rfl⟩ := hx
  obtain ⟨_, ⟨_, -, rfl⟩, rfl⟩ := hy
  obtain ⟨_, ⟨c', hc', rfl⟩, rfl⟩ := hz
  cases hc.symm.trans hc'
  have := ranks c (List.mem_of_getElem? hc)
  have := fields
  simp only [plusRank, card, List.cons_append, List.nil_append]
  data_chain

end Records

/-! ## Planted faults

For each word, a version of the program that leaves a wrong answer, which the contract's
property refuses. -/

/-- The programs with another body for `word`. -/
private def with_ (word : String) (body : Program) : Dictionary := fun name =>
  if name = word then (dictionary name).map ({ · with body }) else dictionary name

/-- A fold that begins at the second element. -/
private def late (from_ : String) : Program :=
  .cons (.roll 2) <| .cons (.lit (.int 1)) <| .cons (.roll 3) <| .cons (.roll 3) <|
  .cons (.word from_) .empty

private def lateSum := late "seq.fold-from..std!!sequence[Int,Int]"
#guard (outcome dictionary lateSum [quoted add, int 10, ints [1, 2]]).any (·.1 == .int 12)
example : ¬ foldContract.property ⟨[1, 2], 10, add, fun s x => x + s, 1, 1⟩ [int 12] := by
  rintro ⟨state, h0, step, h⟩
  have h1 := step 0 1 rfl
  have h2 := step 1 2 rfl
  simp only [List.length_cons, List.length_nil, List.cons.injEq, Value.literal.injEq,
    Literal.int.injEq, and_true] at h
  simp only [Nat.zero_add, Nat.reduceAdd] at h0 h1 h2 h
  omega

private def lateFold : Dictionary :=
  with_ "seq.fold[Int,Seq(Int)]" (late "seq.fold-from..std!!sequence[Int,Seq(Int)]")

#guard (outcome lateFold «seq.map[Int,Int]».body [quoted double, ints [1, 2]]).any
  (·.1 == list [4])
example : ¬ mapContract.property ⟨[1, 2], double, (· * 2), 2, 2⟩ [ints [4]] := by
  rintro ⟨ys, h, length, -⟩
  have h : [Literal.int 4] = ys.map Literal.int := by simpa using h
  have := congrArg List.length h
  rw [List.length_map, length] at this
  exact absurd this (by decide)

private theorem ints_inj {xs ys : List Int} (h : [ints xs] = [ints ys]) : xs = ys := by
  simp only [List.cons.injEq, Value.literal.injEq, Literal.seq.injEq, and_true, true_and] at h
  exact List.map_inj_right (fun _ _ h => Literal.int.inj h) |>.mp h

#guard (outcome lateFold «seq.filter[Int]».body [quoted small, ints [1, 2]]).any
  (·.1 == list [2])
example : ¬ filterContract.property ⟨[1, 2], small, (· < 3), 2, 2⟩ [ints [2]] := by
  rintro ⟨kept, h, right⟩
  cases ints_inj h
  exact absurd (right.all 1 rfl) (by decide)

/-- A search that always stops at the first element. -/
private def first : Dictionary := with_ "seq.index-from..std!!sequence[Int]"
  (.cons .drop <| .cons .drop <| .cons .drop <| .cons (.lit (.int 0)) .empty)

#guard (outcome first «seq.find[Int]».body [quoted small, ints [3, 1]]).any
  (·.1 == .node "Option(Int)" 0 [.int 3])
example : ¬ findContract.property ⟨[3, 1], small, (· < 3), 2, 2⟩
    [.literal (.node "Option(Int)" 0 [.int 3])] := by
  rintro ⟨found, h, right⟩
  cases found with
  | none => simp [Seq.optional] at h
  | some x =>
    obtain rfl : 3 = x := by simpa [Seq.optional] using h
    exact absurd right.1 (by decide)

-- Another order, one element twice, and one that the test does not hold of.
example : ¬ Filtered (· < 3) [1, 2] [2, 1] := fun h => absurd h.order (by decide)
example : ¬ Filtered (· < 3) [1, 2] [1, 1, 2] := fun h => absurd h.order (by decide)
example : ¬ Filtered (· < 3) [1, 4] [1, 4] := fun h => absurd (h.only 4 (by decide)) (by decide)

-- The second such element, and `none` where there is one.
example : ¬ Found (· < 3) [2, 1] (some 1) := by
  rintro ⟨-, before, after, h, none⟩
  cases before with
  | nil => cases h
  | cons b before =>
    injection h with h
    subst h
    exact absurd (none 2 List.mem_cons_self) (by decide)
example : ¬ Found (· < 3) [4, 1] none := fun h => absurd (h 1 (by decide)) (by decide)

end Firth.Proofs.Stdlib.SequenceWordsCheck
