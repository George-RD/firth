import Firth.SeqLogic
import Firth.SortModel

/-!
# The rules for a sort

`seq.sort` of `stdlib/sequence.firth` is generic, so each program that uses it has an
instance of its own (`dec.generic-words`). As `Firth.MapLogic` does for the map, this file
writes the bodies of `sort` and of the nine words under it as functions of what two
instances differ in: the type of the elements and the names (`Sort.Instance`). The rules
hold in every program that has these bodies (`Sort.Words`) and declares the type `Unread`
(`Sort.Types`), for any type of element that the program declares. An exported instance
meets these three premises by `rfl`. The test is any quotation that answers, within a bound,
for two elements of the sequence (`Sort.Tests`). It is not asked about other values: a test
that reads a field of a record has no answer for a value that is no such record, and one
that does arithmetic faults where the result is no `Int`.

`sort_rule` says that the word computes `sort` of `Firth.SortModel`, and bounds its steps
and cost by `time`.
-/

namespace Firth.Logic.Sort
open Firth.Interpreter
open Firth.SortModel

/-- What two instances of the words differ in. -/
structure Instance where
  /-- The type of the elements. -/
  element : DataType
  /-- The name of the type `Unread T`. -/
  reader : String
  /-- The names of the words. -/
  cut : String
  take : String
  skip : String
  unread : String
  next : String
  afterNext : String
  rest : String
  mergeFrom : String
  merge : String
  sort : String

namespace Body
variable (n : Instance)

def cut : Program :=
  .cons .dup <| .cons (.lit (.int 0)) <| .cons (.prim (.cmp .lt)) <|
  .cons (.quotation ( .cons .drop <| .cons .drop <| .cons (.lit (.int 0)) <| .empty)) <|
  .cons (.quotation ( .cons .dup <| .cons (.pick 2) <| .cons (.prim (.seq .len n.element)) <|
  .cons (.prim (.cmp .lt)) <| .cons (.quotation ( .cons .swap <| .cons .drop <| .empty)) <|
  .cons (.quotation ( .cons .drop <| .cons (.prim (.seq .len n.element)) <| .empty)) <|
  .cons .ifThenElse <| .empty)) <| .cons .ifThenElse <| .empty

def take : Program :=
  .cons (.pick 1) <| .cons (.lit (.int 0)) <| .cons (.roll 3) <| .cons (.roll 3) <|
  .cons (.word n.cut) <| .cons (.prim (.seq .slice n.element)) <| .empty

def skip : Program :=
  .cons (.pick 1) <| .cons (.pick 2) <| .cons (.roll 2) <| .cons (.word n.cut) <|
  .cons (.roll 2) <| .cons (.prim (.seq .len n.element)) <| .cons (.prim (.seq .slice n.element)) <|
  .empty

def unread : Program :=
  .cons .dup <| .cons (.prim (.node (.get 0) n.reader 0)) <|
  .cons .swap <| .cons (.prim (.node (.get 1) n.reader 0)) <|
  .cons .swap <| .cons (.prim (.seq .len n.element)) <| .cons (.prim (.cmp .lt)) <| .empty

def next : Program :=
  .cons .dup <| .cons (.prim (.node (.get 0) n.reader 0)) <|
  .cons .swap <| .cons (.prim (.node (.get 1) n.reader 0)) <|
  .cons (.prim (.seq .at n.element)) <| .empty

def afterNext : Program :=
  .cons (.quotation ( .cons (.lit (.int 1)) <| .cons (.prim (.int .add)) <| .empty)) <|
  .cons .swap <| .cons .dup <|
  .cons (.prim (.node (.get 0) n.reader 0)) <| .cons .quote <|
  .cons .swap <| .cons (.prim (.node (.get 1) n.reader 0)) <|
  .cons .swap <| .cons (.quotation ( .cons .swap <| .cons .call <| .empty)) <| .cons .dip <|
  .cons .dip <| .cons (.prim (.node .make n.reader 0)) <| .empty

def rest : Program :=
  .cons .dup <| .cons (.prim (.node (.get 0) n.reader 0)) <|
  .cons .swap <| .cons (.prim (.node (.get 1) n.reader 0)) <|
  .cons (.word n.skip) <| .empty

def mergeFrom : Program :=
  .cons (.pick 2) <| .cons (.word n.unread) <| .cons (.pick 2) <| .cons (.word n.unread) <|
  .cons (.prim (.bool .and)) <| .cons (.quotation ( .cons (.pick 1) <| .cons (.word n.next) <|
  .cons (.pick 3) <| .cons (.word n.next) <| .cons (.pick 2) <| .cons (.roll 6) <|
  .cons (.roll 6) <| .cons (.roll 6) <| .cons (.roll 6) <|
  .cons (.quotation ( .cons (.quotation ( .cons (.quotation ( .cons (.quotation ( .cons .call <|
  .empty)) <| .cons .dip <| .empty)) <| .cons .dip <| .empty)) <| .cons .dip <| .empty)) <|
  .cons .dip <| .cons (.roll 4) <| .cons (.quotation ( .cons (.roll 3) <| .cons (.pick 2) <|
  .cons (.word n.next) <| .cons (.prim (.seq .push n.element)) <| .cons (.roll 3) <|
  .cons (.roll 3) <| .cons (.word n.afterNext) <| .empty)) <|
  .cons (.quotation ( .cons (.roll 3) <| .cons (.pick 3) <| .cons (.word n.next) <|
  .cons (.prim (.seq .push n.element)) <| .cons (.roll 3) <| .cons (.word n.afterNext) <|
  .cons (.roll 3) <| .empty)) <| .cons .ifThenElse <| .cons (.roll 3) <|
  .cons (.word n.mergeFrom) <| .empty)) <| .cons (.quotation ( .cons .drop <| .cons (.roll 2) <|
  .cons (.roll 2) <| .cons (.word n.rest) <| .cons (.prim (.seq .concat n.element)) <|
  .cons .swap <|
  .cons (.word n.rest) <| .cons (.prim (.seq .concat n.element)) <| .empty)) <| .cons .ifThenElse <|
  .empty

def merge : Program :=
  .cons (.quotation ( .cons (.quotation ( .cons (.quotation (
  .cons (.prim (.seq .empty n.element)) <|
  .empty)) <| .cons .dip <| .empty)) <| .cons .dip <| .empty)) <| .cons .dip <|
  .cons (.roll 2) <| .cons (.lit (.int 0)) <|
  .cons (.prim (.node .make n.reader 0)) <| .cons (.roll 2) <|
  .cons (.lit (.int 0)) <| .cons (.prim (.node .make n.reader 0)) <|
  .cons (.roll 2) <| .cons (.word n.mergeFrom) <| .empty

def sort : Program :=
  .cons (.pick 1) <| .cons (.prim (.seq .len n.element)) <| .cons (.lit (.int 2)) <|
  .cons (.prim (.cmp .lt)) <| .cons (.quotation ( .cons .drop <| .empty)) <|
  .cons (.quotation ( .cons (.pick 1) <| .cons (.prim (.seq .len n.element)) <|
  .cons (.lit (.int 2)) <| .cons (.prim (.int .div)) <| .cons (.pick 2) <| .cons (.pick 1) <|
  .cons (.word n.take) <| .cons (.pick 2) <| .cons (.roll 4) <| .cons (.roll 4) <|
  .cons (.roll 4) <|
  .cons (.quotation ( .cons (.quotation ( .cons (.quotation ( .cons (.word n.sort) <|
  .empty)) <| .cons .dip <| .empty)) <| .cons .dip <| .empty)) <| .cons .dip <|
  .cons (.roll 2) <| .cons .swap <| .cons (.word n.skip) <| .cons (.pick 1) <|
  .cons (.roll 3) <| .cons (.roll 3) <|
  .cons (.quotation ( .cons (.quotation ( .cons (.word n.sort) <| .empty)) <| .cons .dip <|
  .empty)) <| .cons .dip <| .cons (.roll 2) <| .cons .swap <| .cons (.word n.merge) <|
  .empty)) <| .cons .ifThenElse <| .empty

end Body

/-- The program declares `Unread T`. -/
def Types (decls : Decls) (n : Instance) : Prop :=
  decls.fields? n.reader 0 = some [.seq n.element, .int]

/-- The dictionary has the body of each word under its name. -/
structure Words (dictionary : Dictionary) (n : Instance) : Prop where
  cut : ∃ type, dictionary n.cut = some ⟨type, Body.cut n⟩
  take : ∃ type, dictionary n.take = some ⟨type, Body.take n⟩
  skip : ∃ type, dictionary n.skip = some ⟨type, Body.skip n⟩
  unread : ∃ type, dictionary n.unread = some ⟨type, Body.unread n⟩
  next : ∃ type, dictionary n.next = some ⟨type, Body.next n⟩
  afterNext : ∃ type, dictionary n.afterNext = some ⟨type, Body.afterNext n⟩
  rest : ∃ type, dictionary n.rest = some ⟨type, Body.rest n⟩
  mergeFrom : ∃ type, dictionary n.mergeFrom = some ⟨type, Body.mergeFrom n⟩
  merge : ∃ type, dictionary n.merge = some ⟨type, Body.merge n⟩
  sort : ∃ type, dictionary n.sort = some ⟨type, Body.sort n⟩

/-- What is still to be read of `items`: those from place `at` on. -/
def reader (n : Instance) (items : List Literal) (at_ : Nat) : Value :=
  .literal (.node n.reader 0 [.seq n.element items, .int at_])

abbrev items (n : Instance) (xs : List Literal) : Value := .literal (.seq n.element xs)

/-- Every element is one that `Element` allows, and has the type of the elements. -/
abbrev Typed (n : Instance) (Element : Literal → Prop) (xs : List Literal) : Prop :=
  ∀ x ∈ xs, Element x ∧ x.dataType = n.element

/-- The call of a word, with whatever lies below its arguments. -/
abbrev Call (decls : Decls) (dictionary : Dictionary) (word : String) (before after : Stack)
    (steps cost : Nat) : Prop :=
  ∀ below, RunsWithin (standardGamma decls) dictionary defaultCosts (.cons (.word word) .empty)
    (before ++ below) (after ++ below) steps cost

section Rules
variable {decls : Decls} {dictionary : Dictionary} {n : Instance}

theorem cut_call (known : n.element.declared decls = true) (words : Words dictionary n)
    {xs : List Literal} (hLength : InInt64 xs.length) {k : Nat} (hk : k ≤ xs.length) :
    Call decls dictionary n.cut [.literal (.int k), items n xs] [.literal (.int k)] 16 16 := by
  intro below
  obtain ⟨_, entry⟩ := words.cut
  refine RunsWithin.word entry ?_
  simp only [List.cons_append, List.nil_append]
  by_cases h : k < xs.length
  · data_chain
  · obtain rfl : k = xs.length := by omega
    data_chain

theorem take_call (known : n.element.declared decls = true) (words : Words dictionary n)
    {xs : List Literal} (hLength : InInt64 xs.length) {k : Nat} (hk : k ≤ xs.length) :
    Call decls dictionary n.take [.literal (.int k), items n xs] [items n (xs.take k)] 22 22 := by
  intro below
  obtain ⟨_, entry⟩ := words.take
  refine RunsWithin.word entry ?_
  simp only [List.cons_append, List.nil_append]
  data_chain [cut_call known words hLength hk _]

theorem skip_call (known : n.element.declared decls = true) (words : Words dictionary n)
    {xs : List Literal} (hLength : InInt64 xs.length) {k : Nat} (hk : k ≤ xs.length) :
    Call decls dictionary n.skip [.literal (.int k), items n xs] [items n (xs.drop k)] 23 23 := by
  intro below
  obtain ⟨_, entry⟩ := words.skip
  refine RunsWithin.word entry ?_
  have : (xs.drop k).take (xs.length - k) = xs.drop k :=
    List.take_of_length_le (by rw [List.length_drop]; omega)
  simp only [List.cons_append, List.nil_append]
  rw [← this]
  data_chain [cut_call known words hLength hk _]

theorem unread_call (known : n.element.declared decls = true) (types : Types decls n)
    (words : Words dictionary n) {xs : List Literal} (hLength : InInt64 xs.length) (i : Nat) :
    Call decls dictionary n.unread [reader n xs i]
      [.literal (.bool (decide ((i : Int) < xs.length)))] 8 8 := by
  intro below
  obtain ⟨_, entry⟩ := words.unread
  have types : decls.fields? n.reader 0 = some [.seq n.element, .int] := types
  refine RunsWithin.word entry ?_
  simp only [reader, List.cons_append, List.nil_append]
  data_chain

theorem next_call (known : n.element.declared decls = true) (types : Types decls n)
    (words : Words dictionary n) {xs : List Literal} {i : Nat} {x : Literal}
    (hx : xs[i]? = some x) :
    Call decls dictionary n.next [reader n xs i] [.literal x] 6 6 := by
  intro below
  obtain ⟨_, entry⟩ := words.next
  have types : decls.fields? n.reader 0 = some [.seq n.element, .int] := types
  refine RunsWithin.word entry ?_
  simp only [reader, List.cons_append, List.nil_append]
  data_chain

theorem afterNext_call (types : Types decls n) (words : Words dictionary n)
    {xs : List Literal} (hLength : InInt64 xs.length) {i : Nat} (hi : i < xs.length) :
    Call decls dictionary n.afterNext [reader n xs i] [reader n xs (i + 1)] 20 18 := by
  intro below
  obtain ⟨_, entry⟩ := words.afterNext
  have types : decls.fields? n.reader 0 = some [.seq n.element, .int] := types
  refine RunsWithin.word entry ?_
  simp only [InInt64] at hLength
  simp only [reader, List.cons_append, List.nil_append, Int.natCast_add]
  data_chain

theorem rest_call (known : n.element.declared decls = true) (types : Types decls n)
    (words : Words dictionary n) {xs : List Literal} (hLength : InInt64 xs.length) {i : Nat}
    (hi : i ≤ xs.length) :
    Call decls dictionary n.rest [reader n xs i] [items n (xs.drop i)] 28 28 := by
  intro below
  obtain ⟨_, entry⟩ := words.rest
  have types : decls.fields? n.reader 0 = some [.seq n.element, .int] := types
  refine RunsWithin.word entry ?_
  simp only [reader, List.cons_append, List.nil_append]
  data_chain [skip_call known words hLength hi _]

/-- `f` is a program that says of any two values that `Element` allows whether the first must
come before the second. -/
def Tests (decls : Decls) (dictionary : Dictionary) (Element : Literal → Prop) (f : Program)
    (before : Literal → Literal → Bool) (steps cost : Nat) : Prop :=
  ∀ a b : Literal, Element a → Element b →
    Callback (standardGamma decls) dictionary f [.literal b, .literal a]
      [.literal (.bool (before a b))] steps cost

variable {Element : Literal → Prop} {f : Program} {usage : Usage}
  {before : Literal → Literal → Bool} {steps cost : Nat}

theorem mergeFrom_rule (known : n.element.declared decls = true) (types : Types decls n)
    (words : Words dictionary n) (hf : Tests decls dictionary Element f before steps cost)
    {xs ys : List Literal} (hx : Typed n Element xs) (hy : Typed n Element ys)
    (hxs : InInt64 xs.length) (hys : InInt64 ys.length) :
    ∀ (left i j : Nat), i ≤ xs.length → j ≤ ys.length →
      (xs.length - i) + (ys.length - j) = left → ∀ zs : List Literal,
      Call decls dictionary n.mergeFrom
        [.quotation f usage, reader n ys j, reader n xs i, items n zs]
        [items n (zs ++ (xs.drop i).merge (ys.drop j) (le before))]
        (90 + (91 + steps) * left) (90 + (86 + cost) * left)
  | left, i, j, hi, hj, hLeft, zs, below => by
    obtain ⟨_, entry⟩ := words.mergeFrom
    have readX := unread_call known types words hxs i
    have readY := unread_call known types words hys j
    by_cases more : i < xs.length ∧ j < ys.length
    · obtain ⟨hi', hj'⟩ := more
      obtain ⟨left, rfl⟩ : ∃ k, left = k + 1 := ⟨left - 1, by omega⟩
      have nextX := next_call known types words (List.getElem?_eq_getElem hi')
      have nextY := next_call known types words (List.getElem?_eq_getElem hj')
      have test := hf ys[j] xs[i] (hy _ (List.getElem_mem hj')).1 (hx _ (List.getElem_mem hi')).1
      have tx := (hx _ (List.getElem_mem hi')).2
      have ty := (hy _ (List.getElem_mem hj')).2
      have s : (91 + steps) * (left + 1) = (91 + steps) * left + (91 + steps) := Nat.mul_succ ..
      have c : (86 + cost) * (left + 1) = (86 + cost) * left + (86 + cost) := Nat.mul_succ ..
      rw [List.drop_eq_getElem_cons hi', List.drop_eq_getElem_cons hj', List.merge]
      rw [← Nat.add_assoc] at s c
      refine (RunsWithin.word entry (steps := 89 + (91 + steps) * (left + 1))
        (cost := 89 + (86 + cost) * (left + 1)) ?_).weaken (by omega) (by omega)
      cases h : before ys[j] xs[i] with
      | true =>
        have after := afterNext_call types words hys hj'
        have later := mergeFrom_rule known types words hf hx hy hxs hys left i
          (j + 1) hi (by omega) (by omega) (zs ++ [ys[j]])
        rw [List.drop_eq_getElem_cons hi'] at later
        rw [h] at test
        simp only [le, h, Bool.not_true, Bool.false_eq_true, if_false, List.append_assoc,
          List.cons_append, List.nil_append] at later ⊢
        data_chain [readX _, readY _, nextX _, nextY _, test _, after _, later _]
      | false =>
        have after := afterNext_call types words hxs hi'
        have later := mergeFrom_rule known types words hf hx hy hxs hys left
          (i + 1) j (by omega) hj (by omega) (zs ++ [xs[i]])
        rw [List.drop_eq_getElem_cons hj'] at later
        rw [h] at test
        simp only [le, h, Bool.not_false, if_true, List.append_assoc, List.cons_append,
          List.nil_append] at later ⊢
        data_chain [readX _, readY _, nextX _, nextY _, test _, after _, later _]
    · have restX := rest_call known types words hxs hi
      have restY := rest_call known types words hys hj
      have : (xs.drop i).merge (ys.drop j) (le before) = xs.drop i ++ ys.drop j := by
        by_cases h : i < xs.length
        · rw [List.drop_eq_nil_of_le (show ys.length ≤ j by omega), List.merge_right,
            List.append_nil]
        · rw [List.drop_eq_nil_of_le (show xs.length ≤ i by omega), List.nil_merge,
            List.nil_append]
      rw [this]
      refine (RunsWithin.word entry (steps := 89 + (91 + steps) * left)
        (cost := 89 + (86 + cost) * left) ?_).weaken (by omega) (by omega)
      simp only [List.cons_append, List.nil_append, ← List.append_assoc]
      data_chain [readX _, readY _, restX _, restY _]

theorem merge_call (known : n.element.declared decls = true) (types : Types decls n)
    (words : Words dictionary n) (hf : Tests decls dictionary Element f before steps cost)
    {xs ys : List Literal} (hx : Typed n Element xs) (hy : Typed n Element ys)
    (hxs : InInt64 xs.length) (hys : InInt64 ys.length) :
    Call decls dictionary n.merge [.quotation f usage, items n ys, items n xs]
      [items n (xs.merge ys (le before))]
      (108 + (91 + steps) * (xs.length + ys.length))
      (108 + (86 + cost) * (xs.length + ys.length)) := by
  intro below
  obtain ⟨_, entry⟩ := words.merge
  have types' : decls.fields? n.reader 0 = some [.seq n.element, .int] := types
  have := mergeFrom_rule (usage := usage) known types words hf hx hy hxs hys _ 0 0 (by omega)
    (by omega) rfl []
  simp only [List.drop_zero, List.nil_append, Nat.sub_zero, reader] at this
  refine (RunsWithin.word entry (steps := 107 + (91 + steps) * (xs.length + ys.length))
    (cost := 107 + (86 + cost) * (xs.length + ys.length)) ?_).weaken (by omega) (by omega)
  simp only [List.cons_append, List.nil_append] at this ⊢
  data_chain [this _]

/-- **`seq.sort`** computes `sort` in every program that has it. -/
theorem sort_rule (known : n.element.declared decls = true) (types : Types decls n)
    (words : Words dictionary n) (hf : Tests decls dictionary Element f before steps cost)
    (xs : List Literal) : Typed n Element xs → InInt64 xs.length →
    ∀ (usage : Usage) (below : Stack),
    RunsWithin (standardGamma decls) dictionary defaultCosts (Body.sort n)
      (.quotation f usage :: items n xs :: below) (items n (sort before xs) :: below)
      (time 200 (91 + steps) xs.length) (time 200 (86 + cost) xs.length) := by
  induction xs using halves with
  | short xs h =>
    intro hx hLength usage below
    rw [sort_short h]
    have (each : Nat) : 200 ≤ time 200 each xs.length := by unfold time; omega
    refine RunsWithin.weaken (maxSteps := 30) (maxCost := 30) ?_
      (Nat.le_trans (by omega) (this _)) (Nat.le_trans (by omega) (this _))
    data_chain
  | long xs h first second =>
    intro hx hLength usage below
    obtain ⟨_, entry⟩ := words.sort
    have hT : (xs.take (xs.length / 2)).length = xs.length / 2 := by
      rw [List.length_take]; omega
    have hD : (xs.drop (xs.length / 2)).length = xs.length - xs.length / 2 := List.length_drop
    have sorted (ys : List Literal) (hy : ys.Sublist xs) :
        Typed n Element ys ∧ Typed n Element (sort before ys) ∧ InInt64 ys.length ∧
          InInt64 (sort before ys).length := by
      have := hy.length_le
      refine ⟨fun x hx' => hx x (hy.subset hx'),
        fun x hx' => hx x (hy.subset ((sort_perm ys).subset hx')), ?_, ?_⟩
      · simp only [InInt64] at *; omega
      · rw [length_sort]; simp only [InInt64] at *; omega
    obtain ⟨t₁, t₂, t₃, t₄⟩ := sorted _ (List.take_sublist (xs.length / 2) xs)
    obtain ⟨d₁, d₂, d₃, d₄⟩ := sorted _ (List.drop_sublist (xs.length / 2) xs)
    have firstHalf := first t₁ t₃
    have secondHalf := second d₁ d₃
    have both := fun usage => merge_call (usage := usage) known types words hf t₂ d₂ t₄ d₄
    have takeHalf := take_call known words hLength (show xs.length / 2 ≤ xs.length by omega)
    have dropHalf := skip_call known words hLength (show xs.length / 2 ≤ xs.length by omega)
    rw [hT] at firstHalf
    rw [hD] at secondHalf
    rw [length_sort, length_sort, hT, hD,
      show xs.length / 2 + (xs.length - xs.length / 2) = xs.length by omega] at both
    rw [sort_halves h]
    refine RunsWithin.weaken (maxSteps := time 200 (91 + steps) (xs.length / 2) +
        time 200 (91 + steps) (xs.length - xs.length / 2) + (91 + steps) * xs.length + 200)
      (maxCost := time 200 (86 + cost) (xs.length / 2) +
        time 200 (86 + cost) (xs.length - xs.length / 2) + (86 + cost) * xs.length + 200)
      ?_ (time_halves h) (time_halves h)
    have half : (xs.length : Int) / 2 = (xs.length / 2 : Nat) := by omega
    data_chain [(firstHalf _ _).word entry, (secondHalf _ _).word entry, both _ _,
      takeHalf _, dropHalf _]

end Rules
end Firth.Logic.Sort
