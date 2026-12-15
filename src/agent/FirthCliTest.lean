import agent.Firth.Cli.Main

/-!
Tests of the `firth` command (`lake exe firthCliTest`, after `lake build firth`
and a build of the Rust VM).

Every expected text and exit status below is written by hand: the caret
columns were counted character by character from the fixture lines (each `ρ`
is one character but two bytes), and the expected stacks come from the
programs' own definitions (5! = 120). Planted bugs, each of which must be
rejected:

* `src/agent/cli-fixtures/planted.cases.json`: a wrong expected stack, a
  Boolean expected where the program returns an Int, a wrong refusal code, an
  expected refusal of a program that compiles, and a wrong fault. Each must be
  a failed case, and the file must exit with status 3.
* A VM whose final stack is perturbed (a shell wrapper around the real VM):
  `firth test` must report a disagreement, print each executor's result and
  exit with status 4, while the real VM passes the same case.
* Perturbed observations given to `Compare.classify` directly: a changed
  reference cost and a changed target trap must each be a disagreement.
-/

open Lean
open Firth.Cli
open Firth.Cli.Compare

private def failures : IO (IO.Ref Nat) := IO.mkRef 0

private def expectThat (counter : IO.Ref Nat) (name : String) (ok : Bool) (detail : String := "") :
    IO Unit := do
  if ok then IO.println s!"ok   {name}"
  else
    counter.modify (· + 1)
    IO.println s!"FAIL {name}{if detail.isEmpty then "" else "\n" ++ detail}"

private def checkoutRoot : IO System.FilePath := do
  let some root ← checkout | throw <| IO.userError "cannot locate the checkout"
  pure root

structure Ran where
  status : UInt32
  stdout : String
  stderr : String

private def firth (args : List String) : IO Ran := do
  let root ← checkoutRoot
  let output ← IO.Process.output
    { cmd := (root / ".lake" / "build" / "bin" / "firth").toString, args := args.toArray,
      cwd := root }
  pure { status := output.exitCode, stdout := output.stdout, stderr := output.stderr }

private def expectRun (counter : IO.Ref Nat) (name : String) (args : List String)
    (status : UInt32) (stdout : Option String := none) (stderr : Option String := none) :
    IO Ran := do
  let ran ← firth args
  expectThat counter s!"{name}: exit status {status}" (ran.status == status)
    s!"  got {ran.status}\n  stdout: {ran.stdout}\n  stderr: {ran.stderr}"
  if let some text := stdout then
    expectThat counter s!"{name}: stdout" (ran.stdout == text)
      s!"--- expected\n{text}--- got\n{ran.stdout}---"
  if let some text := stderr then
    expectThat counter s!"{name}: stderr" (ran.stderr == text)
      s!"--- expected\n{text}--- got\n{ran.stderr}---"
  pure ran

private def lines (items : List String) : String := String.join (items.map (· ++ "\n"))

/-- Readable diagnostics, exact text. -/
private def diagnosticTexts (counter : IO.Ref Nat) : IO Unit := do
  let _ ← expectRun counter "check type error" ["check", "src/agent/cli-fixtures/type-error.firth"] 1
    (stdout := some (lines [
      "src/agent/cli-fixtures/type-error.firth:3:12: error: `prim +` in `count-positive` takes Int, Int, bottom to top, but here it gets, bottom to top, the input `n` (Int) and the result of `prim >` (Bool).",
      " 3 |   0 prim > prim + ;",
      "   |            ^^^^^^",
      "  word: count-positive",
      "  expected: .. Int Int",
      "  actual: ρ Int Bool",
      "  hint: The top value, the result of `prim >` (Bool), is not what `prim +` takes there (Int). Check that it gets the values it should, in its order (`swap` exchanges the top two values), or the operation.",
      "  code: firth.type.primitive-input-mismatch",
      "",
      "src/agent/cli-fixtures/type-error.firth: refused (1 error)"]))
  -- `missing-word` starts at character 38; three `ρ` before it make that byte 41.
  let _ ← expectRun counter "check name error" ["check", "src/agent/cli-fixtures/name-error.firth"] 1
    (stdout := some (lines [
      "src/agent/cli-fixtures/name-error.firth:1:38: error: `missing-word` is not a defined word, primitive or local.",
      " 1 | : main (forall ρ; ρ -- ρ n:Int^many) missing-word ;",
      "   |                                      ^^^^^^^^^^^^",
      "  word: main",
      "  hint: Define it (definitions may appear in any order), fix the spelling, or bind it as a local with `locals { name } { ... }`. Primitives are written with `prim`: `prim +`, `prim -`, `prim *`, `prim <`, `prim =`, `prim <=`, `prim >`, `prim >=`, `prim div`, `prim mod`, `prim and`, `prim or`, `prim not`, `prim seq-int.empty`, `prim seq-int.len`, `prim seq-int.at`, `prim seq-int.push`, `prim seq-int.set`, `prim seq-bool.empty`, `prim seq-bool.len`, `prim seq-bool.at`, `prim seq-bool.push`, `prim seq-bool.set`, `prim send`. A definition looks like `: name (forall ρ; ρ n:Int^many -- ρ r:Int^many) body;`.",
      "  code: firth.name.unresolved",
      "",
      "src/agent/cli-fixtures/name-error.firth: refused (1 error)"]))
  -- `#` is character 41 of the line.
  let _ ← expectRun counter "check lexical error" ["check", "src/agent/cli-fixtures/lexical-error.firth"] 1
    (stdout := some (lines [
      "src/agent/cli-fixtures/lexical-error.firth:1:41: error: This is not valid here (invalid token).",
      " 1 | : main (forall ρ; ρ -- ρ n:Int^many) 1 2#3 ;",
      "   |                                         ^",
      "  hint: A definition looks like `: name (forall ρ; ρ n:Int^many -- ρ r:Int^many) body;`.",
      "  code: firth.syntax.invalid-token",
      "",
      "src/agent/cli-fixtures/lexical-error.firth: refused (1 error)"]))
  -- The warning spans the whole 62-character `locals` block; it does not fail.
  let _ ← expectRun counter "check warning" ["check", "src/agent/cli-fixtures/warning.firth"] 0
    (stdout := some (lines [
      "src/agent/cli-fixtures/warning.firth:2:3: warning: This `locals` block in `main` binds more than four names.",
      " 2 |   locals { a b c d e } { a b prim + c prim + d prim + e prim + } ;",
      "   |   ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^",
      "  hint: A word that needs this many named values is often clearer split into smaller words.",
      "  code: firth.elaboration.local-depth",
      "",
      "src/agent/cli-fixtures/warning.firth: ok (1 word checked and compiled, 1 warning)"]))
  -- A compile-time refusal, which an elaboration-only check misses.
  let _ ← expectRun counter "check compile refusal" ["check", "examples/programs/refused/send.firth"] 1
    (stdout := some (lines [
      "examples/programs/refused/send.firth: error: the compiler refused `deliver`: primitive has no v0.1 target implementation: send",
      "  word: deliver",
      "  code: firth.compile.unsupported-primitive",
      "",
      "examples/programs/refused/send.firth: refused (1 error)"]))
  let json ← expectRun counter "check --json refusal" ["check", "--json", "src/agent/cli-fixtures/type-error.firth"] 1
  let parsed := Json.parse json.stdout
  let codes := match parsed with
    | .ok value => ((member value "diagnostics").bind asArray?).getD [] |>.filterMap fun envelope =>
        ((member envelope "body").bind (member · "code")).bind asStr?
    | .error _ => []
  expectThat counter "check --json prints the elaboration envelope"
    (codes == ["firth.type.primitive-input-mismatch"] &&
      (parsed.toOption.bind (member · "status")) == some (.str "failure")) json.stdout
  let _ ← expectRun counter "check --json success" ["check", "--json", "examples/mvp/double.firth"] 0
    (stdout := some "{\"command\":\"check\",\"status\":\"success\",\"warnings\":[],\"words\":[\"main\"]}\n")

/-- `firth run`. -/
private def runs (counter : IO.Ref Nat) : IO Unit := do
  let _ ← expectRun counter "run choose-increment true" ["run", "examples/mvp/choose-increment.firth",
    "--entry", "main", "--stack", "[41, true]"] 0 (stdout := some "[42]\n")
  let _ ← expectRun counter "run choose-increment false" ["run", "examples/mvp/choose-increment.firth",
    "--entry", "main", "--stack", "[41, false]"] 0 (stdout := some "[41]\n")
  let _ ← expectRun counter "run sequence result" ["run", "examples/programs/sequences.firth", "--root", ".",
    "--entry", "element", "--stack", "[[7, 8, 9], 2]"] 0 (stdout := some "[9]\n")
  let _ ← expectRun counter "run trap" ["run", "examples/programs/division.firth", "--root", ".",
    "--entry", "divmod", "--stack", "[7, 0]"] 2 (stdout := some "")
    (stderr := some "examples/programs/division.firth: `divmod` trapped with primitive-fault\n  stack at the trap, bottom to top: [7, 0, 7, 0]\n")
  let _ ← expectRun counter "run fuel exhausted" ["run", "examples/programs/sum-to.firth",
    "--entry", "sum-to", "--stack", "[100]", "--fuel", "10"] 2 (stdout := some "")
  let _ ← expectRun counter "run refused" ["run", "examples/programs/refused/send.firth",
    "--entry", "main"] 1 (stdout := some "")
  let _ ← expectRun counter "run unknown entry" ["run", "examples/mvp/double.firth",
    "--entry", "missing", "--stack", "[21]"] 64 (stdout := some "")
    (stderr := some "firth: unknown entry word `missing`; the program defines `main`\nRun `firth help` for usage.\n")
  let _ ← expectRun counter "run Bool where Int is declared" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", "[true]"] 64 (stdout := some "")
  let _ ← expectRun counter "run stack not JSON" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", "[21"] 64 (stdout := some "")
  let _ ← expectRun counter "run fuel above the limit" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", "[21]", "--fuel", "1000001"] 64 (stdout := some "")
  let _ ← expectRun counter "run without --entry" ["run", "examples/mvp/double.firth"] 64
  let _ ← expectRun counter "run with a missing VM" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", "[21]", "--vm", "/nonexistent/firth-vm"] 5 (stdout := some "")
    (stderr := some "firth: --vm names /nonexistent/firth-vm, which is not a file\n")
  let _ ← expectRun counter "run an unreadable file" ["run", "examples/mvp/no-such-file.firth",
    "--entry", "main"] 5 (stdout := some "")

/-- `firth test` and its planted bugs. -/
private def tests (counter : IO.Ref Nat) : IO Unit := do
  let planted ← expectRun counter "test planted cases" ["test", "src/agent/cli-fixtures/planted.cases.json"] 3
  for line in [
      "ok    fact 5: [120] (kernel cost 75, trace unsupported-quotation-values)",
      "FAIL  planted wrong stack: wrong result: expected [121], every executor gave [120]",
      "FAIL  planted Bool for Int: wrong result: expected [true], every executor gave [1]",
      "ok    refused send: refused with firth.compile.unsupported-primitive",
      "FAIL  planted wrong refusal code: wrong refusal: expected firth.compile.unsupported-literal, refused with firth.compile.unsupported-primitive",
      "FAIL  planted refusal of an accepted program: expected a refusal with firth.compile.unsupported-primitive, but the program was accepted",
      "ok    zero divisor: every executor trapped with primitive-fault",
      "FAIL  planted wrong fault: wrong result: expected the fault stack-fault, every executor trapped with primitive-fault",
      "8 cases: 3 passed, 5 failed, 0 disagreed, 0 tool failures"] do
    expectThat counter s!"test planted cases prints `{line}`" ((planted.stdout.splitOn "\n").contains line) planted.stdout
  let _ ← expectRun counter "test agreeing case" ["test", "src/agent/cli-fixtures/agree.cases.json"] 0
  -- A VM whose final stack says 121 where the program computes 120.
  let root ← checkoutRoot
  let real ← findVm none
  let script := root / ".lake" / "build" / "firth-cli-test-planted-vm.sh"
  IO.FS.writeFile script s!"#!/bin/sh\n\"{real}\" vm-run | sed 's/\"value\":120}/\"value\":121}/'\n"
  IO.setAccessRights script { user := { read := true, write := true, execution := true } }
  let diff ← expectRun counter "test planted disagreement" ["test", "src/agent/cli-fixtures/agree.cases.json",
    "--vm", script.toString] 4
  let out := diff.stdout.splitOn "\n"
  expectThat counter "test planted disagreement is reported as one, with each executor's result"
    (out.any (·.startsWith "DIFF  fact 5: the executors disagree: ") &&
     out.contains "        VM:              success, stack [121], cost total 81, kernel 75" &&
     out.contains "        target model:    success, stack [120], cost total 81, kernel 75" &&
     out.contains "        reference:       success, stack [120], cost total 75" &&
     out.contains "1 case: 0 passed, 0 failed, 1 disagreed, 0 tool failures") diff.stdout
  let _ ← expectRun counter "test a missing case file" ["test", "src/agent/cli-fixtures/none.cases.json"] 5
  -- `agree.firth` names the case file `agree.cases.json` beside it.
  let _ ← expectRun counter "test the case file beside a source" ["test", "src/agent/cli-fixtures/agree.firth"] 0
  let _ ← expectRun counter "test a malformed case file" ["test", "src/agent/cli-fixtures/malformed.cases.json"] 64
    (stdout := some "")

private def commands (counter : IO.Ref Nat) : IO Unit := do
  let help ← expectRun counter "help" ["help"] 0
  expectThat counter "help names every command and exit status"
    (["firth check <file>", "firth run <file> --entry <word>", "firth test <case-file>",
      "  4   test: the executors disagreed on a case", "  64  usage:"].all
      fun text => (help.stdout.splitOn text).length > 1) help.stdout
  let _ ← expectRun counter "--help" ["--help"] 0
  let _ ← expectRun counter "--version" ["--version"] 0
    (stdout := some "firth 0.1.0 (language 0.1, Gamma 0.8, target 0.1)\n")
  let _ ← expectRun counter "no command" [] 64 (stdout := some "")
  let _ ← expectRun counter "unknown command" ["build", "x.firth"] 64 (stdout := some "")
  let _ ← expectRun counter "unknown option" ["check", "--stack", "[]", "x.firth"] 64 (stdout := some "")

/-- `Compare.classify` on real observations and on perturbed ones. -/
private def classification (counter : IO.Ref Nat) : IO Unit := do
  let loaded ← Pipeline.load "examples/programs/factorial.firth" none
  let elaboration ← Pipeline.elaborate loaded "unit"
  let compiled ← Pipeline.compile loaded elaboration "fact" "unit"
  let dictionary ← Pipeline.checkedDictionary elaboration
  let stack ← IO.ofExcept (Pipeline.initialValues (Json.arr #[(5 : Json)]))
  let observe (fuel : Nat) : IO (Json × Json × Json) := do
    let request := Pipeline.vmRequest compiled stack fuel "unit"
    let vm ← Pipeline.runVm (← findVm none) request "unit"
    pure (vm, ← Pipeline.runTarget request "unit",
      ← Pipeline.runReference dictionary "fact" stack fuel "unit")
  let (vm, target, reference) ← observe defaultFuel
  let case : Cases.Case :=
    { name := "unit", source := "", entry := "fact", stack := .arr #[(5 : Json)],
      fuel := defaultFuel, expect := .stack (.arr #[(120 : Json)]) }
  match classify vm target reference "unit" defaultFuel with
  | .agreed agreement =>
      expectThat counter "classify: real observations agree" true
      expectThat counter "judge: the right stack passes" (judge case agreement matches .passed _)
      expectThat counter "judge: a wrong stack is a wrong result"
        (judge { case with expect := .stack (.arr #[(121 : Json)]) } agreement matches .failed _)
      expectThat counter "judge: an expected fault on a finished run is a wrong result"
        (judge { case with expect := .trap "primitive-fault" } agreement matches .failed _)
  | _ => expectThat counter "classify: real observations agree" false
  let cost := (member reference "cost").getD .null
  let total := ((member cost "total").bind asInt?).getD 0
  let reference' := reference.setObjVal! "cost" (cost.setObjVal! "total" (Json.num (JsonNumber.fromInt (total + 1))))
  expectThat counter "classify: a planted reference cost is a disagreement"
    (classify vm target reference' "unit" defaultFuel matches .disagreed _)
  let target' := target.setObjVal! "trap_subcode" (.str "planted")
  expectThat counter "classify: a planted target subcode is a disagreement"
    (classify vm target' reference "unit" defaultFuel matches .disagreed _)
  let vm' := vm.setObjVal! "status" (.str "trap") |>.setObjVal! "trap" (.str "primitive-fault")
  expectThat counter "classify: a planted VM trap is a disagreement"
    (classify vm' target reference "unit" defaultFuel matches .disagreed _)
  let (vm, target, reference) ← observe 3
  expectThat counter "classify: every executor out of fuel is inconclusive"
    (classify vm target reference "unit" 3 matches .exhausted)
  expectThat counter "classify: one executor out of fuel is a disagreement"
    (classify vm target (reference.setObjVal! "trap" (.str "stack-fault")) "unit" 3 matches .disagreed _)

/-- The case format refuses what it does not define. -/
private def caseFormat (counter : IO.Ref Nat) : IO Unit := do
  let decode (text : String) := Cases.decode "dir" text
  let refuses (name text : String) :=
    expectThat counter s!"case file: refuses {name}" (decode text matches .error _)
  let good := "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"expect\":[1]}]}"
  match decode good with
  | .ok suite =>
      expectThat counter "case file: a minimal file is read, paths relative to its directory"
        (suite.root == "dir" && suite.cases.map (·.source) == ["dir/p.firth"] &&
          suite.cases.map (·.fuel) == [defaultFuel])
  | .error error => expectThat counter "case file: a minimal file is read" false error
  refuses "two expected outcomes"
    "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"expect\":[1],\"expect_trap\":\"primitive-fault\"}]}"
  refuses "no expected outcome"
    "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[]}]}"
  refuses "an unknown member"
    "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"expect\":[1],\"expected\":[1]}]}"
  refuses "a duplicate member"
    "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"entry\":\"n\",\"stack\":[],\"expect\":[1]}]}"
  refuses "fuel exhaustion as an expected fault"
    "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"expect_trap\":\"fuel-exhausted\"}]}"
  refuses "a missing schema"
    "{\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"expect\":[1]}]}"
  refuses "a case with no source"
    "{\"schema\":\"firth.cases.v1\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"expect\":[1]}]}"
  refuses "an absolute source path"
    "{\"schema\":\"firth.cases.v1\",\"source\":\"/p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"expect\":[1]}]}"
  refuses "fuel above the limit"
    "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"fuel\":1000001,\"expect\":[1]}]}"
  refuses "an empty case list" "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[]}"
  let legacy := decode "{\"schema\":\"firth.tests.v1\",\"source\":\"p.firth\",\"cases\":[{\"name\":\"a\",\"entry\":\"m\",\"stack\":[1],\"expected_stack\":[2]}]}"
  let legacyRead : Bool := match legacy with
    | .ok suite => suite.cases.all (fun c => c.expect matches .stack _)
    | .error _ => false
  expectThat counter "case file: a firth.tests.v1 suite is read as expected stacks" legacyRead

/-- The excerpt under a diagnostic. -/
private def excerpts (counter : IO.Ref Nat) : IO Unit := do
  expectThat counter "excerpt: a tab before the caret is copied"
    (Render.excerpt "\tab x" (1, 3) (some (1, 4)) == [" 1 | \tab x", "   | \t ^"])
  expectThat counter "excerpt: a range onto a later line is underlined to the end of its first"
    (Render.excerpt "ab\ncd" (1, 2) (some (2, 1)) == [" 1 | ab", "   |  ^"])
  expectThat counter "excerpt: a column past the end of the line still gets a caret"
    (Render.excerpt "ab" (1, 3) (some (1, 3)) == [" 1 | ab", "   |   ^"])
  expectThat counter "excerpt: a line that does not exist shows nothing"
    (Render.excerpt "ab" (4, 1) none == [])
  expectThat counter "excerpt: a two-digit line number widens the gutter"
    ((Render.excerpt (String.join (List.replicate 11 "x\n")) (11, 1) (some (11, 2))) ==
      [" 11 | x", "    | ^"])

def main : IO UInt32 := do
  let counter ← failures
  diagnosticTexts counter
  runs counter
  tests counter
  commands counter
  classification counter
  caseFormat counter
  excerpts counter
  let failed ← counter.get
  IO.println (if failed == 0 then "firthCliTest: all checks passed" else s!"firthCliTest: {failed} checks failed")
  return if failed == 0 then 0 else 1
