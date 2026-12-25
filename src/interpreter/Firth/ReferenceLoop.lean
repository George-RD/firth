import Firth.KernelSafety

/-!
# The loop of the reference runner, and what a run from a typed start gives

`execute` is the loop that `firthReferenceRun` and `firth test` run
(`FirthReferenceRun.lean`). It takes the steps of `step`, and adds what a report
needs: the first steps' stacks and charges, the counts, and a name for how the
run ended. `execute_safe` is type safety for this loop itself: under a
dictionary with the bodies of one that is well typed in the kernel, a run from a
typed configuration ends with a stack of the output type, or at a fault of a
primitive declared partial, or when its fuel is spent. No other trap is
possible: not `stack-fault`, `type-fault`, `unknown-word` or
`unknown-primitive`.
-/

namespace Firth.ReferenceRun
open Firth.Interpreter

/-- One recorded step: the stack before it, and its charge. -/
structure TraceEntry where
  stack : Stack
  cost : Nat

structure Execution where
  status : String
  trap : Option String
  config : Config
  trace : List TraceEntry
  steps : Nat
  cost : Nat

/-- The name of the trap of a configuration that cannot step. -/
def trap (gamma : Gamma) (dictionary : Dictionary) : Config → String
  | { program := .cons atom _, .. } => match atom with
    | .word name => if dictionary name |>.isSome then "stack-fault" else "unknown-word"
    | .prim name => if gamma.primitive name |>.isSome then "primitive-fault" else "unknown-primitive"
    | .lit _ | .quotation _ => "type-fault"
    | _ => "stack-fault"
  | _ => "stack-fault"

/-- The most trace entries a run records, the VM's `MAX_TRACE_EVENTS`. Later
steps still run and are charged; only their entries are not kept, so the
output stays bounded whatever the fuel budget. -/
def traceLimit : Nat := 4096

/-- Takes steps from `config` until the run ends. `trace` has the entries of the
steps before, the last first, and no entry is added from step `limit` on. -/
def loop (gamma : Gamma) (dictionary : Dictionary) (limit : Nat)
    (fuel : Nat) (config : Config) (trace : List TraceEntry) (steps cost : Nat) : Execution :=
  -- A function, so that the trace is reversed once, when the run ends.
  let exhausted (_ : Unit) : Execution :=
    { status := "trap", trap := some "fuel-exhausted", config, trace := trace.reverse, steps, cost }
  match step gamma dictionary defaultCosts config with
  | .terminal final => { status := "success", trap := none, config := final, trace := trace.reverse, steps, cost }
  | .stuck final => match fuel with
    | 0 => exhausted ()
    | _ + 1 => { status := "trap", trap := some (trap gamma dictionary final), config := final, trace := trace.reverse, steps, cost }
  | .stepped next charge => match fuel with
    | 0 => exhausted ()
    | fuel + 1 =>
      let trace := if steps < limit then { stack := config.stack, cost := charge } :: trace else trace
      loop gamma dictionary limit fuel next trace (steps + 1) (cost + charge)

/-- Runs a configuration. Every step needs a unit of fuel, a step that faults
included: a budget spent when a step is still to be taken is
`fuel-exhausted`, whether or not that step would have faulted, as on the VM
and the target semantics, which check their fuel before they validate an
instruction. A finished program needs none. -/
def execute (gamma : Gamma) (dictionary : Dictionary) (traced : Bool) (fuel : Nat) (config : Config) : Execution :=
  loop gamma dictionary (if traced then traceLimit else 0) fuel config [] 0 0

/-- The three ways a run from a typed start with this `fuel` can end, at the
output type `output`: it finished, it took as many steps as it had fuel for and
is still typed, or it is at a fault of a primitive declared partial. `typed` is the dictionary with the declared types, and `dictionary`
the one that runs. -/
def SafeExecution (gamma : Gamma) (typed dictionary : Dictionary) (output : StackType) (fuel : Nat)
    (execution : Execution) : Prop :=
  (execution.status = "success" ∧ execution.trap = none ∧
    execution.config.program = .empty ∧ StackTyping gamma typed execution.config.stack output) ∨
  (execution.status = "trap" ∧ execution.trap = some "fuel-exhausted" ∧ execution.steps = fuel ∧
    TypedConfigAt gamma typed execution.config output) ∨
  (execution.status = "trap" ∧ execution.trap = some "primitive-fault" ∧
    TypedConfigAt gamma typed execution.config output ∧
    PrimitiveFault gamma dictionary defaultCosts execution.config)

theorem trap_of_fault {gamma : Gamma} {dictionary : Dictionary} {costs : CostTable} {config : Config}
    (fault : PrimitiveFault gamma dictionary costs config) : trap gamma dictionary config = "primitive-fault" := by
  obtain ⟨name, specification, rest, atom, known, _⟩ := fault
  obtain ⟨stack, program⟩ := config
  subst atom
  simp [trap, known]

theorem loop_safe {decls : Decls} {typed dictionary : Dictionary} {output : StackType} {limit : Nat}
    (wellTyped : DictionaryWellTyped (standardGamma decls) typed) (sameBodies : dictionary.bodies = typed.bodies) :
    ∀ fuel config trace steps cost, TypedConfigAt (standardGamma decls) typed config output →
      SafeExecution (standardGamma decls) typed dictionary output (steps + fuel)
        (loop (standardGamma decls) dictionary limit fuel config trace steps cost) := by
  have stuckEnd : ∀ config final, TypedConfigAt (standardGamma decls) typed config output →
      step (standardGamma decls) dictionary defaultCosts config = .stuck final →
      final = config ∧ PrimitiveFault (standardGamma decls) dictionary defaultCosts config := by
    intro config final here stopped
    rcases typed_safeAt defaultCosts wellTyped sameBodies here with ⟨ended, _⟩ | ⟨_, ⟨next, cost, moved⟩ | fault⟩
    · obtain ⟨stack, program⟩ := config
      simp only at ended
      subst ended
      simp [step] at stopped
    · rw [stopped] at moved; cases moved
    · have again := fault
      obtain ⟨_, _, _, _, _, _, stuck⟩ := again
      rw [stopped] at stuck
      cases stuck
      exact ⟨rfl, fault⟩
  intro fuel
  induction fuel with
  | zero =>
      intro config trace steps cost here
      unfold loop
      dsimp only
      split
      · rename_i done
        obtain ⟨rfl, empty⟩ := step_terminal done
        rcases typed_safeAt defaultCosts wellTyped sameBodies here with ⟨_, stack⟩ | ⟨more, _⟩
        · exact .inl ⟨rfl, rfl, empty, stack⟩
        · exact absurd empty more
      · exact .inr (.inl ⟨rfl, rfl, rfl, here⟩)
      · exact .inr (.inl ⟨rfl, rfl, rfl, here⟩)
  | succ fuel ih =>
      intro config trace steps cost here
      unfold loop
      dsimp only
      split
      · rename_i done
        obtain ⟨rfl, empty⟩ := step_terminal done
        rcases typed_safeAt defaultCosts wellTyped sameBodies here with ⟨_, stack⟩ | ⟨more, _⟩
        · exact .inl ⟨rfl, rfl, empty, stack⟩
        · exact absurd empty more
      · rename_i stopped
        obtain ⟨rfl, fault⟩ := stuckEnd _ _ here stopped
        exact .inr (.inr ⟨rfl, congrArg some (trap_of_fault fault), here, fault⟩)
      · rename_i moved
        rw [show steps + (fuel + 1) = steps + 1 + fuel by omega]
        exact ih _ _ _ _ (step_keeps wellTyped sameBodies here moved)

/-- Type safety of the reference runner's own loop. -/
theorem execute_safe {decls : Decls} {typed dictionary : Dictionary} {output : StackType}
    (wellTyped : DictionaryWellTyped (standardGamma decls) typed) (sameBodies : dictionary.bodies = typed.bodies)
    {config : Config} (start : TypedConfigAt (standardGamma decls) typed config output) (traced : Bool) (fuel : Nat) :
    SafeExecution (standardGamma decls) typed dictionary output fuel
      (execute (standardGamma decls) dictionary traced fuel config) := by
  have safe := loop_safe (limit := if traced then traceLimit else 0) wellTyped sameBodies fuel config [] 0 0 start
  rw [Nat.zero_add] at safe
  exact safe

end Firth.ReferenceRun
