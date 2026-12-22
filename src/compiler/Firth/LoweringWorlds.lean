import compiler.Firth.LoweringSimulation
import Firth.PrimitiveSafety

/-!
Which exceptions of `compileWords_correct` a typed program can meet.

`typed_no_world_copy`: no run of a typed program copies or discards a `World`,
because the typing rules of `dup`, `drop` and `pick` ask for a `many` type and
a `World` is linear. So for a word whose body the kernel types, the only
exceptions left are the call-depth bound and a run that quotes a `World`
(`typed_execute_of_reaches`). The second waits for
`todo.compiler-linear-captures`: no claim that the compiler theorem covers a
program which captures a `World` in a quotation, or a linear instance of a
`^linear` word that does, holds before it.
-/

namespace Firth.Compiler.LoweringCorrect

open Firth.Compiler Firth.Compiler.Lowering Firth.Compiler.TargetSemantics
open Firth.Interpreter (Config Dictionary Gamma CostTable TypedConfig DictionaryWellTyped
  PrimitivesPreserve)

/-- A configuration about to copy or discard a `World` has no type. -/
theorem worldCopyAt_untyped {gamma : Gamma} {dictionary : Dictionary} {cfg : Config}
    (typed : TypedConfig gamma dictionary cfg) : ¬ WorldCopyAt cfg := by
  obtain ⟨stack, program⟩ := cfg
  obtain ⟨stackType, outputType, hstack, hprogram⟩ := typed
  rintro (⟨state, S, rest, h1, h2 | h2⟩ | ⟨n, state, rest, h2, h1⟩) <;>
    simp only at h1 h2 <;> subst h2 <;> cases hprogram with
    | cons hatom _ => ?_
  · subst h1
    cases hatom with
    | dup hmany =>
        cases hstack with
        | cons hv _ => cases hv; cases hmany
  · subst h1
    cases hatom with
    | drop hmany =>
        cases hstack with
        | cons hv _ => cases hv; cases hmany
  · cases hatom with
    | pick hpick hmany =>
        obtain ⟨value, hvalue, hv⟩ := Firth.Interpreter.stackTyping_pickAt hstack hpick
        rw [h1] at hvalue
        cases hvalue
        cases hv
        cases hmany

theorem typed_reaches {gamma : Gamma} {dictionary : Dictionary} {costs : CostTable}
    (hD : DictionaryWellTyped gamma dictionary) (hP : PrimitivesPreserve gamma dictionary)
    {start finish : Config} {n k : Nat} (typed : TypedConfig gamma dictionary start)
    (h : Firth.Logic.Reaches gamma dictionary costs start finish n k) :
    TypedConfig gamma dictionary finish := by
  obtain ⟨trace, hsteps, hcost⟩ := h
  clear hsteps hcost
  induction trace with
  | nil => exact typed
  | cons cost first _ ih =>
      exact ih (Firth.Interpreter.preservation gamma dictionary costs hD hP typed ⟨cost, first⟩)

/-- No run of a typed program comes to a point where it copies or discards a
`World`, over any `Γ` whose primitives preserve types. -/
theorem typed_no_world_copy {gamma : Gamma} {dictionary : Dictionary} {costs : CostTable}
    (hD : DictionaryWellTyped gamma dictionary) (hP : PrimitivesPreserve gamma dictionary)
    {start finish : Config} {n k : Nat} (typed : TypedConfig gamma dictionary start)
    (h : Firth.Logic.Reaches gamma dictionary costs start finish n k) : ¬ WorldCopyAt finish :=
  worldCopyAt_untyped (typed_reaches hD hP typed h)

/-- `execute_of_reaches` for a typed body: the target halts as the interpreter
does, unless it runs out of frames or the run quotes a `World`. -/
theorem typed_execute_of_reaches {T : Firth.Interpreter.Decls} {D : Dictionary} {M image} (hI : ImageRel T M D image)
    (hD : DictionaryWellTyped (Firth.Interpreter.standardGamma T) D) {entry : String}
    {w : Firth.Compiler.Target.WordEntry} {body : Firth.Interpreter.Program}
    (hentry : image.find? (·.name == entry) = some w) (hbody : CodeRel T false M [] w.code body)
    {S S' : List Firth.Interpreter.Value} {stack : List Firth.Compiler.Target.Value}
    (typed : TypedConfig (Firth.Interpreter.standardGamma T) D ⟨S, body⟩)
    (hS : ListRel (ValRel T true M) S stack) {N k fuel : Nat}
    (hrun : Firth.Logic.Reaches (Firth.Interpreter.standardGamma T) D Firth.Interpreter.defaultCosts
      ⟨S, body⟩ ⟨S', .empty⟩ N k) (hfuel : N ≤ fuel) :
    (∃ s m', execute T image entry stack fuel = .halted s m' ∧ ListRel (ValRel T true M) S' s ∧
        m'.cost.kernel = k) ∨
      (∃ m', execute T image entry stack fuel = .trapped .callDepthExceeded m') ∨
      WorldRun T D ⟨S, body⟩ WorldCaptureAt := by
  rcases execute_of_reaches hI hentry hbody hS hrun hfuel with h | h | ⟨hw, cfg, n, k', h1, h2 | h2⟩
  · exact .inl h
  · exact .inr (.inl h)
  · exact (typed_no_world_copy hD (Firth.Interpreter.standardGamma_primitivesWellFormed D).1 typed h1 h2).elim
  · exact .inr (.inr ⟨hw, cfg, n, k', h1, h2⟩)

end Firth.Compiler.LoweringCorrect
