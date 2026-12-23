import proofs.Programs.SumTo
import proofs.Programs.Signed
import compiler.Firth.ContractTarget

/-!
Theorems the proof-record audit must accept, with exactly the coverage and
bindings `tools/loop/update_proof_records.py` expects. Their contracts are in
`src/prooftests/accepted.json`.
-/

/-- A name that reads as a string once its quotes are written like a string's. -/
def «no overflow» : String := "x"

namespace Firth.ProofTests.Accepted
open Firth.Interpreter Firth.Logic Firth.ReferenceRun

/-- `sum-to` calls `sum-acc`, so its record covers both. -/
theorem sumTo : Firth.Proofs.Programs.SumTo.sumToContract.Holds int64Gamma
    Firth.Exports.Programs.SumTo.dictionary defaultCosts
    Firth.Exports.Programs.SumTo.«sum-to».body :=
  Firth.Proofs.Programs.SumTo.sum_to_contract

/-- `sumTo` carried to the target semantics. Its record names the image of
both `sum-to` and `sum-acc`, with `sum-to` published as `sum_hto`. -/
theorem sumToTarget : Firth.Compiler.ContractTarget.TargetHolds
    Firth.Proofs.Programs.SumTo.sumToContract
    (Firth.Compiler.ContractTarget.exportPrograms Firth.Exports.Programs.SumTo.words) "sum-to" := by
  refine Firth.Compiler.ContractTarget.targetHolds_of_holds
    Firth.Proofs.Programs.SumTo.sum_to_contract ?_ (by simp [Firth.Compiler.ContractTarget.exportPrograms,
      Firth.Exports.Programs.SumTo.words])
  intro p hp
  simp only [Firth.Compiler.ContractTarget.exportPrograms, Firth.Exports.Programs.SumTo.words,
    List.map_cons, List.map_nil, List.mem_cons, List.not_mem_nil, or_false] at hp
  rcases hp with rfl | rfl <;> exact ⟨_, rfl, rfl⟩

/-- `abs` calls nothing, so its record covers `abs` alone and none of the
other words of its source. -/
theorem absOnly : Firth.Proofs.Programs.Signed.absContract.Holds int64Gamma
    Firth.Exports.Programs.Signed.dictionary defaultCosts
    Firth.Exports.Programs.Signed.«abs».body :=
  Firth.Proofs.Programs.Signed.abs_contract

/-- `diff`: the difference of two integers whose difference is in i64. -/
def diffContract : WordContract where
  Args := Int × Int
  pre args := InInt64 (args.1 - args.2)
  input args := [.literal (.int args.2), .literal (.int args.1)]
  output args := [.literal (.int (args.1 - args.2))]
  steps _ := 1
  cost _ := 1
  witness := ⟨(0, 0), by simp only [InInt64]; omega⟩

/-- Proved by `runs_chain` alone, which closes the `InInt64` side goal of `-`
from the precondition. -/
theorem int64Diff : diffContract.Holds int64Gamma Firth.Exports.Programs.Signed.dictionary
    defaultCosts Firth.Exports.Programs.Signed.«diff».body := by
  intro ⟨x, y⟩ tail (h : InInt64 (x - y))
  exact (show Runs int64Gamma _ defaultCosts _ _ _ 1 1 by runs_chain).within

/-- A cost table other than the default: every primitive costs 2. -/
def doubledPrimitives : CostTable := { defaultCosts with primitive := fun _ => 2 }

/-- `diffContract` with the cost doubled. -/
def diffDoubledContract : WordContract := { diffContract with cost := fun _ => 2 }

/-- The same body costed under `doubledPrimitives`. Its record binds that
table's digest, not the default one's. -/
theorem int64DiffDoubled : diffDoubledContract.Holds int64Gamma
    Firth.Exports.Programs.Signed.dictionary doubledPrimitives
    Firth.Exports.Programs.Signed.«diff».body := by
  intro args tail h
  exact (runs_cons (runs_sub (left := args.1) (right := args.2) tail h)
    (runs_empty _)).within

/-- An order on the integers that always holds. Lean prints a use of it as it
prints the usual one. It is private, which must not keep it from being named. -/
@[reducible] private def alwaysLE : LE Int := ⟨fun _ _ => True⟩

/-- `diffContract` with a property that reads as false of `diff`. The record has to
print the precondition, which comes from `diffContract`, and to name `alwaysLE`. -/
def misleadingContract : WordContract :=
  { diffContract with
    property := fun args _ => alwaysLE.le args.1 args.2
    property_holds := fun _ _ => trivial }

theorem misleading : misleadingContract.Holds int64Gamma Firth.Exports.Programs.Signed.dictionary
    defaultCosts Firth.Exports.Programs.Signed.«diff».body :=
  int64Diff

/-- `diffContract` with an order written in place, which prints as the usual one
too. Only the complete text of the property shows it. -/
def inPlaceContract : WordContract :=
  { diffContract with
    property := fun args _ => (LE.mk fun _ _ => True : LE Int).le args.1 args.2
    property_holds := fun _ _ => trivial }

theorem inPlace : inPlaceContract.Holds int64Gamma Firth.Exports.Programs.Signed.dictionary
    defaultCosts Firth.Exports.Programs.Signed.«diff».body :=
  int64Diff

/-- `diffContract`, narrowed to `x = 0` by the type of a variable. Lean prints
`∃ _ : x = 0, True` as `Exists fun x => True` unless told otherwise. -/
def boundContract : WordContract :=
  { diffContract with
    pre := fun args => InInt64 (args.1 - args.2) ∧ ∃ _ : args.1 = 0, True
    witness := ⟨(0, 0), by simp only [InInt64]; omega, rfl, trivial⟩
    property_holds := fun _ _ => trivial }

theorem bound : boundContract.Holds int64Gamma Firth.Exports.Programs.Signed.dictionary
    defaultCosts Firth.Exports.Programs.Signed.«diff».body :=
  fun args tail h => int64Diff args tail h.1

/-- `diffContract` with arguments that Lean leaves out given to functions that are
no constants. The precondition narrows to `x = 0`, and the order in the property
always holds. Only the complete texts show either. -/
def unnamedContract : WordContract :=
  { diffContract with
    pre := fun args => InInt64 (args.1 - args.2) ∧
      (fun {p : Prop} (_ : p → p) => p) (p := args.1 = 0) id
    witness := ⟨(0, 0), by simp only [InInt64]; omega, rfl⟩
    property := fun args _ =>
      (fun [order : LE Int] (_ : Unit) => args.1 ≤ args.2) (order := LE.mk fun _ _ => True) ()
    property_holds := fun _ _ => trivial }

theorem unnamed : unnamedContract.Holds int64Gamma Firth.Exports.Programs.Signed.dictionary
    defaultCosts Firth.Exports.Programs.Signed.«diff».body :=
  fun args tail h => int64Diff args tail h.1

/-- `diffContract` with a property that names a constant and the string of the same
text, which the record must tell apart. -/
def quotedContract : WordContract :=
  { diffContract with
    property := fun _ _ => «no overflow» = "x" ∧ "no overflow" = "no overflow"
    property_holds := fun _ _ => ⟨rfl, rfl⟩ }

theorem quoted : quotedContract.Holds int64Gamma Firth.Exports.Programs.Signed.dictionary
    defaultCosts Firth.Exports.Programs.Signed.«diff».body :=
  int64Diff

def Limit : Int := 100

/-- Named as Lean names what it derives from an inductive type, and written by hand. -/
def Limit.below (x : Int) : Prop := x = 0

/-- `diffContract`, narrowed by `Limit.below`. The record must name that beside `Limit`. -/
def limitedContract : WordContract :=
  { diffContract with
    pre := fun args => InInt64 (args.1 - args.2) ∧ args.2 ≤ Limit ∧ Limit.below args.1
    witness := ⟨(0, 0), by simp only [InInt64]; omega, by simp only [Limit]; omega, rfl⟩
    property_holds := fun _ _ => trivial }

theorem limited : limitedContract.Holds int64Gamma Firth.Exports.Programs.Signed.dictionary
    defaultCosts Firth.Exports.Programs.Signed.«diff».body :=
  fun args tail h => int64Diff args tail h.1

end Firth.ProofTests.Accepted
