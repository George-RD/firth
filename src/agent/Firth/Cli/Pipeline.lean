import Lean.Data.Json
import agent.Firth.Agent.Sources
import agent.Firth.Agent.JsonMembers
import agent.Firth.Agent.ElaborateAdapter
import compiler.Firth.Compile
import compiler.Firth.TargetRun
import FirthReferenceRun
import agent.Firth.Cli.Compare

/-!
The pipeline behind the `firth` command, in one process.

The loader (`Firth.Agent.Sources.load`), the elaborate adapter, the compile
adapter, the Lean target semantics and the reference interpreter are called as
Lean functions: each adapter's `runRequest` is given the request the Python
gate (`tools/loop/mvp_agent_gate.py`, `rebuild`) sends its executable, and
answers what the executable would print. Only the Rust VM runs as a separate
process, through its `firth-vm vm-run` JSON interface.

Using the adapters' own request functions, rather than the typed functions
under them, keeps one definition of each boundary: the request validation,
the source binding the compiler re-elaborates, and the observation grammar
the comparison reads are the ones the gate and CI already exercise.

Failures are of two kinds here. A wrong input from the caller (an unknown
entry, a stack of the wrong type) is an `Except String` value the command
reports as a usage error. Anything else that stops the pipeline (an unreadable
file, a missing VM, an adapter refusing its own request, a malformed
response) is thrown as an `IO` error and reported as a tool failure.
-/

namespace Firth.Cli.Pipeline

open Lean
open Firth.Elaborator
open Firth.Cli.Compare

def languageVersion : String := Firth.Agent.Elaborate.languageVersion
def gammaVersion : String := Firth.Agent.Elaborate.gammaVersion
def targetVersion : String := Firth.Compiler.Compile.targetVersion
def imageFormatVersion : Nat := Firth.Compiler.Target.imageVersion
def targetGammaVersion : Nat := Firth.Compiler.TargetRun.targetGammaVersion

/-- A program read from disk: the root file and the files it imports. -/
structure Loaded where
  /-- The source root's real path. -/
  root : String
  /-- How the root is shown to a person: as the caller wrote it. -/
  rootShown : String
  /-- The root file, its path relative to the root. -/
  main : Source
  /-- The files it imports, in load order. -/
  files : List Source
  /-- The root file as the caller wrote it. -/
  mainShown : String
  /-- The standard library's directory: as the caller wrote it with
  `--stdlib`, and otherwise the toolchain's own. -/
  libraryShown : String
  /-- Whether the caller named it. -/
  libraryGiven : Bool := false
  /-- What an import error needs said of the standard library. -/
  library : Library := {}

/-- Text as printed on one line of output, with the characters that some
readers take as a line break or that do not show (U+007F to U+009F, U+2028
and U+2029) written as `\uXXXX`. Lean's JSON printer escapes only those
below U+0020, so a Text value could otherwise break a result line or forge
one. Inside a JSON string the escape means the same character. -/
def printable (text : String) : String :=
  text.foldl (fun out c =>
    let n := c.toNat
    if (0x7F ≤ n && n ≤ 0x9F) || n == 0x2028 || n == 0x2029 then
      let hex := (Nat.toDigits 16 n).asString
      out ++ "\\u" ++ String.ofList (List.replicate (4 - hex.length) '0') ++ hex
    else out.push c) ""

/-- `printable`, and the other control characters too, line feed and carriage
return among them: for a name or a detail that must stay on its own line of
the result record, such as a case name built from a directory whose name holds
a line feed. -/
def printableLine (text : String) : String :=
  printable (text.foldl (fun out c =>
    if c.toNat < 0x20 then out ++ "\\u00" ++ (if c.toNat < 16 then "0" else "1") ++
      String.singleton ((Nat.toDigits 16 (c.toNat % 16)).head!)
    else out.push c) "")

private def joined (directory path : String) : String :=
  if directory.isEmpty || directory == "." then path
  else if directory.endsWith "/" then directory ++ path
  else directory ++ "/" ++ path

/-- A path of the program, as a person would type it from where they ran the
command, on one line whatever the names hold: a file of the standard library by
its `std:` name, as an import has it, but for the root file. For printing
only. -/
def Loaded.display (loaded : Loaded) (path : String) : String :=
  printableLine <|
  if inLibrary path then (if path == loaded.main.path then loaded.mainShown else path)
  else joined loaded.rootShown path

/-- An argument as a person would type it in a shell. -/
private def argument (text : String) : String :=
  if !text.isEmpty && text.toList.all (fun (c : Char) => c.isAlphanum || "/._-+:,@%".contains c) then text
  else "'" ++ text.replace "'" "'\\''" ++ "'"

/-- The command that checks one file of the program by itself. -/
def Loaded.checkCommand (loaded : Loaded) (path : String) : String :=
  let library := if loaded.libraryGiven then ["--stdlib", loaded.libraryShown] else []
  let words := if inLibrary path then
      joined loaded.libraryShown (path.drop libraryPrefix.length).toString :: library
    else
      -- Without `--root` it would be the file's own directory.
      joined loaded.rootShown path ::
        ((if path.contains '/' then ["--root", if loaded.rootShown.isEmpty then "." else loaded.rootShown] else []) ++ library)
  printableLine ("firth check " ++ " ".intercalate (words.map argument))

/-- The text of a file of the program, by its path under the root. -/
def Loaded.text? (loaded : Loaded) (path : String) : Option String :=
  ((loaded.main :: loaded.files).find? (·.path == path)).map (·.text)

private def toolError (message : String) : IO α := throw <| IO.userError message

/-- Loads `source` and its imports. The root is `root` when given, else the
source's own directory; imports may not leave it (`dec.multi-file-imports`),
but for `std:` names, which are in the standard library: `stdlib` when given,
else the toolchain's own (`dec.standard-library-imports`). -/
def load (source : String) (root : Option String) (stdlib : Option String := none) : IO Loaded := do
  let sourcePath : System.FilePath := source
  let libraryShown ← match stdlib with
    | some dir => pure dir
    | none => toString <$> Firth.Agent.Sources.defaultLibrary
  if !(← sourcePath.pathExists) then
    if inLibrary source then
      toolError s!"{source}: no such file. A `std:` name is for an `import`; that file would be {joined libraryShown (source.drop libraryPrefix.length).toString}"
    toolError s!"{source}: no such file"
  if (← sourcePath.isDir) then toolError s!"{source}: is a directory, not a source file"
  let rootShown := root.getD ((sourcePath.parent.map (·.toString)).getD ".")
  let rootPath : System.FilePath := if rootShown.isEmpty then "." else rootShown
  if !(← rootPath.pathExists) then toolError s!"{rootShown}: the source root does not exist"
  let rootReal := (← IO.FS.realPath rootPath).toString
  if !(← System.FilePath.isDir rootReal) then toolError s!"{rootShown}: the source root is not a directory"
  let sourceReal := (← IO.FS.realPath sourcePath).toString
  let rootPrefix := if rootReal.endsWith "/" then rootReal else rootReal ++ "/"
  if !sourceReal.startsWith rootPrefix then
    toolError s!"{source} is not inside the source root {rootShown}"
  let relative := (sourceReal.drop rootPrefix.length).toString
  let { main, files, library } ← try Firth.Agent.Sources.load rootReal relative stdlib
    catch error =>
      -- The loader names a file by its path under the root; show the root
      -- file's error once, by the path the caller gave.
      let message := toString error
      if message.startsWith (relative ++ " ") then
        toolError (source ++ (message.drop relative.length).toString)
      else toolError s!"{source}: {message}"
  pure { root := rootReal, rootShown, main, files, mainShown := source, libraryShown
         libraryGiven := stdlib.isSome, library }

/-- Parses an adapter's answer and checks it echoes the request id, as the
gate's `adapter` does. -/
def parseResponse (label requestId : String) (output : String) : IO Json := do
  -- As the gate reads an answer with Python's `json`: a repeated member is
  -- refused rather than resolved, and `2e0` is a float, never an integer.
  -- The number check comes first, so a float gets its own message rather
  -- than the scanner's "not JSON".
  if let .error error := integerNumbersOnly output then toolError s!"{label}: response: {error}"
  let json ← match Firth.Agent.parseAnswer output with
    | .ok json => pure json
    | .error .duplicate => toolError s!"{label}: response has a duplicate JSON member"
    | .error .malformed => toolError s!"{label}: response is not JSON"
  if !(json matches .obj _) then toolError s!"{label}: response is not an object"
  if member json "request_id" != some (.str requestId) then
    toolError s!"{label}: response does not echo the request id"
  pure json

private def runAdapter (label requestId : String) (result : Except String String) : IO Json :=
  match result with
  | .ok output => parseResponse label requestId output
  | .error error => toolError s!"{label}: {error}"

private def sourceMembers (loaded : Loaded) : List (String × Json) :=
  [("source_path", .str loaded.main.path), ("source_text", .str loaded.main.text)] ++
    (if loaded.files.isEmpty then [] else
      [("files", .arr (loaded.files.map fun file =>
        Json.mkObj [("source_path", .str file.path), ("source_text", .str file.text)]).toArray)])

/-- The generic words of an accepted elaboration. They are checked, but are
no words of the image: their instances are (`dec.generic-words`). -/
def genericWords (elaboration : Json) : List String :=
  (((member elaboration "generic_words").bind asArray?).getD []).filterMap fun word =>
    (member word "word").bind asStr?

/-- The `firth.elaborate.v1` response for the program: `status` is `success`
or `failure` (with `diagnostics`). -/
def elaborate (loaded : Loaded) (requestId : String) : IO Json := do
  let request := Json.mkObj ([("request_id", .str requestId)] ++ sourceMembers loaded ++
    Firth.Agent.Sources.libraryMember loaded.library ++
    [("language_version", .str languageVersion), ("gamma_version", .str gammaVersion)])
  let response ← runAdapter "elaborate" requestId (Firth.Agent.Elaborate.runRequest request.compress)
  match member response "status" with
  | some (.str "success") =>
      for key in ["checked_words", "erased_word_types", "kernel_programs"] do
        match (member response key).bind asArray? with
        | some (_ :: _) => pure ()
        -- A library of generic words or types alone has no program to run.
        -- (A file that declares nothing is refused.)
        | some [] => pure ()
        | _ => toolError s!"elaborate: {key} is empty"
      pure response
  | some (.str "failure") => pure response
  | _ => toolError s!"elaborate: unexpected status in {response.compress}"

/-- The word names an accepted elaboration checked, in its order. -/
def wordNames (elaboration : Json) : List String :=
  (((member elaboration "checked_words").bind asArray?).getD []).filterMap fun word =>
    (member word "name").bind asStr?

/-- The words of an accepted elaboration as the source has them: its words,
without the instances of generic words, and then the generic words. -/
def sourceWords (elaboration : Json) : List String × List String :=
  let generic := genericWords elaboration
  ((wordNames elaboration).filter fun name =>
    !(name.contains '[' && generic.contains (Firth.Elaborator.StackEffect.sourceWordOf name)), generic)

/-- A name that a file of a program declares: its name in the dictionary, what
it is (`NameKind`), and the file. -/
structure Declared where
  key : String
  kind : String
  path : String
  deriving BEq, Inhabited

/-- The files of an accepted elaboration in load order, the root last, each
with every name it declares. -/
private def declaredByFile (elaboration : Json) : List (String × List Declared) :=
  (((member elaboration "sources").bind asArray?).getD []).filterMap fun file => do
    let path ← (member file "source_path").bind asStr?
    pure (path, (((member file "names").bind asArray?).getD []).filterMap fun name => do
      pure { key := ← (member name "name").bind asStr?, kind := ← (member name "kind").bind asStr?, path })

/-- `text` with the private names in it as a person reads them (`showNames`):
those of the root file as it writes them, and others with their file. So has a
type of another file where the root has one of the same name. -/
def shown (elaboration : Json) (text : String) : String :=
  let files := declaredByFile elaboration
  -- A type that a file the root cannot see exports, where the root has one that
  -- is written the same: the root's has a mark.
  let types (names : List Declared) := names.filter fun name => ["record", "variant"].contains name.kind
  let own := types ((files.getLast?.map (·.2)).getD [])
  let twice := (files.dropLast.flatMap (types ·.2)).filter fun type => own.any (writtenName ·.key == type.key)
  showNames ((files.getLast?.map (·.1)).getD "") (files.map (·.1))
    (twice.foldl (fun text type => nameWithFile type.key type.path text) text)

/-- What a person calls `name`: the root file's own of that name, as the file
writes it, or else the one that another file exports. So where the root keeps a
name to itself that a file it cannot see exports too, it is the root's, whatever
that is. Whether it can be an entry is asked after (`entryWord`): a name of the
root that cannot is not another file's. -/
def named (elaboration : Json) (name : String) : Option Declared :=
  if isPrivateName name then none else
  let files := (declaredByFile elaboration).map (·.2)
  ((files.getLast?.getD []).find? (writtenName ·.key == name)).orElse fun _ =>
    files.flatten.find? (·.key == name)

/-- The declaration of a word of the dictionary: for an instance, of the generic
word it is one of. -/
def declaredWord (elaboration : Json) (key : String) : Option Declared :=
  let word := Firth.Elaborator.StackEffect.sourceWordOf key
  (declaredByFile elaboration).findSome? (·.2.find? (·.key == word))

/-- The imported file that keeps to itself a word it calls `name`. -/
def keptIn (elaboration : Json) (name : String) : Option String :=
  ((declaredByFile elaboration).dropLast.flatMap (·.2)).findSome? fun declared =>
    if ["word", "generic"].contains declared.kind && declared.key != name && writtenName declared.key == name
    then some declared.path else none

/-- Port of `checked_dictionary`: every checked word with its markers and
body, as the reference interpreter's `dictionary` member. -/
def checkedDictionary (elaboration : Json) : IO Json := do
  let mut entries : List (String × Json) := []
  for word in ((member elaboration "checked_words").bind asArray?).getD [] do
    let some name := (member word "name").bind asStr? | toolError "elaborate: malformed checked word"
    if name.isEmpty then toolError "elaborate: malformed checked word"
    if entries.any (·.1 == name) then toolError s!"elaborate: duplicate checked word {name}"
    if member word "checking_state" != some (.str "checked") ||
        member word "proof_state" != some (.str "available") then
      toolError s!"elaborate: unavailable checking or proof for {name}"
    let some program := member word "program" | toolError s!"elaborate: malformed program for {name}"
    if !(program matches .arr _) then toolError s!"elaborate: malformed program for {name}"
    entries := entries ++ [(name, Json.mkObj [("checking_state", .str "checked"),
      ("proof_state", .str "available"), ("program", program)])]
  pure (Json.mkObj entries)

/-- The member `types` of an elaboration, to copy into a request: none for a
program that declares nothing. -/
private def typesMember (elaboration : Json) : List (String × Json) :=
  ((member elaboration "types").map (("types", ·))).toList

/-- The types an elaboration's program declares. -/
def declaredTypes (elaboration : Json) : Except String Interpreter.Decls :=
  Firth.Agent.decodeTypesOf "elaborate" (member elaboration "types")

/-- The `firth.compile.v1` response for an accepted elaboration: `status` is
`success` (with `target_program`) or `failure` (with `compile_error`). Every
word is compiled whatever the entry; the entry only selects the image's. -/
def compile (loaded : Loaded) (elaboration : Json) (entry requestId : String) : IO Json := do
  let request := Json.mkObj (typesMember elaboration ++ [("request_id", .str requestId), ("entry", .str entry),
    ("checked_words", (member elaboration "checked_words").getD .null),
    ("erased_word_types", (member elaboration "erased_word_types").getD .null),
    ("gamma_version", .str gammaVersion), ("target_version", .str targetVersion),
    ("source", Json.mkObj (sourceMembers loaded ++ [("language_version", .str languageVersion)]))])
  let response ← runAdapter "compile" requestId (Firth.Compiler.Compile.runRequest request.compress)
  match member response "status" with
  | some (.str "success") =>
      if ((member response "target_program").bind (member · "words")).isNone then
        toolError "compile: malformed target program"
      pure response
  | some (.str "failure") => pure response
  | _ => toolError s!"compile: unexpected status in {response.compress}"

/-- A data value on a portable stack. -/
private def portable (decls : Interpreter.Decls) (value : Interpreter.Literal) : Json :=
  Json.mkObj [("kind", .str "literal"), ("literal", Firth.Agent.literalJson decls value)]

/-- The most values a starting stack may hold: the VM refuses more than 4096
initial values before the run (`target-spec.md`, its 4096-value limit) and
reports that as a trap, so `firth` refuses such a stack itself. -/
def maxStartingValues : Nat := 4096

/-- Refuses a starting stack of more than `maxStartingValues` values. -/
def checkStartingCount (values : Json) (label : String) : Except String Unit :=
  match values with
  | .arr items =>
      if items.size > maxStartingValues then
        .error s!"{label}: {items.size} values, but the VM accepts a starting stack of at most {maxStartingValues} values"
      else pure ()
  | _ => pure ()

private def useValues : String :=
  "use booleans, signed 64-bit integers, strings, {\"bytes\": [...]} with bytes " ++
    "from 0 to 255, null, or arrays of values of one of those types or of arrays"

/-- Whether a value a person wrote holds an object that is not the bytes of a
text. Only a value of a declared type does, and one with the field `bytes` may
look like a text. -/
private partial def holdsNode : Json → Bool
  | .arr items => items.any holdsNode
  | .obj members => match members.toList with
      | [("bytes", .arr items)] => !items.all fun item => (item.getNat?.toOption.any (· < 256))
      | _ => true
  | _ => false

/-- Port of `initial_values`: plain JSON values as portable literals
(`Firth.Agent.readPlainData`). An array is a sequence of values of one type,
sequences among them; one with no item takes the type at its position in
`types`, and holds integers when there is none. `null` is `Unit`. A string, or
`{"bytes": [...]}` with bytes from 0 to 255, is a `Text`, written in its one
portable form (`Firth.Agent.textJson`): a string when the bytes are UTF-8.
Any other object is a value of the declared type at its position.
The JSON text must already have passed `rejectDuplicateMembers`, which
refuses a lone surrogate escape (Lean's own reader would make it U+FFFD). -/
def initialValues (values : Json) (types : List (Option Interpreter.DataType) := [])
    (label := "initial stack") (decls : Interpreter.Decls := []) : Except String (List Json) := do
  let some items := asArray? values | .error s!"{label}: expected a JSON array"
  -- Arrays, so that a long stack is not copied once per value.
  let types := types.toArray
  let mut encoded : Array Json := #[]
  for (value, index) in items.zipIdx do
    let type := types[index]?.join
    match Firth.Agent.readPlainData decls label value type with
    | .ok literal => encoded := encoded.push (portable decls literal)
    | .error error =>
        -- What a value of a declared type must be is in the error.
        if type.any (·.namesType) then .error error else .error s!"{label}: {useValues}"
  pure encoded.toList

/-- Refuses values that no program can take, before the program is known. A
value of a declared type is left to `startingValues`. -/
def checkValues (values : Json) (label := "initial stack") : Except String Unit := do
  let some items := asArray? values | .error s!"{label}: expected a JSON array"
  let _ ← initialValues (.arr (items.filter (!holdsNode ·)).toArray) [] label

/-- The data type at each position of an encoded stack (`literal_types`). -/
def literalTypes (decls : Interpreter.Decls) (stack : List Json) : List (Option Interpreter.DataType) :=
  stack.map fun value => do
    let literal ← member value "literal"
    (·.dataType) <$> (Firth.Agent.decodeLiteral decls "" literal).toOption

/-- A boundary item as a stack effect writes its type (`firth_type`). -/
def firthType (item : Json) : String :=
  match member item "kind", (member item "name").bind asStr? with
  | some (.str "base"), some name =>
      let name := ((Interpreter.DataType.parse name).map Firth.Agent.sourceDataName).getD name
      match member item "usage" with
      | some (.str "many") => name
      | some usage => name ++ "^" ++ ((asStr? usage).getD (canonical usage))
      | none => name ++ "^null"
  | some (.str "quotation"), _ => "a quotation"
  | _, _ => canonical item

private def base (name : String) : Json :=
  Json.mkObj [("kind", .str "base"), ("name", .str name), ("usage", .str "many")]

/-- Types the entry word on its starting stack, the last value on top, by the
kernel's rules: `type` is its declared type, and the stack has to be an instance
of its input (`KernelTyping.checkEntry`). A run of the compiled entry from a stack
that this accepts is safe (`compileWords_start_safe` in `LoweringFacts.lean`). -/
def checkStart (decls : Interpreter.Decls) (entry : String) (type : Json) (stack : List Interpreter.Value) :
    Except String Unit := do
  let scheme ← Firth.Compiler.WordTypeJson.decodeScheme type
  let some shape := Firth.Compiler.KernelTyping.entryOf (entry, scheme, .empty)
    | .error s!"entry {entry}: its declared type has no kernel type"
  match Firth.Compiler.KernelTyping.checkEntry decls [shape] entry stack.reverse with
  | .ok _ => pure ()
  | .error error => .error s!"entry {entry}: {error.message}"

/-- Port of `initial_values` and `validate_initial_stack`: the values a person
wrote as the entry word's starting stack, each read at the type the entry's
erased input declares there. Whether they have those types is for `checkStart` to
say; the first value that differs is only looked for to name it. A signature with
no row takes no more values than it declares, where the kernel would let them lie
below (`dec.kernel-checked-elaboration`, decision 4). -/
def startingValues (elaboration : Json) (entry : String) (values : Json) :
    Except String (List Json) := do
  let types := (((member elaboration "erased_word_types").bind asArray?).getD []).filter
    fun item => member item "word" == some (.str entry)
  let [declared] := types | .error s!"entry {entry}: missing or ambiguous checked type"
  let decls ← declaredTypes elaboration
  let boundary := ((member declared "type").bind (member · "input")).getD .null
  let items := ((member boundary "items").bind asArray?).getD []
  let types := items.map fun item => match member item "name", member item "usage" with
    | some (.str name), some (.str "many") => Interpreter.DataType.parse name
    | _, _ => none
  let count := ((asArray? values).getD []).length
  -- The declared items are at the top; anything below them is of any type.
  let below := List.replicate (count - items.length) none
  let stack ← initialValues values (if count < items.length then [] else below ++ types) (decls := decls)
  let closed := member boundary "row" == some .null
  if count < items.length || (closed && count != items.length) then
    .error s!"entry {entry}: initial stack does not match its declared input count"
  let values ← stack.mapM fun value =>
    match (member value "literal").map (Firth.Agent.decodeLiteral decls "") with
    | some (.ok literal) => pure literal
    | _ => .error s!"entry {entry}: a starting value is no data value"
  if let .error error := checkStart decls entry ((member declared "type").getD .null) (values.map .literal) then
    for ((expected, type), given) in (items.zip types).zip (values.drop below.length) do
      if some given.dataType != type then
        .error s!"entry {entry}: initial stack type mismatch; the input is declared as `{firthType expected}`, but the case gives `{Firth.Agent.sourceDataName given.dataType}`"
    .error error
  pure stack

/-- Makes a fresh directory, mode 0700, under `$TMPDIR` (else `$TMP`, else
`$TEMP`, else `/tmp`) with `mktemp -d`, which creates it atomically.
`IO.FS.createTempDir` is not used: in Lean 4.30 it crashes the process
(SIGSEGV) when the base directory does not exist. -/
def makeTempDir : IO System.FilePath := do
  let mut base := "/tmp"
  for name in ["TEMP", "TMP", "TMPDIR"] do
    if let some value ← IO.getEnv name then
      if !value.isEmpty then base := value
  -- `--` keeps a base starting with `-` from being read as an option.
  let args : IO.Process.SpawnArgs := { cmd := "mktemp", args := #["-d", "--", s!"{base}/firth.XXXXXX"] }
  let out ← try IO.Process.output args
    catch error => toolError s!"firth-vm: cannot make a temporary directory: {error}"
  -- Only the final newline is mktemp's; a base may start with a space.
  let path := if out.stdout.endsWith "\n" then out.stdout.dropEnd 1 |>.toString else out.stdout
  if out.exitCode != 0 || path.isEmpty then
    let said := (out.stderr.splitOn "\n").filter (!·.trimAscii.isEmpty)
    let reason := (said.getLast?.getD s!"mktemp exited with {out.exitCode}").trimAscii.toString
    toolError s!"firth-vm: cannot make a temporary directory: {reason}"
  pure path

/-! ## Programs: entries that take the world -/

/-- What a program leaves above the `World`. -/
inductive ProgramType where
  /-- Nothing: its exit status is 0. -/
  | plain
  /-- An `Int`, its exit status. -/
  | withStatus

private def worldItem : Json :=
  Json.mkObj [("kind", .str "base"), ("name", .str "World"), ("usage", .str "linear")]

/-- A word's declared type. -/
private def declaredType (elaboration : Json) (entry : String) : Option Json :=
  ((((member elaboration "erased_word_types").bind asArray?).getD []).find?
    fun item => member item "word" == some (.str entry)).bind (member · "type")

/-- The items of a word's declared inputs and outputs, bottom to top. -/
private def boundaries (elaboration : Json) (entry : String) : List Json × List Json :=
  let declared := declaredType elaboration entry
  let side (key : String) : List Json :=
    ((declared.bind (member · key)).bind (member · "items")).bind asArray?
      |>.getD []
  (side "input", side "output")

/-- Whether an entry takes a `World`, as only a run over a world can give it. -/
def takesWorld (elaboration : Json) (entry : String) : Bool :=
  (boundaries elaboration entry).1.any (member · "name" == some (.str "World"))

/-- The type a program has (`target-spec.md`, "Running a program"), or why
the entry, which takes a `World`, is not one. Its starting stack, the `World`
alone, is typed like any other (`checkStart`), whatever the state of the `World`. -/
def programType (elaboration : Json) (entry : String) : Except String ProgramType :=
  let (input, output) := boundaries elaboration entry
  let started (type : ProgramType) : Except String ProgramType := do
    let declared := (declaredType elaboration entry).getD .null
    checkStart (← declaredTypes elaboration) entry declared [.world { stdin := [], args := [], files := [], stdout := .ofBytes [], stderr := .ofBytes [] }]
    pure type
  if input == [worldItem] && output == [worldItem] then started .plain
  else if input == [worldItem] && output == [worldItem, base "Int"] then started .withStatus
  else .error s!"`{entry}` takes a World but is not a program, which has the type `( World^linear -- World^linear )` or, to return an exit status, `( World^linear -- World^linear Int )`"

/-- How a program file starts (`target-spec.md`, "Program file"). No source
does: a word that is neither a definition nor an `import` is refused. -/
def programFileStart : String := "firth program "

/-- A program file, as `firth build` writes it: two lines of text, the form's
version and the entry's name in the image, and then the image. -/
def programFile (entry : String) (image : ByteArray) : ByteArray :=
  s!"{programFileStart}1\n{entry}\n".toUTF8 ++ image

/-- The compiled entry's name in the image, and the image. -/
def programImage (compiled : Json) : IO (String × ByteArray) := do
  let program := (member compiled "target_program").getD .null
  let image ← match Firth.Compiler.TargetRun.programImage program with
    | .ok image => pure image
    | .error error => toolError s!"the compiled program cannot be written as an image: {error}"
  let some entry := (member program "entry").bind asStr? | toolError "compile: malformed target program"
  pure (entry, image)

/-- The shell script that runs a program: `$1` is the temporary directory,
which holds the image (unless the VM opens a file of the user's), the program's arguments and a FIFO, `$2` the VM and the rest the VM's
arguments. The two files are opened and the directory removed before the VM starts,
so nothing is left behind however the run ends. The VM then takes the shell's
place, with `firth`'s own standard input, output and error. Before that it is started
once with `exec` alone, which is a usage error, 64. 125 says the
shell could not open a file or start a process, 126 or 127 that it could not start the
VM, 124 that the VM has no `exec` command (one older than the command gives 2 in that
first start, which a program could return), and 123 that the first start ended in any
other way. A program's own status is at most 63.

A watcher holds none of the streams and reads the FIFO, which only `firth` has
open for writing. When the program ends, `firth` writes a line there and the
watcher stops. When `firth` is killed first, the FIFO closes, and the watcher
kills the VM. It ignores the signals a terminal or a group is sent, so that it
outlives `firth`.

A closed standard output is replaced by a pipe that nobody reads: Rust's
start-up would open `/dev/null` there, and the program's output would be lost
with status 0. A write to the pipe fails, so the VM ends with 141, and a
program that writes nothing keeps its status. (The test copies the stream to
another number, since `dash` lets `>&1` pass when 1 is closed.)

`dash` and bash 5 end when `exec` cannot open a file, and any shell when it
cannot start a process, with a status that a program could return; the trap makes
that 125. It stays until the VM takes over, so each other `exit` clears it first.
Bash 3.2, the `/bin/sh` of macOS, goes on after such an `exec`, and `|| exit 125`
catches that. There `command exec`, which would let every shell go on, is not
used: bash 3.2 then keeps a copy of each descriptor it replaces, open in the VM
too, so that neither FIFO ever closes, and loops for ever at a later `exit`. It
keeps one also for a redirection on the last `exec`, so descriptor 5 is closed in
a step of its own.

The trap is cleared before the last `exec`, so that a failure there is not taken for one
of the files. When that `exec` fails (the file of the VM was replaced after the first
start, say), `dash` ends with 127. Bash would end too, version 3.2 with 1 where the
interpreter that the file names is missing, which a program could return, whatever trap
or `||` stands there. `shopt -s execfail` makes every bash go on instead, to the
`exit 126`. `dash` has no `shopt`, which does no harm there. -/
def programScript : String :=
  "trap 'exit 125' 0\n" ++
  "if ! (: 4>&1) 2>/dev/null; then\n" ++
  "  mkfifo -- \"$1/closed\" && exec 4<>\"$1/closed\" 1>\"$1/closed\" 4>&- || exit 125\nfi\n" ++
  "if [ -e \"$1/image\" ]; then exec 3<\"$1/image\" || exit 125; else exec 3<&-; fi\n" ++
  "exec 6<\"$1/args\" 4<>\"$1/alive\" 5<\"$1/alive\" 4>&- || exit 125\n" ++
  "rm -rf -- \"$1\"\nvm=$2\nshift 2\n" ++
  "\"$vm\" exec </dev/null >/dev/null 2>&1 3<&- 5<&- 6<&-\n" ++
  "case $? in 64) ;; 2) trap - 0; exit 124 ;; 126|127) trap - 0; exit 126 ;; *) trap - 0; exit 123 ;; esac\n" ++
  "{ trap '' HUP INT QUIT TERM; read _ <&5 || kill -KILL $$; } </dev/null >/dev/null 2>&1 3<&- 6<&- &\n" ++
  "exec 5<&-\ntrap - 0\nshopt -s execfail 2>/dev/null\nexec \"$vm\" \"$@\"\nexit 126\n"

/-- The exact bytes of a program's arguments. Lean decodes the command line
and puts U+FFFD for what is not UTF-8, so an argument with that character may
not be what was given. `commandLine` is then asked for the bytes the system
holds: the whole command line, each argument with a zero byte after it. They
are used only if they are the same arguments, `--` before them included.
Without them such an argument is refused, never passed on altered. -/
def argumentBytes (commandLine : IO ByteArray) (args : List String) :
    IO (Except String (List ByteArray)) := do
  if !args.any (·.contains '\uFFFD') then return .ok (args.map (·.toUTF8))
  let whole ← try commandLine catch _ => pure .empty
  let (ended, last) := whole.foldl (init := ((#[] : Array ByteArray), ByteArray.empty))
    fun (ended, current) byte => if byte == 0 then (ended.push current, .empty) else (ended, current.push byte)
  let given := ended.toList.drop (ended.size - (args.length + 1))
  let same (bytes : ByteArray) (shown : String) : Bool := match String.fromUTF8? bytes with
    | some text => text == shown
    | none => shown.contains '\uFFFD'
  match given with
  | dashes :: given =>
      if last.isEmpty && dashes.toList == "--".toUTF8.toList && given.length == args.length
          && (given.zip args).all fun (bytes, shown) => same bytes shown then
        return .ok given
  | [] => pure ()
  return .error "an argument after `--` is not UTF-8, or holds U+FFFD, and this system does not show `firth` its exact bytes (they are read from /proc/self/cmdline)"

/-- Runs `firth-vm exec` on an image, or on the program file at a path, on the process's own streams
and returns its exit status. Nothing limits it but `--fuel` and its memory, which the VM
limits, to `memory` MiB where that is given: a program may
wait for its input as long as it likes. If `firth` is killed, the VM is too.
The program's arguments go through a file, since Lean starts a process with
strings, and an argument is any bytes (`argumentBytes`).
`rebuild` says how to build a VM that fits this compiler. -/
private def execProgram (vm : String) (program : String ⊕ (String × ByteArray)) (fuel memory : Option Nat)
    (args : List ByteArray) (rebuild : String) : IO UInt32 := do
  let given := match program with
    | .inl path => #[path]
    | .inr (entry, _) => #["/dev/fd/3", "--entry", entry]
  let dir ← makeTempDir
  let (alive, child) ← try
      if let .inr (_, image) := program then IO.FS.writeBinFile (dir / "image") image
      IO.FS.writeBinFile (dir / "args") (args.foldl (fun file arg => (file ++ arg).push 0) .empty)
      let made ← IO.Process.output { cmd := "mkfifo", args := #["--", (dir / "alive").toString] }
      if made.exitCode != 0 then throw <| IO.userError s!"mkfifo: {made.stderr.trimAscii}"
      -- Open for reading too, so that this waits for nobody. The VM does not
      -- inherit it: Lean opens files close-on-exec.
      let alive ← IO.FS.Handle.mk (dir / "alive") .readWrite
      let child ← IO.Process.spawn { cmd := "/bin/sh", args :=
        #["-c", programScript, "firth-vm", dir.toString, vm, "exec"] ++ given ++
          (match fuel with | some n => #["--fuel", toString n] | none => #[]) ++
          (match memory with | some mib => #["--memory", toString mib] | none => #[]) ++ #["--args-file", "/dev/fd/6"] }
      pure (alive, child)
    catch error =>
      try IO.FS.removeDirAll dir catch _ => pure ()
      toolError s!"firth-vm: cannot start the program: {error}"
  let status ← child.wait
  try
    alive.putStr "\n"
    alive.flush
  catch _ => pure ()
  match status with
  | 123 => toolError s!"firth-vm ({vm}) did not start as it should: `{vm} exec` must say how it is used and end with status 64, and it ended in another way. Run that to see what it says"
  | 124 => toolError s!"firth-vm ({vm}) cannot run programs: it has no `exec` command, so it is an older build or not a firth-vm. Build it with {rebuild}"
  | 125 =>
      try IO.FS.removeDirAll dir catch _ => pure ()
      toolError "firth-vm: the shell could not open the files for the program or start a process"
  | 126 | 127 => toolError s!"firth-vm: {vm} could not be started"
  -- What Lean's child process exits with when it cannot start the shell, as
  -- when the environment is too long.
  | 255 =>
      try IO.FS.removeDirAll dir catch _ => pure ()
      toolError "firth-vm: /bin/sh could not be started to run the program"
  | _ => pure status

/-- Runs a compiled program. -/
def runProgram (vm : String) (compiled : Json) (fuel memory : Option Nat) (args : List ByteArray)
    (rebuild : String) : IO UInt32 := do
  let status ← execProgram vm (.inr (← programImage compiled)) fuel memory args rebuild
  -- `firth` has already checked what these two report, so they mean that this
  -- VM does not fit this compiler. The VM has said what it refused.
  if status == 64 || status == 65 then
    toolError s!"firth-vm ({vm}) refused the image `firth` made for it; it may be an older build. Build it with {rebuild}"
  pure status

/-- Runs the program file at `path`, which the VM reads itself, so that what it
says names the file. `none` when it refused the file, and has said why. -/
def runBuilt (vm path : String) (fuel memory : Option Nat) (args : List ByteArray) (rebuild : String) :
    IO (Option UInt32) := do
  let status ← execProgram vm (.inl path) fuel memory args rebuild
  pure (if status == 64 || status == 65 then none else some status)

/-- A step, frame or stack limit that no run reaches: 2^53 steps take years, and
a step enters at most one frame. It is the largest integer that every reader of JSON
takes. -/
def unlimited : Nat := 2 ^ 53

/-- The `firth.vm-run.v2` request for the conformance executor, which the target
semantics also takes. Without `trace` the answer has none. -/
def vmRequest (compiled : Json) (stack : List Json) (fuel : Nat) (requestId : String)
    (world : Option Json := none) (trace : Bool := true) : String :=
  (Json.mkObj ((world.map (("world", ·))).toList ++ (if trace then [] else [("trace", .bool false)]) ++ [("request_id", .str requestId),
    ("target_program", (member compiled "target_program").getD .null),
    ("initial_stack", .arr stack.toArray),
    ("image", Json.mkObj [("image_version", (imageFormatVersion : Json)),
      ("gamma_version", (targetGammaVersion : Json))]),
    ("gamma_version", .str gammaVersion), ("fuel", (fuel : Json))])).compress

/-- The `vm-run` request for the VM's production executor
(`target-spec.md`, "Production executor"), which `firth run` uses: no trace
and no frames, so its answer does not grow with the number of steps. `steps` is its step
limit; the request carries no `fuel`. `depth` limits its frames and stack values
in place of the VM's defaults, 2^20 and 2^22. -/
def vmProductionRequest (compiled : Json) (stack : List Json) (steps : Nat) (requestId : String)
    (world : Option Json := none) (depth : Option Nat := none) : String :=
  (Json.mkObj ((world.map (("world", ·))).toList ++ [("request_id", .str requestId), ("executor", .str "production"),
    ("target_program", (member compiled "target_program").getD .null),
    ("initial_stack", .arr stack.toArray),
    ("image", Json.mkObj [("image_version", (imageFormatVersion : Json)),
      ("gamma_version", (targetGammaVersion : Json))]),
    ("gamma_version", .str gammaVersion),
    ("limits", Json.mkObj ([("steps", (steps : Json))] ++ match depth with
      | none => []
      | some depth => [("frames", (depth : Json)), ("stack", (depth : Json))]))])).compress

/-- The members of a production response, as the spec lists them. -/
def productionMembers : List String :=
  ["request_id", "executor", "status", "stack", "cost", "trap", "trap_subcode", "location",
    "fault_kernel_cost", "limit", "world_observation", "verification"]

/-- Checks a production response's shape before `run` uses it: exactly the
spec's members, `executor` `production`, a `stack` array, a `cost` with
non-negative `steps`, `total` and `kernel`, and for each `status` the members
that go with it. `success`: `trap`, `trap_subcode`, `limit` and `location`
null. `trap`: a fault name in `trap`, `limit` null, and `location` null or
the faulting instruction's `word`, `pc` and `image_version`. `limit`: one of
`step-limit`, `frame-limit`, `stack-limit` in `limit`, and `trap`,
`trap_subcode` and `location` null. `fault_kernel_cost` is a part of the kernel
cost for a trap, and null otherwise. `verification` must be an object whose
`schema` is `firth.vm-verification.v1`; it is the VM's own statement of its
admission check, not authenticated evidence. -/
def expectProduction (observation : Json) : IO Unit := do
  let label := "vm-run (production)"
  match member observation "status" with
  | some (.str "success") | some (.str "trap") | some (.str "limit") => pure ()
  | _ => match member observation "error" with
    | some error => toolError s!"{label}: {canonical error}"
    | none => toolError s!"{label}: the answer's `status` is not `success`, `trap` or `limit`"
  if !hasExactly observation productionMembers then
    toolError s!"{label}: the answer does not have exactly the members of a production response"
  if member observation "executor" != some (.str "production") then
    toolError s!"{label}: the answer is not from the production executor"
  if !((member observation "stack").getD .null matches .arr _) then
    toolError s!"{label}: the answer has no `stack` array"
  if member ((member observation "verification").getD .null) "schema" !=
      some (.str "firth.vm-verification.v1") then
    toolError s!"{label}: the answer's `verification` is not a `firth.vm-verification.v1` object"
  let cost := (member observation "cost").getD .null
  let counted (object : Json) (key : String) : Bool := match (member object key).bind asInt? with
    | some n => n ≥ 0
    | none => false
  if !(hasExactly cost ["steps", "total", "kernel"] && ["steps", "total", "kernel"].all (counted cost)) then
    toolError s!"{label}: `cost` must hold non-negative integers `steps`, `total` and `kernel`"
  let isNull (key : String) : Bool := member observation key == some .null
  let fault := (member observation "fault_kernel_cost").bind asInt?
  let kernel := ((member cost "kernel").bind asInt?).getD 0
  if !(if member observation "status" == some (.str "trap") then fault.any (fun n => 0 ≤ n && n ≤ kernel)
      else isNull "fault_kernel_cost") then
    toolError s!"{label}: `fault_kernel_cost` must be a part of the kernel cost for a trap, and null otherwise"
  match member observation "status" with
  | some (.str "success") =>
      if !(["trap", "trap_subcode", "limit", "location"].all isNull) then
        toolError s!"{label}: a successful run has a `trap`, `trap_subcode`, `limit` or `location` other than null"
  | some (.str "trap") =>
      match member observation "trap" with
      | some (.str trap) => if trap.isEmpty then toolError s!"{label}: a trap with an empty `trap`"
      | _ => toolError s!"{label}: a trap with no fault name in `trap`"
      if !(member observation "trap_subcode" matches some (.str _) | some .null) then
        toolError s!"{label}: a trap with a `trap_subcode` that is neither a string nor null"
      if !isNull "limit" then toolError s!"{label}: a trap with a `limit` other than null"
      let location := (member observation "location").getD .null
      if !(location matches .null) then
        let fine := hasExactly location ["word", "pc", "image_version"] &&
          ((member location "word").bind asStr?).isSome && counted location "pc" && counted location "image_version"
        if !fine then toolError s!"{label}: a trap's `location` must be null or hold a `word` and non-negative integers `pc` and `image_version`"
  | _ =>
      match (member observation "limit").bind asStr? with
      | some "step-limit" | some "frame-limit" | some "stack-limit" => pure ()
      | _ => toolError s!"{label}: a limit stop with no `step-limit`, `frame-limit` or `stack-limit` in `limit`"
      if !(["trap", "trap_subcode", "location"].all isNull) then
        toolError s!"{label}: a limit stop has a `trap`, `trap_subcode` or `location` other than null"

/-- At most `limit` bytes from the start of a file, read through a handle so
that a larger file is never read whole. -/
def readAtMost (path : System.FilePath) (limit : Nat) : IO ByteArray := do
  let handle ← IO.FS.Handle.mk path .read
  let mut bytes := ByteArray.empty
  repeat
    if bytes.size ≥ limit then break
    let chunk ← handle.read (min 65536 (limit - bytes.size)).toUSize
    if chunk.isEmpty then break
    bytes := bytes ++ chunk
  pure bytes

/-- The most bytes taken from the VM's standard output, and from its standard
error, unless the caller gives another limit. A larger answer or error output is
a tool failure. -/
def vmOutputLimit : Nat := Firth.Agent.maxResponseBytes

/-- The bytes a `/proc/meminfo` text says are available. -/
def meminfoAvailable (text : String) : Option Nat := do
  let line ← (text.splitOn "\n").find? (·.startsWith "MemAvailable:")
  let digits := (line.drop "MemAvailable:".length).trimAscii.toString.takeWhile Char.isDigit
  (· * 1024) <$> digits.toString.toNat?

/-- A version of control groups: where it is mounted, the files of a group that hold
its limit and its use, and the lines of its `memory.stat` that count what the kernel
takes back when it needs memory. In version 1 a group's use holds that of the groups
in it, and so do the `total_` lines. The same table is in
`src/runtime/vm/src/memory_limit.rs`. -/
structure GroupVersion where
  root : System.FilePath
  max : String
  used : String
  cached : List String

def groupV1 : GroupVersion :=
  { root := "sys/fs/cgroup/memory", max := "memory.limit_in_bytes", used := "memory.usage_in_bytes",
    cached := ["total_inactive_file", "total_active_file"] }

def groupV2 : GroupVersion :=
  { root := "sys/fs/cgroup", max := "memory.max", used := "memory.current",
    cached := ["inactive_file", "active_file", "slab_reclaimable"] }

/-- The paths of a process's group in version 1, for memory, and in version 2, from
the text of its `/proc/self/cgroup`. -/
def groupPaths (groups : String) : String × String :=
  let find (wanted : String → String → Bool) : String :=
    ((groups.splitOn "\n").findSome? fun line =>
      match line.splitOn ":" with
      | id :: controllers :: path => if wanted id controllers then some (":".intercalate path) else none
      | _ => none).getD ""
  (find fun _ controllers => (controllers.splitOn ",").contains "memory",
   find fun id controllers => id == "0" && controllers.isEmpty)

/-- The bytes a control group still allows, from the texts of its limit, its use and
its `memory.stat`, whose lines `cached` count as free. `none` for a group without a
limit; one whose limit or use cannot be read is left out too. -/
def groupAvailable (max used stat : String) (cached : List String) : Option Nat := do
  let max ← max.trimAscii.toString.toNat?
  let used ← used.trimAscii.toString.toNat?
  let free := ((stat.splitOn "\n").filterMap fun line =>
    match line.splitOn " " with
    | [name, bytes] => if cached.contains name then bytes.toNat? else none
    | _ => none).sum
  pure (max - (used - free))

/-- A soft limit of a process in bytes, by its name in the text of its
`/proc/self/limits`: `none` where it has none. -/
def ownLimit (name limits : String) : Option Nat := do
  let line ← (limits.splitOn "\n").find? (·.startsWith name)
  (← ((line.drop name.length).toString.splitOn " ").find? (!·.isEmpty)).toNat?

/-- The bytes that the line `name` of a `/proc/self/status` counts. -/
def statusBytes (name status : String) : Nat :=
  ((status.splitOn "\n").findSome? fun line =>
    if !line.startsWith s!"{name}:" then none else
    ((line.drop (name.length + 1)).trimAscii.toString.takeWhile Char.isDigit).toString.toNat?.map (· * 1024)).getD 0

private def readText (path : System.FilePath) : IO (Option String) := do
  try pure (some (← IO.FS.readFile path)) catch _ => pure none

private def least : List (Option Nat) → Option Nat
  | [] => none
  | none :: rest => least rest
  | some bytes :: rest => some ((least rest).elim bytes (min bytes))

/-- The limits of address space (`ulimit -v`) and of data (`ulimit -d`) that this
process has, and that it gives to one it starts. -/
private def ownLimits : IO (Option Nat × Option Nat) := do
  let limits := (← readText "/proc/self/limits").getD ""
  pure (ownLimit "Max address space" limits, ownLimit "Max data size" limits)

/-- The memory that is free: the least of what the machine and
each control group around this process have left. In a container the path of a group
may not exist under the mount; the container's own group is then at the mount
itself. `none` where the system does not say, as on macOS. `system` is the root of the
file system, or of a test's own. -/
def freeMemory (system : System.FilePath := "/") : IO (Option Nat) := do
  let mut left := [(← readText (system / "proc" / "meminfo")).bind meminfoAvailable]
  let (first, second) := groupPaths ((← readText (system / "proc" / "self" / "cgroup")).getD "")
  for (version, path) in [(groupV1, first), (groupV2, second)] do
    let mut parts := path.splitOn "/"
    repeat
      let dir := parts.foldl (init := system / version.root) fun dir part => if part.isEmpty then dir else dir / part
      if let some max ← readText (dir / version.max) then
        left := groupAvailable max ((← readText (dir / version.used)).getD "0")
          ((← readText (dir / "memory.stat")).getD "") version.cached :: left
      if parts.isEmpty then break
      parts := parts.dropLast
  pure (least left)

/-- The memory a process started now can have: what is free, or a limit of this
process where that is lower. `none` where the system does not say, as on macOS. -/
def availableMemory : IO (Option Nat) := do
  let (space, data) ← ownLimits
  pure (least [← freeMemory, space, data])

/-- What the limits of this process leave of what it has already. -/
def remainingLimits : IO (Option Nat × Option Nat) := do
  let (space, data) ← ownLimits
  let status := (← readText "/proc/self/status").getD ""
  pure (space.map (· - statusBytes "VmSize" status), data.map (· - statusBytes "VmData" status))

/-- The memory this process itself can still take: what is free, or what its limits
leave of what it has already. The stacks of Lean's threads alone take 4.5 GiB of its
address space. -/
def remainingMemory : IO (Option Nat) := do
  let (space, data) ← remainingLimits
  pure (least [← freeMemory, space, data])

/-- What a run that needed more memory than it could have (`limit`, from `runMemory`) is
told, after the place. A VM that the user `named` can be a script that sets another
limit, so then no more is said than what `--memory` has `given`, in MiB: the most it can be.
`explained` in `src/runtime/vm/src/memory_limit.rs` says the same for a program. -/
def memoryLimitText (named : Bool) (limit : Option (Nat × String)) (given : Option Nat := none) : String :=
  "a recursion that never ends is a usual cause, or a value that only grows" ++
    match named, limit, given with
    | false, some (_, told), _ => "; " ++ told
    | true, _, some mib => s!"; `--memory` lets it have at most {mib} MiB, and the VM that was named, or a `ulimit`, may set less"
    | _, _, _ => ""

/-- The memory of a run without a case's `fuel`: what `--memory` has `given`, or what is
free less an eighth, which is for others while the run lasts, or the limit of address `space` or of `data` that this
process has, where that is lower. Says too what the limit is and how to change it.
`firth-vm exec` does the same for a program
(`src/runtime/vm/src/memory_limit.rs`). -/
def runMemory (free space data : Option Nat) (given : Option Nat := none) : Option (Nat × String) :=
  let mib (bytes : Nat) := s!"it may have {bytes / (1024 * 1024)} MiB"
  let set (how : String) (bytes : Nat) :=
    (bytes, s!"{mib bytes}, the limit that was set with `{how}`; a higher one, or none, gives it more")
  let ofFree (bytes : Nat) := (bytes, s!"{mib bytes}, 7/8 of the memory that was free when it started; with more free it gets more, and `--memory <MiB>` sets another limit")
  let own := match given with
    | some bytes => some (set "--memory" bytes)
    | none => free.map fun free => ofFree (free - free / 8)
  let limits := [space.map (set "ulimit -v"), data.map (set "ulimit -d"), own]
  limits.foldl (init := none) fun lowest limit =>
    match lowest, limit with
    | some a, some b => some (if b.1 < a.1 then b else a)
    | a, b => a <|> b

/-- The least that `--memory` takes, in MiB (`LEAST_GIVEN_MIB` in
`src/runtime/vm/src/memory_limit.rs`). -/
def leastMemory : Nat := 32

def mebibytes (bytes : Nat) : String := s!"{bytes / (1024 * 1024)} MiB"

/-- The shell script that runs the VM: `$1` is the VM, `$2` to `$4` are the
request, answer and error files, `$5` the prefix of the status file's name and
`$6` their directory. `$7` is the most memory the VM may have, in KiB, or
empty: past it an allocation fails, so the VM ends itself, mostly with a message,
where the system would have killed it, or something else. The rest are the VM's own
arguments. The VM reads and writes files, not pipes, so nothing the
VM leaves behind can hold up `firth`. The VM's exit status is recorded in the
name of an empty file, `$5.<status>`, so `firth` learns it by listing the
directory without opening anything a process in the group could have
replaced with a FIFO. The shell's standard input is a pipe from `firth` that never
carries data. A watcher in the group waits on it: when `firth` ends without
stopping the group (it was interrupted or killed), the pipe closes, and the
watcher removes the directory and kills the group, VM included. Once the VM
exits the shell records its status and waits on the same pipe, so the group
keeps its id until `firth` kills it. -/
def vmScript : String :=
  "exec 3<&0\n" ++
  "{ read _ <&3; rm -rf -- \"$6\"; kill -KILL 0; } &\n" ++
  "(if [ -n \"$7\" ] && (ulimit -v \"$7\") 2>/dev/null; then ulimit -v \"$7\"; fi\n" ++
  "vm=$1; shift 7; exec \"$vm\" \"$@\") <\"$2\" >\"$3\" 2>\"$4\" 3<&-\n" ++
  ": >\"$5.$?\"\nread _ || :\n"

/-- Whether the file at `path` is missing, a regular file, or something else
(a FIFO, say, which would block a reader). Symbolic links are followed. -/
private inductive FileKind where
  | missing | regular | other

private def fileKind (path : System.FilePath) : IO FileKind := do
  match ← path.metadata.toBaseIO with
  | .ok info => pure (if info.type == .file then .regular else .other)
  | .error _ => pure .missing

/-- The size of the file at `path`, or 0 if it cannot be read. -/
private def fileSize (path : System.FilePath) : IO Nat := do
  try pure (← path.metadata).byteSize.toNat catch _ => pure 0

/-- Runs the VM with these arguments and this input, and returns its exit status, its
answer and its error output.

The VM runs under `/bin/sh` (`vmScript`), in a new session and process group
whose leader is that shell, with its input, answer and error in files in a
fresh temporary directory (`makeTempDir`). `firth` starts no thread for it
and reads no pipe from it, so its own exit never waits on the VM or on
anything the VM started. `firth` checks the files every 5 ms.
A deadline (`timeoutMs`, from the start) covers the VM's run where the caller
gives one; only the question how much memory is free has one (`vmFreeMemory`), so what
ends a run is its step limit, its memory or an interrupt. `space` is the most address space it may have, in bytes. The process
group is killed when the VM exits, on the deadline, and once its answer or
its error output passes `outputLimit` bytes; the shell, which leads the
group, is reaped only after that, so the group's id cannot be reused before
the kill. The kill is `Child.kill` on the `Child` that `spawn` returned:
for a child started with `setsid` it signals the whole group, with
`SIGKILL` in Lean 4.30 (its docstring says `SIGTERM`; firthCliTest pins
`SIGKILL` with a VM that ignores `SIGTERM`). The `Child` that `takeStdin`
returns would signal the shell alone, so the shell's standard input is never
taken. It returns once the group is killed and the shell reaped (it
waits at most 5 s for the reap). A process that left the VM's process group
(by `setsid`, say) is not killed and may outlive the command. It cannot
delay `firth` by holding a file open. Each file is checked to be a regular
file before it is read, so a FIFO put there by a process in the group is a
tool failure; one put there by a process that left the group, between the
check and the read, is beyond what this can guard against. If `firth` is
interrupted while the VM runs, the watcher removes the directory and kills
the group; interrupted just before the VM starts or just after the group is
killed, it leaves the directory behind, since `firth` installs no signal
handler. -/
private def vmProcess (vm : String) (args : Array String) (text : String) (timeoutMs : Option Nat)
    (outputLimit : Nat) (space : Option Nat) : IO (UInt32 × String × String) := do
  let dir ← makeTempDir
  try
    let input := dir / "input"
    let answer := dir / "answer"
    let errors := dir / "errors"
    let status := dir / "status"
    try IO.FS.writeFile input text
      catch error => toolError s!"firth-vm: the request could not be written: {error}"
    let config : IO.Process.SpawnArgs :=
      { cmd := "/bin/sh",
        args := #["-c", vmScript, "firth-vm", vm, input.toString, answer.toString, errors.toString,
          status.toString, dir.toString, (space.map fun space => toString (space / 1024)).getD ""] ++ args,
        stdin := .piped, stdout := .null, stderr := .null, setsid := true }
    let started ← IO.monoMsNow
    let child ← try IO.Process.spawn config
      catch error => toolError s!"firth-vm: cannot start /bin/sh to run {vm}: {error}"
    -- Kills the group, then reaps its leader.
    let stop : IO Unit := do
      try child.kill catch _ => pure ()
      let waited ← IO.monoMsNow
      repeat
        if (← (child.tryWait).toBaseIO) matches .ok (some _) | .error _ then break
        if (← IO.monoMsNow) - waited ≥ 5000 then break
        IO.sleep 5
    let mut code? : Option UInt32 := none
    repeat
      if (← fileSize answer) > outputLimit then
        stop
        toolError s!"firth-vm: the answer is larger than {outputLimit} bytes; the VM was stopped"
      if (← fileSize errors) > outputLimit then
        stop
        toolError s!"firth-vm: the error output is larger than {outputLimit} bytes; the VM was stopped"
      -- The status is in a file's name: listing the directory opens no file
      -- that a process in the group could have replaced with a FIFO.
      let entries ← try dir.readDir catch _ => pure #[]
      let statusPrefix := "status."
      if let some entry := entries.find? (·.fileName.startsWith statusPrefix) then
        stop
        let recorded := (entry.fileName.drop statusPrefix.length).toString
        match recorded.toNat? with
        | some code => code? := some code.toUInt32
        | none => toolError s!"firth-vm: the VM's exit status could not be read: {recorded}"
        break
      -- On either failure below the group is killed first, so nothing the VM
      -- started outlives the error; the shell is not waited for.
      let ended ← try child.tryWait
        catch error => do
          try child.kill catch _ => pure ()
          toolError s!"firth-vm: cannot wait for the shell running the VM: {error}"
      if let some code := ended then
        try child.kill catch _ => pure ()
        toolError s!"firth-vm: the shell running the VM ended (status {code}) before the VM's status was recorded"
      if let some timeoutMs := timeoutMs then
        if (← IO.monoMsNow) - started ≥ timeoutMs then
          stop
          toolError s!"firth-vm: no answer within {timeoutMs / 1000} s; the VM was stopped"
      IO.sleep 5
    let code := code?.getD 0
    -- Read through a handle and bounded, so memory stays bounded even if a
    -- process that left the group is still writing to the file.
    -- The group is dead by now, so nothing can swap a file after the check.
    let read (path : System.FilePath) (stream : String) : IO String := do
      unless (← fileKind path) matches .regular do
        toolError s!"firth-vm: the VM's {stream} file is not a regular file"
      let handle ← try IO.FS.Handle.mk path .read
        catch error => toolError s!"firth-vm: cannot read the VM's output: {error}"
      let mut bytes := ByteArray.empty
      repeat
        let chunk ← handle.read 65536
        if chunk.isEmpty then break
        bytes := bytes ++ chunk
        if bytes.size > outputLimit then
          toolError s!"firth-vm: the {stream} is larger than {outputLimit} bytes; the VM was stopped"
      match String.fromUTF8? bytes with
      | some text => pure text
      | none => toolError s!"firth-vm: the {stream} is not UTF-8"
    let output ← read answer "answer"
    let errorText ← read errors "error output"
    pure (code, output, errorText)
  finally
    try IO.FS.removeDirAll dir catch _ => pure ()

/-- Runs `firth-vm vm-run` on one request (`vmProcess`) and returns its observation. The
VM's exit status, and the request id it echoes, are checked as the gate checks them.
The VM reads the request whole, whatever its size: it gets the memory the
machine has to spare when it starts (`availableMemory`), and a run that needs more
is a tool failure that says so. With `measured`, in MiB, the VM is not limited by
`ulimit -v` but told to keep to that itself, and `memory` is only what a message says.
A run that memory ended is a tool failure, unless `memoryEnds`: then its answer is
returned. -/
def runVm (vm : String) (request requestId : String) (timeoutMs : Option Nat := none)
    (outputLimit : Nat := vmOutputLimit) (memory : Option Nat := none) (memoryEnds := false)
    (measured : Option Nat := none) : IO Json := do
  let memory ← match memory with
    | some memory => pure (some memory)
    | none => availableMemory
  let outOfMemory : String := match memory with
    | some memory => s!"firth-vm ran out of memory: {mebibytes memory} was free or allowed when it started, and its request takes {request.utf8ByteSize} bytes"
    | none => "firth-vm ran out of memory"
  let args := #["vm-run", "--max-request", toString request.utf8ByteSize, "--max-response", toString outputLimit] ++
    (match measured with | some mib => #["--memory", toString mib] | none => #[])
  let (code, output, errorText) ← vmProcess vm args request timeoutMs outputLimit (if measured.isSome then none else memory)
  if code != 0 then
    -- The last line that says something: a Rust panic ends with a
    -- `note: run with RUST_BACKTRACE` line after its message.
    let said := ((if errorText.trimAscii.isEmpty then output else errorText).splitOn "\n").filter
      fun line => !line.trimAscii.isEmpty && !line.startsWith "note: "
    let detail := (said.getLast?.getD "").trimAscii.toString
    -- What Rust says when an allocation fails, and `vm-run` of its request.
    if detail.startsWith "memory allocation of " then toolError outOfMemory
    -- Below a few MiB the system may not load the VM (126, 127) or may kill it for
    -- want of a larger native stack (128 and the signal), and nobody says why. The
    -- cause can be another, so the message names the limit and concludes nothing.
    let limited := if code < 126 then "" else (memory.map fun memory =>
      s!"; its memory was limited to {mebibytes memory}, what was free or allowed when it started").getD ""
    toolError s!"firth-vm: exit {code}: {detail}{limited}"
  let observation ← parseResponse "vm-run" requestId output
  -- An allocation that failed without ending the process: of a value, or of
  -- what a primitive of the `World` reads or writes. Nothing else gives these.
  -- `memoryEnds` is for `firth run`, whose limit it is.
  if member observation "trap_subcode" == some (.str "allocation") ||
      !memoryEnds && member observation "trap_subcode" == some (.str "allocation-failure") then
    toolError outOfMemory
  pure observation

/-- The memory that is free, in bytes, as `firth-vm free-memory` says it, for a system that
does not tell `firth` (macOS). `none` where the VM does not say either, does not know
the command or has not answered in `timeoutMs`. It runs as any VM does (`vmProcess`), so
one that hangs, or that leaves a process with its output open, does not hold `firth` up
or outlive it. -/
def vmFreeMemory (vm : String) (timeoutMs : Nat := 10000) : IO (Option Nat) := do
  try
    let (code, said, _) ← vmProcess vm #["free-memory"] "" (some timeoutMs) 1000 none
    pure (if code == 0 then said.trimAscii.toString.toNat? else none)
  catch _ => pure none

/-- The memory of a word on a stack. -/
structure WordMemory where
  /-- The limit in bytes and what to say of it, or `none` where nobody knows one. -/
  limit : Option (Nat × String)
  /-- The MiB that the VM is given with `--memory`, and then measures itself. `none` where
  `limit` is set with `ulimit -v`. -/
  measured : Option Nat

/-- The memory of a word on a stack, with the MiB that `--memory` has `given`. Without it
the system says how much is free (`known`), or else the VM does. -/
def wordMemory (vm : String) (given : Option Nat) (known : IO (Option Nat) := freeMemory) : IO WordMemory := do
  let (space, data) ← ownLimits
  let mib := 1024 * 1024
  if let some given := given then
    return { limit := runMemory none space data (given := some (given * mib)), measured := some given }
  if let some limit := runMemory (← known) space data then
    return { limit := some limit, measured := none }
  match runMemory (← vmFreeMemory vm) none none with
  | some (bytes, told) =>
      if bytes / mib ≥ leastMemory then pure { limit := some (bytes, told), measured := some (bytes / mib) }
      else pure { limit := some (leastMemory * mib, s!"it may have {leastMemory} MiB, the least that a run gets, since 7/8 of the memory that was free when it started is less; with more free it gets more, and `--memory <MiB>` sets another limit"), measured := some leastMemory }
  | none => pure { limit := none, measured := none }

/-- The memory that `firth run` allows for each byte of an answer. Reading, checking and
printing one was measured to take up to 40, and refusing one up to 44
(`dec.run-memory-limit`, "Amendment", says for which). -/
def memoryPerRunAnswerByte : Nat := 100

/-- The same under a `ulimit`. There the allocator also reserves 1 GiB at a time that it
does not use, so an answer can end `firth` that takes far less: one of 13 MB did at 1/100
of what was left. The decision has what was measured to be needed. -/
def spacePerRunAnswerByte : Nat := 320

/-- The most bytes with which a VM may answer `firth run`, which reads the answer into its
own memory: a share of what is `free` and of what a `ulimit` leaves (`limits`). Where the
system says neither, as on macOS, the VM is asked what is free, and an answer gets the
64 MiB that it has where nobody knows as long as that is no more than 1/75. -/
def answerLimit (vm : String) (free : IO (Option Nat) := freeMemory)
    (limits : IO (Option Nat × Option Nat) := remainingLimits) : IO Nat := do
  let (space, data) ← limits
  if let some bytes := least [(← free).map (· / memoryPerRunAnswerByte),
      space.map (· / spacePerRunAnswerByte), data.map (· / spacePerRunAnswerByte)] then return bytes
  let some free ← vmFreeMemory vm | return vmOutputLimit
  return max (free / memoryPerRunAnswerByte) (min vmOutputLimit (free / 75))

/-- Runs the Lean target semantics on the request the VM ran. -/
def runTarget (request requestId : String) (outputLimit : Nat := vmOutputLimit) : IO Json :=
  runAdapter "target-run" requestId (Firth.Compiler.TargetRun.runRequest request outputLimit)

/-- Runs the reference interpreter on the entry word's checked body. By the
elaboration's `erased_word_types` it types every word and the starting stack
itself before it runs (`Firth.ReferenceRun.startOf`). It takes
the `world` on its starting stack, and shows its state on the final one; the
answer returned here has the marker there, as the other executors' do, since
the state is in `world_observation` too. -/
def runReference (elaboration : Json) (entry : String) (stack : List Json) (fuel : Nat)
    (requestId : String) (world : Option Json := none) (decls : Interpreter.Decls := [])
    (trace : Bool := true) (outputLimit : Nat := vmOutputLimit) : IO Json := do
  let marker := Json.mkObj [("kind", .str "world")]
  let stack := (world.map (marker.setObjVal! "state" ·)).toList ++ stack
  let dictionary ← checkedDictionary elaboration
  let some word := member dictionary entry | toolError s!"entry: unknown checked word {entry}"
  let kernel := word.setObjVal! "gamma_version" (.str gammaVersion)
  let request := Json.mkObj (Firth.Agent.typesMember decls ++
    (if trace then [] else [("trace", .bool false)]) ++ [("request_id", .str requestId), ("checked_kernel", kernel),
    ("initial_stack", .arr stack.toArray), ("dictionary", dictionary),
    ("typing", Json.mkObj [("entry", .str entry), ("word_types", (member elaboration "erased_word_types").getD .null)]),
    ("gamma_version", .str gammaVersion), ("fuel", (fuel : Json))])
  let observation ← runAdapter "reference-run" requestId (Firth.ReferenceRun.runRequest request.compress outputLimit)
  match (member observation "stack").bind asArray? with
  | some items =>
      pure (observation.setObjVal! "stack" (.arr (items.map fun item =>
        if world.isSome && hasExactly item ["kind", "state"] && member item "kind" == some (.str "world")
        then marker else item).toArray))
  | none => pure observation

/-- Whether a path names a program file. Only a regular file is looked into, so
that nothing is taken from a pipe. -/
def isProgramFile (path : System.FilePath) : IO Bool := do
  try
    if (← path.metadata).type != .file then return false
    let start := programFileStart.toUTF8
    return (← readAtMost path start.size).toList == start.toList
  catch _ => return false

/-- Whether a path names a file that `firth build` wrote, of this version or
another, and so one that a build may replace: the two lines of the header, and
then an image, which starts with the number of its format. That number is a
control character no text has there, so a text whose first line only looks like
a header is not taken for one. -/
def isBuiltFile (path : System.FilePath) : IO Bool := do
  if !(← isProgramFile path) then return false
  try
    let bytes ← readAtMost path (Firth.Compiler.Target.maxImageBytes + 64)
    let line (from' : Nat) : Nat := Id.run do
      let mut at' := from'
      while at' < bytes.size && bytes.get! at' != 10 do at' := at' + 1
      return at'
    let version := programFileStart.utf8ByteSize
    let first := line version
    let second := line (first + 1)
    let digits := (bytes.extract version first).toList
    return !digits.isEmpty && digits.all (fun byte => 48 ≤ byte && byte ≤ 57) && first + 1 < second &&
      second + 1 < bytes.size && 1 ≤ bytes.get! (second + 1) && bytes.get! (second + 1) ≤ 8
  catch _ => return false

/-- What is at the path a build writes to. -/
inductive Output where
  | absent
  /-- A built program, by its real path, which a link may lead to. -/
  | built (target : System.FilePath)
  | other
  deriving BEq

/-- Looks at an output path. A link that leads nowhere is something there, and
no built program. A path that cannot be looked at is `absent`: writing to it
then says why. -/
def outputAt (path : System.FilePath) : IO Output := do
  if let .error _ ← path.symlinkMetadata.toBaseIO then return .absent
  if ← isBuiltFile path then return .built (← IO.FS.realPath path) else return .other

/-- Makes the file that is to replace the one at `old`, with `firth-vm
write-replacement`: Lean can neither read a file's permissions nor set those of
an open file. Returns what the VM said, which is empty unless the new file has
fewer permissions than the old one. `rebuild` says how to build a VM that has
the command. -/
def writeReplacement (vm rebuild : String) (path old : System.FilePath) (bytes : ByteArray) : IO String := do
  let child ← IO.Process.spawn { cmd := vm, args := #["write-replacement", path.toString, old.toString],
                                 stdin := .piped, stdout := .null, stderr := .piped }
  let (sent, child) ← do
    -- The end of this block closes the input. If the VM has ended the write
    -- fails, and the VM has said why.
    let (input, child) ← child.takeStdin
    let sent ← (do input.write bytes; input.flush : IO Unit).toBaseIO
    pure (sent, child)
  let said ← child.stderr.readToEnd
  match ← child.wait with
  | 0 =>
      if let .error error := sent then throw error
      return said.trimAscii.toString
  | 2 => throw <| IO.userError s!"firth-vm ({vm}) has no `write-replacement` command, so it is an older build or not a firth-vm. Build it with {rebuild}"
  | _ => throw <| IO.userError s!"firth-vm: {said.trimAscii}"

/-- Writes a whole program file at `path`, or leaves what is there: the bytes go
to a new file in the same directory, which then takes its name. `found` is what
was there when the build started.

If nothing was, the name is made as a hard link, which fails if there is
anything by now, a link that leads nowhere included. (A file system without
hard links gets a last look and a rename.) If a built program was, it is looked
at again just before the rename, by the same path, and `replacement` makes the
new file, with permissions that let nobody do more than before. A built program
that another build put there meanwhile is replaced too: the later build wins.
Only between that look and the rename can another process's file be lost.
Returns what `replacement` said. -/
def writeProgramFile (path : System.FilePath) (found : Output) (bytes : ByteArray)
    (replacement : System.FilePath → System.FilePath → ByteArray → IO String) : IO String := do
  let changed {α : Type} : IO α := throw <| IO.userError "what is there changed during the build, so it is left as it is"
  let target := match found with
    | .built target => target
    | _ => path
  let dir : System.FilePath := match target.parent with
    | some dir => if dir.toString.isEmpty then "." else dir
    | none => "."
  let part := dir / s!".firth-build-{← IO.Process.getPID}-{← IO.monoNanosNow}.tmp"
  try
    match found with
    | .other => changed
    | .absent =>
        let write : IO Unit := do
          let file ← IO.FS.Handle.mk part .writeNew
          file.write bytes
          file.flush
        write
        match ← (IO.FS.hardLink part path).toBaseIO with
        | .ok () => IO.FS.removeFile part; return ""
        | .error (.alreadyExists ..) => changed
        | .error _ =>
            if (← outputAt path) != .absent then changed
            IO.FS.rename part path
            return ""
    | .built _ =>
        let said ← replacement part target bytes
        if (← outputAt path) != found then changed
        IO.FS.rename part target
        return said
  catch error =>
    try IO.FS.removeFile part catch _ => pure ()
    throw error

/-- The form of a world observation. What it holds is for the comparison. -/
private def expectStates (label : String) (world : Json) : IO Unit := do
  if !(hasExactly world ["states"] && ((member world "states").bind asArray?).isSome) then
    toolError s!"{label}: the `world_observation` is not an object holding a `states` array"

/-- Checks a production answer that is to be compared: its shape
(`expectProduction`), the values on its stack and its world observation. -/
def expectProductionRun (observation : Json) (worlds : Bool := false)
    (decls : Interpreter.Decls := []) : IO Unit := do
  expectProduction observation
  let label := "vm-run (production)"
  if let .error error := validateTerminalStack ((member observation "stack").getD .null) label worlds decls then
    toolError error
  expectStates label ((member observation "world_observation").getD .null)

/-- The status every executor must answer with: a run finished or trapped,
with a `stack` array, `trap` null on success and a fault name on a trap, and
the other members the comparison reads. `trace` says whether a trace was asked
for. -/
def expectRun (label : String) (observation : Json) (worlds : Bool := false)
    (decls : Interpreter.Decls := []) (trace : Bool := true) : IO Unit := do
  match member observation "status" with
  | some (.str "success") | some (.str "trap") => pure ()
  | some (.str "unsupported") => if label == "target-run" then return else
      toolError s!"{label}: status unsupported"
  | _ => toolError s!"{label}: {(member observation "error").map canonical |>.getD (canonical observation)}"
  -- The limited two show no stack where a budget ended a run without a trace.
  let ended := member observation "trap" == some (.str "fuel-exhausted") ||
    member observation "trap_subcode" == some (.str "call-depth-exceeded")
  let shown := trace || label == "reference-run" || !ended
  if shown then
    if !((member observation "stack").getD .null matches .arr _) then
      toolError s!"{label}: the answer has no `stack` array"
    -- A malformed value on the final stack is a tool failure, not a
    -- disagreement; a quotation is left for the comparison.
    if let .error error := validateTerminalStack ((member observation "stack").getD .null) label worlds decls then
      toolError error
  else if member observation "stack" != some .null then
    toolError s!"{label}: the answer has a `stack` where a budget ended a run without a trace"
  match member observation "status", member observation "trap" with
  | some (.str "success"), some .null => pure ()
  | some (.str "success"), _ => toolError s!"{label}: a successful run has a `trap` other than null"
  | _, some (.str trap) => if trap.isEmpty then toolError s!"{label}: a trap with an empty `trap`"
  | _, _ => toolError s!"{label}: a trap with no fault name in `trap`"
  -- What the comparison reads, so that a malformed answer is a tool failure
  -- rather than a disagreement: from the VM and the reference a `trace`
  -- array; from all three a `world_observation`; from the VM and the target semantics a
  -- `trap_subcode`; and the `cost` members each reports, as non-negative
  -- integers.
  let traced := trace && label != "target-run"
  if !trace && label != "target-run" && member observation "trace" != some .null then
    toolError s!"{label}: the answer has a `trace`, and none was asked for"
  if traced && !((member observation "trace").getD .null matches .arr _) then
    toolError s!"{label}: the answer has no `trace` array"
  -- Each trace event's members and charges, as `compare` reads them.
  if traced then
    let (fields, charges) := if label == "reference-run" then (referenceEventFields, ["cost"])
      else (targetEventFields, ["cost", "kernel_cost"])
    if let .error error := validateTrace (member observation "trace") fields charges label then
      toolError error
  if (member observation "world_observation").isNone then
    toolError s!"{label}: the answer has no `world_observation`"
  -- The world observation's form, `states` from all three. What it holds is
  -- for the comparison.
  let world := (member observation "world_observation").getD .null
  expectStates label world
  if (label == "target-run" || label == "vm-run" && !trace) &&
      !((member observation "live_frames").bind asInt?).any (0 ≤ ·) then
    toolError s!"{label}: the answer has no `live_frames`"
  if label == "vm-run" && trace && !((member observation "frames").getD .null matches .arr _) then
    toolError s!"{label}: the answer has no `frames` array"
  if label != "reference-run" then
    match member observation "trap_subcode" with
    | some (.str _) | some .null => pure ()
    | some _ => toolError s!"{label}: `trap_subcode` is neither a string nor null"
    | none => toolError s!"{label}: the answer has no `trap_subcode`"
  let keys := match label with
    | "reference-run" => ["steps", "total"]
    | "target-run" => ["steps", "total", "kernel", "instructions", "word_entries", "primitives"]
    | _ => ["steps", "total", "kernel"]
  let cost := (member observation "cost").getD .null
  let counted (key : String) : Bool := match (member cost key).bind asInt? with
    | some n => n ≥ 0
    | none => false
  if !(keys.all counted) then
    toolError s!"{label}: `cost` must hold non-negative integers {", ".intercalate (keys.map (s!"`{·}`"))}"

end Firth.Cli.Pipeline
