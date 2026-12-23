import Firth.DataLogic

/-!
# The rule for a fold

A generic word has no kernel program of its own (`dec.generic-words`): each
instance has one, and two instances differ only in the types in primitive keys
and in the names of the words they call. So the bodies of `fold` and of the
`fold-from` under it (`examples/programs/generic-seqs.firth`) are written here as
functions of those, and `fold_rule` holds of every dictionary that has them, under
any name and at any element type. An exported instance meets the premises by `rfl`,
which is where Lean checks that the exported body is this one
(`FirthDataLogicTest`).

The rule is for a program that is proved, and not a contract to carry over from
the library: its callback may call words the library has never seen.
-/

namespace Firth.Logic
open Firth.Interpreter

/-- `f` is a program that takes the values `before` to `after` within the
bounds, whatever lies below them. -/
abbrev Callback (gamma : Gamma) (dictionary : Dictionary) (f : Program) (before after : Stack)
    (steps cost : Nat) : Prop :=
  ∀ below, RunsWithin gamma dictionary defaultCosts f (before ++ below) (after ++ below) steps cost

namespace Fold

/-- The kernel program of `fold`, where `from_` is its `fold-from`. -/
def fold (from_ : String) : Program :=
  .cons (.roll 2) <| .cons (.lit (.int 0)) <| .cons (.roll 3) <| .cons (.roll 3) <|
  .cons (.word from_) <| .empty

/-- What `fold-from`, itself called `self`, does with one element: the next index,
the callback on the accumulator and the element, and the rest. -/
def next (element : DataType) (self : String) : Program :=
  .cons (.pick 3) <| .cons (.pick 3) <| .cons (.lit (.int 1)) <| .cons (.prim (.int .add)) <|
  .cons (.roll 3) <| .cons (.roll 5) <| .cons (.roll 5) <| .cons (.prim (.seq .at element)) <|
  .cons (.pick 4) <| .cons (.roll 5) <| .cons (.roll 5) <| .cons (.roll 5) <|
  .cons (.quotation (.cons (.quotation (.cons (.quotation (.cons .call .empty)) <|
    .cons .dip .empty)) <| .cons .dip .empty)) <|
  .cons .dip <| .cons (.roll 3) <| .cons (.roll 3) <| .cons (.word self) .empty

/-- The kernel program of `fold-from`. -/
def foldFrom (element : DataType) (self : String) : Program :=
  .cons (.pick 2) <| .cons (.pick 4) <| .cons (.prim (.seq .len element)) <|
  .cons (.prim (.cmp .lt)) <| .cons (.quotation (next element self)) <|
  .cons (.quotation (.cons .drop <| .cons .swap <| .cons .drop <| .cons .swap <| .cons .drop .empty)) <|
  .cons .ifThenElse .empty

end Fold

section Fold
variable {decls : Decls} {dictionary : Dictionary} {element : DataType} {from_ : String}
  {fromType : WordType}

/-- `fold-from` at index `i`: it folds what is left of the sequence. The
callback has to be right only for the elements, and only from an accumulator the
invariant allows. -/
theorem fold_from_rule (known : element.declared decls = true)
    (hFrom : dictionary from_ = some { type := fromType, body := Fold.foldFrom element from_ })
    {f : Program} {usage : Usage} {items : List Literal} (hLength : InInt64 items.length)
    (invariant : Nat → Value → Prop) (combine : Value → Literal → Value) {steps cost : Nat}
    (hStep : ∀ i item acc, items[i]? = some item → invariant i acc →
      Callback (standardGamma decls) dictionary f [.literal item, acc] [combine acc item] steps
        cost ∧ invariant (i + 1) (combine acc item))
    (left i : Nat) (hLeft : i + left = items.length) (acc : Value) (h : invariant i acc)
    (below : Stack) :
    RunsWithin (standardGamma decls) dictionary defaultCosts (Fold.foldFrom element from_)
        (.quotation f usage :: acc :: .literal (.int i) :: .literal (.seq element items) :: below)
        ((items.drop i).foldl combine acc :: below) (12 + (32 + steps) * left)
        (12 + (29 + cost) * left) ∧
      invariant items.length ((items.drop i).foldl combine acc) := by
  induction left generalizing i acc with
  | zero =>
    have hEnd : items.length ≤ i := by omega
    rw [List.drop_eq_nil_of_le hEnd]
    refine ⟨?_, by rwa [← hLeft]⟩
    data_chain
    all_goals omega
  | succ left ih =>
    have hi : i < items.length := by omega
    have hItem : items[i]? = some items[i] := List.getElem?_eq_getElem hi
    have hOne := hStep i items[i] acc hItem h
    have later := ih (i + 1) (by omega) (combine acc items[i]) hOne.2
    rw [List.drop_eq_getElem_cons hi, List.foldl_cons]
    refine ⟨?_, later.2⟩
    have hCall := hOne.1
    have hLater := later.1
    rw [Int.natCast_add] at hLater
    simp only [InInt64] at hLength
    have s : (32 + steps) * (left + 1) = (32 + steps) * left + (32 + steps) := Nat.mul_succ ..
    have c : (29 + cost) * (left + 1) = (29 + cost) * left + (29 + cost) := Nat.mul_succ ..
    data_chain [hLater.word hFrom, hCall _]

/-- `fold` runs its callback once for each element, first to last, and leaves
`List.foldl`. An invariant of the accumulator, by how many elements it has taken
in, holds at each call and of the result.

`usage` is the one the callback's quotation has on the stack. When the callback
comes from `compose` that is a computed term. If it depends on a variable, as when
the quotation it captures has a general usage, leave `usage` general or to be found
from the goal: a fact that names `.many` is then about another stack. With concrete
usages it reduces, and naming the result works. -/
theorem fold_rule (known : element.declared decls = true)
    (hFrom : dictionary from_ = some { type := fromType, body := Fold.foldFrom element from_ })
    {f : Program} {usage : Usage} {items : List Literal} (hLength : InInt64 items.length)
    (invariant : Nat → Value → Prop) (combine : Value → Literal → Value) {steps cost : Nat}
    {start : Value} (hStart : invariant 0 start)
    (hStep : ∀ i item acc, items[i]? = some item → invariant i acc →
      Callback (standardGamma decls) dictionary f [.literal item, acc] [combine acc item] steps
        cost ∧ invariant (i + 1) (combine acc item)) :
    (∀ below, RunsWithin (standardGamma decls) dictionary defaultCosts (Fold.fold from_)
        (.quotation f usage :: start :: .literal (.seq element items) :: below)
        (items.foldl combine start :: below) (17 + (32 + steps) * items.length)
        (17 + (29 + cost) * items.length)) ∧
      invariant items.length (items.foldl combine start) := by
  have all := fun below => fold_from_rule (usage := usage) known hFrom hLength invariant
    combine hStep items.length 0 (by omega) start hStart below
  simp only [List.drop_zero, Int.natCast_zero] at all
  refine ⟨fun below => ?_, (all []).2⟩
  have hAll := (all below).1
  data_chain [hAll.word hFrom]

end Fold

end Firth.Logic
