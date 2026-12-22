import Firth.RegistryProgress
import exports.Stdlib.Core
import exports.Programs.Factorial
import exports.Programs.Booleans

/-!
Lean tests of the kernel typing judgement's row instantiation. Each theorem
is checked when this module is built.

They live here rather than in `FirthTest.lean` because they need the
registry proofs of `Firth.RegistryProgress`, which imports
`Firth.CostInvariance`, and `FirthTest.lean` imports `Firth.Linearity`; the
two declare `Firth.Interpreter.Trace` differently, so no module can import
both.
-/

open Firth.Interpreter

/-! ## Row instantiation

`dec.kernel-row-instantiation`: (WORD) and (PRIM) instantiate the rows of
the declared signature by a substitution, and (QUOTE) takes any frame. The
derivations below had none under the judgement before it (PR #270 proved
that for each program here, at 276697d), and the planted ill-typed programs
at the end have none under the repaired one.

Word types are the erased types the image records (`erasedType` in each
`src/exports` module), written as kernel stack types. The exported
`dictionary` records the reference runner's placeholder `adapterWordType`
(`ρ → ρ`) instead, which is not these words' type, so the dictionaries here
pair the exported bodies with their erased types. -/

namespace RowInstantiation
open Firth.Logic (int64Gamma int64Gamma_progress int64Gamma_primitivesWellFormed)
open Firth.ReferenceRun (adapterGamma)

abbrev ρ : StackType := .row "ρ"
abbrev I : ValueType := .base .int .many
abbrev B : ValueType := .base .bool .many
abbrev SB : ValueType := .base .boolSeq .many
abbrev W : ValueType := .base .world .linear

/-- The substitution that puts `stack` at every row. Every signature used
here has the one row `ρ`, so this is its instance at `ρ := stack`. -/
abbrev on (stack : StackType) : RowSubst := fun _ => stack

/-- The two surface registries, both covered by the typing theorems here: the
unbounded `adapterGamma`, and `int64Gamma`, which the reference runner and the
recorded contracts use. -/
def RunnerGamma (gamma : Gamma) : Prop := gamma = adapterGamma ∨ gamma = int64Gamma

/-! ### A primitive under a deeper stack: `1 2 3 prim +` -/

theorem int64Gamma_plus : int64Gamma.primitive "+" = some
    { input := .snoc (.snoc ρ I) I, output := .snoc ρ I,
      delta := Firth.Logic.int64Delta "+" addIntDelta, faults := true } := rfl

def oneTwoThreePlus : Program :=
  .cons (.lit (.int 1)) (.cons (.lit (.int 2)) (.cons (.lit (.int 3)) (.cons (.prim "+") .empty)))

/-- `1 2 3 prim +` from the empty stack, under both registries: `+` is typed
at its signature's instance `ρ := ρ·Int`. -/
theorem oneTwoThreePlus_typed {gamma : Gamma} (runner : RunnerGamma gamma) :
    ProgramTyping gamma emptyDictionary oneTwoThreePlus ρ (.snoc (.snoc ρ I) I) := by
  rcases runner with rfl | rfl <;>
  exact .cons (.lit rfl) (.cons (.lit rfl) (.cons (.lit rfl)
    (.cons (.prim ⟨_, on (.snoc ρ I), rfl, rfl, rfl⟩) .empty)))

/-- The kernel table's own spelling, `1 2 3 prim addInt`. -/
theorem oneTwoThreeAddInt_typed :
    ProgramTyping defaultGamma emptyDictionary
      (.cons (.lit (.int 1)) (.cons (.lit (.int 2)) (.cons (.lit (.int 3))
        (.cons (.prim "addInt") .empty)))) ρ (.snoc (.snoc ρ I) I) :=
  .cons (.lit rfl) (.cons (.lit rfl) (.cons (.lit rfl)
    (.cons (.prim ⟨_, on (.snoc ρ I), rfl, rfl, rfl⟩) .empty)))

/-- So `int64Gamma_progress`, the progress theorem for the registry every
proof record uses, applies to it: it steps or stops at a primitive fault. -/
theorem oneTwoThreePlus_progress (costs : CostTable) :
    (∃ next, HasSuccessor int64Gamma emptyDictionary costs
        { stack := [], program := oneTwoThreePlus } next) ∨
      PrimitiveFault int64Gamma emptyDictionary costs
        { stack := [], program := oneTwoThreePlus } :=
  int64Gamma_progress emptyDictionary costs (fun _ _ found => by cases found)
    ⟨_, _, .empty, oneTwoThreePlus_typed (.inr rfl)⟩ (by simp [oneTwoThreePlus])

/-- With a quotation beneath the arguments, `+` is typed at `ρ := ρ·[ρ → ρ]`,
and preservation under `int64Gamma` gives the successor a typing. -/
theorem plus_over_quotation_preserved (costs : CostTable) {next : Config}
    (successor : HasSuccessor int64Gamma emptyDictionary costs
      { stack := [.literal (.int 2), .literal (.int 1), .quotation .empty .many],
        program := .cons (.prim "+") .empty } next) :
    TypedConfig int64Gamma emptyDictionary next :=
  preservation int64Gamma emptyDictionary costs (fun _ _ found => by cases found)
    (int64Gamma_primitivesWellFormed emptyDictionary).1
    ⟨.snoc (.snoc (.snoc ρ (.quotation ρ ρ .many)) I) I, _,
      .cons (.literal rfl) (.cons (.literal rfl) (.cons (.quotation .empty) .empty)),
      .cons (.prim ⟨_, on (.snoc ρ (.quotation ρ ρ .many)), int64Gamma_plus, rfl, rfl⟩) .empty⟩
    successor

/-! ### A word under a deeper stack -/

def incEntry : WordEntry :=
  { type := { rowVariables := ["ρ"], input := .snoc ρ I, output := .snoc ρ I },
    body := .cons (.lit (.int 1)) (.cons (.prim "addInt") .empty) }

def incDictionary : Dictionary
  | "inc" => some incEntry
  | _ => none

theorem incBody_typed :
    ProgramTyping defaultGamma incDictionary incEntry.body (.snoc ρ I) (.snoc ρ I) :=
  .cons (.lit rfl) (.cons (.prim ⟨_, on ρ, rfl, rfl, rfl⟩) .empty)

theorem incDictionary_wellTyped : DictionaryWellTyped defaultGamma incDictionary := by
  intro name entry found
  unfold incDictionary at found
  split at found
  · cases found; exact incBody_typed
  · cases found

/-- `7 5 inc`: the word is called with `7` beneath its argument, at its type's
instance `ρ := ρ·Int`. -/
theorem inc_called_deeper :
    TypedConfig defaultGamma incDictionary
      { stack := [.literal (.int 5), .literal (.int 7)], program := .cons (.word "inc") .empty } :=
  ⟨_, _, .cons (.literal rfl) (.cons (.literal rfl) .empty),
    .cons (.word ⟨incEntry, on (.snoc ρ I), rfl, rfl, rfl⟩) .empty⟩

/-- The type-safety theorem for the shipped table applies to that call. -/
theorem inc_called_deeper_safe (costs : CostTable) :
    (∃ next, HasSuccessor defaultGamma incDictionary costs
        { stack := [.literal (.int 5), .literal (.int 7)], program := .cons (.word "inc") .empty }
        next ∧ TypedConfig defaultGamma incDictionary next) ∨
      PrimitiveFault defaultGamma incDictionary costs
        { stack := [.literal (.int 5), .literal (.int 7)], program := .cons (.word "inc") .empty } :=
  defaultGamma_typeSafety incDictionary costs incDictionary_wellTyped inc_called_deeper (by simp)

/-- The substitution theorem frames the body itself under a deeper stack. -/
theorem incBody_framed :
    ProgramTyping defaultGamma incDictionary incEntry.body
      (.snoc (.snoc ρ B) I) (.snoc (.snoc ρ B) I) :=
  incBody_typed.subst (on (.snoc ρ B))

/-! ### A linear World beneath the arguments -/

/-- `prim ioReadAll drop 1 2 prim addInt drop` takes a World and returns it:
`addInt` is typed at `ρ := ρ·World`, with the linear World beneath its
arguments. -/
theorem addInt_over_world_typed :
    ProgramTyping defaultGamma emptyDictionary
      (.cons (.prim "ioReadAll") (.cons .drop (.cons (.lit (.int 1)) (.cons (.lit (.int 2))
        (.cons (.prim "addInt") (.cons .drop .empty))))))
      (.snoc ρ W) (.snoc ρ W) :=
  .cons (.prim ⟨_, on ρ, rfl, rfl, rfl⟩) (.cons (.drop rfl) (.cons (.lit rfl) (.cons (.lit rfl)
    (.cons (.prim ⟨_, on (.snoc ρ W), rfl, rfl, rfl⟩) (.cons (.drop rfl) .empty)))))

/-- A word called with the World beneath its argument:
`prim ioArgCount inc drop`, `inc` at `ρ := ρ·World`. -/
theorem inc_over_world_typed :
    ProgramTyping defaultGamma incDictionary
      (.cons (.prim "ioArgCount") (.cons (.word "inc") (.cons .drop .empty)))
      (.snoc ρ W) (.snoc ρ W) :=
  .cons (.prim ⟨_, on ρ, rfl, rfl, rfl⟩)
    (.cons (.word ⟨incEntry, on (.snoc ρ W), rfl, rfl, rfl⟩) (.cons (.drop rfl) .empty))

/-- The configuration in the middle of that run, with the World on the stack,
is typed, so type safety covers it. -/
theorem inc_over_world_safe (costs : CostTable) (state : Firth.World.State) :
    let config : Config :=
      { stack := [.literal (.int 5), .world state],
        program := .cons (.word "inc") (.cons .drop (.cons (.prim "ioReadAll") .empty)) }
    (∃ next, HasSuccessor defaultGamma incDictionary costs config next ∧
        TypedConfig defaultGamma incDictionary next) ∨
      PrimitiveFault defaultGamma incDictionary costs config :=
  defaultGamma_typeSafety incDictionary costs incDictionary_wellTyped
    ⟨_, _, .cons (.literal rfl) (.cons .world .empty),
      .cons (.word ⟨incEntry, on (.snoc ρ W), rfl, rfl, rfl⟩) (.cons (.drop rfl)
        (.cons (.prim ⟨_, on ρ, rfl, rfl, rfl⟩) .empty))⟩
    (by simp)

/-! ### A word whose signature holds a quotation type

`twice : ∀ρ. ρ·Int·[ρ·Int → ρ·Int] → ρ·Int`, body `dup dip call`, applies its
quotation argument twice. Called under a deeper stack, the instance
substitutes inside the quotation type too: at `ρ := ρ·Int` its input is
`ρ·Int·Int·[ρ·Int·Int → ρ·Int·Int]`. A substitution that left quotation types
alone would give `ρ·Int·Int·[ρ·Int → ρ·Int]`, which is not the type of the
quotation on the stack. -/

def twiceEntry : WordEntry :=
  { type := { rowVariables := ["ρ"],
              input := .snoc (.snoc ρ I) (.quotation (.snoc ρ I) (.snoc ρ I) .many),
              output := .snoc ρ I },
    body := .cons .dup (.cons .dip (.cons .call .empty)) }

def twiceDictionary : Dictionary
  | "twice" => some twiceEntry
  | _ => none

theorem twiceBody_typed :
    ProgramTyping defaultGamma twiceDictionary twiceEntry.body
      twiceEntry.type.input twiceEntry.type.output :=
  .cons (.dup rfl) (.cons .dip (.cons .call .empty))

theorem twiceDictionary_wellTyped : DictionaryWellTyped defaultGamma twiceDictionary := by
  intro name entry found
  unfold twiceDictionary at found
  split at found
  · cases found; exact twiceBody_typed
  · cases found

/-- `[ 1 prim addInt ]`, the quotation passed to `twice` below. -/
def addOne : Program := .cons (.lit (.int 1)) (.cons (.prim "addInt") .empty)

/-- `9 5 [ 1 prim addInt ] twice`: `twice` is called with `9` beneath its
arguments, at `ρ := ρ·Int`, and its quotation argument is typed at
`ρ·Int·Int → ρ·Int·Int`, the instance of the quotation type in its
signature. -/
theorem twice_called_deeper :
    ProgramTyping defaultGamma twiceDictionary
      (.cons (.lit (.int 9)) (.cons (.lit (.int 5)) (.cons (.quotation addOne)
        (.cons (.word "twice") .empty))))
      ρ (.snoc (.snoc ρ I) I) :=
  .cons (.lit rfl) (.cons (.lit rfl)
    (.cons (.quotation (.cons (.lit rfl) (.cons (.prim ⟨_, on (.snoc ρ I), rfl, rfl, rfl⟩) .empty)))
    (.cons (.word ⟨twiceEntry, on (.snoc ρ I), rfl, rfl, rfl⟩) .empty)))

/-- The configuration at the call, with the quotation value on the stack, is
typed, so type safety covers it. -/
theorem twice_called_deeper_safe (costs : CostTable) :
    let config : Config :=
      { stack := [.quotation addOne (programUsage addOne), .literal (.int 5), .literal (.int 9)],
        program := .cons (.word "twice") .empty }
    (∃ next, HasSuccessor defaultGamma twiceDictionary costs config next ∧
        TypedConfig defaultGamma twiceDictionary next) ∨
      PrimitiveFault defaultGamma twiceDictionary costs config :=
  defaultGamma_typeSafety twiceDictionary costs twiceDictionary_wellTyped
    ⟨_, _, .cons (.quotation (.cons (.lit rfl) (.cons (.prim ⟨_, on (.snoc ρ I), rfl, rfl, rfl⟩) .empty)))
      (.cons (.literal rfl) (.cons (.literal rfl) .empty)),
      .cons (.word ⟨twiceEntry, on (.snoc ρ I), rfl, rfl, rfl⟩) .empty⟩
    (by simp)

/-! ### `1 5 quote call` and `5 1 quote call` -/

theorem oneFiveQuoteCall_typed :
    ProgramTyping defaultGamma emptyDictionary
      (.cons (.lit (.int 1)) (.cons (.lit (.int 5)) (.cons .quote (.cons .call .empty))))
      ρ (.snoc (.snoc ρ I) I) :=
  .cons (.lit rfl) (.cons (.lit rfl) (.cons (.quote (frame := .snoc ρ I)) (.cons .call .empty)))

theorem fiveOneQuoteCall_typed :
    ProgramTyping defaultGamma emptyDictionary
      (.cons (.lit (.int 5)) (.cons (.lit (.int 1)) (.cons .quote (.cons .call .empty))))
      ρ (.snoc (.snoc ρ I) I) :=
  .cons (.lit rfl) (.cons (.lit rfl) (.cons (.quote (frame := .snoc ρ I)) (.cons .call .empty)))

/-! ### A recursive word under a deeper stack: `fact-acc` -/

section Factorial
open Firth.Exports.Programs.Factorial

/-- `examples/programs/factorial.firth` at its erased types: `fact` is
`(forallρ;ρ,v0:Int^many--ρ,v0:Int^many)` and `fact-acc` is
`(forallρ;ρ,v0:Int^many,v1:Int^many--ρ,v0:Int^many)`. -/
def factorialDictionary : Dictionary
  | "fact" => some
      { type := { rowVariables := ["ρ"], input := .snoc ρ I, output := .snoc ρ I },
        body := «fact».body }
  | "fact-acc" => some
      { type := { rowVariables := ["ρ"], input := .snoc (.snoc ρ I) I, output := .snoc ρ I },
        body := «fact-acc».body }
  | _ => none

/-- `fact-acc`'s recursive branch, `dup 1 prim - [ prim * ] dip fact-acc`:
`-` at `ρ := ρ·Int·Int`, and the recursive call at the word's own type. -/
theorem factAcc_recurse {gamma : Gamma} (runner : RunnerGamma gamma) :
    ProgramTyping gamma factorialDictionary
      (.cons .dup (.cons (.lit (.int 1)) (.cons (.prim "-")
        (.cons (.quotation (.cons (.prim "*") .empty)) (.cons .dip
          (.cons (.word "fact-acc") .empty))))))
      (.snoc (.snoc ρ I) I) (.snoc ρ I) := by
  rcases runner with rfl | rfl <;>
  exact .cons (.dup rfl) (.cons (.lit rfl) (.cons (.prim ⟨_, on (.snoc (.snoc ρ I) I), rfl, rfl, rfl⟩)
    (.cons (.quotation (.cons (.prim ⟨_, on ρ, rfl, rfl, rfl⟩) .empty)) (.cons .dip
      (.cons (.word ⟨_, on ρ, rfl, rfl, rfl⟩) .empty)))))

theorem factorialDictionary_wellTyped {gamma : Gamma} (runner : RunnerGamma gamma) :
    DictionaryWellTyped gamma factorialDictionary := by
  intro name entry found
  unfold factorialDictionary at found
  split at found <;> cases found
  · -- `fact`: `1 swap fact-acc`
    rcases runner with rfl | rfl <;>
    exact .cons (.lit rfl) (.cons .swap (.cons (.word ⟨_, on ρ, rfl, rfl, rfl⟩) .empty))
  · -- `fact-acc`: `dup 0 prim = [ drop ] [ ... ] if`, `=` at `ρ := ρ·Int·Int`
    have recurse := factAcc_recurse runner
    rcases runner with rfl | rfl <;>
    exact .cons (.dup rfl) (.cons (.lit rfl)
      (.cons (.prim ⟨_, on (.snoc (.snoc ρ I) I), rfl, rfl, rfl⟩)
      (.cons (.quotation (.cons (.drop rfl) .empty)) (.cons (.quotation recurse)
        (.cons .ifThenElse .empty)))))

/-- `9 1 5 fact-acc`: the recursive word called with `9` beneath its two
arguments, at `ρ := ρ·Int`. Its unfolded body recurses at that instance. -/
theorem factAcc_called_deeper {gamma : Gamma} (runner : RunnerGamma gamma) :
    TypedConfig gamma factorialDictionary
      { stack := [.literal (.int 5), .literal (.int 1), .literal (.int 9)],
        program := .cons (.word "fact-acc") .empty } := by
  rcases runner with rfl | rfl <;>
  exact ⟨_, _, .cons (.literal rfl) (.cons (.literal rfl) (.cons (.literal rfl) .empty)),
    .cons (.word ⟨_, on (.snoc ρ I), rfl, rfl, rfl⟩) .empty⟩

theorem factAcc_called_deeper_progress (costs : CostTable) :
    (∃ next, HasSuccessor int64Gamma factorialDictionary costs
        { stack := [.literal (.int 5), .literal (.int 1), .literal (.int 9)],
          program := .cons (.word "fact-acc") .empty } next) ∨
      PrimitiveFault int64Gamma factorialDictionary costs
        { stack := [.literal (.int 5), .literal (.int 1), .literal (.int 9)],
          program := .cons (.word "fact-acc") .empty } :=
  int64Gamma_progress factorialDictionary costs (factorialDictionary_wellTyped (.inr rfl))
    (factAcc_called_deeper (.inr rfl)) (by simp)

end Factorial

/-! ### The two-capture lowering, as erasure emits it

`all-from` in `examples/programs/booleans.firth` closes `[ xs i prim
seq-bool.at [ xs i 1 prim + all-from ] [ false ] if ]` over the locals `xs`
and `i`, and the inner quotation over them again. Erasure
(`closeQuotation`, `src/elaborator/Firth/Erasure.lean`) emits each as
`x quote y quote compose [ locals { x y } { s } ] compose`, here
`roll 2 quote roll 2 quote compose [ ... ] compose`: the second `quote` is
typed at the frame `F·Seq Bool`, not at a row. -/

section Booleans
open Firth.Exports.Programs.Booleans

/-- `examples/programs/booleans.firth` at its erased types. -/
def booleansDictionary : Dictionary
  | "in-range" => some
      { type := { rowVariables := ["ρ"], input := .snoc (.snoc (.snoc ρ I) I) I, output := .snoc ρ B },
        body := «in-range».body }
  | "outside" => some
      { type := { rowVariables := ["ρ"], input := .snoc (.snoc (.snoc ρ I) I) I, output := .snoc ρ B },
        body := «outside».body }
  | "xor" => some
      { type := { rowVariables := ["ρ"], input := .snoc (.snoc ρ B) B, output := .snoc ρ B },
        body := «xor».body }
  | "all-from" => some
      { type := { rowVariables := ["ρ"], input := .snoc (.snoc ρ SB) I, output := .snoc ρ B },
        body := «all-from».body }
  | "all" => some
      { type := { rowVariables := ["ρ"], input := .snoc ρ SB, output := .snoc ρ B },
        body := «all».body }
  | _ => none

/-- The innermost closure's body: the two captured values pushed back
(`swap swap` is the erased `locals { xs i } { xs i ... }`), then the
recursive call. -/
theorem allFrom_recurse {gamma : Gamma} (runner : RunnerGamma gamma) :
    ProgramTyping gamma booleansDictionary
      (.cons .swap (.cons .swap (.cons (.lit (.int 1)) (.cons (.prim "+")
        (.cons (.word "all-from") .empty)))))
      (.snoc (.snoc ρ SB) I) (.snoc ρ B) := by
  rcases runner with rfl | rfl <;>
  exact .cons .swap (.cons .swap (.cons (.lit rfl) (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩)
    (.cons (.word ⟨_, on _, rfl, rfl, rfl⟩) .empty))))

/-- The outer closure's body, which builds the inner closure with the
two-capture lowering. -/
theorem allFrom_step {gamma : Gamma} (runner : RunnerGamma gamma) :
    ProgramTyping gamma booleansDictionary
      (.cons (.pick 1) (.cons (.pick 1) (.cons (.prim "seq-bool.at") (.cons (.roll 2)
        (.cons .quote (.cons (.roll 2) (.cons .quote (.cons .compose
        (.cons (.quotation (.cons .swap (.cons .swap (.cons (.lit (.int 1)) (.cons (.prim "+")
          (.cons (.word "all-from") .empty))))))
        (.cons .compose (.cons (.quotation (.cons (.lit (.bool false)) .empty))
        (.cons .ifThenElse .empty))))))))))))
      (.snoc (.snoc ρ SB) I) (.snoc ρ B) := by
  have recurse := allFrom_recurse runner
  rcases runner with rfl | rfl <;>
  exact .cons (.pick rfl rfl) (.cons (.pick rfl rfl) (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩)
    (.cons (.roll rfl) (.cons .quote (.cons (.roll rfl) (.cons .quote (.cons .compose
    (.cons (.quotation recurse) (.cons .compose
    (.cons (.quotation (.cons (.lit rfl) .empty)) (.cons .ifThenElse .empty)))))))))))

theorem allFrom_typed {gamma : Gamma} (runner : RunnerGamma gamma) :
    ProgramTyping gamma booleansDictionary «all-from».body (.snoc (.snoc ρ SB) I) (.snoc ρ B) := by
  have step := allFrom_step runner
  unfold «all-from».body
  rcases runner with rfl | rfl <;>
  exact .cons (.dup rfl) (.cons (.pick rfl rfl) (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩)
    (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩) (.cons (.roll rfl) (.cons .quote (.cons (.roll rfl)
    (.cons .quote (.cons .compose (.cons (.quotation step) (.cons .compose
    (.cons (.quotation (.cons (.lit rfl) .empty)) (.cons .ifThenElse .empty))))))))))))

theorem booleansDictionary_wellTyped {gamma : Gamma} (runner : RunnerGamma gamma) :
    DictionaryWellTyped gamma booleansDictionary := by
  intro name entry found
  have allFrom := allFrom_typed runner
  unfold booleansDictionary at found
  split at found <;> cases found <;> rcases runner with rfl | rfl
  all_goals first
    | exact allFrom
    | exact .cons (.lit rfl) (.cons (.word ⟨_, on _, rfl, rfl, rfl⟩) .empty)
    | exact .cons (.pick rfl rfl) (.cons (.roll rfl) (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩)
        (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩) (.cons (.roll rfl) (.cons (.roll rfl)
        (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩) (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩) .empty)))))))
    | exact .cons (.pick rfl rfl) (.cons (.roll rfl) (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩)
        (.cons (.pick rfl rfl) (.cons (.pick rfl rfl) (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩)
        (.cons (.roll rfl) (.cons (.roll rfl) (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩)
        (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩) (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩) .empty))))))))))
    | exact .cons (.pick rfl rfl) (.cons (.pick rfl rfl) (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩)
        (.cons (.roll rfl) (.cons (.roll rfl) (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩)
        (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩) (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩) .empty)))))))

end Booleans

/-! ### The stdlib core dictionary -/

section Core
open Firth.Exports.Stdlib.Core

/-- `stdlib/core.firth` at its erased types. `core.example` is declared
`( -- result:Int^many )`, with no row; the kernel has no stack type without
a row, so it is written over the row `ρ` that `StackTyping.empty` types the
empty stack at, and that row is free (not in `rowVariables`). -/
def coreDictionary : Dictionary
  | "core.identity" => some
      { type := { rowVariables := ["ρ"], input := ρ, output := ρ },
        body := «core.identity».body }
  | "core.duplicate-int" => some
      { type := { rowVariables := ["ρ"], input := .snoc ρ I, output := .snoc (.snoc ρ I) I },
        body := «core.duplicate-int».body }
  | "core.discard-int" => some
      { type := { rowVariables := ["ρ"], input := .snoc ρ I, output := ρ },
        body := «core.discard-int».body }
  | "core.exchange-int" => some
      { type := { rowVariables := ["ρ"], input := .snoc (.snoc ρ I) I,
                  output := .snoc (.snoc ρ I) I },
        body := «core.exchange-int».body }
  | "core.example" => some
      { type := { rowVariables := [], input := ρ, output := .snoc ρ I },
        body := «core.example».body }
  | "core.min-int" => some
      { type := { rowVariables := ["ρ"], input := .snoc (.snoc ρ I) I, output := .snoc ρ I },
        body := «core.min-int».body }
  | "core.max-int" => some
      { type := { rowVariables := ["ρ"], input := .snoc (.snoc ρ I) I, output := .snoc ρ I },
        body := «core.max-int».body }
  | _ => none

/-- `core.min-int`, `pick 1 pick 1 prim < [ first ] [ second ] if` after
erasure: `<` at `ρ := ρ·Int·Int`, and each branch a one-capture closure. -/
theorem minInt_typed {gamma : Gamma} (runner : RunnerGamma gamma) :
    ProgramTyping gamma coreDictionary «core.min-int».body (.snoc (.snoc ρ I) I) (.snoc ρ I) := by
  unfold «core.min-int».body
  rcases runner with rfl | rfl <;>
  exact .cons (.pick rfl rfl) (.cons (.pick rfl rfl)
    (.cons (.prim ⟨_, on (.snoc (.snoc ρ I) I), rfl, rfl, rfl⟩)
    (.cons (.roll rfl) (.cons .quote (.cons (.quotation .empty) (.cons .compose
    (.cons (.roll rfl) (.cons .quote (.cons (.quotation .empty) (.cons .compose
    (.cons .ifThenElse .empty)))))))))))

theorem coreDictionary_wellTyped {gamma : Gamma} (runner : RunnerGamma gamma) :
    DictionaryWellTyped gamma coreDictionary := by
  intro name entry found
  have minInt := minInt_typed runner
  unfold coreDictionary at found
  split at found <;> cases found
  · exact .empty
  · exact .cons (.dup rfl) .empty
  · exact .cons (.drop rfl) .empty
  · exact .cons .swap .empty
  · -- `core.example`: `7 duplicate-int discard-int identity`
    rcases runner with rfl | rfl <;>
    exact .cons (.lit rfl) (.cons (.word ⟨_, on _, rfl, rfl, rfl⟩)
      (.cons (.word ⟨_, on _, rfl, rfl, rfl⟩) (.cons (.word ⟨_, on _, rfl, rfl, rfl⟩) .empty)))
  · exact minInt
  · rcases runner with rfl | rfl <;>
    exact .cons (.pick rfl rfl) (.cons (.pick rfl rfl)
      (.cons (.prim ⟨_, on (.snoc (.snoc ρ I) I), rfl, rfl, rfl⟩)
      (.cons .swap (.cons .quote (.cons (.quotation .empty) (.cons .compose
      (.cons (.roll rfl) (.cons .quote (.cons (.quotation .empty) (.cons .compose
      (.cons .ifThenElse .empty)))))))))))

/-- The gap `todo.kernel-checked-elaboration` records, not a behaviour this
PR wants: with `core.example`'s rowless signature written over a free row,
`5 core.example` is typed under a deeper stack, at `ρ := ρ·Int`. The
elaborator refuses that call (`firth.type.word-input-mismatch`). Under the
unrestricted (WORD) no encoding of a rowless signature avoids this, since `σ`
moves every row (`dec.kernel-row-instantiation`, Consequences). -/
theorem coreExample_called_deeper {gamma : Gamma} (runner : RunnerGamma gamma) :
    ProgramTyping gamma coreDictionary
      (.cons (.lit (.int 5)) (.cons (.word "core.example") .empty)) ρ (.snoc (.snoc ρ I) I) := by
  rcases runner with rfl | rfl <;>
  exact .cons (.lit rfl) (.cons (.word ⟨_, on (.snoc ρ I), rfl, rfl, rfl⟩) .empty)

def minIntEntry : WordEntry :=
  { type := { rowVariables := ["ρ"], input := .snoc (.snoc ρ I) I, output := .snoc ρ I },
    body := «core.min-int».body }

theorem minIntEntry_closed : minIntEntry.type.Closed := by
  intro row mentioned
  simp [minIntEntry, StackType.rows, ValueType.rows] at mentioned ⊢
  exact mentioned

/-- `core.min-int`'s type is closed, so by `word_rule_closed` every typing of
a call to it is the specification's (WORD) instance `[ρ := Σ]`, which moves
no other row. -/
theorem minInt_call_is_instance {gamma : Gamma} {input output : StackType}
    (typing : AtomTyping gamma coreDictionary (.word "core.min-int") input output) :
    ∃ σ : RowSubst, (∀ row, row ∉ ["ρ"] → σ row = .row row) ∧
      (StackType.snoc (.snoc ρ I) I).subst σ = input ∧ (StackType.snoc ρ I).subst σ = output :=
  (word_rule_closed (entry := minIntEntry) rfl minIntEntry_closed).mp typing

end Core

/-! ### Planted ill-typed programs

Instantiation fills a row; it cannot change a value's type or usage. -/

/-- `true 1 prim addInt` has no derivation, at any input and output: the
instance `ρ := Σ` of `addInt`'s input is `Σ·Int·Int`, never `Σ·Bool·Int`. -/
theorem trueOneAddInt_untyped {dictionary : Dictionary} (input output : StackType) :
    ¬ ProgramTyping defaultGamma dictionary
        (.cons (.lit (.bool true)) (.cons (.lit (.int 1)) (.cons (.prim "addInt") .empty)))
        input output := by
  intro typing
  cases typing with
  | cons trueTyping rest =>
    cases trueTyping with
    | lit trueType =>
      cases rest with
      | cons oneTyping rest =>
        cases oneTyping with
        | lit oneType =>
          cases rest with
          | cons addTyping _ =>
            cases addTyping with
            | prim h =>
              obtain ⟨specification, σ, found, instantiated, _⟩ := h
              simp only [defaultGamma, Option.some.injEq] at found trueType oneType
              subst found trueType oneType
              simp [StackType.subst, ValueType.subst] at instantiated

/-- The same for `int64Gamma`'s `+`. -/
theorem trueOnePlus_untyped {dictionary : Dictionary} (input output : StackType) :
    ¬ ProgramTyping int64Gamma dictionary
        (.cons (.lit (.bool true)) (.cons (.lit (.int 1)) (.cons (.prim "+") .empty)))
        input output := by
  intro typing
  cases typing with
  | cons trueTyping rest =>
    cases trueTyping with
    | lit trueType =>
      cases rest with
      | cons oneTyping rest =>
        cases oneTyping with
        | lit oneType =>
          cases rest with
          | cons addTyping _ =>
            cases addTyping with
            | prim h =>
              obtain ⟨specification, σ, found, instantiated, _⟩ := h
              have plus : int64Gamma.primitive "+" = some
                  { input := .snoc (.snoc ρ I) I, output := .snoc ρ I,
                    delta := Firth.Logic.int64Delta "+" addIntDelta, faults := true } := rfl
              rw [plus, Option.some.injEq] at found
              simp only [int64Gamma, adapterGamma, defaultGamma, Option.some.injEq]
                at trueType oneType
              subst found trueType oneType
              simp [StackType.subst, ValueType.subst] at instantiated

/-- `prim ioReadAll drop dup` has no derivation: the World an I/O primitive
returns is linear at every instance, and `dup` needs a `many` value. -/
theorem worldDup_untyped {dictionary : Dictionary} (input output : StackType) :
    ¬ ProgramTyping defaultGamma dictionary
        (.cons (.prim "ioReadAll") (.cons .drop (.cons .dup .empty))) input output := by
  intro typing
  cases typing with
  | cons readTyping rest =>
    cases readTyping with
    | prim h =>
      obtain ⟨specification, σ, found, _, rfl⟩ := h
      simp only [defaultGamma, Option.some.injEq] at found
      subst found
      cases rest with
      | cons dropTyping rest =>
        cases dropTyping with
        | drop _ =>
          cases rest with
          | cons dupTyping _ =>
            cases dupTyping with
            | dup many => cases many

/-- `prim ioReadAll drop drop` has no derivation either: a program cannot
throw its World away. -/
theorem worldDrop_untyped {dictionary : Dictionary} (input output : StackType) :
    ¬ ProgramTyping defaultGamma dictionary
        (.cons (.prim "ioReadAll") (.cons .drop (.cons .drop .empty))) input output := by
  intro typing
  cases typing with
  | cons readTyping rest =>
    cases readTyping with
    | prim h =>
      obtain ⟨specification, σ, found, _, rfl⟩ := h
      simp only [defaultGamma, Option.some.injEq] at found
      subst found
      cases rest with
      | cons dropTyping rest =>
        cases dropTyping with
        | drop _ =>
          cases rest with
          | cons dropTyping _ =>
            cases dropTyping with
            | drop many => cases many

/-- `true inc` has no derivation: `inc`'s input at any instance ends in `Int`. -/
theorem trueInc_untyped (input output : StackType) :
    ¬ ProgramTyping defaultGamma incDictionary
        (.cons (.lit (.bool true)) (.cons (.word "inc") .empty)) input output := by
  intro typing
  cases typing with
  | cons trueTyping rest =>
    cases trueTyping with
    | lit trueType =>
      cases rest with
      | cons incTyping _ =>
        cases incTyping with
        | word h =>
          obtain ⟨entry, σ, found, instantiated, _⟩ := h
          simp only [incDictionary, defaultGamma, Option.some.injEq] at found trueType
          subst found trueType
          simp [incEntry, StackType.subst, ValueType.subst] at instantiated

end RowInstantiation

#print axioms RowInstantiation.oneTwoThreePlus_typed
#print axioms RowInstantiation.plus_over_quotation_preserved
#print axioms RowInstantiation.inc_called_deeper_safe
#print axioms RowInstantiation.inc_over_world_safe
#print axioms RowInstantiation.twice_called_deeper
#print axioms RowInstantiation.twice_called_deeper_safe
#print axioms RowInstantiation.oneFiveQuoteCall_typed
#print axioms RowInstantiation.fiveOneQuoteCall_typed
#print axioms RowInstantiation.factorialDictionary_wellTyped
#print axioms RowInstantiation.factAcc_called_deeper_progress
#print axioms RowInstantiation.booleansDictionary_wellTyped
#print axioms RowInstantiation.coreDictionary_wellTyped
#print axioms RowInstantiation.minInt_call_is_instance
#print axioms RowInstantiation.coreExample_called_deeper
#print axioms RowInstantiation.trueOneAddInt_untyped
#print axioms RowInstantiation.trueOnePlus_untyped
#print axioms RowInstantiation.worldDup_untyped
#print axioms RowInstantiation.worldDrop_untyped
#print axioms RowInstantiation.trueInc_untyped
