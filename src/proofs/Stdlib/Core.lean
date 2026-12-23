import Firth.ProgramLogic
import exports.Stdlib.Core

/-!
`core.min-int` and `core.max-int` from `stdlib/core.firth`, proved from their
exported kernel programs under `int64Gamma`. Both compare with `<` alone, so
no arithmetic can overflow and every pair of i64 values is covered.

Each word is written with locals, so its body reaches the two arguments with
`pick`, and each branch of its `if` drops the one it does not leave. Each
branch is proved by `runs_chain`, which settles the `if` from the hypothesis
on the comparison.
-/

namespace Firth.Proofs.Stdlib.Core
open Firth.Interpreter
open Firth.Logic
open Firth.ReferenceRun
open Firth.Exports.Stdlib.Core

theorem min_int_of_lt (a b : Int) (tail : Stack) (h : a < b) :
    Runs int64Gamma dictionary defaultCosts «core.min-int».body
      (.literal (.int b) :: .literal (.int a) :: tail) (.literal (.int a) :: tail) 7 7 := by
  runs_chain

theorem min_int_of_not_lt (a b : Int) (tail : Stack) (h : ¬ a < b) :
    Runs int64Gamma dictionary defaultCosts «core.min-int».body
      (.literal (.int b) :: .literal (.int a) :: tail) (.literal (.int b) :: tail) 8 8 := by
  runs_chain

theorem max_int_of_lt (a b : Int) (tail : Stack) (h : a < b) :
    Runs int64Gamma dictionary defaultCosts «core.max-int».body
      (.literal (.int b) :: .literal (.int a) :: tail) (.literal (.int b) :: tail) 8 8 := by
  runs_chain

theorem max_int_of_not_lt (a b : Int) (tail : Stack) (h : ¬ a < b) :
    Runs int64Gamma dictionary defaultCosts «core.max-int».body
      (.literal (.int b) :: .literal (.int a) :: tail) (.literal (.int a) :: tail) 7 7 := by
  runs_chain

/-- `core.min-int` leaves the smaller of its two arguments, `min a b`, within 8
transitions at a cost of at most 8. -/
theorem min_int (a b : Int) (tail : Stack) :
    RunsWithin int64Gamma dictionary defaultCosts «core.min-int».body
      (.literal (.int b) :: .literal (.int a) :: tail) (.literal (.int (min a b)) :: tail) 8 8 := by
  by_cases h : a < b
  · rw [Int.min_eq_left (Int.le_of_lt h)]; exact (min_int_of_lt a b tail h).within.weaken (by omega) (by omega)
  · rw [Int.min_eq_right (by omega)]; exact (min_int_of_not_lt a b tail h).within

/-- `core.max-int` leaves the larger of its two arguments, `max a b`, within 8
transitions at a cost of at most 8. -/
theorem max_int (a b : Int) (tail : Stack) :
    RunsWithin int64Gamma dictionary defaultCosts «core.max-int».body
      (.literal (.int b) :: .literal (.int a) :: tail) (.literal (.int (max a b)) :: tail) 8 8 := by
  by_cases h : a < b
  · rw [Int.max_eq_right (Int.le_of_lt h)]; exact (max_int_of_lt a b tail h).within
  · rw [Int.max_eq_left (by omega)]; exact (max_int_of_not_lt a b tail h).within.weaken (by omega) (by omega)

/-- `core.min-int`'s contract: for every pair of integers `a b`, `min a b`
within 8 transitions at a cost of at most 8. -/
def minIntContract : WordContract where
  Args := Int × Int
  pre _ := True
  input args := [.literal (.int args.2), .literal (.int args.1)]
  output args := [.literal (.int (min args.1 args.2))]
  steps _ := 8
  cost _ := 8
  witness := ⟨(0, 0), trivial⟩

/-- The recorded contract of `core.min-int`, under the i64 registry. -/
theorem min_int_contract :
    minIntContract.Holds int64Gamma dictionary defaultCosts «core.min-int».body :=
  fun args tail _ => min_int args.1 args.2 tail

/-- `core.max-int`'s contract: for every pair of integers `a b`, `max a b`
within 8 transitions at a cost of at most 8. -/
def maxIntContract : WordContract where
  Args := Int × Int
  pre _ := True
  input args := [.literal (.int args.2), .literal (.int args.1)]
  output args := [.literal (.int (max args.1 args.2))]
  steps _ := 8
  cost _ := 8
  witness := ⟨(0, 0), trivial⟩

/-- The recorded contract of `core.max-int`, under the i64 registry. -/
theorem max_int_contract :
    maxIntContract.Holds int64Gamma dictionary defaultCosts «core.max-int».body :=
  fun args tail _ => max_int args.1 args.2 tail

/-!
### The contracts tell the two words apart

A planted bug for each contract (rule 9): each contract fails for the other
word's body, so a `core.min-int` that returned the larger value, or a
`core.max-int` that returned the smaller, could not be proved. Both use the
reference interpreter's determinism through `run_of_runs`: on `0 1` the two
bodies end with different stacks.
-/

/-- `core.max-int`'s body does not meet `core.min-int`'s contract. -/
theorem minIntContract_rejects_max :
    ¬ minIntContract.Holds int64Gamma dictionary defaultCosts «core.max-int».body := by
  intro hHolds
  obtain ⟨steps, cost, hRuns, -, -⟩ := hHolds (0, 1) [] trivial
  simp only [minIntContract, List.append_nil] at hRuns
  have hMin := run_of_runs hRuns 8
  have hMax := run_of_runs (max_int_of_lt 0 1 [] (by decide)) steps
  rw [Nat.add_comm 8 steps] at hMax
  rw [hMin] at hMax
  simp [Int.min_def] at hMax

/-- `core.min-int`'s body does not meet `core.max-int`'s contract. -/
theorem maxIntContract_rejects_min :
    ¬ maxIntContract.Holds int64Gamma dictionary defaultCosts «core.min-int».body := by
  intro hHolds
  obtain ⟨steps, cost, hRuns, -, -⟩ := hHolds (0, 1) [] trivial
  simp only [maxIntContract, List.append_nil] at hRuns
  have hMax := run_of_runs hRuns 7
  have hMin := run_of_runs (min_int_of_lt 0 1 [] (by decide)) steps
  rw [Nat.add_comm 7 steps] at hMin
  rw [hMax] at hMin
  simp [Int.max_def] at hMin

end Firth.Proofs.Stdlib.Core
