import Std.Data.HashSet
import Lean.Data.Json
import agent.Firth.Agent.JsonMembers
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
    {"source": "refused/send.firth", "entry": "main", "stack": [],
     "expect_error": "firth.compile.unsupported-primitive"}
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
case is named by its source, entry and stack, with its index added when that
name is already taken, by another case's `name` or an earlier unnamed case), `source` (unless the file gives one) and `fuel` (default
100,000, at most 1,000,000), and exactly one expected outcome:

* `expect`: the final stack, bottom to top. Compared as typed values, so
  `true` never matches `1`; an empty array takes the type the run returned.
* `expect_trap`: the name of the fault every executor must stop with, such as
  `primitive-fault`. `fuel-exhausted` is not accepted: exhaustion is never a
  result.
* `expect_error`: the diagnostic code the checker or the compiler must refuse
  the program with, such as `firth.type.branch-mismatch`. It passes when one
  of the refusal's diagnostics has exactly that code.

Unknown and duplicate members are refused, as is a case with no expected
outcome or with two, a number with a fraction or an exponent, a stack or
expected stack that is not booleans, signed 64-bit integers, arrays of one of
those, strings or `{"bytes": [...]}` (a Text), and a file over 1 MiB. Each of these makes the whole file malformed, so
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
  deriving Inhabited

/-- One case, with its source path resolved against the case file. -/
structure Case where
  name : String
  /-- The source file, as a path from the current directory. -/
  source : String
  entry : String
  stack : Json
  fuel : Nat
  expect : Expectation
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

/-- Decodes one case. -/
private def decodeCase (dir : String) (defaultSource : Option String) (legacy : Bool)
    (label : String) (value : Json) : Except String (Case × Bool) := do
  if legacy then
    if !hasExactly value ["name", "entry", "stack", "expected_stack"] then
      fail s!"{label}: expected exactly entry, expected_stack, name, stack"
  else
    onlyMembers label value
      ["name", "source", "entry", "stack", "fuel", "expect", "expect_trap", "expect_error"]
  let some entry ← str s!"{label}.entry" (member value "entry") | fail s!"{label}: missing `entry`"
  let some stack := member value "stack" | fail s!"{label}: missing `stack`"
  if !(stack matches .arr _) then fail s!"{label}.stack: expected an array, bottom to top"
  if let .error error := Firth.Cli.Pipeline.initialValues stack [] s!"{label}.stack" then fail error
  if let .error error := Firth.Cli.Pipeline.checkStartingCount stack s!"{label}.stack" then fail error
  let source ← match ← str s!"{label}.source" (member value "source"), defaultSource with
    | some path, _ => join dir path
    | none, some path => pure path
    | none, none => fail s!"{label}: missing `source`, and the file gives no default"
  let fuelInt : Option Int := (member value "fuel").bind asInt?
  let fuel : Nat ← match member value "fuel", fuelInt with
    | none, _ => pure defaultFuel
    | some _, some n =>
        if 0 ≤ n && n.toNat ≤ maxFuel then pure n.toNat
        else fail s!"{label}.fuel: expected an integer from 0 to {maxFuel}"
    | some _, none => fail s!"{label}.fuel: expected an integer from 0 to {maxFuel}"
  let outcomes := (if legacy then ["expected_stack"] else ["expect", "expect_trap", "expect_error"]).filter
    fun key => (member value key).isSome
  let expect ← match outcomes with
    | ["expect"] | ["expected_stack"] =>
        let values := (member value outcomes.head!).getD .null
        if !(values matches .arr _) then fail s!"{label}.{outcomes.head!}: expected an array, bottom to top"
        if let .error error := Firth.Cli.Pipeline.initialValues values [] s!"{label}.{outcomes.head!}" then
          fail error
        pure (.stack values)
    | ["expect_trap"] =>
        let some code ← str s!"{label}.expect_trap" (member value "expect_trap")
          | fail s!"{label}.expect_trap: expected a fault name"
        if code == "fuel-exhausted" then
          fail s!"{label}.expect_trap: fuel exhaustion is inconclusive, so it cannot be an expected result"
        pure (.trap code)
    | ["expect_error"] =>
        let some code ← str s!"{label}.expect_error" (member value "expect_error")
          | fail s!"{label}.expect_error: expected a diagnostic code"
        pure (.refusal code)
    | [] => fail s!"{label}: give exactly one of `expect`, `expect_trap` or `expect_error`"
    | _ => fail s!"{label}: give only one of `expect`, `expect_trap` or `expect_error`"
  let (name, generated) ← match ← str s!"{label}.name" (member value "name") with
    | some name => pure (name, false)
    | none => pure (s!"{source.take 256} {entry.take 256} {(Firth.Cli.Pipeline.printable stack.compress).take 256}", true)
  pure ({ name, source, entry, stack, fuel, expect }, generated)

/-- Decodes a case file's text. `dir` is the case file's directory, as a path
from the current directory. -/
def decode (dir text : String) : Except String Suite := do
  if text.utf8ByteSize > maxCaseFileBytes then
    fail s!"case file: larger than {maxCaseFileBytes} bytes; split it into several case files"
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
    decoded := decoded.push (← decodeCase dir defaultSource legacy s!"cases[{index}]" item)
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
