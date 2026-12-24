import Firth.SeqLogic

/-!
# The rules for the words of a sequence

`map`, `filter`, `find`, `any?`, `all?`, `try-fold` and `range` of `stdlib/sequence.firth`, and
`zip-with` of two sequences of one length, for every type of element and in every program
that has their bodies. As in `Firth.SeqLogic`, each body is written as a function of what two
instances differ in, and an exported instance meets the premises by `rfl`.
`SequenceWordsCheck.lean` checks that for `range` and what it calls; no export has `any?`,
`all?`, `try-fold` or `zip-with` yet.

The rules for a fold, `map`, `zip-with` and `try-fold` name what the callback does with the
element at each place. `filter`'s names what the test says of each element, and those of
`find`, `any?` and `all?` what it says up to the element that decides. None says anything of a
callback that faults on an element it is given.
-/

namespace Firth.Logic
open Firth.Interpreter

namespace Seq

abbrev int (value : Int) : Value := .literal (.int value)
abbrev bool (value : Bool) : Value := .literal (.bool value)
abbrev items (element : DataType) (xs : List Literal) : Value := .literal (.seq element xs)

/-! ## The bodies -/

def map (result : DataType) (fold : String) : Program :=
  .cons .swap <| .cons (.prim (.seq .empty result)) <| .cons (.roll 2) <| .cons .quote <|
  .cons (.quotation (.cons (.roll 2) <| .cons (.quotation (.cons .call .empty)) <| .cons .dip <|
    .cons .swap <| .cons (.prim (.seq .push result)) .empty)) <|
  .cons .compose <| .cons (.word fold) .empty

def filter (element : DataType) (fold : String) : Program :=
  .cons .swap <| .cons (.prim (.seq .empty element)) <| .cons (.roll 2) <| .cons .quote <|
  .cons (.quotation (keep element)) <| .cons .compose <| .cons (.word fold) .empty
where
  /-- What each element does, with the test above it. -/
  keep (element : DataType) : Program :=
    .cons (.pick 1) <| .cons .swap <| .cons (.roll 3) <| .cons (.roll 3) <|
    .cons (.quotation (.cons (.quotation (.cons .call .empty)) <| .cons .dip .empty)) <|
    .cons .dip <| .cons (.roll 2) <|
    .cons (.quotation (.cons .swap <| .cons .swap <| .cons (.prim (.seq .push element)) .empty)) <|
    .cons (.quotation (.cons .drop .empty)) <| .cons .ifThenElse .empty

def pushRange (self : String) : Program :=
  .cons (.pick 1) <| .cons (.pick 1) <| .cons (.prim (.cmp .lt)) <|
  .cons (.quotation (.cons (.roll 2) <| .cons (.pick 2) <| .cons (.prim (.seq .push .int)) <|
    .cons (.roll 2) <| .cons (.lit (.int 1)) <| .cons (.prim (.int .add)) <| .cons (.roll 2) <|
    .cons (.word self) .empty)) <|
  .cons (.quotation (.cons .drop <| .cons .drop .empty)) <| .cons .ifThenElse .empty

def range (pushRange : String) : Program :=
  .cons (.quotation (.cons (.quotation (.cons (.prim (.seq .empty .int)) .empty)) <|
    .cons .dip .empty)) <|
  .cons .dip <| .cons .swap <| .cons .swap <| .cons (.word pushRange) .empty

def cut (element : DataType) : Program :=
  .cons .dup <| .cons (.lit (.int 0)) <| .cons (.prim (.cmp .lt)) <|
  .cons (.quotation (.cons .drop <| .cons .drop <| .cons (.lit (.int 0)) .empty)) <|
  .cons (.quotation (.cons .dup <| .cons (.pick 2) <| .cons (.prim (.seq .len element)) <|
    .cons (.prim (.cmp .lt)) <| .cons (.quotation (.cons .swap <| .cons .drop .empty)) <|
    .cons (.quotation (.cons .drop <| .cons (.prim (.seq .len element)) .empty)) <|
    .cons .ifThenElse .empty)) <|
  .cons .ifThenElse .empty

/-- `cut` is of the first sequence, `map` from `Int`. -/
def zipWith (first second : DataType) (cut range map : String) : Program :=
  .cons (.lit (.int 0)) <| .cons (.pick 3) <| .cons (.pick 3) <|
  .cons (.prim (.seq .len second)) <| .cons (.word cut) <| .cons (.word range) <|
  .cons (.roll 3) <| .cons .quote <| .cons (.roll 3) <| .cons .quote <| .cons .compose <|
  .cons (.roll 2) <| .cons .quote <| .cons .compose <|
  .cons (.quotation (.cons (.roll 2) <| .cons (.pick 3) <| .cons (.prim (.seq .at first)) <|
    .cons (.roll 2) <| .cons (.roll 3) <| .cons (.prim (.seq .at second)) <| .cons (.roll 2) <|
    .cons .call .empty)) <|
  .cons .compose <| .cons (.word map) .empty

def indexFrom (element : DataType) (self : String) : Program :=
  .cons (.pick 1) <| .cons (.pick 3) <| .cons (.prim (.seq .len element)) <|
  .cons (.prim (.cmp .lt)) <|
  .cons (.quotation (.cons (.pick 2) <| .cons (.pick 2) <| .cons (.prim (.seq .at element)) <|
    .cons (.pick 1) <| .cons (.roll 4) <| .cons (.roll 4) <| .cons (.roll 4) <|
    .cons (.quotation (.cons (.quotation (.cons (.quotation (.cons .call .empty)) <|
      .cons .dip .empty)) <| .cons .dip .empty)) <|
    .cons .dip <| .cons (.roll 3) <|
    .cons (.quotation (.cons .drop <| .cons .swap <| .cons .drop .empty)) <|
    .cons (.quotation (.cons (.roll 2) <| .cons (.roll 2) <| .cons (.lit (.int 1)) <|
      .cons (.prim (.int .add)) <| .cons (.roll 2) <| .cons (.word self) .empty)) <|
    .cons .ifThenElse .empty)) <|
  .cons (.quotation (.cons .drop <| .cons .swap <| .cons .drop .empty)) <|
  .cons .ifThenElse .empty

/-- `option` is the name of `Option T`. -/
def find (element : DataType) (option indexFrom : String) : Program :=
  .cons (.pick 1) <| .cons (.lit (.int 0)) <| .cons (.roll 2) <| .cons (.roll 3) <|
  .cons (.quotation (.cons (.word indexFrom) .empty)) <| .cons .dip <| .cons (.pick 1) <|
  .cons (.pick 1) <| .cons (.prim (.seq .len element)) <| .cons (.prim (.cmp .lt)) <|
  .cons (.quotation (.cons .swap <| .cons (.prim (.seq .at element)) <|
    .cons (.prim (.node .make option 0)) .empty)) <|
  .cons (.quotation (.cons .drop <| .cons .drop <| .cons (.prim (.node .make option 1)) .empty)) <|
  .cons .ifThenElse .empty

def any (element : DataType) (indexFrom : String) : Program :=
  .cons (.pick 1) <| .cons (.lit (.int 0)) <| .cons (.roll 2) <| .cons (.roll 3) <|
  .cons (.quotation (.cons (.word indexFrom) .empty)) <| .cons .dip <|
  .cons (.prim (.seq .len element)) <| .cons (.prim (.cmp .lt)) .empty

def all (any : String) : Program :=
  .cons .swap <| .cons .swap <| .cons .quote <|
  .cons (.quotation (.cons .call <| .cons (.prim (.bool .not)) .empty)) <| .cons .compose <|
  .cons (.word any) <| .cons (.prim (.bool .not)) .empty

def tryFold (from_ : String) : Program := Fold.fold from_

/-- `result` is the name of `Result U E`. -/
def tryFoldFrom (element : DataType) (result self : String) : Program :=
  .cons (.pick 2) <| .cons (.pick 4) <| .cons (.prim (.seq .len element)) <|
  .cons (.prim (.cmp .lt)) <|
  .cons (.quotation (.cons .swap <| .cons (.pick 3) <| .cons (.pick 3) <|
    .cons (.prim (.seq .at element)) <| .cons (.pick 3) <| .cons (.pick 3) <| .cons (.roll 6) <|
    .cons (.roll 6) <| .cons (.roll 6) <|
    .cons (under (.cons .call .empty)) <| .cons .dip <|
    .cons (under (.cons .dup .empty)) <| .cons .dip <|
    .cons (under (.cons (.prim (.caseOf result)) .empty)) <| .cons .dip <|
    .cons (.lit (.int 1)) <| .cons .swap <|
    .cons (.quotation (.cons .swap <| .cons (.quotation (.cons .swap <|
      .cons (.quotation (.cons (.prim (.cmp .lt)) .empty)) <| .cons .dip .empty)) <|
      .cons .dip .empty)) <|
    .cons .dip <| .cons (.roll 3) <|
    .cons (.quotation (
      .cons (under (.cons (.prim (.node (.get 0) result 0)) .empty)) <|
      .cons .dip <| .cons (.roll 2) <| .cons (.roll 2) <| .cons (.lit (.int 1)) <|
      .cons (.prim (.int .add)) <| .cons (.roll 3) <| .cons (.roll 3) <|
      .cons (.word self) .empty)) <|
    .cons (.quotation (.cons .drop <| .cons .drop <| .cons .drop <|
      .cons (.prim (.node (.get 0) result 1)) <| .cons (.prim (.node .make result 1)) .empty)) <|
    .cons .ifThenElse .empty)) <|
  .cons (.quotation (.cons .drop <| .cons .swap <| .cons .drop <| .cons .swap <| .cons .drop <|
    .cons (.prim (.node .make result 0)) .empty)) <|
  .cons .ifThenElse .empty
where
  /-- `program` under the two values on top. -/
  under (program : Program) : Atom :=
    .quotation (.cons (.quotation (.cons (.quotation program) <| .cons .dip .empty)) <|
      .cons .dip .empty)

/-! ## A fold by its states -/

section Rules
variable {decls : Decls} {dictionary : Dictionary} {element : DataType}

/-- `fold-from` at place `i`, where `state i` is what the fold has after `i` elements. -/
theorem fold_from_states (known : element.declared decls = true) {from_ : String}
    {fromType : WordType}
    (hFrom : dictionary from_ = some { type := fromType, body := Fold.foldFrom element from_ })
    {f : Program} {usage : Usage} {xs : List Literal} (hLength : InInt64 xs.length)
    {state : Nat → Value} {steps cost : Nat}
    (hStep : ∀ (i : Nat) x, xs[i]? = some x →
      Callback (standardGamma decls) dictionary f [.literal x, state i] [state (i + 1)] steps cost) :
    ∀ (left i : Nat), i + left = xs.length → ∀ below,
      RunsWithin (standardGamma decls) dictionary defaultCosts (Fold.foldFrom element from_)
        (.quotation f usage :: state i :: int i :: items element xs :: below)
        (state xs.length :: below) (12 + (32 + steps) * left) (12 + (29 + cost) * left)
  | 0, i, hi, below => by
    obtain rfl : i = xs.length := by omega
    data_chain
  | left + 1, i, hi, below => by
    have hLt : i < xs.length := by omega
    have hItem : xs[i]? = some xs[i] := List.getElem?_eq_getElem hLt
    have hCall := hStep i xs[i] hItem
    have later := fold_from_states known hFrom hLength (usage := usage) hStep left (i + 1)
      (by omega) below
    rw [Int.natCast_add] at later
    simp only [InInt64] at hLength
    have s : (32 + steps) * (left + 1) = (32 + steps) * left + (32 + steps) := Nat.mul_succ ..
    have c : (29 + cost) * (left + 1) = (29 + cost) * left + (29 + cost) := Nat.mul_succ ..
    data_chain [later.word hFrom, hCall _]

/-- `fold`, where `state i` is what it has after `i` elements. -/
theorem fold_states (known : element.declared decls = true) {from_ : String} {fromType : WordType}
    (hFrom : dictionary from_ = some { type := fromType, body := Fold.foldFrom element from_ })
    {f : Program} {usage : Usage} {xs : List Literal} (hLength : InInt64 xs.length)
    {state : Nat → Value} {steps cost : Nat}
    (hStep : ∀ (i : Nat) x, xs[i]? = some x →
      Callback (standardGamma decls) dictionary f [.literal x, state i] [state (i + 1)] steps cost)
    (below : Stack) :
    RunsWithin (standardGamma decls) dictionary defaultCosts (Fold.fold from_)
      (.quotation f usage :: state 0 :: items element xs :: below) (state xs.length :: below)
      (17 + (32 + steps) * xs.length) (17 + (29 + cost) * xs.length) := by
  have all := fold_from_states known hFrom hLength (usage := usage) hStep xs.length 0 (by omega) below
  rw [Int.natCast_zero] at all
  data_chain [all.word hFrom]

/-! ## `map` -/

/-- `map` leaves `ys` when the callback makes each of them of the element at its place. -/
theorem map_rule (known : element.declared decls = true) {result : DataType}
    (knownResult : result.declared decls = true) {fold from_ : String}
    {foldType fromType : WordType}
    (hFold : dictionary fold = some { type := foldType, body := Fold.fold from_ })
    (hFrom : dictionary from_ = some { type := fromType, body := Fold.foldFrom element from_ })
    {f : Program} {usage : Usage} {xs ys : List Literal} (hLength : InInt64 xs.length)
    (same : ys.length = xs.length) (typed : ∀ y ∈ ys, y.dataType = result) {steps cost : Nat}
    (hStep : ∀ (i : Nat) x y, xs[i]? = some x → ys[i]? = some y →
      Callback (standardGamma decls) dictionary f [.literal x] [.literal y] steps cost)
    (below : Stack) :
    RunsWithin (standardGamma decls) dictionary defaultCosts (Seq.map result fold)
      (.quotation f usage :: items element xs :: below) (items result ys :: below)
      (29 + (45 + steps) * xs.length) (29 + (42 + cost) * xs.length) := by
  have all := fun {usage'} below => fold_states known hFrom hLength (usage := usage')
    (state := fun i => items result (ys.take i)) (steps := 13 + steps) (cost := 13 + cost)
    (f := (Program.cons (.push (.quotation f usage)) .empty).append (.cons (.roll 2) <|
      .cons (.quotation (.cons .call .empty)) <| .cons .dip <| .cons .swap <|
      .cons (.prim (.seq .push result)) .empty)) ?_ below
  · rw [← same, List.take_length] at all
    simp only [List.take_zero] at all
    rw [← same]
    rw [show 32 + (13 + steps) = 45 + steps by omega, show 29 + (13 + cost) = 42 + cost by omega]
      at all
    data_chain [(all _).word hFold]
  · intro i x hx below
    have hi : i < ys.length := by
      rw [same]; exact (List.getElem?_eq_some_iff.mp hx).1
    have hCall := hStep i x ys[i] hx (List.getElem?_eq_getElem hi)
    have hType := typed ys[i] (List.getElem_mem hi)
    simp only [List.cons_append, List.nil_append, Program.append]
    rw [← List.take_append_getElem hi]
    data_chain [hCall _]

/-! ## `filter` -/

/-- `filter` leaves the elements for which the test holds, in their order. -/
theorem filter_rule (known : element.declared decls = true) {fold from_ : String}
    {foldType fromType : WordType}
    (hFold : dictionary fold = some { type := foldType, body := Fold.fold from_ })
    (hFrom : dictionary from_ = some { type := fromType, body := Fold.foldFrom element from_ })
    {f : Program} {usage : Usage} {xs : List Literal} (hLength : InInt64 xs.length)
    (typed : ∀ x ∈ xs, x.dataType = element) {p : Literal → Bool} {steps cost : Nat}
    (hStep : ∀ x ∈ xs, Callback (standardGamma decls) dictionary f [.literal x] [bool (p x)]
      steps cost) (below : Stack) :
    RunsWithin (standardGamma decls) dictionary defaultCosts (Seq.filter element fold)
      (.quotation f usage :: items element xs :: below) (items element (xs.filter p) :: below)
      (29 + (60 + steps) * xs.length) (29 + (57 + cost) * xs.length) := by
  have all := fun {usage'} below => fold_states known hFrom hLength (usage := usage')
    (state := fun i => items element ((xs.take i).filter p)) (steps := 28 + steps)
    (cost := 28 + cost)
    (f := (Program.cons (.push (.quotation f usage)) .empty).append (Seq.filter.keep element)) ?_ below
  · simp only [List.take_zero, List.filter_nil, List.take_length] at all
    rw [show 32 + (28 + steps) = 60 + steps by omega, show 29 + (28 + cost) = 57 + cost by omega]
      at all
    data_chain [(all _).word hFold]
  · intro i x hx below
    obtain ⟨hi, rfl⟩ := List.getElem?_eq_some_iff.mp hx
    have hCall := hStep xs[i] (List.getElem_mem hi)
    have hType := typed xs[i] (List.getElem_mem hi)
    simp only [List.cons_append, List.nil_append, Program.append, Seq.filter.keep]
    rw [← List.take_append_getElem hi, List.filter_append]
    cases h : p xs[i]
    · rw [h] at hCall
      simp only [List.filter_cons, h, List.filter_nil, Bool.false_eq_true, if_false,
        List.append_nil]
      data_chain [hCall _]
    · rw [h] at hCall
      simp only [List.filter_cons, h, List.filter_nil, if_true]
      data_chain [hCall _]

/-! ## `range` and `zip-with` -/

/-- The numbers from `start` on, `n` of them. -/
def numbers (start : Int) (n : Nat) : List Literal :=
  (List.range n).map fun k : Nat => .int (start + k)

theorem numbers_succ (start : Int) (n : Nat) :
    numbers start (n + 1) = .int start :: numbers (start + 1) n := by
  simp only [numbers, List.range_succ_eq_map, List.map_cons, List.map_map, Int.natCast_zero,
    Int.add_zero]
  congr 1
  refine List.map_congr_left fun k _ => ?_
  show Literal.int (start + ((k + 1 : Nat) : Int)) = .int (start + 1 + k)
  congr 1; omega

theorem push_range_rule {self : String} {type : WordType}
    (hSelf : dictionary self = some { type, body := pushRange self }) {stop : Int}
    (hStop : InInt64 stop) :
    ∀ (left : Nat) (i : Int), InInt64 i → (stop - i).toNat = left → ∀ done below,
      RunsWithin (standardGamma decls) dictionary defaultCosts (pushRange self)
        (int stop :: int i :: items .int done :: below)
        (items .int (done ++ numbers i left) :: below) (10 + 20 * left) (10 + 20 * left)
  | 0, i, _, hi, done, below => by
    rw [numbers, List.range_zero, List.map_nil, List.append_nil]
    data_chain
  | left + 1, i, hInt, hi, done, below => by
    simp only [InInt64] at hStop hInt
    have later := push_range_rule hSelf hStop left (i + 1) (by simp only [InInt64]; omega)
      (by omega) (done ++ [.int i]) below
    rw [numbers_succ]
    rw [List.append_assoc, List.singleton_append] at later
    data_chain [later.word hSelf]

/-- `range` leaves the numbers from `start` up to and without `stop`, and none when `stop`
is not above `start`. -/
theorem range_rule {push : String} {pushType : WordType}
    (hPush : dictionary push = some { type := pushType, body := pushRange push })
    {start stop : Int} (hStart : InInt64 start) (hStop : InInt64 stop) (below : Stack) :
    RunsWithin (standardGamma decls) dictionary defaultCosts (Seq.range push)
      (int stop :: int start :: below)
      (items .int (numbers start (stop - start).toNat) :: below)
      (23 + 20 * (stop - start).toNat) (23 + 20 * (stop - start).toNat) := by
  have all := push_range_rule (decls := decls) hPush hStop _ start hStart rfl [] below
  rw [List.nil_append] at all
  data_chain [all.word hPush]

/-- The names of the words under one instance of `zip-with`. -/
structure ZipNames where
  zip : String
  cut : String
  range : String
  push : String
  map : String
  fold : String
  from_ : String

/-- The dictionary has the body of each. -/
structure ZipWords (dictionary : Dictionary) (first second result : DataType) (n : ZipNames) :
    Prop where
  zip : ∃ type, dictionary n.zip = some ⟨type, zipWith first second n.cut n.range n.map⟩
  cut : ∃ type, dictionary n.cut = some ⟨type, Seq.cut first⟩
  range : ∃ type, dictionary n.range = some ⟨type, Seq.range n.push⟩
  push : ∃ type, dictionary n.push = some ⟨type, pushRange n.push⟩
  map : ∃ type, dictionary n.map = some ⟨type, Seq.map result n.fold⟩
  fold : ∃ type, dictionary n.fold = some ⟨type, Fold.fold n.from_⟩
  from_ : ∃ type, dictionary n.from_ = some ⟨type, Fold.foldFrom .int n.from_⟩

theorem numbers_getElem? {n i : Nat} {x : Literal} (h : (numbers 0 n)[i]? = some x) :
    i < n ∧ x = .int i := by
  simp only [numbers, List.getElem?_map, Option.map_eq_some_iff, Int.zero_add] at h
  obtain ⟨k, hk, rfl⟩ := h
  obtain ⟨hi, rfl⟩ := List.getElem?_eq_some_iff.mp hk
  rw [List.length_range] at hi
  exact ⟨hi, by rw [List.getElem_range]⟩

/-- `zip-with` of two sequences of one length leaves `zs` when the callback makes each of
them of the two elements at its place. -/
theorem zip_call {first second result : DataType} (knownFirst : first.declared decls = true)
    (knownSecond : second.declared decls = true) (knownResult : result.declared decls = true)
    {n : ZipNames} (words : ZipWords dictionary first second result n)
    {f : Program} {usage : Usage} {xs ys zs : List Literal} (hLength : xs.length < 2 ^ 63)
    (sameY : ys.length = xs.length) (sameZ : zs.length = xs.length)
    (typed : ∀ z ∈ zs, z.dataType = result) {steps cost : Nat}
    (hStep : ∀ (i : Nat) x y z, xs[i]? = some x → ys[i]? = some y → zs[i]? = some z →
      Callback (standardGamma decls) dictionary f [.literal y, .literal x] [.literal z] steps cost)
    (below : Stack) :
    RunsWithin (standardGamma decls) dictionary defaultCosts (.cons (.word n.zip) .empty)
      (.quotation f usage :: items second ys :: items first xs :: below)
      (items result zs :: below) (120 + (85 + steps) * xs.length)
      (120 + (85 + cost) * xs.length) := by
  obtain ⟨_, hZip⟩ := words.zip
  obtain ⟨_, hCut⟩ := words.cut
  obtain ⟨_, hRange⟩ := words.range
  obtain ⟨_, hPush⟩ := words.push
  obtain ⟨_, hMap⟩ := words.map
  obtain ⟨_, hFold⟩ := words.fold
  obtain ⟨_, hFrom⟩ := words.from_
  have hx : InInt64 xs.length := by simp only [InInt64]; omega
  have hy : InInt64 ys.length := by rw [sameY]; exact hx
  have cut : ∀ below, RunsWithin (standardGamma decls) dictionary defaultCosts
      (.cons (.word n.cut) .empty) (int xs.length :: items first xs :: below)
      (int xs.length :: below) 16 16 := by
    intro below
    refine RunsWithin.word hCut ?_
    data_chain
  have numbered := fun below => range_rule (decls := decls) hPush (start := 0)
    (stop := xs.length) (by decide) hx below
  rw [Int.sub_zero, Int.toNat_natCast] at numbered
  have mapped := fun {usage'} below => map_rule (decls := decls) (element := .int) rfl knownResult
    hFold hFrom (usage := usage') (xs := numbers 0 xs.length) (ys := zs)
    (steps := 14 + steps) (cost := 14 + cost)
    (f := ((((Program.cons (.push (items first xs)) .empty).append
        (.cons (.push (items second ys)) .empty)).append
        (.cons (.push (.quotation f usage)) .empty))).append <| .cons (.roll 2) <| .cons (.pick 3) <|
      .cons (.prim (.seq .at first)) <| .cons (.roll 2) <| .cons (.roll 3) <|
      .cons (.prim (.seq .at second)) <| .cons (.roll 2) <| .cons .call .empty)
    (by simpa [numbers] using hx) (by simpa [numbers] using sameZ) typed ?_ below
  · have size : (numbers 0 xs.length).length = xs.length := by simp [numbers]
    rw [size] at mapped
    have s : (85 + steps) * xs.length = 20 * xs.length + (45 + (14 + steps)) * xs.length +
        6 * xs.length := by rw [← Nat.add_mul, ← Nat.add_mul]; congr 1; omega
    have c : (85 + cost) * xs.length = 20 * xs.length + (42 + (14 + cost)) * xs.length +
        9 * xs.length := by rw [← Nat.add_mul, ← Nat.add_mul]; congr 1; omega
    refine (RunsWithin.word (steps := 119 + (85 + steps) * xs.length)
      (cost := 119 + (85 + cost) * xs.length) hZip ?_).weaken (by omega) (by omega)
    rw [← sameY] at cut numbered mapped s c ⊢
    data_chain [cut _, (numbered _).word hRange, (mapped _).word hMap]
  · intro i k z hk hz below
    obtain ⟨hi, rfl⟩ := numbers_getElem? hk
    have h1 : xs[i]? = some xs[i] := List.getElem?_eq_getElem hi
    have h2 : ys[i]? = some (ys[i]'(by omega)) := List.getElem?_eq_getElem (by omega)
    have hCall := hStep i _ _ z h1 h2 hz
    simp only [List.cons_append, List.nil_append, Program.append]
    data_chain [hCall _]

/-! ## `find`, `any?` and `all?` -/

theorem index_from_rule (known : element.declared decls = true) {self : String} {type : WordType}
    (hSelf : dictionary self = some { type, body := indexFrom element self })
    {f : Program} {usage : Usage} {xs : List Literal} (hLength : InInt64 xs.length)
    {p : Literal → Bool} {steps cost : Nat}
    (hStep : ∀ (i : Nat) x, xs[i]? = some x → (∀ y ∈ xs.take i, p y = false) →
      Callback (standardGamma decls) dictionary f [.literal x] [bool (p x)] steps cost) :
    ∀ (left i : Nat), i + left = xs.length → (∀ y ∈ xs.take i, p y = false) → ∀ below,
      RunsWithin (standardGamma decls) dictionary defaultCosts (indexFrom element self)
        (.quotation f usage :: int i :: items element xs :: below)
        (int ((i + (xs.drop i).findIdx p : Nat) : Int) :: below) (12 + (36 + steps) * left)
        (12 + (36 + cost) * left)
  | 0, i, hi, _, below => by
    obtain rfl : i = xs.length := by omega
    rw [List.drop_length, List.findIdx_nil, Nat.add_zero]
    data_chain
  | left + 1, i, hi, before, below => by
    have hLt : i < xs.length := by omega
    have hItem : xs[i]? = some xs[i] := List.getElem?_eq_getElem hLt
    have hCall := hStep i xs[i] hItem before
    have s : (36 + steps) * (left + 1) = (36 + steps) * left + (36 + steps) := Nat.mul_succ ..
    have c : (36 + cost) * (left + 1) = (36 + cost) * left + (36 + cost) := Nat.mul_succ ..
    rw [List.drop_eq_getElem_cons hLt, List.findIdx_cons]
    cases h : p xs[i]
    · have later := index_from_rule known hSelf hLength (usage := usage) hStep left (i + 1)
        (by omega) (by
          rw [← List.take_append_getElem hLt]
          intro y hy
          rcases List.mem_append.mp hy with hy | hy
          · exact before y hy
          · rw [List.mem_singleton.mp hy, h]) below
      simp only [InInt64] at hLength
      rw [h] at hCall
      rw [show i + 1 + (xs.drop (i + 1)).findIdx p = i + ((xs.drop (i + 1)).findIdx p + 1) by
        omega] at later
      rw [Int.natCast_add i 1] at later
      simp only [cond_false]
      data_chain [hCall _, later.word hSelf]
    · simp only [InInt64] at hLength
      rw [h] at hCall
      simp only [cond_true, Nat.add_zero]
      data_chain [hCall _]

/-- A value of `Option T`, whose name is `option`. -/
def optional (option : String) : Option Literal → Literal
  | some x => .node option 0 [x]
  | none => .node option 1 []

/-- `find` leaves the first element for which the test holds. -/
theorem find_rule (known : element.declared decls = true) {index option : String}
    {indexType : WordType} (hSome : decls.fields? option 0 = some [element])
    (hNone : decls.fields? option 1 = some [])
    (hIndex : dictionary index = some { type := indexType, body := indexFrom element index })
    {f : Program} {usage : Usage} {xs : List Literal} (hLength : InInt64 xs.length)
    (typed : ∀ x ∈ xs, x.dataType = element) {p : Literal → Bool} {steps cost : Nat}
    (hStep : ∀ (i : Nat) x, xs[i]? = some x → (∀ y ∈ xs.take i, p y = false) →
      Callback (standardGamma decls) dictionary f [.literal x] [bool (p x)] steps cost)
    (below : Stack) :
    RunsWithin (standardGamma decls) dictionary defaultCosts (Seq.find element option index)
      (.quotation f usage :: items element xs :: below)
      (.literal (optional option (xs.find? p)) :: below) (31 + (36 + steps) * xs.length)
      (31 + (36 + cost) * xs.length) := by
  have all := fun below => index_from_rule known hIndex hLength (usage := usage) hStep xs.length 0
    (by omega) (by simp) below
  simp only [List.drop_zero, Nat.zero_add, Int.natCast_zero] at all
  cases h : xs.find? p with
  | none =>
    have : xs.findIdx p = xs.length := by
      rw [List.findIdx_eq_length]; simpa using List.find?_eq_none.mp h
    rw [this] at all
    simp only [optional]
    data_chain [(all _).word hIndex]
  | some x =>
    have found := List.findIdx_lt_length.mpr ⟨x, List.mem_of_find?_eq_some h, List.find?_some h⟩
    have hx : xs[xs.findIdx p]? = some x := by rw [← h, List.find?_eq_getElem?_findIdx]
    have hType := typed x (List.mem_of_find?_eq_some h)
    simp only [optional]
    generalize xs.findIdx p = i at *
    data_chain [(all _).word hIndex]

theorem any_rule (known : element.declared decls = true) {index : String}
    {indexType : WordType}
    (hIndex : dictionary index = some { type := indexType, body := indexFrom element index })
    {f : Program} {usage : Usage} {xs : List Literal} (hLength : InInt64 xs.length)
    {p : Literal → Bool} {steps cost : Nat}
    (hStep : ∀ (i : Nat) x, xs[i]? = some x → (∀ y ∈ xs.take i, p y = false) →
      Callback (standardGamma decls) dictionary f [.literal x] [bool (p x)] steps cost)
    (below : Stack) :
    RunsWithin (standardGamma decls) dictionary defaultCosts (Seq.any element index)
      (.quotation f usage :: items element xs :: below) (bool (xs.any p) :: below)
      (23 + (36 + steps) * xs.length) (23 + (36 + cost) * xs.length) := by
  have all := fun below => index_from_rule known hIndex hLength (usage := usage) hStep xs.length 0
    (by omega) (by simp) below
  simp only [List.drop_zero, Nat.zero_add, Int.natCast_zero] at all
  have answer : xs.any p = decide ((xs.findIdx p : Int) < xs.length) := by
    rw [Bool.eq_iff_iff, decide_eq_true_iff, List.any_eq_true, ← List.findIdx_lt_length]; omega
  rw [answer]
  data_chain [(all _).word hIndex]

theorem all_rule (known : element.declared decls = true) {any index : String}
    {anyType indexType : WordType}
    (hAny : dictionary any = some { type := anyType, body := Seq.any element index })
    (hIndex : dictionary index = some { type := indexType, body := indexFrom element index })
    {f : Program} {usage : Usage} {xs : List Literal} (hLength : InInt64 xs.length)
    {p : Literal → Bool} {steps cost : Nat}
    (hStep : ∀ (i : Nat) x, xs[i]? = some x → (∀ y ∈ xs.take i, p y = true) →
      Callback (standardGamma decls) dictionary f [.literal x] [bool (p x)] steps cost)
    (below : Stack) :
    RunsWithin (standardGamma decls) dictionary defaultCosts (Seq.all any)
      (.quotation f usage :: items element xs :: below) (bool (xs.all p) :: below)
      (33 + (40 + steps) * xs.length) (33 + (40 + cost) * xs.length) := by
  have found := fun {usage'} below => any_rule known hIndex hLength (usage := usage')
    (p := fun x => !p x) (steps := 4 + steps) (cost := 4 + cost)
    (f := (Program.cons (.push (.quotation f usage)) .empty).append <|
      .cons .call <| .cons (.prim (.bool .not)) .empty)
    (by
      intro i x hx before below
      have hCall := hStep i x hx fun y hy => by simpa using before y hy
      simp only [List.cons_append, List.nil_append, Program.append]
      data_chain [hCall _]) below
  have answer : xs.all p = !xs.any fun x => !p x := by
    rw [List.not_any_eq_all_not]; simp only [Bool.not_not]
  rw [answer]
  have s : 36 + (4 + steps) = 40 + steps := by omega
  have c : 36 + (4 + cost) = 40 + cost := by omega
  rw [s, c] at found
  data_chain [(found _).word hAny]

/-! ## `try-fold` -/

/-- A fold whose step can fail. The first failure is the result. -/
def tryAll {σ ε : Type} (step : Nat → σ → Literal → Except ε σ) :
    Nat → σ → List Literal → Except ε σ
  | _, s, [] => .ok s
  | i, s, x :: xs => match step i s x with
    | .ok s => tryAll step (i + 1) s xs
    | .error e => .error e

/-- A value of `Result U E`, whose name is `result`. -/
def outcome {σ ε : Type} (result : String) (state : σ → Literal) (error : ε → Literal) :
    Except ε σ → Literal
  | .ok s => .node result 0 [state s]
  | .error e => .node result 1 [error e]

theorem try_fold_from_rule {σ ε : Type} (known : element.declared decls = true)
    {result self : String} {type : WordType}
    (hSelf : dictionary self = some { type, body := tryFoldFrom element result self })
    {good bad : DataType} (hOk : decls.fields? result 0 = some [good])
    (hError : decls.fields? result 1 = some [bad])
    (declared : (DataType.named result).declared decls = true)
    {f : Program} {usage : Usage} {xs : List Literal} (hLength : InInt64 xs.length)
    {state : σ → Literal} {error : ε → Literal} {step : Nat → σ → Literal → Except ε σ}
    (stateTyped : ∀ s, (state s).dataType = good) (errorTyped : ∀ e, (error e).dataType = bad)
    {invariant : Nat → σ → Prop} {steps cost : Nat}
    (hStep : ∀ (i : Nat) x s, xs[i]? = some x → invariant i s →
      Callback (standardGamma decls) dictionary f [int i, .literal x, .literal (state s)]
        [.literal (outcome result state error (step i s x))] steps cost ∧
      ∀ s', step i s x = .ok s' → invariant (i + 1) s') :
    ∀ (left i : Nat), i + left = xs.length → ∀ s, invariant i s → ∀ below,
      RunsWithin (standardGamma decls) dictionary defaultCosts (tryFoldFrom element result self)
        (.quotation f usage :: .literal (state s) :: int i :: items element xs :: below)
        (.literal (outcome result state error (tryAll step i s (xs.drop i))) :: below)
        (14 + (90 + steps) * left) (14 + (90 + cost) * left)
  | 0, i, hi, s, hs, below => by
    obtain rfl : i = xs.length := by omega
    have := stateTyped s
    rw [List.drop_length, tryAll, outcome]
    data_chain
  | left + 1, i, hi, s, hs, below => by
    have hLt : i < xs.length := by omega
    have hItem : xs[i]? = some xs[i] := List.getElem?_eq_getElem hLt
    obtain ⟨hCall, next⟩ := hStep i xs[i] s hItem hs
    have b1 : (90 + steps) * (left + 1) = (90 + steps) * left + (90 + steps) := Nat.mul_succ ..
    have b2 : (90 + cost) * (left + 1) = (90 + cost) * left + (90 + cost) := Nat.mul_succ ..
    simp only [InInt64] at hLength
    rw [List.drop_eq_getElem_cons hLt, tryAll]
    unfold tryFoldFrom.under at *
    cases h : step i s xs[i] with
    | error e =>
      have := errorTyped e
      simp only [h, outcome] at hCall ⊢
      data_chain [hCall _]
    | ok s' =>
      have later := try_fold_from_rule known hSelf hOk hError declared
        (by simpa only [InInt64] using hLength) (usage := usage) stateTyped errorTyped hStep left
        (i + 1) (by omega) s' (next s' h) below
      rw [Int.natCast_add] at later
      simp only [h, outcome] at hCall ⊢
      data_chain [hCall _, later.word hSelf]

theorem try_fold_rule {σ ε : Type} (known : element.declared decls = true)
    {result self : String} {type : WordType}
    (hSelf : dictionary self = some { type, body := tryFoldFrom element result self })
    {good bad : DataType} (hOk : decls.fields? result 0 = some [good])
    (hError : decls.fields? result 1 = some [bad])
    (declared : (DataType.named result).declared decls = true)
    {f : Program} {usage : Usage} {xs : List Literal} (hLength : InInt64 xs.length)
    {state : σ → Literal} {error : ε → Literal} {step : Nat → σ → Literal → Except ε σ}
    (stateTyped : ∀ s, (state s).dataType = good) (errorTyped : ∀ e, (error e).dataType = bad)
    {invariant : Nat → σ → Prop} {steps cost : Nat}
    (hStep : ∀ (i : Nat) x s, xs[i]? = some x → invariant i s →
      Callback (standardGamma decls) dictionary f [int i, .literal x, .literal (state s)]
        [.literal (outcome result state error (step i s x))] steps cost ∧
      ∀ s', step i s x = .ok s' → invariant (i + 1) s') {s : σ} (hs : invariant 0 s)
    (below : Stack) :
    RunsWithin (standardGamma decls) dictionary defaultCosts (Fold.fold self)
      (.quotation f usage :: .literal (state s) :: items element xs :: below)
      (.literal (outcome result state error (tryAll step 0 s xs)) :: below)
      (21 + (90 + steps) * xs.length) (21 + (90 + cost) * xs.length) := by
  have all := try_fold_from_rule known hSelf hOk hError declared hLength (usage := usage)
    stateTyped errorTyped hStep xs.length 0 (by omega) s hs below
  rw [List.drop_zero, Int.natCast_zero] at all
  data_chain [all.word hSelf]

end Rules
end Seq
end Firth.Logic
