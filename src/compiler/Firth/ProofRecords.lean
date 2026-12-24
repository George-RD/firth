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

* the proof module can be imported beside the interpreter, the program logic and
  every export (`trustedModules`), and each name the audit builds the statement
  from is declared where it belongs (`declaredIn`). So a module cannot declare an
  export's body, or `WordContract.Holds`, itself;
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
those to know what is assumed. Lean's printer is for reading and leaves parts of a
term out, so each field is recorded a second time in `complete`, by `completeText`,
which leaves out nothing that has a meaning. The record's evidence id is the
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
  /-- Every field again, in the same order, as `completeText` writes it. -/
  complete : List (String × String)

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

/-- An environment, and what each module stores under each name. Lean's own answer
to where a name is from (`Environment.getModuleIdxFor?`) is not used: it also knows
names that the compiler made and that are no constants, such as `f._boxed`, and gives
the first module with the name. A proof module's own `def Std.f._boxed` would pass
for Std's. -/
structure Loaded where
  env : Environment
  /-- More than one only for a theorem that Lean lets modules share. `env` has one of
  them, and their proofs can differ. -/
  stored : Std.HashMap Name (List (Name × ConstantInfo))

def Loaded.of (env : Environment) : Loaded where
  env
  stored := Id.run do
    let mut stored := {}
    for (module, data) in env.header.moduleNames.zip env.header.moduleData do
      for (name, info) in data.constNames.zip data.constants do
        stored := stored.alter name fun others => some ((module, info) :: others.getD [])
    return stored

/-- Every constant reachable from `roots` through types, values and inductive
constructors, and those among them declared without a proof. Where modules share a
theorem, every proof of it is followed: in the one environment two shared theorems can
rest on each other, and neither show what its proof in its own module rests on. -/
partial def reach (loaded : Loaded) (roots : List Name) : Except String (NameSet × NameSet) :=
  go roots {} {}
where
  go : List Name → NameSet → NameSet → Except String (NameSet × NameSet)
    | [], seen, axioms => .ok (seen, axioms)
    | name :: rest, seen, axioms =>
        if seen.contains name then go rest seen axioms
        else
          let seen := seen.insert name
          match loaded.stored[name]? with
          | none => .error s!"unknown constant {name}"
          | some versions =>
              let axioms := if versions.any (·.2 matches .axiomInfo _) then axioms.insert name else axioms
              let used := versions.flatMap fun (_, info) =>
                info.type.getUsedConstants.toList ++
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

/-- The Lean module that declares what `moduleBase` names. -/
private def exportFile (module : String) : Name :=
  (module.splitOn ".").foldl Name.str `exports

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

/-- Whether every module that stores `name`, and there is one, has one of these roots. -/
def Loaded.isUnder (loaded : Loaded) (roots : List Name) (name : Name) : Bool :=
  match loaded.stored[name]? with
  | some versions => versions.all (roots.contains ·.1.getRoot)
  | none => false

/-- Refuses `name` unless `module` declares it, and it alone. A name does not say what
it stands for: any module can declare one that is not in its own imports. -/
def Loaded.declaredIn (loaded : Loaded) (name module : Name) : Except String Unit :=
  match loaded.stored[name]? with
  | some [(found, _)] => unless found == module do err s!"{name} is declared in {found}, not in {module}"
  | some versions => err s!"{name} is declared in {", ".intercalate (versions.map (toString ·.1))}, not in {module} alone"
  | none => err s!"no imported module declares {name}"

run_cmd do
  let loaded := Loaded.of (← getEnv)
  let answer (name module : Name) : String := match loaded.declaredIn name module with
    | .ok _ => "ok"
    | .error message => message
  let holds := ``Firth.Logic.WordContract.Holds
  unless answer holds `Firth.ProgramLogic == "ok" &&
      answer holds `proofs.Own == s!"{holds} is declared in Firth.ProgramLogic, not in proofs.Own" &&
      answer `Firth.Nothing `Firth.ProgramLogic == "no imported module declares Firth.Nothing" do
    throwError "declaredIn does not tell where a name comes from"
  -- The name of compiled code that Lean says a module has, and no constant.
  let boxed := `Std.DTreeMap.instRepr._boxed
  unless (loaded.env.getModuleIdxFor? boxed).isSome &&
      answer boxed `Std == s!"no imported module declares {boxed}" do
    throwError "{boxed} is no longer a name that only the compiler has, so choose another"

/-- Whether `name` comes from Lean's own toolchain (`Init`, `Std`, `Lean`,
`Lake`), which `lean-toolchain` pins, rather than from this repository. -/
def Loaded.fromToolchain (loaded : Loaded) : Name → Bool :=
  loaded.isUnder [`Init, `Std, `Lean, `Lake]

/-- The declarations of `roots` and of every declaration of this repository
they rest on, whatever its namespace, as one line each in name order: its
type, its value when it has one, and an inductive type's constructors. The
walk follows types, values and constructors, as `reach` does, so a changed
inductive such as `Trace` changes the text as a changed definition does.
Declarations from Lean's toolchain (`Nat`, `List`, …) are not followed: they
are pinned by `lean-toolchain` and are not the language's semantics. `none`
when a name is unknown. -/
partial def firthDefinitionsOf (loaded : Loaded) (roots : List Name) : Option String := do
  let lines ← go roots {} [] roots
  pure <| "\n".intercalate ((lines.mergeSort (fun a b => a.1.toString ≤ b.1.toString)).map
      fun (name, text) => s!"{name} {text}")
where
  go : List Name → NameSet → List (Name × String) → List Name →
      Option (List (Name × String))
    | [], _, lines, _ => some lines
    | name :: rest, seen, lines, roots =>
        if seen.contains name || (!roots.contains name && loaded.fromToolchain name) then
          go rest seen lines roots
        else do
          let info ← loaded.env.find? name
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
def firthDefinitions (loaded : Loaded) (root : Name) : Option String :=
  firthDefinitionsOf loaded [root]

/-- The digest of a definition and every definition of this repository it
rests on, or `none` when there is no such definition. A change to it, or to
anything of this repository it uses, changes the digest. -/
def definitionDigest (loaded : Loaded) (name : Name) : Option String := do
  let _ ← (← loaded.env.find? name).value? (allowOpaque := true)
  (firthDefinitions loaded name).map Digest.hexOfString

/-- The digest of a statement: its text, and the declarations of every
constant it names with every declaration of this repository they rest on
(`firthDefinitionsOf`). The text alone names `triangle` but not what
`triangle` is, so a changed helper definition or inductive type in a
contract's precondition or output would otherwise leave the digest as it was. -/
def statementDigest (loaded : Loaded) (statement : Expr) : Option String :=
  (firthDefinitionsOf loaded statement.getUsedConstants.toList).map fun definitions =>
    Digest.hexOfString (toString statement ++ "\n" ++ definitions)

/-- Runs `x` against `env`, under a heartbeat limit. -/
def runMeta (env : Environment) (x : MetaM α) : IO (Except String α) := do
  -- What Lean prints is only for reading (`completeText` is what binds). These make
  -- it show more: proofs, which it prints as `⋯` and tells apart with `c._sunfold` too
  -- (`kernelSame`), and the types of bound variables, as `x = 0` in `∃ _ : x = 0, True`.
  let options : Options := [`pp.proofs, `pp.funBinderTypes, `pp.letVarTypes].foldl
    (·.setBool · true) (Options.setBool {} `pp.fieldNotation false)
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

/-- A constant the audit names itself, refused unless `module` declares it. -/
private def constIn (loaded : Loaded) (module name : Name) : MetaM Expr := do
  if let .error message := loaded.declaredIn name module then throwError message
  pure (mkConst name)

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

/-- Every definition that `roots` rest on and that comes from a module other than
Lean's, the interpreter's (`Firth.*`) and the exports, also one that Lean made (a
`match` in `f` is `f.match_1`). Proofs are not followed, and a constructor or recursor
is not listed beside its type. -/
partial def ownDefinitions (loaded : Loaded) (roots : List Name) : List Name :=
  ((go roots {} []).map fun name => (privateToUserName? name).getD name).mergeSort
    (fun a b => a.toString ≤ b.toString)
where
  go : List Name → NameSet → List Name → List Name
    | [], _, found => found
    | name :: rest, seen, found =>
        if seen.contains name ||
            loaded.isUnder [`Init, `Std, `Lean, `Lake, `Firth, `exports] name then go rest seen found
        else
          let seen := seen.insert name
          match loaded.env.find? name with
          | none | some (.thmInfo _) => go rest seen found
          | some info =>
              let used := info.type.getUsedConstants.toList ++
                ((info.value? (allowOpaque := true)).map (·.getUsedConstants.toList)).getD [] ++
                match info with
                | .inductInfo induct => induct.ctors
                | _ => []
              let found := if info matches .ctorInfo _ | .recInfo _ then found else name :: found
              go (used ++ rest) seen found

/-- `text` in quotes and in ASCII alone, so that no character looks like another or
is not seen. -/
private def quoteAscii (text : String) : String :=
  String.join ((quote text).toList.map fun c =>
    if c.toNat < 127 then c.toString else s!"\\u\{{String.ofList (Nat.toDigits 16 c.toNat)}}")

/-- A name as `completeText` writes it: its parts with dots between them. A part that is
a number is written as that; one that is text and holds anything but ASCII letters,
digits, `_` and `'`, or starts with a digit, stands between `«` and `»` (`quoteAscii`),
and so does a word of that text. A name that starts with a number starts with
`[anonymous]`. So a name starts with a letter, `_`, `'`, `«` or `[`. -/
def completeName : Name → String
  | .anonymous => "[anonymous]"
  | .str .anonymous part =>
      if ["fun", "forall", "let", "Sort", "proj"].contains part then quoted part else piece part
  | .str parent part => s!"{completeName parent}.{piece part}"
  | .num parent part => s!"{completeName parent}.{part}"
where
  quoted (part : String) : String := s!"«{quoteAscii part}»"
  piece (part : String) : String :=
    let plain (c : Char) := c.isAlphanum || c == '_' || c == '\''
    if part.all plain && !part.isEmpty && !part.front.isDigit then part else quoted part

private def completeLevel : Level → Except String String
  | .zero => pure "0"
  | .succ level => do pure s!"({← completeLevel level}+1)"
  | .max a b => do pure s!"(max {← completeLevel a} {← completeLevel b})"
  | .imax a b => do pure s!"(imax {← completeLevel a} {← completeLevel b})"
  | .param name => pure (completeName name)
  | .mvar _ => err "a universe metavariable"

/-- `e` written whole. There is a case for each constructor of `Expr` and no option,
no notation, no environment and no limit, so nothing a module declares can change
the text, and two terms with one text differ only in the names of bound variables,
in whether a `let` is written `have`, and in annotations (`mdata`), none of which has
a meaning to the kernel. Every argument is there, implicit or not, and so is every
type of a bound variable. The variable bound under `n` others is `#n`.

A reader can take the text apart in one way only, because where a term starts, its
first characters say which form it has:

* `#`: a bound variable;
* a digit: a number;
* `"`: a string;
* `(`: a term in parentheses;
* `fun `, `forall `, `let `, `Sort `, `proj(`: that form. No constant is written with
  one of these words;
* anything else (`completeName`): a constant, with its universe levels in `.{` and `}`.

An application is its function and its arguments with a space before each, and each is one of
these. An argument that is an application, `fun`, `forall`, `let` or `Sort`, and a function that is
one of the last four, is in parentheses. So an application goes on as long as a
space and the start of a term follow. After a term comes the end or one of `)`, `}`,
`]`, `,`, `;` and ` :=`, and with none of them can a term start or a constant go on: a
`,` or `}` of levels is inside their `.{`. The body of `fun`, `forall` and `let` goes on
to that sign, and each `let` takes one `;`. A level starts with a digit, a name or
`(`, and after `(`, `max ` and `imax ` have a space where a level has `+`. -/
def completeText (e : Expr) : Except String String := go 0 false false e
where
  parens (needed : Bool) (text : String) : String := if needed then s!"({text})" else text
  binder (depth : Nat) (info : BinderInfo) (type : String) : String :=
    let (left, right) := match info with
      | .default => ("(", ")")
      | .implicit => ("{", "}")
      | .strictImplicit => ("{{", "}}")
      | .instImplicit => ("[", "]")
    s!"{left}#{depth} : {type}{right}"
  /-- `depth` variables are bound here. An application needs parentheses as an
  argument, and what extends as far as it can also needs them as a function. -/
  go (depth : Nat) (function argument : Bool) : Expr → Except String String
    | .bvar index =>
        if index < depth then pure s!"#{depth - 1 - index}" else err "a loose bound variable"
    | .fvar _ => err "a free variable"
    | .mvar _ => err "a metavariable"
    | .sort level => do pure (parens (function || argument) s!"Sort {← completeLevel level}")
    | .const name levels => do
        let levels ← levels.mapM completeLevel
        pure (completeName name ++
          if levels.isEmpty then "" else s!".\{{", ".intercalate levels}}")
    | .app f a => do
        pure (parens argument s!"{← go depth true false f} {← go depth false true a}")
    | .lam _ type body info => do
        let bound := binder depth info (← go depth false false type)
        pure (parens (function || argument) s!"fun {bound} => {← go (depth + 1) false false body}")
    | .forallE _ type body info => do
        let bound := binder depth info (← go depth false false type)
        pure (parens (function || argument) s!"forall {bound}, {← go (depth + 1) false false body}")
    | .letE _ type value body _ => do
        pure (parens (function || argument) (s!"let #{depth} : {← go depth false false type} := " ++
          s!"{← go depth false false value}; {← go (depth + 1) false false body}"))
    | .lit (.natVal value) => pure (toString value)
    | .lit (.strVal value) => pure (quoteAscii value)
    | .mdata _ body => go depth function argument body
    | .proj struct index body => do
        pure s!"proj({completeName struct}, {index}, {← go depth false false body})"

section Complete

private def one : Expr := .app (.const `f []) (.lit (.natVal 1))
private def written (e : Expr) : String := match completeText e with
  | .ok text => text
  | .error message => s!"error: {message}"

#guard written (.lam `x (.const `Int []) (.app (.app (.const `f [.zero]) (.bvar 0)) one) .instImplicit) ==
  "fun [#0 : Int] => f.{0} #0 (f 1)"
#guard written (.app (.lam `x (.const `Int []) (.lam `y (.bvar 0) (.bvar 1) .implicit) .default) one) ==
  "(fun (#0 : Int) => fun {#1 : #0} => #0) (f 1)"
#guard written (.letE `x (.sort (.succ .zero)) (.const `Nat []) (.forallE `y (.bvar 0) (.bvar 1) .default) true) ==
  "let #0 : Sort (0+1) := Nat; forall (#1 : #0), #0"
#guard written (.proj `S 1 (.mdata {} one)) == "proj(S, 1, f 1)"
/- Names that would read as something else: a bound variable, a number, a dot, a
Greek capital that looks like a Latin one, and a word of the text. -/
#guard [Name.str .anonymous "#0", .str .anonymous "1", .str .anonymous "Int.sub",
    .str .anonymous "\u0399nt", .num `a 1, `a.b', `Sort, `a.fun].map completeName ==
  ["«\"#0\"»", "«\"1\"»", "«\"Int.sub\"»", "«\"\\u{399}nt\"»", "a.1", "a.b'", "«\"Sort\"»", "a.fun"]
/- A constant and the literal it was once written as. -/
#guard written (.const (.num .anonymous 7) []) == "[anonymous].7"
#guard written (.lit (.natVal 7)) == "7"
#guard written (.const `«no overflow» []) == "«\"no overflow\"»"
#guard written (.lit (.strVal "no overflow")) == "\"no overflow\""

private def names : List Name :=
  [.anonymous, .num .anonymous 7, .str .anonymous "7", .str .anonymous "", .str .anonymous "«x»",
   .str .anonymous "\"x\"", .str .anonymous "x y", .str .anonymous "#0", .str .anonymous "x.y", `x.y, `x,
   .num `x 7, .str `x "7", .str .anonymous "x.{0}", `fun, `Sort, `proj, `max, `x.fun]
private def levels : List Level :=
  [.zero, .param `max, .succ (.param `max), .max .zero (.param `x), .imax .zero (.param `x),
   .succ (.max .zero .zero), .max (.succ .zero) .zero]
private def atoms : List Expr :=
  names.map (.const · []) ++ levels.map (.const `x [·]) ++ levels.map .sort ++
  [.const `x [.zero, .zero], .lit (.natVal 7), .lit (.natVal 77), .lit (.strVal "7"), .lit (.strVal ""),
   .lit (.strVal "x y"), .lit (.strVal "x\" \"y"), .lit (.strVal "\"x\""), .bvar 0, .bvar 1]
private def over (types terms : List Expr) : List Expr :=
  terms.flatMap fun a => (.proj `x 0 a :: .proj `x 1 a :: .proj `y 0 a :: []) ++
    types.flatMap fun b => [.app a b, .letE `v b a a false, .letE `v a b a false, .letE `v a a b false] ++
      [BinderInfo.default, .implicit, .strictImplicit, .instImplicit].flatMap fun info =>
        [.lam `v b a info, .forallE `v b a info]
/-- The atoms, every form over them, and every form over some of those, with two
variables bound around each so that `#0` and `#1` are there. -/
private def samples : List Expr :=
  let few : List Expr := [.const `x [], .bvar 0, .sort .zero, .lit (.natVal 7)]
  (atoms ++ over few atoms ++ over (few ++ over [.bvar 0] [.const `x []]) (over few few)).map
    fun e => .lam `v (.sort .zero) (.lam `v (.sort .zero) e .default) .default

/- No two of these terms have one text. This is a test; the comment on
`completeText` gives the reason. -/
#guard samples.length > 10000 && (samples.foldl (init := some ({} : Std.HashMap String Expr)) fun seen e => do
  let seen ← seen
  match seen[written e]? with
  | some other => if other == e then some seen else none
  | none => pure (seen.insert (written e) e)).isSome

#guard written (.bvar 0) == "error: a loose bound variable"
#guard written (.mvar ⟨`m⟩) == "error: a metavariable"

end Complete

/-- The statement the audit admits for `contract`, about an export with these
`types`, checked against the theorem's own type, and the contract's fields as
printed. -/
def statementOf (loaded : Loaded) (contract : Contract) (types : Firth.Interpreter.Decls) (theoremType : Expr) :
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
  -- `gamma` is the export's own or `int64Gamma`, by its name (`registryOf`).
  let own := exportFile contract.exportModule
  for (name, module) in [(dictionary.constName!, own), (body.constName!, own),
      (contract.gamma, if types.isEmpty then `Firth.Primitives else own),
      (``Firth.Logic.WordContract, `Firth.ProgramLogic)] do
    let _ ← constIn loaded module name
  let expected := mkAppN (← constIn loaded `Firth.ProgramLogic ``Firth.Logic.WordContract.Holds)
    #[wordContract, gamma, dictionary, costs, body]
  unless theoremType == expected do
    throwError "its statement is not {← ppExpr expected}"
  let field (name : String) : MetaM Expr :=
    exposeFields (mkApp (mkConst (.str ``Firth.Logic.WordContract name)) wordContract)
  let names := ["Args", "pre", "input", "output", "property", "steps", "cost"]
  let fields ← names.mapM field
  let printed ← fields.mapM pp
  let [args, pre, input, output, property, steps, cost] := printed
    | throwError "contract {contract.contract}: unexpected fields"
  -- Lean also cuts a deep term short, so a reader would not see all of it.
  if printed.any (·.contains '⋯') then
    throwError "contract {contract.contract}: a field is too deep to print whole, so name a part of it"
  let definitions := ownDefinitions loaded (fields.flatMap (·.getUsedConstants.toList))
  let whole ← fields.mapM fun field => match completeText field with
    | .ok text => pure text
    | .error message => throwError "contract {contract.contract}: a field holds {message}"
  let statement : Statement := { args, pre, input, output, property, steps, cost, definitions,
                                 complete := ("args" :: names.drop 1).zip whole }
  pure (expected, statement)

/-- The statement the audit admits for a contract's target theorem, checked
against that theorem's own type. The contract's registry has been checked. -/
def targetStatementOf (loaded : Loaded) (contract : Contract) (types : Firth.Interpreter.Decls) (theoremType : Expr) :
    MetaM Expr := do
  unless contract.costs == ``Firth.Interpreter.defaultCosts do
    throwError "a target theorem needs the contract under defaultCosts"
  let base := moduleBase contract.exportModule
  let target := constIn loaded `compiler.Firth.ContractTarget
  let own := constIn loaded (exportFile contract.exportModule)
  let expected := mkAppN (← target ``Firth.Compiler.ContractTarget.TargetHolds)
    #[mkConst contract.contract,
      mkApp (← target ``Firth.Compiler.ContractTarget.exportPrograms) (← own (Name.str base "words")),
      toExpr contract.word,
      ← if types.isEmpty then
          return mkApp (mkConst ``List.nil [0]) (← constIn loaded `Firth.Data ``Firth.Interpreter.TypeDecl)
        else own (Name.str base "types")]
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
def theoremChecks (loaded : Loaded) (theoremName module : Name) :
    IO (Except String (Expr × List Name)) := do
  unless ← (sourceOf module).pathExists do
    return .error s!"the source of {module} ({sourceOf module}) is gone, so its build may be stale"
  let some info := loaded.env.find? theoremName | return .error "no such declaration"
  unless info matches .thmInfo _ do return .error "not a theorem"
  if let .error message := loaded.declaredIn theoremName module then return .error message
  let axioms ← match reach loaded [theoremName] with
    | .ok (_, axioms) => pure (axioms.toList.mergeSort (fun a b => a.toString ≤ b.toString))
    | .error message => return .error message
  let refused := axioms.filter (!allowedAxioms.contains ·)
  unless refused.isEmpty do return .error s!"rests on refused axioms {refused}"
  pure (.ok (info.type, axioms))

/-- Audits a contract's target theorem. A refusal names the target theorem. -/
def auditTarget (loaded : Loaded) (contract : Contract) (types : Firth.Interpreter.Decls)
    (theoremName module : Name) :
    IO (Except String TargetRecord) := do
  let fail (message : String) : IO (Except String TargetRecord) :=
    pure (.error s!"{theoremName}: {message}")
  let (type, axioms) ← match ← theoremChecks loaded theoremName module with
    | .ok result => pure result
    | .error message => return ← fail message
  let expected ← match ← runMeta loaded.env (targetStatementOf loaded contract types type) with
    | .ok expected => pure expected
    | .error message => return ← fail message
  let some statementDigest := statementDigest loaded expected
    | fail "its target statement names an unknown constant"
  match targetImage contract.exportModule contract.word with
  | .ok (entry, image) => pure (.ok { statementDigest, axioms, entry, image })
  | .error message => fail message

def audit (loaded : Loaded) (contract : Contract) : IO (Except String ProofRecord) := do
  let fail (message : String) : IO (Except String ProofRecord) :=
    pure (.error s!"{contract.theoremName}: {message}")
  let (type, axioms) ← match ← theoremChecks loaded contract.theoremName contract.module with
    | .ok result => pure result
    | .error message => return ← fail message
  let (_, types, _) ← match findExport contract.exportModule with
    | .ok found => pure found
    | .error message => return ← fail message
  let covers ← match coveredWords contract.exportModule contract.word with
    | .ok covers => pure covers
    | .error message => return ← fail message
  let (expected, statement) ← match ← runMeta loaded.env (statementOf loaded contract types type) with
    | .ok result => pure result
    | .error message => return ← fail message
  let bind (name : Name) : Except String Binding := match definitionDigest loaded name with
    | some digest => .ok { name, digest }
    | none => .error s!"{name} has no definition to bind"
  let some statementDigest := statementDigest loaded expected
    | fail "its statement names an unknown constant"
  let target ← match contract.target with
    | none => pure none
    | some (theoremName, module) => match ← auditTarget loaded contract types theoremName module with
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
      \"complete\": \{
        {",\n        ".intercalate (s.complete.map fun (name, text) => s!"{quote name}: {quote text}")}}},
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

/-- What every audit imports first: what gives the names it builds statements from
their meaning. Lean refuses an import that declares one of them again. -/
def trustedModules : List Name :=
  [`exports.All, `Firth.ProgramLogic, `compiler.Firth.ContractTarget]

/-- What of `modules` cannot be imported into `base` beside the ones before it, and
why: a module, or one it imports, declares a name that is there already. Lean lets two
modules have the same theorem, of one type, and so does this. -/
private partial def clashes (base : Loaded) (modules : List Name) :
    IO (List (Name × String)) := do
  let mut declared : Std.HashMap Name (Name × ConstantInfo) := {}
  let mut accepted : NameSet := {}
  let mut refused := []
  for module in modules do
    let added ← try reached accepted [module] [] catch error =>
      refused := refused ++ [(module, toString error)]
      continue
    let known (name : Name) : Option (Name × ConstantInfo) := declared[name]? <|> do
      (← base.stored[name]?).head?
    let clash := added.findSome? fun (own, data) =>
      (data.constNames.zip data.constants).findSome? fun (name, info) => do
        let (other, before) ← known name
        if info matches .thmInfo _ && before matches .thmInfo _ && info.type == before.type then none
        else some s!"{own} declares {name}, which {other} declares too"
    match clash with
    | some reason => refused := refused ++ [(module, reason)]
    | none =>
        for (own, data) in added do
          accepted := accepted.insert own
          for (name, info) in data.constNames.zip data.constants do
            declared := declared.insertIfNew name (own, info)
  return refused
where
  /-- The modules reached from `pending` that are not there yet. -/
  reached (accepted : NameSet) : List Name → List (Name × ModuleData) → IO (List (Name × ModuleData))
    | [], found => pure found
    | module :: pending, found => do
        if accepted.contains module || (base.env.getModuleIdx? module).isSome ||
            found.any (·.1 == module) then
          reached accepted pending found
        else
          let (data, _) ← readModuleData (← findOLean module)
          reached accepted ((data.imports.map (·.module)).toList ++ pending) ((module, data) :: found)

/-- The trusted modules with `modules`, without those that cannot be imported with
them or have not been built, and why each of these is left out. -/
private def importFor (modules : List Name) : IO (Loaded × List (Name × String)) := do
  initSearchPath (← findSysroot)
  let load (modules : List Name) :=
    importModules ((trustedModules ++ modules).map ({ module := · })).toArray {}
  let modules := modules.eraseDups
  try return (.of (← load modules), [])
  catch _ =>
    let refused ← clashes (.of (← load [])) modules
    return (.of (← load (modules.filter fun module => (refused.lookup module).isNone)), refused)

/-- `audit`, which refuses a contract with a module that could not be imported. -/
private def auditFrom (loaded : Loaded × List (Name × String)) (contract : Contract) :
    IO (Except String ProofRecord) := do
  for module in contract.module :: (contract.target.map (·.2)).toList do
    if let some reason := loaded.2.lookup module then
      return .error (s!"{contract.theoremName}: {module} cannot be imported beside the interpreter, " ++
        s!"the exports and the modules before it: {reason}")
  audit loaded.1 contract

/-- `firthProofRecords --status REPORT...`: the status of every exported word
from each report written earlier. Each record's contract is audited again against
the current code, and the record counts only when that audit reproduces it
exactly, evidence id included. Coverage, digests and statement are never read
from the report. Prints `{"words": [...]}` in the form of the report's own
`words` for each report in turn. The reports share one import, which is what takes
long, so a report can lose a record that it has alone: the later of two modules
that declare one name is refused, whichever reports they are from. An audit depends on
the contract and the import alone, so a contract that several records name is audited
once, and each of those records is compared with the result. -/
def status (root : Name) (paths : List String) : IO UInt32 := do
  let mut reports : List (List (String × Contract × String)) := []
  for path in paths do
    let parsed := Json.parse (← IO.FS.readFile path) >>= fun json => do
      let records ← json.getObjValAs? (Array Json) "records"
      records.toList.mapM fun record => do
        let fields := contractFields.filterMap fun key =>
          (record.getObjVal? key).toOption.map (key, ·)
        let named := Json.mkObj fields
        pure (named.compress, ← decodeContract root named, record.compress)
    match parsed with
    | .ok recorded => reports := reports ++ [recorded]
    | .error message => IO.eprintln s!"{path}: {message}"; return 1
  let loaded ← importFor (← presentModules (reports.flatten.map (·.2.1)))
  let mut audited : Std.HashMap String (Except String ProofRecord) := {}
  for recorded in reports do
    let mut current : List ProofRecord := []
    for (named, contract, text) in recorded do
      let result ← match audited[named]? with
        | some result => pure result
        | none => auditFrom loaded contract
      audited := audited.insert named result
      if let .ok record := result then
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
  | "--status" :: path :: paths => return ← status `proofs (path :: paths)
  | "--fixtures" :: "--status" :: path :: paths => return ← status `prooftests (path :: paths)
  | _ => pure ()
  let (root, path) ← match args with
    | [path] => pure (`proofs, path)
    | ["--fixtures", path] => pure (`prooftests, path)
    | _ => IO.eprintln "usage: firthProofRecords [--fixtures] (CONTRACTS | --status REPORT...)"; return 2
  let contracts ← match Json.parse (← IO.FS.readFile path) >>= decodeContracts root with
    | .ok contracts => pure contracts
    | .error message => IO.eprintln s!"{path}: {message}"; return 1
  let loaded ← importFor (← presentModules contracts)
  let mut records : List ProofRecord := []
  let mut failures : List String := []
  for contract in contracts do
    match ← auditFrom loaded contract with
    | .ok record => records := records ++ [record]
    | .error message => failures := failures ++ [message]
  unless failures.isEmpty do
    for failure in failures do IO.eprintln s!"refused: {failure}"
    return 1
  IO.print (reportJson records)
  pure 0

end Firth.Compiler.ProofRecords
