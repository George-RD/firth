import Firth.ProgramLogic
import elaborator.Firth.Erasure

/-!
What the moves around an anchored item do (`ErasureRel.anchored`).

An item that runs an anchored quotation has to find the caller's stack next
below what it takes, so erasure moves the values lying between them to the
top, runs the item beneath them, and moves what it left back above them.
`anchoredProgram_correct` says that this runs the item on exactly that stack,
leaves the moved values and the results in the order the body sees, and costs
a fixed amount for each value moved: 4 steps and, for each result put back, 1
more. With the default costs that is 3 for each value moved and 1 for each
result (`anchoredProgram_default_cost`).

This is about the code the moves emit. Which values erasure takes to be
between the item and the caller's stack is tracked, not proved, and the
checker types the result.
-/

namespace Firth.Elaborator
open Firth.Interpreter Firth.Logic

variable {gamma : Gamma} {dictionary : Dictionary} {costs : CostTable}

theorem toProgram_append (first second : KernelProgram) :
    toProgram (first ++ second) = (toProgram first).append (toProgram second) := by
  induction first with
  | nil => rfl
  | cons item rest ih => simp [toProgram, Program.append, ih]

/-- What `focusProgram` costs for a value `depth` places down. -/
def focusCost (costs : CostTable) : Nat → Nat
  | 0 => 0
  | 1 => costs.atom .swap
  | depth => costs.atom (.roll depth)

theorem rollOut_append (above : Stack) (value : Value) (below : Stack) :
    rollOut (above ++ value :: below) above.length = some (value, above ++ below) := by
  induction above with
  | nil => rfl
  | cons head rest ih => simp [rollOut, ih]

/-- `focusProgram` brings the value below `above` to the top. -/
theorem focusProgram_correct (span : Span) (above : Stack) (value : Value) (below : Stack) :
    Runs gamma dictionary costs (toProgram (focusProgram span above.length))
      (above ++ value :: below) (value :: (above ++ below))
      (min above.length 1) (focusCost costs above.length) := by
  match above with
  | [] => exact runs_empty _
  | [first] => exact runs_swap first value below
  | first :: second :: rest =>
      have rolled := runs_roll (gamma := gamma) (dictionary := dictionary) (costs := costs)
        (rollOut_append (first :: second :: rest) value below)
      simpa [focusProgram, focusCost, toProgram, atomList, located] using rolled

/-- Moving the bottom `back.length` of the values above `below` to the top,
one at a time, puts `back` above `front`, each in its own order. -/
theorem parkProgram_correct (span : Span) (front back below : Stack) (some_ : 0 < front.length) :
    Runs gamma dictionary costs (toProgram (parkProgram span front.length back.length))
      (front ++ back ++ below) (back ++ front ++ below)
      back.length (back.length * focusCost costs (front.length + back.length - 1)) := by
  have moves : ∀ (count : Nat) (front back : Stack), 0 < front.length → back.length = count →
      Runs gamma dictionary costs
        (toProgram (List.replicate count
          (focusProgram span (front.length + count - 1))).flatten)
        (front ++ back ++ below) (back ++ front ++ below)
        count (count * focusCost costs (front.length + count - 1)) := by
    intro count
    induction count with
    | zero =>
        intro front back _ empty
        have : back = [] := List.length_eq_zero_iff.mp empty
        subst this
        simpa [toProgram] using runs_empty (front ++ below)
    | succ count ih =>
        intro front back positive size
        have nonempty : back ≠ [] := by
          intro empty; simp [empty] at size
        obtain ⟨kept, last, rfl⟩ : ∃ kept last, back = kept ++ [last] :=
          ⟨back.dropLast, back.getLast nonempty, (List.dropLast_concat_getLast nonempty).symm⟩
        have keptSize : kept.length = count := by simpa using size
        have depth : front.length + (count + 1) - 1 = (front ++ kept).length := by
          simp [keptSize]
        have one := focusProgram_correct (gamma := gamma) (dictionary := dictionary)
          (costs := costs) span (front ++ kept) last below
        have rest := ih (last :: front) kept (by simp) keptSize
        have sameDepth : (last :: front).length + count - 1 = (front ++ kept).length := by
          simp [keptSize]
        rw [sameDepth] at rest
        rw [depth, List.replicate_succ, List.flatten_cons, toProgram_append]
        have both := runs_append one rest
        have atLeastOne : min (front ++ kept).length 1 = 1 := by
          simp; omega
        rw [atLeastOne] at both
        have start : front ++ kept ++ last :: below = front ++ (kept ++ [last]) ++ below := by simp
        have finish : kept ++ last :: front ++ below = kept ++ [last] ++ front ++ below := by simp
        rw [← start, ← finish]
        refine both.congr (Nat.add_comm 1 count) ?_
        rw [Nat.add_mul, Nat.one_mul, Nat.add_comm]
  exact moves back.length front back some_ rfl

/-- What `dipWrap` adds to the cost of `program`. -/
def dipCost (costs : CostTable) (span : Span) (program : KernelProgram) : Nat → Nat
  | 0 => 0
  | count + 1 =>
      costs.atom (.quotation (toProgram (dipWrap span count program))) + costs.atom .dip +
        dipCost costs span program count

/-- `dipWrap` runs a program beneath the values `above`: 3 steps for each. -/
theorem dipWrap_correct (span : Span) (above : Stack) {program : KernelProgram}
    {before after : Stack} {steps cost : Nat}
    (runs : Runs gamma dictionary costs (toProgram program) before after steps cost) :
    Runs gamma dictionary costs (toProgram (dipWrap span above.length program))
      (above ++ before) (above ++ after) (steps + 3 * above.length)
      (cost + dipCost costs span program above.length) := by
  induction above with
  | nil => simpa [dipWrap, dipCost] using runs
  | cons top rest ih =>
      have pushed := runs_quotation (gamma := gamma) (dictionary := dictionary) (costs := costs)
        (toProgram (dipWrap span rest.length program)) (top :: (rest ++ before))
      have ran := runs_dip (usage := programUsage (toProgram (dipWrap span rest.length program)))
        (value := top) ih
      refine (runs_cons pushed ran).congr ?_ ?_
      · simp; omega
      · simp only [dipCost]; omega

/-- An item run on the values it takes and the caller's stack, `caller`,
with the values `moved` between them moved out of its way: it runs on exactly
the stack it needs, and the moved values end up below what it left, in the
order they were in (`values`), or above it when they are only locals. -/
theorem anchoredProgram_correct (span : Span) (takes moved leaves caller : Stack)
    (values : Bool) {program : KernelProgram} {steps cost : Nat}
    (takesSome : 0 < takes.length) (movesSome : 0 < moved.length)
    (runs : Runs gamma dictionary costs (toProgram program) (takes ++ caller)
      (leaves ++ caller) steps cost) :
    Runs gamma dictionary costs
      (toProgram (anchoredProgram span takes.length moved.length leaves.length values program))
      (takes ++ moved ++ caller)
      (if values then leaves ++ moved ++ caller else moved ++ leaves ++ caller)
      (steps + 4 * moved.length + if values then leaves.length else 0)
      (cost + moved.length * focusCost costs (takes.length + moved.length - 1) +
        dipCost costs span program moved.length +
        if values then leaves.length * focusCost costs (moved.length + leaves.length - 1) else 0) := by
  have parked := parkProgram_correct (gamma := gamma) (dictionary := dictionary) (costs := costs)
    span takes moved caller takesSome
  have ran := dipWrap_correct span moved runs
  have both := runs_append (parked.congr_stacks rfl (List.append_assoc ..)) ran
  unfold anchoredProgram
  cases values with
  | false =>
      simp only [Bool.false_eq_true, if_false, List.append_nil, toProgram_append]
      exact (both.congr (by omega) (by omega)).congr_stacks rfl (List.append_assoc ..).symm
  | true =>
      have restored := parkProgram_correct (gamma := gamma) (dictionary := dictionary)
        (costs := costs) span moved leaves caller movesSome
      simp only [if_true, toProgram_append, restoreProgram]
      exact (runs_append (both.congr_stacks rfl (List.append_assoc ..).symm) restored).congr
        (by omega) (by omega)

theorem dipCost_default (span : Span) (program : KernelProgram) (count : Nat) :
    dipCost defaultCosts span program count = 2 * count := by
  induction count with
  | zero => rfl
  | succ count ih =>
      rw [dipCost, ih]
      simp only [defaultCosts]; omega

theorem focusCost_default {depth : Nat} (positive : 0 < depth) :
    focusCost defaultCosts depth = 1 := by
  match depth with
  | 1 | _ + 2 => rfl

/-- `anchoredProgram_correct` with the default costs: moving values out of an
item's way costs 3 for each, and 1 for each result when some of them are not
locals. -/
theorem anchoredProgram_default_cost (span : Span) (takes moved leaves caller : Stack)
    (values : Bool) {program : KernelProgram} {steps cost : Nat}
    (takesSome : 0 < takes.length) (movesSome : 0 < moved.length)
    (runs : Runs gamma dictionary defaultCosts (toProgram program) (takes ++ caller)
      (leaves ++ caller) steps cost) :
    Runs gamma dictionary defaultCosts
      (toProgram (anchoredProgram span takes.length moved.length leaves.length values program))
      (takes ++ moved ++ caller)
      (if values then leaves ++ moved ++ caller else moved ++ leaves ++ caller)
      (steps + 4 * moved.length + if values then leaves.length else 0)
      (cost + 3 * moved.length + if values then leaves.length else 0) := by
  refine (anchoredProgram_correct span takes moved leaves caller values takesSome movesSome
    runs).congr rfl ?_
  rw [dipCost_default, focusCost_default (by omega)]
  cases values with
  | false => simp; omega
  | true =>
      cases leaves with
      | nil => simp; omega
      | cons first rest =>
          rw [focusCost_default (by simp; omega)]
          simp only [if_true]; omega

end Firth.Elaborator
