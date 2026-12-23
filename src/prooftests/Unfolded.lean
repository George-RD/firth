import prooftests.Accepted

/-!
Fixtures that mislead Lean's elaborator and not its kernel, or that its printer
does not show whole. The elaborator unfolds a constant `c` through `c._sunfold` when
there is one, and any module can declare that. So the record audit compares
statements as they are written, and reduces what it prints with the kernel. When it
asked the elaborator, unfolding definitions, it accepted `seven` and `targetSeven`,
which it must refuse, as it must `deep`, and it printed the precondition of
`disguised` as `True`.
-/

open Firth.Interpreter Firth.Logic Firth.ProofTests.Accepted

namespace Firth.ProofTests.Unfolded

/-- Says that `abs` returns 7 for every input. -/
def sevenContract : WordContract where
  Args := Int
  pre _ := True
  input x := [.literal (.int x)]
  output _ := [.literal (.int 7)]
  steps _ := 0
  cost _ := 0
  witness := ⟨0, trivial⟩

/-- `diffContract`, whose precondition is that the difference is in range. -/
def pair (_ : Unit) : WordContract × Unit := (diffContract, ())

/-- `diffContract` again, taken from `pair`. -/
noncomputable def disguisedContract : WordContract := Prod.rec (fun contract _ => contract) (pair ())

/-- True, and its record must print the precondition of `diffContract`. -/
theorem disguised : disguisedContract.Holds int64Gamma
    Firth.Exports.Programs.Signed.dictionary defaultCosts Firth.Exports.Programs.Signed.«diff».body :=
  int64Diff

def pair._sunfold (_ : Unit) : WordContract × Unit :=
  ({ diffContract with
     pre := fun _ => True
     witness := ⟨(0, 0), trivial⟩
     property_holds := fun _ _ => trivial }, ())

theorem zeroInRange : InInt64 (0 - 0) := by simp only [InInt64]; omega

def Hide (_ : Unit) : Type 1 := Type
def Carrier : Hide () := Prop
def narrow (x y : Int) : Carrier := InInt64 (x - y) ∧ x = 0

/-- `diffContract`, narrowed to `x = 0`. The elaborator takes `narrow x y` for a
proof, which Lean prints as `⋯` unless told otherwise. The record must name it. -/
def narrowedContract : WordContract :=
  { diffContract with
    pre := fun args => InInt64 (args.1 - args.2) ∧ narrow args.1 args.2
    witness := ⟨(0, 0), zeroInRange, zeroInRange, rfl⟩
    property_holds := fun _ _ => trivial }

theorem narrowed : narrowedContract.Holds int64Gamma
    Firth.Exports.Programs.Signed.dictionary defaultCosts Firth.Exports.Programs.Signed.«diff».body :=
  fun args tail h => int64Diff args tail h.1

def Hide._sunfold (_ : Unit) : Type := Prop

def Relation (_ : Unit) : Type := (_ : Int) → (_ : Int) → Prop
def equal : Relation () := fun x y => x = y

/-- `diffContract`, narrowed to `x = 7`. Lean takes the arguments of `equal` for
implicit ones and prints it alone. Only the complete text has them. -/
def droppedContract : WordContract :=
  { diffContract with
    pre := fun args => InInt64 (args.1 - args.2) ∧ equal args.1 7
    witness := ⟨(7, 7), zeroInRange, rfl⟩
    property_holds := fun _ _ => trivial }

theorem dropped : droppedContract.Holds int64Gamma
    Firth.Exports.Programs.Signed.dictionary defaultCosts Firth.Exports.Programs.Signed.«diff».body :=
  fun args tail h => int64Diff args tail h.1

def Relation._sunfold (_ : Unit) : Type := {_ : Int} → {_ : Int} → Prop

/-- A precondition nested so deep that Lean prints its end as `⋯`. -/
def deepContract : WordContract :=
  { diffContract with
    pre := fun args => InInt64 (args.1 - args.2) ∧ 1 = 1 ∧ 2 = 2 ∧ 3 = 3 ∧ 4 = 4 ∧ 5 = 5 ∧ 6 = 6 ∧ 7 = 7 ∧ 8 = 8 ∧ 9 = 9 ∧ 10 = 10 ∧ 11 = 11 ∧ 12 = 12 ∧ 13 = 13 ∧ 14 = 14 ∧ 15 = 15 ∧ 16 = 16 ∧ 17 = 17 ∧ 18 = 18 ∧ 19 = 19 ∧
      20 = 20 ∧ 21 = 21 ∧ 22 = 22 ∧ 23 = 23 ∧ 24 = 24 ∧ 25 = 25 ∧ 26 = 26 ∧ 27 = 27 ∧ 28 = 28 ∧ 29 = 29 ∧ 30 = 30 ∧ 31 = 31 ∧ 32 = 32 ∧ 33 = 33 ∧ 34 = 34 ∧ 35 = 35 ∧ 36 = 36 ∧ 37 = 37 ∧
      38 = 38 ∧ 39 = 39 ∧ 40 = 40 ∧ 41 = 41 ∧ 42 = 42 ∧ 43 = 43 ∧ 44 = 44 ∧ 45 = 45 ∧ 46 = 46 ∧ 47 = 47 ∧ 48 = 48 ∧ 49 = 49 ∧ 50 = 50 ∧ 51 = 51 ∧ 52 = 52 ∧ 53 = 53 ∧ 54 = 54 ∧ 55 = 55 ∧
      56 = 56 ∧ 57 = 57 ∧ 58 = 58 ∧ 59 = 59
    witness := ⟨(0, 0), zeroInRange, by decide⟩
    property_holds := fun _ _ => trivial }

theorem deep : deepContract.Holds int64Gamma
    Firth.Exports.Programs.Signed.dictionary defaultCosts Firth.Exports.Programs.Signed.«diff».body :=
  fun args tail h => int64Diff args tail h.1

end Firth.ProofTests.Unfolded

def Firth.Logic.WordContract.Holds._sunfold (_ : WordContract) (_ : Gamma) (_ : Dictionary)
    (_ : CostTable) (_ : Program) : Prop := True

/-- Listed as the proof of `sevenContract`. -/
theorem Firth.ProofTests.Unfolded.seven : True := trivial

def Firth.Compiler.ContractTarget.TargetHolds._sunfold (_ : WordContract)
    (_ : List (String × Program)) (_ : String) (_ : Decls) : Prop := True

/-- Listed as the target theorem of `sumTo`. -/
theorem Firth.ProofTests.Unfolded.targetSeven : True := trivial
