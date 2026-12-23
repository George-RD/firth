import Lean
import Lean.Replay
import compiler.Firth.ProofRecords

/-!
The audit behind AGENTS.md rule 11: the Lean kernel accepts the declarations of
this repository's built modules, and each may rest only on `propext`,
`Classical.choice` and `Quot.sound`, except the declarations in `exempt`. "What
it does not hold", below, says where this stops.

The source scan in `tools/loop/check_zero_admit.py` finds the escape-hatch
keywords by name, but not every spelling of the same trust: `decide +native` and a direct use of
`Lean.ofReduceBool` also make a proof rest on the compiled evaluator. This
audit reads the environment that `lake build` produced instead of the text, so
it sees the constant each spelling leaves behind (`sorryAx`,
`Lean.ofReduceBool`, `Lean.ofReduceNat`, `Lean.trustCompiler`, the auxiliary
`_native` axioms and any other constant declared without a proof), however it
was written.

A build alone does not show that the kernel checked a declaration. Lean has a
debugging option that adds declarations unchecked, a metaprogram can set it or
write a constant straight into the environment, and nothing records that it
did. So the audit sends the constants of a module to the kernel again
(`Lean.Environment.replay`, part of Lean), over what the module imports, and
then compares each stored constant with what the kernel made of it (`sameAs`).
Both this and the walk through axioms read the data the environment was built from
(`declaredIn`). That includes the private part of a file that starts with
`module`, whose public part stores a theorem without its proof.

What each kind of constant is held to:

- a theorem, a definition and an opaque constant: the kernel accepts its type and
  value, and it is stored as the kernel has it;
- an inductive type, its constructors and its recursors: the kernel accepts the type
  and its constructors and makes the recursors itself, and all are stored as it
  has them;
- a constant declared without a proof: the kernel accepts its type, and the walk
  refuses it unless it is one of the three. Every module must import `Init`, so
  those three, `Quot`, and the types the kernel computes on, such as `Nat`, are the toolchain's own;
- a quotient constant: only the four that the kernel itself has, which `Init`
  declares, so one declared under `src` is refused;
- a constant marked as not safe (`ConstantInfo.isUnsafe`) and a `partial`
  definition: nothing. `replay` passes over them, and the kernel refuses any other
  declaration that uses one.

An imported module must be audited too, or belong to Lean's toolchain, which
`lean-toolchain` pins and which is trusted, as is this program's own code.

What it does not hold: a module whose own code, run while it is built, sets out to
defeat it. The kernel trusts data that Lean keeps inside an expression, such as
whether it has a universe parameter. Code that casts one type to another unchecked can forge
that, and the replay hands the kernel the same forged expression. Such code, or any
with `IO`, can as well change files during the build, this audit's among them, so
no audit in the same build can hold it. The source scan refuses the words such a cast needs.
Code a build runs (`run_cmd`, `elab`, `initialize`, a macro that puts such a word
together) is for the reviewer of the diff to read.

`firthAxiomAudit MODULE... [--audited MODULE...]` imports the modules named first
and audits every constant declared in one of them, walking through types,
values and inductive constructors as `ProofRecords.reach` does for a record. The
modules after `--audited` are those the caller audits in other runs. It prints
each constant that reaches any other axioms, naming them, each module that has a
declaration the kernel does not accept or has otherwise, naming the first, and each import that
nobody audits, and exits 1. `exempt` names the one declaration
that rests on refused axioms on purpose. `tools/loop/check_zero_admit.py` runs
it once for each `.lean` file under `src`.
-/

namespace Firth.Compiler.AxiomAudit
open Lean
open Firth.Compiler.ProofRecords (Loaded)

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

/-- The refused axioms `roots` reach. -/
def refusedFrom (loaded : Loaded) (roots : List Name) : Except String (List Name) := do
  let (_, axioms) ← Firth.Compiler.ProofRecords.reach loaded roots
  pure (axioms.toList.filter (!Firth.Compiler.ProofRecords.allowedAxioms.contains ·)
    |>.mergeSort (fun a b => a.toString ≤ b.toString))

/-- What `module` declares in `env`: the data `env`
was built from, with the private part of a file that starts with `module`. -/
def dataOf (env : Environment) (module : Name) : Option ModuleData := do
  env.header.moduleData[(← env.getModuleIdx? module).toNat]?

/-- The constants declared in `module`, less the exempt ones, sorted. -/
def declaredIn (env : Environment) (module : Name) : List Name :=
  let names := ((dataOf env module).map (·.constNames.toList)).getD []
  (names.filter (!isExempt env ·)).mergeSort (fun a b => a.toString ≤ b.toString)

/-- Audit the declarations of `module` in `env`. Returns how many there were,
or the refusals. -/
def auditModule (loaded : Loaded) (module : Name) : Except (List String) Nat := Id.run do
  let env := loaded.env
  -- A module missing from its own environment would have no declarations and
  -- pass silently; a module that only re-exports others is fine.
  if (dataOf env module).isNone then
    return .error [s!"{module}: not found in its own environment"]
  let roots := declaredIn env module
  -- One walk from every root settles the common case; only a failure pays for
  -- a walk per root to name the culprits.
  match refusedFrom loaded roots with
  | .error message => .error [s!"{module}: {message}"]
  | .ok [] => .ok roots.length
  | .ok _ =>
      let mut refusals := []
      for root in roots do
        match refusedFrom loaded [root] with
        | .ok [] => pure ()
        | .ok axioms => refusals := refusals ++ [s!"{root} rests on {axioms}"]
        | .error message => refusals := refusals ++ [s!"{root}: {message}"]
      return .error refusals

/-- Whether `stored`, as a module has it, is what the kernel made of it. An
inductive type and a quotient constant have no equality of their own in Lean, so
their fields are compared here. -/
def sameAs (stored made : ConstantInfo) : Bool :=
  match stored, made with
  | .axiomInfo a, .axiomInfo b => a == b
  | .defnInfo a, .defnInfo b => a == b
  | .thmInfo a, .thmInfo b => a == b
  | .opaqueInfo a, .opaqueInfo b => a == b
  | .ctorInfo a, .ctorInfo b => a == b
  | .recInfo a, .recInfo b => a == b
  | .quotInfo a, .quotInfo b => a.toConstantVal == b.toConstantVal &&
      match a.kind, b.kind with
      | .type, .type | .ctor, .ctor | .lift, .lift | .ind, .ind => true
      | _, _ => false
  | .inductInfo a, .inductInfo b => a.toConstantVal == b.toConstantVal &&
      a.numParams == b.numParams && a.numIndices == b.numIndices && a.all == b.all &&
      a.ctors == b.ctors && a.numNested == b.numNested && a.isRec == b.isRec &&
      a.isUnsafe == b.isUnsafe && a.isReflexive == b.isReflexive
  | _, _ => false

/-- Sends what `module` declares to the kernel, over the module's imports, and
compares the result with what is stored. Returns why the first constant that fails
does, if one does. -/
def replayModule (env : Environment) (module : Name) : IO (Option String) := do
  let some data := dataOf env module | return some "it has no data"
  let stored := (data.constNames.zip data.constants).toList
  let imports ← importModules data.imports {}
  try
    let made := (← imports.replay (.ofList stored)).toKernelEnv
    for (name, info) in stored do
      unless info.isUnsafe || info.isPartial do
        match made.find? name with
        | none => return some s!"the kernel has no constant '{name}'"
        | some kernelInfo =>
            unless name == info.name && sameAs info kernelInfo do
              return some s!"'{name}' is stored otherwise than the kernel has it"
    return none
  catch error => return some s!"the kernel does not accept it: {error}"

/-- Why an import of a module in `env` cannot be relied on: every module there is in
`audited` or in the toolchain, whose files are under `toolchain`, and `Init` is one. -/
def importRefusals (env : Environment) (toolchain : System.FilePath) (audited : List Name) :
    IO (List String) := do
  let mut refusals := []
  if (env.getModuleIdx? `Init).isNone then refusals := ["Init is not imported"]
  for module in env.header.moduleNames do
    unless audited.contains module do
      let file ← IO.FS.realPath (← findOLean module)
      unless toolchain.components.isPrefixOf file.components do
        refusals := refusals ++
          [s!"{module} is imported, and is neither audited nor in Lean's toolchain"]
  return refusals

def main (args : List String) : IO UInt32 := do
  let modules := (args.takeWhile (· != "--audited")).map String.toName
  let others := ((args.dropWhile (· != "--audited")).drop 1).map String.toName
  if modules.isEmpty then
    IO.eprintln "usage: firthAxiomAudit MODULE... [--audited MODULE...]"
    return 2
  let sysroot ← findSysroot
  initSearchPath sysroot
  -- The named modules are imported together, so they must not clash: each
  -- executable's root module declares `main`, and the caller audits those
  -- one at a time.
  let env ← importModules (modules.map ({ module := · })).toArray {}
  let loaded := Loaded.of env
  let mut declarations := 0
  let toolchain ← IO.FS.realPath (sysroot / "lib" / "lean")
  let mut refusals ← importRefusals env toolchain (modules ++ others)
  for module in modules do
    match auditModule loaded module with
    | .ok count => declarations := declarations + count
    | .error found => refusals := refusals ++ found
    if let some message ← replayModule env module then
      refusals := refusals ++ [s!"{module}: {message}"]
  unless refusals.isEmpty do
    for refusal in refusals do IO.eprintln s!"refused: {refusal}"
    return 1
  IO.println s!"audit of axioms passed: {declarations} declarations in {modules.length} modules are accepted by the kernel and rest only on {Firth.Compiler.ProofRecords.allowedAxioms}"
  return 0

end Firth.Compiler.AxiomAudit
