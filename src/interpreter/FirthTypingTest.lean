import Firth.PrimitiveSafety
import Firth.ProgramLogic
import exports.Stdlib.Core
import exports.Programs.Factorial
import exports.Programs.Booleans

/-!
Lean tests of the kernel typing judgement's row instantiation. Each theorem
is checked when this module is built.

They live here rather than in `FirthTest.lean` because they need the
registry proofs of `Firth.PrimitiveSafety`, which imports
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
`dictionary` records the reference's placeholder `adapterWordType`
(`ρ → ρ`) instead, which is not these words' type, so the dictionaries here
pair the exported bodies with their erased types. -/

namespace RowInstantiation
open Firth.Logic (int64Gamma)

abbrev ρ : StackType := .row "ρ"
abbrev I : ValueType := .base .int .many
abbrev B : ValueType := .base .bool .many
abbrev SB : ValueType := .base .boolSeq .many
abbrev W : ValueType := .base .world .linear

/-- The substitution that puts `stack` at every row. Every signature used
here has the one row `ρ`, so this is its instance at `ρ := stack`. -/
abbrev on (stack : StackType) : RowSubst := fun _ => stack

/-! ### A primitive under a deeper stack: `1 2 3 prim +` -/

theorem int64Gamma_plus : int64Gamma.primitive (.int .add) = some (intPrim .add).toSpec := rfl

def oneTwoThreePlus : Program :=
  .cons (.lit (.int 1)) (.cons (.lit (.int 2)) (.cons (.lit (.int 3)) (.cons (.prim (.int .add)) .empty)))

/-- `1 2 3 prim +` from the empty stack: `+` is typed at its
signature's instance `ρ := ρ·Int`. -/
theorem oneTwoThreePlus_typed :
    ProgramTyping int64Gamma emptyDictionary oneTwoThreePlus ρ (.snoc (.snoc ρ I) I) := by
  exact .cons (.lit rfl) (.cons (.lit rfl) (.cons (.lit rfl)
    (.cons (.prim ⟨_, on (.snoc ρ I), rfl, rfl, rfl⟩) .empty)))

/-- So `standardGamma_progress`, the progress theorem for the registry every
proof record uses, applies to it: it steps or stops at a primitive fault. -/
theorem oneTwoThreePlus_progress (costs : CostTable) :
    (∃ next, HasSuccessor int64Gamma emptyDictionary costs
        { stack := [], program := oneTwoThreePlus } next) ∨
      PrimitiveFault int64Gamma emptyDictionary costs
        { stack := [], program := oneTwoThreePlus } :=
  standardGamma_progress emptyDictionary costs (fun _ _ found => by cases found)
    ⟨_, _, .empty, oneTwoThreePlus_typed⟩ (by simp [oneTwoThreePlus])

/-- With a quotation beneath the arguments, `+` is typed at `ρ := ρ·[ρ → ρ]`,
and preservation under `int64Gamma` gives the successor a typing. -/
theorem plus_over_quotation_preserved (costs : CostTable) {next : Config}
    (successor : HasSuccessor int64Gamma emptyDictionary costs
      { stack := [.literal (.int 2), .literal (.int 1), .quotation .empty .many],
        program := .cons (.prim (.int .add)) .empty } next) :
    TypedConfig int64Gamma emptyDictionary next :=
  preservation int64Gamma emptyDictionary costs (fun _ _ found => by cases found)
    (standardGamma_primitivesWellFormed emptyDictionary).1
    ⟨.snoc (.snoc (.snoc ρ (.quotation ρ ρ .many)) I) I, _,
      .cons (.literal rfl) (.cons (.literal rfl) (.cons (.quotation .empty) .empty)),
      .cons (.prim ⟨_, on (.snoc ρ (.quotation ρ ρ .many)), int64Gamma_plus, rfl, rfl⟩) .empty⟩
    successor

/-! ### A word under a deeper stack -/

def incEntry : WordEntry :=
  { type := { rowVariables := ["ρ"], input := .snoc ρ I, output := .snoc ρ I },
    body := .cons (.lit (.int 1)) (.cons (.prim (.int .add)) .empty) }

def incDictionary : Dictionary
  | "inc" => some incEntry
  | _ => none

theorem incBody_typed :
    ProgramTyping int64Gamma incDictionary incEntry.body (.snoc ρ I) (.snoc ρ I) :=
  .cons (.lit rfl) (.cons (.prim ⟨_, on ρ, rfl, rfl, rfl⟩) .empty)

theorem incDictionary_wellTyped : DictionaryWellTyped int64Gamma incDictionary := by
  intro name entry found
  unfold incDictionary at found
  split at found
  · cases found; exact incBody_typed
  · cases found

/-- `7 5 inc`: the word is called with `7` beneath its argument, at its type's
instance `ρ := ρ·Int`. -/
theorem inc_called_deeper :
    TypedConfig int64Gamma incDictionary
      { stack := [.literal (.int 5), .literal (.int 7)], program := .cons (.word "inc") .empty } :=
  ⟨_, _, .cons (.literal rfl) (.cons (.literal rfl) .empty),
    .cons (.word ⟨incEntry, on (.snoc ρ I), rfl, rfl, rfl⟩) .empty⟩

/-- The type-safety theorem for the shipped table applies to that call. -/
theorem inc_called_deeper_safe (costs : CostTable) :
    (∃ next, HasSuccessor int64Gamma incDictionary costs
        { stack := [.literal (.int 5), .literal (.int 7)], program := .cons (.word "inc") .empty }
        next ∧ TypedConfig int64Gamma incDictionary next) ∨
      PrimitiveFault int64Gamma incDictionary costs
        { stack := [.literal (.int 5), .literal (.int 7)], program := .cons (.word "inc") .empty } :=
  standardGamma_typeSafety incDictionary costs incDictionary_wellTyped inc_called_deeper (by simp)

/-- The substitution theorem frames the body itself under a deeper stack. -/
theorem incBody_framed :
    ProgramTyping int64Gamma incDictionary incEntry.body
      (.snoc (.snoc ρ B) I) (.snoc (.snoc ρ B) I) :=
  incBody_typed.subst (on (.snoc ρ B))

/-! ### A linear World beneath the arguments -/

/-- `prim io.read-all drop 1 2 prim int.add drop` takes a World and returns it:
`+` is typed at `ρ := ρ·World`, with the linear World beneath its
arguments. -/
theorem addInt_over_world_typed :
    ProgramTyping int64Gamma emptyDictionary
      (.cons (.prim (.io .readAll)) (.cons .drop (.cons (.lit (.int 1)) (.cons (.lit (.int 2))
        (.cons (.prim (.int .add)) (.cons .drop .empty))))))
      (.snoc ρ W) (.snoc ρ W) :=
  .cons (.prim ⟨_, on ρ, rfl, rfl, rfl⟩) (.cons (.drop rfl) (.cons (.lit rfl) (.cons (.lit rfl)
    (.cons (.prim ⟨_, on (.snoc ρ W), rfl, rfl, rfl⟩) (.cons (.drop rfl) .empty)))))

/-- A word called with the World beneath its argument:
`prim io.arg-count inc drop`, `inc` at `ρ := ρ·World`. -/
theorem inc_over_world_typed :
    ProgramTyping int64Gamma incDictionary
      (.cons (.prim (.io .argCount)) (.cons (.word "inc") (.cons .drop .empty)))
      (.snoc ρ W) (.snoc ρ W) :=
  .cons (.prim ⟨_, on ρ, rfl, rfl, rfl⟩)
    (.cons (.word ⟨incEntry, on (.snoc ρ W), rfl, rfl, rfl⟩) (.cons (.drop rfl) .empty))

/-- The configuration in the middle of that run, with the World on the stack,
is typed, so type safety covers it. -/
theorem inc_over_world_safe (costs : CostTable) (state : Firth.World.State) :
    let config : Config :=
      { stack := [.literal (.int 5), .world state],
        program := .cons (.word "inc") (.cons .drop (.cons (.prim (.io .readAll)) .empty)) }
    (∃ next, HasSuccessor int64Gamma incDictionary costs config next ∧
        TypedConfig int64Gamma incDictionary next) ∨
      PrimitiveFault int64Gamma incDictionary costs config :=
  standardGamma_typeSafety incDictionary costs incDictionary_wellTyped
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
    ProgramTyping int64Gamma twiceDictionary twiceEntry.body
      twiceEntry.type.input twiceEntry.type.output :=
  .cons (.dup rfl) (.cons .dip (.cons .call .empty))

theorem twiceDictionary_wellTyped : DictionaryWellTyped int64Gamma twiceDictionary := by
  intro name entry found
  unfold twiceDictionary at found
  split at found
  · cases found; exact twiceBody_typed
  · cases found

/-- `[ 1 prim int.add ]`, the quotation passed to `twice` below. -/
def addOne : Program := .cons (.lit (.int 1)) (.cons (.prim (.int .add)) .empty)

/-- `9 5 [ 1 prim int.add ] twice`: `twice` is called with `9` beneath its
arguments, at `ρ := ρ·Int`, and its quotation argument is typed at
`ρ·Int·Int → ρ·Int·Int`, the instance of the quotation type in its
signature. -/
theorem twice_called_deeper :
    ProgramTyping int64Gamma twiceDictionary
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
    (∃ next, HasSuccessor int64Gamma twiceDictionary costs config next ∧
        TypedConfig int64Gamma twiceDictionary next) ∨
      PrimitiveFault int64Gamma twiceDictionary costs config :=
  standardGamma_typeSafety twiceDictionary costs twiceDictionary_wellTyped
    ⟨_, _, .cons (.quotation (.cons (.lit rfl) (.cons (.prim ⟨_, on (.snoc ρ I), rfl, rfl, rfl⟩) .empty)))
      (.cons (.literal rfl) (.cons (.literal rfl) .empty)),
      .cons (.word ⟨twiceEntry, on (.snoc ρ I), rfl, rfl, rfl⟩) .empty⟩
    (by simp)

/-! ### `1 5 quote call` and `5 1 quote call` -/

theorem oneFiveQuoteCall_typed :
    ProgramTyping int64Gamma emptyDictionary
      (.cons (.lit (.int 1)) (.cons (.lit (.int 5)) (.cons .quote (.cons .call .empty))))
      ρ (.snoc (.snoc ρ I) I) :=
  .cons (.lit rfl) (.cons (.lit rfl) (.cons (.quote (frame := .snoc ρ I)) (.cons .call .empty)))

theorem fiveOneQuoteCall_typed :
    ProgramTyping int64Gamma emptyDictionary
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
theorem factAcc_recurse :
    ProgramTyping int64Gamma factorialDictionary
      (.cons .dup (.cons (.lit (.int 1)) (.cons (.prim (.int .sub))
        (.cons (.quotation (.cons (.prim (.int .mul)) .empty)) (.cons .dip
          (.cons (.word "fact-acc") .empty))))))
      (.snoc (.snoc ρ I) I) (.snoc ρ I) := by
  exact .cons (.dup rfl) (.cons (.lit rfl) (.cons (.prim ⟨_, on (.snoc (.snoc ρ I) I), rfl, rfl, rfl⟩)
    (.cons (.quotation (.cons (.prim ⟨_, on ρ, rfl, rfl, rfl⟩) .empty)) (.cons .dip
      (.cons (.word ⟨_, on ρ, rfl, rfl, rfl⟩) .empty)))))

theorem factorialDictionary_wellTyped :
    DictionaryWellTyped int64Gamma factorialDictionary := by
  intro name entry found
  unfold factorialDictionary at found
  split at found <;> cases found
  · -- `fact`: `1 swap fact-acc`
    exact .cons (.lit rfl) (.cons .swap (.cons (.word ⟨_, on ρ, rfl, rfl, rfl⟩) .empty))
  · -- `fact-acc`: `dup 0 prim = [ drop ] [ ... ] if`, `=` at `ρ := ρ·Int·Int`
    have recurse := factAcc_recurse
    exact .cons (.dup rfl) (.cons (.lit rfl)
      (.cons (.prim ⟨_, on (.snoc (.snoc ρ I) I), rfl, rfl, rfl⟩)
      (.cons (.quotation (.cons (.drop rfl) .empty)) (.cons (.quotation recurse)
        (.cons .ifThenElse .empty)))))

/-- `9 1 5 fact-acc`: the recursive word called with `9` beneath its two
arguments, at `ρ := ρ·Int`. Its unfolded body recurses at that instance. -/
theorem factAcc_called_deeper :
    TypedConfig int64Gamma factorialDictionary
      { stack := [.literal (.int 5), .literal (.int 1), .literal (.int 9)],
        program := .cons (.word "fact-acc") .empty } := by
  exact ⟨_, _, .cons (.literal rfl) (.cons (.literal rfl) (.cons (.literal rfl) .empty)),
    .cons (.word ⟨_, on (.snoc ρ I), rfl, rfl, rfl⟩) .empty⟩

theorem factAcc_called_deeper_progress (costs : CostTable) :
    (∃ next, HasSuccessor int64Gamma factorialDictionary costs
        { stack := [.literal (.int 5), .literal (.int 1), .literal (.int 9)],
          program := .cons (.word "fact-acc") .empty } next) ∨
      PrimitiveFault int64Gamma factorialDictionary costs
        { stack := [.literal (.int 5), .literal (.int 1), .literal (.int 9)],
          program := .cons (.word "fact-acc") .empty } :=
  standardGamma_progress factorialDictionary costs (factorialDictionary_wellTyped)
    (factAcc_called_deeper) (by simp)

end Factorial

/-! ### The two-capture lowering, as erasure emits it

Erasure (`closeQuotation`, `src/elaborator/Firth/Erasure.lean`) lowers a
quotation that uses two locals `x` and `y` to
`x quote y quote compose [ locals { x y } { ... } ] compose`: it quotes each
local, composes the two, and composes the result with a quotation that finds
both on the stack. The second `quote` is typed at the frame `F · x`, not at a
row, which `AtomTyping.quote` allows since `dec.kernel-row-instantiation`.

`all-from` in `examples/programs/booleans.firth` had this shape until the
branches of an `if` ran in place (#302), and no exported program has it now.
`closeTwo` is written out here so that the test does not depend on which
programs do. -/

/-- The lowering, for two locals under one value: `roll 2` reads each of them for
the last time. In `all-from` the value was the condition of an `if`. -/
def closeTwo (body : Program) : Program :=
  .cons (.roll 2) (.cons .quote (.cons (.roll 2) (.cons .quote (.cons .compose
    (.cons (.quotation body) (.cons .compose .empty))))))

/-- It types at any stack and any types of the two locals, linear ones included:
the closure is then linear. -/
theorem closeTwo_typed {gamma : Gamma} {dictionary : Dictionary} {body : Program}
    {frame output below : StackType} {x y top : ValueType}
    (bodyTyped : ProgramTyping gamma dictionary body (.snoc (.snoc frame x) y) output) :
    ProgramTyping gamma dictionary (closeTwo body) (.snoc (.snoc (.snoc below x) y) top)
      (.snoc (.snoc below top) (.quotation frame output
        (usageMeet (usageMeet (usageMeet .many x.usage) (usageMeet .many y.usage))
          (programUsage body)))) :=
  .cons (.roll rfl) (.cons (.quote (frame := frame)) (.cons (.roll rfl)
    (.cons (.quote (frame := .snoc frame x)) (.cons .compose
      (.cons (.quotation bodyTyped) (.cons .compose .empty))))))

/-! ### Words that call each other: the dictionary of `booleans.firth` -/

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

/-- The branch that goes on: the two locals moved to the top in turn
(`swap swap` is the erased `xs i`), then the recursive call. -/
theorem allFrom_recurse :
    ProgramTyping int64Gamma booleansDictionary
      (.cons .swap (.cons .swap (.cons (.lit (.int 1)) (.cons (.prim (.int .add))
        (.cons (.word "all-from") .empty)))))
      (.snoc (.snoc ρ SB) I) (.snoc ρ B) := by
  exact .cons .swap (.cons .swap (.cons (.lit rfl) (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩)
    (.cons (.word ⟨_, on _, rfl, rfl, rfl⟩) .empty))))

/-- A branch that stops: it drops the two locals and leaves `value`. -/
theorem allFrom_stop (value : Bool) :
    ProgramTyping int64Gamma booleansDictionary
      (.cons .drop (.cons .drop (.cons (.lit (.bool value)) .empty)))
      (.snoc (.snoc ρ SB) I) (.snoc ρ B) := by
  exact .cons (.drop rfl) (.cons (.drop rfl) (.cons (.lit rfl) .empty))

/-- The branch for an index inside the sequence, with an `if` of its own on
the locals it finds on the stack. -/
theorem allFrom_step :
    ProgramTyping int64Gamma booleansDictionary
      (.cons (.pick 1) (.cons (.pick 1) (.cons (.prim (.seq .at .bool))
        (.cons (.quotation (.cons .swap (.cons .swap (.cons (.lit (.int 1)) (.cons (.prim (.int .add))
          (.cons (.word "all-from") .empty))))))
        (.cons (.quotation (.cons .drop (.cons .drop (.cons (.lit (.bool false)) .empty))))
        (.cons .ifThenElse .empty))))))
      (.snoc (.snoc ρ SB) I) (.snoc ρ B) := by
  have recurse := allFrom_recurse
  have stop := allFrom_stop false
  exact .cons (.pick rfl rfl) (.cons (.pick rfl rfl) (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩)
    (.cons (.quotation recurse) (.cons (.quotation stop) (.cons .ifThenElse .empty)))))

/-- `all-from` closed this branch over `xs` and `i`, above the condition it
had computed, before #302. -/
theorem allFrom_closed :
    ProgramTyping int64Gamma booleansDictionary
      (closeTwo (.cons .swap (.cons .swap (.cons (.lit (.int 1)) (.cons (.prim (.int .add))
        (.cons (.word "all-from") .empty))))))
      (.snoc (.snoc (.snoc ρ SB) I) B) (.snoc (.snoc ρ B) (.quotation ρ (.snoc ρ B) .many)) :=
  closeTwo_typed allFrom_recurse

theorem allFrom_typed :
    ProgramTyping int64Gamma booleansDictionary «all-from».body (.snoc (.snoc ρ SB) I) (.snoc ρ B) := by
  have step := allFrom_step
  have stop := allFrom_stop true
  unfold «all-from».body
  exact .cons (.dup rfl) (.cons (.pick rfl rfl) (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩)
    (.cons (.prim ⟨_, on _, rfl, rfl, rfl⟩) (.cons (.quotation step) (.cons (.quotation stop)
    (.cons .ifThenElse .empty))))))

theorem booleansDictionary_wellTyped :
    DictionaryWellTyped int64Gamma booleansDictionary := by
  intro name entry found
  have allFrom := allFrom_typed
  unfold booleansDictionary at found
  split at found <;> cases found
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
erasure: `<` at `ρ := ρ·Int·Int`, and each branch drops the local it does not leave. -/
theorem minInt_typed :
    ProgramTyping int64Gamma coreDictionary «core.min-int».body (.snoc (.snoc ρ I) I) (.snoc ρ I) := by
  unfold «core.min-int».body
  exact .cons (.pick rfl rfl) (.cons (.pick rfl rfl)
    (.cons (.prim ⟨_, on (.snoc (.snoc ρ I) I), rfl, rfl, rfl⟩)
    (.cons (.quotation (.cons (.drop rfl) .empty))
    (.cons (.quotation (.cons .swap (.cons (.drop rfl) .empty)))
    (.cons .ifThenElse .empty)))))

theorem coreDictionary_wellTyped :
    DictionaryWellTyped int64Gamma coreDictionary := by
  intro name entry found
  have minInt := minInt_typed
  unfold coreDictionary at found
  split at found <;> cases found
  · exact .empty
  · exact .cons (.dup rfl) .empty
  · exact .cons (.drop rfl) .empty
  · exact .cons .swap .empty
  · -- `core.example`: `7 duplicate-int discard-int identity`
    exact .cons (.lit rfl) (.cons (.word ⟨_, on _, rfl, rfl, rfl⟩)
      (.cons (.word ⟨_, on _, rfl, rfl, rfl⟩) (.cons (.word ⟨_, on _, rfl, rfl, rfl⟩) .empty)))
  · exact minInt
  · exact .cons (.pick rfl rfl) (.cons (.pick rfl rfl)
      (.cons (.prim ⟨_, on (.snoc (.snoc ρ I) I), rfl, rfl, rfl⟩)
      (.cons (.quotation (.cons .swap (.cons (.drop rfl) .empty)))
      (.cons (.quotation (.cons (.drop rfl) .empty))
      (.cons .ifThenElse .empty)))))

/-- The gap `todo.kernel-checked-elaboration` records, not a behaviour this
PR wants: with `core.example`'s rowless signature written over a free row,
`5 core.example` is typed under a deeper stack, at `ρ := ρ·Int`. The
elaborator refuses that call (`firth.type.word-input-mismatch`). Under the
unrestricted (WORD) no encoding of a rowless signature avoids this, since `σ`
moves every row (`dec.kernel-row-instantiation`, Consequences). -/
theorem coreExample_called_deeper :
    ProgramTyping int64Gamma coreDictionary
      (.cons (.lit (.int 5)) (.cons (.word "core.example") .empty)) ρ (.snoc (.snoc ρ I) I) := by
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
theorem minInt_call_is_instance {input output : StackType}
    (typing : AtomTyping int64Gamma coreDictionary (.word "core.min-int") input output) :
    ∃ σ : RowSubst, (∀ row, row ∉ ["ρ"] → σ row = .row row) ∧
      (StackType.snoc (.snoc ρ I) I).subst σ = input ∧ (StackType.snoc ρ I).subst σ = output :=
  (word_rule_closed (entry := minIntEntry) rfl minIntEntry_closed).mp typing

end Core

/-! ### Planted ill-typed programs

Instantiation fills a row; it cannot change a value's type or usage. -/

/-- `true 1 prim +` has no derivation, at any input and output: the
instance `ρ := Σ` of `+`'s input is `Σ·Int·Int`, never `Σ·Bool·Int`. -/
theorem trueOnePlus_untyped {dictionary : Dictionary} (input output : StackType) :
    ¬ ProgramTyping int64Gamma dictionary
        (.cons (.lit (.bool true)) (.cons (.lit (.int 1)) (.cons (.prim (.int .add)) .empty)))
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
              simp only [standardGamma, Literal.wellTyped, if_true, Option.some.injEq] at trueType oneType
              cases found
              subst trueType oneType
              cases instantiated

/-- `prim io.read-all drop dup` has no derivation: the World an I/O primitive
returns is linear at every instance, and `dup` needs a `many` value. -/
theorem worldDup_untyped {dictionary : Dictionary} (input output : StackType) :
    ¬ ProgramTyping int64Gamma dictionary
        (.cons (.prim (.io .readAll)) (.cons .drop (.cons .dup .empty))) input output := by
  intro typing
  cases typing with
  | cons readTyping rest =>
    cases readTyping with
    | prim h =>
      obtain ⟨specification, σ, found, _, rfl⟩ := h
      cases found
      cases rest with
      | cons dropTyping rest =>
        cases dropTyping with
        | drop _ =>
          cases rest with
          | cons dupTyping _ =>
            cases dupTyping with
            | dup many => cases many

/-- `prim io.read-all drop drop` has no derivation either: a program cannot
throw its World away. -/
theorem worldDrop_untyped {dictionary : Dictionary} (input output : StackType) :
    ¬ ProgramTyping int64Gamma dictionary
        (.cons (.prim (.io .readAll)) (.cons .drop (.cons .drop .empty))) input output := by
  intro typing
  cases typing with
  | cons readTyping rest =>
    cases readTyping with
    | prim h =>
      obtain ⟨specification, σ, found, _, rfl⟩ := h
      cases found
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
    ¬ ProgramTyping int64Gamma incDictionary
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
          simp only [incDictionary, standardGamma, Literal.wellTyped, if_true, Option.some.injEq] at found trueType
          subst found trueType
          cases instantiated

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
#print axioms RowInstantiation.closeTwo_typed
#print axioms RowInstantiation.allFrom_closed
#print axioms RowInstantiation.booleansDictionary_wellTyped
#print axioms RowInstantiation.coreDictionary_wellTyped
#print axioms RowInstantiation.minInt_call_is_instance
#print axioms RowInstantiation.coreExample_called_deeper
#print axioms RowInstantiation.trueOnePlus_untyped
#print axioms RowInstantiation.worldDup_untyped
#print axioms RowInstantiation.worldDrop_untyped
#print axioms RowInstantiation.trueInc_untyped
