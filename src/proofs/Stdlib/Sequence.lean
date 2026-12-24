import Firth.SortLogic
import compiler.Firth.ContractTarget
import exports.Stdlib.Sequence

/-!
# `seq.sort` of `stdlib/sequence.firth`

The rules of `Firth.SortLogic` hold for every type of element. A record is about one
exported program, so this contract is about the instance for `Int`. Another program's
instance needs only three facts, each by `rfl`: that the type of its elements is declared, and
`types_ok` and `words_ok` below.

The test is an argument, as in the source: the contract holds for every quotation that
says, within a bound of its own, which of two numbers of the sequence must come before the
other, when that is an order (`Firth.SortModel.Order`). It need not answer for any other
number. The test uses only its two arguments: one that reads what lies below the sequence,
which the library allows, is not covered.
-/

namespace Firth.Proofs.Stdlib.Sequence
open Firth.Interpreter Firth.Logic Firth.Logic.Sort Firth.SortModel
open Firth.Compiler.ContractTarget
open Firth.Exports.Stdlib.Sequence

/-- The names of the instance. -/
def names : Instance where
  element := .int
  reader := "seq.Unread..std!!sequence(Int)"
  cut := "seq.cut..std!!sequence[Int]"
  take := "seq.take[Int]"
  skip := "seq.skip[Int]"
  unread := "seq.unread?..std!!sequence[Int]"
  next := "seq.next..std!!sequence[Int]"
  afterNext := "seq.after-next..std!!sequence[Int]"
  rest := "seq.rest..std!!sequence[Int]"
  mergeFrom := "seq.merge-from..std!!sequence[Int]"
  merge := "seq.merge..std!!sequence[Int]"
  sort := "seq.sort[Int]"

theorem types_ok : Types types names := rfl

/-- The exported bodies are the ones the rules are about. -/
theorem words_ok : Words dictionary names :=
  ⟨⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩,
    ⟨_, rfl⟩⟩

abbrev int (value : Int) : Value := .literal (.int value)
abbrev ints (values : List Int) : Value := .literal (.seq .int (values.map .int))

/-- What `seq.sort` takes: the numbers, and a test with what it says of two numbers and the
steps and cost it takes at most. -/
structure SortArgs where
  xs : List Int
  test : Program
  usage : Usage
  before : Int → Int → Bool
  steps : Nat
  cost : Nat

/-- `ys` is `xs` sorted: the same numbers, each as many times, in the order of `before`.
Numbers that already stood in the order keep the places they had among themselves, so
two of which neither comes before the other are not exchanged. -/
structure Sorted (before : Int → Int → Bool) (xs ys : List Int) : Prop where
  same : ys.Perm xs
  order : ys.Pairwise fun a b => before b a = false
  stable : ∀ part : List Int, part.Sublist xs → (part.Pairwise fun a b => before b a = false) →
    part.Sublist ys

/-- What `[ prim < ]` says of two numbers. -/
def less (a b : Int) : Bool := decide (a < b)

theorem less_order : Order less :=
  ⟨by simp [less]; omega, by simp [less]; omega⟩

theorem less_test (x y : Int) : Callback gamma dictionary (.cons (.prim (.cmp .lt)) .empty)
    [int y, int x] [.literal (.bool (less x y))] 1 1 :=
  fun below => (runs_lt x y below).within

/-- `seq.sort` leaves the numbers sorted. The bounds allow `n · (log2 n + 1)` runs of the
test, as for any merge sort. They are loose. -/
def sortContract : WordContract where
  Args := SortArgs
  pre a := a.xs.length < 2 ^ 63 ∧ Order a.before ∧ ∀ x ∈ a.xs, ∀ y ∈ a.xs,
    Callback gamma dictionary a.test [int y, int x] [.literal (.bool (a.before x y))]
      a.steps a.cost
  input a := [.quotation a.test a.usage, ints a.xs]
  output a := [ints (sort a.before a.xs)]
  steps a := 200 * (2 * a.xs.length + 1) +
    (91 + a.steps) * (a.xs.length * (a.xs.length.log2 + 1))
  cost a := 200 * (2 * a.xs.length + 1) +
    (86 + a.cost) * (a.xs.length * (a.xs.length.log2 + 1))
  witness := ⟨⟨[], .cons (.prim (.cmp .lt)) .empty, .many, less, 1, 1⟩, by decide, less_order,
    fun _ _ _ _ => less_test _ _⟩
  property a left := ∃ ys, left = [ints ys] ∧ Sorted a.before a.xs ys
  property_holds a h := ⟨_, rfl, sort_perm _, sort_pairwise h.2.1 _,
    fun _ => sublist_sort h.2.1⟩

/-- A test of numbers as one of literals. -/
def onLiterals (before : Int → Int → Bool) : Literal → Literal → Bool
  | .int a, .int b => before a b
  | _, _ => false

theorem sort_contract : sortContract.Holds gamma dictionary defaultCosts «seq.sort[Int]».body := by
  intro a below ⟨hLength, _, hTest⟩
  have tests : Tests types dictionary (· ∈ a.xs.map .int) a.test (onLiterals a.before)
      a.steps a.cost := by
    intro x y hx hy
    obtain ⟨_, mx, rfl⟩ := List.mem_map.mp hx
    obtain ⟨_, my, rfl⟩ := List.mem_map.mp hy
    exact hTest _ mx _ my
  have := sort_rule rfl types_ok words_ok tests (a.xs.map .int)
    (by simp +contextual [Typed, names, Literal.dataType])
    (by rw [List.length_map]; simp only [InInt64]; omega) a.usage below
  rw [sort_map (before := a.before) (f := Literal.int) (fun _ _ => rfl), List.length_map] at this
  exact this.weaken (time_le ..) (time_le ..)

/-! ## On the target -/

theorem dictionary_bodies :
    ∀ p ∈ exportPrograms words, ∃ e, dictionary p.1 = some e ∧ e.body = p.2 := by
  intro p hp
  obtain ⟨⟨name, body, _⟩, hw, rfl⟩ := List.mem_map.mp hp
  simp only [words, List.mem_cons, List.not_mem_nil, or_false] at hw
  repeat (rcases hw with hw | hw; · cases hw; exact ⟨_, rfl, rfl⟩)
  cases hw; exact ⟨_, rfl, rfl⟩

theorem sort_target : TargetHolds sortContract (exportPrograms words) "seq.sort[Int]" types :=
  targetHolds_of_holds sort_contract dictionary_bodies (by simp [exportPrograms, words])

end Firth.Proofs.Stdlib.Sequence
