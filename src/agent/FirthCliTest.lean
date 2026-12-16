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
  a failed case, and the file must exit with status 66.
* A VM whose final stack is perturbed (a shell wrapper around the real VM):
  `firth test` must report a disagreement, print each executor's result and
  exit with status 67, while the real VM passes the same case.
* Perturbed observations given to `Compare.classify` directly: a changed
  reference cost, target trap, trace stack or world, and a VM that traps with
  a quotation on its stack, must each be a disagreement; a VM alone running
  out of fuel is a disagreement too.
* Fuel too small to conclude (`fuel.cases.json`), including a budget that ends
  at a faulting step: each must be a failed case, exit 66.
* VM answers with an exponent-form integer, a duplicate member, a non-pure
  world or a literal of an unknown type, a VM that does not answer in time,
  and a VM that fails on one case while another case disagrees: each must be
  a tool failure, exit 69.
* Case files and `--stack` values with an exponent-form integer, and stacks
  that are not portable values: each must be refused before anything runs.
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
  let _ ← expectRun counter "check type error" ["check", "src/agent/cli-fixtures/type-error.firth"] 65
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
  let _ ← expectRun counter "check name error" ["check", "src/agent/cli-fixtures/name-error.firth"] 65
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
  let _ ← expectRun counter "check lexical error" ["check", "src/agent/cli-fixtures/lexical-error.firth"] 65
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
      "  hint: A word that needs this many named values is often clearer when split into smaller words.",
      "  code: firth.elaboration.local-depth",
      "",
      "src/agent/cli-fixtures/warning.firth: ok (1 word checked and compiled, 1 warning)"]))
  -- A compile-time refusal, which an elaboration-only check misses.
  let _ ← expectRun counter "check compile refusal" ["check", "examples/programs/refused/send.firth"] 65
    (stdout := some (lines [
      "examples/programs/refused/send.firth: error: the compiler refused `deliver`: primitive has no v0.1 target implementation: send",
      "  word: deliver",
      "  code: firth.compile.unsupported-primitive",
      "",
      "examples/programs/refused/send.firth: refused (1 error)"]))
  -- The refused word is the second one, so every word must be compiled.
  let _ ← expectRun counter "check compile refusal in a later word" ["check", "src/agent/cli-fixtures/later-refusal.firth"] 65
    (stdout := some (lines [
      "src/agent/cli-fixtures/later-refusal.firth: error: the compiler refused `deliver`: primitive has no v0.1 target implementation: send",
      "  word: deliver",
      "  code: firth.compile.unsupported-primitive",
      "",
      "src/agent/cli-fixtures/later-refusal.firth: refused (1 error)"]))
  let _ ← expectRun counter "check duplicate definition" ["check", "src/agent/cli-fixtures/duplicate.firth"] 65
    (stdout := some (lines [
      "src/agent/cli-fixtures/duplicate.firth:2:1: error: `main` is defined more than once in this file. A program has one word, and one vocabulary, of each name.",
      " 2 | : main ( -- n:Int^many ) 2 ;",
      "   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^",
      "  word: main",
      "  hint: Rename one of the definitions, or delete the one you do not want. Words of the same name in different vocabularies are allowed, since each gets its vocabulary's prefix.",
      "  code: firth.name.duplicate-canonical",
      "",
      "src/agent/cli-fixtures/duplicate.firth: refused (1 error)"]))
  -- `{n > 0}` is characters 23 to 29.
  let _ ← expectRun counter "check source refinement" ["check", "src/agent/cli-fixtures/refinement.firth"] 65
    (stdout := some (lines [
      "src/agent/cli-fixtures/refinement.firth:1:23: error: The stack effect of `main` has a refinement `{ ... }` here, and the checker does not check refinements written in source yet, so the word is refused rather than accepted unchecked.",
      " 1 | : main ( -- n:Int^many{n > 0} ) 1 ;",
      "   |                       ^^^^^^^",
      "  word: main",
      "  hint: Delete the `{ ... }` after the type, as in `n:Int^many` for `n:Int^many{n > 0}`. A property of the word's results can be stated and proved in Lean instead (see `src/proofs/README.md`).",
      "  code: firth.refinement.unsupported-source",
      "",
      "src/agent/cli-fixtures/refinement.firth: refused (1 error)"]))
  -- `dup` is characters 60 to 62; it is an atom here, not a local.
  let _ ← expectRun counter "check dup of a linear value" ["check", "src/agent/cli-fixtures/linear-dup.firth"] 65
    (stdout := some (lines [
      "src/agent/cli-fixtures/linear-dup.firth:1:60: error: `dup` would copy the value on top of the stack, which is linear.",
      " 1 | : main ( w:World^linear -- w:World^linear v:World^linear ) dup ;",
      "   |                                                            ^^^",
      "  word: main",
      "  hint: A linear value must be used exactly once, so it cannot be copied. Pass it to the one operation that uses it, and keep a copy only of a value whose type is `^many`.",
      "  code: firth.linearity.copy",
      "",
      "src/agent/cli-fixtures/linear-dup.firth: refused (1 error)"]))
  let json ← expectRun counter "check --json refusal" ["check", "--json", "src/agent/cli-fixtures/type-error.firth"] 65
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
    "--entry", "divmod", "--stack", "[7, 0]"] 70 (stdout := some "")
    (stderr := some "examples/programs/division.firth: `divmod` trapped with primitive-fault\n  stack at the trap, bottom to top: [7, 0, 7, 0]\n")
  let _ ← expectRun counter "run fuel exhausted" ["run", "examples/programs/sum-to.firth",
    "--entry", "sum-to", "--stack", "[100]", "--fuel", "10"] 70 (stdout := some "")
  let _ ← expectRun counter "run refused" ["run", "examples/programs/refused/send.firth",
    "--entry", "main"] 65 (stdout := some "")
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
    "--entry", "main", "--stack", "[21]", "--vm", "/nonexistent/firth-vm"] 69 (stdout := some "")
    (stderr := some "firth: --vm names /nonexistent/firth-vm, which is not a file\n")
  let _ ← expectRun counter "run an unreadable file" ["run", "examples/mvp/no-such-file.firth",
    "--entry", "main"] 69 (stdout := some "")
    (stderr := some "firth: examples/mvp/no-such-file.firth: no such file\n")
  let _ ← expectRun counter "run the largest fuel" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", "[21]", "--fuel", "1000000"] 0 (stdout := some "[42]\n")
  let _ ← expectRun counter "run an exponent-form --stack" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", "[2.1e1]"] 64 (stdout := some "")
    (stderr := some "firth: --stack: a number has a fraction or an exponent; only integers are accepted\nRun `firth help` for usage.\n")
  let _ ← expectRun counter "run an exponent without a fraction" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", "[21e0]"] 64 (stdout := some "")
  -- `allocate.firth` imports `stdlib/core.firth`; the partial case uses its
  -- `core.min-int`, so 5 of 7 requested are allocated, reason 1.
  let _ ← expectRun counter "run a program with an import" ["run", "examples/programs/allocate.firth",
    "--root", ".", "--entry", "allocate", "--stack", "[5, 7, false]"] 0 (stdout := some "[0, 5, 1]\n")
  let _ ← expectRun counter "run an import that leaves the root" ["run", "examples/programs/allocate.firth",
    "--entry", "allocate", "--stack", "[5, 7, false]"] 65 (stdout := some "")
  let _ ← expectRun counter "check a program with an import" ["check", "examples/programs/allocate.firth",
    "--root", "."] 0
  -- With no VM at all, a bad entry is still a usage error.
  let _ ← expectRun counter "run an unknown entry with no VM" ["run", "examples/mvp/double.firth",
    "--entry", "missing", "--vm", "/nonexistent/firth-vm"] 64 (stdout := some "")
  let _ ← expectRun counter "run with --entry missing its value" ["run", "--entry", "--stack", "[1]"] 64
    (stderr := some "firth: run: --entry needs a value\nRun `firth help` for usage.\n")
  let _ ← expectRun counter "run with --entry twice" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--entry", "main"] 64
    (stderr := some "firth: run: --entry is given twice\nRun `firth help` for usage.\n")
  let _ ← expectRun counter "run with --stack twice" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", "[1]", "--stack", "[2]"] 64
  let _ ← expectRun counter "run with two files" ["run", "a.firth", "b.firth", "--entry", "main"] 64
    (stderr := some "firth: run takes one source file, but was given 2: a.firth b.firth\nRun `firth help` for usage.\n")
  let root ← checkoutRoot
  let badUtf8 := root / ".lake" / "build" / "firth-cli-test-bad.firth"
  IO.FS.writeBinFile badUtf8 (ByteArray.mk #[0xff, 0xfe, 0x0a])
  let _ ← expectRun counter "check a file that is not UTF-8" ["check", ".lake/build/firth-cli-test-bad.firth"] 69
    (stderr := some "firth: .lake/build/firth-cli-test-bad.firth is not UTF-8\n")

/-- `firth test` and its planted bugs. -/
private def tests (counter : IO.Ref Nat) : IO Unit := do
  let planted ← expectRun counter "test planted cases" ["test", "src/agent/cli-fixtures/planted.cases.json"] 66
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
    "--vm", script.toString] 67
  let out := diff.stdout.splitOn "\n"
  expectThat counter "test planted disagreement is reported as one, with each executor's result"
    (out.any (·.startsWith "DIFF  fact 5: the executors disagree: ") &&
     out.contains "        VM:              success, stack [121], cost total 81, kernel 75" &&
     out.contains "        target model:    success, stack [120], cost total 81, kernel 75" &&
     out.contains "        reference:       success, stack [120], cost total 75" &&
     out.contains "1 case: 0 passed, 0 failed, 1 disagreed, 0 tool failures") diff.stdout
  let _ ← expectRun counter "test a missing case file" ["test", "src/agent/cli-fixtures/none.cases.json"] 69
    (stdout := some "")
    (stderr := some "firth: no case file src/agent/cli-fixtures/none.cases.json; a program's cases are kept in <name>.cases.json beside <name>.firth\n")
  let _ ← expectRun counter "test a source with no case file" ["test", "src/agent/cli-fixtures/duplicate.firth"] 69
    (stderr := some "firth: no case file src/agent/cli-fixtures/duplicate.cases.json, the case file of src/agent/cli-fixtures/duplicate.firth; a program's cases are kept in <name>.cases.json beside <name>.firth\n")
  let _ ← expectRun counter "test a directory" ["test", "src/agent/cli-fixtures"] 69
    (stderr := some "firth: src/agent/cli-fixtures is a directory; name a case file, such as <name>.cases.json (a program's cases are kept in <name>.cases.json beside <name>.firth)\n")
  let _ ← expectRun counter "test a missing root" ["test", "src/agent/cli-fixtures/agree.cases.json", "--root", "/nonexistent"] 69
    (stdout := some "")
    (stderr := some "firth: the source root /nonexistent (--root) does not exist\n")
  let _ ← expectRun counter "check a missing root" ["check", "examples/mvp/double.firth", "--root", "/nonexistent"] 69
    (stderr := some "firth: /nonexistent: the source root does not exist\n")
  let _ ← expectRun counter "test too little fuel" ["test", "src/agent/cli-fixtures/fuel.cases.json"] 66
    (stdout := some (lines [
      "FAIL  fact 5 on 3 steps: every executor ran out of fuel (3 steps), which is inconclusive; raise the case's `fuel`",
      "FAIL  divmod 7 0 on 2 steps: the fuel (2 steps) ran out at the faulting step: the VM and the target semantics charge that step before running it and stop with fuel-exhausted, the reference stops with primitive-fault; this is inconclusive, so raise the case's `fuel`",
      "2 cases: 0 passed, 2 failed, 0 disagreed, 0 tool failures"]))
  -- A tool failure and a disagreement in one file: the tool failure's status.
  let mixed := root / ".lake" / "build" / "firth-cli-test-mixed-vm.sh"
  IO.FS.writeFile mixed ("#!/bin/sh\nrequest=$(cat)\ncase \"$request\" in *'\"value\":7}'*) echo planted failure >&2; exit 1;; esac\n" ++
    s!"printf '%s' \"$request\" | \"{real}\" vm-run | sed 's/\"value\":120}/\"value\":121}/'\n")
  IO.setAccessRights mixed { user := { read := true, write := true, execution := true } }
  let both ← expectRun counter "test a tool failure and a disagreement" ["test", "src/agent/cli-fixtures/mixed.cases.json",
    "--vm", mixed.toString] 69
  let out := both.stdout.splitOn "\n"
  expectThat counter "test a tool failure and a disagreement reports both"
    (out.any (·.startsWith "DIFF  fact 5: the executors disagree: ") &&
     out.contains "ERROR fact 7: tool failure: firth-vm: exit 1: planted failure" &&
     out.contains "2 cases: 0 passed, 0 failed, 1 disagreed, 1 tool failure") both.stdout
  -- `agree.firth` names the case file `agree.cases.json` beside it.
  let _ ← expectRun counter "test the case file beside a source" ["test", "src/agent/cli-fixtures/agree.firth"] 0
  let _ ← expectRun counter "test a malformed case file" ["test", "src/agent/cli-fixtures/malformed.cases.json"] 64
    (stdout := some "")
  -- Planted VM answers, each of which must be a tool failure, never a result.
  let planted (name sed : String) : IO System.FilePath := do
    let path := root / ".lake" / "build" / s!"firth-cli-test-{name}-vm.sh"
    IO.FS.writeFile path s!"#!/bin/sh\n\"{real}\" vm-run | sed '{sed}'\n"
    IO.setAccessRights path { user := { read := true, write := true, execution := true } }
    pure path
  let answers := [
    ("exponent", "s/\"value\":42}/\"value\":4.2e1}/",
      "firth: vm-run: response: a number has a fraction or an exponent; only integers are accepted\n"),
    ("bare-exponent", "s/\"value\":42}/\"value\":42e0}/",
      "firth: vm-run: response: a number has a fraction or an exponent; only integers are accepted\n"),
    ("duplicate", "s/\"status\":\"success\"/\"status\":\"success\",\"status\":\"success\"/",
      "firth: vm-run: response has a duplicate JSON member\n"),
    ("world", "s/\"bytes\":\\[0\\]/\"bytes\":[1]/",
      "firth: firth-vm: `main`: effectful or malformed world observations are not supported by the portable comparison\n"),
    ("type", "s/\"type\":\"int\",\"value\":42/\"type\":\"float\",\"value\":42/",
      "firth: firth-vm stack[0]: unsupported result literal type float\n")]
  for (name, sed, message) in answers do
    let vm ← planted name sed
    let _ ← expectRun counter s!"run on a planted VM answer ({name})" ["run", "examples/mvp/double.firth",
      "--entry", "main", "--stack", "[21]", "--vm", vm.toString] 69 (stdout := some "") (stderr := some message)
  let dupTest ← planted "duplicate-test" "s/\"status\":\"success\"/\"status\":\"success\",\"status\":\"success\"/"
  let dup ← expectRun counter "test on a VM answer with a duplicate member" ["test",
    "src/agent/cli-fixtures/agree.cases.json", "--vm", dupTest.toString] 69
  expectThat counter "test on a VM answer with a duplicate member is a tool failure"
    ((dup.stdout.splitOn "\n").contains "ERROR fact 5: tool failure: vm-run: response has a duplicate JSON member") dup.stdout
  -- A VM that never answers is stopped.
  let sleeper := root / ".lake" / "build" / "firth-cli-test-sleeping-vm.sh"
  IO.FS.writeFile sleeper "#!/bin/sh\ncat >/dev/null\nexec sleep 30\n"
  IO.setAccessRights sleeper { user := { read := true, write := true, execution := true } }
  let started ← IO.monoMsNow
  let timedOut ← (Pipeline.runVm sleeper.toString "{}" "unit" (timeoutMs := 300)).toBaseIO
  let took := (← IO.monoMsNow) - started
  expectThat counter "a VM that does not answer in time is stopped and reported"
    (match timedOut with
     | .error error => toString error == "firth-vm: no answer within 0 s; the VM was stopped" && took < 10000
     | .ok _ => false) s!"took {took} ms"

private def commands (counter : IO.Ref Nat) : IO Unit := do
  let help ← expectRun counter "help" ["help"] 0
  expectThat counter "help names every command and exit status"
    (["firth check <file>", "firth run <file> --entry <word>", "firth test <case-file>",
      "  67  test: the executors disagreed on a case", "  64  usage:",
      "1 to 63, 74 and 141 are reserved for programs that take the world"].all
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
  let quotation := Json.mkObj [("kind", .str "quotation"), ("planted", .bool true)]
  let vmQuoted := vm.setObjVal! "status" (.str "trap") |>.setObjVal! "trap" (.str "primitive-fault")
    |>.setObjVal! "stack" (.arr #[quotation])
  expectThat counter "classify: a VM that traps with a quotation on its stack, where the others finish, is a disagreement"
    (classify vmQuoted target reference "unit" defaultFuel matches .disagreed _)
  let world := reference.setObjVal! "world_observation" (Json.mkObj [("ids", .arr #[(1 : Json)])])
  expectThat counter "classify: a non-pure reference world is a disagreement"
    (classify vm target world "unit" defaultFuel matches .disagreed _)
  let vmExhausted := vm.setObjVal! "status" (.str "trap") |>.setObjVal! "trap" (.str "fuel-exhausted")
  expectThat counter "classify: a VM alone out of fuel where the reference finishes is a disagreement"
    (classify vmExhausted target reference "unit" defaultFuel matches .disagreed _)
  -- Trace stacks: `double` has no quotation, so its traces are compared step by step.
  let loaded ← Pipeline.load "examples/mvp/double.firth" none
  let elaboration ← Pipeline.elaborate loaded "unit"
  let compiled ← Pipeline.compile loaded elaboration "main" "unit"
  let dictionary ← Pipeline.checkedDictionary elaboration
  let stack ← IO.ofExcept (Pipeline.initialValues (Json.arr #[(21 : Json)]))
  let request := Pipeline.vmRequest compiled stack defaultFuel "unit"
  let vm ← Pipeline.runVm (← findVm none) request "unit"
  let target ← Pipeline.runTarget request "unit"
  let reference ← Pipeline.runReference dictionary "main" stack defaultFuel "unit"
  expectThat counter "classify: double agrees, trace compared step by step"
    (match classify vm target reference "unit" defaultFuel with
     | .agreed agreement => agreement.traceComparison == traceAgreed
     | _ => false)
  let trace := ((member reference "trace").bind asArray?).getD []
  let planted := Json.arr #[Json.mkObj [("kind", .str "literal"),
    ("literal", Json.mkObj [("type", .str "int"), ("value", (22 : Json))])]]
  let trace' := trace.mapIdx fun index event => if index == 0 then event.setObjVal! "stack" planted else event
  expectThat counter "classify: a planted trace stack is a disagreement"
    (classify vm target (reference.setObjVal! "trace" (.arr trace'.toArray)) "unit" defaultFuel matches .disagreed _)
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
  let (vm, target, reference) ← observe 3
  expectThat counter "classify: every executor out of fuel is inconclusive"
    (classify vm target reference "unit" 3 matches .exhausted _)
  expectThat counter "classify: the reference finishing where the others run out of fuel is a disagreement"
    (classify vm target (reference.setObjVal! "status" (.str "success") |>.setObjVal! "trap" .null) "unit" 3
      matches .disagreed _)
  -- The charging asymmetry: divmod on 7 and 0 faults at its second step.
  let loaded ← Pipeline.load "examples/programs/division.firth" none
  let elaboration ← Pipeline.elaborate loaded "unit"
  let compiled ← Pipeline.compile loaded elaboration "divmod" "unit"
  let dictionary ← Pipeline.checkedDictionary elaboration
  let stack ← IO.ofExcept (Pipeline.initialValues (Json.arr #[(7 : Json), (0 : Json)]))
  let request := Pipeline.vmRequest compiled stack 2 "unit"
  let vm ← Pipeline.runVm (← findVm none) request "unit"
  let target ← Pipeline.runTarget request "unit"
  let reference ← Pipeline.runReference dictionary "divmod" stack 2 "unit"
  expectThat counter "classify: fuel that ends at the faulting step is inconclusive"
    (classify vm target reference "unit" 2 matches .exhausted _)
  expectThat counter "classify: the same with the reference's cost off the budget is a disagreement"
    (classify vm target (reference.setObjVal! "cost" (((member reference "cost").getD .null).setObjVal! "total" (1 : Json)))
      "unit" 2 matches .disagreed _)
  expectThat counter "classify: the same with only the VM out of fuel is a disagreement"
    (classify vm (target.setObjVal! "trap" (.str "primitive-fault")) reference "unit" 2 matches .disagreed _)
  let request := Pipeline.vmRequest compiled stack defaultFuel "unit"
  let vm ← Pipeline.runVm (← findVm none) request "unit"
  let target ← Pipeline.runTarget request "unit"
  let reference ← Pipeline.runReference dictionary "divmod" stack defaultFuel "unit"
  expectThat counter "classify: with enough fuel every executor faults alike"
    (match classify vm target reference "unit" defaultFuel with
     | .agreed agreement => agreement.trap == some "primitive-fault"
     | _ => false)
  -- Executor answers are read as the gate reads them.
  for (name, text) in [("an exponent", "{\"request_id\":\"r\",\"n\":2e0}"),
      ("a fraction", "{\"request_id\":\"r\",\"n\":2.0}"),
      ("a duplicate member", "{\"request_id\":\"r\",\"n\":1,\"n\":1}")] do
    let parsed ← (Pipeline.parseResponse "unit" "r" text).toBaseIO
    expectThat counter s!"parseResponse: refuses {name}" (parsed matches .error _)
  let parsed ← (Pipeline.parseResponse "unit" "r" "{\"request_id\":\"r\",\"s\":\"1e5 \\\" 2.0\",\"n\":-20}").toBaseIO
  expectThat counter "parseResponse: reads integers, and exponents inside strings" (parsed matches .ok _)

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
  refuses "an exponent in an expected stack"
    "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"expect\":[1.2e2]}]}"
  refuses "an exponent in a stack"
    "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[5e0],\"expect\":[1]}]}"
  refuses "an exponent in fuel"
    "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"fuel\":1e3,\"expect\":[1]}]}"
  refuses "a case file over 1 MiB"
    ("{\"schema\":\"firth.cases.v1\",\"comment\":\"" ++ String.ofList (List.replicate (1024 * 1024) 'x') ++
      "\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"expect\":[1]}]}")
  expectThat counter "case file: an expected stack that is not portable is named as the expected stack"
    (decode "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"expect\":[\"x\"]}]}" matches
      .error "cases[0].expect: use booleans, signed 64-bit integers, or arrays of one of those")
  expectThat counter "case file: a stack that is not portable is named as the stack"
    (decode "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[null],\"expect\":[1]}]}" matches
      .error "cases[0].stack: use booleans, signed 64-bit integers, or arrays of one of those")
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
