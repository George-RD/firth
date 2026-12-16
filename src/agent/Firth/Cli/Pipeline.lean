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
def imageFormatVersion : Nat := 1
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

/-- A path relative to the root, as a person would type it from where they
ran the command. -/
def Loaded.display (loaded : Loaded) (path : String) : String :=
  if loaded.rootShown.isEmpty || loaded.rootShown == "." then path
  else if loaded.rootShown.endsWith "/" then loaded.rootShown ++ path
  else loaded.rootShown ++ "/" ++ path

/-- The text of a file of the program, by its path under the root. -/
def Loaded.text? (loaded : Loaded) (path : String) : Option String :=
  ((loaded.main :: loaded.files).find? (·.path == path)).map (·.text)

private def toolError (message : String) : IO α := throw <| IO.userError message

/-- Loads `source` and its imports. The root is `root` when given, else the
source's own directory; imports may not leave it (`dec.multi-file-imports`). -/
def load (source : String) (root : Option String) : IO Loaded := do
  let sourcePath : System.FilePath := source
  if !(← sourcePath.pathExists) then toolError s!"{source}: no such file"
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
  let (main, files) ← try Firth.Agent.Sources.load rootReal relative
    catch error =>
      -- The loader names a file by its path under the root; show the root
      -- file's error once, by the path the caller gave.
      let message := toString error
      if message.startsWith (relative ++ " ") then
        toolError (source ++ (message.drop relative.length).toString)
      else toolError s!"{source}: {message}"
  pure { root := rootReal, rootShown, main, files }

/-- Parses an adapter's answer and checks it echoes the request id, as the
gate's `adapter` does. -/
def parseResponse (label requestId : String) (output : String) : IO Json := do
  -- As the gate reads an answer with Python's `json`: a repeated member is
  -- refused rather than resolved, and `2e0` is a float, never an integer.
  match Firth.Agent.rejectDuplicateMembers output with
  | .ok () => pure ()
  | .error .duplicate => toolError s!"{label}: response has a duplicate JSON member"
  | .error .malformed => toolError s!"{label}: response is not JSON"
  if let .error error := integerNumbersOnly output then toolError s!"{label}: response: {error}"
  let json ← match Json.parse output with
    | .ok json => pure json
    | .error error => toolError s!"{label}: response is not JSON ({error})"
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

/-- The `firth.elaborate.v1` response for the program: `status` is `success`
or `failure` (with `diagnostics`). -/
def elaborate (loaded : Loaded) (requestId : String) : IO Json := do
  let request := Json.mkObj ([("request_id", .str requestId)] ++ sourceMembers loaded ++
    [("language_version", .str languageVersion), ("gamma_version", .str gammaVersion)])
  let response ← runAdapter "elaborate" requestId (Firth.Agent.Elaborate.runRequest request.compress)
  match member response "status" with
  | some (.str "success") =>
      for key in ["checked_words", "erased_word_types", "kernel_programs"] do
        match (member response key).bind asArray? with
        | some (_ :: _) => pure ()
        | _ => toolError s!"elaborate: {key} is empty"
      pure response
  | some (.str "failure") => pure response
  | _ => toolError s!"elaborate: unexpected status in {response.compress}"

/-- The word names an accepted elaboration checked, in its order. -/
def wordNames (elaboration : Json) : List String :=
  (((member elaboration "checked_words").bind asArray?).getD []).filterMap fun word =>
    (member word "name").bind asStr?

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

/-- The `firth.compile.v1` response for an accepted elaboration: `status` is
`success` (with `target_program`) or `failure` (with `compile_error`). Every
word is compiled whatever the entry; the entry only selects the image's. -/
def compile (loaded : Loaded) (elaboration : Json) (entry requestId : String) : IO Json := do
  let request := Json.mkObj [("request_id", .str requestId), ("entry", .str entry),
    ("checked_words", (member elaboration "checked_words").getD .null),
    ("erased_word_types", (member elaboration "erased_word_types").getD .null),
    ("gamma_version", .str gammaVersion), ("target_version", .str targetVersion),
    ("source", Json.mkObj (sourceMembers loaded ++ [("language_version", .str languageVersion)]))]
  let response ← runAdapter "compile" requestId (Firth.Compiler.Compile.runRequest request.compress)
  match member response "status" with
  | some (.str "success") =>
      if ((member response "target_program").bind (member · "words")).isNone then
        toolError "compile: malformed target program"
      pure response
  | some (.str "failure") => pure response
  | _ => toolError s!"compile: unexpected status in {response.compress}"

private def inRange (value : Json) : Bool :=
  match asInt? value with
  | some n => portableIntMin ≤ n && n ≤ portableIntMax
  | none => false

private def literal (type : String) (value : Json) : Json :=
  Json.mkObj [("kind", .str "literal"), ("literal", Json.mkObj [("type", .str type), ("value", value)])]

/-- Port of `initial_values`: plain JSON values as portable literals. An array
is a sequence, `seq-bool` when its items are Booleans and `seq-int` when they
are integers. An empty array takes the type at its position in `types` when
that is `seq-bool`, and is `seq-int` otherwise. -/
def initialValues (values : Json) (types : List String := []) (label := "initial stack") :
    Except String (List Json) := do
  let some items := asArray? values | .error s!"{label}: expected a JSON array"
  let mut encoded : List Json := []
  for (value, index) in items.zipIdx do
    let kind ← match value with
      | .bool _ => pure "bool"
      | .arr elements =>
          let elements := elements.toList
          if !elements.isEmpty && elements.all (· matches .bool _) then pure "seq-bool"
          else if elements.all inRange then
            pure (if elements.isEmpty && types[index]? == some "seq-bool" then "seq-bool" else "seq-int")
          else .error s!"{label}: use booleans, signed 64-bit integers, or arrays of one of those"
      | value =>
          if inRange value then pure "int"
          else .error s!"{label}: use booleans, signed 64-bit integers, or arrays of one of those"
    encoded := encoded ++ [literal kind value]
  pure encoded

/-- The literal type at each position of an encoded stack (`literal_types`). -/
def literalTypes (stack : List Json) : List String :=
  stack.map fun value => (((member value "literal").bind (member · "type")).bind asStr?).getD ""

/-- A boundary item as a stack effect writes its type (`firth_type`). -/
def firthType (item : Json) : String :=
  match member item "kind", (member item "name").bind asStr? with
  | some (.str "base"), some name =>
      match member item "usage" with
      | some (.str "many") => name
      | some usage => name ++ "^" ++ ((asStr? usage).getD (canonical usage))
      | none => name ++ "^null"
  | some (.str "quotation"), _ => "a quotation"
  | _, _ => canonical item

private def base (name : String) : Json :=
  Json.mkObj [("kind", .str "base"), ("name", .str name), ("usage", .str "many")]

/-- Port of `validate_initial_stack`: the inputs against the entry word's
erased input boundary. Returns the stack with an empty array retyped as
`Seq Bool` where the entry declares one there. -/
def validateInitialStack (elaboration : Json) (entry : String) (stack : List Json) :
    Except String (List Json) := do
  let types := (((member elaboration "erased_word_types").bind asArray?).getD []).filter
    fun item => member item "word" == some (.str entry)
  let [declared] := types | .error s!"entry {entry}: missing or ambiguous checked type"
  let boundary := ((member declared "type").bind (member · "input")).getD .null
  let items := ((member boundary "items").bind asArray?).getD []
  let closed := member boundary "row" == some .null
  if stack.length < items.length || (closed && stack.length != items.length) then
    .error s!"entry {entry}: initial stack does not match its declared input count"
  let start := stack.length - items.length
  let mut result : List Json := stack.take start
  for (expected, value) in items.zip (stack.drop start) do
    let lit := (member value "literal").getD .null
    let mut type := ((member lit "type").bind asStr?).getD ""
    let mut value := value
    if expected == base "Seq Bool" && type == "seq-int" && member lit "value" == some (.arr #[]) then
      type := "seq-bool"
      value := literal "seq-bool" (.arr #[])
    let actual := match type with
      | "int" => "Int" | "bool" => "Bool" | "seq-int" => "Seq Int" | "seq-bool" => "Seq Bool"
      | other => other
    if expected != base actual then
      .error s!"entry {entry}: initial stack type mismatch; the input is declared as `{firthType expected}`, but the case gives `{actual}`"
    result := result ++ [value]
  pure result

/-- The `firth.vm-run.v1` request, which the target semantics also takes. -/
def vmRequest (compiled : Json) (stack : List Json) (fuel : Nat) (requestId : String) : String :=
  (Json.mkObj [("request_id", .str requestId),
    ("target_program", (member compiled "target_program").getD .null),
    ("initial_stack", .arr stack.toArray),
    ("image", Json.mkObj [("image_version", (imageFormatVersion : Json)),
      ("gamma_version", (targetGammaVersion : Json))]),
    ("gamma_version", .str gammaVersion), ("fuel", (fuel : Json))]).compress

/-- How long `firth` waits for the VM to answer one request, as the gate's
`timeout=60`. -/
def vmTimeoutMs : Nat := 60000

/-- The most bytes read from the VM's standard output, and from its standard
error. A larger answer is a tool failure. -/
def vmOutputLimit : Nat := 64 * 1024 * 1024

/-- Reads `handle` to its end, or stops with `none` once more than `limit`
bytes have come. -/
partial def readCapped (handle : IO.FS.Handle) (limit : Nat) (read : ByteArray := .empty) :
    IO (Option ByteArray) := do
  let chunk ← handle.read 65536
  if chunk.isEmpty then return some read
  if read.size + chunk.size > limit then return none
  readCapped handle limit (read ++ chunk)

/-- Runs `firth-vm vm-run` on one request and returns its observation. The
VM is the one process `firth` starts; its exit status, and the request id it
echoes, are checked as the gate checks them.

One deadline (`timeoutMs`, from the start) covers writing the request, the
VM's run and reading its answer to its end, each done on its own task while
this one watches the clock. On the deadline the VM's process group is killed
(it is started in a new one) and the command reports the VM as stopped,
without waiting for the tasks. Once the VM itself has exited, Lean's process
API can no longer signal its group, so a process it left behind that holds
its pipes keeps the answer unread until the deadline, and may outlive the
command. -/
def runVm (vm : String) (request requestId : String) (timeoutMs : Nat := vmTimeoutMs)
    (outputLimit : Nat := vmOutputLimit) : IO Json := do
  let config : IO.Process.SpawnArgs :=
    { cmd := vm, args := #["vm-run"], stdin := .piped, stdout := .piped, stderr := .piped, setsid := true }
  let started ← IO.monoMsNow
  let child ← try IO.Process.spawn config
    catch error => toolError s!"firth-vm: cannot start {vm}: {error}"
  let (stdin, child) ← child.takeStdin
  -- The writer owns the only reference to `stdin`; the handle is released,
  -- and the VM sees the end of its input, when the writer finishes.
  let writer ← IO.asTask (do stdin.putStr request; stdin.flush) .dedicated
  let stdout ← IO.asTask (readCapped child.stdout outputLimit) .dedicated
  let stderr ← IO.asTask (readCapped child.stderr outputLimit) .dedicated
  let stopGroup : IO Unit := try child.kill catch _ => pure ()
  let mut code? : Option UInt32 := none
  repeat
    if code?.isNone then
      code? ← child.tryWait
    let mut overflow := false
    for task in [stdout, stderr] do
      if ← IO.hasFinished task then
        if let .ok none := task.get then overflow := true
    if overflow then
      stopGroup
      toolError s!"firth-vm: the answer is larger than {outputLimit} bytes; the VM was stopped"
    if code?.isSome && (← IO.hasFinished writer) && (← IO.hasFinished stdout) && (← IO.hasFinished stderr) then
      break
    if (← IO.monoMsNow) - started ≥ timeoutMs then
      stopGroup
      toolError s!"firth-vm: no answer within {timeoutMs / 1000} s; the VM was stopped"
    IO.sleep 5
  let code := code?.getD 0
  let text (task : Task (Except IO.Error (Option ByteArray))) : IO String := do
    let some bytes ← IO.ofExcept task.get | toolError "firth-vm: the answer is too large"
    match String.fromUTF8? bytes with
    | some text => pure text
    | none => toolError "firth-vm: the answer is not UTF-8"
  let output ← text stdout
  let errors ← text stderr
  if code != 0 then
    let detail := ((if errors.trimAscii.isEmpty then output else errors).trimAscii.toString.splitOn "\n").getLast!
    toolError s!"firth-vm: exit {code}: {detail}"
  if let .error error := writer.get then
    toolError s!"firth-vm: the request could not be written: {error}"
  parseResponse "vm-run" requestId output

/-- Runs the Lean target semantics on the request the VM ran. -/
def runTarget (request requestId : String) : IO Json :=
  runAdapter "target-run" requestId (Firth.Compiler.TargetRun.runRequest request)

/-- Runs the reference interpreter on the entry word's checked body. -/
def runReference (dictionary : Json) (entry : String) (stack : List Json) (fuel : Nat)
    (requestId : String) : IO Json := do
  let some word := member dictionary entry | toolError s!"entry: unknown checked word {entry}"
  let kernel := word.setObjVal! "gamma_version" (.str gammaVersion)
  let request := Json.mkObj [("request_id", .str requestId), ("checked_kernel", kernel),
    ("initial_stack", .arr stack.toArray), ("dictionary", dictionary),
    ("gamma_version", .str gammaVersion), ("fuel", (fuel : Json))]
  runAdapter "reference-run" requestId (Firth.ReferenceRun.runRequest request.compress)

/-- The status every executor must answer with: a run finished or trapped,
with a `stack` array, `trap` null on success and a fault name on a trap. -/
def expectRun (label : String) (observation : Json) : IO Unit := do
  match member observation "status" with
  | some (.str "success") | some (.str "trap") => pure ()
  | some (.str "unsupported") => if label == "target-run" then return else
      toolError s!"{label}: status unsupported"
  | _ => toolError s!"{label}: {(member observation "error").map canonical |>.getD (canonical observation)}"
  if !((member observation "stack").getD .null matches .arr _) then
    toolError s!"{label}: the answer has no `stack` array"
  match member observation "status", member observation "trap" with
  | some (.str "success"), some .null => pure ()
  | some (.str "success"), _ => toolError s!"{label}: a successful run has a `trap` other than null"
  | _, some (.str trap) => if trap.isEmpty then toolError s!"{label}: a trap with an empty `trap`"
  | _, _ => toolError s!"{label}: a trap with no fault name in `trap`"

end Firth.Cli.Pipeline
