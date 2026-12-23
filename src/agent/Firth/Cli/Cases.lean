import Std.Data.HashSet
import Lean.Data.Json
import agent.Firth.Agent.JsonMembers
import agent.Firth.Agent.WorldJson
import agent.Firth.Cli.Compare
import agent.Firth.Cli.Pipeline

/-!
The case file `firth test` reads (`firth.cases.v1`).

A case file is JSON, written by hand and kept beside the program it tests:

```json
{
  "schema": "firth.cases.v1",
  "source": "factorial.firth",
  "cases": [
    {"entry": "fact", "stack": [5], "expect": [120]},
    {"name": "zero divisor", "source": "division.firth", "entry": "divmod",
     "stack": [7, 0], "expect_trap": "primitive-fault"},
    {"source": "refused/drop-world.firth", "world": {},
     "expect_error": "firth.linearity.unconsumed-resource"},
    {"source": "wc.firth", "world": {"stdin": "a b\nc"},
     "expect_world": {"stdout": "1 3 5\n", "stdin_rest": ""}}
  ]
}
```

Top-level members: `schema` (required), `cases` (required, at least one),
`source` (the default source of every case), `root` (the source root that
imports resolve under; default: the case file's directory) and `comment`
(ignored). Paths are relative to the case file's directory as named: a
symlinked case file is not followed (only the earlier `firth.tests.v1` format
resolves it, as `firth_run.py` does).

A case has `entry` and `stack` (bottom to top, as `firth run --stack`), an
optional `name` (unique in the file, with no control characters or line separators; without one, the
case is named by its source, entry and stack or world, at most 256 characters of
each, with its index added when that name is already taken, by another case's
`name` or an earlier unnamed case), `source` (unless the file gives one) and `fuel` (default
100,000, at most 1,000,000,000; two of the executors stop at 1,000,000 steps,
`dec.firth-test-executors`), and exactly one expected outcome:

* `expect`: the final stack, bottom to top. Compared as typed values, so
  `true` never matches `1`; an empty array takes the type the run returned.
* `expect_trap`: the name of the fault every executor must stop with, such as
  `primitive-fault`. `fuel-exhausted` is not accepted: exhaustion is never a
  result.
* `expect_error`: the diagnostic code the checker or the compiler must refuse
  the program with, such as `firth.type.branch-mismatch`. It passes when one
  of the refusal's diagnostics has exactly that code.

A case for a program, a word that takes the `World`, has `world` in place of
`stack`, and `entry` may be left out, for `main`. `world` says what the
program finds: `stdin`, `args` (an array) and `files`, each empty when left
out. `files` is an array, in strictly increasing bytewise order of the names,
of `{"name": ..., "contents": ...}`, or `{"name": ..., "unreadable": true}`
for one that cannot be read; `"writable": false` marks one that cannot be
written. Every name, argument and content is a string, or `{"bytes": [...]}`
for bytes that are not UTF-8. `stdin`, a file's `contents`, and `stdout`,
`stderr` and `stdin_rest` below may instead be `{"file": "<path>"}`, the bytes of
a file beside the case file, which is read when the case runs. The outcome is one
of:

* `expect_world`: what the program leaves: `stdout`, `stderr`, `status` (its
  exit status), `files` (all of them, as in `world`) and `stdin_rest` (the
  input it did not read). A member left out is what a program that does
  nothing leaves: no output, status 0, the files it was given, and all of the
  input unread. So leaving one out never weakens the check.
* `expect_trap`, as above, with an optional `expect_world` for what the
  program had done by then (without a `status`, which a fault has none of).
  Without one, that is not checked, and the case's `ok` line shows it.
* `expect_error`, as above.

Unknown and duplicate members are refused, as is a case with no expected
outcome or with two, a number with a fraction or an exponent, a stack or
expected stack that is not booleans, signed 64-bit integers, strings,
`{"bytes": [...]}` (a Text), `null` (the value of Unit) or arrays of values of
one type, arrays among them, and a file over 1 MiB. Each of these makes the whole file malformed, so
no case runs. The earlier suite format `firth.tests.v1` (`source`,
and cases with `name`, `entry`, `stack`, `expected_stack`) is read too, each
case meaning `expect`.
-/

namespace Firth.Cli.Cases

open Lean
open Firth.Cli.Compare

/-- What a case expects. -/
inductive Expectation where
  | stack (values : Json)
  | trap (code : String)
  | refusal (code : String)
  /-- The state a program leaves the world in, and its exit status. -/
  | world (state : Firth.World.State) (status : Nat)
  /-- A fault, and the state the program had left the world in by then. -/
  | trapWorld (code : String) (state : Firth.World.State)
  deriving Inhabited

/-- One case, with its source path resolved against the case file. -/
structure Case where
  name : String
  /-- The source file, as a path from the current directory. -/
  source : String
  entry : String
  stack : Json
  /-- The world the entry is run over; `none` for a case with a stack. -/
  world : Option Firth.World.State
  fuel : Nat
  expect : Expectation
  /-- The case as its file gives it, if it names files beside it, with their
  paths resolved. `world` and `expect` then have an empty text for each until
  `withFiles` reads them, so that only the case that runs holds its files. -/
  pending : Option Json := none
  deriving Inhabited

/-- A case file: its cases and the source root, as a path from the current
directory. -/
structure Suite where
  root : String
  cases : List Case

/-- The largest case file read, in bytes, as `tools/loop/firth_run.py`'s
`MAX_SUITE_BYTES`. Its 128-case and 256-value limits are not kept: the corpus
case file has more than 128 cases, and a starting stack of more than 4096
values (the VM's limit, `Pipeline.maxStartingValues`) makes the case file
malformed. -/
def maxCaseFileBytes : Nat := 1024 * 1024

def tooLargeAdvice : String :=
  "split it into several case files, or give a long input as {\"file\": \"<path>\"}"

private def fail (message : String) : Except String α := .error message

/-- Joins a path relative to `dir`; absolute paths are refused. -/
def join (dir path : String) : Except String String :=
  if path.startsWith "/" then fail s!"{path}: absolute paths are not accepted; give a path relative to the case file"
  else if dir.isEmpty || dir == "." then pure path
  else if dir.endsWith "/" then pure (dir ++ path)
  else pure (dir ++ "/" ++ path)

private def str (label : String) (value : Option Json) : Except String (Option String) :=
  match value with
  | none => pure none
  | some (.str text) =>
      -- A control character or line separator (a newline, say) in a name
      -- could forge a result line, so none is accepted: C0, DEL, C1 (U+0080
      -- to U+009F, NEL among them) and the line and paragraph separators
      -- U+2028 and U+2029. That is every separator Python's `splitlines`
      -- knows. A name made up from a case, and the values `firth test`
      -- prints, escape the ones a JSON string can hold
      -- (`Pipeline.printable`).
      if text.trimAscii.isEmpty || text.toList.any (fun c =>
          c.toNat < 32 || (127 ≤ c.toNat && c.toNat ≤ 0x9F) || c.toNat == 0x2028 || c.toNat == 0x2029) then
        fail s!"{label}: expected a non-empty string with no control characters or line separators"
      else pure (some text)
  | some _ => fail s!"{label}: expected a non-empty string with no control characters or line separators"

private def onlyMembers (label : String) (value : Json) (allowed : List String) : Except String Unit := do
  if !(value matches .obj _) then fail s!"{label}: expected an object"
  for name in memberNames value do
    if !allowed.contains name then fail s!"{label}: unknown member `{name}`"

private def noWorld : Firth.World.State :=
  { stdin := [], args := [], files := [], stdout := .ofBytes [], stderr := .ofBytes [] }

/-- `value` with each member of `defaults` it leaves out, and nothing outside
`allowed`. -/
private def filled (label : String) (value defaults : Json) (allowed : List String) :
    Except String Json := do
  onlyMembers label value allowed
  pure (((defaults.getObj?.toOption.map (·.toList)).getD []).foldl (fun out (key, default) =>
    if (member out key).isSome then out else out.setObjVal! key default) value)

/-- Decodes a case's `world`. -/
private def decodeWorld (label : String) (value : Json) : Except String Firth.World.State := do
  Firth.Agent.decodeWorldJson label
    (← filled label value (Firth.Agent.worldJson noWorld) ["stdin", "args", "files"])

/-- Decodes an `expect_world` against the world the case starts from: the
state to be left and the status. -/
private def decodeExpectedWorld (label : String) (start : Firth.World.State) (withStatus : Bool)
    (value : Json) : Except String (Firth.World.State × Nat) := do
  onlyMembers label value
    (["stdout", "stderr", "files", "stdin_rest"] ++ if withStatus then ["status"] else [])
  let status ← match member value "status" with
    | none => pure 0
    | some given =>
        let n := (asInt? given).getD (-1)
        if 0 ≤ n && n ≤ 63 then pure n.toNat
        else fail s!"{label}.status: expected an integer from 0 to 63"
  let text (key : String) (default : List UInt8) : Except String (List UInt8) :=
    match member value key with
    | none => pure default
    | some given => Firth.Agent.decodeTextJson s!"{label}.{key}" given
  let files ← match member value "files" with
    | none => pure start.files
    | some files => do
        let state ← Firth.Agent.decodeWorldJson label
          ((Firth.Agent.worldJson noWorld).setObjVal! "files" files)
        pure state.files
  let stdout ← text "stdout" []
  let stderr ← text "stderr" []
  let stdin ← text "stdin_rest" start.stdin
  pure ({ start with stdin := stdin, files := files, stdout := stdout, stderr := stderr }, status)

/-- Decodes one case. `written` is the case as its file has it, for the name of one
that has none. -/
private def decodeCase (dir : String) (defaultSource : Option String) (legacy : Bool)
    (label : String) (value written : Json) : Except String (Case × Bool) := do
  if legacy then
    if !hasExactly value ["name", "entry", "stack", "expected_stack"] then
      fail s!"{label}: expected exactly entry, expected_stack, name, stack"
  else
    onlyMembers label value
      ["name", "source", "entry", "stack", "world", "fuel", "expect", "expect_world", "expect_trap",
       "expect_error"]
  let world ← match member value "world" with
    | none => pure none
    | some world => some <$> decodeWorld s!"{label}.world" world
  let entry ← match ← str s!"{label}.entry" (member value "entry"), world with
    | some entry, _ => pure entry
    | none, some _ => pure "main"
    | none, none => fail s!"{label}: missing `entry`"
  let stack ← match member value "stack", world with
    | some _, some _ => fail s!"{label}: give `stack` or `world`, not both: a program starts with the World alone"
    | some stack, none => pure stack
    | none, some _ => pure (.arr #[])
    | none, none => fail s!"{label}: missing `stack` (or `world`, for a program that takes the World)"
  if !(stack matches .arr _) then fail s!"{label}.stack: expected an array, bottom to top"
  if let .error error := Firth.Cli.Pipeline.checkValues stack s!"{label}.stack" then fail error
  if let .error error := Firth.Cli.Pipeline.checkStartingCount stack s!"{label}.stack" then fail error
  let source ← match ← str s!"{label}.source" (member value "source"), defaultSource with
    | some path, _ => join dir path
    | none, some path => pure path
    | none, none => fail s!"{label}: missing `source`, and the file gives no default"
  let fuelInt : Option Int := (member value "fuel").bind asInt?
  let fuel : Nat ← match member value "fuel", fuelInt with
    | none, _ => pure defaultFuel
    | some _, some n =>
        if 0 ≤ n && n.toNat ≤ maxCaseFuel then pure n.toNat
        else fail s!"{label}.fuel: expected an integer from 0 to {maxCaseFuel}"
    | some _, none => fail s!"{label}.fuel: expected an integer from 0 to {maxCaseFuel}"
  let expectWorld := member value "expect_world"
  if world.isNone && expectWorld.isSome then
    fail s!"{label}: `expect_world` needs a `world`; what a case with a `stack` returns is its `expect`"
  if world.isSome && (member value "expect").isSome then
    fail s!"{label}: `expect` needs a `stack`; what a case with a `world` leaves is its `expect_world`"
  let outcomes := (if legacy then ["expected_stack"] else ["expect", "expect_trap", "expect_error"]).filter
    fun key => (member value key).isSome
  let expect ← match outcomes with
    | [] =>
        match world, expectWorld with
        | some start, some expected =>
            let (state, status) ← decodeExpectedWorld s!"{label}.expect_world" start true expected
            pure (.world state status)
        | some _, none => fail s!"{label}: give `expect_world`, `expect_trap` or `expect_error`"
        | none, _ => fail s!"{label}: give exactly one of `expect`, `expect_trap` or `expect_error`"
    | ["expect"] | ["expected_stack"] =>
        let values := (member value outcomes.head!).getD .null
        if !(values matches .arr _) then fail s!"{label}.{outcomes.head!}: expected an array, bottom to top"
        if let .error error := Firth.Cli.Pipeline.checkValues values s!"{label}.{outcomes.head!}" then
          fail error
        pure (.stack values)
    | ["expect_trap"] =>
        let some code ← str s!"{label}.expect_trap" (member value "expect_trap")
          | fail s!"{label}.expect_trap: expected a fault name"
        if code == "fuel-exhausted" then
          fail s!"{label}.expect_trap: fuel exhaustion is inconclusive, so it cannot be an expected result"
        match world, expectWorld with
        | some start, some expected =>
            let (state, _) ← decodeExpectedWorld s!"{label}.expect_world" start false expected
            pure (.trapWorld code state)
        | _, _ => pure (.trap code)
    | ["expect_error"] =>
        let some code ← str s!"{label}.expect_error" (member value "expect_error")
          | fail s!"{label}.expect_error: expected a diagnostic code"
        if expectWorld.isSome then
          fail s!"{label}: a refused program does not run, so `expect_error` has no `expect_world`"
        pure (.refusal code)
    | _ => fail s!"{label}: give only one of `expect`, `expect_trap` or `expect_error`"
  let shown := (member written "world").getD stack
  let (name, generated) ← match ← str s!"{label}.name" (member value "name") with
    | some name => pure (name, false)
    | none => pure (s!"{source.take 256} {entry.take 256} {(Firth.Cli.Pipeline.printable shown.compress).take 256}", true)
  pure ({ name, source, entry, stack, world, fuel, expect }, generated)

/-- The members of a `world` or an `expect_world` that hold bytes a file beside
the case file can give, as `{"file": "<path>"}`; `contents` of each of its files
is the other place. -/
private def textMembers : List String := ["stdin", "stdout", "stderr", "stdin_rest"]

/-- A case with `read label path` in place of each `{"file": path}`. -/
private def mapFiles {m : Type → Type} [Monad m] (read : String → String → m Json)
    (label : String) (case : Json) : m Json := do
  let at' (label : String) (object : Json) (key : String) : m Json := do
    match (member object key).filter (hasExactly · ["file"]) |>.bind (member · "file") |>.bind asStr? with
    | some path => pure (object.setObjVal! key (← read s!"{label}.{key}" path))
    | none => pure object
  let mut case := case
  for key in ["world", "expect_world"] do
    if let some world := member case key then
      if world matches .obj _ then
        let mut world := world
        for name in textMembers do
          world ← at' s!"{label}.{key}" world name
        if let some (.arr files) := member world "files" then
          let files ← files.zipIdx.mapM fun (file, index) => match file with
            | .obj _ => at' s!"{label}.{key}.files[{index}]" file "contents"
            | _ => pure file
          world := world.setObjVal! "files" (.arr files)
        case := case.setObjVal! key world
  pure case

/-- The files a case names beside its case file, each as often as it does. -/
def Case.fileNames (case : Case) : List String :=
  match case.pending with
  | none => []
  | some item => ((mapFiles (m := StateM (List String)) (fun _ path => do
      modify (path :: ·); pure .null) "" item).run []).2.reverse

/-- The case with the contents of the files it names, which `read` gives. -/
def Case.withFiles (case : Case) (read : String → IO ByteArray) : IO Case := do
  let some item := case.pending | pure case
  let item ← mapFiles (fun _ path => do pure (Firth.Agent.textJson (← read path).toList)) "" item
  let item := item.setObjVal! "name" (.str "case")
  match decodeCase "" (some case.source) false "case" item item with
  | .ok (decoded, _) => pure { case with world := decoded.world, expect := decoded.expect, pending := none }
  | .error error => throw (IO.userError error)

/-- Decodes a case, with the files it names left for `Case.withFiles`. -/
private def decodeItem (dir : String) (defaultSource : Option String) (legacy : Bool)
    (label : String) (item : Json) : Except String (Case × Bool) := do
  let blank ← mapFiles (fun _ _ => pure (.str "")) label item
  if blank == item then return ← decodeCase dir defaultSource legacy label item item
  let resolved ← mapFiles (fun label path => do
    let some path ← str label (some (.str path)) | fail s!"{label}: expected a path"
    pure (Json.mkObj [("file", .str (← (join dir path).mapError (s!"{label}: " ++ ·)))])) label item
  let (case, generated) ← decodeCase dir defaultSource legacy label blank item
  pure ({ case with pending := some resolved }, generated)

/-- Decodes a case file's text. `dir` is the case file's directory, as a path
from the current directory. -/
def decode (dir text : String) : Except String Suite := do
  if text.utf8ByteSize > maxCaseFileBytes then
    fail s!"case file: larger than {maxCaseFileBytes} bytes; {tooLargeAdvice}"
  match Firth.Agent.rejectDuplicateMembers text with
  | .ok () => pure ()
  | .error .duplicate => fail "case file: duplicate JSON member"
  | .error .malformed => fail "case file: not valid JSON"
  if let .error error := integerNumbersOnly text then fail s!"case file: {error}"
  let json ← match Json.parse text with
    | .ok json => pure json
    | .error error => fail s!"case file: not valid JSON ({error})"
  let schema := (member json "schema").bind asStr?
  let legacy := schema == some "firth.tests.v1"
  if !legacy && schema != some "firth.cases.v1" then
    fail "case file: `schema` must be \"firth.cases.v1\" (or the earlier \"firth.tests.v1\")"
  if legacy then
    if !hasExactly json ["schema", "source", "cases"] then
      fail "case file: a firth.tests.v1 suite has exactly cases, schema, source"
  else onlyMembers "case file" json ["schema", "comment", "root", "source", "cases"]
  if let some comment := member json "comment" then
    if !(comment matches .str _) then fail "case file.comment: expected a string"
  let defaultSource ← match ← str "case file.source" (member json "source") with
    | some path => some <$> join dir path
    | none => pure none
  -- A `firth.tests.v1` suite resolved imports under its source's directory.
  let legacyRoot := (defaultSource.bind fun path =>
    (System.FilePath.parent path).map (·.toString)).getD (if dir.isEmpty then "." else dir)
  let root ← match ← str "case file.root" (member json "root") with
    | some path => join dir path
    | none => pure (if legacy then legacyRoot else if dir.isEmpty then "." else dir)
  let some items := (member json "cases").bind asArray? | fail "case file: `cases` must be an array"
  if items.isEmpty then fail "case file: `cases` is empty"
  let mut decoded : Array (Case × Bool) := #[]
  for (item, index) in items.zipIdx do
    decoded := decoded.push (← decodeItem dir defaultSource legacy s!"cases[{index}]" item)
  -- A name the file gives twice is an error in the file. The names it gives
  -- are reserved first, so a name made up from a case never takes one; a
  -- made-up name already taken is made unique with the case's index, then
  -- with a count.
  let mut taken : Std.HashSet String := {}
  for ((case, generated), index) in decoded.toList.zipIdx do
    if !generated then
      if taken.contains case.name then fail s!"cases[{index}]: duplicate case name `{case.name}`"
      taken := taken.insert case.name
  let mut cases : Array Case := #[]
  for ((case, generated), index) in decoded.toList.zipIdx do
    if !generated then
      cases := cases.push case
    else
      -- At most `decoded.size + 1` candidates: `taken` holds at most one name
      -- per case, and the candidates are distinct, so one of them is free
      -- and the loop is bounded by the case count.
      let candidate (count : Nat) : String :=
        if count == 0 then case.name
        else if count == 1 then s!"{case.name} (cases[{index}])"
        else s!"{case.name} (cases[{index}], {count})"
      let mut name := case.name
      for count in [0:decoded.size + 1] do
        name := candidate count
        if !taken.contains name then break
      taken := taken.insert name
      cases := cases.push { case with name }
  pure { root, cases := cases.toList }

end Firth.Cli.Cases
