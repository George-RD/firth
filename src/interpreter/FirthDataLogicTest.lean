import Firth.SeqLogic
import FirthReferenceRun
import exports.Programs.GenericSeqs

/-!
Tests of `Firth.DataLogic` and `Firth.SeqLogic`. Beside each rule is a wrong
statement close to a right one: another field order, another case, a limit one
too low. `refute` proves that the wrong statement is false, by running the
program, so what is tested is that the logic does not reach it and that nothing
should. The expected values are written by hand.
-/

namespace Firth.DataLogicTest
open Firth.Interpreter Firth.Logic
open Firth.World (bytesLt)

/-- A record with two fields of one type, and a variant. -/
def types : Decls := [
  { name := "Point", cases := [{ name := "pack", fields := [("x", .int), ("y", .int)] }] },
  { name := "Shape", cases := [{ name := "dot", fields := [] },
      { name := "circle", fields := [("radius", .int)] },
      { name := "label", fields := [("text", .text), ("at", .named "Point")] }] }]

abbrev gamma : Gamma := standardGamma types
abbrev int (value : Int) : Value := .literal (.int value)
abbrev bool (value : Bool) : Value := .literal (.bool value)
abbrev point (x y : Int) : Literal := .node "Point" 0 [.int x, .int y]
abbrev prim (key : PrimKey) : Program := .cons (.prim key) .empty
def none_ : Dictionary := fun _ => none

/-- What `run` leaves, with its steps and cost. -/
def outcome (dictionary : Dictionary) (program : Program) (stack : Stack) (fuel : Nat) :
    Option (Stack × Nat × Nat) :=
  match run gamma dictionary defaultCosts fuel { stack, program } with
  | .terminal final steps cost => some (final.stack, steps, cost)
  | _ => none

/-- A `RunsWithin` fact is false if `run` leaves another stack or costs more. -/
theorem refute {dictionary : Dictionary} {program : Program} {before after : Stack}
    {steps cost : Nat} (h : RunsWithin gamma dictionary defaultCosts program before after steps cost)
    {result : Option (Stack × Nat × Nat)}
    (hRun : outcome dictionary program before steps = result) :
    ∃ s c, result = some (after, s, c) ∧ c ≤ cost := by
  obtain ⟨s, c, _, hc, h⟩ := run_of_runsWithin h (Nat.le_refl _)
  exact ⟨s, c, by rw [← hRun, outcome, h], hc⟩

/-! ## Declared types -/

-- The last field is on top of the stack.
example (x y : Int) : RunsWithin gamma none_ defaultCosts (prim (.node .make "Point" 0))
    [int y, int x] [.literal (point x y)] 1 1 := by
  data_chain

example : ¬ RunsWithin gamma none_ defaultCosts (prim (.node .make "Point" 0))
    [int 2, int 1] [.literal (point 2 1)] 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := some ([.literal (point 1 2)], 1, 1)) rfl
  simp at h

example (x y : Int) : RunsWithin gamma none_ defaultCosts (prim (.node (.get 1) "Point" 0))
    [.literal (point x y)] [int y] 1 1 := by
  data_chain

example : ¬ RunsWithin gamma none_ defaultCosts (prim (.node (.get 1) "Point" 0))
    [.literal (point 1 2)] [int 1] 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := some ([int 2], 1, 1)) rfl
  simp at h

example (x y z : Int) : RunsWithin gamma none_ defaultCosts (prim (.node (.put 0) "Point" 0))
    [int z, .literal (point x y)] [.literal (point z y)] 1 1 := by
  data_chain

example : ¬ RunsWithin gamma none_ defaultCosts (prim (.node (.put 0) "Point" 0))
    [int 9, .literal (point 1 2)] [.literal (point 1 9)] 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := some ([.literal (point 9 2)], 1, 1)) rfl
  simp at h

example (r : Int) : RunsWithin gamma none_ defaultCosts (prim (.caseOf "Shape"))
    [.literal (.node "Shape" 1 [.int r])] [int 1] 1 1 := by
  data_chain

-- A field of another case, and a value of another type, have no run at all.
example (after : Stack) : ¬ RunsWithin gamma none_ defaultCosts
    (prim (.node (.get 0) "Shape" 1)) [.literal (.node "Shape" 0 [])] after 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := none) rfl
  simp at h

example (after : Stack) : ¬ RunsWithin gamma none_ defaultCosts
    (prim (.node .make "Shape" 1)) [bool true] after 1 1 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := none) rfl
  simp at h

-- `eq` and the sequence operations at a declared type.
example (p q : Literal) (hp : p.dataType = .named "Point") (rest : List Literal) :
    RunsWithin gamma none_ defaultCosts
      (.cons (.prim (.seq .push (.named "Point"))) <| .cons (.lit (.int 0)) <|
        prim (.seq .at (.named "Point")))
      [.literal p, .literal (.seq (.named "Point") (q :: rest))] [.literal q] 3 3 := by
  have h : (q :: rest ++ [p])[0]? = some q := rfl
  data_chain

/-! ## Branches

`clamp` leaves the number, or 0 if it is outside 0 to 9. Its longest path costs
12: the condition 7, the two quotations and the `if` 3, and then a `drop` and a
literal. -/

def clamp : Program :=
  .cons .dup <| .cons (.lit (.int 0)) <| .cons (.prim (.cmp .ge)) <|
  .cons (.pick 1) <| .cons (.lit (.int 9)) <| .cons (.prim (.cmp .le)) <|
  .cons (.prim (.bool .and)) <|
  .cons (.quotation .empty) <| .cons (.quotation (.cons .drop <| .cons (.lit (.int 0)) .empty)) <|
  .cons .ifThenElse .empty

def clamped (value : Int) : Int := if 0 ≤ value ∧ value ≤ 9 then value else 0

example (value : Int) (below : Stack) : RunsWithin gamma none_ defaultCosts clamp
    (int value :: below) (int (clamped value) :: below) 12 12 := by
  data_chain <;> simp_all [clamped] <;> omega

-- One less than the longest path costs.
example : ¬ RunsWithin gamma none_ defaultCosts clamp [int 10] [int 0] 12 11 := by
  intro h; obtain ⟨_, _, h, hc⟩ := refute h (result := some ([int 0], 12, 12)) rfl
  simp at h; omega

-- The path where the condition fails cannot be passed over.
example : True := by
  fail_if_success
    have : ∀ value, RunsWithin gamma none_ defaultCosts clamp [int value] [int value] 12 12 := by
      intro value; data_chain
  trivial

example (a b : Bool) : RunsWithin gamma none_ defaultCosts
    (.cons (.prim (.bool .not)) <| prim (.bool .or)) [bool b, bool a] [bool (a || !b)] 2 2 := by
  data_chain

/-! ## The order of texts -/

#guard bytesLt [97, 98] [97, 99] && !bytesLt [97, 99] [97, 98]
-- A proper prefix comes first, and a longer text can come before a shorter one.
#guard bytesLt [97] [97, 0] && !bytesLt [97, 0] [97] && bytesLt [97, 98, 99] [98]
-- Bytes compare as numbers, so 200 is not a negative number.
#guard bytesLt [97] [200] && !bytesLt [200] [97]

/-! ## `fold`

The bodies in the rule are those the compiler makes of `fold` and `fold-from` in
`examples/programs/generic-seqs.firth`, here for two instances. -/

section Exported
open Firth.Exports.Programs.GenericSeqs

example : «fold[Int,Seq(Bool)]».body = Fold.fold "fold-from[Int,Seq(Bool)]" := rfl
example : dictionary "fold-from[Int,Seq(Bool)]" = some
    { type := ReferenceRun.adapterWordType
      body := Fold.foldFrom .int "fold-from[Int,Seq(Bool)]" } := rfl
example : «fold-from[Int,Seq(Int)]».body = Fold.foldFrom .int "fold-from[Int,Seq(Int)]" := rfl

-- Another element type, or a call of another instance, is another body.
example : «fold-from[Int,Seq(Int)]».body ≠ Fold.foldFrom .bool "fold-from[Int,Seq(Int)]" := by
  simp [«fold-from[Int,Seq(Int)]».body, Fold.foldFrom]
example : «fold-from[Int,Seq(Int)]».body ≠ Fold.foldFrom .int "fold-from[Int,Seq(Bool)]" := by
  simp [«fold-from[Int,Seq(Int)]».body, Fold.foldFrom, Fold.next]

end Exported

def sumDictionary : Dictionary
  | "fold" => some { type := ReferenceRun.adapterWordType, body := Fold.fold "from" }
  | "from" => some { type := ReferenceRun.adapterWordType, body := Fold.foldFrom .int "from" }
  | _ => none

/-- `acc x -- acc - x`, whose result depends on the order of its arguments. -/
def minus : Program := prim (.int .sub)

def lessItem : Value → Literal → Value
  | .literal (.int acc), .int item => int (acc - item)
  | acc, _ => acc

/-- Folding `-` over up to 1,000 numbers of at most 1,000 stays inside i64. -/
theorem fold_minus (items : List Int) (hLength : items.length ≤ 1000)
    (hItems : ∀ i ∈ items, 0 ≤ i ∧ i ≤ 1000) (below : Stack) :
    RunsWithin gamma sumDictionary defaultCosts (Fold.fold "from")
      (.quotation minus .many :: int 0 :: .literal (.intSeq items) :: below)
      ((items.map Literal.int).foldl lessItem (int 0) :: below)
      (17 + 33 * items.length) (17 + 30 * items.length) := by
  have := fold_rule (decls := types) (dictionary := sumDictionary)
    (from_ := "from") (usage := .many) (f := minus)
    (items := items.map Literal.int) (element := .int) rfl rfl
    (by simp only [InInt64, List.length_map]; omega)
    (fun i acc => ∃ total, acc = int total ∧ -(1000 * (i : Int)) ≤ total ∧ total ≤ 0) lessItem
    (start := int 0) (steps := 1) (cost := 1) ⟨0, rfl, by omega, by omega⟩ (by
      rintro i item acc hItem ⟨total, rfl, hTotal⟩
      have hi : i < items.length := by
        simpa using (List.getElem?_eq_some_iff.mp hItem).1
      obtain ⟨value, hValue, rfl⟩ : ∃ value, items[i]? = some value ∧ .int value = item := by
        simpa using hItem
      have := hItems value (List.mem_of_getElem? hValue)
      refine ⟨fun below => ?_, _, rfl, by omega, by omega⟩
      have : InInt64 (total - value) := by simp only [InInt64]; omega
      data_chain)
  simpa using this.1 below

-- 0 - 1 - 2 - 3, at the cost the bound gives: 17 + 3 · 30.
#guard outcome sumDictionary (Fold.fold "from")
  [.quotation minus .many, int 0, .literal (.intSeq [1, 2, 3])] 1000 == some ([int (-6)], 116, 107)

-- A wrong result is false, and so is a cost one too low.
example : ¬ RunsWithin gamma sumDictionary defaultCosts (Fold.fold "from")
    [.quotation minus .many, int 0, .literal (.intSeq [1, 2, 3])] [int 6] 116 107 := by
  intro h; obtain ⟨_, _, h, _⟩ := refute h (result := some ([int (-6)], 116, 107)) rfl
  simp at h

example : ¬ RunsWithin gamma sumDictionary defaultCosts (Fold.fold "from")
    [.quotation minus .many, int 0, .literal (.intSeq [1, 2, 3])] [int (-6)] 116 106 := by
  intro h; obtain ⟨_, _, h, hc⟩ := refute h (result := some ([int (-6)], 116, 107)) rfl
  simp at h; omega

/-- `fold-from` that forgets to move on: the planted bug a word's body is
compared with the rule's for. -/
def stuckNext : Program :=
  match Fold.next .int "from" with
  | .cons a (.cons b (.cons _ rest)) => .cons a (.cons b (.cons (.lit (.int 0)) rest))
  | other => other

def stuckFrom : Program :=
  match Fold.foldFrom .int "from" with
  | .cons a (.cons b (.cons c (.cons d (.cons _ rest)))) =>
      .cons a (.cons b (.cons c (.cons d (.cons (.quotation stuckNext) rest))))
  | other => other

def stuckDictionary : Dictionary
  | "from" => some { type := ReferenceRun.adapterWordType, body := stuckFrom }
  | name => sumDictionary name

-- The rule's premise does not hold of it, and it does not terminate.
example : stuckDictionary "from" ≠
    some { type := ReferenceRun.adapterWordType, body := Fold.foldFrom .int "from" } := by
  simp [stuckDictionary, stuckFrom, stuckNext, Fold.foldFrom, Fold.next]
#guard outcome stuckDictionary (Fold.fold "from")
  [.quotation minus .many, int 0, .literal (.intSeq [1, 2, 3])] 1000 == none

end Firth.DataLogicTest
