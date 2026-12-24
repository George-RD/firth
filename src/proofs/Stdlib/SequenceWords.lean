import Firth.SequenceLogic
import proofs.Stdlib.Sequence

/-!
# `seq.fold`, `seq.map`, `seq.filter` and `seq.find` of `stdlib/sequence.firth`

`src/interpreter/Firth/SequenceLogic.lean` has the rules for every type of element. Here are
the contracts of the instances for integers. The quotation that a word runs is one of the
contract's arguments, so a contract is about every quotation that does, within some bound,
what a function on integers says.

The quotation need be right only for the elements of the sequence; for `seq.find`, only up to
the first element wanted. It uses only its arguments: one that reads what lies below them, which the library allows, is not covered. Nor
is one that calls a word that `sequence.firth` does not have.
-/

namespace Firth.Proofs.Stdlib.SequenceWords
open Firth.Interpreter Firth.Logic
open Firth.Compiler.ContractTarget
open Firth.Exports.Stdlib.Sequence

abbrev int (value : Int) : Value := .literal (.int value)
abbrev ints (values : List Int) : Value := .literal (.seq .int (values.map .int))

/-- A quotation as the stack holds it. -/
abbrev quoted (f : Program) : Value := .quotation f .many

private theorem typed {xs : List Int} : ∀ x ∈ xs.map Literal.int, x.dataType = .int := by
  intro x hx
  obtain ⟨n, -, rfl⟩ := List.mem_map.mp hx
  rfl

/-! ## `seq.fold` -/

structure FoldArgs where
  xs : List Int
  start : Int
  step : Program
  /-- What `step` makes of what it has and the next element. -/
  next : Int → Int → Int
  steps : Nat
  cost : Nat

/-- What a fold has after `i` elements. -/
def FoldArgs.state (a : FoldArgs) (i : Nat) : Int := (a.xs.take i).foldl a.next a.start

theorem FoldArgs.state_succ (a : FoldArgs) {i : Nat} {x : Int} (h : a.xs[i]? = some x) :
    a.state (i + 1) = a.next (a.state i) x := by
  obtain ⟨hi, rfl⟩ := List.getElem?_eq_some_iff.mp h
  rw [state, ← List.take_append_getElem hi, List.foldl_append]; rfl

/-- `seq.fold` takes in each element once, from the first to the last. The quotation has to
be right only for the elements and what the fold has when it comes to them. -/
def foldContract : WordContract where
  Args := FoldArgs
  pre a := a.xs.length < 2 ^ 63 ∧ ∀ (i : Nat) x, a.xs[i]? = some x →
    Callback gamma dictionary a.step [int x, int (a.state i)] [int (a.next (a.state i) x)]
      a.steps a.cost
  input a := [quoted a.step, int a.start, ints a.xs]
  output a := [int (a.state a.xs.length)]
  steps a := 17 + (32 + a.steps) * a.xs.length
  cost a := 17 + (29 + a.cost) * a.xs.length
  witness := ⟨⟨[], 0, .empty, fun x _ => x, 0, 0⟩, by decide, fun i x h => by simp at h⟩
  property a left := ∃ state : Nat → Int, state 0 = a.start ∧
    (∀ (i : Nat) x, a.xs[i]? = some x → state (i + 1) = a.next (state i) x) ∧
    left = [int (state a.xs.length)]
  property_holds a _ := ⟨a.state, rfl, fun _ _ h => a.state_succ h, rfl⟩

theorem fold_contract :
    foldContract.Holds gamma dictionary defaultCosts «seq.fold[Int,Int]».body := by
  intro a below ⟨hLength, hStep⟩
  have := Seq.fold_states (decls := types) (dictionary := dictionary) (element := .int) rfl
    (from_ := "seq.fold-from..std!!sequence[Int,Int]") rfl (f := a.step) (usage := .many)
    (xs := a.xs.map .int) (by simp only [InInt64, List.length_map]; omega)
    (state := fun i => int (a.state i)) (steps := a.steps) (cost := a.cost) ?_ below
  · rw [List.length_map] at this
    exact this
  · intro i x hx below
    rw [List.getElem?_map, Option.map_eq_some_iff] at hx
    obtain ⟨n, hn, rfl⟩ := hx
    simp only [a.state_succ hn]
    exact hStep i n hn below

/-! ## `seq.map` -/

structure MapArgs where
  xs : List Int
  body : Program
  /-- What `body` makes of an element. -/
  f : Int → Int
  steps : Nat
  cost : Nat

/-- `seq.map` leaves what the quotation makes of each element, in the same places. -/
def mapContract : WordContract where
  Args := MapArgs
  pre a := a.xs.length < 2 ^ 63 ∧ ∀ x ∈ a.xs,
    Callback gamma dictionary a.body [int x] [int (a.f x)] a.steps a.cost
  input a := [quoted a.body, ints a.xs]
  output a := [ints (a.xs.map a.f)]
  steps a := 29 + (45 + a.steps) * a.xs.length
  cost a := 29 + (42 + a.cost) * a.xs.length
  witness := ⟨⟨[], .empty, id, 0, 0⟩, by decide, fun x h => by cases h⟩
  property a left := ∃ ys, left = [ints ys] ∧ ys.length = a.xs.length ∧
    ∀ (i : Nat) x, a.xs[i]? = some x → ys[i]? = some (a.f x)
  property_holds a _ := ⟨_, rfl, List.length_map .., fun i x h => by
    rw [List.getElem?_map, h]; rfl⟩

theorem map_contract :
    mapContract.Holds gamma dictionary defaultCosts «seq.map[Int,Int]».body := by
  intro a below ⟨hLength, hStep⟩
  have := Seq.map_rule (decls := types) (dictionary := dictionary) (element := .int)
    (result := .int) rfl rfl (fold := "seq.fold[Int,Seq(Int)]")
    (from_ := "seq.fold-from..std!!sequence[Int,Seq(Int)]") rfl rfl (f := a.body)
    (usage := .many) (xs := a.xs.map .int) (ys := (a.xs.map a.f).map .int)
    (by simp only [InInt64, List.length_map]; omega) (by simp) typed (steps := a.steps)
    (cost := a.cost) ?_ below
  · rw [List.length_map] at this
    exact this
  · intro i x y hx hy below
    rw [List.getElem?_map, Option.map_eq_some_iff] at hx
    obtain ⟨n, hn, rfl⟩ := hx
    simp only [List.getElem?_map, hn, Option.map_some, Option.some.injEq] at hy
    subst hy
    exact hStep n (List.mem_of_getElem? hn) below

/-! ## `seq.filter` and `seq.find` -/

structure TestArgs where
  xs : List Int
  body : Program
  /-- Whether `body` holds of an element. -/
  p : Int → Bool
  steps : Nat
  cost : Nat

/-- The quotation says of every element whether `p` holds of it. -/
def TestArgs.Right (a : TestArgs) : Prop := ∀ x ∈ a.xs,
  Callback gamma dictionary a.body [int x] [.literal (.bool (a.p x))] a.steps a.cost

private def onInt (p : Int → Bool) : Literal → Bool
  | .int n => p n
  | _ => false

private theorem right_literal {a : TestArgs} (h : a.Right) : ∀ x ∈ a.xs.map Literal.int,
    Callback gamma dictionary a.body [.literal x] [.literal (.bool (onInt a.p x))] a.steps
      a.cost := by
  intro x hx
  obtain ⟨n, hn, rfl⟩ := List.mem_map.mp hx
  exact h n hn

/-- `kept` are the elements that `p` holds of, each as many times and in the same order. -/
structure Filtered (p : Int → Bool) (xs kept : List Int) : Prop where
  order : kept.Sublist xs
  only : ∀ x ∈ kept, p x = true
  all : ∀ x, p x = true → kept.count x = xs.count x

theorem filtered_filter (p : Int → Bool) (xs : List Int) : Filtered p xs (xs.filter p) where
  order := List.filter_sublist
  only _ h := (List.mem_filter.mp h).2
  all _ h := List.count_filter h

/-- `seq.filter` leaves the elements for which the test leaves true. -/
def filterContract : WordContract where
  Args := TestArgs
  pre a := a.xs.length < 2 ^ 63 ∧ a.Right
  input a := [quoted a.body, ints a.xs]
  output a := [ints (a.xs.filter a.p)]
  steps a := 29 + (60 + a.steps) * a.xs.length
  cost a := 29 + (57 + a.cost) * a.xs.length
  witness := ⟨⟨[], .empty, fun _ => true, 0, 0⟩, by decide, fun x h => by cases h⟩
  property a left := ∃ kept, left = [ints kept] ∧ Filtered a.p a.xs kept
  property_holds a _ := ⟨_, rfl, filtered_filter a.p a.xs⟩

theorem filter_contract :
    filterContract.Holds gamma dictionary defaultCosts «seq.filter[Int]».body := by
  intro a below ⟨hLength, hStep⟩
  have := Seq.filter_rule (decls := types) (dictionary := dictionary) (element := .int) rfl
    (fold := "seq.fold[Int,Seq(Int)]")
    (from_ := "seq.fold-from..std!!sequence[Int,Seq(Int)]") rfl rfl (f := a.body)
    (usage := .many) (xs := a.xs.map .int) (by simp only [InInt64, List.length_map]; omega)
    typed (right_literal hStep) below
  rw [List.length_map, List.filter_map] at this
  exact this

/-- `found` is the first element that `p` holds of, or `none` when it holds of none. -/
def Found (p : Int → Bool) (xs : List Int) : Option Int → Prop
  | some x => p x = true ∧ ∃ before after, xs = before ++ x :: after ∧ ∀ y ∈ before, p y = false
  | none => ∀ x ∈ xs, p x = false

theorem found_find (p : Int → Bool) (xs : List Int) : Found p xs (xs.find? p) := by
  cases h : xs.find? p with
  | none => simpa [Found] using h
  | some x =>
    obtain ⟨hx, before, after, same, other⟩ := List.find?_eq_some_iff_append.mp h
    exact ⟨hx, before, after, same, fun y hy => by simpa using other y hy⟩

/-- The quotation says whether `p` holds of each element up to the first that it holds of. -/
def TestArgs.RightUpToFirst (a : TestArgs) : Prop := ∀ (i : Nat) x, a.xs[i]? = some x →
  (∀ y ∈ a.xs.take i, a.p y = false) →
  Callback gamma dictionary a.body [int x] [.literal (.bool (a.p x))] a.steps a.cost

/-- `seq.find` leaves the first element for which the test leaves true, or `none`. -/
def findContract : WordContract where
  Args := TestArgs
  pre a := a.xs.length < 2 ^ 63 ∧ a.RightUpToFirst
  input a := [quoted a.body, ints a.xs]
  output a := [.literal (Seq.optional "Option(Int)" ((a.xs.find? a.p).map .int))]
  steps a := 31 + (36 + a.steps) * a.xs.length
  cost a := 31 + (36 + a.cost) * a.xs.length
  witness := ⟨⟨[], .empty, fun _ => true, 0, 0⟩, by decide, fun i x h => by simp at h⟩
  property a left := ∃ found : Option Int,
    left = [.literal (Seq.optional "Option(Int)" (found.map .int))] ∧ Found a.p a.xs found
  property_holds a _ := ⟨_, rfl, found_find a.p a.xs⟩

theorem find_contract :
    findContract.Holds gamma dictionary defaultCosts «seq.find[Int]».body := by
  intro a below ⟨hLength, hStep⟩
  have := Seq.find_rule (decls := types) (dictionary := dictionary) (element := .int) rfl
    (index := "seq.index-from..std!!sequence[Int]") (option := "Option(Int)") rfl rfl rfl
    (f := a.body) (usage := .many) (xs := a.xs.map .int)
    (by simp only [InInt64, List.length_map]; omega) typed
    (p := onInt a.p) (steps := a.steps) (cost := a.cost) ?_ below
  · rw [List.length_map, List.find?_map] at this
    exact this
  · intro i x hx before
    rw [List.getElem?_map, Option.map_eq_some_iff] at hx
    obtain ⟨n, hn, rfl⟩ := hx
    refine hStep i n hn fun y hy => before (.int y) ?_
    rw [← List.map_take]
    exact List.mem_map_of_mem hy

/-! ## On the target -/

theorem fold_target : TargetHolds foldContract (exportPrograms words) "seq.fold[Int,Int]" types :=
  targetHolds_of_holds fold_contract Sequence.dictionary_bodies (by simp [exportPrograms, words])

theorem map_target : TargetHolds mapContract (exportPrograms words) "seq.map[Int,Int]" types :=
  targetHolds_of_holds map_contract Sequence.dictionary_bodies (by simp [exportPrograms, words])

theorem filter_target : TargetHolds filterContract (exportPrograms words) "seq.filter[Int]" types :=
  targetHolds_of_holds filter_contract Sequence.dictionary_bodies
    (by simp [exportPrograms, words])

theorem find_target : TargetHolds findContract (exportPrograms words) "seq.find[Int]" types :=
  targetHolds_of_holds find_contract Sequence.dictionary_bodies (by simp [exportPrograms, words])

end Firth.Proofs.Stdlib.SequenceWords
