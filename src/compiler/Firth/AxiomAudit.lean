import Lean
import Lean.Replay
import compiler.Firth.ProofRecords

/-!
The audit behind AGENTS.md rule 11: the Lean kernel accepts every declaration of
this repository's built modules, and each may rest only on `propext`,
`Classical.choice` and `Quot.sound`, except the declarations in `exempt`.

The source scan in `tools/loop/check_zero_admit.py` finds the escape-hatch
keywords by name, but not every spelling of the same trust: `decide +native` and a direct use of
`Lean.ofReduceBool` also make a proof rest on the compiled evaluator. This
audit reads the environment that `lake build` produced instead of the text, so
it sees the constant each spelling leaves behind (`sorryAx`,
`Lean.ofReduceBool`, `Lean.ofReduceNat`, `Lean.trustCompiler`, the auxiliary
`_native` axioms and any other constant declared without a proof), however it
was written.

A build alone does not show that the kernel checked a declaration. Lean has a
debugging option that adds declarations unchecked, a metaprogram can set it, and
no constant records that it was on. So the audit sends each declaration of a
module to the kernel again (`Lean.Environment.replay`, part of Lean), in an
environment that holds what the module imports. Imported modules of this
repository are checked in their own turn, and those of Lean's toolchain, which
`lean-toolchain` pins, are trusted. As `replay` does, it passes over `unsafe` and
`partial` declarations, on which the kernel lets no other declaration rest.

`firthAxiomAudit MODULE...` imports the named modules and walks every constant
declared in one of them, through types, values and inductive constructors, as
`ProofRecords.reach` does for a record. It prints each constant that reaches any
other axioms, naming them, each module that has a declaration the kernel does
not accept, naming that, and exits 1. `exempt` names the one declaration
that rests on refused axioms on purpose. `tools/loop/check_zero_admit.py` runs
it once for each `.lean` file under `src`.
-/

namespace Firth.Compiler.AxiomAudit
open Lean

/-- Declarations allowed to rest on refused axioms, each with the module that
must declare it, and why. The same name declared in any other module is
audited like any declaration. The walk still passes through an exempt
declaration, so anything else that uses one is refused, and a renamed one is
refused under its new name. -/
def exempt : List (Name × Name × String) :=
  [(`Firth.ProofTests.Refused.trustsCompiler, `prooftests.Refused,
    "the proof-record audit's planted refusal (src/prooftests/Refused.lean)")]

/-- Whether `name`, as declared in `env`, is exempt: its name and its
declaring module must both match an entry. -/
def isExempt (env : Environment) (name : Name) : Bool :=
  exempt.any fun (exemptName, module, _) =>
    exemptName == name && (env.getModuleIdx? module).isSome &&
      env.getModuleIdxFor? name == env.getModuleIdx? module

/-- The refused axioms `name` reaches. -/
def refusedFrom (env : Environment) (roots : List Name) : Except String (List Name) := do
  let (_, axioms) ← Firth.Compiler.ProofRecords.reach.go env roots {} {}
  pure (axioms.toList.filter (!Firth.Compiler.ProofRecords.allowedAxioms.contains ·)
    |>.mergeSort (fun a b => a.toString ≤ b.toString))

/-- The constants declared in `modules`, less the exempt ones, sorted. -/
def declaredIn (env : Environment) (modules : List Name) : List Name :=
  let indices := modules.filterMap env.getModuleIdx?
  let names := env.constants.map₁.toList.filterMap fun (name, _) =>
    match env.getModuleIdxFor? name with
    | some index => if indices.contains index && !isExempt env name then some name else none
    | none => none
  names.mergeSort (fun a b => a.toString ≤ b.toString)

/-- Audit the declarations of `module` in `env`. Returns how many there were,
or the refusals. -/
def auditModule (env : Environment) (module : Name) : Except (List String) Nat := Id.run do
  -- A module missing from its own environment would have no declarations and
  -- pass silently; a module that only re-exports others is fine.
  if (env.getModuleIdx? module).isNone then
    return .error [s!"{module}: not found in its own environment"]
  let roots := declaredIn env [module]
  -- One walk from every root settles the common case; only a failure pays for
  -- a walk per root to name the culprits.
  match refusedFrom env roots with
  | .error message => .error [s!"{module}: {message}"]
  | .ok [] => .ok roots.length
  | .ok _ =>
      let mut refusals := []
      for root in roots do
        match refusedFrom env [root] with
        | .ok [] => pure ()
        | .ok axioms => refusals := refusals ++ [s!"{root} rests on {axioms}"]
        | .error message => refusals := refusals ++ [s!"{root}: {message}"]
      return .error refusals

/-- Sends every declaration of `module` to the kernel, over the module's imports.
Returns what the kernel says of the first it does not accept. -/
def replayModule (module : Name) : IO (Option String) := do
  let (data, _) ← readModuleData (← findOLean module)
  let constants := (data.constNames.zip data.constants).foldl
    (fun constants (name, info) => constants.insert name info) ({} : Std.HashMap Name ConstantInfo)
  let imports ← importModules data.imports {}
  try
    discard <| imports.replay constants
    return none
  catch error => return some (toString error)

def main (args : List String) : IO UInt32 := do
  if args.isEmpty then
    IO.eprintln "usage: firthAxiomAudit MODULE..."
    return 2
  initSearchPath (← findSysroot)
  let modules := args.map String.toName
  -- The named modules are imported together, so they must not clash: each
  -- executable's root module declares `main`, and the caller audits those
  -- one at a time.
  let env ← importModules (modules.map ({ module := · })).toArray {}
  let mut declarations := 0
  let mut refusals : List String := []
  for module in modules do
    match auditModule env module with
    | .ok count => declarations := declarations + count
    | .error found => refusals := refusals ++ found
    if let some message ← replayModule module then
      refusals := refusals ++ [s!"{module}: the kernel does not accept it: {message}"]
  unless refusals.isEmpty do
    for refusal in refusals do IO.eprintln s!"refused: {refusal}"
    return 1
  IO.println s!"audit of axioms passed: {declarations} declarations in {modules.length} modules are accepted by the kernel and rest only on {Firth.Compiler.ProofRecords.allowedAxioms}"
  return 0

end Firth.Compiler.AxiomAudit
