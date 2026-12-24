import proofs.Stdlib.Sequence

/-!
Checks beside `Sequence.lean`. The exported sort runs on known numbers, with the expected
order written by hand, and its cost is compared with the proved bound. A version of the words
with a planted fault does not meet the premise of the rules, and leaves what `Sorted`
refuses. `Sorted` also refuses sequences that are nearly right.
-/

namespace Firth.Proofs.Stdlib.SequenceCheck
open Firth.Interpreter Firth.Logic Firth.Logic.Sort Firth.SortModel
open Firth.Exports.Stdlib.Sequence Firth.Proofs.Stdlib.Sequence

private def outcome (dictionary : Dictionary) (test : Program) (xs : List Int) :
    Option (List Literal × Nat × Nat) :=
  match run gamma dictionary defaultCosts 1000000
      { stack := [.quotation test .many, ints xs], program := «seq.sort[Int]».body } with
  | .terminal ⟨[.literal (.seq .int items)], _⟩ steps cost => some (items, steps, cost)
  | _ => none

private def sorted (dictionary : Dictionary) (test : Program) (xs : List Int) :
    Option (List Literal) :=
  (outcome dictionary test xs).map (·.1)

private def are (xs : List Int) : Option (List Literal) := some (xs.map .int)

private def isLess : Program := .cons (.prim (.cmp .lt)) .empty

/-- Compares the tens of two numbers only, so that 12 and 15 are as good as equal. -/
private def tens : Program :=
  .cons (.lit (.int 10)) <| .cons (.prim (.int .div)) <| .cons .swap <|
  .cons (.lit (.int 10)) <| .cons (.prim (.int .div)) <| .cons (.prim (.cmp .gt)) .empty

#guard sorted dictionary isLess [] == are []
#guard sorted dictionary isLess [5] == are [5]
#guard sorted dictionary isLess [3, -1, 2, 3, 0] == are [-1, 0, 2, 3, 3]
#guard sorted dictionary isLess [1, 2, 3, 4, 5, 6, 7] == are [1, 2, 3, 4, 5, 6, 7]
#guard sorted dictionary isLess [7, 6, 5, 4, 3, 2, 1] == are [1, 2, 3, 4, 5, 6, 7]
#guard sorted dictionary (.cons (.prim (.cmp .gt)) .empty) [3, -1, 2] == are [3, 2, -1]
-- Numbers with the same tens keep the order they had.
#guard sorted dictionary tens [25, 12, 21, 15, 3, 11] == are [3, 12, 15, 11, 25, 21]

/-! ## The bounds -/

/-- The measured cost and the proved bound, for a test that costs 1. -/
private def costs (xs : List Int) : Option (Nat × Nat) := do
  let (_, _, cost) ← outcome dictionary isLess xs
  pure (cost, sortContract.cost ⟨xs, isLess, .many, less, 1, 1⟩)

#guard [0, 1, 2, 3, 4, 5, 8, 9, 31, 32, 33, 100].all fun n =>
  (costs ((List.range n).map fun i => (i * 37 % 101 : Nat))).any fun (cost, bound) => cost ≤ bound

/-! ## Tests that the contract and the rules take

A premise that asks the test about every value of its type would leave these two out. -/

/-- What `tens` says of two numbers. -/
private def byTens (a b : Int) : Bool := decide (a / 10 < b / 10)

/-- `tens` divides, so it answers for an `Int` and faults on a number that is none. The
contract takes it for every sequence of `Int`s. -/
example (xs : List Int) (hLength : xs.length < 2 ^ 63) (hInts : ∀ x ∈ xs, InInt64 x) :
    sortContract.pre ⟨xs, tens, .many, byTens, 6, 6⟩ := by
  refine ⟨hLength, ⟨by simp [byTens]; omega, by simp [byTens]; omega⟩, fun x mx y my below => ?_⟩
  have hx := hInts x mx
  have hy := hInts y my
  simp only [InInt64] at hx hy
  simp only [byTens, tens, List.cons_append, List.nil_append]
  data_chain

/-- `record Card { suit:Text rank:Int }` -/
private def cards : Decls := [⟨"Card", [⟨"pack", [("suit", .text), ("rank", .int)]⟩]⟩]

/-- `[ locals { a b } { a Card.rank b Card.rank prim < } ]` -/
private def byRank : Program :=
  .cons .swap <| .cons (.prim (.node (.get 1) "Card" 0)) <| .cons .swap <|
  .cons (.prim (.node (.get 1) "Card" 0)) <| .cons (.prim (.cmp .lt)) .empty

private def rank : Literal → Int
  | .node _ _ [_, .int rank] => rank
  | _ => 0

/-- `byRank` answers for the values that are cards, which is what the rules ask. -/
example (dictionary : Dictionary) :
    Tests cards dictionary (fun x => ∃ suit rank, x = .node "Card" 0 [.text suit, .int rank])
      byRank (fun a b => decide (rank a < rank b)) 5 5 := by
  rintro _ _ ⟨s, r, rfl⟩ ⟨t, q, rfl⟩ below
  have fields : cards.fields? "Card" 0 = some [.text, .int] := rfl
  simp only [byRank, rank, List.cons_append, List.nil_append]
  data_chain

/-! ## Planted faults -/

/-- A `seq.skip` that leaves the first half again. -/
private def firstTwice : Dictionary := fun name =>
  if name = names.skip then dictionary names.take else dictionary name

#guard sorted firstTwice isLess [2, 1] == are [2, 2]

example : ¬ Words firstTwice names := fun h => by
  obtain ⟨_, h⟩ := h.skip
  have h : some «seq.take[Int]».body = some (Body.skip names) := congrArg (·.map (·.body)) h
  simp [«seq.take[Int]».body, Body.skip] at h

-- What it leaves is not the numbers it was given.
example : ¬ Sorted less [2, 1] [2, 2] := fun h => absurd (h.same.mem_iff (a := 1)) (by decide)

-- `<=` is no order: of two equal numbers each would have to come first, and the sort would
-- exchange them.
example : ¬ Order fun a b : Int => decide (a ≤ b) := fun h => absurd (h.asymm 1 1 rfl) (by decide)

-- A number twice, a pair in the wrong order, and two equal ones exchanged.
example : ¬ Sorted byTens [12, 3] [3, 12, 12] := fun h => absurd h.same.length_eq (by decide)
example : ¬ Sorted byTens [12, 3] [12, 3] := fun h => absurd h.order (by decide)
example : ¬ Sorted byTens [12, 11] [11, 12] := fun h =>
  absurd (h.stable [12, 11] (.refl _) (by decide)) (by decide)

end Firth.Proofs.Stdlib.SequenceCheck
