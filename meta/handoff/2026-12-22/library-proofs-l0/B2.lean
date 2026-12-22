import B1
import Firth.SeqLogic
import proofs.Inventory.Spec
namespace L0
open Firth.Interpreter Firth.Logic L0Batch
open Firth.Proofs.Inventory.Spec

/-- The SPEC's rule for one order is the one already proved about. -/
theorem grant_eq (whole : Bool) {left want : Int} (h : 0 ≤ left) (hw : 1 ≤ want) :
    allocateOne whole left want =
      (left - amount whole left want, amount whole left want, (code whole left want : Int)) := by
  have hZero : ¬ want = 0 := by omega
  by_cases h0 : left = 0 <;> by_cases hle : want ≤ left <;> cases whole <;>
    simp only [allocateOne, amount, code, Int.min_def, h0, hle, if_true, if_false,
      Bool.false_eq_true, ↓reduceIte] <;> (repeat' split) <;>
    first | (exfalso; omega) | (simp only [Prod.mk.injEq]; omega) | (simp; done)
  trace_state

def allocation (left : Int) (grants : List Literal) : Value :=
  .literal (.node "Allocation" 0 [.int left, .seq (.named "Grant") grants])

theorem grant_next_rule (whole : Bool) (left want : Int) (grants : List Literal)
    (h : 0 ≤ left ∧ left ≤ 1000000) (hw : 1 ≤ want) (st : Stack) :
    RunsWithin gamma dictionary defaultCosts «batch.grant-next».body
      (.literal (policy whole) :: .literal (.int want) :: allocation left grants :: st)
      (allocation (left - amount whole left want) (grants ++ [grant whole left want]) :: st)
      44 44 := by
  have hAmount : 0 ≤ amount whole left want ∧ amount whole left want ≤ left := by
    simp only [amount]; repeat' split
    all_goals omega
  data_chain [(grant_rule whole left want _).word «batch.grant».entry]

def takeOrder (whole : Bool) : Value → Literal → Value
  | .literal (.node _ _ [.int left, .seq _ grants]), .int want =>
      allocation (left - amount whole left want) (grants ++ [grant whole left want])
  | value, _ => value

/-- The grants of the SPEC's result, as the program holds them. -/
def grantsOf (result : Int × List Int × List Int) : List Literal :=
  List.zipWith (fun q c => .node "Grant" 0 [.int q, reason c.toNat]) result.2.1 result.2.2

theorem foldl_takeOrder (whole : Bool) (qs : List Int) (hq : ∀ q ∈ qs, 1 ≤ q) :
    ∀ (left : Int) (grants : List Literal), 0 ≤ left →
      (qs.map Literal.int).foldl (takeOrder whole) (allocation left grants) =
        allocation (allocateAll whole left qs).1 (grants ++ grantsOf (allocateAll whole left qs)) := by
  induction qs with
  | nil => intro left grants _; simp [allocateAll, grantsOf]
  | cons q qs ih =>
    intro left grants h
    have hq1 := hq q (by simp)
    have one := grant_eq whole h hq1
    have hLeft : 0 ≤ left - amount whole left q := by
      simp only [amount]; repeat' split
      all_goals omega
    simp only [List.map_cons, List.foldl_cons]
    refine (ih (fun q h => hq q (by simp [h])) _ _ hLeft).trans ?_
    simp [allocateAll, one, grantsOf, grant]

theorem grant_all_rule (whole : Bool) (available : Int) (qs : List Int)
    (h : 0 ≤ available ∧ available ≤ 1000000) (hq : ∀ q ∈ qs, 1 ≤ q)
    (hLength : InInt64 (qs.map Literal.int).length) (st : Stack) :
    RunsWithin gamma dictionary defaultCosts «batch.grant-all».body
      (.literal (.seq .int (qs.map .int)) :: .literal (policy whole) :: .literal (.int available) :: st)
      (allocation (allocateAll whole available qs).1 (grantsOf (allocateAll whole available qs)) :: st)
      (31 + 83 * qs.length) (31 + 79 * qs.length) := by
  have fold := fold_rule (usage := .many) (element := .int) (decls := types) rfl
    «seq.fold-from[Int,@Allocation]».entry «seq.fold-next[Int,@Allocation]».entry
    (f := .cons (.push (.literal (policy whole))) (.cons (.word "batch.grant-next") .empty))
    hLength (steps := 46) (cost := 45)
    (fun _ value => ∃ left grants, value = allocation left grants ∧ 0 ≤ left ∧ left ≤ 1000000)
    (takeOrder whole) (start := allocation available []) ⟨_, _, rfl, h⟩ (by
      rintro i item acc hItem ⟨left, grants, rfl, hLeft⟩
      obtain ⟨q, hGet, rfl⟩ := List.getElem?_map .. ▸ hItem |> Option.map_eq_some_iff.mp
      have hq1 := hq q (List.mem_of_getElem? hGet)
      refine ⟨fun below => ?_, _, _, rfl, ?_⟩
      · data_chain [(grant_next_rule whole left q grants hLeft hq1 _).word «batch.grant-next».entry]
      · simp only [amount]; repeat' split
        all_goals omega)
  rw [foldl_takeOrder whole qs hq _ _ h.1] at fold
  simp only [List.length_map, List.nil_append] at fold
  data_chain [(fold.1 _).word «seq.fold[Int,@Allocation]».entry]
end L0
#print axioms L0.grant_all_rule
