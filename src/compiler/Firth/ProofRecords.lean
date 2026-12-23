import Lean
import compiler.Firth.ContractTarget
import compiler.Firth.Digest
import agent.Firth.Agent.DataJson
import elaborator.Firth.KernelTypes
import exports.All
import Firth.ProgramLogic

/-!
Proof records: Lean theorems about exported kernel programs, admitted as
evidence only after an audit that fails closed.

`src/proofs/contracts.json` lists the contracts a source's authors claim. Each
names a theorem, the proof module that declares it, the exported word it is
about, a `Firth.Logic.WordContract` definition, the registry (`gamma`) and the
cost table. The audit builds the only statement it will accept itself,

    contract.Holds gamma <export>.dictionary costs <export>.«word».body

and refuses the whole run unless, for every contract:

* the proof module's source file still exists, so a stale build of a deleted
  proof cannot be admitted;
* the theorem is a `theorem` declared in the named module;
* every constant it reaches, through its statement and its proof and through
  every definition they use, rests only on `propext`, `Classical.choice` and
  `Quot.sound`. `sorryAx`, `Lean.ofReduceBool` (what compiled-evaluation proofs use),
  `Lean.trustCompiler` and every other constant declared without a proof are
  refused;
* `gamma` is the export's own registry: `<export>.gamma`, the `standardGamma`
  of the types the program declares, or `int64Gamma` when it declares none
  (`dec.proofs-over-declared-types`). Another export's registry is refused by
  its name, even when it is equal;
* `costs` is a `CostTable`, the contract is a `WordContract`, the export and
  word exist, and the export's declarations are well formed (`Decls.fault?`);
* the theorem's statement is that statement, term for term. Lean's elaborator
  is not asked: any module can teach it to unfold a constant to something else
  (`c._sunfold`). A statement
  with an extra hypothesis, a disjunction, another registry or another
  dictionary is a different proposition and is refused. So is one that names
  another word whose body happens to be the same, as two instances of a generic
  word can have.

A contract may also name a target theorem (`target_theorem`, `target_module`),
which carries the contract to the target semantics. The audit accepts it only
under the default costs, with the same checks on its module, kind, axioms and
statement, which has to be

    TargetHolds contract (exportPrograms <export>.words) "<word>" <export>.types

(with no last argument for an export that declares no types)

(`compiler/Firth/ContractTarget.lean`). The record then names the image that
statement is about: each exported word, the target name `nameMapOf` gives it
and its `body_digest`, which the audit recomputes from the exported program
with `Lowering.bodyDigest` and refuses if it differs from the export's. A gate
compares that list, and the record's `types`, with the image it hands the VM
(`examples/inventory/run_cases.py`). A refused target refuses the whole
contract.

A `WordContract` carries a `witness` that some arguments meet its
precondition, so a precondition no input satisfies cannot be declared, and a
theorem that assumes one is not of the admitted shape.

A record covers the named word and every exported word it calls, directly or
through quotations, closed under calls. Each covered word is recorded with its
body digest and erased type. A body names a declared type but does not say what
its declaration is, so the record holds the program's declarations too, all of
them, with the digest of their encoding in the image. For an instance of a
generic word it says which word, types and usages the instance is of. The registry and the cost table are recorded with
the digest of their definitions and every definition of this repository
they rest on. The contract's arguments, precondition, stacks, bounds and property are printed into
the record. A field taken from another contract, as in `{ old with cost := c }`,
is printed as what it is there, reduced by the kernel. A helper is printed by its
name, so the record also lists the `definitions` the fields rest on
that are neither Lean's, the interpreter's nor an export's: a reader has to know
those to know what is assumed. Lean's printer leaves instances out, so the record
names the constants in them too (`instances`). The record's evidence id is the
SHA-256 of its canonical text.

This audit reads the environment that `lake build` produced from source, and
does not check proofs itself. A build has the Lean kernel check a declaration
unless something in the source tells it not to. That none did is what
`firthAxiomAudit` establishes, by sending the declarations of every module under
`src` to the kernel again (its header says what each kind is held to, and what it
does not hold). `tools/loop/check_zero_admit.py` runs it, and CI runs
both, so a record is evidence only where that check passes too.

Every exported word is then reported as `contract_verified`, naming the
theorems that cover it, or `type_checked` when none does. `--status` audits
every record of a written report again against the current code and counts a
record only when that audit reproduces it exactly: nothing in a report,
coverage included, is taken on trust.
-/

namespace Firth.Compiler.ProofRecords
open Lean Meta

/-- The constants without a proof that a recorded proof may rest on: the three
that Lean's own standard library and every `simp`, `omega` or `decide` proof
use. -/
def allowedAxioms : List Name := [``propext, ``Classical.choice, ``Quot.sound]

structure Contract where
  theoremName : Name
  module : Name
  exportModule : String
  word : String
  contract : Name
  gamma : Name
  costs : Name
  claim : String
  /-- The target theorem and its module, if the contract names one. -/
  target : Option (Name × Name) := none

structure Covered where
  module : String
  source : String
  word : String
  bodyDigest : String
  erasedType : String

/-- A definition a contract names, bound to the digest of its definition and
every definition of this repository it rests on. -/
structure Binding where
  name : Name
  digest : String

/-- The contract as a reader should see it. -/
structure Statement where
  args : String
  pre : String
  input : String
  output : String
  property : String
  steps : String
  cost : String
  /-- What the fields rest on beyond Lean, the interpreter and the exports. -/
  definitions : List Name
  /-- The constants in the instance arguments of the fields, which `pp` leaves out. -/
  instances : List Name

/-- One word of the image a target theorem is about. -/
structure ImageRow where
  word : String
  targetWord : String
  bodyDigest : String

/-- What the audit found of a contract's target theorem. -/
structure TargetRecord where
  statementDigest : String
  axioms : List Name
  entry : String
  image : List ImageRow

structure ProofRecord where
  contract : Contract
  statement : Statement
  statementDigest : String
  axioms : List Name
  gamma : Binding
  costTable : Binding
  types : Firth.Interpreter.Decls
  covers : List Covered
  target : Option TargetRecord := none

private def err (message : String) : Except String α := .error message

private def quote (value : String) : String := (Json.str value).compress

/-- A dotted Lean name from its text. French-quoted components are not
needed here: contracts name theorems, modules and definitions, not Firth
words. -/
private def parseName (text : String) : Except String Name := do
  if text.isEmpty then err "empty name"
  let parts := text.splitOn "."
  if parts.any String.isEmpty then err s!"malformed name: {text}"
  pure (parts.foldl Name.str .anonymous)

def contractFields : List String :=
  ["theorem", "module", "export", "word", "contract", "gamma", "costs", "claim",
   "target_theorem", "target_module"]

def decodeContract (root : Name) (item : Json) : Except String Contract := do
  let obj ← item.getObj?
  for (key, _) in obj.toArray do
    if !contractFields.contains key then err s!"contract: unknown field {key}"
  let theoremName ← parseName (← item.getObjValAs? String "theorem")
  let module ← parseName (← item.getObjValAs? String "module")
  let claim ← item.getObjValAs? String "claim"
  if module.getRoot != root then err s!"{theoremName}: module {module} is not under {root}."
  if claim.isEmpty then err s!"{theoremName}: empty claim"
  -- An absent pair means no target; a present but malformed one is refused,
  -- never read as absent.
  let target ← match (item.getObjVal? "target_theorem").toOption,
      (item.getObjVal? "target_module").toOption with
    | none, none => pure none
    | some name, some targetModule => do
        let name ← name.getStr?.mapError fun _ => s!"{theoremName}: target_theorem is not a string"
        let targetModule ← targetModule.getStr?.mapError fun _ =>
          s!"{theoremName}: target_module is not a string"
        let targetModule ← parseName targetModule
        if targetModule.getRoot != root then
          err s!"{theoremName}: target module {targetModule} is not under {root}."
        pure (some (← parseName name, targetModule))
    | _, _ => err s!"{theoremName}: target_theorem and target_module go together"
  pure { theoremName, module, claim, target,
         exportModule := ← item.getObjValAs? String "export",
         word := ← item.getObjValAs? String "word",
         contract := ← parseName (← item.getObjValAs? String "contract"),
         gamma := ← parseName (← item.getObjValAs? String "gamma"),
         costs := ← parseName (← item.getObjValAs? String "costs") }

def decodeContracts (root : Name) (json : Json) : Except String (List Contract) := do
  (← json.getArr?).toList.mapM (decodeContract root)

/-- Every constant reachable from `root` through types, values and inductive
constructors, and those among them declared without a proof. -/
partial def reach (env : Environment) (root : Name) : Except String (NameSet × NameSet) :=
  go [root] {} {}
where
  go : List Name → NameSet → NameSet → Except String (NameSet × NameSet)
    | [], seen, axioms => .ok (seen, axioms)
    | name :: rest, seen, axioms =>
        if seen.contains name then go rest seen axioms
        else
          let seen := seen.insert name
          match env.find? name with
          | none => .error s!"unknown constant {name}"
          | some info =>
              let axioms := if info matches .axiomInfo _ then axioms.insert name else axioms
              let used := info.type.getUsedConstants.toList ++
                (match info.value? (allowOpaque := true) with
                 | some value => value.getUsedConstants.toList
                 | none => []) ++
                (match info with
                 | .inductInfo value => value.ctors
                 | _ => [])
              go (used ++ rest) seen axioms

/-- The words a kernel program calls, including inside quotations. -/
partial def callees : Firth.Interpreter.Program → List String
  | .empty => []
  | .cons atom rest => atomCallees atom ++ callees rest
where
  atomCallees : Firth.Interpreter.Atom → List String
    | .word name => [name]
    | .quotation body => callees body
    | .push (.quotation body _) => callees body
    | _ => []

private def moduleBase (module : String) : Name :=
  (module.splitOn ".").foldl Name.str `Firth.Exports

/-- The form of `Firth.Exports.all`. -/
abbrev Exports := List (String × String × Firth.Interpreter.Decls ×
  List (String × Firth.Interpreter.Program × String × String))

/-- An export's source, types and words. It is refused when its declarations are
not well formed: the elaborator exports none such, and no image holds them. -/
def findExport (exportModule : String) (all : Exports := Firth.Exports.all) : Except String
    (String × Firth.Interpreter.Decls × List (String × Firth.Interpreter.Program × String × String)) := do
  let some (_, found) := all.find? (·.1 == exportModule) | err s!"no export module {exportModule}"
  if let some fault := found.2.1.fault? then
    err s!"the declarations of {exportModule} are not well formed: {fault}"
  pure found

/-- The registry a contract about a word of this export has to name: the
`standardGamma` of the types the program declares, which is `int64Gamma` when it
declares none. The reference runner executes under no other. One that computed
on unbounded integers could certify a result the runner and the VM refuse as an
overflow (`dec.int64-arithmetic`), and one with other declarations could be
about a field the program does not mean. -/
def registryOf (exportModule : String) (types : Firth.Interpreter.Decls) : Name :=
  if types.isEmpty then ``Firth.Logic.int64Gamma else Name.str (moduleBase exportModule) "gamma"

/-- The named word of an export and every exported word it calls, closed under
calls, in declaration order. -/
def coveredWords (exportModule word : String) (all : Exports := Firth.Exports.all) :
    Except String (List Covered) := do
  let (source, _, words) ← findExport exportModule all
  unless words.any (·.1 == word) do err s!"{exportModule} exports no word {word}"
  let mut pending := [word]
  let mut reached : List String := []
  while !pending.isEmpty do
    match pending with
    | [] => pure ()
    | next :: rest =>
        pending := rest
        if !reached.contains next then
          reached := reached ++ [next]
          if let some (_, program, _, _) := words.find? (·.1 == next) then
            pending := pending ++ (callees program).filter fun callee => words.any (·.1 == callee)
  pure <| words.filterMap fun (name, _, bodyDigest, erasedType) =>
    if reached.contains name then
      some { module := exportModule, source, word := name, bodyDigest, erasedType }
    else none

/-- The digest of a program's declarations as its image encodes them. -/
def typesDigest (types : Firth.Interpreter.Decls) : String :=
  Digest.toHex (Digest.sha256 (Target.canonicalTypes types))

section DeclaredTypes
open Firth.Interpreter

private def body (atoms : List Atom) : Program := atoms.foldr .cons .empty

private def item (first second : String) : Decls :=
  [{ name := "Item", cases := [{ name := "pack", fields := [(first, .int), (second, .int)] }] }]

private def planted (types : Decls) : Exports :=
  let words : List (String × List Atom) :=
    [("price", [.prim (.node (.get 0) "Item" 0)]),
     ("total", [.word "price", .lit (.int 1), .prim (.int .add)]),
     ("later", [.quotation (body [.word "price"]), .drop])]
  [("Planted", "planted.firth", types, words.map fun (name, atoms) => (name, body atoms, name, ""))]

private def coveredNames (word : String) : Option (List String) :=
  ((coveredWords "Planted" word (planted (item "price" "count"))).map (·.map (·.word))).toOption

#guard coveredNames "total" == some ["price", "total"]
#guard coveredNames "later" == some ["price", "later"]

/- Why a record holds the declarations: two that differ only in the order of two
fields give `price` one digest, and `price` reads another field. -/
#guard
  let digest (types : Decls) := (Lowering.bodyDigest ["price"] "price"
    (body [.prim (.node (.get 0) "Item" 0)]) types).toOption.map Digest.toHex
  (digest (item "price" "count")).isSome && digest (item "price" "count") == digest (item "count" "price")
#guard typesDigest (item "price" "count") != typesDigest (item "count" "price")

/- An export whose declarations are not well formed has no record. -/
#guard match coveredWords "Planted" "price" (planted (item "price" "price")) with
  | .error message => message.contains "the declarations of Planted are not well formed"
  | .ok _ => false

end DeclaredTypes

/-- Whether `name` comes from Lean's own toolchain (`Init`, `Std`, `Lean`,
`Lake`), which `lean-toolchain` pins, rather than from this repository. -/
def fromToolchain (env : Environment) (name : Name) : Bool :=
  match env.getModuleIdxFor? name with
  | some index => match env.header.moduleNames[index.toNat]? with
      | some module => [`Init, `Std, `Lean, `Lake].contains module.getRoot
      | none => false
  | none => false

/-- The declarations of `roots` and of every declaration of this repository
they rest on, whatever its namespace, as one line each in name order: its
type, its value when it has one, and an inductive type's constructors. The
walk follows types, values and constructors, as `reach` does, so a changed
inductive such as `Trace` changes the text as a changed definition does.
Declarations from Lean's toolchain (`Nat`, `List`, …) are not followed: they
are pinned by `lean-toolchain` and are not the language's semantics. `none`
when a name is unknown. -/
partial def firthDefinitionsOf (env : Environment) (roots : List Name) : Option String := do
  let lines ← go roots {} [] roots
  pure <| "\n".intercalate ((lines.mergeSort (fun a b => a.1.toString ≤ b.1.toString)).map
      fun (name, text) => s!"{name} {text}")
where
  go : List Name → NameSet → List (Name × String) → List Name →
      Option (List (Name × String))
    | [], _, lines, _ => some lines
    | name :: rest, seen, lines, roots =>
        if seen.contains name || (!roots.contains name && fromToolchain env name) then
          go rest seen lines roots
        else do
          let info ← env.find? name
          let seen := seen.insert name
          let value := info.value? (allowOpaque := true)
          let ctors := match info with
            | .inductInfo induct => induct.ctors
            | _ => []
          let text := s!": {info.type}" ++
            (value.map (s!" := {·}")).getD "" ++
            (if ctors.isEmpty then "" else s!" with {ctors}")
          let used := info.type.getUsedConstants.toList ++
            ((value.map (·.getUsedConstants.toList)).getD []) ++ ctors
          go (used ++ rest) seen (lines ++ [(name, text)]) roots

/-- `firthDefinitionsOf` for one root. -/
def firthDefinitions (env : Environment) (root : Name) : Option String :=
  firthDefinitionsOf env [root]

/-- The digest of a definition and every definition of this repository it
rests on, or `none` when there is no such definition. A change to it, or to
anything of this repository it uses, changes the digest. -/
def definitionDigest (env : Environment) (name : Name) : Option String := do
  let _ ← (← env.find? name).value? (allowOpaque := true)
  (firthDefinitions env name).map Digest.hexOfString

/-- The digest of a statement: its text, and the declarations of every
constant it names with every declaration of this repository they rest on
(`firthDefinitionsOf`). The text alone names `triangle` but not what
`triangle` is, so a changed helper definition or inductive type in a
contract's precondition or output would otherwise leave the digest as it was. -/
def statementDigest (env : Environment) (statement : Expr) : Option String :=
  (firthDefinitionsOf env statement.getUsedConstants.toList).map fun definitions =>
    Digest.hexOfString (toString statement ++ "\n" ++ definitions)

/-- Runs `x` against `env`, under a heartbeat limit. -/
def runMeta (env : Environment) (x : MetaM α) : IO (Except String α) := do
  -- Lean prints what it takes for a proof as `⋯`, and decides that with
  -- `c._sunfold` too (`kernelSame`), so it must print those as well.
  let options : Options := Options.setBool {} `pp.fieldNotation false |>.setBool `pp.proofs true
  let context : Core.Context :=
    { fileName := "<proof records>", fileMap := default, maxHeartbeats := 2000000, options }
  try
    pure (Except.ok (← (x.run' {} {}).toIO' context { env }))
  catch error => pure (Except.error (toString error))

/-- Whether the kernel takes `a` and `b` to be the same. The elaborator's answer
(`Meta.isDefEq`, `whnf`) is not evidence: it unfolds a constant `c` through
`c._sunfold`, which any module can declare to say something else. So whatever
decides what is recorded asks the kernel, or compares terms as they are written. -/
private def kernelSame (a b : Expr) : MetaM Bool := do
  ofExceptKernelException (Kernel.isDefEq (← getEnv) (← getLCtx) a b)

private def constOfType (name : Name) (type : Name) (what : String) : MetaM Expr := do
  let some info := (← getEnv).find? name | throwError "{what} {name}: no such definition"
  unless ← kernelSame info.type (mkConst type) do
    throwError "{what} {name}: not a {type}"
  pure (mkConst name)

private def pp (e : Expr) : MetaM String := do
  pure (toString (← ppExpr (← instantiateMVars e)))

/-- `e` with every field it takes from a `WordContract` replaced by what that
contract gives it, as the kernel reduces it, so that no assumption is printed as
`pre (family 1)`. A
contract that does not reduce to its fields is refused. -/
private def exposeFields (e : Expr) : MetaM Expr :=
  Meta.transform e (pre := fun e => do
    let some (struct, index, rest) := (match e with
      | .proj ``Firth.Logic.WordContract index struct => some (struct, index, #[])
      | _ => match e.getAppFn with
        | .const (.str ``Firth.Logic.WordContract field) _ =>
            (fieldNames.idxOf? field).bind fun index =>
              e.getAppArgs[0]?.map fun struct => (struct, index, e.getAppArgs.extract 1 e.getAppNumArgs)
        | _ => none) | return .continue
    let value ← ofExceptKernelException (Kernel.whnf (← getEnv) (← getLCtx) struct)
    unless value.isAppOfArity ``Firth.Logic.WordContract.mk fieldNames.length do
      throwError "{struct} does not reduce to the fields of a contract, so they cannot be shown: write them out"
    return .visit ((value.getArg! index).beta rest))
where
  fieldNames : List String :=
    ["Args", "pre", "input", "output", "steps", "cost", "witness", "property", "property_holds"]

/-- The definitions that `roots` rest on and that come from a module other than
Lean's, the interpreter's (`Firth.*`) and the exports. Proofs are not followed, and
a constant Lean derives from a definition (a `match` in `f` is `f.match_1`) is
left out only when that definition is itself named, since a writer can choose such a
name too. -/
partial def ownDefinitions (env : Environment) (roots : List Name) : List Name :=
  let found := go roots {} []
  let derived (name : Name) := found.contains name.getPrefix &&
    (name.isInternalDetail || name.getString! ∈ ["casesOn", "recOn", "brecOn", "below"])
  let named := (found.filter (!derived ·)).map fun name => (privateToUserName? name).getD name
  named.mergeSort (fun a b => a.toString ≤ b.toString)
where
  shared (name : Name) : Bool :=
    match (env.getModuleIdxFor? name).bind fun index => env.header.moduleNames[index.toNat]? with
    | some module => [`Init, `Std, `Lean, `Lake, `Firth, `exports].contains module.getRoot
    | none => false
  go : List Name → NameSet → List Name → List Name
    | [], _, found => found
    | name :: rest, seen, found =>
        if seen.contains name || shared name then go rest seen found
        else
          let seen := seen.insert name
          match env.find? name with
          | none | some (.thmInfo _) => go rest seen found
          | some info =>
              let used := info.type.getUsedConstants.toList ++
                ((info.value? (allowOpaque := true)).map (·.getUsedConstants.toList)).getD [] ++
                match info with
                | .inductInfo induct => induct.ctors
                | _ => []
              let found := if info matches .ctorInfo _ | .recInfo _ then found else name :: found
              go (used ++ rest) seen found

/-- The constants inside the instance arguments of `roots`, sorted. Lean's printer
leaves those arguments out, so `a ≤ b` prints alike under any order: this names
`Int.instLEInt` for the usual one, and `LE.mk` for one written in place. -/
partial def instancesIn (env : Environment) (roots : List Expr) : List Name :=
  ((roots.foldl walk {}).toList.map fun name => (privateToUserName? name).getD name).mergeSort
    (fun a b => a.toString ≤ b.toString)
where
  walk (found : NameSet) (e : Expr) : NameSet :=
    match e with
    | .app .. =>
        let args := e.getAppArgs
        let binders := match e.getAppFn with
          | .const name _ => ((env.find? name).map (binderInfos ·.type)).getD []
          | _ => []
        let found := (args.toList.zip binders).foldl (init := found) fun found (arg, info) =>
          if info.isInstImplicit then arg.getUsedConstants.foldl (·.insert ·) found else found
        args.foldl walk (walk found e.getAppFn)
    | .lam _ type body _ | .forallE _ type body _ => walk (walk found type) body
    | .letE _ type value body _ => walk (walk (walk found type) value) body
    | .mdata _ body | .proj _ _ body => walk found body
    | _ => found
  binderInfos : Expr → List BinderInfo
    | .forallE _ _ body info => info :: binderInfos body
    | _ => []

/-- The statement the audit admits for `contract`, about an export with these
`types`, checked against the theorem's own type, and the contract's fields as
printed. -/
def statementOf (contract : Contract) (types : Firth.Interpreter.Decls) (theoremType : Expr) :
    MetaM (Expr × Statement) := do
  let registry := registryOf contract.exportModule types
  unless contract.gamma == registry do
    throwError "{contract.gamma} is not the registry of {contract.exportModule} ({registry})"
  let gamma ← constOfType contract.gamma ``Firth.Interpreter.Gamma "registry"
  let costs ← constOfType contract.costs ``Firth.Interpreter.CostTable "cost table"
  let wordContract ← constOfType contract.contract ``Firth.Logic.WordContract "contract"
  let base := moduleBase contract.exportModule
  let dictionary ← constOfType (Name.str base "dictionary") ``Firth.Interpreter.Dictionary
    "dictionary"
  let body ← constOfType (Name.str (Name.str base contract.word) "body")
    ``Firth.Interpreter.Program "body"
  let expected := mkAppN (mkConst ``Firth.Logic.WordContract.Holds)
    #[wordContract, gamma, dictionary, costs, body]
  unless theoremType == expected do
    throwError "its statement is not {← ppExpr expected}"
  let field (name : String) : MetaM Expr :=
    exposeFields (mkApp (mkConst (.str ``Firth.Logic.WordContract name)) wordContract)
  let fields ← ["Args", "pre", "input", "output", "property", "steps", "cost"].mapM field
  let printed ← fields.mapM pp
  let [args, pre, input, output, property, steps, cost] := printed
    | throwError "contract {contract.contract}: unexpected fields"
  -- Lean also cuts a deep term short, so a reader would not see all of it.
  if printed.any (·.contains '⋯') then
    throwError "contract {contract.contract}: a field is too deep to print whole, so name a part of it"
  let definitions := ownDefinitions (← getEnv) (fields.flatMap (·.getUsedConstants.toList))
  let statement : Statement := { args, pre, input, output, property, steps, cost, definitions,
                                 instances := instancesIn (← getEnv) fields }
  pure (expected, statement)

/-- The statement the audit admits for a contract's target theorem, checked
against that theorem's own type. The contract's registry has been checked. -/
def targetStatementOf (contract : Contract) (types : Firth.Interpreter.Decls) (theoremType : Expr) :
    MetaM Expr := do
  unless contract.costs == ``Firth.Interpreter.defaultCosts do
    throwError "a target theorem needs the contract under defaultCosts"
  let base := moduleBase contract.exportModule
  let expected := mkAppN (mkConst ``Firth.Compiler.ContractTarget.TargetHolds)
    #[mkConst contract.contract,
      mkApp (mkConst ``Firth.Compiler.ContractTarget.exportPrograms) (mkConst (Name.str base "words")),
      toExpr contract.word,
      if types.isEmpty then mkApp (mkConst ``List.nil [0]) (mkConst ``Firth.Interpreter.TypeDecl)
      else mkConst (Name.str base "types")]
  unless theoremType == expected do
    throwError "its target statement is not {← ppExpr expected}"
  pure expected

/-- The image a target theorem is about: every word of the export, the target
name `nameMapOf` gives it, and the `body_digest` of its lowered body, which must
be the one the export records. -/
def targetImage (exportModule word : String) : Except String (String × List ImageRow) := do
  let (_, types, words) ← findExport exportModule
  let names := words.map (·.1)
  let mapping ← match Firth.Compiler.Lowering.nameMapOf names with
    | .ok mapping => pure mapping
    | .error e => err s!"{exportModule}: no name map: {e.message}"
  let rows ← words.mapM fun (name, program, digest, _) => do
    let some (_, targetWord) := mapping.find? (·.1 == name)
      | err s!"{exportModule}: {name} is not mapped"
    let lowered ← match Firth.Compiler.Lowering.bodyDigest names name program types with
      | .ok lowered => pure (Digest.toHex lowered)
      | .error e => err s!"{exportModule}: {name} does not lower: {e.message}"
    if lowered != digest then
      err s!"{exportModule}: {name} lowers to body digest {lowered}, not the exported {digest}"
    pure { word := name, targetWord, bodyDigest := digest : ImageRow }
  let some entry := rows.find? (·.word == word) | err s!"{exportModule} exports no word {word}"
  pure (entry.targetWord, rows)

/-- The source file of a proof or fixture module, relative to the repository
root. -/
def sourceOf (module : Name) : System.FilePath :=
  ⟨"src/" ++ "/".intercalate (module.components.map toString) ++ ".lean"⟩

/-- The checks every recorded theorem must pass before its statement is
compared: its module's source exists, it is a theorem declared in that module,
and nothing it rests on is refused (`allowedAxioms`). Its type and the
constants without a proof it rests on, or why it is refused. -/
def theoremChecks (env : Environment) (theoremName module : Name) :
    IO (Except String (Expr × List Name)) := do
  unless ← (sourceOf module).pathExists do
    return .error s!"the source of {module} ({sourceOf module}) is gone, so its build may be stale"
  let some info := env.find? theoremName | return .error "no such declaration"
  unless info matches .thmInfo _ do return .error "not a theorem"
  match env.getModuleIdxFor? theoremName with
  | some index =>
      if env.header.moduleNames[index.toNat]? != some module then
        return .error s!"not declared in {module}"
  | none => return .error "not declared in an imported module"
  let axioms ← match reach env theoremName with
    | .ok (_, axioms) => pure (axioms.toList.mergeSort (fun a b => a.toString ≤ b.toString))
    | .error message => return .error message
  let refused := axioms.filter (!allowedAxioms.contains ·)
  unless refused.isEmpty do return .error s!"rests on refused axioms {refused}"
  pure (.ok (info.type, axioms))

/-- Audits a contract's target theorem. A refusal names the target theorem. -/
def auditTarget (env : Environment) (contract : Contract) (types : Firth.Interpreter.Decls)
    (theoremName module : Name) :
    IO (Except String TargetRecord) := do
  let fail (message : String) : IO (Except String TargetRecord) :=
    pure (.error s!"{theoremName}: {message}")
  let (type, axioms) ← match ← theoremChecks env theoremName module with
    | .ok result => pure result
    | .error message => return ← fail message
  let expected ← match ← runMeta env (targetStatementOf contract types type) with
    | .ok expected => pure expected
    | .error message => return ← fail message
  let some statementDigest := statementDigest env expected
    | fail "its target statement names an unknown constant"
  match targetImage contract.exportModule contract.word with
  | .ok (entry, image) => pure (.ok { statementDigest, axioms, entry, image })
  | .error message => fail message

def audit (env : Environment) (contract : Contract) : IO (Except String ProofRecord) := do
  let fail (message : String) : IO (Except String ProofRecord) :=
    pure (.error s!"{contract.theoremName}: {message}")
  let (type, axioms) ← match ← theoremChecks env contract.theoremName contract.module with
    | .ok result => pure result
    | .error message => return ← fail message
  let (_, types, _) ← match findExport contract.exportModule with
    | .ok found => pure found
    | .error message => return ← fail message
  let covers ← match coveredWords contract.exportModule contract.word with
    | .ok covers => pure covers
    | .error message => return ← fail message
  let (expected, statement) ← match ← runMeta env (statementOf contract types type) with
    | .ok result => pure result
    | .error message => return ← fail message
  let bind (name : Name) : Except String Binding := match definitionDigest env name with
    | some digest => .ok { name, digest }
    | none => .error s!"{name} has no definition to bind"
  let some statementDigest := statementDigest env expected
    | fail "its statement names an unknown constant"
  let target ← match contract.target with
    | none => pure none
    | some (theoremName, module) => match ← auditTarget env contract types theoremName module with
        | .ok target => pure (some target)
        | .error message => return .error message
  match bind contract.gamma, bind contract.costs with
  | .ok gamma, .ok costTable =>
      pure (.ok { contract, statement, axioms, gamma, costTable, types, covers, statementDigest, target })
  | .error message, _ => fail message
  | _, .error message => fail message

private def coveredJson (covered : Covered) : String :=
  s!"\{\"module\": {quote covered.module}, \"source\": {quote covered.source}, \"word\": {quote covered.word}, \"body_digest\": {quote covered.bodyDigest}, \"erased_type\": {quote covered.erasedType}}"

private def imageRowJson (row : ImageRow) : String :=
  s!"\{\"word\": {quote row.word}, \"target_word\": {quote row.targetWord}, \"body_digest\": {quote row.bodyDigest}}"

/-- The record's target fields, empty when the contract names no target. -/
private def targetJson (contract : Contract) : Option TargetRecord → String
  | some target =>
      match contract.target with
      | some (theoremName, module) =>
          let image := ",\n        ".intercalate (target.image.map imageRowJson)
          let axioms := ", ".intercalate (target.axioms.map (quote ·.toString))
          s!",
    \"target_theorem\": {quote theoremName.toString},
    \"target_module\": {quote module.toString},
    \"target\": \{
      \"statement_digest\": {quote target.statementDigest},
      \"axioms\": [{axioms}],
      \"entry\": {quote target.entry},
      \"image\": [
        {image}]}"
      | none => ""
  | none => ""

private def bindingJson (binding : Binding) : String :=
  s!"\{\"name\": {quote binding.name.toString}, \"digest\": {quote binding.digest}}"

/-- For an instance of a generic word, which word, types and usages it is of, so
that nobody takes the record for one about every instance. -/
private def instanceJson (word : String) : String :=
  match Firth.Elaborator.readInstanceName word with
  | none => ""
  | some (word, types, usages) =>
      open Firth.Elaborator in
      let strings (items : List String) := (Json.arr (items.map Json.str).toArray).compress
      s!",
    \"instance_of\": \{\"word\": {quote word}, \"types\": {strings (types.filterMap StackEffect.canonicalType)}, \"usages\": {strings (usages.filterMap StackEffect.canonicalUsage)}}"

/-- The canonical text of a record, without its evidence id. -/
private def recordBody (record : ProofRecord) : String :=
  let c := record.contract
  let s := record.statement
  let covers := ",\n      ".intercalate (record.covers.map coveredJson)
  let axioms := ", ".intercalate (record.axioms.map (quote ·.toString))
  s!"\"theorem\": {quote c.theoremName.toString},
    \"module\": {quote c.module.toString},
    \"export\": {quote c.exportModule},
    \"word\": {quote c.word}{instanceJson c.word},
    \"contract\": {quote c.contract.toString},
    \"gamma\": {quote c.gamma.toString},
    \"costs\": {quote c.costs.toString},
    \"claim\": {quote c.claim},
    \"statement\": \{
      \"args\": {quote s.args},
      \"pre\": {quote s.pre},
      \"input\": {quote s.input},
      \"output\": {quote s.output},
      \"property\": {quote s.property},
      \"steps\": {quote s.steps},
      \"cost\": {quote s.cost},
      \"definitions\": [{", ".intercalate (s.definitions.map (quote ·.toString))}],
      \"instances\": [{", ".intercalate (s.instances.map (quote ·.toString))}]},
    \"statement_digest\": {quote record.statementDigest},
    \"axioms\": [{axioms}],
    \"lean\": {quote Lean.versionString},
    \"gamma_binding\": {bindingJson record.gamma},
    \"cost_binding\": {bindingJson record.costTable},
    \"types\": {(Firth.Agent.typesJson record.types).compress},
    \"types_digest\": {quote (typesDigest record.types)},
    \"covers\": [
      {covers}]{targetJson c record.target}"

def recordJson (record : ProofRecord) : String :=
  let body := recordBody record
  s!"  \{\n    \"evidence\": {quote (Digest.hexOfString body)},\n    {body}}"

/-- The status of every exported word, in export order, from records already
known to hold of the current code. -/
def statusJson (records : List ProofRecord) : String :=
  let rows := Firth.Exports.all.flatMap fun (module, source, _, words) =>
    words.map fun (word, _, digest, erasedType) =>
      let theorems := records.filter (·.covers.any fun c => c.module == module && c.word == word)
      let status := if theorems.isEmpty then "type_checked" else "contract_verified"
      let names := ", ".intercalate (theorems.map (quote ·.contract.theoremName.toString))
      s!"  \{\"module\": {quote module}, \"source\": {quote source}, \"word\": {quote word}, \"body_digest\": {quote digest}, \"erased_type\": {quote erasedType}, \"status\": {quote status}, \"theorems\": [{names}]}"
  ",\n".intercalate rows

def reportJson (records : List ProofRecord) : String :=
  s!"\{\"records\": [\n{",\n".intercalate (records.map recordJson)}],\n\"words\": [\n{statusJson records}]}\n"

/-- The proof and target modules the contracts name whose source files exist. -/
private def presentModules (contracts : List Contract) : IO (List Name) :=
  (contracts.flatMap fun contract => contract.module :: (contract.target.map (·.2)).toList).filterM
    fun module => (sourceOf module).pathExists

private def importFor (modules : List Name) : IO Environment := do
  initSearchPath (← findSysroot)
  importModules (modules.eraseDups.map ({ module := · })).toArray {}

/-- `firthProofRecords --status REPORT`: the status of every exported word
from a report written earlier. Each record's contract is audited again against
the current code, and the record counts only when that audit reproduces it
exactly, evidence id included. Coverage, digests and statement are never read
from the report. Prints `{"words": [...]}` in the form of the report's own
`words`. -/
def status (root : Name) (path : String) : IO UInt32 := do
  let parsed := Json.parse (← IO.FS.readFile path) >>= fun json => do
    let records ← json.getObjValAs? (Array Json) "records"
    records.toList.mapM fun record => do
      let fields := contractFields.filterMap fun key =>
        (record.getObjVal? key).toOption.map (key, ·)
      pure (← decodeContract root (Json.mkObj fields), record.compress)
  let recorded ← match parsed with
    | .ok recorded => pure recorded
    | .error message => IO.eprintln s!"{path}: {message}"; return 1
  let env ← importFor (← presentModules (recorded.map (·.1)))
  let mut current : List ProofRecord := []
  for (contract, text) in recorded do
    if let .ok record ← audit env contract then
      if (Json.parse (recordJson record)).toOption.map (·.compress) == some text then
        current := current ++ [record]
  IO.print s!"\{\"words\": [\n{statusJson current}]}\n"
  pure 0

/-- `firthProofRecords CONTRACTS`: audits every contract and prints the
report, or prints every refusal and exits 1. Run under `lake env` from the
repository root so the built proof modules are on the search path. `--fixtures`
audits the fixtures under `prooftests.` instead of the proofs under `proofs.`;
it changes which modules may be named, not what the audit accepts. -/
def main (args : List String) : IO UInt32 := do
  match args with
  | ["--status", path] => return ← status `proofs path
  | ["--fixtures", "--status", path] => return ← status `prooftests path
  | _ => pure ()
  let (root, path) ← match args with
    | [path] => pure (`proofs, path)
    | ["--fixtures", path] => pure (`prooftests, path)
    | _ => IO.eprintln "usage: firthProofRecords [--fixtures] [--status] FILE"; return 2
  let contracts ← match Json.parse (← IO.FS.readFile path) >>= decodeContracts root with
    | .ok contracts => pure contracts
    | .error message => IO.eprintln s!"{path}: {message}"; return 1
  let env ← importFor (← presentModules contracts)
  let mut records : List ProofRecord := []
  let mut failures : List String := []
  for contract in contracts do
    match ← audit env contract with
    | .ok record => records := records ++ [record]
    | .error message => failures := failures ++ [message]
  unless failures.isEmpty do
    for failure in failures do IO.eprintln s!"refused: {failure}"
    return 1
  IO.print (reportJson records)
  pure 0

end Firth.Compiler.ProofRecords
