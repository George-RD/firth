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
  just before a faulting step, where every executor must run out: each must be a failed case, exit 66.
* Built programs (`firth build`) of another image format, another version of
  the primitives or another file version, cut short, with a byte changed or
  added, or whose entry is missing or is no program: each must be refused, 65,
  before it writes anything. An output that is a source, under its own name, a
  link or another name, must be left as it was, and so must notes that begin
  as a program file does, and a file put there during the build. A rebuilt
  file in a directory with a default access control list must let nobody else in.
* VM answers with an exponent-form integer, a duplicate member, a non-pure
  world or a literal of an unknown type, a VM that does not answer in time,
  and a VM that fails on one case while another case disagrees: each must be
  a tool failure, exit 69.
* Case files and `--stack` values with an exponent-form integer, and stacks
  that are not portable values: each must be refused before anything runs;
  so must `--fuel 1_000` and a case name with a newline
  (`control-name.cases.json`).
* VM wrappers that leave a child in their process group, at the deadline or
  after answering, or ignore `SIGTERM`: the child (and the wrapper) must be
  gone afterwards. A child that leaves the group must not delay `firth`.
* Runs of more than 4096 steps over a `World` with 1 MB of input, through a body
  of 4000 instructions, and over a quotation of 4000 instructions: each has a
  memory limit, which a trace that repeats any of them passes. And a world case
  that writes 25,000 lines, with a time limit.
* `qovf.cases.json`: an i64 overflow is a fault every executor agrees on, and
  cannot be judged with a quotation on the stack (69). Given to `classify`
  directly, a reference that succeeds where the VM and the target trap with a
  quotation on the stack is a disagreement, not a tool failure; and so is the
  reference alone out of fuel having charged more than the VM's
  kernel cost, which is not inconclusive.
-/

open Lean
open Firth
open Firth.Cli
open Firth.Agent.Sources (checkout)
open Firth.Cli.Compare

private def failures : IO (IO.Ref Nat) := IO.mkRef 0

private def expectThat (counter : IO.Ref Nat) (name : String) (ok : Bool) (detail : String := "") :
    IO Unit := do
  if ok then IO.println s!"ok   {name}"
  else
    counter.modify (· + 1)
    IO.println s!"FAIL {name}{if detail.isEmpty then "" else "\n" ++ detail}"

/-- A path as one word of shell text, in single quotes, so that `$`, backquotes
and spaces in a checkout's directory are data, not shell syntax. -/
private def shq {α : Type} [ToString α] (path : α) : String :=
  "'" ++ (toString path).replace "'" "'\\''" ++ "'"

private def checkoutRoot : IO System.FilePath := do
  let some root ← checkout | throw <| IO.userError "cannot locate the checkout"
  pure root

/-- What a run on macOS leaves out it says, with the reason, in a line that starts with
`skip`, so that nothing is passed over in silence. -/
private def onMac : Bool := System.Platform.isOSX

private def linuxOnly (what why : String) : IO Unit :=
  IO.println s!"skip {what}: only on Linux: {why}"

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

/-- A line of shell text over the `firth` binary (`$1`), a scratch directory
(`$2`) and the real VM (`$3`), run in the checkout, and its result. -/
private def shell (scratch : System.FilePath) (script : String) : IO Ran := do
  let root ← checkoutRoot
  let out ← IO.Process.output { cmd := "/bin/sh", cwd := root, args := #["-c", script, "sh",
    (root / ".lake" / "build" / "bin" / "firth").toString, scratch.toString, ← findVm none] }
  pure { status := out.exitCode, stdout := out.stdout, stderr := out.stderr }

/-- `shell`, for what may never end: after `limitMs` it and all it started are killed,
and the status is 124. -/
private def shellWithin (scratch : System.FilePath) (script : String) (limitMs : Nat := 90000) :
    IO Ran := do
  let root ← checkoutRoot
  let child ← IO.Process.spawn { cmd := "/bin/sh", cwd := root, setsid := true, stdin := .null, args := #["-c",
    s!"(\n{script}\n) > \"$2/within-out\" 2> \"$2/within-err\"", "sh",
    (root / ".lake" / "build" / "bin" / "firth").toString, scratch.toString, ← findVm none] }
  let started ← IO.monoMsNow
  let mut ended ← child.tryWait
  repeat
    if ended.isSome || (← IO.monoMsNow) - started ≥ limitMs then break
    IO.sleep 20
    ended ← child.tryWait
  if ended.isNone then
    child.kill
    let _ ← child.wait
  pure { status := ended.getD 124, stdout := ← IO.FS.readFile (scratch / "within-out"),
         stderr := ← IO.FS.readFile (scratch / "within-err") }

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
      "  hint: Define it (definitions may appear in any order), fix the spelling, or bind it as a local with `locals { name } { ... }`. Primitives are written with `prim`: `prim +`, `prim -`, `prim *`, `prim <`, `prim =`, `prim <=`, `prim >`, `prim >=`, `prim div`, `prim mod`, `prim and`, `prim or`, `prim not`, `prim seq-int.empty`, `prim seq-int.len`, `prim seq-int.at`, `prim seq-int.push`, `prim seq-int.set`, `prim seq-bool.empty`, `prim seq-bool.len`, `prim seq-bool.at`, `prim seq-bool.push`, `prim seq-bool.set`, `prim text.len`, `prim text.at`, `prim text.slice`, `prim text.concat`, `prim text.eq`, `prim text.lt`, `prim text.to-bytes`, `prim text.from-bytes`, `prim io.read-line`, `prim io.read-all`, `prim io.write-out`, `prim io.write-err`, `prim io.arg-count`, `prim io.arg`, `prim io.read-file`, `prim io.write-file`, `prim seq.empty`, `prim seq.len`, `prim seq.at`, `prim seq.set`, `prim seq.push`, `prim seq.slice`, `prim seq.concat`. A definition looks like `: name (forall ρ; ρ n:Int^many -- ρ r:Int^many) body;`.",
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
  let _ ← expectRun counter "check compile refusal" ["check", "examples/programs/refused/literal-past-int64.firth"] 65
    (stdout := some (lines [
      "examples/programs/refused/literal-past-int64.firth: error: the compiler refused `one-past-largest`: literal has no v0.1 target representation: int literal exceeds the target integer: 9223372036854775808",
      "  word: one-past-largest",
      "  code: firth.compile.unsupported-literal",
      "",
      "examples/programs/refused/literal-past-int64.firth: refused (1 error)"]))
  -- The refused word is the second one, so every word must be compiled.
  let _ ← expectRun counter "check compile refusal in a later word" ["check", "src/agent/cli-fixtures/later-refusal.firth"] 65
    (stdout := some (lines [
      "src/agent/cli-fixtures/later-refusal.firth: error: the compiler refused `too-large`: literal has no v0.1 target representation: int literal exceeds the target integer: 9223372036854775808",
      "  word: too-large",
      "  code: firth.compile.unsupported-literal",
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

/-- Names that files keep to themselves (`dec.private-names`): people write and
read them as their files do, and those of another file with that file. -/
private def privates (counter : IO.Ref Nat) : IO Unit := do
  let dir := "src/agent/cli-fixtures/private/"
  let usage := "Run `firth help` for usage.\n"
  let _ ← expectRun counter "check --json names each word's file where its name does not say it"
    ["check", "--json", dir ++ "main.firth"] 0
    (stdout := some ("{\"command\":\"check\",\"status\":\"success\",\"warnings\":[],\"words\":[\"low@low.firth\",\"helper@mid.firth\"," ++
      "\"mid\",\"mark\",\"low\",\"helper\",\"both\",\"inside\",\"marked\"]}\n"))
  -- `low` is a word of this file and one that a file it cannot see exports
  -- (7), and `helper` one of this file and a private one of `mid.firth`.
  for (entry, result) in [("low", "[100]"), ("helper", "[1]"), ("both", "[171]"), ("mid", "[70]")] do
    let _ ← expectRun counter s!"run the root's own {entry}" ["run", dir ++ "main.firth", "--entry", entry] 0
      (stdout := some (result ++ "\n"))
  -- The name in the dictionary is no name for a person.
  let _ ← expectRun counter "a marked name is no entry" ["run", dir ++ "main.firth", "--entry", "low..!"] 64
    (stdout := some "") (stderr := some ("firth: unknown entry word `low..!`; the program defines `mid`, `mark`, `low`, `helper`, `both`, `inside`, `marked`\n" ++ usage))
  let _ ← expectRun counter "an entry that an imported file keeps to itself"
    ["run", dir ++ "outer.firth", "--entry", "helper"] 64
    (stdout := some "") (stderr := some ("firth: `helper` is a word of `mid.firth`, which does not export it, so no other file can name it and it is no entry of this program; export it there, or run that file by itself\n" ++ usage))
  let _ ← expectRun counter "a starting value of a private type"
    ["run", dir ++ "main.firth", "--entry", "inside", "--stack", "[{\"n\": 3}]"] 64
    (stdout := some "") (stderr := some ("firth: --stack: initial stack: Inner has no field n here\n" ++ usage))
  -- `item.firth`, out of sight, exports an `Item` too, and `between.firth`
  -- keeps the generic word `twice` and the word `hh` to itself.
  -- `same-library.firth` is the same with an `export`.
  for (file, entry, type, field) in [("same", "rd", "Item@item.firth", "y"), ("same", "mine", "Item", "x"),
      ("same-library", "rd", "Item@item.firth", "y"), ("same-library", "mine", "Item", "x")] do
    let _ ← expectRun counter s!"a starting value of the wrong Item for {entry} of {file}.firth"
      ["run", dir ++ file ++ ".firth", "--entry", entry, "--stack", s!"[\{\"{field}\": 3}]"] 64
      (stdout := some "") (stderr := some (s!"firth: --stack: initial stack: {type} has no field {field} here\n" ++ usage))
  let wrong ← expectRun counter "failing cases about types and words of other files" ["test", dir ++ "same-wrong.cases.json"] 66
  for reason in ["the expected stack is not a portable stack: initial stack.held: Hold@item.firth has no field b here",
      "initial stack: Item@item.firth has no field y here", "`twice` is a word of `between.firth`, which does not export it"] do
    expectThat counter s!"the report says: {reason}" (wrong.stdout.contains reason) wrong.stdout
  for (file, name) in [("same", "hh@between.firth"), ("between", "hh")] do
    let run ← expectRun counter s!"check --json {file}.firth" ["check", "--json", dir ++ file ++ ".firth"] 0
    expectThat counter s!"its words and its warning call the word {name}"
      ((run.stdout.splitOn s!"\"{name}\"").length > 2 && run.stdout.contains s!"\"word\":\"{name}\"}" && !run.stdout.contains "hh..") run.stdout
  -- A name the root declares that cannot be an entry is not the word of a file
  -- it cannot see: `far.firth` exports a word of each name of `own.firth`. The
  -- same holds where the root is a library file, whose names have its mark.
  let generic (name : String) := s!"`{name}` is generic: it is compiled for the types a word calls it with, so it cannot be the entry itself. Name a word that calls it, as in `: main ( -- ) ... {name} ... ;`"
  let operation (name : String) := s!"`{name}` is an operation that a type generates: it is compiled where a word calls it, so it cannot be the entry itself. Name a word that calls it, as in `: main ( -- ) ... {name} ... ;`"
  let type (name kind : String) := s!"`{name}` is a {kind}, a type and not a word, so it cannot be the entry. Name a word that uses it"
  let refusals := [("choose", "[5]", generic "choose"), ("Pick.go", "[5]", operation "Pick.go"), ("Kind.stop", "[]", operation "Kind.stop"),
    ("Pair", "[5]", type "Pair" "record"), ("Tone", "[]", type "Tone" "variant"), ("Box", "{}", type "Box" "record"), ("main", "{}", generic "main")]
  for file in ["own", "own-library"] do
    let own := dir ++ file ++ ".firth"
    for (name, input, message) in refusals do
      let _ ← expectRun counter s!"run {name} of {file}.firth, which is no entry"
        (["run", own, "--entry", name] ++ if input == "{}" then [] else ["--stack", input]) 64
        (stdout := some "") (stderr := some s!"firth: {message}\n{usage}")
      let _ ← expectRun counter s!"build {name} of {file}.firth, which is no entry"
        ["build", own, "--entry", name, "-o", ".lake/build/firth-cli-test-own.image"] 64
        (stdout := some "") (stderr := some s!"firth: {message}\n{usage}")
    for (command, options) in [("run", []), ("build", ["-o", ".lake/build/firth-cli-test-own.image"])] do
      let _ ← expectRun counter s!"{command} {file}.firth without an entry, where its main is generic" ([command, own] ++ options) 64
        (stdout := some "") (stderr := some (s!"firth: {command} needs --entry <word>: the program has no `main` that can be the entry; " ++
          s!"it defines `group`, `count`, `via`, `plain`, `group.count`, `picked`, `stopped`\n{usage}"))
    let _ ← expectRun counter s!"cases whose entry {file}.firth declares and is none" ["test", dir ++ file ++ "-wrong.cases.json"] 66
      (stdout := some (lines (refusals.map (fun (name, input, message) => s!"FAIL  {own} {name} {input}: invalid case: {message}") ++
        ["7 cases: 0 passed, 7 failed, 0 disagreed, 0 tool failures"])))
    let far := ["choose", "main", "Pick.go", "Kind.stop", "Pair", "Tone", "Box"].map (s!"\"{·}@far.firth\"")
    let _ ← expectRun counter s!"check --json {file}.firth gives the file of each word of another" ["check", "--json", own] 0
      (stdout := some ("{\"command\":\"check\",\"status\":\"success\",\"warnings\":[],\"words\":[" ++ ",".intercalate far ++
        ",\"group\",\"count\",\"via\",\"plain\",\"group.count\",\"picked\",\"stopped\",\"plain@far.firth\",\"choose\",\"main\"]}\n"))
  -- An instance is no name in a source. The file that is run keeps nothing from it.
  let _ ← expectRun counter "an instance of the root's own generic word is no entry"
    ["run", dir ++ "own-library.firth", "--entry", "choose[Int]", "--stack", "[5]"] 64
    (stdout := some "") (stderr := some ("firth: unknown entry word `choose[Int]`; the program defines `group`, `count`, `via`, " ++
      s!"`plain`, `group.count`, `picked`, `stopped`\n{usage}"))
  -- A file that does not parse is quoted as it is.
  let unparsed ← expectRun counter "a name that looks like a marked one" ["check", dir ++ "unparsed.firth"] 65
  expectThat counter "the name is quoted whole" (unparsed.stdout.contains "Unexpected `low..!`") unparsed.stdout
  let _ ← expectRun counter "run a private word of a file named .firth" ["run", dir ++ ".firth", "--entry", "helper", "--stack", "[4]"] 0
    (stdout := some "[8]\n")
  -- A library file has marks as the root too; `main` and the rest are still
  -- called what the file calls them.
  let _ ← expectRun counter "run a library file that has a private main" ["run", dir ++ "library.firth"] 6 (stdout := some "")
  let _ ← expectRun counter "run a private main of a library by name" ["run", dir ++ "library.firth", "--entry", "main"] 6 (stdout := some "")
  let _ ← expectRun counter "run a private word of a library file" ["run", dir ++ "library.firth", "--entry", "scale", "--stack", "[5]"] 0
    (stdout := some "[15]\n")
  let _ ← expectRun counter "check --json of a library file" ["check", "--json", dir ++ "library.firth"] 0
    (stdout := some "{\"command\":\"check\",\"status\":\"success\",\"warnings\":[],\"words\":[\"triple\",\"scale\",\"main\"]}\n")
  -- A refusal of the compiler, about a private word of a file whose directory
  -- looks as if it had the file's mark: a path is not a name.
  let odd := dir ++ "x..main/main.firth"
  let message := "literal has no v0.1 target representation: int literal exceeds the target integer: 9223372036854775808"
  let _ ← expectRun counter "a compiler refusal of a private word" ["check", odd] 65
    (stdout := some (lines [s!"{odd}: error: the compiler refused `big`: {message}", "  word: big",
      "  code: firth.compile.unsupported-literal", "", s!"{odd}: refused (1 error)"]))
  let refused ← expectRun counter "a compiler refusal of a private word as JSON" ["check", "--json", odd] 65
  expectThat counter "the JSON names the word as the text does"
    (refused.stdout.contains "\"word\":\"big\"" && refused.stdout.contains message && !refused.stdout.contains "big..") refused.stdout
  for (file, count) in [("main", 6), ("library", 4), ("update", 1), ("deep", 5), ("own", 6), ("own-library", 6)] do
    let run ← expectRun counter s!"cases that name private words of {file}.firth" ["test", dir ++ file ++ ".firth"] 0
    expectThat counter s!"every case of {file}.firth ran"
      (run.stdout.contains s!"{count} case{if count == 1 then "" else "s"}: {count} passed, 0 failed, 0 disagreed, 0 tool failures") run.stdout

/-- Generic words of an imported file (`dec.generic-words`): what `check` and
`run` say names the word the source has, never an instance alone. -/
private def generics (counter : IO.Ref Nat) : IO Unit := do
  let dir := "src/agent/cli-fixtures/generic/"
  let _ ← expectRun counter "check a library of generic words alone" ["check", dir ++ "words.firth"] 0
    (stdout := some (dir ++ "words.firth: ok (3 generic words checked, 0 warnings)\n"))
  -- `both` is used at `Bool` and `keep` at `Int`; `helper` is not used.
  let _ ← expectRun counter "check a library of types alone" ["check", dir ++ "types.firth"] 0
    (stdout := some (dir ++ "types.firth: ok (types checked, no words, 0 warnings)\n"))
  let _ ← expectRun counter "an unknown entry of a library of types" ["run", dir ++ "types.firth", "--entry", "nope"] 64
    (stdout := some "") (stderr := some "firth: unknown entry word `nope`; the program declares types and no words\nRun `firth help` for usage.\n")
  let _ ← expectRun counter "an unknown entry of a library of generic words" ["run", dir ++ "words.firth", "--entry", "nope"] 64
    (stdout := some "") (stderr := some "firth: unknown entry word `nope`; every word the program defines is generic, and one is compiled only where another word calls it\nRun `firth help` for usage.\n")
  let _ ← expectRun counter "check a program that imports generic words" ["check", dir ++ "main.firth"] 0
    (stdout := some (dir ++ "main.firth: ok (1 word checked and compiled, 3 generic words checked and compiled as 2 instances, 0 warnings)\n"))
  let _ ← expectRun counter "check --json lists generic words by name" ["check", "--json", dir ++ "main.firth"] 0
    (stdout := some "{\"command\":\"check\",\"status\":\"success\",\"warnings\":[],\"words\":[\"main\",\"both\",\"keep\",\"helper@words.firth\"]}\n")
  let _ ← expectRun counter "run a program that imports generic words" ["run", dir ++ "main.firth",
    "--entry", "main", "--stack", "[7, true]"] 0 (stdout := some "[true, true, 7]\n")
  let _ ← expectRun counter "run a generic word" ["run", dir ++ "main.firth", "--entry", "keep", "--stack", "[7]"] 64
    (stdout := some "") (stderr := some "firth: `keep` is generic: it is compiled for the types a word calls it with, so it cannot be the entry itself. Name a word that calls it, as in `: main ( -- ) ... keep ... ;`\nRun `firth help` for usage.\n")
  let _ ← expectRun counter "run an unknown entry beside generic words" ["run", dir ++ "main.firth", "--entry", "nope"] 64
    (stdout := some "") (stderr := some "firth: unknown entry word `nope`; the program defines `main`\nRun `firth help` for usage.\n")
  let hides := "src/agent/cli-fixtures/hides/"
  let _ ← expectRun counter "check a local that hides an imported word" ["check", hides ++ "main.firth"] 0
    (stdout := some (lines [
      hides ++ "main.firth:2:45: warning: The local `kind` in `a` hides the word `kind` (`" ++ hides ++ "lib.firth`, line 2): in its block, the name is the local's value and does not call the word.",
      " 2 | : a (forall ρ; ρ x:Int -- ρ r:Int) locals { kind } { kind };",
      "   |                                             ^^^^",
      "  hint: If the body means to call the word, or to keep a reader from thinking it does, give the local another name.",
      "  code: firth.elaboration.local-hides-word",
      "",
      hides ++ "main.firth: ok (2 words checked and compiled, 1 warning)"]))
  -- `both` is characters 72 to 75; `dup` is character 41 of line 2.
  let _ ← expectRun counter "check a world given to an imported word that copies it" ["check", dir ++ "copies.firth"] 65
    (stdout := some (lines [
      dir ++ "copies.firth:2:72: error: `both` in `main` is used with `World^linear` for its `T`, but `both` copies or drops a value of that type (words.firth:2:41), and a `World^linear` value must be used exactly once.",
      " 2 | : main (forall ρ; ρ w:World^linear -- ρ w:World^linear v:World^linear) both ;",
      "   |                                                                        ^^^^",
      "  word: main",
      "  hint: Use a word that passes the value on exactly once on every path, or keep the `World^linear` value on the stack and let a quotation work on it there.",
      "  code: firth.linearity.type-argument-copied",
      "",
      dir ++ "copies.firth: refused (1 error)"]))
  let _ ← expectRun counter "check a generic word the compiler refuses" ["check", dir ++ "deep.firth"] 65
    (stdout := some (lines [
      dir ++ "deep.firth: error: the compiler refused `deep`, compiled as `deep[Int]`: target admission bound exceeded: quotation nesting depth 33 exceeds the target bound of 32",
      "  word: deep",
      "  code: firth.compile.target-bound-exceeded",
      "",
      dir ++ "deep.firth: refused (1 error)"]))
  -- Planted: a generic word no word calls, wrong for every type but `Int`.
  let unused ← expectRun counter "check an unused generic word with an error" ["check", dir ++ "unused.firth"] 65
  expectThat counter "the error is in the generic word"
    (unused.stdout.startsWith (dir ++ "unused.firth:1:39: error: `prim +` in `next` takes Int, Int")) unused.stdout

/-- `firth run`. -/
private def runs (counter : IO.Ref Nat) : IO Unit := do
  let root ← checkoutRoot
  let _ ← expectRun counter "run choose-increment true" ["run", "examples/mvp/choose-increment.firth",
    "--entry", "main", "--stack", "[41, true]"] 0 (stdout := some "[42]\n")
  let _ ← expectRun counter "run choose-increment false" ["run", "examples/mvp/choose-increment.firth",
    "--entry", "main", "--stack", "[41, false]"] 0 (stdout := some "[41]\n")
  let _ ← expectRun counter "run sequence result" ["run", "examples/programs/sequences.firth", "--root", ".",
    "--entry", "element", "--stack", "[[7, 8, 9], 2]"] 0 (stdout := some "[9]\n")
  let _ ← expectRun counter "run trap" ["run", "examples/programs/division.firth", "--root", ".",
    "--entry", "divmod", "--stack", "[7, 0]"] 70 (stdout := some "")
    (stderr := some "examples/programs/division.firth: `divmod` trapped with primitive-fault\n  stack at the trap, bottom to top: [7, 0, 7, 0]\n")
  let _ ← expectRun counter "run reaches the step limit" ["run", "examples/programs/sum-to.firth",
    "--entry", "sum-to", "--stack", "[100]", "--fuel", "10"] 70 (stdout := some "")
  -- With no steps allowed the stack before the first step is the starting one.
  let _ ← expectRun counter "run with a step limit of 0" ["run", "examples/programs/sum-to.firth",
    "--entry", "sum-to", "--stack", "[100]", "--fuel", "0"] 70 (stdout := some "")
    (stderr := some "examples/programs/sum-to.firth: `sum-to` reached the limit of 0 steps that --fuel gave\n  stack before the step that would pass it, bottom to top: [100]\n")
  -- `spin` never ends and leaves its stack as it was. A limit past the
  -- 1,000,000 steps of the conformance executor is kept.
  let _ ← expectRun counter "run a word that never ends, with a step limit" ["run",
    "src/agent/cli-fixtures/limits.firth", "--entry", "spin", "--stack", "[5]", "--fuel", "3000000"] 70 (stdout := some "")
    (stderr := some "src/agent/cli-fixtures/limits.firth: `spin` reached the limit of 3000000 steps that --fuel gave\n  stack before the step that would pass it, bottom to top: [5]\n")
  -- A quotation that never returns says the text that it takes from the stack, and
  -- not one that a local holds, though the one it is chosen beside takes none.
  for fixture in ["chosen-forever", "held-forever"] do
    let _ ← expectRun counter s!"run {fixture} up to a step limit" ["run",
      s!"src/agent/cli-fixtures/{fixture}.firth", "--fuel", "5000"] 70 (stdout := some "right\n")
  -- With no --fuel nothing limits the steps: `down` takes 9 for each round and 7
  -- at the end (`executors.firth`), so 3,000,004 here.
  let _ ← expectRun counter "run 3000004 steps with no --fuel" ["run",
    "src/agent/cli-fixtures/executors.firth", "--entry", "down", "--stack", "[333333]"] 0 (stdout := some "[]\n")
  -- Non-tail recursion 300 frames deep, past the conformance executor's 256:
  -- tri 300 = 300 * 301 / 2 = 45150.
  let _ ← expectRun counter "run non-tail recursion 300 frames deep" ["run",
    "src/agent/cli-fixtures/limits.firth", "--entry", "tri", "--stack", "[300]"] 0 (stdout := some "[45150]\n")
  -- Quotations nested 100,000 deep are on the stack a run stops with. At 12,500
  -- `firth-vm` once ended with a native stack overflow, and `run` with 69.
  let nested := "src/agent/cli-fixtures/nested-quotations.firth"
  let _ ← expectRun counter "run a fault over deeply nested quotations" ["run", nested,
    "--entry", "faults", "--stack", "[100000]"] 70 (stdout := some "")
    (stderr := some s!"{nested}: `faults` trapped with primitive-fault\n  stack at the trap, bottom to top: [\"<quotation>\", 1, 0]\n")
  let stopped ← expectRun counter "run deeply nested quotations into a step limit" ["run", nested,
    "--entry", "finishes", "--stack", "[1000000]", "--fuel", "1300000"] 70 (stdout := some "")
  expectThat counter "the step limit over deeply nested quotations is reported"
    (stopped.stderr.startsWith s!"{nested}: `finishes` reached the limit of 1300000 steps that --fuel gave\n" &&
      stopped.stderr.contains "\"<quotation>\"") stopped.stderr
  -- The VM's 4096-value starting stack: 4096 values run, 4097 are refused.
  let zeros (n : Nat) : String := "[" ++ ", ".intercalate (List.replicate n "0") ++ "]"
  let _ ← expectRun counter "run with a starting stack of 4096 values" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", zeros 4096] 0 (stdout := some (zeros 4096 ++ "\n"))
  let _ ← expectRun counter "run with a starting stack of 4097 values is refused" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", zeros 4097] 64 (stdout := some "")
    (stderr := some "firth: --stack: 4097 values, but the VM accepts a starting stack of at most 4096 values\nRun `firth help` for usage.\n")
  let countFile := root / ".lake" / "build" / "firth-cli-test-count.cases.json"
  for (n, status) in [(4096, 0), (4097, 64)] do
    IO.FS.writeFile countFile ("{\"schema\": \"firth.cases.v1\", \"root\": \"../..\", \"source\": \"../../examples/mvp/double.firth\", \"cases\": [" ++
      s!"\{\"entry\": \"main\", \"stack\": {zeros n}, \"expect\": {zeros n}}]}")
    let out ← expectRun counter s!"test a case stack of {n} values" ["test", "--trace", ".lake/build/firth-cli-test-count.cases.json"] status
    if n == 4097 then
      expectThat counter "test a case stack of 4097 values: the reason"
        (out.stderr == "firth: .lake/build/firth-cli-test-count.cases.json: cases[0].stack: 4097 values, but the VM accepts a starting stack of at most 4096 values\nRun `firth help` for usage.\n")
        out.stderr
  -- `run` uses the production executor, whose answer does not grow with the
  -- run. The sum of 0 .. 1999 is 1999 * 2000 / 2 = 1999000. The conformance
  -- executor's answer grows with the run, and passes the 64 MiB output limit
  -- for a sum over 3,000 elements.
  let thousands := "[" ++ ", ".intercalate ((List.range 2000).map toString) ++ "]"
  let _ ← expectRun counter "run sum over 2000 elements" ["run", "examples/programs/sequences.firth", "--root", ".",
    "--entry", "sum", "--stack", s!"[{thousands}]"] 0 (stdout := some "[1999000]\n")
  let _ ← expectRun counter "run refused" ["run", "examples/programs/refused/literal-past-int64.firth",
    "--entry", "one-past-largest"] 65 (stdout := some "")
  let _ ← expectRun counter "run unknown entry" ["run", "examples/mvp/double.firth",
    "--entry", "missing", "--stack", "[21]"] 64 (stdout := some "")
    (stderr := some "firth: unknown entry word `missing`; the program defines `main`\nRun `firth help` for usage.\n")
  let _ ← expectRun counter "run Bool where Int is declared" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", "[true]"] 64 (stdout := some "")
  let _ ← expectRun counter "run stack not JSON" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", "[21"] 64 (stdout := some "")
  let _ ← expectRun counter "run fuel above the limit" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", "[21]", "--fuel", "9007199254740993"] 64 (stdout := some "")
  let _ ← expectRun counter "run fuel with an underscore" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", "[21]", "--fuel", "1_000"] 64 (stdout := some "")
    (stderr := some "firth: --fuel: expected an integer from 0 to 9007199254740992\nRun `firth help` for usage.\n")
  for bad in ["", "+5"] do
    let _ ← expectRun counter s!"run fuel {bad.quote}" ["run", "examples/mvp/double.firth",
      "--entry", "main", "--stack", "[21]", "--fuel", bad] 64 (stdout := some "")
  let _ ← expectRun counter "run without --entry" ["run", "examples/mvp/double.firth"] 64
  let _ ← expectRun counter "run with a missing VM" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", "[21]", "--vm", "/nonexistent/firth-vm"] 69 (stdout := some "")
    (stderr := some "firth: --vm names /nonexistent/firth-vm, which is not a file\n")
  let _ ← expectRun counter "run an unreadable file" ["run", "examples/mvp/no-such-file.firth",
    "--entry", "main"] 69 (stdout := some "")
    (stderr := some "firth: examples/mvp/no-such-file.firth: no such file\n")
  let _ ← expectRun counter "run the largest fuel" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", "[21]", "--fuel", "9007199254740992"] 0 (stdout := some "[42]\n")
  let _ ← expectRun counter "run an exponent-form --stack" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", "[2.1e1]"] 64 (stdout := some "")
    (stderr := some "firth: --stack: a number has a fraction or an exponent; only integers are accepted\nRun `firth help` for usage.\n")
  let _ ← expectRun counter "run an exponent without a fraction" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", "[21e0]"] 64 (stdout := some "")
  let _ ← expectRun counter "run an uppercase exponent" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", "[21E0]"] 64 (stdout := some "")
    (stderr := some "firth: --stack: a number has a fraction or an exponent; only integers are accepted\nRun `firth help` for usage.\n")
  -- `allocate.firth` imports `std:core.firth`; the partial case uses its
  -- `core.min-int`, so 5 of 7 requested are allocated, reason 1.
  let _ ← expectRun counter "run a program with an import" ["run", "examples/programs/allocate.firth",
    "--entry", "allocate", "--stack", "[5, 7, false]"] 0 (stdout := some "[0, 5, 1]\n")
  let _ ← expectRun counter "run an import that leaves the root" ["run", "examples/inventory/policy-change/partial.firth",
    "--entry", "allocate-batch"] 65 (stdout := some "")
  let above ← expectRun counter "check an import that leaves the root" ["check", "examples/inventory/policy-change/partial.firth"] 65
  expectThat counter "the hint for an import that leaves the root names --root"
    ((above.stdout.splitOn "name a directory that holds both with `--root DIR`").length == 2) above.stdout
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

/-- A VM one of whose executors' answers, the production one's or the
conformance one's, goes through `sed`. -/
private def editing (name : String) (production : Bool) (sed : String) : IO System.FilePath := do
  let path := (← checkoutRoot) / ".lake" / "build" / s!"firth-cli-test-{name}-vm.sh"
  let real := shq (← findVm none)
  let edited := s!"printf '%s' \"$request\" | {real} vm-run | sed '{sed}'"
  let whole := s!"printf '%s' \"$request\" | {real} vm-run"
  IO.FS.writeFile path (s!"#!/bin/sh\nrequest=$(cat)\ncase \"$request\" in *'\"executor\":\"production\"'*) " ++
    s!"{if production then edited else whole};; *) {if production then whole else edited};; esac\n")
  IO.setAccessRights path { user := { read := true, write := true, execution := true } }
  pure path

/-- The four executors of `firth test`, and the limits that only two of them
have (`dec.firth-test-executors`). The costs and the step counts are worked out
by hand in `src/agent/cli-fixtures/executors.firth`. -/
private def executors (counter : IO.Ref Nat) : IO Unit := do
  let build := (← checkoutRoot) / ".lake" / "build"
  let cases := build / "firth-cli-test-executors.cases.json"
  let run (name items : String) (status : UInt32) (expected : List String) (options : List String := []) : IO Unit := do
    IO.FS.writeFile cases ("{\"schema\": \"firth.cases.v1\", \"root\": \"../..\", " ++
      "\"source\": \"../../src/agent/cli-fixtures/executors.firth\", \"cases\": [" ++ items ++ "]}")
    let _ ← expectRun counter name (["test", cases.toString] ++ options) status (stdout := some (lines expected))
  let frames := " (reference and production executor agree; conformance executor and target semantics stopped at their limit of 256 frames)"
  let steps := " (reference and production executor agree; conformance executor and target semantics stopped at their limit of 1000000 steps)"
  let alone (n : Nat) := s!"; {n} passed on the reference and the production executor alone, past a limit of the other two"
  let deep (n expected : Nat) := s!"\{\"name\": \"deep {n}\", \"entry\": \"deep\", \"stack\": [{n}], \"expect\": [{expected}]}"
  run "test at the limit of 256 frames and past it" (", ".intercalate [deep 255 255, deep 256 256, deep 2000 2000,
      deep 300 301, "{\"name\": \"a fault\", \"entry\": \"deep-fault\", \"stack\": [300], \"expect_trap\": \"primitive-fault\"}",
      "{\"name\": \"another fault\", \"entry\": \"deep-fault\", \"stack\": [300], \"expect_trap\": \"resource-fault\"}"]) 66 [
    "ok    deep 255: [255] (kernel cost 2813)",
    "ok    deep 256: [256] (kernel cost 2824)" ++ frames,
    "ok    deep 2000: [2000] (kernel cost 22008)" ++ frames,
    "FAIL  deep 300: wrong result: expected [301], the reference and the production executor gave [300]",
    "ok    a fault: the reference and the production executor trapped with primitive-fault" ++ frames,
    "FAIL  another fault: wrong result: expected the fault resource-fault, the reference and the production executor trapped with primitive-fault",
    "6 cases: 4 passed, 2 failed, 0 disagreed, 0 tool failures" ++ alone 3]
  let counted (steps results : String) (fuel : Nat) :=
    s!"\{\"name\": \"{steps}\", \"entry\": \"steps-{steps}\", \"stack\": [], \"fuel\": {fuel}, \"expect\": {results}}"
  run "test at the limit of 1000000 steps and past it"
    (counted "1000000" "[7]" 3000000 ++ ", " ++ counted "1000001" "[7, 7]" 3000000) 0 [
    "ok    1000000: [7] (kernel cost 1000000)",
    "ok    1000001: [7, 7] (kernel cost 1000001)" ++ steps,
    "2 cases: 2 passed, 0 failed, 0 disagreed, 0 tool failures" ++ alone 1]
  run "test a budget over 1000000 that is too small" (counted "1000001" "[7, 7]" 1000000) 66 [
    "FAIL  1000001: every executor ran out of fuel (1000000 steps), which is inconclusive; raise the case's `fuel`",
    "1 case: 0 passed, 1 failed, 0 disagreed, 0 tool failures"]
  -- Programs: 300 lines in reverse, and output before a fault.
  let line (n : Nat) := s!"line {n}\n"
  let numbers := List.range 300
  let input := Json.str (String.join (numbers.map line))
  let output := String.join (numbers.reverse.map line)
  let world (expected : String) := s!"\{\"name\": \"reverse\", \"world\": \{\"stdin\": {input.compress}}, " ++
    s!"\"expect_world\": \{\"stdout\": {(Json.str expected).compress}, \"stdin_rest\": \"\"}}"
  IO.FS.writeFile cases ("{\"schema\": \"firth.cases.v1\", \"root\": \"../..\", " ++
    "\"source\": \"../../src/agent/cli-fixtures/executors.firth\", \"cases\": [" ++ world output ++ "]}")
  let ran ← expectRun counter "test 300 lines in reverse" ["test", cases.toString] 0
  expectThat counter "test 300 lines in reverse: past the frames of two executors"
    ((ran.stdout.splitOn frames).length == 2) ran.stdout
  IO.FS.writeFile cases ("{\"schema\": \"firth.cases.v1\", \"root\": \"../..\", " ++
    "\"source\": \"../../src/agent/cli-fixtures/executors.firth\", \"cases\": [" ++ world (output ++ "x") ++ "]}")
  let _ ← expectRun counter "test 300 lines in reverse, a byte more expected" ["test", cases.toString] 66
  run "test output before a fault past the limit"
    "{\"name\": \"f\", \"entry\": \"fault-past-limit\", \"world\": {}, \"expect_trap\": \"primitive-fault\", \"expect_world\": {\"stdout\": \"before\\n\"}}" 0 [
    "ok    f: the reference and the production executor trapped with primitive-fault, stdout \"before\\n\"" ++ frames,
    "1 case: 1 passed, 0 failed, 0 disagreed, 0 tool failures" ++ alone 1]
  -- 128 levels over 400 integers: 129 * 400. The stack at each step is no part
  -- of an answer, unless `--trace` asks for it.
  let held := s!"\{\"name\": \"held\", \"entry\": \"held\", \"stack\": [{(Json.arr (Array.replicate 400 (9 : Json))).compress}, 128], \"expect\": [51600]}"
  IO.FS.writeFile cases ("{\"schema\": \"firth.cases.v1\", \"root\": \"../..\", " ++
    "\"source\": \"../../src/agent/cli-fixtures/executors.firth\", \"cases\": [" ++ held ++ "]}")
  let _ ← expectRun counter "test 128 levels over a sequence" ["test", cases.toString] 0
  -- And over nested data, 100 rows of four integers: 129 * 100.
  let row := (Json.arr (Array.replicate 100 (Json.arr (Array.replicate 4 (9 : Json))))).compress
  IO.FS.writeFile cases ("{\"schema\": \"firth.cases.v1\", \"root\": \"../..\", " ++
    "\"source\": \"../../src/agent/cli-fixtures/executors.firth\", \"cases\": [" ++
    s!"\{\"name\": \"rows\", \"entry\": \"held-rows\", \"stack\": [{row}, 128], \"expect\": [12900]}" ++ "]}")
  let _ ← expectRun counter "test 128 levels over nested data" ["test", cases.toString] 0
  IO.FS.writeFile cases ("{\"schema\": \"firth.cases.v1\", \"root\": \"../..\", " ++
    "\"source\": \"../../src/agent/cli-fixtures/executors.firth\", \"cases\": [" ++ held ++ "]}")
  let large ← expectRun counter "test --trace 128 levels over a sequence" ["test", cases.toString, "--trace"] 69
  expectThat counter "test --trace 128 levels over a sequence: the answer is too large"
    ((large.stdout.splitOn "is larger than 67108864 bytes").length == 2) large.stdout
  run "test --trace past a limit fails" (deep 255 255 ++ ", " ++ deep 256 256) 66 [
    "ok    deep 255: [255] (kernel cost 2813, trace unsupported-quotation-values)",
    "FAIL  deep 256: --trace compares every step, and the conformance executor and the target semantics stopped at their limit of 256 frames; without --trace the reference and the production executor judge this case",
    "2 cases: 1 passed, 1 failed, 0 disagreed, 0 tool failures"] ["--trace"]
  run "test --trace with a budget over 1000000" (counted "1000000" "[7]" 3000000) 0 [
    "ok    1000000: [7] (kernel cost 1000000, trace unsupported-quotation-values)",
    "1 case: 1 passed, 0 failed, 0 disagreed, 0 tool failures"] ["--trace"]
  -- A VM one of whose executors is wrong, on cases within the limits and on
  -- ones past them, where the conformance executor's answer cannot show it.
  let fault := "{\"name\": \"deep-fault 3\", \"entry\": \"deep-fault\", \"stack\": [3], \"expect_trap\": \"primitive-fault\"}"
  let lines := "{\"name\": \"deep lines\", \"entry\": \"main\", \"world\": {\"stdin\": \"a\\nb\\n\"}, \"expect_world\": {\"stdout\": \"b\\na\\n\", \"stdin_rest\": \"\"}}"
  for (name, production, sed, item, status, shown) in [
      ("a production stack", true, "s/\"value\":255}/\"value\":254}/", deep 255 255, 67, ": the final stack differs: conformance executor "),
      ("a production fault", true, "s/\"primitive-fault\"/\"stack-fault\"/", fault, 67, ": the fault differs: conformance executor "),
      ("a production subcode", true, "s/\"trap_subcode\":\"\"/\"trap_subcode\":\"other\"/", fault, 67, ": the fault's subcode differs: conformance executor "),
      ("a production total cost", true, "s/\"total\":/\"total\":1/", deep 255 255, 67, ": the cost differs: conformance executor "),
      ("a production world", true, "s/\"stderr\":\"\"/\"stderr\":\"x\"/", lines, 67, ": the world differs: conformance executor "),
      ("a production world's form", true, "s/{\"states\"/{\"state\"/", lines, 69, "vm-run (production): the `world_observation` is not an object holding a `states` array"),
      ("a faulting charge above the cost", true, "s/\"fault_kernel_cost\":1/\"fault_kernel_cost\":36/", fault, 69, "`fault_kernel_cost` must be a part of the kernel cost for a trap, and null otherwise"),
      ("a faulting charge without a fault", true, "s/\"fault_kernel_cost\":null/\"fault_kernel_cost\":0/", deep 255 255, 69, "`fault_kernel_cost` must be a part of the kernel cost for a trap, and null otherwise"),
      ("a conformance stack", false, "s/\"value\":255}/\"value\":254}/", deep 255 255, 67, "target semantics: stack[0] (bottom is 0) differs: "),
      ("a conformance answer without frames", false, "s/\"live_frames\":0,//", deep 255 255, 69, "vm-run: the answer has no `live_frames`"),
      ("a trace that was not asked for", false, "s/\"trace\":null/\"trace\":[]/", deep 255 255, 69, "vm-run: the answer has a `trace`, and none was asked for"),
      ("a production stack past the limit", true, "s/\"value\":300}/\"value\":299}/", deep 300 300, 67, "final stack: reference "),
      ("a production cost past the limit", true, "s/\"kernel\":3308}/\"kernel\":3309}/", deep 300 300, 67, "cost: reference 3308, production executor 3309 "),
      ("a conformance stop with a frame too few", false, "s/\"live_frames\":256/\"live_frames\":255/", deep 300 300, 67, ": the status differs: conformance executor "),
      ("a conformance stop with a stack", false, "s/\"stack\":null/\"stack\":[]/", deep 300 300, 69, "vm-run: the answer has a `stack` where a budget ended a run without a trace")] do
    let vm ← editing "executor" production sed
    IO.FS.writeFile cases ("{\"schema\": \"firth.cases.v1\", \"root\": \"../..\", " ++
      "\"source\": \"../../src/agent/cli-fixtures/executors.firth\", \"cases\": [" ++ item ++ "]}")
    let ran ← expectRun counter s!"test with {name} changed" ["test", cases.toString, "--vm", vm.toString] status
    let kind := if status == 67 then "DIFF  deep" else "ERROR deep"
    expectThat counter s!"test with {name} changed is reported as that"
      (ran.stdout.startsWith kind && (ran.stdout.splitOn shown).length == 2) ran.stdout
  -- A value of a private record, changed: the message names its type as the file
  -- does. Within the limits it is the conformance executor's, past them the
  -- production executor's, and last a value that is not one of the type's.
  for (name, production, sed, item, status, shown) in [
      ("a private record past the limit", true, "s/\"n\":300}/\"n\":299}/", "300", 67, "production executor "),
      ("a private record within the limits", false, "s/\"n\":3}/\"n\":2}/", "3", 67, "VM "),
      ("a private record that is malformed", true, "s/\"n\":300}/\"m\":300}/", "300", 69, "Level")] do
    let vm ← editing "executor" production sed
    IO.FS.writeFile cases ("{\"schema\": \"firth.cases.v1\", \"root\": \"../..\", " ++
      "\"source\": \"../../src/agent/cli-fixtures/private/deep.firth\", \"cases\": [" ++
      "{\"entry\": \"boxed\", \"stack\": [" ++ item ++ "], \"expect\": [{\"n\": " ++ item ++ "}]}]}")
    let ran ← expectRun counter s!"test with {name} changed" ["test", cases.toString, "--vm", vm.toString] status
    expectThat counter s!"test with {name} changed names its type as written"
      (ran.stdout.contains shown && ran.stdout.contains "Level" && !ran.stdout.contains "Level..") ran.stdout
  -- `decide` on what the four answered, and on each answer changed.
  let loaded ← Pipeline.load "src/agent/cli-fixtures/executors.firth" none
  let elaboration ← Pipeline.elaborate loaded "unit"
  let observe (entry : String) (stack : List Json) (fuel : Nat) : IO (Json × Json × Json × Json) := do
    let compiled ← Pipeline.compile loaded elaboration entry "unit"
    let stack ← IO.ofExcept (Pipeline.initialValues (.arr stack.toArray))
    let request := Pipeline.vmRequest compiled stack (min fuel maxFuel) "unit" (trace := false)
    let vm ← findVm none
    pure (← Pipeline.runVm vm request "unit", ← Pipeline.runTarget request "unit",
      ← Pipeline.runVm vm (Pipeline.vmProductionRequest compiled stack fuel "unit") "unit",
      ← Pipeline.runReference elaboration entry stack fuel "unit" (trace := false))
  let set (path : List String) (value : Json) (observation : Json) : Json := match path with
    | [outer, inner] => observation.setObjVal! outer (((member observation outer).getD .null).setObjVal! inner value)
    | key :: _ => observation.setObjVal! key value
    | [] => observation
  -- Each changed answer is refused by the comparison it is meant for, which its
  -- message tells.
  let disagrees (name : String) (v t p r : Json) (fuel : Nat) (shown : String) : IO Unit :=
    match decide v t p r "unit" fuel with
    | .disagreed message =>
        expectThat counter s!"decide: {name} is a disagreement, and says so" ((message.splitOn shown).length == 2) message
    | _ => expectThat counter s!"decide: {name} is a disagreement" false
  -- Within the limits the production answer is compared with the conformance
  -- one, and the target's must say how many frames it held.
  let (v, t, p, r) ← observe "deep-fault" [(3 : Json)] defaultFuel
  expectThat counter "decide: another status of the production executor is a disagreement"
    (match decide v t (set ["status"] (.str "success") p) r "unit" defaultFuel with
     | .disagreed message => (message.splitOn "the status differs: conformance executor ").length == 2
     | _ => false)
  Pipeline.expectRun "target-run" t
  let without ← (Pipeline.expectRun "target-run" (match t with
    | .obj members => .obj (members.erase "live_frames")
    | other => other)).toBaseIO
  expectThat counter "a target answer without `live_frames` is refused"
    (match without with
     | .error error => ((toString error).splitOn "target-run: the answer has no `live_frames`").length == 2
     | .ok () => false)
  let (v, t, p, r) ← observe "deep" [(300 : Json)] defaultFuel
  expectThat counter "decide: past 256 frames the other two decide"
    (match decide v t p r "unit" defaultFuel with
     | .agreed agreement => agreement.limit == some .frames && agreement.kernelCost == 3308
     | _ => false)
  expectThat counter "the limited executors hold 256 frames when they stop, and show no stack"
    ([v, t].all fun answer => member answer "live_frames" == some (256 : Json) && member answer "stack" == some .null)
  let fewer := set ["live_frames"] (255 : Json)
  let shownStack ← (Pipeline.expectRun "vm-run" (set ["stack"] (.arr #[]) v) (trace := false)).toBaseIO
  expectThat counter "a stack where a budget ended a run without a trace is refused"
    (match shownStack with
     | .error error => ((toString error).splitOn "vm-run: the answer has a `stack` where a budget ended").length == 2
     | .ok () => false)
  let seven := Json.arr #[Json.mkObj [("kind", .str "literal"), ("literal", Json.mkObj [("type", .str "int"), ("value", (7 : Json))])]]
  let world := Json.mkObj [("states", .arr #[(1 : Json)])]
  disagrees "both limited executors stopping with 255 frames" (fewer v) (set ["live_frames"] (255 : Json) t) p r defaultFuel "the status differs: conformance executor "
  disagrees "only the target semantics showing 255 frames" v (set ["live_frames"] (255 : Json) t) p r defaultFuel "the status differs: conformance executor "
  disagrees "another subcode for the stop" (set ["trap_subcode"] (.str "allocation-failure") v)
    (set ["trap_subcode"] (.str "allocation-failure") t) p r defaultFuel "the status differs: conformance executor "
  disagrees "a production run shorter than the limited ones" v t (set ["cost", "steps"] (100 : Json) p) r defaultFuel "stopped at their limit of 256 frames after "
  disagrees "a different stack in the reference" v t p (set ["stack"] seven r) defaultFuel "final stack: reference "
  disagrees "a different cost in the reference" v t p (set ["cost", "total"] (3309 : Json) r) defaultFuel "cost: reference "
  disagrees "a world in the reference alone" v t p (set ["world_observation"] world r) defaultFuel "the reference shows a world in a run that was given none"
  disagrees "a world in the conformance executor alone" (set ["world_observation"] world v) t p r defaultFuel "the conformance executor shows a world in a run that was given none"
  let (v, t, p, r) ← observe "deep-fault" [(300 : Json)] defaultFuel
  disagrees "another charge for the instruction that faulted" v t (set ["fault_kernel_cost"] (0 : Json) p) r defaultFuel "cost: reference "
  disagrees "another fault in the reference" v t p (set ["trap"] (.str "stack-fault") r) defaultFuel "the production executor stopped with \"trap\" \"primitive-fault\", the reference with \"trap\" \"stack-fault\""
  expectThat counter "decide: a production executor at a limit of its own gives no result"
    (decide v t (set ["status"] (.str "limit") (set ["limit"] (.str "frame-limit") p)) r "unit" defaultFuel matches .unsupported _)
  let (v, t, p, r) ← observe "steps-1000001" [] 3000000
  expectThat counter "decide: past 1000000 steps the other two decide"
    (match decide v t p r "unit" 3000000 with
     | .agreed agreement => agreement.limit == some .steps
     | _ => false)
  -- One step less in every count that shows it, so that only `limitOf` can tell.
  let short (observation : Json) : Json := ["steps", "instructions", "total", "kernel"].foldl (init := observation)
    fun observation key => match ((member observation "cost").bind (member · key)).bind asInt? with
      | some count => set ["cost", key] (toJson (count - 1)) observation
      | none => observation
  disagrees "both limited executors stopping after 999999 steps" (short v) (short t) p r 3000000
    "the status differs: conformance executor "
  disagrees "a stop on the last step of a run that finished" v t (set ["cost", "steps"] (1000000 : Json) p) r 3000000 "stopped at their limit of 1000000 steps after 1000000 steps"

/-- `firth test` and its planted bugs. -/
private def tests (counter : IO.Ref Nat) : IO Unit := do
  let planted ← expectRun counter "test planted cases" ["test", "--trace", "src/agent/cli-fixtures/planted.cases.json"] 66
  for line in [
      "ok    fact 5: [120] (kernel cost 75, trace unsupported-quotation-values)",
      "FAIL  planted wrong stack: wrong result: expected [121], every executor gave [120]",
      "FAIL  planted Bool for Int: wrong result: expected [true], every executor gave [1]",
      "ok    refused literal: refused with firth.compile.unsupported-literal",
      "FAIL  planted wrong refusal code: wrong refusal: expected firth.linearity.copy, refused with firth.compile.unsupported-literal",
      "FAIL  planted refusal of an accepted program: expected a refusal with firth.compile.unsupported-literal, but the program was accepted",
      "ok    zero divisor: every executor trapped with primitive-fault",
      "FAIL  planted wrong fault: wrong result: expected the fault stack-fault, every executor trapped with primitive-fault",
      "8 cases: 3 passed, 5 failed, 0 disagreed, 0 tool failures"] do
    expectThat counter s!"test planted cases prints `{line}`" ((planted.stdout.splitOn "\n").contains line) planted.stdout
  let _ ← expectRun counter "test agreeing case" ["test", "src/agent/cli-fixtures/agree.cases.json"] 0
  let _ ← expectRun counter "test --trace agreeing case" ["test", "src/agent/cli-fixtures/agree.cases.json", "--trace"] 0
    (stdout := some (lines ["ok    fact 5: [120] (kernel cost 75, trace unsupported-quotation-values)",
      "1 case: 1 passed, 0 failed, 0 disagreed, 0 tool failures"]))
  -- A VM whose final stack says 121 where the program computes 120.
  let root ← checkoutRoot
  let real ← findVm none
  let script := root / ".lake" / "build" / "firth-cli-test-planted-vm.sh"
  IO.FS.writeFile script s!"#!/bin/sh\n{shq real} vm-run | sed 's/\"value\":120}/\"value\":121}/'\n"
  IO.setAccessRights script { user := { read := true, write := true, execution := true } }
  let diff ← expectRun counter "test planted disagreement" ["test", "--trace", "src/agent/cli-fixtures/agree.cases.json",
    "--vm", script.toString] 67
  let out := diff.stdout.splitOn "\n"
  expectThat counter "test planted disagreement is reported as one, with each executor's result"
    (out.any (·.startsWith "DIFF  fact 5: the executors disagree: ") &&
     out.contains "        production:      success, stack [121], cost total 81, kernel 75" &&
     out.contains "        conformance:     success, stack [121], cost total 81, kernel 75" &&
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
  let _ ← expectRun counter "test too little fuel" ["test", "--trace", "src/agent/cli-fixtures/fuel.cases.json"] 66
    (stdout := some (lines [
      "FAIL  fact 5 on 3 steps: every executor ran out of fuel (3 steps), which is inconclusive; raise the case's `fuel`",
      "FAIL  divmod 7 0 on 2 steps: every executor ran out of fuel (2 steps), which is inconclusive; raise the case's `fuel`",
      "FAIL  fact 5 on 75 steps: the reference interpreter ran out of fuel (75 steps) where the VM, which agrees with the target semantics, did not: the reference spends fuel on administrative steps the VM does not count, so this is inconclusive; raise the case's `fuel`",
      "3 cases: 0 passed, 3 failed, 0 disagreed, 0 tool failures"]))
  -- A quotation on a trap stack: the comparison cannot judge it, so each
  -- case is a tool failure whatever it expects, never a pass.
  let _ ← expectRun counter "test a trap with a quotation on the stack" ["test", "--trace", "src/agent/cli-fixtures/qtrap.cases.json"] 69
    (stdout := some (lines [
      "ERROR expects the fault: tool failure: expects the fault: a final stack holds a quotation; body/capture equivalence is not implemented",
      "ERROR expects a stack: tool failure: expects a stack: a final stack holds a quotation; body/capture equivalence is not implemented",
      "2 cases: 0 passed, 0 failed, 0 disagreed, 2 tool failures"]))
  -- Quotations nested 30,000 deep. This guards the VM: one that copies what is
  -- nested at each step takes hours, and one that writes it out by native recursion
  -- ends with 134. It does not guard the reference runner: one that builds the text
  -- of a quotation again at each level passes too, only later (45 s was measured).
  let deep ← expectRun counter "test deeply nested quotations" ["test", "src/agent/cli-fixtures/nested-quotations.cases.json"] 69
  expectThat counter "deeply nested quotations are dropped, or left on the stack of a fault"
    (match deep.stdout.splitOn "\n" with
      | [finishes, faults, total, ""] =>
          finishes.startsWith "ok    finishes: [1] (kernel cost " &&
          faults == "ERROR faults: tool failure: faults: a final stack holds a quotation; body/capture equivalence is not implemented" &&
          total == "2 cases: 1 passed, 0 failed, 0 disagreed, 1 tool failure"
      | _ => false) deep.stdout
  -- An i64 overflow faults on every executor (`dec.int64-arithmetic`): a
  -- passing case, unless a quotation on the stack keeps it from being judged.
  let _ ← expectRun counter "test an overflow, without and with a quotation on the stack" ["test", "--trace", "src/agent/cli-fixtures/qovf.cases.json"] 69
    (stdout := some (lines [
      "ok    overflow: every executor trapped with primitive-fault",
      "ERROR overflow with a quotation: tool failure: overflow with a quotation: a final stack holds a quotation; body/capture equivalence is not implemented",
      "2 cases: 1 passed, 0 failed, 0 disagreed, 1 tool failure"]))
  -- The overflow cases of `examples/programs/cases.json`, with the stack at the
  -- trap worked out by hand from the source: the faulting primitive's operands
  -- are still there. 21! leaves i64 at its last product but two, 21*20*...*4
  -- times 3.
  for (file, entry, stack, atTrap) in [
      ("factorial", "fact", "[21]", "[8515157028618240000, 3]"),
      ("division", "divmod", "[-9223372036854775808, -1]",
        "[-9223372036854775808, -1, -9223372036854775808, -1]"),
      ("signed", "diff", "[0, -9223372036854775808]", "[0, -9223372036854775808]"),
      ("signed", "diff", "[9223372036854775807, -1]", "[9223372036854775807, -1]")] do
    let _ ← expectRun counter s!"run {entry} {stack} overflows" ["run", s!"examples/programs/{file}.firth",
      "--entry", entry, "--stack", stack] 70 (stdout := some "")
      (stderr := some s!"examples/programs/{file}.firth: `{entry}` trapped with primitive-fault\n  stack at the trap, bottom to top: {atTrap}\n")
  let _ ← expectRun counter "run a trap with a quotation on the stack" ["run", "src/agent/cli-fixtures/qtrap.firth",
    "--entry", "main"] 70 (stdout := some "")
    (stderr := some "src/agent/cli-fixtures/qtrap.firth: `main` trapped with primitive-fault\n  stack at the trap, bottom to top: [\"<quotation>\", 1, 0]\n")
  let _ ← expectRun counter "test a fault after the trace limit" ["test", "src/agent/cli-fixtures/long-trap.cases.json"] 0
    (stdout := some (lines ["ok    fault after the trace limit: every executor trapped with primitive-fault",
      "1 case: 1 passed, 0 failed, 0 disagreed, 0 tool failures"]))
  let _ ← expectRun counter "test --trace a fault after the trace limit" ["test", "--trace", "src/agent/cli-fixtures/long-trap.cases.json"] 69
    (stdout := some (lines [
      "ERROR fault after the trace limit: tool failure: fault after the trace limit: the run faulted after the VM's trace reached its 4096-event limit, so the faulting instruction's charges cannot be taken off the VM's cost and the costs cannot be compared",
      "1 case: 0 passed, 0 failed, 0 disagreed, 1 tool failure"]))
  let _ ← expectRun counter "test a run that finishes on the 4096th step" ["test", "--trace", "src/agent/cli-fixtures/edge-complete.cases.json"] 0
    (stdout := some (lines ["ok    finish on the 4096th step: [7] (kernel cost 4096, trace agreed)",
      "1 case: 1 passed, 0 failed, 0 disagreed, 0 tool failures"]))
  -- A fault on exactly the 4096th step is the last event the VM keeps: the
  -- trace is whole and the run is compared.
  let _ ← expectRun counter "test a fault on the 4096th step" ["test", "--trace", "src/agent/cli-fixtures/edge-trap.cases.json"] 0
    (stdout := some (lines [
      "ok    fault on the 4096th step: every executor trapped with primitive-fault",
      "1 case: 1 passed, 0 failed, 0 disagreed, 0 tool failures"]))
  -- Names: those the file gives are reserved before any is made up, so a
  -- made-up name that one of them takes is made unique instead.
  let made := ".lake/build/../../examples/mvp/double.firth main [21]"
  let namesFile := root / ".lake" / "build" / "firth-cli-test-names.cases.json"
  IO.FS.writeFile namesFile ("{\"schema\": \"firth.cases.v1\", \"root\": \"../..\", \"source\": \"../../examples/mvp/double.firth\", \"cases\": [" ++
    "{\"entry\": \"main\", \"stack\": [21], \"expect\": [42]}, " ++
    s!"\{\"name\": \"{made}\", \"entry\": \"main\", \"stack\": [21], \"expect\": [42]}]}")
  let names ← expectRun counter "test a made-up name that a later case gives" ["test", "--trace", ".lake/build/firth-cli-test-names.cases.json"] 0
  let nameLines := names.stdout.splitOn "\n"
  expectThat counter "test a made-up name that a later case gives: both names"
    (nameLines.any (·.startsWith s!"ok    {made} (cases[0]): [42]") && nameLines.any (·.startsWith s!"ok    {made}: [42]"))
    names.stdout
  -- A made-up name whose first suffix is taken too gets a count.
  IO.FS.writeFile namesFile ("{\"schema\": \"firth.cases.v1\", \"root\": \"../..\", \"source\": \"../../examples/mvp/double.firth\", \"cases\": [" ++
    "{\"entry\": \"main\", \"stack\": [21], \"expect\": [42]}, " ++
    s!"\{\"name\": \"{made}\", \"entry\": \"main\", \"stack\": [21], \"expect\": [42]}, " ++
    s!"\{\"name\": \"{made} (cases[0])\", \"entry\": \"main\", \"stack\": [21], \"expect\": [42]}]}")
  let names2 ← expectRun counter "test a made-up name whose first suffix is taken" ["test", "--trace", ".lake/build/firth-cli-test-names.cases.json"] 0
  expectThat counter "test a made-up name whose first suffix is taken: the count"
    ((names2.stdout.splitOn "\n").any (·.startsWith s!"ok    {made} (cases[0], 2): [42]")) names2.stdout
  -- A generated name or a printed Text value cannot break or forge a line:
  -- U+2028, U+0085 and DEL are written as \u escapes.
  let forgeFile := root / ".lake" / "build" / "firth-cli-test-forge.cases.json"
  IO.FS.writeFile forgeFile ("{\"schema\": \"firth.cases.v1\", \"root\": \"../..\", \"source\": \"../../src/agent/cli-fixtures/text.firth\", \"cases\": [" ++
    "{\"entry\": \"same\", \"stack\": [\"x\\u2028ok    forged\"], \"expect\": [\"nope\"]}, " ++
    "{\"name\": \"named\", \"entry\": \"same\", \"stack\": [\"y\\u0085ok    forged\\u007f\"], \"expect\": [\"z\\u2029\"]}]}")
  let forged ← expectRun counter "test values that would forge a result line" ["test", "--trace", ".lake/build/firth-cli-test-forge.cases.json"] 66
  expectThat counter "test values that would forge a result line: no separator, C1 or DEL printed"
    (!forged.stdout.any (fun c => c == '\u2028' || c == '\u2029' || c == '\u0085' || c == '\u007f') &&
     (forged.stdout.splitOn "\\u2028ok    forged").length > 1 &&
     (forged.stdout.splitOn "\n").length == 4)
    forged.stdout
  -- A fault on step 4097, the first past the trace limit, cannot be compared.
  let _ ← expectRun counter "test a fault on the 4097th step" ["test", "--trace", "src/agent/cli-fixtures/edge-trap-4097.cases.json"] 69
    (stdout := some (lines [
      "ERROR fault on the 4097th step: tool failure: fault on the 4097th step: the run faulted after the VM's trace reached its 4096-event limit, so the faulting instruction's charges cannot be taken off the VM's cost and the costs cannot be compared",
      "1 case: 0 passed, 0 failed, 0 disagreed, 1 tool failure"]))
  -- Wrong Text expectations, written by hand, must fail.
  let _ ← expectRun counter "test planted wrong Text expectations" ["test", "--trace", "src/agent/cli-fixtures/text-planted.cases.json"] 66
    (stdout := some (lines [
      "FAIL  planted join order: wrong result: expected [\"cdab\"], every executor gave [\"abcd\"]",
      "FAIL  planted lost byte: wrong result: expected [{\"bytes\":[255]}], every executor gave [{\"bytes\":[255,0]}]",
      "2 cases: 0 passed, 2 failed, 0 disagreed, 0 tool failures"]))
  -- The size limit, at its edge: a file of exactly 1 MiB is read, one byte
  -- more is refused (64) without being read whole.
  let sizeFile := root / ".lake" / "build" / "firth-cli-test-size.cases.json"
  let sized (size : Nat) : IO Unit := do
    let head := "{\"schema\": \"firth.cases.v1\", \"root\": \"../..\", \"source\": \"../../examples/mvp/double.firth\", \"cases\": [{\"entry\": \"main\", \"stack\": [21], \"expect\": [42]}], \"comment\": \""
    let tail := "\"}"
    IO.FS.writeFile sizeFile (head ++ String.ofList (List.replicate (size - head.length - tail.length) 'x') ++ tail)
  sized (1024 * 1024)
  let _ ← expectRun counter "test a case file of exactly 1 MiB" ["test", "--trace", ".lake/build/firth-cli-test-size.cases.json"] 0
  sized (1024 * 1024 + 1)
  let _ ← expectRun counter "test a case file one byte over 1 MiB" ["test", ".lake/build/firth-cli-test-size.cases.json"] 64
    (stdout := some "")
    (stderr := some "firth: .lake/build/firth-cli-test-size.cases.json: case file: larger than 1048576 bytes; split it into several case files, or give a long input as {\"file\": \"<path>\"}\nRun `firth help` for usage.\n")
  -- A disagreement and a failed case in one file: the disagreement's status.
  let diffFail ← expectRun counter "test a disagreement and a failed case" ["test", "--trace", "src/agent/cli-fixtures/diff-fail.cases.json",
    "--vm", script.toString] 67
  let out := diffFail.stdout.splitOn "\n"
  expectThat counter "test a disagreement and a failed case reports both"
    (out.any (·.startsWith "DIFF  fact 5: the executors disagree: ") &&
     out.contains "FAIL  planted fact 3: wrong result: expected [7], every executor gave [6]" &&
     out.contains "2 cases: 0 passed, 1 failed, 1 disagreed, 0 tool failures") diffFail.stdout
  -- A tool failure and a disagreement in one file: the tool failure's status.
  let mixed := root / ".lake" / "build" / "firth-cli-test-mixed-vm.sh"
  IO.FS.writeFile mixed ("#!/bin/sh\nrequest=$(cat)\ncase \"$request\" in *'\"value\":7}'*) echo planted failure >&2; exit 1;; esac\n" ++
    s!"printf '%s' \"$request\" | {shq real} vm-run | sed 's/\"value\":120}/\"value\":121}/'\n")
  IO.setAccessRights mixed { user := { read := true, write := true, execution := true } }
  let both ← expectRun counter "test a tool failure and a disagreement" ["test", "--trace", "src/agent/cli-fixtures/mixed.cases.json",
    "--vm", mixed.toString] 69
  let out := both.stdout.splitOn "\n"
  expectThat counter "test a tool failure and a disagreement reports both"
    (out.any (·.startsWith "DIFF  fact 5: the executors disagree: ") &&
     out.contains "ERROR fact 7: tool failure: firth-vm: exit 1: planted failure" &&
     out.contains "2 cases: 0 passed, 0 failed, 1 disagreed, 1 tool failure") both.stdout
  -- `agree.firth` names the case file `agree.cases.json` beside it.
  let _ ← expectRun counter "test the case file beside a source" ["test", "--trace", "src/agent/cli-fixtures/agree.firth"] 0
  let _ ← expectRun counter "test a malformed case file" ["test", "src/agent/cli-fixtures/malformed.cases.json"] 64
    (stdout := some "")
  let forged ← expectRun counter "test a case name with a newline" ["test", "src/agent/cli-fixtures/control-name.cases.json"] 64
    (stdout := some "")
  expectThat counter "test a case name with a newline: the reason"
    ((forged.stderr.splitOn "cases[0].name: expected a non-empty string with no control characters or line separators").length == 2) forged.stderr
  let nameFile := root / ".lake" / "build" / "firth-cli-test-name.cases.json"
  for (label, escape, refused) in [("U+0085", "\\u0085", true), ("U+009B", "\\u009b", true),
      ("U+2028", "\\u2028", true), ("U+2029", "\\u2029", true), ("DEL", "\\u007f", true), ("a tab", "\\t", true),
      ("U+0080", "\\u0080", true), ("U+009F", "\\u009f", true), ("U+00A0", "\\u00a0", false),
      ("an accented letter", "\\u00e9", false)] do
    IO.FS.writeFile nameFile ("{\"schema\": \"firth.cases.v1\", \"root\": \"../..\", " ++
      "\"source\": \"../../examples/programs/factorial.firth\", \"cases\": [{\"name\": \"fact 5" ++ escape ++
      "x\", \"entry\": \"fact\", \"stack\": [5], \"expect\": [120]}]}")
    let out ← firth ["test", "--trace", nameFile.toString]
    if refused then
      expectThat counter s!"test a case name with {label} is refused"
        (out.status == 64 && out.stdout == "" &&
         (out.stderr.splitOn "cases[0].name: expected a non-empty string with no control characters or line separators").length == 2)
        s!"status {out.status}\nstdout {out.stdout}\nstderr {out.stderr}"
    else
      expectThat counter s!"test a case name with {label} is accepted" (out.status == 0) out.stdout
  -- Planted VM answers, each of which must be a tool failure, never a result.
  let planted (name sed : String) : IO System.FilePath := do
    let path := root / ".lake" / "build" / s!"firth-cli-test-{name}-vm.sh"
    IO.FS.writeFile path s!"#!/bin/sh\n{shq real} vm-run | sed '{sed}'\n"
    IO.setAccessRights path { user := { read := true, write := true, execution := true } }
    pure path
  let answers := [
    ("exponent", "s/\"value\":42}/\"value\":4.2e1}/",
      "firth: vm-run: response: a number has a fraction or an exponent; only integers are accepted\n"),
    ("bare-exponent", "s/\"value\":42}/\"value\":42e0}/",
      "firth: vm-run: response: a number has a fraction or an exponent; only integers are accepted\n"),
    ("uppercase-exponent", "s/\"value\":42}/\"value\":42E0}/",
      "firth: vm-run: response: a number has a fraction or an exponent; only integers are accepted\n"),
    ("no-stack", "s/\"stack\":\\[[^]]*\\],/\"stack\":null,/",
      "firth: vm-run (production): the answer has no `stack` array\n"),
    ("stack-missing", "s/\"stack\":\\[[^]]*\\],//",
      "firth: vm-run (production): the answer does not have exactly the members of a production response\n"),
    ("success-with-trap", "s/\"trap\":null/\"trap\":\"primitive-fault\"/",
      "firth: vm-run (production): a successful run has a `trap`, `trap_subcode`, `limit` or `location` other than null\n"),
    ("success-with-limit", "s/\"limit\":null/\"limit\":\"step-limit\"/",
      "firth: vm-run (production): a successful run has a `trap`, `trap_subcode`, `limit` or `location` other than null\n"),
    ("success-with-location", "s/\"location\":null/\"location\":{\"word\":\"main\",\"pc\":0,\"image_version\":1}/",
      "firth: vm-run (production): a successful run has a `trap`, `trap_subcode`, `limit` or `location` other than null\n"),
    ("extra-member", "s/\"limit\":null,/\"limit\":null,\"frames\":[],/",
      "firth: vm-run (production): the answer does not have exactly the members of a production response\n"),
    ("conformance-shape", "s/\"location\":null,/\"frames\":[],/",
      "firth: vm-run (production): the answer does not have exactly the members of a production response\n"),
    ("wrong-executor", "s/\"executor\":\"production\"/\"executor\":\"conformance\"/",
      "firth: vm-run (production): the answer is not from the production executor\n"),
    ("unknown-status", "s/\"status\":\"success\"/\"status\":\"fuel-exhausted\"/",
      "firth: vm-run (production): the answer's `status` is not `success`, `trap` or `limit`\n"),
    ("negative-cost", "s/\"steps\":2,/\"steps\":-2,/",
      "firth: vm-run (production): `cost` must hold non-negative integers `steps`, `total` and `kernel`\n"),
    ("cost-extra-member", "s/\"kernel\":2}/\"kernel\":2,\"instructions\":9}/",
      "firth: vm-run (production): `cost` must hold non-negative integers `steps`, `total` and `kernel`\n"),
    ("success-with-subcode", "s/\"trap_subcode\":null/\"trap_subcode\":\"x\"/",
      "firth: vm-run (production): a successful run has a `trap`, `trap_subcode`, `limit` or `location` other than null\n"),
    ("other-request-id", "s/\"request_id\":\"run\"/\"request_id\":\"other\"/",
      "firth: vm-run: response does not echo the request id\n"),
    ("cost-missing-kernel", "s/,\"kernel\":2}/}/",
      "firth: vm-run (production): `cost` must hold non-negative integers `steps`, `total` and `kernel`\n"),
    ("duplicate", "s/\"status\":\"success\"/\"status\":\"success\",\"status\":\"success\"/",
      "firth: vm-run: response has a duplicate JSON member\n"),
    ("world", "s/\"states\":\\[\\]/\"states\":[1]/",
      "firth: firth-vm: `main`: effectful or malformed world observations are not supported by the portable comparison\n"),
    ("type", "s/\"type\":\"int\",\"value\":42/\"type\":\"float\",\"value\":42/",
      "firth: firth-vm stack[0]: unsupported result literal type float\n")]
  -- The same for answers that trap: divmod on 7 and 0.
  let trapAnswers := [
    ("trap-null", "s/\"trap\":\"primitive-fault\"/\"trap\":null/",
      "firth: vm-run (production): a trap with no fault name in `trap`\n"),
    ("trap-empty", "s/\"trap\":\"primitive-fault\"/\"trap\":\"\"/",
      "firth: vm-run (production): a trap with an empty `trap`\n"),
    ("trap-missing", "s/\"trap\":\"primitive-fault\",//",
      "firth: vm-run (production): the answer does not have exactly the members of a production response\n"),
    ("trap-no-stack", "s/\"stack\":\\[[^]]*\\],/\"stack\":{},/",
      "firth: vm-run (production): the answer has no `stack` array\n"),
    ("trap-numeric-subcode", "s/\"trap_subcode\":\"\"/\"trap_subcode\":0/",
      "firth: vm-run (production): a trap with a `trap_subcode` that is neither a string nor null\n"),
    ("trap-with-limit", "s/\"limit\":null/\"limit\":\"step-limit\"/",
      "firth: vm-run (production): a trap with a `limit` other than null\n"),
    ("trap-bad-location", "s/\"pc\":2,/\"pc\":\"2\",/",
      "firth: vm-run (production): a trap's `location` must be null or hold a `word` and non-negative integers `pc` and `image_version`\n"),
    ("trap-negative-pc", "s/\"pc\":2,/\"pc\":-2,/",
      "firth: vm-run (production): a trap's `location` must be null or hold a `word` and non-negative integers `pc` and `image_version`\n"),
    ("trap-word-number", "s/\"word\":\"divmod\"/\"word\":5/",
      "firth: vm-run (production): a trap's `location` must be null or hold a `word` and non-negative integers `pc` and `image_version`\n"),
    ("trap-location-extra", "s/\"image_version\":1}/\"image_version\":1,\"frame\":0}/",
      "firth: vm-run (production): a trap's `location` must be null or hold a `word` and non-negative integers `pc` and `image_version`\n"),
    ("trap-out-of-range", "s/\"value\":7}/\"value\":9223372036854775808}/",
      "firth: firth-vm trap stack[0]: integer payload must be a signed 64-bit integer\n")]
  for (name, sed, message) in trapAnswers do
    let vm ← planted name sed
    let _ ← expectRun counter s!"run on a planted VM trap answer ({name})" ["run", "examples/programs/division.firth",
      "--root", ".", "--entry", "divmod", "--stack", "[7, 0]", "--vm", vm.toString] 69 (stdout := some "") (stderr := some message)
  -- The same for answers that stop at a limit: fact on 5 with 10 steps.
  let limitAnswers := [
    ("limit-unknown", "s/\"limit\":\"step-limit\"/\"limit\":\"time-limit\"/",
      "firth: vm-run (production): a limit stop with no `step-limit`, `frame-limit` or `stack-limit` in `limit`\n"),
    ("limit-null", "s/\"limit\":\"step-limit\"/\"limit\":null/",
      "firth: vm-run (production): a limit stop with no `step-limit`, `frame-limit` or `stack-limit` in `limit`\n"),
    ("limit-with-trap", "s/\"trap\":null/\"trap\":\"primitive-fault\"/",
      "firth: vm-run (production): a limit stop has a `trap`, `trap_subcode` or `location` other than null\n"),
    ("limit-with-location", "s/\"location\":null/\"location\":{\"word\":\"fact\",\"pc\":0,\"image_version\":1}/",
      "firth: vm-run (production): a limit stop has a `trap`, `trap_subcode` or `location` other than null\n"),
    ("limit-with-subcode", "s/\"trap_subcode\":null/\"trap_subcode\":\"x\"/",
      "firth: vm-run (production): a limit stop has a `trap`, `trap_subcode` or `location` other than null\n"),
    ("limit-bad-stack", "s/\"value\":1}/\"value\":true}/",
      "firth: firth-vm limit stack[0]: integer payload must be a signed 64-bit integer\n")]
  for (name, sed, message) in limitAnswers do
    let vm ← planted name sed
    let _ ← expectRun counter s!"run on a planted VM limit answer ({name})" ["run", "examples/programs/factorial.firth",
      "--root", ".", "--entry", "fact", "--stack", "[5]", "--fuel", "10", "--vm", vm.toString] 69 (stdout := some "") (stderr := some message)
  -- The VM's own budgets, as the production executor reports them.
  for (limit, what) in [("frame-limit", "frame budget"), ("stack-limit", "value-stack budget")] do
    let vm ← planted limit s!"s/\"limit\":\"step-limit\"/\"limit\":\"{limit}\"/"
    let _ ← expectRun counter s!"run that reaches the VM's {limit}" ["run", "examples/programs/factorial.firth",
      "--root", ".", "--entry", "fact", "--stack", "[5]", "--fuel", "10", "--vm", vm.toString] 70 (stdout := some "")
      (stderr := some s!"examples/programs/factorial.firth: `fact` reached the VM's {what} ({limit})\n  stack before the step that would pass it, bottom to top: [1, 5, 5]\n")
  for (name, sed, message) in answers do
    let vm ← planted name sed
    let _ ← expectRun counter s!"run on a planted VM answer ({name})" ["run", "examples/mvp/double.firth",
      "--entry", "main", "--stack", "[21]", "--vm", vm.toString] 69 (stdout := some "") (stderr := some message)
  -- A final stack with a quotation is shown in a message, once the values beside it are checked.
  let leaves := "src/agent/cli-fixtures/leaves-quotation.firth"
  let _ ← expectRun counter "run that leaves a quotation" ["run", leaves, "--entry", "main"] 69 (stdout := some "")
    (stderr := some "firth: `main` finished, but its final stack holds a quotation, which has no JSON form: [\"<quotation>\", 42]\n")
  let vm ← planted "beside-quotation" "s/\"value\":42}/\"value\":true}/"
  let _ ← expectRun counter "run on a planted VM answer (a wrong value beside a quotation)" ["run", leaves, "--entry", "main",
    "--vm", vm.toString] 69 (stdout := some "") (stderr := some "firth: firth-vm stack[1]: integer payload must be a signed 64-bit integer\n")
  -- A quotation that has a `literal` too is no value: the literal would be shown, unchecked.
  let vm ← planted "quotation-literal"
    "s/\"kind\":\"quotation\"/\"kind\":\"quotation\",\"literal\":{\"type\":\"int\",\"value\":true}/g"
  let qtrap := "src/agent/cli-fixtures/qtrap.firth"
  for (how, args, label) in [("on success", ["run", leaves, "--entry", "main"], "firth-vm"),
      ("at a trap", ["run", qtrap, "--entry", "main"], "firth-vm trap"),
      ("at a limit", ["run", qtrap, "--entry", "main", "--fuel", "2"], "firth-vm limit")] do
    let _ ← expectRun counter s!"run on a planted VM answer (a quotation with a literal, {how})" (args ++ ["--vm", vm.toString]) 69
      (stdout := some "") (stderr := some s!"firth: {label} stack[0]: malformed quotation: it has a `literal`\n")
  let out ← expectRun counter "test on a VM answer (a quotation with a literal)" ["test",
    "src/agent/cli-fixtures/qtrap.cases.json", "--vm", vm.toString] 69
  expectThat counter "test on a VM answer (a quotation with a literal): the reason"
    (out.stdout.contains "(terminal stack value 0) stack[0]: malformed quotation: it has a `literal`") out.stdout
  -- Text. The expected results in `text.cases.json` are written by hand.
  let _ ← expectRun counter "test the Text cases" ["test", "--trace", "src/agent/cli-fixtures/text.cases.json"] 0
  let text := "src/agent/cli-fixtures/text.firth"
  let _ ← expectRun counter "run with Text bytes that are UTF-8: printed as a string" ["run", text,
    "--entry", "same", "--stack", "[{\"bytes\": [104, 105]}]"] 0 (stdout := some "[\"hi\"]\n")
  let _ ← expectRun counter "run with Text bytes that are not UTF-8: printed as bytes" ["run", text,
    "--entry", "same", "--stack", "[{\"bytes\": [255]}]"] 0 (stdout := some "[{\"bytes\":[255]}]\n")
  let _ ← expectRun counter "run with a surrogate pair: four bytes" ["run", text,
    "--entry", "len", "--stack", "[\"\\ud83d\\ude00\"]"] 0 (stdout := some "[4]\n")
  -- The starting stack's form is a usage error before the program is read.
  let _ ← expectRun counter "run with a lone surrogate and no such file is a usage error" ["run",
    "examples/mvp/no-such-file.firth", "--entry", "main", "--stack", "[\"\\ud800\"]"] 64 (stdout := some "")
    (stderr := some "firth: --stack: not JSON, or a string holds a lone surrogate escape\nRun `firth help` for usage.\n")
  let _ ← expectRun counter "run with a duplicate member and no such file is a usage error" ["run",
    "examples/mvp/no-such-file.firth", "--entry", "main", "--stack", "[{\"bytes\": [1], \"bytes\": [2]}]"] 64 (stdout := some "")
    (stderr := some "firth: --stack: a JSON object has a duplicate member\nRun `firth help` for usage.\n")
  let _ ← expectRun counter "run with a lone surrogate is refused" ["run", text,
    "--entry", "len", "--stack", "[\"\\ud800\"]"] 64 (stdout := some "")
    (stderr := some "firth: --stack: not JSON, or a string holds a lone surrogate escape\nRun `firth help` for usage.\n")
  for (label, value) in [("a byte over 255", "[{\"bytes\": [256]}]"), ("another member", "[{\"bytes\": [1], \"x\": 2}]"),
      ("a byte that is not an integer", "[{\"bytes\": [true]}]")] do
    let _ ← expectRun counter s!"run with Text bytes holding {label} is refused" ["run", text,
      "--entry", "len", "--stack", value] 64 (stdout := some "")
      (stderr := some "firth: --stack: initial stack: use booleans, signed 64-bit integers, strings, {\"bytes\": [...]} with bytes from 0 to 255, null, or arrays of values of one of those types or of arrays\nRun `firth help` for usage.\n")
  let _ ← expectRun counter "run with a Text where an Int is declared" ["run", "examples/mvp/double.firth",
    "--entry", "main", "--stack", "[\"hi\"]"] 64 (stdout := some "")
    (stderr := some "firth: entry main: initial stack type mismatch; the input is declared as `Int`, but the case gives `Text`\nRun `firth help` for usage.\n")
  -- A VM answer with a Text in a form that is not its one portable form.
  let textVm := root / ".lake" / "build" / "firth-cli-test-text-form-vm.sh"
  IO.FS.writeFile textVm s!"#!/bin/sh\n{shq real} vm-run | sed 's/\"value\":\"hi\"/\"value\":\{\"bytes\":[104,105]}/'\n"
  IO.setAccessRights textVm { user := { read := true, write := true, execution := true } }
  let textRun ← expectRun counter "run on a VM answer with Text bytes that are UTF-8" ["run", text,
    "--entry", "same", "--stack", "[\"hi\"]", "--vm", textVm.toString] 69 (stdout := some "")
  expectThat counter "run on a VM answer with Text bytes that are UTF-8: the reason"
    ((textRun.stderr.splitOn "Text payload must be a UTF-8 string, or {\"bytes\": [...]} for bytes that are not UTF-8").length == 2)
    textRun.stderr
  -- In `test` the same answer is malformed (bytes that are UTF-8 are not
  -- Text's portable form), so it is a tool failure, not a disagreement.
  let textTest ← expectRun counter "test on a VM answer with Text bytes that are UTF-8" ["test", "--trace",
    "src/agent/cli-fixtures/text.cases.json", "--vm", textVm.toString] 69
  expectThat counter "test on a VM answer with Text bytes that are UTF-8: a tool failure naming the value"
    ((textTest.stdout.splitOn "\n").any (fun line => line.startsWith "ERROR UTF-8 bytes print as a string: tool failure: vm-run (production) (terminal stack value 0) stack[0]: Text payload must be a UTF-8 string")) textTest.stdout
  -- A well-formed Text that differs from the others' is a disagreement.
  let textOther := root / ".lake" / "build" / "firth-cli-test-text-other-vm.sh"
  IO.FS.writeFile textOther s!"#!/bin/sh\n{shq real} vm-run | sed 's/\"value\":\"hi\"/\"value\":\"ho\"/'\n"
  IO.setAccessRights textOther { user := { read := true, write := true, execution := true } }
  let textDiff ← expectRun counter "test on a VM answer with a different, well-formed Text" ["test", "--trace",
    "src/agent/cli-fixtures/text.cases.json", "--vm", textOther.toString] 67
  expectThat counter "test on a VM answer with a different, well-formed Text: a disagreement"
    ((textDiff.stdout.splitOn "\n").any (·.startsWith "DIFF  UTF-8 bytes print as a string: ")) textDiff.stdout
  -- A conformance answer missing what the comparison reads is a tool
  -- failure in `test`, not a disagreement.
  for (name, sed, reason) in [
      ("no-cost", "s/\"cost\":{[^}]*},//", "vm-run: `cost` must hold non-negative integers `steps`, `total`, `kernel`"),
      ("negative-kernel", "s/\"kernel\":\\([0-9]*\\)}/\"kernel\":-\\1}/", "vm-run: `cost` must hold non-negative integers `steps`, `total`, `kernel`"),
      ("no-world", "s/\"world_observation\":{\"states\":\\[\\]},//", "vm-run: the answer has no `world_observation`"),
      ("subcode-number", "s/\"trap_subcode\":null/\"trap_subcode\":0/", "vm-run: `trap_subcode` is neither a string nor null"),
      ("event-misnamed", "s/\"kernel_cost\":/\"kernel_costs\":/", "vm-run trace[0]: malformed trace event"),
      ("world-misnamed", "s/\"world_observation\":{\"states\"/\"world_observation\":{\"state\"/", "vm-run: the `world_observation` is not an object holding a `states` array"),
      ("trace-not-array", "s/\"trace\":\\[/\"trace\":{\"events\":[/; s/,\"cost\":{/},\"cost\":{/", "vm-run: the answer has no `trace` array")] do
    -- Only the conformance executor's answer is changed.
    let vm ← editing s!"test-{name}" false sed
    let out ← expectRun counter s!"test on a VM answer with {name}" ["test", "--trace", "src/agent/cli-fixtures/agree.cases.json", "--vm", vm.toString] 69
    expectThat counter s!"test on a VM answer with {name} is a tool failure"
      ((out.stdout.splitOn "\n").contains s!"ERROR fact 5: tool failure: {reason}") out.stdout
  let dupTest ← planted "duplicate-test" "s/\"status\":\"success\"/\"status\":\"success\",\"status\":\"success\"/"
  let dup ← expectRun counter "test on a VM answer with a duplicate member" ["test", "--trace",
    "src/agent/cli-fixtures/agree.cases.json", "--vm", dupTest.toString] 69
  expectThat counter "test on a VM answer with a duplicate member is a tool failure"
    ((dup.stdout.splitOn "\n").contains "ERROR fact 5: tool failure: vm-run: response has a duplicate JSON member") dup.stdout

/-- A process that `ps` does not show counts as gone in `vmProcesses`, so `ps` must show
one that is alive: the shell that asks. -/
private def stateShown (counter : IO.Ref Nat) : IO Unit := do
  let shows (path : Option String) : IO Bool := do
    let out ← IO.Process.output { cmd := "/bin/sh", args := #["-c", "ps -o stat= -p $$"],
                                  env := if path.isSome then #[("PATH", path)] else #[] }
    return !out.stdout.trimAscii.isEmpty
  expectThat counter "`ps` shows the state of a process that is alive" (← shows none)
  expectThat counter "planted: a `ps` that is not there shows no state" (!(← shows (some "/nonexistent")))

/-- The VM process: deadlines, answer size, and what the VM leaves behind. -/
private def vmProcesses (counter : IO.Ref Nat) : IO Unit := do
  -- What is stopped would last 120 s, and what must come at once has 60 s for it, so that
  -- a busy machine fails no check and a program that waits does.
  let root ← checkoutRoot
  let real ← findVm none
  -- A VM that never answers is stopped.
  let sleeper := root / ".lake" / "build" / "firth-cli-test-sleeping-vm.sh"
  IO.FS.writeFile sleeper "#!/bin/sh\ncat >/dev/null\nexec sleep 120\n"
  IO.setAccessRights sleeper { user := { read := true, write := true, execution := true } }
  let started ← IO.monoMsNow
  let timedOut ← (Pipeline.runVm sleeper.toString "{}" "unit" (timeoutMs := some 300)).toBaseIO
  let took := (← IO.monoMsNow) - started
  expectThat counter "a VM that does not answer in time is stopped and reported"
    (match timedOut with
     | .error error => toString error == "firth-vm: no answer within 0 s; the VM was stopped" && took < 60000
     | .ok _ => false) s!"took {took} ms"
  -- The deadline covers writing the request: a VM that never reads a 1 MiB
  -- request is stopped too.
  let deaf := root / ".lake" / "build" / "firth-cli-test-deaf-vm.sh"
  IO.FS.writeFile deaf "#!/bin/sh\nexec sleep 120\n"
  IO.setAccessRights deaf { user := { read := true, write := true, execution := true } }
  let large := String.ofList (List.replicate (1024 * 1024) 'x')
  let started ← IO.monoMsNow
  let timedOut ← (Pipeline.runVm deaf.toString large "unit" (timeoutMs := some 300)).toBaseIO
  let took := (← IO.monoMsNow) - started
  expectThat counter "a VM that never reads its request is stopped and reported"
    (match timedOut with
     | .error error => toString error == "firth-vm: no answer within 0 s; the VM was stopped" && took < 60000
     | .ok _ => false) s!"took {took} ms"
  -- A VM that exits without reading a large request, and answers nothing.
  let quitter := root / ".lake" / "build" / "firth-cli-test-quitting-vm.sh"
  IO.FS.writeFile quitter "#!/bin/sh\nexit 0\n"
  IO.setAccessRights quitter { user := { read := true, write := true, execution := true } }
  let quit ← (Pipeline.runVm quitter.toString large "unit").toBaseIO
  expectThat counter "a VM that exits without reading its request or answering is a tool failure"
    (match quit with
     | .error error => (toString error).startsWith "vm-run: response is not JSON"
     | .ok _ => false) (match quit with | .error error => toString error | .ok _ => "ok")
  -- Processes a VM starts in its process group are killed with it. `gone`
  -- waits up to 60 s for a process to end: no such process, or a zombie
  -- (killed, and not yet reaped by its new parent). One that ends between `kill -0` and
  -- `ps` shows as nothing, and so would each without `ps`: `stateShown` looks at that.
  let gone (pidFile : System.FilePath) (limitMs := 60000) : IO Bool := do
    let text ← try IO.FS.readFile pidFile catch _ => pure ""
    let pids := (text.trimAscii.toString.splitOn " ").filter (!·.isEmpty)
    if pids.isEmpty then return false
    let script := "for p in \"$@\"; do if kill -0 \"$p\" 2>/dev/null; then " ++
      "case $(ps -o stat= -p \"$p\") in Z*|'') ;; *) exit 1 ;; esac; fi; done"
    let waited ← IO.monoMsNow
    repeat
      let out ← IO.Process.output { cmd := "/bin/sh", args := #["-c", script, "sh"] ++ pids.toArray }
      if out.exitCode == 0 then return true
      if (← IO.monoMsNow) - waited ≥ limitMs then return false
      IO.sleep 50
    return false
  let pidFile := root / ".lake" / "build" / "firth-cli-test-vm-pids"
  let wrapper (name body : String) : IO System.FilePath := do
    let path := root / ".lake" / "build" / s!"firth-cli-test-{name}-vm.sh"
    IO.FS.writeFile path ("#!/bin/sh\n" ++ body)
    IO.setAccessRights path { user := { read := true, write := true, execution := true } }
    try IO.FS.removeFile pidFile catch _ => pure ()
    pure path
  -- A VM that panics: its message, not Rust's closing note, is shown.
  let panicker ← wrapper "panicking" ("cat >/dev/null\nprintf '%s\\n' \"thread 'main' panicked at src/main.rs:1:1:\" " ++
    "'planted panic' 'note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace' >&2\nexit 101\n")
  let panicked ← (Pipeline.runVm panicker.toString "{}" "unit").toBaseIO
  expectThat counter "a VM that panics is reported with its panic message"
    (match panicked with
     | .error error => toString error == "firth-vm: exit 101: planted panic"
     | .ok _ => false) (match panicked with | .error error => toString error | .ok _ => "ok")
  -- (a) A wrapper that does not exec, whose child in the group never ends:
  -- after the deadline the child is gone.
  let groupie ← wrapper "group-child" s!"cat >/dev/null\nsleep 120 &\necho $! > {shq pidFile}\nwait\n"
  let timedOut ← (Pipeline.runVm groupie.toString "{}" "unit" (timeoutMs := some 5000)).toBaseIO
  expectThat counter "a VM stopped at the deadline: the error"
    (match timedOut with
     | .error error => toString error == "firth-vm: no answer within 5 s; the VM was stopped"
     | .ok _ => false)
  expectThat counter "a VM stopped at the deadline: its child in the process group is killed too" (← gone pidFile)
  -- (c) A wrapper and its child that ignore SIGTERM are killed all the same.
  let deafToTerm ← wrapper "ignores-term" s!"trap '' TERM\nsleep 120 &\necho $$ $! > {shq pidFile}\nwait\n"
  let timedOut ← (Pipeline.runVm deafToTerm.toString "{}" "unit" (timeoutMs := some 5000)).toBaseIO
  expectThat counter "a VM that ignores SIGTERM is stopped at the deadline"
    (match timedOut with
     | .error error => toString error == "firth-vm: no answer within 5 s; the VM was stopped"
     | .ok _ => false)
  expectThat counter "a VM that ignores SIGTERM: it and its child are killed" (← gone pidFile)
  -- (b) A wrapper that exits leaving a child in its group holding its output
  -- open: the answer comes at once, and the child is killed.
  let loaded ← Pipeline.load "examples/mvp/double.firth" none
  let compiled ← Pipeline.compile loaded (← Pipeline.elaborate loaded "unit") "main" "unit"
  let request := Pipeline.vmRequest compiled (← IO.ofExcept (Pipeline.initialValues (Json.arr #[(21 : Json)])))
    defaultFuel "unit"
  let leaver ← wrapper "leaving" s!"sleep 120 &\necho $! > {shq pidFile}\n{shq real} vm-run\n"
  let started ← IO.monoMsNow
  let left ← (Pipeline.runVm leaver.toString request "unit" (timeoutMs := some 90000)).toBaseIO
  let took := (← IO.monoMsNow) - started
  expectThat counter "a VM that leaves a child holding its output: the answer comes at once"
    ((match left with
      | .ok answer => member answer "stack" == some (Json.arr #[Json.mkObj [("kind", .str "literal"),
          ("literal", Json.mkObj [("type", .str "int"), ("value", (42 : Json))])]])
      | .error _ => false) && took < 60000)
    s!"took {took} ms: {match left with | .ok answer => answer.compress | .error error => toString error}"
  expectThat counter "a VM that leaves a child holding its output: the child is killed" (← gone pidFile)
  -- (d) End to end: a wrapper whose child leaves the process group, holding
  -- the VM's answer file open. The child survives (it left), but `firth`
  -- answers and exits at once. The VM starts once the child has left: it says so
  -- by writing its pid. Python, since macOS has no `setsid` command.
  let scratch := root / ".lake" / "build" / "firth-cli-test-vm"
  IO.FS.createDirAll scratch
  -- On macOS `firth` first asks a VM how much memory is free, so these two pass on
  -- every command but the run (`asked`).
  let asked := s!"[ \"$1\" = vm-run ] || exec {shq real} \"$@\"\n"
  let escaper ← wrapper "escaping" (asked ++ "python3 -c 'import os, sys\nos.setsid()\n" ++
    "with open(sys.argv[1], \"w\") as file: print(os.getpid(), file=file)\n" ++
    s!"os.execvp(\"sleep\", [\"sleep\", \"120\"])' {shq pidFile} &\n" ++
    s!"until [ -s {shq pidFile} ]; do sleep 0.1; done\nexec {shq real} vm-run\n")
  let double := "\"$1\" run examples/mvp/double.firth --entry main --stack '[21]'"
  let started ← IO.monoMsNow
  let ran ← shellWithin scratch s!"{double} --vm {shq escaper}"
  let took := (← IO.monoMsNow) - started
  expectThat counter "firth exits at once when the VM's escaped child holds its output"
    (ran.status == 0 && ran.stdout == "[42]\n" && took < 60000)
    s!"took {took} ms, status {ran.status}, stdout {ran.stdout}, stderr {ran.stderr}"
  -- The escaped child is alive, which `gone` must see: the planted fault for every
  -- check that a process is killed. It is this test's to clean up.
  expectThat counter "a child that left the VM's process group is alive" (!(← gone pidFile (limitMs := 1000)))
  let escaped ← try IO.FS.readFile pidFile catch _ => pure ""
  if let some pid := escaped.trimAscii.toString.toNat? then
    let _ ← IO.Process.output { cmd := "kill", args := #["-KILL", toString pid] }
  expectThat counter "planted: a shell that does not end is stopped"
    ((← shellWithin scratch "sleep 20" (limitMs := 200)).status == 124)
  -- An answer or error output larger than the limit, from a VM that stays
  -- alive: it is stopped at once, not at the deadline.
  -- The pid is written before the flood: the group may be killed as soon as
  -- the first bytes land.
  for (stream, redirect) in [("answer", ""), ("error output", " >&2")] do
    let flood ← wrapper "flooding" s!"cat >/dev/null\necho $$ > {shq pidFile}\nhead -c 100000 /dev/zero{redirect}\nexec sleep 120\n"
    let started ← IO.monoMsNow
    let flooded ← (Pipeline.runVm flood.toString "{}" "unit" (timeoutMs := some 90000) (outputLimit := 1000)).toBaseIO
    let took := (← IO.monoMsNow) - started
    expectThat counter s!"a VM {stream} over the size limit is refused at once"
      ((match flooded with
        | .error error => toString error == s!"firth-vm: the {stream} is larger than 1000 bytes; the VM was stopped"
        | .ok _ => false) && took < 60000)
      s!"took {took} ms: {match flooded with | .error error => toString error | .ok _ => "ok"}"
    expectThat counter s!"a VM {stream} over the size limit: the VM is killed" (← gone pidFile)
  -- The shell running the VM is killed from inside the group: the error is
  -- reported, and the group, with the wrapper's `sleep`, is killed too.
  let parentKiller ← wrapper "parent-killer" s!"cat >/dev/null\necho $$ > {shq pidFile}\nkill -KILL $PPID\nexec sleep 120\n"
  let started ← IO.monoMsNow
  let orphaned ← (Pipeline.runVm parentKiller.toString "{}" "unit" (timeoutMs := some 90000)).toBaseIO
  let took := (← IO.monoMsNow) - started
  expectThat counter "a VM whose shell is killed is reported at once"
    ((match orphaned with
      | .error error => (toString error).startsWith "firth-vm: the shell running the VM ended (status "
      | .ok _ => false) && took < 60000)
    s!"took {took} ms: {match orphaned with | .error error => toString error | .ok _ => "ok"}"
  expectThat counter "a VM whose shell is killed: the rest of the group is killed" (← gone pidFile)
  -- A wrapper that kills the watcher, its sibling, and then the shell: only
  -- `firth`'s own kill can now stop the wrapper's `sleep`. (`pgrep` finds no
  -- ancestor of its own on macOS, so not the wrapper.)
  let siblingKiller ← wrapper "sibling-killer" (s!"cat >/dev/null\necho $$ > {shq pidFile}\n" ++
    "for p in $(pgrep -P $PPID); do [ \"$p\" = $$ ] || kill -KILL \"$p\"; done\nkill -KILL $PPID\nexec sleep 120\n")
  let orphaned ← (Pipeline.runVm siblingKiller.toString "{}" "unit" (timeoutMs := some 90000)).toBaseIO
  expectThat counter "a VM that kills the watcher and the shell is reported"
    (match orphaned with
     | .error error => (toString error).startsWith "firth-vm: the shell running the VM ended (status "
     | .ok _ => false) (match orphaned with | .error error => toString error | .ok _ => "ok")
  expectThat counter "a VM that kills the watcher and the shell: firth kills the rest of the group" (← gone pidFile)
  -- A process in the group that puts a FIFO in place of the answer file: a
  -- tool failure, not a hang.
  let answerFile := if onMac then "$(lsof -a -p $$ -d 1 -Fn | sed -n 's/^n//p')" else "$(readlink /proc/$$/fd/1)"
  let fifoMaker ← wrapper "fifo" s!"cat >/dev/null\nf={answerFile}\nrm -f \"$f\"\nmkfifo \"$f\"\nexit 0\n"
  let fifoRun ← shellWithin scratch s!"{double} --vm {shq fifoMaker}"
  expectThat counter "a FIFO in place of the VM's answer file is a tool failure"
    (fifoRun.status == 69 && fifoRun.stderr == "firth: firth-vm: the VM's answer file is not a regular file\n")
    s!"status {fifoRun.status}\nstderr {fifoRun.stderr}"
  -- A FIFO where the VM's status is recorded: firth learns the status from
  -- the file's name and never opens it, so it cannot block there. The
  -- answer is the real VM's.
  let statusFifo ← wrapper "status-fifo" (asked ++ s!"{shq real} vm-run\nd=$(dirname \"{answerFile}\")\n" ++
    "mkfifo \"$d/status.0\"\nexec sleep 120\n")
  let started ← IO.monoMsNow
  let statusRun ← shellWithin scratch s!"{double} --vm {shq statusFifo}"
  let took := (← IO.monoMsNow) - started
  expectThat counter "a FIFO where the VM's status is recorded does not block firth"
    (statusRun.status == 0 && statusRun.stdout == "[42]\n" && took < 60000)
    s!"status {statusRun.status} after {took} ms\nstdout {statusRun.stdout}\nstderr {statusRun.stderr}"
  -- No temporary directory can be made: a tool failure, never a crash (Lean
  -- 4.30's `IO.FS.createTempDir` dies with SIGSEGV here).
  let firthBin := (root / ".lake" / "build" / "bin" / "firth").toString
  for (label, env) in [("TMPDIR names a missing directory", #[("TMPDIR", some "/nonexistent")]),
      ("TMP names a missing directory, TMPDIR unset", #[("TMPDIR", none), ("TMP", some "/nonexistent")])] do
    for command in [["run", "examples/mvp/double.firth", "--entry", "main", "--stack", "[21]"],
        ["test", "--trace", "src/agent/cli-fixtures/agree.cases.json"]] do
      let spawn : IO.Process.SpawnArgs := { cmd := firthBin, cwd := root, args := command.toArray }
      let out ← IO.Process.output { spawn with env := env ++ #[("LC_ALL", some "C")] }
      -- The words of `mktemp`, of GNU's or of macOS's, which gives the name it tried.
      let (before, after) := if onMac then ("mkdtemp failed on /nonexistent/firth.", ": No such file or directory")
        else ("failed to create directory via template '/nonexistent/firth.", "': No such file or directory")
      let (start, output) := if command.head! == "run" then ("firth", out.stderr) else ("ERROR fact 5: tool failure", out.stdout)
      let lines := output.splitOn "\n"
      let said := (command.head! == "test" || lines.length == 2) && lines.any fun line =>
        match line.splitOn s!"{start}: firth-vm: cannot make a temporary directory: mktemp: {before}" with
        | ["", rest] => rest.endsWith after && rest.length == after.length + 6 && (onMac || rest.startsWith "XXXXXX")
        | _ => false
      expectThat counter s!"{command.head!} where {label}: exit 69 and the reason"
        (out.exitCode == 69 && said) s!"status {out.exitCode}\nstdout {out.stdout}\nstderr {out.stderr}"
  -- A base directory whose name starts with `-` (not an option to mktemp)
  -- or with a space (kept, not trimmed).
  let cwd := root / ".lake" / "build" / "firth-cli-test-cwd"
  for base in ["-firth-tmp", " firth-tmp"] do
    IO.FS.createDirAll (cwd / base)
    let spawn : IO.Process.SpawnArgs := { cmd := firthBin, cwd := cwd, args := #["run",
      (root / "examples" / "mvp" / "double.firth").toString, "--entry", "main", "--stack", "[21]"] }
    let out ← IO.Process.output { spawn with env := #[("TMPDIR", some base)] }
    expectThat counter s!"TMPDIR {base.quote} is used as named"
      (out.exitCode == 0 && out.stdout == "[42]\n") s!"status {out.exitCode}\nstderr {out.stderr}"
  -- An interrupted `firth`: the VM's group is killed and the temporary
  -- directory removed, though `firth` never reached its own clean-up.
  let tmp := root / ".lake" / "build" / "firth-cli-test-tmp"
  try IO.FS.removeDirAll tmp catch _ => pure ()
  IO.FS.createDirAll tmp
  let sleeper ← wrapper "interrupted" s!"cat >/dev/null\necho $$ > {shq pidFile}\nexec sleep 120\n"
  let runArgs := #["run", "examples/mvp/double.firth", "--entry", "main", "--stack", "[21]", "--vm", sleeper.toString]
  let interrupted : IO.Process.SpawnArgs := { cmd := firthBin, cwd := root, stdout := .null, stderr := .null, args := runArgs }
  let running ← IO.Process.spawn { interrupted with env := #[("TMPDIR", some tmp.toString)] }
  let waited ← IO.monoMsNow
  repeat
    let started ← if ← pidFile.pathExists then IO.FS.readFile pidFile else pure ""
    if started.endsWith "\n" || (← IO.monoMsNow) - waited ≥ 60000 then break
    IO.sleep 20
  let _ ← IO.Process.output { cmd := "kill", args := #["-TERM", toString running.pid] }
  let _ ← running.wait
  expectThat counter "an interrupted firth: the VM is killed" (← gone pidFile)
  let waited ← IO.monoMsNow
  let mut left : Array IO.FS.DirEntry := #[]
  repeat
    left ← tmp.readDir
    if left.isEmpty || (← IO.monoMsNow) - waited ≥ 60000 then break
    IO.sleep 50
  expectThat counter "an interrupted firth: its temporary directory is removed" left.isEmpty
    (toString (left.map (·.fileName)).toList)
  -- A program has no time limit, so its VM must end with a killed `firth`.
  -- The wrapper answers the check for `exec` and becomes the real VM.
  -- Python undoes signals this test was itself started with ignored.
  let looping := tmp / "loop.firth"
  IO.FS.writeFile looping ": main (w:World^linear -- w:World^linear) go;\n: go (forall ρ; ρ w:World^linear -- ρ w:World^linear) go;\n"
  for signal in ["TERM", "INT", "HUP", "KILL"] do
    let looper ← wrapper "looping" s!"[ $# -gt 1 ] || exit 64\necho $$ > {shq pidFile}\nexec {shq real} \"$@\"\n"
    let running ← IO.Process.spawn { cmd := "python3", cwd := root, stdout := .null, stderr := .null, args :=
      #["-c", "import os, signal, sys\nfor s in 'TERM', 'INT', 'HUP': signal.signal(getattr(signal, 'SIG' + s), signal.SIG_DFL)\nos.execv(sys.argv[1], sys.argv[1:])", firthBin, "run", looping.toString, "--vm", looper.toString] }
    let waited ← IO.monoMsNow
    repeat
      let started ← if ← pidFile.pathExists then IO.FS.readFile pidFile else pure ""
      if started.endsWith "\n" || (← IO.monoMsNow) - waited ≥ 60000 then break
      IO.sleep 20
    let _ ← IO.Process.output { cmd := "kill", args := #[s!"-{signal}", toString running.pid] }
    let _ ← running.wait
    let stopped ← gone pidFile
    if !stopped then
      let _ ← IO.Process.output { cmd := "kill", args := #["-KILL", (← IO.FS.readFile pidFile).trimAscii.toString] }
    expectThat counter s!"a program whose firth gets SIG{signal}: the VM is killed" stopped
  IO.FS.removeFile looping
  -- A bare `--vm` name is the file in the current directory, not one found
  -- on `PATH`.
  IO.FS.createDirAll cwd
  try IO.FS.removeFile (cwd / "firth-vm-bare-test") catch _ => pure ()
  let _ ← IO.Process.output { cmd := "ln", args := #["-s", real, (cwd / "firth-vm-bare-test").toString] }
  let bare ← IO.Process.output { cmd := firthBin, cwd := cwd, args := #["run",
    (root / "examples" / "mvp" / "double.firth").toString, "--entry", "main", "--stack", "[21]",
    "--vm", "firth-vm-bare-test"] }
  expectThat counter "a bare --vm name runs the file in the current directory"
    (bare.exitCode == 0 && bare.stdout == "[42]\n") s!"status {bare.exitCode}\nstderr {bare.stderr}"
  expectThat counter "the VM answer limit is the 64 MiB help gives"
    (Pipeline.vmOutputLimit == 64 * 1024 * 1024 && (helpText.splitOn "or 64 MiB where neither the system nor the VM says").length == 2)

/-- Closed output streams. -/
private def closedStreams (counter : IO.Ref Nat) : IO Unit := do
  let root ← checkoutRoot
  -- Closed output streams. Standard output closed: 141. Standard error
  -- closed: ignored, so the command's own status stands.
  let firthBin := (root / ".lake" / "build" / "bin" / "firth").toString
  let status (script : String) : IO UInt32 := do
    let out ← IO.Process.output { cmd := "/bin/sh", args := #["-c", script ++ "; echo $? > .lake/build/firth-cli-test-status"], cwd := root }
    let _ := out
    let text ← IO.FS.readFile (root / ".lake" / "build" / "firth-cli-test-status")
    pure (match text.trimAscii.toString.toNat? with | some n => n.toUInt32 | none => 999)
  let s1 ← status s!"{shq firthBin} test src/agent/cli-fixtures/agree.cases.json >&- 2>/dev/null"
  expectThat counter "test with standard output closed exits 141" (s1 == 141) s!"got {s1}"
  let s2 ← status s!"{shq firthBin} check examples/mvp/double.firth >&- 2>/dev/null"
  expectThat counter "check with standard output closed exits 141" (s2 == 141) s!"got {s2}"
  let s6 ← status s!"{shq firthBin} run examples/mvp/double.firth --entry main --stack '[21]' >&- 2>/dev/null"
  expectThat counter "run with standard output closed exits 141" (s6 == 141) s!"got {s6}"
  let s8 ← status s!"{shq firthBin} run examples/programs/division.firth --root . --entry divmod --stack '[7,0]' >&- 2>/dev/null"
  expectThat counter "run that traps, writing nothing to a closed standard output, exits 70" (s8 == 70) s!"got {s8}"
  let s7 ← status s!"{shq firthBin} help >&- 2>/dev/null"
  expectThat counter "help with standard output closed exits 141" (s7 == 141) s!"got {s7}"
  let s3 ← status s!"{shq firthBin} run examples/mvp/double.firth --entry missing 2>&-"
  expectThat counter "run with an unknown entry and standard error closed exits 64" (s3 == 64) s!"got {s3}"
  let s4 ← status s!"{shq firthBin} run examples/programs/division.firth --root . --entry divmod --stack '[7,0]' 2>&-"
  expectThat counter "run that traps with standard error closed exits 70" (s4 == 70) s!"got {s4}"
  -- With standard input closed, the first descriptor firth opens can be 0.
  let closedIn ← IO.Process.output { cmd := "/bin/sh", cwd := root, args := #["-c",
    "\"$1\" run examples/mvp/double.firth --entry main --stack '[21]' <&-", "sh", firthBin] }
  expectThat counter "run with standard input closed runs"
    (closedIn.exitCode == 0 && closedIn.stdout == "[42]\n") s!"status {closedIn.exitCode}\nstderr {closedIn.stderr}"
  let closedInTest ← IO.Process.output { cmd := "/bin/sh", cwd := root, args := #["-c",
    "\"$1\" test --trace src/agent/cli-fixtures/agree.cases.json <&-", "sh", firthBin] }
  expectThat counter "test with standard input closed runs" (closedInTest.exitCode == 0)
    s!"status {closedInTest.exitCode}\nstdout {closedInTest.stdout}\nstderr {closedInTest.stderr}"
  -- A reader that has gone: the pipe is closed before firth writes to it.
  let pipeStatus := root / ".lake" / "build" / "firth-cli-test-pipe-status"
  -- The left side of the pipe is waited for: the shell waits for every
  -- command of a pipeline before it ends.
  try IO.FS.removeFile pipeStatus catch _ => pure ()
  -- The paths are arguments, not shell text, so a space in them is harmless.
  let _ ← IO.Process.output { cmd := "/bin/sh", cwd := root, args := #["-c",
    "{ sleep 1; \"$1\" test --trace src/agent/cli-fixtures/agree.cases.json 2>/dev/null; echo $? > \"$2\"; } | true",
    "sh", firthBin, pipeStatus.toString] }
  let piped ← IO.FS.readFile pipeStatus
  expectThat counter "test into a pipe whose reader has gone exits 141" (piped.trimAscii.toString == "141") piped

private def expectShell (counter : IO.Ref Nat) (scratch : System.FilePath) (name script : String)
    (status : UInt32) (stdout stderr : String) (run := shell) : IO Unit := do
  let ran ← run scratch script
  expectThat counter s!"program: {name}"
    (ran.status == status && ran.stdout == stdout && ran.stderr == stderr)
    s!"  got {ran.status}\n  stdout: {ran.stdout}\n  stderr: {ran.stderr}"

/-- What `firth` says of an argument after `--` whose bytes it cannot learn. -/
private def lostBytes : String :=
  "firth: an argument after `--` is not UTF-8, or holds U+FFFD, and this system does not show `firth` its exact bytes (they are read from /proc/self/cmdline)\nRun `firth help` for usage.\n"

/-- `expectShell` for what may never end. -/
private def expectWithin (counter : IO.Ref Nat) (scratch : System.FilePath) (name script : String)
    (status : UInt32) (stdout stderr : String) : IO Unit :=
  expectShell counter scratch name script status stdout stderr (run := (shellWithin · ·))

/-- `firth build`, and `firth run` on what it writes. -/
private def builds (counter : IO.Ref Nat) : IO Unit := do
  let root ← checkoutRoot
  let scratch := root / ".lake" / "build" / "firth-cli-test-build"
  try IO.FS.removeDirAll scratch catch _ => pure ()
  IO.FS.createDirAll scratch
  let expect := expectShell counter scratch
  let within := expectWithin counter scratch
  let usage := "Run `firth help` for usage.\n"
  -- Built, then run without the source, from another directory.
  let ran ← shell scratch
    ("cp examples/io/wc.firth \"$2/wc.firth\"; cd \"$2\" || exit 1; \"../bin/firth\" build wc.firth || exit 1\n" ++
     "rm wc.firth; printf 'a b\\nc' > one; mkdir -p away; cd away; echo hello | ../../bin/firth run ../wc.image; ../../bin/firth run ../wc.image -- ../one none")
  expectThat counter "build: a built program runs without its source, with its input, arguments, files and status"
    (ran.status == 1 && ran.stderr == "wc: cannot read none\n" &&
      ((ran.stdout.splitOn "\n").drop 1) == ["1 1 6", "1 3 5 ../one", "1 3 5 total", ""] &&
      ran.stdout.startsWith "wc.image: built from wc.firth (entry `main`, ") s!"{ran.status}\n{ran.stdout}{ran.stderr}"
  let build (options : String) : String := s!"\"$1\" build {options} >/dev/null"
  expect "build: arguments are passed as they are, options among them"
    (build "examples/io/echo.firth -o \"$2/echo.image\"" ++ "; \"$1\" run \"$2/echo.image\" -- a --entry ''") 0
    "a --entry \n" ""
  let bytes := "\"$1\" run \"$2/echo.image\" -- \"$(printf 'a\\377')\" --entry ''"
  if onMac then
    expect "build: an argument whose bytes this system does not show is refused" bytes 64 "" lostBytes
  else
    expect "build: arguments keep their exact bytes" (bytes ++ " | od -An -v -tx1") 0
      " 61 ff 20 2d 2d 65 6e 74 72 79 20 0a\n" ""
  expect "build: --fuel stops a built program" "\"$1\" run \"$2/echo.image\" --fuel 3" 70 "" "firth: step-limit\n"
  let world := "src/agent/cli-fixtures/world.firth"
  expect "build: --entry is the word a built program starts at"
    (build s!"{world} --entry status-63 -o \"$2/chosen.image\"" ++ "; \"$1\" run \"$2/chosen.image\"") 63 "" ""
  -- A library file's private words have other names in the image.
  let library := "src/agent/cli-fixtures/private/library.firth"
  expect "build: a library file with a private main"
    (s!"\"$1\" build {library} -o \"$2/library.image\" | sed 's/, [0-9]* bytes//; s/^.*built/built/'" ++ "; \"$1\" run \"$2/library.image\"") 6
    s!"built from {library} (entry `main`)\n" ""
  expect "build: a private word that is no program is named as it is written"
    (s!"\"$1\" build {library} --entry scale -o \"$2/scale.image\"") 64 ""
    ("firth: `scale` is not a program, which takes the World, so it cannot be built; `firth run --entry scale` runs it on a stack\n" ++ usage)
  expect "build: a fault in a built program is named"
    (build s!"{world} --entry fault -o \"$2/fault.image\"" ++ "; \"$1\" run \"$2/fault.image\"") 70
    "before\n" "firth: primitive-fault at fault@4\n"
  expect "build: a built program needs no firth, only the VM"
    "\"$3\" exec \"$2/echo.image\" -- a b" 0 "a b\n" ""
  -- The same source gives the same bytes wherever it is, with an import from
  -- the standard library too, and none of them name a place.
  expect "build: the same bytes from another directory, and no path in them"
    ("for d in here 'some where/else'; do mkdir -p \"$2/$d\"; cp examples/io/line-count.firth \"$2/$d/\"; " ++
      build "\"$2/$d/line-count.firth\"" ++ "; done\n" ++
      "cmp \"$2/here/line-count.image\" \"$2/some where/else/line-count.image\" && ! grep -a -q -e line-count.firth -e decimal.firth -e \"$PWD\" -e \"$HOME\" -e 'some where' \"$2/here/line-count.image\"") 0 "" ""
  -- An imported file's private words carry its path from the source root. So
  -- the root makes a difference, and where the root is does not.
  expect "build: the same bytes under one root in two places, and others under a root above"
    ("for d in 'root one' root-two; do mkdir -p \"$2/$d/app\"; cp src/agent/cli-fixtures/private/*.firth \"$2/$d/app/\"; " ++
      "printf 'import \"mid.firth\";\n: main ( w:World^linear -- w:World^linear status:Int ) mid drop 7;\n' > \"$2/$d/app/start.firth\"; " ++
      build "\"$2/$d/app/start.firth\" --root \"$2/$d\" -o \"$2/$d/above.image\"" ++ "; " ++
      build "\"$2/$d/app/start.firth\" -o \"$2/$d/own.image\"" ++ "; done\n" ++
      "cmp \"$2/root one/above.image\" \"$2/root-two/above.image\" && cmp \"$2/root one/own.image\" \"$2/root-two/own.image\" || exit 1\n" ++
      "cmp -s \"$2/root-two/above.image\" \"$2/root-two/own.image\" && exit 2\n" ++
      "grep -a -q app \"$2/root-two/above.image\" && ! grep -a -q app \"$2/root-two/own.image\" || exit 3\n" ++
      "\"$1\" run \"$2/root-two/above.image\"; test $? = 7 || exit 4; \"$1\" run \"$2/root-two/own.image\"") 7 "" ""
  -- What a build must not write over.
  let kept (file : String) := s!"firth: {scratch / file} is there and is not a built program, so build does not replace it; name another file with -o, or remove it\n" ++ usage
  for (name, made, file) in [
      ("the source", "cp examples/io/echo.firth \"$2/own.firth\"", "own.firth"),
      ("the source by another link", "ln \"$2/own.firth\" \"$2/hard.firth\"", "hard.firth"),
      ("a link to the source", "ln -s own.firth \"$2/soft.image\"", "soft.image"),
      ("a directory", "mkdir \"$2/dir.image\"", "dir.image"),
      ("a link that leads nowhere", "ln -s nowhere \"$2/broken.image\"", "broken.image"),
      ("another file", "echo mine > \"$2/mine\"", "mine"),
      ("notes that begin as a program file does", "printf 'firth program ideas\\nmy notes\\n' > \"$2/notes\"", "notes"),
      ("a text with the whole header", "printf 'firth program 1\\nmain\\nmy notes\\n' > \"$2/header\"", "header")] do
    expect s!"build: never over {name}"
      (made ++ "; \"$1\" build \"$2/own.firth\" -o \"$2/" ++ file ++ "\"; s=$?; cmp examples/io/echo.firth \"$2/own.firth\"; exit $s")
      64 "" (kept file)
  expect "build: what was not replaced is as it was"
    "cd \"$2\" && cat mine notes header && readlink broken.image && test ! -e nowhere" 0
    "mine\nfirth program ideas\nmy notes\nfirth program 1\nmain\nmy notes\nnowhere\n" ""
  -- What changes between the first look and the write, made here in that order.
  let mine := "\\ a source\n"
  let good := Pipeline.programFile "main" ⟨#[1, 1, 13]⟩
  let races := scratch / "races"
  let (output, link) := (races / "p.image", races / "link.image")
  let writes (found : Pipeline.Output) (path : System.FilePath) : IO String := do
    match ← (Pipeline.writeProgramFile path found "new".toUTF8 (Pipeline.writeReplacement (← findVm none) "")).toBaseIO with
    | .ok _ => pure "written"
    | .error error => pure (toString error)
  let changed := "what is there changed during the build, so it is left as it is"
  let clear : IO Unit := do
    try IO.FS.removeDirAll races catch _ => pure ()
    IO.FS.createDirAll races
  let left (names : List String) : IO Bool := do
    return ((← races.readDir).toList.map (·.fileName)).mergeSort (· ≤ ·) == names
  clear
  let found ← Pipeline.outputAt output
  IO.FS.writeFile output mine
  let said ← writes found output
  expectThat counter "build: a file put there during the build is kept"
    (found == .absent && said == changed && (← IO.FS.readFile output) == mine && (← left ["p.image"])) said
  -- Even a built one: another build may have made it.
  IO.FS.writeBinFile output good
  let said ← writes found output
  expectThat counter "build: a built program put there during the build is kept"
    (said == changed && (← IO.FS.readBinFile output) == good && (← left ["p.image"])) said
  let found ← Pipeline.outputAt output
  IO.FS.writeFile output mine
  let said ← writes found output
  expectThat counter "build: a file that took a built program's place during the build is kept"
    (found != .absent && found != .other && said == changed && (← IO.FS.readFile output) == mine && (← left ["p.image"])) said
  -- The later of two builds wins.
  IO.FS.writeBinFile output good
  let found ← Pipeline.outputAt output
  IO.FS.writeBinFile output (good.push 1)
  let said ← writes found output
  expectThat counter "build: a built program that took a built program's place during the build is replaced"
    (said == "written" && (← IO.FS.readFile output) == "new" && (← left ["p.image"])) said
  for (name, target) in [("a source", mine.toUTF8), ("another built program", good)] do
    clear
    IO.FS.writeBinFile output good
    IO.FS.writeBinFile (races / "q") target
    let _ ← shell scratch "ln -s p.image \"$2/races/link.image\""
    let found ← Pipeline.outputAt link
    let _ ← shell scratch "ln -sfn q \"$2/races/link.image\""
    let said ← writes found link
    expectThat counter s!"build: a link that leads to {name} since the build started is left alone"
      (said == changed && (← IO.FS.readBinFile output) == good && (← IO.FS.readBinFile (races / "q")) == target &&
        (← left ["link.image", "p.image", "q"])) said
  clear
  IO.FS.writeBinFile output (("firth program 9\nmain\n".toUTF8.push 7).push 7)
  let said ← writes (← Pipeline.outputAt output) output
  expectThat counter "build: a built program of another version is replaced"
    (said == "written" && (← IO.FS.readFile output) == "new" && (← left ["p.image"])) said
  -- The new file beside the output, in a directory others can write to. First
  -- what may have its name already, then a link put there once it is made, while
  -- the VM waits for its input. No real device is named: run by root, a wrong VM
  -- would change its permissions.
  let large := (List.replicate 20000 "an image\n").foldl (· ++ ·) "" |>.toUTF8
  let _ ← shell scratch "cd \"$2/races\" && echo old > old && echo new > bytes && echo mine > victim && chmod 600 victim && ln -s victim to-file && ln -s missing to-nothing && mkfifo pipe && ln -s pipe to-pipe"
  for name in ["victim", "to-file", "to-nothing", "pipe", "to-pipe"] do
    within s!"build: a new file is never what is there: {name}"
      (s!"\"$3\" write-replacement \"$2/races/{name}\" \"$2/races/old\" < \"$2/races/bytes\"; s=$?; cd \"$2/races\"; test ! -e missing && echo mine | cmp - victim; exit $s")
      1 "" s!"cannot make the new file {races / name}: File exists (os error 17)\n"
  let _ ← Pipeline.writeReplacement (← findVm none) "" (races / "large") (races / "old") large
  expectThat counter "build: a new file has all its bytes" ((← IO.FS.readBinFile (races / "large")) == large)
  within "build: a link put in place of the new file is not written through, and its file keeps its permissions"
    ("cd \"$2/races\"; chmod 644 old; { until [ -e raced ]; do sleep 0.1; done; ln -sf victim raced; echo new; } | \"$3\" write-replacement raced old; s=$?; chmod 600 old\n" ++
      "test -L raced && echo mine | cmp - victim; ls -l victim | cut -c1-10; exit $s") 0 "-rw-------\n" ""
  let modes (names : String) : String :=
    s!"for name in {names}; do " ++ build "examples/io/wc.firth -o \"$2/races/$name\"" ++
      "; ls -l \"$2/races/$name\" | cut -c1-10; done"
  let old (modes : String) : String :=
    "for mode in " ++ modes ++ "; do cp \"$2/echo.image\" \"$2/races/$mode\"; chmod $mode \"$2/races/$mode\"; done\n"
  expect "build: a rebuilt file keeps its permissions, and a new one has the usual ones"
    ("umask 027; " ++ old "600 444 640 755" ++ modes "600 444 640 755 new" ++ "; cmp \"$2/races/600\" \"$2/races/new\"") 0
    "-rw-------\n-r--r--r--\n-rw-r-----\n-rwxr-xr-x\n-rw-r-----\n" ""
  let narrowed (file : System.FilePath) (new old : Nat) (why : String) : String :=
    s!"firth: {file}: its permissions are {new} and were {old}, so that nobody gains any: {why}\n"
  -- An `ls` that comes first on the path and is not run, by either command.
  let copy := "\"$3\" exec \"$2/copy.image\" -- "
  expect "build and write-file: no program on the path is asked about a file"
    (build "examples/io/copy.firth -o \"$2/copy.image\"" ++ "; mkdir \"$2/other\"; printf '#!/bin/sh\\necho ran >> \"%s\"\\n' \"$2/other/log\" > \"$2/other/ls\"; chmod +x \"$2/other/ls\"\n" ++
      "cd \"$2/other\"; for name in from to old; do echo $name > $name; chmod 644 $name; done\n" ++
      "PATH=\"$2/other:$PATH\" " ++ copy ++ "from to && PATH=\"$2/other:$PATH\" \"$3\" write-replacement new old < from; s=$?\n" ++
      "test ! -e log && ls -l to new | cut -c1-10; exit $s") 0 "-rw-r--r--\n-rw-r--r--\n" ""
  expect "build: a set-user-ID bit is dropped, and that is said"
    (old "4755" ++ modes "4755") 0 "-rwxr-xr-x\n"
    s!"firth: {races / "4755"}: its permissions are 755 and were 4755, so that nobody gains any: its set-user-ID, set-group-ID or sticky bit is not kept\n"
  within "build: a pipe in place of the old file is not waited for"
    "cd \"$2/races\"; \"$3\" write-replacement unused pipe < bytes" 1 "" "cannot make the new file unused: what it is to replace is not a file\n"
  expect "write-file: a file keeps its permissions"
    ("mkdir \"$2/kept\"; cd \"$2/kept\"; echo new > from; for mode in 600 644 640 755; do echo old > $mode; chmod $mode $mode; " ++ copy ++
      "from $mode; cat $mode; ls -l $mode | cut -c1-10; done") 0
    "new\n-rw-------\nnew\n-rw-r--r--\nnew\n-rw-r-----\nnew\n-rwxr-xr-x\n" ""
  expect "write-file: programs that write one file at once all succeed"
    ("mkdir \"$2/many\"; cd \"$2/many\"; echo new > from; echo old > to; chmod 644 to\n" ++
      "for writer in 1 2 3 4 5 6 7 8; do (for turn in $(seq 60); do " ++ copy ++ "from to || echo failed; done) & done; wait\n" ++
      "cat to; ls -A; ls -l to | cut -c1-10") 0 "new\nfrom\nto\n-rw-r--r--\n" ""
  -- A directory that gives its new files its own group, B, which the old file
  -- of group A did not let in.
  let groups ← shell scratch "if [ \"$(id -u)\" = 0 ]; then echo 4321 1234; else set -- $(id -G); echo $1 $2; fi"
  match (groups.stdout.trimAscii.toString.splitOn " ") with
  | [a, b] =>
      expect "build: a rebuilt file keeps its group, not the one its directory gives"
        (s!"mkdir \"$2/setgid\"; chgrp {b} \"$2/setgid\"; chmod g+s \"$2/setgid\"; cd \"$2/setgid\"; : > new; ls -n new | (read _ _ _ g _; [ $g = {b} ] && echo gives B)\n" ++
          s!"cp ../echo.image p.image; chgrp {a} p.image; chmod 640 p.image; \"$1\" build \"$OLDPWD/examples/io/wc.firth\" -o p.image > ../out; r=$?; ls -n p.image | (read m _ _ g _; [ $g = {a} ] && echo $m A); exit $r")
        0 "gives B\n-rw-r----- A\n" ""
      expect "write-file: a file keeps its group, not the one its directory gives"
        (s!"cd \"$2/setgid\"; echo new > from; echo old > to; chgrp {a} to; chmod 640 to; " ++ copy ++
          s!"from to; r=$?; cat to; ls -n to | (read m _ _ g _; [ $g = {a} ] && echo $m A); exit $r")
        0 "new\n-rw-r----- A\n" ""
      expect "write-file: a file keeps its group, not the writer's"
        (s!"cd \"$2/races\"; echo new > from; echo old > to; chgrp {b} to; chmod 640 to; " ++ copy ++
          s!"from to; r=$?; cat to; ls -n to | (read m _ _ g _; [ $g = {b} ] && echo $m B); exit $r")
        0 "new\n-rw-r----- B\n" ""
  | _ =>
      if (← IO.getEnv "CI").isNone then IO.println "skip build: a directory's group: this user has one group"
      else expectThat counter "build: a directory's group can be tested here" false
  -- A group that whoever builds is not in. Only root can make the file, and `setpriv`,
  -- the capabilities and the sysctl below are of Linux.
  if onMac then linuxOnly "build and write-file: a group that cannot be kept, and another owner" "`setpriv` and capabilities"
  else if groups.stdout == "4321 1234\n" then
    expect "build: a file whose group cannot be kept lets in nobody of the new group"
      ("cd \"$2\" && mkdir foreign && cp echo.image foreign/old && chmod 640 foreign/old && chown -R 1234:4321 foreign && chmod 755 foreign\n" ++
        "echo new | setpriv --reuid 1234 --regid 1234 --clear-groups \"$3\" write-replacement foreign/new foreign/old; r=$?; ls -n foreign/new | cut -d' ' -f1,3,4; exit $r")
      0 "-rw------- 1234 1234\n" "its permissions are 600 and were 640, so that nobody gains any: its group could not be kept\n"
    expect "write-file: a file whose group cannot be kept lets in nobody of the new group"
      ("chmod 755 \"$2\"; cd \"$2/foreign\"; echo old > to; echo new > from; chmod 660 to; chmod 644 from ../copy.image; chown 1234:4321 to\n" ++
        "setpriv --reuid 1234 --regid 1234 --clear-groups \"$3\" exec ../copy.image -- from to; r=$?; cat to; ls -n to | cut -d' ' -f1,3,4; exit $r")
      0 "new\n-rw------- 1234 1234\n" ""
    expect "build: root keeps another owner"
      ("cd \"$2/foreign\" && echo new | \"$3\" write-replacement owned old; r=$?; ls -n owned | cut -d' ' -f1,3,4; exit $r")
      0 "-rw-r----- 1234 4321\n" ""
    -- Who may give a file away may still not change the mode of another's.
    expect "write-file: root without CAP_FOWNER keeps another owner"
      ("cd \"$2/foreign\"; echo old > given; chmod 664 given; chown 1234:4321 given; setpriv --bounding-set -fowner --inh-caps -fowner " ++ copy ++
        "from given; r=$?; cat given; ls -n given | cut -d' ' -f1,3,4; exit $r")
      0 "new\n-rw-rw-r-- 1234 4321\n" ""
    -- 65534 is the id for whom the system cannot name (the sysctl's default), so
    -- the new file goes to the writer's group, whose members had nothing.
    expect "write-file: a group that the system cannot name is not kept"
      ("cd \"$2/foreign\"; test $(cat /proc/sys/kernel/overflowgid) = 65534 || echo another; echo old > outside; chgrp 65534 outside; chmod 660 outside; " ++ copy ++
        "from outside; r=$?; cat outside; ls -n outside | cut -d' ' -f1,3,4; exit $r")
      0 "new\n-rw------- 0 0\n" ""
    -- The directory and the file are other users', and its sticky bit keeps the
    -- file's name.
    expect "write-file: a refused rename leaves no file"
      ("mkdir \"$2/sticky\"; cd \"$2/sticky\"; echo old > f; chmod 644 f; chown 1234 f; chown 4321 .; chmod 1777 .; setpriv --bounding-set -fowner --inh-caps -fowner " ++ copy ++
        "../foreign/from f; r=$?; cat f; ls -A; exit $r")
      1 "old\nf\n" "copy: cannot write f\n"
  else IO.println "skip build: a group that cannot be kept, and another owner: it takes root to make such a file"
  let ran ← shell scratch ("printf '#!/bin/sh\\nexit 2\\n' > \"$2/older\"; chmod +x \"$2/older\"\n" ++
    "\"$1\" build examples/io/wc.firth --vm \"$2/older\" -o \"$2/races/600\"")
  expectThat counter "build: a VM without write-replacement is a tool failure that says how to build one"
    (ran.status == 69 && (ran.stderr.splitOn "has no `write-replacement` command").length == 2 &&
      (ran.stderr.splitOn "cargo build --release --locked").length == 2) s!"{ran.status} {ran.stderr}"
  -- Access control lists, in the form Linux keeps them: version 2, then a tag,
  -- the permissions and an id for the owner, user 1234, the group, the mask and
  -- everybody else. Lists 1234 read and write. The lists of macOS are others, and
  -- there they are neither read nor kept (`src/runtime/vm/target-spec.md`, Host interface).
  IO.FS.writeFile (scratch / "acl.py") <|
    "import errno, os, struct, sys\n" ++
    "everyone = 0xffffffff\n" ++
    "def put(path, name, group, mask):\n" ++
    "    entries = [(1, 6, everyone), (2, 6, 1234), (4, group, everyone), (16, mask, everyone), (32, 0, everyone)]\n" ++
    "    os.setxattr(path, name, struct.pack('<I', 2) + b''.join(struct.pack('<HHI', *e) for e in entries))\n" ++
    "def given(path):\n" ++
    "    try: data = os.getxattr(path, 'system.posix_acl_access')\n" ++
    "    except OSError as error:\n" ++
    "        if error.errno == errno.ENODATA: return 0\n" ++
    "        raise\n" ++
    "    entries = [struct.unpack_from('<HHI', data, at) for at in range(4, len(data), 8)]\n" ++
    "    mask = [rights for tag, rights, _ in entries if tag == 16][0]\n" ++
    "    if sys.argv[1] == 'list': return ' '.join('%d:%d%s' % (tag, rights, '' if who == everyone else ':%d' % who) for tag, rights, who in entries)\n" ++
    "    return [rights for tag, rights, who in entries if (tag, who) == (2, 1234)][0] & mask\n" ++
    "if sys.argv[1] in ('show', 'list'):\n" ++
    "    for path in sys.argv[2:]: print('%o' % (os.stat(path).st_mode & 0o7777), given(path))\n" ++
    "else:\n" ++
    "    try: put(sys.argv[2], *{'default': ('system.posix_acl_default', 4, 6), 'own': ('system.posix_acl_access', 0, 4)}[sys.argv[1]])\n" ++
    "    except OSError as error:\n" ++
    "        if error.errno != errno.ENOTSUP: raise\n" ++
    "        print(error); sys.exit(3)\n"
  let probed ← if onMac then pure { status := 3, stdout := "", stderr := "" } else shell scratch "mkdir \"$2/listed\" && python3 \"$2/acl.py\" default \"$2/listed\""
  if onMac then linuxOnly "build and write-file: access control lists" "the VM does not keep those of macOS"
  else if probed.status == 3 && (← IO.getEnv "CI").isNone then
    IO.println s!"skip build: access control lists: this file system has none: {probed.stdout.trimAscii}"
  else
    expectThat counter "build: access control lists can be tested here" (probed.status == 0) s!"{probed.stdout}{probed.stderr}"
    expect "build: a list a directory gives its new files lets nobody into a rebuilt one"
      ("for mode in 600 444 640 755; do cp \"$2/echo.image\" \"$2/$mode.old\"; chmod $mode \"$2/$mode.old\"; mv \"$2/$mode.old\" \"$2/listed/$mode\"\n" ++
        build "examples/io/wc.firth -o \"$2/listed/$mode\"" ++ "; done\n" ++
        "cd \"$2/listed\"; python3 ../acl.py show 600 444 640 755") 0 "600 0\n444 0\n640 0\n755 0\n" ""
    expect "write-file: a list a directory gives its new files lets nobody into a replaced one"
      ("for mode in 600 640 755; do echo old > \"$2/$mode.old\"; chmod $mode \"$2/$mode.old\"; mv \"$2/$mode.old\" \"$2/listed/w$mode\"; done\n" ++
        "cd \"$2/listed\"; echo new > ../from; for mode in 600 640 755; do " ++ copy ++ "../from w$mode; cat w$mode; done; python3 ../acl.py show w600 w640 w755") 0
      "new\nnew\nnew\n600 0\n640 0\n755 0\n" ""
    -- The list `own` gives, by hand: the owner 6, user 1234 6, the group 0, the
    -- mask 4, everybody else 0. The directory's list would give the group 4 and
    -- the mask 6.
    let own := "1:6 2:6:1234 4:0 16:4 32:0"
    expect "write-file: a file keeps a list of its own, not the one its directory gives"
      ("cd \"$2/listed\"; echo old > \"$2/races/listed\"; mv \"$2/races/listed\" listed; chmod 600 listed; python3 ../acl.py own listed; " ++ copy ++ "../from listed; cat listed; python3 ../acl.py list listed") 0
      s!"new\n640 {own}\n" ""
    -- What the new file holds here is its own mode and rights before the end of the input.
    within "build: the new file is its owner's alone while it is written"
      ("cd \"$2/listed\"; { until [ -e early ]; do sleep 0.1; done; python3 ../acl.py show early; } | \"$3\" write-replacement early 600; cat early") 0 "600 0\n" ""
    expect "build: a file keeps a list of its own when rebuilt"
      ("cp \"$2/echo.image\" \"$2/races/own\"; chmod 600 \"$2/races/own\"; python3 \"$2/acl.py\" own \"$2/races/own\"\n" ++
        build "examples/io/wc.firth -o \"$2/races/own\"" ++ "; python3 \"$2/acl.py\" list \"$2/races/own\"; cmp \"$2/races/own\" \"$2/races/new\"") 0 s!"640 {own}\n" ""
    if groups.stdout == "4321 1234\n" then
      let list := "cd \"$2/foreign\"; for name in taken kept; do echo old > $name; chmod 600 $name; python3 ../acl.py own $name; done; chown 1234:4321 taken kept\n"
      expect "build: a file with a list whose group cannot be kept is its owner's alone"
        (list ++ "echo new | setpriv --reuid 1234 --regid 1234 --clear-groups \"$3\" write-replacement taken-new taken; r=$?; python3 ../acl.py show taken-new; ls -n taken-new | cut -d' ' -f1,3,4; exit $r")
        0 "600 0\n-rw------- 1234 1234\n" "its permissions are 600 and were 640, so that nobody gains any: it has an access control list, and its owner or group could not be kept\n"
      expect "write-file: root keeps another owner's list"
        ("cd \"$2/foreign\"; " ++ copy ++ "from kept; r=$?; cat kept; python3 ../acl.py list kept; stat -c '%u %g' kept; exit $r")
        0 s!"new\n640 {own}\n1234 4321\n" ""
    expect "build: a new output has what its directory gives"
      (build "examples/io/wc.firth -o \"$2/listed/new\"" ++ "; python3 \"$2/acl.py\" show \"$2/listed/new\"") 0 "660 6\n" ""
  expect "build: a built program is replaced, through a link too"
    ("ln -s chosen.image \"$2/link.image\"; " ++ build "examples/io/echo.firth -o \"$2/link.image\"" ++
      "; test -L \"$2/link.image\" && cmp \"$2/chosen.image\" \"$2/echo.image\"") 0 "" ""
  -- Whole or not at all: a write that fails part of the way (the shell limits
  -- the size of a file) leaves the old file, and no other.
  let ran ← shell scratch
    ("mkdir \"$2/full\"; cp \"$2/echo.image\" \"$2/full/p.image\"; (trap '' XFSZ; ulimit -f 1; exec \"$1\" build examples/io/wc.firth -o \"$2/full/p.image\" 2>&1); s=$?\n" ++
      "cmp \"$2/full/p.image\" \"$2/echo.image\" && ls -A \"$2/full\"; exit $s")
  expectThat counter "build: a write that fails leaves the old file and nothing else"
    (ran.status == 69 && ran.stdout.startsWith s!"firth: cannot write {scratch / "full" / "p.image"}: " &&
      ran.stdout.endsWith "\np.image\n") s!"{ran.status} {ran.stdout}{ran.stderr}"
  let ran ← shell scratch "\"$1\" build examples/io/echo.firth -o \"$2/absent/p.image\""
  expectThat counter "build: a directory that is not there is a tool failure" (ran.status == 69) s!"{ran.status} {ran.stderr}"
  let ran ← shell scratch "\"$1\" build examples/io/echo.firth -o \"$2/mine/p.image\""
  expectThat counter "build: a directory that is a file is a tool failure" (ran.status == 69) s!"{ran.status} {ran.stderr}"
  -- Lean reads \xfe in a name as U+FFFD, which is another file. The file system of
  -- macOS has no such names, so there one file fewer is made.
  for (name, args, shown) in [
      ("given", "examples/io/echo.firth -o \"$2/bytes/$(printf 'a\\376')\"", scratch / "bytes" / "a\uFFFD"),
      ("derived", "\"$2/bytes/$(printf 'e\\376.firth')\"", scratch / "bytes" / "e\uFFFD.image")] do
    expect s!"build: an output name that is not UTF-8 is refused: {name}"
      ("mkdir -p \"$2/bytes\"; cp examples/io/echo.firth \"$2/bytes/$(printf 'e\\376.firth')\" 2>/dev/null; cp examples/io/echo.firth \"$2/bytes/$(printf 'e\\357\\277\\275.firth')\"\n" ++
        s!"\"$1\" build {args}; s=$?; ls \"$2/bytes\" | wc -l | tr -d ' '; exit $s") 64 (if onMac then "1\n" else "2\n")
      (s!"firth: the output's name {shown} is not UTF-8, or holds U+FFFD, and `firth` cannot write to it; name another file with -o\n" ++ usage)
  -- What cannot be built, and what a built program does not take.
  expect "build: a word that is no program" s!"\"$1\" build {world} --entry pure-word -o \"$2/no.image\"" 64 ""
    ("firth: `pure-word` is not a program, which takes the World, so it cannot be built; `firth run --entry pure-word` runs it on a stack\n" ++ usage)
  expect "build: no main" s!"\"$1\" build {world} -o \"$2/no.image\"" 64 ""
    ("firth: build needs --entry <word>: the program has no `main`; it defines `fault`, `status-64`, `status-63`, `not-a-program`, `pure-word`\n" ++ usage)
  let ran ← shell scratch "\"$1\" build examples/programs/refused/dup-world.firth -o \"$2/no.image\"; s=$?; test ! -e \"$2/no.image\" && exit $s"
  expectThat counter "build: a refused program is not written" (ran.status == 65 && ran.stdout == "") s!"{ran.status} {ran.stderr}"
  for flag in ["--entry main", "--stack '[]'", "--root .", "--stdlib stdlib"] do
    let ran ← shell scratch s!"\"$1\" run \"$2/echo.image\" {flag}"
    expectThat counter s!"build: run takes no {flag} with a built program" (ran.status == 64 && ran.stdout == "") s!"{ran.status} {ran.stderr}"
  for command in ["check", "build"] do
    expect s!"build: {command} takes source" s!"\"$1\" {command} \"$2/echo.image\"" 64 ""
      (s!"firth: {scratch / "echo.image"} is a built program, and {command} takes its source; run it with `firth run`\n" ++ usage)
  -- Planted bad files. The versions are found as the encoder writes them.
  let whole ← IO.FS.readBinFile (scratch / "echo.image")
  let image := whole.extract (Pipeline.programFile "main" .empty).size whole.size
  let versions (format primitives : Nat) : ByteArray := Compiler.Target.putUnsigned format ++
    Compiler.Target.putUnsigned Compiler.Target.imageVersion ++ Compiler.Target.putUnsigned primitives
  let (format, primitives) := (Compiler.Target.formatVersion, Compiler.Target.registryVersion)
  let start := versions format primitives
  expectThat counter "build: the file is its two lines and the image"
    (whole.toList == ("firth program 1\nmain\n".toUTF8 ++ image).toList && (image.extract 0 start.size).toList == start.toList)
  let rest := image.extract start.size image.size
  let chosen ← IO.FS.readBinFile (scratch / "fault.image")
  let fixture := chosen.extract (Pipeline.programFile "fault" .empty).size chosen.size
  let last := image.get! (image.size - 1)
  for (name, bytes, why) in ([
      ("another image format", Pipeline.programFile "main" (versions (format + 1) primitives ++ rest),
        s!"was built for version {format + 1} of the image format, and this VM runs version {format}; build it again from its source"),
      ("older primitives", Pipeline.programFile "main" (versions format (primitives - 1) ++ rest),
        s!"was built for version {primitives - 1} of the primitives, and this VM runs version {primitives}; build it again from its source"),
      ("another file version", "firth program 2\nmain\n".toUTF8 ++ image,
        "is a program file of version 2, and this VM reads version 1; build it again from its source"),
      ("no image", Pipeline.programFile "main" .empty, "is not an image this VM runs: "),
      ("cut short", whole.extract 0 (whole.size - 1), "is not an image this VM runs: "),
      ("a byte changed", (whole.extract 0 (whole.size - 1)).push (last ^^^ 1), "is not an image this VM runs: InvalidDigest"),
      ("a byte added", whole.push 0, "is not an image this VM runs: TrailingBytes"),
      ("an entry that is not there", Pipeline.programFile "absent" image, "has no word absent")] :
        List (String × ByteArray × String)) do
    let file := scratch / "bad.image"
    IO.FS.writeBinFile file bytes
    let ran ← shell scratch "\"$1\" run \"$2/bad.image\" -- printed"
    expectThat counter s!"build: planted, refused: {name}"
      (ran.status == 65 && ran.stdout == "" && ran.stderr.startsWith s!"firth: {file} {why}" &&
        ran.stderr.endsWith s!"\nfirth: {file} was not run: firth-vm ({← findVm none}) refused it\n") s!"{ran.status} {ran.stdout}{ran.stderr}"
  -- The VM checks the entry's type, whatever the file says.
  for entry in ["pure_hword", "not_ha_hprogram"] do
    IO.FS.writeBinFile (scratch / "bad.image") (Pipeline.programFile entry fixture)
    let ran ← shell scratch "\"$1\" run \"$2/bad.image\""
    expectThat counter s!"build: planted, refused: the entry {entry}"
      (ran.status == 65 && ran.stdout == "" && (ran.stderr.splitOn s!"firth: {entry} is not a program").length == 2) s!"{ran.status} {ran.stderr}"
  -- A file that goes between `firth`'s look and the VM's: a VM that removes it first.
  IO.FS.writeFile (scratch / "removes")
    s!"#!/bin/sh\n[ $# -gt 1 ] && rm {shq (scratch / "gone.image")}\nexec {shq (← findVm none)} \"$@\"\n"
  let ran ← shell scratch ("cp \"$2/echo.image\" \"$2/gone.image\"; chmod +x \"$2/removes\"\n" ++
    "\"$1\" run \"$2/gone.image\" --vm \"$2/removes\"")
  expectThat counter "build: a built program that is gone when the VM opens it is a tool failure"
    (ran.status == 69 && ran.stdout == "" && ran.stderr.startsWith s!"firth: cannot read the image {scratch / "gone.image"}: ")
    s!"{ran.status} {ran.stderr}"
  expect "build: nothing else is left behind" "ls -A \"$2\" | grep '^\\.'" 1 "" ""

/-- Programs that take the `World`: `firth run` on real streams and files, and
`firth test` on scripted ones. The planted bugs: wrong expectations for every
part of a world (`world-planted.cases.json`), VMs that report another byte or
another file, and worlds duplicated, lost or changed in `classify`. -/
private def programs (counter : IO.Ref Nat) : IO Unit := do
  let root ← checkoutRoot
  let scratch := root / ".lake" / "build" / "firth-cli-test-world"
  try IO.FS.removeDirAll scratch catch _ => pure ()
  IO.FS.createDirAll scratch
  let expect := expectShell counter scratch
  let usage := "Run `firth help` for usage.\n"
  let world := "src/agent/cli-fixtures/world.firth"
  -- The real host.
  expect "standard input, the default entry" "echo hello | \"$1\" run examples/io/wc.firth" 0 "1 1 6\n" ""
  expect "files, two streams and a status"
    "printf 'a b\\nc' > \"$2/one\"; cd \"$2\"; \"$1\" run ../../../examples/io/wc.firth -- one none one" 1
    "1 3 5 one\n1 3 5 one\n2 6 10 total\n" "wc: cannot read none\n"
  expect "arguments are passed as they are, options among them"
    "\"$1\" run examples/io/echo.firth -- --entry 'a  b' '' -- '*'" 0 "--entry a  b  -- *\n" ""
  -- A byte that is not UTF-8, U+FFFD itself, and two of the bytes Lean reads
  -- the same: each reaches the program as it was given.
  if onMac then
    expect "arguments that are UTF-8 are passed as they are"
      "\"$1\" run examples/io/echo.firth -- 'é' '' z | od -An -v -tx1 | tr -d ' \\n'" 0 "c3a920207a0a" ""
    -- A gap (`todo.real-host-limits`): refused, and not passed on altered.
    for argument in ["a\\377b", "\\357\\277\\275"] do
      expect s!"an argument whose bytes this system does not show is refused: {argument}"
        s!"\"$1\" run examples/io/echo.firth -- \"$(printf '{argument}')\"" 64 "" lostBytes
  else
    expect "arguments keep their exact bytes"
      "\"$1\" run examples/io/echo.firth -- \"$(printf 'a\\377b')\" \"$(printf '\\357\\277\\275')\" 'é' '' \"$(printf '\\376\\300')\" | od -An -v -tx1" 0
      " 61 ff 62 20 ef bf bd 20 c3 a9 20 20 fe c0 0a\n" ""
  -- Where the system does not show the command line, or shows another.
  let line (parts : List (List UInt8)) : IO ByteArray :=
    pure ⟨(parts.flatMap (· ++ [0])).toArray⟩
  let dashes : List UInt8 := [45, 45]
  for (name, commandLine, args, wanted) in ([
      ("not asked for when nothing is lost", throw (IO.userError "no /proc"), ["é", ""], some [[195, 169], []]),
      ("found after the last `--`", line [[102], dashes, dashes, [255], [97]], ["\uFFFD", "a"], some [[255], [97]]),
      ("missing", throw (IO.userError "no /proc"), ["\uFFFD"], none),
      ("cut short", pure ⟨#[45, 45, 0, 255]⟩, ["\uFFFD"], none),
      ("of another process", line [[102], dashes, [255], [98]], ["\uFFFD", "a"], none),
      ("with a readable argument where one was lost", line [dashes, [97]], ["\uFFFD"], none),
      ("without `--` where it should be", line [[102], [255], [97]], ["\uFFFD", "a"], none),
      ("with too few arguments", line [[255]], ["\uFFFD"], none)] :
        List (String × IO ByteArray × List String × Option (List (List UInt8)))) do
    let got := match ← Pipeline.argumentBytes commandLine args with
      | .ok bytes => some (bytes.map (·.toList))
      | .error _ => none
    expectThat counter s!"argument bytes: a command line {name}" (got == wanted) s!"{got}"
  expect "writes a file" "printf 'x\\377' > \"$2/from\"; \"$1\" run examples/io/copy.firth -- \"$2/from\" \"$2/to\" && cmp \"$2/from\" \"$2/to\"" 0 "" ""
  expect "output before a fault stays written" s!"\"$1\" run {world} --entry fault" 70
    "before\n" "firth: primitive-fault at fault@4\n"
  expect "the largest status" s!"\"$1\" run {world} --entry status-63" 63 "" ""
  expect "a status out of range" s!"\"$1\" run {world} --entry status-64" 70 ""
    "firth: exit-status-out-of-range: the program returned 64, and a status is 0 to 63\n"
  expect "a step limit" "\"$1\" run examples/io/echo.firth --fuel 3" 70 "" "firth: step-limit\n"
  expect "no step limit unless asked for: 60,000 lines, over 1,000,000 steps"
    "yes 2>/dev/null | head -n 60000 | \"$1\" run examples/io/line-count.firth" 0 "60000\n" ""
  expect "standard output closed" "\"$1\" run examples/io/echo.firth -- a >&-" 141 "" ""
  expect "standard output closed and nothing written there"
    "\"$1\" run examples/io/copy.firth >&-" 2 "" "usage: copy <from> <to>\n"
  expect "standard input closed is the end of input" "\"$1\" run examples/io/line-count.firth <&-" 0 "0\n" ""
  expect "a host error" "\"$1\" run examples/io/line-count.firth < /" 74 ""
    "firth: host-error/io at count_hlines@0: Is a directory (os error 21)\n"
  expect "standard output open only for reading" "\"$1\" run examples/io/echo.firth -- a 1</dev/null" 74 ""
    "firth: host-error on standard output: Bad file descriptor (os error 9)\n"
  expect "the file standard output is open on is not replaced"
    "printf 'x\\n' > \"$2/from\"; { echo before; \"$1\" run examples/io/copy.firth -- \"$2/from\" \"$2/both\"; echo after; } > \"$2/both\"; cat \"$2/both\"" 0
    "before\nx\nafter\n" ""
  expect "a killed VM" "printf '#!/bin/sh\\n[ $# -gt 1 ] || exit 64\\nkill -KILL $$\\n' > \"$2/killed\"; chmod +x \"$2/killed\"; \"$1\" run examples/io/echo.firth --vm \"$2/killed\"" 137 "" ""
  let ran ← shell scratch "printf '#!/bin/sh\\n[ $# -gt 1 ] || exit 64\\nexit 65\\n' > \"$2/old\"; chmod +x \"$2/old\"; \"$1\" run examples/io/echo.firth --vm \"$2/old\""
  expectThat counter "program: a VM that refuses the image is a tool failure" (ran.status == 69) s!"{ran.status} {ran.stderr}"
  -- A VM from before `exec`: usage and status 2, which a program can return.
  let ran ← shellWithin scratch "printf '#!/bin/sh\\necho usage: firth-vm --smoke >&2\\nexit 2\\n' > \"$2/older\"; chmod +x \"$2/older\"; \"$1\" run examples/io/echo.firth --vm \"$2/older\" -- hi"
  expectThat counter "program: a VM without exec is a tool failure that says how to build one"
    (ran.status == 69 && ran.stdout == "" && (ran.stderr.splitOn "it has no `exec` command").length == 2 &&
      (ran.stderr.splitOn "cargo build --release --locked").length == 2) s!"{ran.status} {ran.stderr}"
  -- One the system cannot start: its interpreter is missing.
  let ran ← shellWithin scratch "printf '#!/nonexistent/sh\\n' > \"$2/unstartable\"; chmod +x \"$2/unstartable\"; \"$1\" run examples/io/echo.firth --vm \"$2/unstartable\" -- hi"
  expectThat counter "program: a VM that cannot be started is a tool failure"
    (ran.status == 69 && ran.stdout == "" && ran.stderr == s!"firth: firth-vm: {scratch / "unstartable"} could not be started\n")
    s!"{ran.status} {ran.stderr}"
  -- One that ends in another way in the first start, as when it crashes: nothing is said
  -- of a cause, since the script saw none.
  for (name, how) in [("dies", "kill -SEGV $$"), ("ends with 0", "exit 0")] do
    let ran ← shellWithin scratch s!"printf '#!/bin/sh\n[ $# -gt 1 ] || {how}\n' > \"$2/failing\"; chmod +x \"$2/failing\"; \"$1\" run examples/io/echo.firth --vm \"$2/failing\" -- hi"
    expectThat counter s!"program: a VM that {name} in its first start is not called an older one"
      (ran.status == 69 && ran.stdout == "" && (ran.stderr.splitOn "older").length == 1 && ran.stderr.endsWith
        s!"firth: firth-vm ({scratch / "failing"}) did not start as it should: `{scratch / "failing"} exec` must say how it is used and end with status 64, and it ended in another way. Run that to see what it says\n")
      s!"{ran.status} {ran.stderr}"
  -- One whose file is replaced between the two starts by one that cannot be started.
  -- Without `execfail` this gives 1 in bash 3.2, the `/bin/sh` of macOS, and only there.
  let ran ← shellWithin scratch "printf '#!/bin/sh\nmv \"$0.new\" \"$0\"\nexit 64\n' > \"$2/replaced\"; cp \"$2/unstartable\" \"$2/replaced.new\"; chmod +x \"$2/replaced\"; \"$1\" run examples/io/echo.firth --vm \"$2/replaced\" -- hi"
  expectThat counter "program: a VM that cannot be started the second time is a tool failure"
    (ran.status == 69 && ran.stdout == "" && ran.stderr.endsWith s!"firth: firth-vm: {scratch / "replaced"} could not be started\n")
    s!"{ran.status} {ran.stderr}"
  -- A file that the script cannot open is 125, not a status that a program can
  -- return, which is what the shell gives without the guards, the planted fault: the trap,
  -- and `||`, which is enough in the shells that go on after a failed `exec`.
  let unopened (script : String) (make := "mkfifo") : IO Ran := do
    IO.FS.writeFile (scratch / "script") script
    shellWithin scratch s!"rm -rf \"$2/unopened\"; mkdir \"$2/unopened\"; {make} \"$2/unopened/alive\"; /bin/sh -c \"$(cat \"$2/script\")\" firth-vm \"$2/unopened\" /bin/false exec x"
  let ran ← unopened Pipeline.programScript
  expectThat counter "program: a file the script cannot open is 125" (ran.status == 125) s!"{ran.status} {ran.stderr}"
  let trap := "trap 'exit 125' 0\n"
  let ran ← unopened ((Pipeline.programScript.drop trap.length).toString.replace " || exit 125" "")
  expectThat counter "program: without its guards the script ends as a program could"
    (Pipeline.programScript.startsWith trap && [1, 2].contains ran.status) s!"{ran.status} {ran.stderr}"
  let ran ← unopened Pipeline.programScript "echo hi > \"$2/unopened/args\"; mkdir"
  expectThat counter "program: a FIFO the script cannot open is 125" (ran.status == 125 && (ran.stderr.splitOn "/alive").length == 2)
    s!"{ran.status} {ran.stderr}"
  -- `firth` does not say which file it is, since the shell has. A `mkfifo` first
  -- on the path takes the file of the arguments away once `firth` has made it.
  IO.FS.writeFile (scratch / "taking") "#!/bin/sh\nPATH=${PATH#*:}\nmkfifo \"$@\" && rm \"$(dirname \"$2\")/args\"\n"
  let ran ← shellWithin scratch "mkdir -p \"$2/taken\"; cp \"$2/taking\" \"$2/taken/mkfifo\"; chmod +x \"$2/taken/mkfifo\"; PATH=\"$2/taken:$PATH\" \"$1\" run examples/io/echo.firth -- hi"
  expectThat counter "program: a file that cannot be opened is a tool failure that does not name another"
    (ran.status == 69 && ran.stdout == "" && (ran.stderr.splitOn "/args").length == 2 &&
      ran.stderr.endsWith "\nfirth: firth-vm: the shell could not open the files for the program or start a process\n") s!"{ran.status} {ran.stderr}"
  -- Nor is a process that cannot be started. An `rm` first on the path, which is
  -- the script's second process, leaves its shell no more of them. That limit does
  -- not hold for root, so there the script runs as another user. The planted fault
  -- clears the trap before `rm`, which gives 2 in `dash`, 128 in bash 3.2, and 254 in
  -- bash 5 after 15 s of trying again.
  if onMac then linuxOnly "program: a process the script cannot start is 125" "nothing else sets the limits of a running process"
  else
    IO.FS.createDirAll (scratch / "last")
    IO.FS.writeFile (scratch / "last" / "rm") "#!/bin/sh\nexec prlimit --nproc=1 --pid $PPID\n"
    let unstarted (script : String) : IO Ran := do
      IO.FS.writeFile (scratch / "script") script
      shellWithin scratch ("rm -rf \"$2/unstarted\"; mkdir \"$2/unstarted\"; echo hi > \"$2/unstarted/args\"; mkfifo \"$2/unstarted/alive\"; chmod +x \"$2/last/rm\"; " ++
        "set -- \"$2\" /bin/sh -c \"$(cat \"$2/script\")\" firth-vm \"$2/unstarted\" /bin/false exec x; scratch=$1; shift; " ++
        "[ \"$(id -u)\" != 0 ] || set -- setpriv --reuid 1234 --regid 1234 --clear-groups --inh-caps +dac_override --ambient-caps +dac_override \"$@\"; " ++
        "PATH=\"$scratch/last:$PATH\" exec \"$@\"")
    let ran ← unstarted Pipeline.programScript
    expectThat counter "program: a process the script cannot start is 125" (ran.status == 125) s!"{ran.status} {ran.stderr}"
    let ran ← unstarted (Pipeline.programScript.replace "\nrm -rf" "\ntrap - 0\nrm -rf")
    expectThat counter "program: without the trap it is another status" ([2, 128, 254].contains ran.status) s!"{ran.status} {ran.stderr}"
  -- In bash 3.2, the `/bin/sh` of macOS, `command exec` makes the checks of a VM
  -- without `exec` and of one that cannot be started hang, keeps the VM of a killed
  -- `firth` alive and loses output (`programScript`). `dash` and bash 5 do not show
  -- that, so here its absence is checked, however it is spaced.
  let commandExec (script : String) : Bool :=
    let words := (script.split Char.isWhitespace).toStringList.filter (· != "")
    (words.zip (words.drop 1)).any (· == ("command", "exec"))
  expectThat counter "program: the scripts do without `command exec`"
    (!commandExec Pipeline.programScript && !commandExec Pipeline.vmScript)
  expectThat counter "program: `command exec` put back is found"
    (commandExec (Pipeline.programScript.replace "exec 6<" "command  exec 6<"))
  -- The longest arguments `firth` itself can be started with, which left no
  -- room for the shell's when they were on its command line: from too long
  -- downwards until `firth` starts.
  let ran ← shell scratch ("env -i \"PATH=$PATH\" sh -c 'ulimit -s 8192; firth=$1; shift; limit=$(getconf ARG_MAX)\n" ++
    "a=$(printf \"%0100000d\" 0); n=$((limit / 100000)); while [ $n -gt 0 ]; do set -- \"$@\" $a; n=$((n - 1)); done\n" ++
    "size=100000; status=126\n" ++
    "while [ $status -eq 126 ] && [ $size -gt 0 ]; do\n" ++
    "  \"$firth\" run examples/io/echo.firth -- \"$@\" $(printf \"%0${size}d\" 0) >/dev/null; status=$?\n" ++
    "  size=$((size - 300))\ndone 2>/dev/null; exit $status' sh \"$1\"")
  expectThat counter "program: the longest arguments reach the program" (ran.status == 0)
    s!"{ran.status} {ran.stdout.take 300} {ran.stderr.take 300}"
  expect "no temporary directory is left behind"
    "mkdir -p \"$2/tmp\"; TMPDIR=\"$2/tmp\" \"$1\" run examples/io/echo.firth -- a; ls \"$2/tmp\"" 0 "a\n" ""
  -- Usage errors and refusals, before anything runs.
  expect "--stack for a program" "\"$1\" run examples/io/echo.firth --stack '[]'" 64 ""
    ("firth: `main` takes the World, so it has no --stack; its input is standard input, files and the arguments after `--`\n" ++ usage)
  expect "arguments for a word that is no program" s!"\"$1\" run {world} --entry pure-word -- a" 64 ""
    ("firth: arguments after `--` are for a program, which takes the World; `pure-word` does not, and takes its input from --stack\n" ++ usage)
  expect "an entry that takes more than the World" s!"\"$1\" run {world} --entry not-a-program" 64 ""
    ("firth: `not-a-program` takes a World but is not a program, which has the type `( World^linear -- World^linear )` or, to return an exit status, `( World^linear -- World^linear Int )`\n" ++ usage)
  expect "no main" s!"\"$1\" run {world}" 64 ""
    ("firth: run needs --entry <word>: the program has no `main`; it defines `fault`, `status-64`, `status-63`, `not-a-program`, `pure-word`\n" ++ usage)
  expect "a main that is no program" "\"$1\" run examples/mvp/double.firth" 64 ""
    ("firth: run needs --entry <word>: `main` is run without it only when it is a program, which takes the World\n" ++ usage)
  expect "check takes no arguments for a program" "\"$1\" check examples/io/echo.firth -- a" 64 ""
    ("firth: check: unknown option --\n" ++ usage)
  let ran ← shell scratch "\"$1\" run examples/programs/refused/dup-world.firth"
  expectThat counter "program: a refusal goes to standard error" (ran.status == 65 && ran.stdout == "") ran.stderr
  -- The largest image: the compiler and the VM must agree on the last byte.
  -- The compiler names the size, so one refusal gives the text that fits.
  let program (length : Nat) : IO Unit := IO.FS.writeFile (scratch / "large.firth")
    s!": main ( w:World^linear -- w:World^linear ) \"{String.ofList (List.replicate length 'x')}\" prim io.write-out ;\n"
  let large := "\"$1\" run \"$2/large.firth\" | wc -c | tr -d ' '; \"$1\" run \"$2/large.firth\" > /dev/null 2> \"$2/errors\"; s=$?; grep -o 'image is [0-9]* bytes' \"$2/errors\"; exit $s"
  program 1048576
  let over ← shell scratch large
  let size := (((over.stdout.splitOn "image is ").getD 1 "").splitOn " ").head!.toNat?.getD 0
  expectThat counter "program: an image over 1 MiB is refused, with its size"
    (over.status == 65 && size > 1048576 && size < 1048576 + 400) over.stdout
  let fits := 1048576 - (size - 1048576)
  program fits
  let ran ← shell scratch large
  expectThat counter "program: the largest image runs" (ran.status == 0 && ran.stdout == s!"{fits}\n") s!"{ran.status} {ran.stdout}"
  program (fits + 1)
  let ran ← shell scratch large
  expectThat counter "program: one byte more is refused by the compiler"
    (ran.status == 65 && ran.stdout == "0\nimage is 1048577 bytes\n") s!"{ran.status} {ran.stdout}"
  -- Scripted worlds.
  for name in ["echo", "line-count", "copy", "wc", "cat-list", "underline"] do
    let _ ← expectRun counter s!"test examples/io/{name}" ["test", "--trace", s!"examples/io/{name}.firth"] 0
  let planted ← expectRun counter "test planted worlds" ["test", "--trace", "src/agent/cli-fixtures/world-planted.cases.json"] 66
  for line in [
      "ok    copies: stdout \"\", status 0 (kernel cost 45, trace unsupported-quotation-values)",
      "FAIL  planted wrong byte in a file: wrong files: expected [{\"contents\":\"xy\",\"name\":\"a\"},{\"contents\":\"xz\",\"name\":\"b\"}], every executor left [{\"contents\":\"xy\",\"name\":\"a\"},{\"contents\":\"xy\",\"name\":\"b\"}]",
      "FAIL  planted files left out: wrong files: expected [{\"contents\":\"xy\",\"name\":\"a\"}], every executor left [{\"contents\":\"xy\",\"name\":\"a\"},{\"contents\":\"xy\",\"name\":\"b\"}]",
      "FAIL  planted wrong byte on standard error: wrong stderr: expected \"usage: copy <from> <to>\", every executor left \"usage: copy <from> <to>\\n\"",
      "FAIL  planted status left out: wrong exit status: expected 0, every executor returned 2",
      "FAIL  planted wrong byte on standard output: wrong stdout: expected \"1\\n\", every executor left \"2\\n\"",
      "FAIL  planted unread input: wrong stdin_rest: expected \"a\\nb\", every executor left \"\"",
      "ok    output before a fault: every executor trapped with primitive-fault, stdout \"before\\n\"",
      "FAIL  planted output before a fault left out: wrong stdout: expected \"\", every executor left \"before\\n\"",
      "FAIL  planted fault expected to finish: wrong result: expected the program to finish, every executor trapped with primitive-fault",
      "FAIL  planted status past 63: wrong exit status: expected 63, every executor returned 64",
      "FAIL  planted world for a word that takes none: invalid case: `pure-word` does not take the World, so the case needs a `stack`, not a `world`",
      "FAIL  planted stack for a program: invalid case: `fault` takes the World, so the case needs a `world`, not a `stack`",
      "FAIL  planted entry that is not a program: invalid case: `not-a-program` takes a World but is not a program, which has the type `( World^linear -- World^linear )` or, to return an exit status, `( World^linear -- World^linear Int )`",
      "ok    refused drop: refused with firth.linearity.unconsumed-resource",
      "ok    output before a fault unchecked: every executor trapped with primitive-fault; it left stdout \"before\\n\", which the case does not check (it has no expect_world)",
      "16 cases: 4 passed, 12 failed, 0 disagreed, 0 tool failures"] do
    expectThat counter s!"test planted worlds prints `{line}`" ((planted.stdout.splitOn "\n").contains line) planted.stdout
  -- A stack no program leaves has no exit status, whatever the case expects,
  -- even if every executor gave it.
  let idle : Firth.World.State := default
  let caseFor (status : Nat) : Cases.Case := { (default : Cases.Case) with
    name := "planted", world := some idle, expect := .world idle status }
  let left (stack : String) : Agreement := { (default : Agreement) with
    stack := (Json.parse stack).toOption.getD .null, world := Firth.Agent.worldJson idle }
  let world := "{\"kind\":\"world\"}"
  let int (value : String) := "{\"kind\":\"literal\",\"literal\":" ++ s!"\{\"type\":\"int\",\"value\":{value}}}"
  for (stack, status) in [(s!"[{world}]", 0), (s!"[{world},{int "3"}]", 3)] do
    expectThat counter s!"judge: {stack} is status {status}" (judge (caseFor status) (left stack) matches .passed _)
    expectThat counter s!"judge: {stack} is not status {status + 1}" (judge (caseFor (status + 1)) (left stack) matches .failed _)
  for stack in ["null", "[]", s!"[{int "0"}]", s!"[{world},{world}]", s!"[{int "0"},{world}]",
      s!"[{world},{int "true"}]", s!"[{world},{int "0"},{int "0"}]",
      s!"[{world}," ++ "{\"kind\":\"literal\",\"literal\":{\"type\":\"bool\",\"value\":true}}]"] do
    for status in [0, 1] do
      expectThat counter s!"judge: {stack} is not status {status}, but a tool failure"
        (judge (caseFor status) (left stack) matches .toolFailure _)
  -- A VM that reports another byte written, or another file: `6` for `5`, and
  -- a file `c` for `b`.
  for (name, edit, file, key) in [
      ("a byte of standard output", "s/\"stdout\":\"1 3 5/\"stdout\":\"1 3 6/", "wc", "stdout"),
      ("a file", "s/\"name\":\"b\"/\"name\":\"c\"/", "copy", "files")] do
    let ran ← shell scratch s!"printf '#!/bin/sh\\n\"%s\" vm-run | sed '\"'\"'%s'\"'\"'\\n' \"$3\" '{edit}' > \"$2/planted\"; chmod +x \"$2/planted\"; \"$1\" test --trace examples/io/{file}.firth --vm \"$2/planted\""
    expectThat counter s!"test: a VM with {name} planted disagrees"
      (ran.status == 67 && (ran.stdout.splitOn s!"the world's {key} differs: conformance executor").length > 1) s!"{ran.status}\n{ran.stdout}"
  -- `classify` on a real run, and with each executor's world perturbed.
  let loaded ← Pipeline.load "examples/io/echo.firth" none
  let elaboration ← Pipeline.elaborate loaded "unit"
  let compiled ← Pipeline.compile loaded elaboration "main" "unit"
  let start := Firth.Agent.worldJson { stdin := [], args := [[97]], files := [], stdout := .ofBytes [], stderr := .ofBytes [] }
  let request := Pipeline.vmRequest compiled [] defaultFuel "unit" start
  let vm ← Pipeline.runVm (← findVm none) request "unit"
  let target ← Pipeline.runTarget request "unit"
  let reference ← Pipeline.runReference elaboration "main" [] defaultFuel "unit" start
  let left := Firth.Agent.worldJson { stdin := [], args := [[97]], files := [], stdout := .ofBytes [97, 10], stderr := .ofBytes [] }
  expectThat counter "classify: a run over a world agrees, on the state it left"
    (match classify vm target reference "unit" defaultFuel true with
     | .agreed agreement => agreement.world == left
     | _ => false)
  let states (items : List Json) (observation : Json) :=
    observation.setObjVal! "world_observation" (Json.mkObj [("states", .arr items.toArray)])
  let disagrees (v t r : Json) : Bool := classify v t r "unit" defaultFuel true matches .disagreed _
  for (name, items) in [("changed", [start]), ("lost", []), ("duplicated", [left, left])] do
    expectThat counter s!"classify: a {name} world is a disagreement, from each executor and from all"
      (disagrees (states items vm) target reference && disagrees vm (states items target) reference &&
        disagrees vm target (states items reference) &&
        (name == "changed" || disagrees (states items vm) (states items target) (states items reference)))
  expectThat counter "classify: a world in a run that was given none is a disagreement"
    (classify vm target reference "unit" defaultFuel matches .disagreed _)
  -- The case format.
  let decode (text : String) := Cases.decode "d" ("{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[" ++ text ++ "]}")
  match decode "{\"world\":{},\"expect_world\":{}}" with
  | .ok suite =>
      expectThat counter "case file: a world case has the entry main"
        (suite.cases.map (fun each => (each.name, each.entry)) == [("d/p.firth main {}", "main")])
  | .error error => expectThat counter "case file: a world case is read" false error
  for (text, reason) in [
      ("{\"world\":{},\"stack\":[],\"expect_world\":{}}", "cases[0]: give `stack` or `world`, not both: a program starts with the World alone"),
      ("{\"world\":{}}", "cases[0]: give `expect_world`, `expect_trap` or `expect_error`"),
      ("{\"world\":{},\"expect\":[]}", "cases[0]: `expect` needs a `stack`; what a case with a `world` leaves is its `expect_world`"),
      ("{\"entry\":\"m\",\"stack\":[],\"expect_world\":{}}", "cases[0]: `expect_world` needs a `world`; what a case with a `stack` returns is its `expect`"),
      ("{\"world\":{},\"expect_error\":\"c\",\"expect_world\":{}}", "cases[0]: a refused program does not run, so `expect_error` has no `expect_world`"),
      ("{\"world\":{\"stdout\":\"\"},\"expect_world\":{}}", "cases[0].world: unknown member `stdout`"),
      ("{\"world\":{},\"expect_world\":{\"stdin\":\"\"}}", "cases[0].expect_world: unknown member `stdin`"),
      ("{\"world\":{},\"expect_world\":{\"status\":64}}", "cases[0].expect_world.status: expected an integer from 0 to 63"),
      ("{\"world\":{},\"expect_trap\":\"t\",\"expect_world\":{\"status\":0}}", "cases[0].expect_world: unknown member `status`"),
      ("{\"world\":{\"files\":[{\"name\":\"b\",\"contents\":\"\"},{\"name\":\"a\",\"contents\":\"\"}]},\"expect_world\":{}}", "cases[0].world.files: names must be in strictly increasing bytewise order")] do
    match decode text with
    | .ok _ => expectThat counter s!"case file: refuses {text}" false
    | .error error => expectThat counter s!"case file: refuses {text}" (error == reason) error

/-- The standard library (`dec.standard-library-imports`), from a program in a
directory outside the checkout. The planted bugs: a wrong expected output, a
library with one word changed (which must change what is compiled), wrong names
of library files, a relative path to one, and libraries that are not there. -/
private def standardLibrary (counter : IO.Ref Nat) : IO Unit := do
  let root ← checkoutRoot
  let _ ← expectRun counter "test stdlib/decimal" ["test", "--trace", "stdlib/decimal.firth"] 0
  -- A warning in the library would be counted for every program that imports it.
  let _ ← expectRun counter "check stdlib/decimal" ["check", "stdlib/decimal.firth"] 0
    (stdout := some "stdlib/decimal.firth: ok (55 words checked and compiled, 35 generic words checked and compiled as 9 instances, 0 warnings)\n")
  let away ← IO.FS.createTempDir
  try
  let away ← IO.FS.realPath away
  let write (name text : String) : IO Unit := IO.FS.writeFile (away / name) text
  let expect := expectShell counter away
  write "total.firth" "import \"std:decimal.firth\";\n: main (w:World^linear -- w:World^linear)\n  6 7 prim * decimal.show \"\\n\" prim text.concat prim io.write-out;\n"
  expect "imports the library from outside the checkout" "cd \"$2\" && \"$1\" run total.firth" 0 "42\n" ""
  expect "the same from another directory" "cd / && \"$1\" run \"$2/total.firth\"" 0 "42\n" ""
  let cases (name out : String) := write name
    ("{\"schema\":\"firth.cases.v1\",\"source\":\"total.firth\",\"cases\":[{\"name\":\"total\",\"entry\":\"main\",\"world\":{},\"expect_world\":{\"stdout\":\"" ++ out ++ "\\n\"}}]}")
  cases "total.cases.json" "42"
  cases "planted.cases.json" "43"
  let ran ← shell away "cd \"$2\" && \"$1\" test --trace total.firth"
  expectThat counter "library: the executors agree step by step on a program outside the checkout"
    (ran.status == 0 && ran.stdout.startsWith "ok    total: stdout \"42\\n\"") s!"{ran.status}\n{ran.stdout}{ran.stderr}"
  let ran ← shell away "cd \"$2\" && \"$1\" test --trace planted.cases.json"
  expectThat counter "library: a planted wrong output fails" (ran.status == 66) s!"{ran.status}\n{ran.stdout}{ran.stderr}"
  -- What is compiled does not say where the library is, and does say what is in it.
  let copy ← shell away "cp -R stdlib \"$2/moved\" && cp -R stdlib \"$2/edited\" && sed 's/\"0123456789\"/\"0123456798\"/' stdlib/decimal.firth > \"$2/edited/decimal.firth\""
  expectThat counter "library: copies" (copy.status == 0) copy.stderr
  let build (library : Option String) : IO String := do
    let loaded ← Pipeline.load (away / "total.firth").toString none library
    let elaboration ← Pipeline.elaborate loaded "unit"
    pure (elaboration.compress ++ (← Pipeline.compile loaded elaboration "main" "unit").compress)
  let own ← build none
  expectThat counter "library: the same digests and records with the library elsewhere"
    ((← build (away / "moved").toString) == own)
  expectThat counter "library: no directory in what is compiled"
    (own.contains "\"source_path\":\"std:decimal.firth\"" && !own.contains away.toString && !own.contains root.toString) own
  expectThat counter "library: an edited library gives other digests" ((← build (away / "edited").toString) != own)
  expect "--stdlib names the library" "\"$1\" run \"$2/total.firth\" --stdlib \"$2/edited\"" 0 "42\n" ""
  -- Wrong names. The caret line runs from `import` to the closing quote, which
  -- is the path and nine characters more.
  let refused (name path : String) (message hint code : String) : IO Unit := do
    write "wrong.firth" s!"import \"{path}\";\n: main ( -- ) ;\n"
    let width := path.length + 9
    expect name "cd \"$2\" && \"$1\" check wrong.firth" 65 (lines [
      s!"wrong.firth:1:1: error: {message}",
      s!" 1 | import \"{path}\";",
      s!"   | {"".pushn '^' width}",
      s!"  hint: {hint}",
      s!"  code: {code}",
      "",
      "wrong.firth: refused (1 error)"]) ""
  let holds := "Its files are `std:bytes.firth`, `std:checked.firth`, `std:core.firth`, `std:decimal.firth`, `std:map.firth`, `std:option.firth`, `std:result.firth`, `std:sequence.firth`, `std:text.firth`."
  refused "a wrong library name lists the files" "std:decmal.firth"
    "The standard library has no file `std:decmal.firth`." holds "firth.name.import-not-found"
  let form := "After `std:` comes the file's path from the library's own directory, as in `import \"std:core.firth\";`: no `/` at the start, and no `..` that leaves the library. "
  for path in ["std:../examples/io/wc.firth", "std:/etc/passwd.firth", "std:"] do
    refused s!"the library name {path}" path s!"`{path}` is not the name of a standard library file."
      (form ++ holds) "firth.name.import-path"
  for path in ["STD:decimal.firth", "foo:x.firth"] do
    refused s!"the prefix of {path}" path s!"`{path}` is not an import path: the only prefix is `std:`, in lower case."
      "Write `import \"std:core.firth\";` for a file of the standard library, and a path relative to the importing file's directory, as in `import \"lib/core.firth\";`, for one of your own." "firth.name.import-path"
  -- One file has one name: a relative path to a library file is refused, and
  -- the file itself is checked as `std:core.firth`, whatever the root.
  let fixture := "src/agent/cli-fixtures/library-path.firth"
  let _ ← expectRun counter "check a relative path to a library file" ["check", fixture, "--root", "."] 65
    (stdout := some (lines [
      fixture ++ ":1:1: error: `../../../stdlib/core.firth` is a file of the standard library, which a program imports by its `std:` name.",
      " 1 | import \"../../../stdlib/core.firth\";",
      "   | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^",
      "  hint: Write `import \"std:core.firth\";`. The same file under two names would be two files, each defining its words.",
      "  code: firth.name.import-library",
      "",
      fixture ++ ": refused (1 error)"]))
  for given in [[], ["--root", "."], ["--root", "stdlib"]] do
    let _ ← expectRun counter s!"check a library file {given}" (["check", "stdlib/core.firth"] ++ given) 0
      (stdout := some "stdlib/core.firth: ok (7 words checked and compiled, 0 warnings)\n")
  expectThat counter "library: its file has one path as the root"
    ((← Pipeline.load (root / "stdlib" / "core.firth").toString (some root.toString)).main.path == "std:core.firth")
  -- Without a library: named, and the toolchain's own. A program that needs none runs.
  expect "a named library that is not there" "\"$1\" check \"$2/total.firth\" --stdlib \"$2/none\"" 69 ""
    s!"firth: {away}/total.firth: there is no standard library at {away}/none: it is not a directory\n"
  write "alone.firth" ": main ( -- r:Int ) 1;\n"
  let install ← shell away "mkdir -p \"$2/tool/.lake/build/bin\" && cp \"$1\" \"$2/tool/.lake/build/bin/firth\""
  expectThat counter "library: another toolchain" (install.status == 0) install.stderr
  let other := "\"$2/tool/.lake/build/bin/firth\""
  expect "a toolchain without its library" (other ++ " check \"$2/total.firth\"") 69 ""
    s!"firth: {away}/total.firth: `std:decimal.firth` is imported, but there is no standard library at {away}/tool/stdlib, where this toolchain's own should be\n"
  expect "a program that needs no library" (other ++ " check \"$2/alone.firth\"") 0
    s!"{away}/alone.firth: ok (1 word checked and compiled, 0 warnings)\n" ""
  expect "a toolchain finds the library beside it" ("mv \"$2/moved\" \"$2/tool/stdlib\" && " ++ other ++ " run \"$2/total.firth\" --vm \"$3\"") 0 "42\n" ""
  expect "a library name as the source" "\"$1\" check std:core.firth --stdlib lib" 69 ""
    "firth: std:core.firth: no such file. A `std:` name is for an `import`; that file would be lib/core.firth\n"
  -- Warnings: the root file's in full, one line for those of the files it
  -- imports, and all of them with --json.
  let deep (name : String) := s!": {name} (forall ρ; ρ a:Int b:Int c:Int d:Int e:Int -- ρ n:Int)\n  locals \{ a b c d e } \{ a b prim + c prim + d prim + e prim + };\n"
  IO.FS.createDirAll (away / "my lib")
  IO.FS.createDirAll (away / "lib")
  write "lib/deep.firth" ("export one;\n" ++ deep "one" ++ deep "two")
  write "my lib/warns.firth" ("export three;\n" ++ deep "three")
  write "warned.firth" ("import \"lib/deep.firth\";\n" ++ deep "main")
  let warning (path word : String) (line : Nat) := lines [
    s!"{path}:{line}:3: warning: This `locals` block in `{word}` binds more than four names.",
    s!" {line} |   locals \{ a b c d e } \{ a b prim + c prim + d prim + e prim + };",
    s!"   |   {"".pushn '^' 62}",
    "  hint: A word that needs this many named values is often clearer when split into smaller words.",
    "  code: firth.elaboration.local-depth", ""]
  expect "check counts the warnings of an imported file" "cd \"$2\" && \"$1\" check warned.firth" 0
    (warning "warned.firth" "main" 3 ++ lines [
      "2 warnings in an imported file, lib/deep.firth; to see them: firth check lib/deep.firth --root .", "",
      "warned.firth: ok (3 words checked and compiled, 1 warning, 2 in imported files)"]) ""
  expect "the command it names shows them" "cd \"$2\" && \"$1\" check lib/deep.firth --root ." 0
    (warning "lib/deep.firth" "one" 3 ++ warning "lib/deep.firth" "two" 5 ++
      "lib/deep.firth: ok (2 words checked and compiled, 2 warnings)\n") ""
  write "both.firth" "import \"lib/deep.firth\";\nimport \"std:warns.firth\";\n: main ( -- ) ;\n"
  expect "check names each imported file with warnings" "cd \"$2\" && \"$1\" check both.firth --stdlib 'my lib'" 0
    (lines ["3 warnings in imported files: lib/deep.firth (2), std:warns.firth (1); to see a file's, check it: firth check lib/deep.firth --root . --stdlib 'my lib'", "",
      "both.firth: ok (4 words checked and compiled, 0 warnings, 3 in imported files)"]) ""
  write "std-only.firth" "import \"std:warns.firth\";\n: main ( -- ) ;\n"
  expect "check names a library file by a path that can be checked" "cd \"$2\" && \"$1\" check std-only.firth --stdlib 'my lib'" 0
    (lines ["1 warning in an imported file, std:warns.firth; to see it: firth check 'my lib/warns.firth' --stdlib 'my lib'", "",
      "std-only.firth: ok (2 words checked and compiled, 0 warnings, 1 in imported files)"]) ""
  let ran ← shell away "cd \"$2\" && \"$1\" check both.firth --json --stdlib 'my lib'"
  expectThat counter "library: --json has every warning"
    ((ran.stdout.splitOn "\"code\":\"LOCAL_DEPTH\"").length == 4) ran.stdout
  finally IO.FS.removeDirAll away

private def commands (counter : IO.Ref Nat) : IO Unit := do
  let help ← expectRun counter "help" ["help"] 0
  expectThat counter "help names every command and exit status"
    (["firth check <file>", "firth run <file> --entry <word> [--stack <json>]", "firth run <file> [--entry <word>]", "firth test <case-file>",
      "  67  test: the executors disagreed on a case", "  64  usage:",
      "  1 to 63  run: the status the program returned", "  74  run: a host error", "  141 a write to standard output failed"].all
      fun text => (help.stdout.splitOn text).length > 1) help.stdout
  let _ ← expectRun counter "--help" ["--help"] 0
  let _ ← expectRun counter "--version" ["--version"] 0
    (stdout := some "firth 0.1.0 (language 0.1, Gamma 0.15, target 0.1)\n")
  let _ ← expectRun counter "no command" [] 64 (stdout := some "")
  let _ ← expectRun counter "unknown command" ["make", "x.firth"] 64 (stdout := some "")
  let _ ← expectRun counter "unknown option" ["check", "--stack", "[]", "x.firth"] 64 (stdout := some "")

/-- `firth` where `tools/release/make_archive.py` puts it, away from a checkout: what
comes with it is found beside it, and what is missing is named. -/
private def installed (counter : IO.Ref Nat) : IO Unit := do
  let away ← IO.FS.createTempDir
  try
  let away ← IO.FS.realPath away
  let expect := expectShell counter away
  let top := s!"{away}/a prefix"
  let writeTotal : IO Unit := IO.FS.writeFile (away / "total.firth") "import \"std:decimal.firth\";\n: main (w:World^linear -- w:World^linear)\n  6 7 prim * decimal.show \"\\n\" prim text.concat prim io.write-out;\n"
  writeTotal
  IO.FS.writeFile (away / "total.cases.json") "{\"schema\":\"firth.cases.v1\",\"source\":\"total.firth\",\"cases\":[{\"name\":\"total\",\"entry\":\"main\",\"world\":{},\"expect_world\":{\"stdout\":\"42\\n\"}}]}"
  let made ← shell away "mkdir -p \"$2/a prefix/bin\" \"$2/a prefix/lib/firth\" \"$2/links\" && cp \"$1\" \"$2/a prefix/bin/firth\" && ln -s '../a prefix/bin/firth' \"$2/links/firth\""
  expectThat counter "installed: the prefix" (made.status == 0) made.stderr
  -- In a line of its own, so that the FIRTH_VM of whoever runs the tests has no part.
  let within (script : String) := "unset FIRTH_VM; cd \"$2\"; " ++ script
  let there := "\"$2/a prefix/bin/firth\""
  -- Nothing beside it yet. Each part is asked for at its own place and nowhere else.
  expect "installed: without its library" (within (there ++ " check total.firth")) 69 ""
    s!"firth: total.firth: `std:decimal.firth` is imported, but there is no standard library at {top}/lib/firth/stdlib, where this toolchain's own should be\n"
  let copied ← shell away "cp -R stdlib \"$2/a prefix/lib/firth/stdlib\""
  expectThat counter "installed: the library" (copied.status == 0) copied.stderr
  let noVm := s!"firth: no firth-vm found: there is none at {top}/bin/firth-vm, where the one that came with this firth should be. Put it back there, or name one with --vm or FIRTH_VM\n"
  let checked ← shell away (within (there ++ " check total.firth"))
  expectThat counter "installed: check needs no VM"
    (checked.status == 0 && checked.stdout.startsWith "total.firth: ok (" && checked.stderr == "") s!"{checked.status} {checked.stdout}{checked.stderr}"
  expect "installed: run without its VM" (within (there ++ " run total.firth")) 69 "" noVm
  expect "installed: test without its VM" (within (there ++ " test total.cases.json")) 69 "" noVm
  expect "installed: a directory is no VM" (within ("mkdir \"$2/a prefix/bin/firth-vm\"; " ++ there ++ " run total.firth; status=$?; rmdir \"$2/a prefix/bin/firth-vm\"; exit $status")) 69 "" noVm
  expect "installed: no commit is claimed without a record of it" (within (there ++ " --version")) 0
    "firth 0.1.0 (language 0.1, Gamma 0.15, target 0.1)\n" ""
  let copied ← shell away "cp \"$3\" \"$2/a prefix/bin/firth-vm\" && printf 'abc123\\n' > \"$2/a prefix/lib/firth/commit\""
  expectThat counter "installed: the VM and the commit" (copied.status == 0) copied.stderr
  expect "installed: the commit" (within (there ++ " --version")) 0
    "firth 0.1.0 (language 0.1, Gamma 0.15, target 0.1, commit abc123)\n" ""
  -- All of it, by the path, by a link, by `PATH`, and by a link found through `PATH`.
  for (how, command) in [("its path", there), ("a link", "links/firth"),
      ("PATH", "PATH=\"$2/a prefix/bin:$PATH\" firth"), ("a link in PATH", "PATH=\"$2/links:$PATH\" firth")] do
    expect s!"installed: run by {how}" (within (command ++ " run total.firth")) 0 "42\n" ""
  let tested ← shell away (within (there ++ " test total.cases.json"))
  expectThat counter "installed: test"
    (tested.status == 0 && tested.stdout.endsWith "\n1 case: 1 passed, 0 failed, 0 disagreed, 0 tool failures\n") s!"{tested.status} {tested.stdout}{tested.stderr}"
  let built ← shell away (within (there ++ " build total.firth && rm total.firth && " ++ there ++ " run total.image"))
  expectThat counter "installed: build, and run what was built"
    (built.status == 0 && built.stdout.endsWith "\n42\n" && built.stderr == "") s!"{built.status} {built.stdout}{built.stderr}"
  -- An older VM that was named: the one that fits lies beside `firth`.
  let older ← shell away (within ("printf '#!/bin/sh\\nexit 2\\n' > older; chmod +x older; " ++ there ++ " run total.image --vm ./older"))
  expectThat counter "installed: an older VM, and the one to use"
    (older.status == 69 && older.stdout == "" && (older.stderr.splitOn s!". Use the one that came with this firth, {top}/bin/firth-vm: leave out --vm and unset FIRTH_VM\n").length == 2)
    s!"{older.status} {older.stdout}{older.stderr}"
  -- The place decides, so a prefix takes nothing from a checkout around it, here one
  -- whose root is where that of a checkout's own `firth` would be, four directories up.
  let inside ← shell away (within "mkdir -p tree/src/runtime/vm/target/release tree/out/firth/bin && cp -R \"$OLDPWD/stdlib\" tree/stdlib && cp \"$3\" tree/src/runtime/vm/target/release/firth-vm && cp \"$1\" tree/out/firth/bin/firth && printf ': main (w:World^linear -- w:World^linear) ;\\n' > empty.firth && tree/out/firth/bin/firth run empty.firth")
  expectThat counter "installed: nothing is taken from a checkout around it"
    (inside.status == 69 && inside.stderr.startsWith s!"firth: no firth-vm found: there is none at {away}/tree/out/firth/bin/firth-vm, ")
    s!"{inside.status} {inside.stdout}{inside.stderr}"
  writeTotal
  expect "installed: nor is the library" (within "tree/out/firth/bin/firth check total.firth") 69 ""
    s!"firth: total.firth: `std:decimal.firth` is imported, but there is no standard library at {away}/tree/out/firth/lib/firth/stdlib, where this toolchain's own should be\n"
  finally IO.FS.removeDirAll away

/-- `Compare.classify` on real observations and on perturbed ones. -/
private def classification (counter : IO.Ref Nat) : IO Unit := do
  -- A fault after the trace limit: the costs cannot be compared, but the
  -- stacks at the fault can.
  let long ← Pipeline.load "src/agent/cli-fixtures/long-trap.firth" none
  let longElaboration ← Pipeline.elaborate long "unit"
  let longCompiled ← Pipeline.compile long longElaboration "main" "unit"
  let longRequest := Pipeline.vmRequest longCompiled [] defaultFuel "unit"
  let longVm ← Pipeline.runVm (← findVm none) longRequest "unit"
  let longTarget ← Pipeline.runTarget longRequest "unit"
  let longReference ← Pipeline.runReference longElaboration "main" [] defaultFuel "unit"
  expectThat counter "classify: a fault after the trace limit is unsupported"
    (classify longVm longTarget longReference "unit" defaultFuel matches .unsupported _)
  let plantedStack := Json.arr #[Json.mkObj [("kind", .str "literal"),
    ("literal", Json.mkObj [("type", .str "int"), ("value", (99 : Json))])]]
  expectThat counter "classify: after the trace limit, a different reference stack is a disagreement"
    (classify longVm longTarget (longReference.setObjVal! "stack" plantedStack) "unit" defaultFuel matches .disagreed _)
  let loaded ← Pipeline.load "examples/programs/factorial.firth" none
  let elaboration ← Pipeline.elaborate loaded "unit"
  let compiled ← Pipeline.compile loaded elaboration "fact" "unit"
  let stack ← IO.ofExcept (Pipeline.initialValues (Json.arr #[(5 : Json)]))
  let observe (fuel : Nat) : IO (Json × Json × Json) := do
    let request := Pipeline.vmRequest compiled stack fuel "unit"
    let vm ← Pipeline.runVm (← findVm none) request "unit"
    pure (vm, ← Pipeline.runTarget request "unit",
      ← Pipeline.runReference elaboration "fact" stack fuel "unit")
  let (vm, target, reference) ← observe defaultFuel
  let case : Cases.Case :=
    { name := "unit", source := "", entry := "fact", stack := .arr #[(5 : Json)], world := none,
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
  let world := reference.setObjVal! "world_observation" (Json.mkObj [("states", .arr #[(1 : Json)])])
  expectThat counter "classify: a non-pure reference world is a disagreement"
    (classify vm target world "unit" defaultFuel matches .disagreed _)
  let vmExhausted := vm.setObjVal! "status" (.str "trap") |>.setObjVal! "trap" (.str "fuel-exhausted")
  expectThat counter "classify: a VM alone out of fuel where the reference finishes is a disagreement"
    (classify vmExhausted target reference "unit" defaultFuel matches .disagreed _)
  -- The reference alone out of fuel, having charged more than the VM's whole
  -- run (kernel cost 75): it did something the VM did not, so a disagreement.
  let looping := reference.setObjVal! "status" (.str "trap") |>.setObjVal! "trap" (.str "fuel-exhausted")
    |>.setObjVal! "cost" (Json.mkObj [("total", (90000 : Json)), ("steps", (100000 : Json))])
  expectThat counter "classify: the reference alone out of fuel, having charged more than the VM's run, is a disagreement"
    (classify vm target looping "unit" defaultFuel matches .disagreed _)
  expectThat counter "classify: a target semantics answer of unsupported cannot be compared"
    (classify vm (target.setObjVal! "status" (.str "unsupported") |>.setObjVal! "trap" (.str "planted")) reference
      "unit" defaultFuel matches .unsupported _)
  -- Trace stacks: `double` has no quotation, so its traces are compared step by step.
  let loaded ← Pipeline.load "examples/mvp/double.firth" none
  let elaboration ← Pipeline.elaborate loaded "unit"
  let compiled ← Pipeline.compile loaded elaboration "main" "unit"
  let stack ← IO.ofExcept (Pipeline.initialValues (Json.arr #[(21 : Json)]))
  let request := Pipeline.vmRequest compiled stack defaultFuel "unit"
  let vm ← Pipeline.runVm (← findVm none) request "unit"
  let target ← Pipeline.runTarget request "unit"
  let reference ← Pipeline.runReference elaboration "main" stack defaultFuel "unit"
  expectThat counter "classify: double agrees, trace compared step by step"
    (match classify vm target reference "unit" defaultFuel with
     | .agreed agreement => agreement.traceComparison == some traceAgreed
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
  let stack ← IO.ofExcept (Pipeline.initialValues (Json.arr #[(5 : Json)]))
  let observe (fuel : Nat) : IO (Json × Json × Json) := do
    let request := Pipeline.vmRequest compiled stack fuel "unit"
    let vm ← Pipeline.runVm (← findVm none) request "unit"
    pure (vm, ← Pipeline.runTarget request "unit",
      ← Pipeline.runReference elaboration "fact" stack fuel "unit")
  -- 75 steps are enough for the VM and the target semantics, not for the
  -- reference, which also spends fuel on administrative steps.
  let (vm75, target75, reference75) ← observe 75
  expectThat counter "classify: only the reference out of fuel, the others agreeing, is inconclusive"
    (classify vm75 target75 reference75 "unit" 75 matches .exhausted _)
  let stack121 := Json.arr #[Json.mkObj [("kind", .str "literal"),
    ("literal", Json.mkObj [("type", .str "int"), ("value", (121 : Json))])]]
  expectThat counter "classify: only the reference out of fuel, the VM and the target disagreeing, is a disagreement"
    (classify (vm75.setObjVal! "stack" stack121) target75 reference75 "unit" 75 matches .disagreed _)
  let refCost75 := (member reference75 "cost").getD .null
  let kernel75 := ((member ((member vm75 "cost").getD .null) "kernel").bind asInt?).getD 0
  let withTotal (total : Int) := reference75.setObjVal! "cost" (refCost75.setObjVal! "total" (Json.num (JsonNumber.fromInt total)))
  expectThat counter "classify: only the reference out of fuel, charged exactly the VM's kernel cost, is inconclusive"
    (kernel75 == 75 && classify vm75 target75 (withTotal kernel75) "unit" 75 matches .exhausted _)
  expectThat counter "classify: only the reference out of fuel, charged one more than the VM's kernel cost, is a disagreement"
    (classify vm75 target75 (withTotal (kernel75 + 1)) "unit" 75 matches .disagreed _)
  expectThat counter "classify: only the reference out of fuel, its steps off the budget, is a disagreement"
    (classify vm75 target75 (reference75.setObjVal! "cost" (refCost75.setObjVal! "steps" (74 : Json))) "unit" 75
      matches .disagreed _)
  let (vm, target, reference) ← observe 3
  expectThat counter "classify: every executor out of fuel is inconclusive"
    (classify vm target reference "unit" 3 matches .exhausted _)
  expectThat counter "classify: the reference finishing where the others run out of fuel is a disagreement"
    (classify vm target (reference.setObjVal! "status" (.str "success") |>.setObjVal! "trap" .null) "unit" 3
      matches .disagreed _)
  -- A budget that ends exactly at a faulting step runs out on every executor,
  -- and one more step reaches the fault on every executor. The number of
  -- steps before the fault is counted by hand from the source.
  for (source, entry, inputs, before) in
      [("division", "divmod", Json.arr #[(7 : Json), (0 : Json)], 2),
       ("division", "divmod", Json.arr #[Json.num (-9223372036854775808), Json.num (-1)], 2),
       ("signed", "diff", Json.arr #[(0 : Json), Json.num (-9223372036854775808)], 0),
       ("sequences", "element", Json.arr #[Json.arr #[(4 : Json)], (1 : Json)], 0),
       ("sequences", "third", Json.arr #[Json.arr #[(4 : Json)]], 1)] do
    let loaded ← Pipeline.load s!"examples/programs/{source}.firth" none
    let elaboration ← Pipeline.elaborate loaded "unit"
    let compiled ← Pipeline.compile loaded elaboration entry "unit"
    let stack ← IO.ofExcept (Pipeline.initialValues inputs)
    for (fuel, code) in [(before, "fuel-exhausted"), (before + 1, "primitive-fault")] do
      let request := Pipeline.vmRequest compiled stack fuel "unit"
      let answers := [("the VM", ← Pipeline.runVm (← findVm none) request "unit"),
        ("the target semantics", ← Pipeline.runTarget request "unit"),
        ("the reference", ← Pipeline.runReference elaboration entry stack fuel "unit")]
      for (executor, answer) in answers do
        expectThat counter s!"{executor} stops {entry} {inputs.compress} on {fuel} steps with {code}"
          (member answer "status" == some (.str "trap") && member answer "trap" == some (.str code)) answer.compress
  let loaded ← Pipeline.load "examples/programs/division.firth" none
  let elaboration ← Pipeline.elaborate loaded "unit"
  let compiled ← Pipeline.compile loaded elaboration "divmod" "unit"
  let stack ← IO.ofExcept (Pipeline.initialValues (Json.arr #[(7 : Json), (0 : Json)]))
  let request := Pipeline.vmRequest compiled stack 2 "unit"
  let vm ← Pipeline.runVm (← findVm none) request "unit"
  let target ← Pipeline.runTarget request "unit"
  let reference ← Pipeline.runReference elaboration "divmod" stack 2 "unit"
  expectThat counter "classify: fuel that ends at the faulting step is inconclusive"
    (classify vm target reference "unit" 2 matches .exhausted _)
  expectThat counter "classify: the same with the reference reaching the fault is a disagreement"
    (classify vm target (reference.setObjVal! "trap" (.str "primitive-fault")) "unit" 2 matches .disagreed _)
  expectThat counter "classify: the same with only the VM out of fuel is a disagreement"
    (classify vm (target.setObjVal! "trap" (.str "primitive-fault"))
      (reference.setObjVal! "trap" (.str "primitive-fault")) "unit" 2 matches .disagreed _)
  let request := Pipeline.vmRequest compiled stack defaultFuel "unit"
  let vm ← Pipeline.runVm (← findVm none) request "unit"
  let target ← Pipeline.runTarget request "unit"
  let reference ← Pipeline.runReference elaboration "divmod" stack defaultFuel "unit"
  let vmTrace := ((member vm "trace").bind asArray?).getD []
  let plantedLast := vmTrace.mapIdx fun index event =>
    if index + 1 == vmTrace.length then event.setObjVal! "stack" (.arr #[]) else event
  expectThat counter "classify: a VM faulting event whose stack is not the final stack is a disagreement"
    (classify (vm.setObjVal! "trace" (.arr plantedLast.toArray)) target reference "unit" defaultFuel matches .disagreed _)
  expectThat counter "classify: with enough fuel every executor faults alike"
    (match classify vm target reference "unit" defaultFuel with
     | .agreed agreement => agreement.trap == some "primitive-fault"
     | _ => false)
  -- qtrap: the VM and the target trap with a quotation on the stack. With
  -- the reference trapping with another code, the trap codes differ: a
  -- disagreement, found before the quotation makes the run unjudgeable.
  let loaded ← Pipeline.load "src/agent/cli-fixtures/qtrap.firth" none
  let elaboration ← Pipeline.elaborate loaded "unit"
  let compiled ← Pipeline.compile loaded elaboration "main" "unit"
  let request := Pipeline.vmRequest compiled [] defaultFuel "unit"
  let qv ← Pipeline.runVm (← findVm none) request "unit"
  let qt ← Pipeline.runTarget request "unit"
  let qr ← Pipeline.runReference elaboration "main" [] defaultFuel "unit"
  expectThat counter "classify: qtrap as it runs cannot be judged"
    (classify qv qt qr "unit" defaultFuel matches .unsupported _)
  expectThat counter "classify: qtrap with the reference trapping with another code is a disagreement"
    (classify qv qt (qr.setObjVal! "trap" (.str "stack-fault")) "unit" defaultFuel matches .disagreed _)
  expectThat counter "classify: qtrap with the reference succeeding is a disagreement"
    (classify qv qt (qr.setObjVal! "status" (.str "success") |>.setObjVal! "trap" .null) "unit" defaultFuel
      matches .disagreed _)
  -- Executor answers are read as the gate reads them.
  for (name, text) in [("an exponent", "{\"request_id\":\"r\",\"n\":2e0}"),
      ("a fraction", "{\"request_id\":\"r\",\"n\":2.0}"),
      ("a duplicate member", "{\"request_id\":\"r\",\"n\":1,\"n\":1}")] do
    let parsed ← (Pipeline.parseResponse "unit" "r" text.toUTF8).toBaseIO
    expectThat counter s!"parseResponse: refuses {name}" (parsed matches .error _)
  let parsed ← (Pipeline.parseResponse "unit" "r" "{\"request_id\":\"r\",\"s\":\"1e5 \\\" 2.0\",\"n\":-20}".toUTF8).toBaseIO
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
    "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"fuel\":1000000001,\"expect\":[1]}]}"
  refuses "an empty case list" "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[]}"
  refuses "an exponent in an expected stack"
    "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"expect\":[1.2e2]}]}"
  refuses "an exponent in a stack"
    "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[5e0],\"expect\":[1]}]}"
  refuses "an exponent in fuel"
    "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"fuel\":1e3,\"expect\":[1]}]}"
  refuses "an uppercase exponent in fuel"
    "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"fuel\":1E3,\"expect\":[1]}]}"
  refuses "the same name given twice"
    "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"name\":\"a\",\"entry\":\"m\",\"stack\":[],\"expect\":[1]},{\"name\":\"a\",\"entry\":\"m\",\"stack\":[],\"fuel\":50,\"expect\":[1]}]}"
  match decode "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"expect\":[1]},{\"entry\":\"m\",\"stack\":[],\"fuel\":50,\"expect\":[1]}]}" with
  | .ok suite =>
      expectThat counter "case file: two unnamed cases with the same entry and stack get distinct names"
        (suite.cases.map (·.name) == ["dir/p.firth m []", "dir/p.firth m [] (cases[1])"]) (toString (suite.cases.map (·.name)))
  | .error error => expectThat counter "case file: two unnamed cases with the same entry and stack are read" false error
  refuses "a case file over 1 MiB"
    ("{\"schema\":\"firth.cases.v1\",\"comment\":\"" ++ String.ofList (List.replicate (1024 * 1024) 'x') ++
      "\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"expect\":[1]}]}")
  expectThat counter "case file: an expected stack that is not portable is named as the expected stack"
    (decode "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[],\"expect\":[[1,true]]}]}" matches
      .error "cases[0].expect: use booleans, signed 64-bit integers, strings, {\"bytes\": [...]} with bytes from 0 to 255, null, or arrays of values of one of those types or of arrays")
  -- A Text in an expected stack is accepted; `text.cases.json` checks what
  -- it is compared as.
  expectThat counter "case file: a Text in an expected stack is accepted"
    (decode "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[\"x\"],\"expect\":[{\"bytes\":[120]}]}]}" matches .ok _)
  expectThat counter "case file: a stack that is not portable is named as the stack"
    (decode "{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"m\",\"stack\":[[[1],2]],\"expect\":[1]}]}" matches
      .error "cases[0].stack: use booleans, signed 64-bit integers, strings, {\"bytes\": [...]} with bytes from 0 to 255, null, or arrays of values of one of those types or of arrays")
  let legacy := decode "{\"schema\":\"firth.tests.v1\",\"source\":\"p.firth\",\"cases\":[{\"name\":\"a\",\"entry\":\"m\",\"stack\":[1],\"expected_stack\":[2]}]}"
  let legacyRead : Bool := match legacy with
    | .ok suite => suite.cases.all (fun c => c.expect matches .stack _)
    | .error _ => false
  expectThat counter "case file: a firth.tests.v1 suite is read as expected stacks" legacyRead

/-- Follow-ups to the review of #267: each is a planted input that the
command used to accept or mishandle. -/
private def followups (counter : IO.Ref Nat) : IO Unit := do
  let root ← checkoutRoot
  let real ← findVm none
  let work := root / ".lake" / "build" / "firth-cli-test-followups"
  try IO.FS.removeDirAll work catch _ => pure ()
  IO.FS.createDirAll work
  let sh (script : String) : IO Unit := do
    let out ← IO.Process.output { cmd := "/bin/sh", args := #["-c", script], cwd := work }
    if out.exitCode != 0 then throw <| IO.userError s!"{script}: {out.stderr}"
  let double := ": main (forall ρ; ρ n:Int^many -- ρ result:Int^many) dup prim +;\n"
  let executable (path : System.FilePath) (body : String) : IO Unit := do
    IO.FS.writeFile path ("#!/bin/sh\n" ++ body)
    IO.setAccessRights path { user := { read := true, write := true, execution := true } }
  let oneCase (name source : String) : String :=
    s!"\{\"schema\":\"firth.cases.v1\",\"source\":\"{source}\",\"cases\":[\{{name}\"entry\":\"main\",\"stack\":[21],\"expect\":[42]}]}"
  -- A generated case label holds at most 256 characters of the source path.
  let long := String.ofList (List.replicate 2000 'a')
  IO.FS.writeFile (work / "long.cases.json") (oneCase "" (long ++ ".firth"))
  let rel : System.FilePath := ".lake" / "build" / "firth-cli-test-followups"
  let longRan ← expectRun counter "test with a very long default source" ["test", "--trace", (rel / "long.cases.json").toString] 69
  expectThat counter "test with a very long default source: the generated name is cut, the reason keeps the path"
    ((longRan.stdout.splitOn long).length == 2) s!"{longRan.stdout.length} characters"
  -- The case file is named from the checkout, so the path in the name does not
  -- depend on how long the checkout's own path is.
  let cut := ((rel / (long ++ ".firth")).toString).take 256
  expectThat counter "test with a very long default source: the name holds 256 characters of it"
    (longRan.stdout.startsWith s!"ERROR {cut} main [21]: tool failure") (longRan.stdout.take 400).toString
  -- The entry is bounded too, the printed stack as well.
  let entry := String.ofList (List.replicate 2000 'e')
  IO.FS.writeFile (work / "entry.cases.json")
    ("{\"schema\":\"firth.cases.v1\",\"source\":\"p.firth\",\"cases\":[{\"entry\":\"" ++ entry ++ "\",\"stack\":[" ++
      String.intercalate "," (List.replicate 300 "21") ++ "],\"expect\":[42]}]}")
  let entryRan ← expectRun counter "test with a very long entry and stack" ["test", "--trace", (rel / "entry.cases.json").toString] 69
  expectThat counter "test with a very long entry and stack: the name is bounded"
    (entryRan.stdout.startsWith s!"ERROR {(rel / "p.firth").toString.take 256} {entry.take 256} [21,21,21" &&
      (entryRan.stdout.splitOn "\n").head!.length < 256 * 3 + 100) (entryRan.stdout.take 900).toString
  -- A suite reached through a symlink resolves its source from where the
  -- suite really is, as `firth_run.py` does.
  sh "mkdir -p suites programs aliases/deep"
  IO.FS.writeFile (work / "programs" / "double.firth") double
  IO.FS.writeFile (work / "suites" / "suite.json")
    "{\"schema\":\"firth.tests.v1\",\"source\":\"../programs/double.firth\",\"cases\":[{\"name\":\"double\",\"entry\":\"main\",\"stack\":[21],\"expected_stack\":[42]}]}"
  sh "ln -s ../../suites/suite.json aliases/deep/suite.json"
  let _ ← expectRun counter "test a firth.tests.v1 suite through a symlink" ["test", "--trace",
    (work / "aliases" / "deep" / "suite.json").toString] 0
    (stdout := some (lines ["ok    double: [42] (kernel cost 2, trace agreed)",
      "1 case: 1 passed, 0 failed, 0 disagreed, 0 tool failures"]))
  -- A case whose VM run fails does not undo the load of its source: the next
  -- case runs the text the first one loaded, though the file changed between.
  IO.FS.writeFile (work / "cached.firth") double
  IO.FS.writeFile (work / "cached.cases.json")
    ("{\"schema\":\"firth.cases.v1\",\"source\":\"cached.firth\",\"cases\":[" ++
      "{\"name\":\"first\",\"entry\":\"main\",\"stack\":[21],\"expect\":[42]}," ++
      "{\"name\":\"second\",\"entry\":\"main\",\"stack\":[21],\"expect\":[42]}]}")
  let flaky := work / "flaky-vm.sh"
  let marker := shq (work / "flaky-done")
  executable flaky (s!"if [ ! -e {marker} ]; then : > {marker}; cat >/dev/null\n" ++
    s!"printf '%s\n' ': main (forall ρ; ρ n:Int^many -- ρ result:Int^many) drop 5 ;' > {shq (work / "cached.firth")}\n" ++
    "echo planted >&2; exit 3; fi\n" ++ s!"exec {shq real} vm-run\n")
  let _ ← expectRun counter "test keeps the source it loaded when a case's VM run fails"
    ["test", "--trace", (work / "cached.cases.json").toString, "--vm", flaky.toString] 69
    (stdout := some (lines ["ERROR first: tool failure: firth-vm: exit 3: planted",
      "ok    second: [42] (kernel cost 2, trace agreed)",
      "2 cases: 1 passed, 0 failed, 0 disagreed, 1 tool failure"]))
  -- A line feed in a directory name stays inside its record.
  -- Named from the checkout, so the generated name does not depend on how
  -- long the checkout's own path is.
  let newline : System.FilePath := ".lake" / "build" / "firth-cli-test-followups" / "nl\ndir"
  IO.FS.createDirAll (root / newline)
  IO.FS.writeFile (root / newline / "p.firth") double
  IO.FS.writeFile (root / newline / "p.cases.json") (oneCase "" "p.firth")
  let nl ← expectRun counter "test in a directory whose name holds a line feed" ["test", "--trace",
    (newline / "p.cases.json").toString] 0
  expectThat counter "test in a directory whose name holds a line feed: one result line, one summary"
    ((nl.stdout.splitOn "\n").length == 3 && nl.stdout.startsWith "ok    " && (nl.stdout.splitOn "nl\\u000adir").length == 2)
    nl.stdout
  -- U+2028 and a line feed in a directory name, in a located report and in an
  -- error message.
  let separator : System.FilePath := ".lake" / "build" / "firth-cli-test-followups" / "ls\u2028\nx"
  IO.FS.createDirAll (root / separator)
  IO.FS.writeFile (root / separator / "bad.firth") ": f ( n:Int -- r:Int ) nope ;\n"
  let bad ← expectRun counter "check in a directory whose name holds U+2028" ["check", (separator / "bad.firth").toString] 65
  expectThat counter "check in a directory whose name holds U+2028: the path is escaped"
    ((bad.stdout.splitOn "ls\\u2028\\u000ax/bad.firth:1:24: error:").length == 2 && (bad.stdout.splitOn "\u2028").length == 1)
    bad.stdout
  let missing ← expectRun counter "check a missing file whose name holds U+2028" ["check", (separator / "none.firth").toString] 69
  expectThat counter "check a missing file whose name holds U+2028: one line"
    ((missing.stderr.splitOn "\n").length == 2 && missing.stderr.endsWith "ls\\u2028\\u000ax/none.firth: no such file\n")
    missing.stderr
  -- An escape character, a carriage return and U+2028 in a source file.
  let raw := work / "raw.firth"
  for (name, text) in [("a string", ": f ( -- t:Text ) \"a\x1b[2Kb\" ;\n"),
      ("a word", ": f ( n:Int -- r:Int ) no\x1b[2Kpe ;\n"),
      ("a name", ": f\x1b[2K ( n:Int -- r:Int ) nope ;\n"),
      ("a type", ": f ( n:In\x1bt -- r:Int ) ;\n"),
      ("a comment", ": f ( n:Int -- r:Int ) (* \x1b[2K\r\u2028 *) nope ;\n")] do
    IO.FS.writeFile raw text
    let ran ← firth ["check", raw.toString]
    expectThat counter s!"check a source with an escape character in {name}: refused, and none is printed"
      (ran.status == 65 && !(ran.stdout ++ ran.stderr).any fun c => c == '\x1b' || c == '\r' || c == '\u2028')
      s!"{ran.status} {ran.stdout.quote} {ran.stderr.quote}"
  -- The same in a message and a field of a report.
  expectThat counter "located: control characters in a message and a field are escaped"
    (Render.located "p.firth" none "error" none none "one\ntwo\x1b" [("hint", "a\rb")] ==
      "p.firth: error: one\\u000atwo\\u001b\n  hint: a\\u000db")
  -- A production answer's `verification` must be the VM's labelled statement.
  for (name, sed) in [("null", "s/\"verification\":{[^}]*}/\"verification\":null/"),
      ("other-schema", "s/firth.vm-verification.v1/planted/")] do
    let path := work / s!"{name}-verification-vm.sh"
    executable path s!"{shq real} vm-run | sed '{sed}'\n"
    let ran ← expectRun counter s!"run on a production answer with verification {name}" ["run",
      "examples/mvp/double.firth", "--entry", "main", "--stack", "[21]", "--vm", path.toString] 69 (stdout := some "")
    expectThat counter s!"run on a production answer with verification {name}: the reason"
      ((ran.stderr.splitOn "`verification` is not a `firth.vm-verification.v1` object").length == 2) ran.stderr
  -- A path put into shell text is one word, whatever it holds.
  for path in ["a$HOME b", "x`echo y`", "it's"] do
    let out ← IO.Process.output { cmd := "/bin/sh", args := #["-c", s!"printf %s {shq path}"] }
    expectThat counter s!"shq {path.quote} gives the path back" (out.stdout == path) out.stdout
  let expanded ← IO.Process.output { cmd := "/bin/sh", args := #["-c", "printf %s \"a$HOME b\""] }
  expectThat counter "double quotes, the earlier form, expand a `$` in a path" (expanded.stdout != "a$HOME b") expanded.stdout
  -- A trace of exactly 4096 events, all kept, is compared in full.
  let whole ← Pipeline.load "src/agent/cli-fixtures/edge-complete.firth" none
  let wholeElaboration ← Pipeline.elaborate whole "unit"
  let wholeCompiled ← Pipeline.compile whole wholeElaboration "main" "unit"
  let wholeRequest := Pipeline.vmRequest wholeCompiled [] defaultFuel "unit"
  let wholeVm ← Pipeline.runVm real wholeRequest "unit"
  let wholeTarget ← Pipeline.runTarget wholeRequest "unit"
  let wholeReference ← Pipeline.runReference wholeElaboration "main" [] defaultFuel "unit"
  expectThat counter "classify: a run of exactly 4096 steps is compared in full"
    (match classify wholeVm wholeTarget wholeReference "unit" defaultFuel with
     | .agreed agreement => agreement.traceComparison == some traceAgreed
     | _ => false)
  let cut := ((((member wholeReference "trace").bind asArray?).getD []).dropLast).toArray
  expectThat counter "classify: at 4096 steps, a reference trace one event short is a disagreement"
    (classify wholeVm wholeTarget (wholeReference.setObjVal! "trace" (.arr cut)) "unit" defaultFuel matches .disagreed _)

/-- The excerpt under a diagnostic. -/
private def excerpts (counter : IO.Ref Nat) : IO Unit := do
  expectThat counter "excerpt: a tab before the caret is copied"
    (Render.excerpt "\tab x" (1, 3) (some (1, 4)) == [" 1 | \tab x", "   | \t ^"])
  expectThat counter "excerpt: a range onto a later line is underlined to the end of its first"
    (Render.excerpt "ab\ncd" (1, 2) (some (2, 1)) == [" 1 | ab", "   |  ^"])
  expectThat counter "excerpt: a column past the end of the line still gets a caret"
    (Render.excerpt "ab" (1, 3) (some (1, 3)) == [" 1 | ab", "   |   ^"])
  -- U+2028 and a delete character, before the caret and under it.
  expectThat counter "excerpt: characters a reader may take as a line break are escaped, and the caret allows for it"
    (Render.excerpt "a\u2028b\x7fc" (1, 3) (some (1, 5)) == [" 1 | a\\u2028b\\u007fc", "   |        ^^^^^^^"])
  expectThat counter "excerpt: a line that does not exist shows nothing"
    (Render.excerpt "ab" (4, 1) none == [])
  expectThat counter "excerpt: a two-digit line number widens the gutter"
    ((Render.excerpt (String.join (List.replicate 11 "x\n")) (11, 1) (some (11, 2))) ==
      [" 11 | x", "    | ^"])

/-- The JSON forms of data values (`DataJson.lean`). Every text is written by
hand. The planted reader that gives each item a type of its own is what the
readers must not be: it takes the rows of two types that they refuse. -/
private def dataValues (counter : IO.Ref Nat) : IO Unit := do
  let parsed (text : String) : IO Json := IO.ofExcept (Json.parse text)
  let hi : Interpreter.Literal := .text [104, 105]
  let raw : Interpreter.Literal := .text [255]
  let intRow (values : List Int) : Interpreter.Literal := .seq .int (values.map .int)
  for (name, value, text) in
      [("an integer", (.int (-3) : Interpreter.Literal), "{\"type\":\"int\",\"value\":-3}"),
       ("unit", .unit, "{\"type\":\"unit\"}"),
       ("no booleans", .seq .bool [], "{\"type\":\"seq-bool\",\"value\":[]}"),
       ("texts", .seq .text [hi, raw, .text []],
        "{\"type\":\"seq\",\"element\":\"Text\",\"value\":[\"hi\",{\"bytes\":[255]},\"\"]}"),
       ("no texts", .seq .text [], "{\"type\":\"seq\",\"element\":\"Text\",\"value\":[]}"),
       ("units", .seq .unit [.unit, .unit], "{\"type\":\"seq\",\"element\":\"Unit\",\"value\":[null,null]}"),
       ("rows", .seq (.seq .int) [intRow [1, 2], intRow []],
        "{\"type\":\"seq\",\"element\":\"Seq(Int)\",\"value\":[[1,2],[]]}"),
       ("rows of texts", .seq (.seq .text) [.seq .text [hi], .seq .text []],
        "{\"type\":\"seq\",\"element\":\"Seq(Text)\",\"value\":[[\"hi\"],[]]}")] do
    let json ← parsed text
    expectThat counter s!"data JSON: {name} is written so" (Firth.Agent.literalJson [] value == json)
      (Firth.Agent.literalJson [] value).compress
    expectThat counter s!"data JSON: {name} is read back"
      (match Firth.Agent.decodeLiteral [] "v" json with | .ok read => read == value | .error _ => false)
  for (name, text, error) in
      [("an item of another type", "{\"type\":\"seq\",\"element\":\"Text\",\"value\":[\"a\",1]}",
        "v.value[]: expected a string or an object with exactly the member bytes"),
       ("a row of another type", "{\"type\":\"seq\",\"element\":\"Seq(Int)\",\"value\":[[1],[true]]}",
        "v.value[][]: expected an integer"),
       ("an item that is no row", "{\"type\":\"seq\",\"element\":\"Seq(Int)\",\"value\":[1]}",
        "v.value[]: expected an array of Int"),
       ("a unit that is not null", "{\"type\":\"seq\",\"element\":\"Unit\",\"value\":[0]}",
        "v.value[]: expected null, the one value of Unit"),
       ("no element type", "{\"type\":\"seq\",\"value\":[]}", "v: missing element"),
       ("an element type as source writes it", "{\"type\":\"seq\",\"element\":\"Seq Int\",\"value\":[]}",
        "v.element: not the spelling of a type"),
       ("an undeclared element type", "{\"type\":\"seq\",\"element\":\"Row\",\"value\":[]}",
        "v.element: not the spelling of a type"),
       ("the long form of a sequence of integers", "{\"type\":\"seq\",\"element\":\"Int\",\"value\":[1]}",
        "v: a sequence of Int is written seq-int"),
       ("unit with a value", "{\"type\":\"unit\",\"value\":null}", "v: unit has value"),
       ("an unknown field", "{\"type\":\"seq-int\",\"element\":\"Int\",\"value\":[1]}", "v: unknown field"),
       ("an unknown type", "{\"type\":\"row\",\"value\":[]}", "v: unsupported literal type row")] do
    let read := Firth.Agent.decodeLiteral [] "v" (← parsed text)
    expectThat counter s!"data JSON: {name} is refused"
      (match read with | .error found => found == error | .ok _ => false)
      (match read with | .error found => found | .ok _ => "it was read")
  -- What a person writes, with the type its position declares, if any.
  let rows : Interpreter.DataType := .seq (.seq .int)
  for (name, declared, text, value) in
      [("rows, the first with no item", (none : Option Interpreter.DataType), "[[],[1]]",
        (some (.seq (.seq .int) [intRow [], intRow [1]]) : Option Interpreter.Literal)),
       ("rows of rows, their type said in two places", none, "[[],[[],[true]]]",
        some (.seq (.seq (.seq .bool)) [.seq (.seq .bool) [], .seq (.seq .bool) [.seq .bool [], .seq .bool [.bool true]]])),
       ("texts", none, "[\"hi\",{\"bytes\":[255]}]", some (.seq .text [hi, raw])),
       ("units", none, "[null]", some (.seq .unit [.unit])),
       ("an array with no item", none, "[]", some (intRow [])),
       ("an array with no item where rows are declared", some rows, "[]", some (.seq (.seq .int) [])),
       ("rows with no item where rows of texts are declared", some (.seq (.seq .text)), "[[]]",
        some (.seq (.seq .text) [.seq .text []])),
       ("integers where rows are declared, which keep their type", some rows, "[1]", some (intRow [1])),
       ("values of two types", none, "[1,true]", none),
       ("rows of two types", none, "[[1],[\"a\"]]", none),
       ("a row and an integer", none, "[[1],2]", none),
       ("an integer past the 64-bit range in a row", none, "[[9223372036854775808]]", none),
       ("33 arrays, the deepest value", none, "".pushn '[' 33 |>.pushn ']' 33,
        some ((List.range 32).foldl (fun inner _ => .seq inner.dataType [inner]) (intRow []))),
       ("34 arrays", none, "".pushn '[' 34 |>.pushn ']' 34, none)] do
    let read := Firth.Agent.readPlainData [] "v" (← parsed text) declared
    expectThat counter s!"plain data: {name}"
      (match read, value with | .ok read, some value => read == value | .error _, none => true | _, _ => false)
      (match read with | .error error => error | .ok read => (Firth.Agent.literalJson [] read).compress)
  let planted (json : Json) : Bool :=
    match json with
    | .arr items => items.all fun item => (Firth.Agent.readPlainData [] "v" item).toOption.isSome
    | _ => false
  expectThat counter "plain data: a reader that types each item alone takes rows of two types"
    (planted (← parsed "[[1],[\"a\"]]"))
  for (type, name) in [((.unit : Interpreter.DataType), "Unit"), (.seq .bool, "Seq Bool"),
      (.seq (.seq (.seq .text)), "Seq (Seq (Seq Text))")] do
    expectThat counter s!"data types: `{name}` is how source writes it"
      (Firth.Agent.sourceDataName type == name)
  -- The entry's declared input decides what an array with no item holds, and
  -- a value of another type is refused in the source's own spelling.
  let elaboration ← parsed ("{\"erased_word_types\":[{\"word\":\"w\",\"type\":{\"input\":{\"row\":null,\"items\":" ++
    "[{\"kind\":\"base\",\"name\":\"Seq(Seq(Text))\",\"usage\":\"many\"}]},\"output\":{\"row\":null,\"items\":[]},\"row_variables\":[]}}]}")
  let start (text : String) : IO (Except String (List Json)) := do
    return Pipeline.startingValues elaboration "w" (← parsed text)
  let given ← start "[[[]]]"
  expectThat counter "starting stack: an array with no item takes the declared type"
    (match given with
     | .ok [value] => value.compress ==
         "{\"kind\":\"literal\",\"literal\":{\"element\":\"Seq(Text)\",\"type\":\"seq\",\"value\":[[]]}}"
     | _ => false)
    (match given with | .ok values => (Json.arr values.toArray).compress | .error error => error)
  let wrong ← start "[[[1]]]"
  expectThat counter "starting stack: rows of another type are refused"
    (match wrong with
     | .error error => error ==
         "entry w: initial stack type mismatch; the input is declared as `Seq (Seq Text)`, but the case gives `Seq (Seq Int)`"
     | .ok _ => false)
    (match wrong with | .ok _ => "accepted" | .error error => error)

  -- The kernel's rules on a starting stack, which `startingValues` and
  -- `programType` ask: whatever the values say of themselves, a start that is no
  -- instance of the declared input is refused.
  let takes (name usage : String) := parsed ("{\"row_variables\":[],\"output\":{\"row\":null,\"items\":[]}," ++
    "\"input\":{\"row\":null,\"items\":[{\"kind\":\"base\",\"name\":\"" ++ name ++ "\",\"usage\":\"" ++ usage ++ "\"}]}}")
  let world : Interpreter.Value :=
    .world { stdin := [], args := [], files := [], stdout := .ofBytes [], stderr := .ofBytes [] }
  let bool : Interpreter.Value := .literal (.bool true)
  for (name, type, stack, found) in [
      ("an Int", ← takes "Int" "many", [.literal (.int 3)], none),
      ("the World", ← takes "World" "linear", [world], none),
      ("a Bool for an Int", ← takes "Int" "many", [bool], some "`ρ Bool^many`, but `w` takes `(no row) Int^many`"),
      ("a Bool for the World", ← takes "World" "linear", [bool], some "`ρ Bool^many`, but `w` takes `(no row) World^linear`"),
      ("the World for an Int", ← takes "Int" "many", [world], some "`ρ World^linear`, but `w` takes `(no row) Int^many`"),
      ("the last value on top", ← takes "Int" "many", [.literal (.int 3), bool],
        some "`ρ Int^many Bool^many`, but `w` takes `(no row) Int^many`"),
      ("no value", ← takes "Int" "many", [], some "`ρ`, but `w` takes `(no row) Int^many`")] do
    let checked := match Pipeline.checkStart [] "w" type stack with
      | .ok () => none
      | .error error => some error
    expectThat counter s!"starting stack by the kernel's rules: {name}"
      (checked == found.map ("entry w: the starting stack is " ++ ·)) (checked.getD "accepted")

private instance : Nonempty Interpreter.Literal := ⟨.unit⟩

/-- A value of `type` that nests about `depth` deep, and the next state of the
generator. Its texts have quotes, escapes, control characters, characters of
one to four bytes and, one in three, a byte that no UTF-8 has. -/
private partial def generated (decls : Interpreter.Decls) (type : Interpreter.DataType) (depth state : Nat) :
    Interpreter.Literal × Nat :=
  let next := (state * 1103515245 + 12345) % 2147483648
  let pick (count : Nat) := next / 65536 % count
  let many (count : Nat) (types : List Interpreter.DataType) (state : Nat) :=
    ((List.replicate count types).flatten).foldl (init := (([] : List Interpreter.Literal), state))
      fun (items, state) type => let (item, state) := generated decls type (depth - 1) state; (item :: items, state)
  match type with
  | .int => (.int ([0, 7, -7, 10, -10, 99, 100, 9223372036854775807, -9223372036854775808].getD (pick 9) 0), next)
  | .bool => (.bool (pick 2 == 0), next)
  | .unit => (.unit, next)
  | .text =>
      let pieces := ["", "a", "\"", "\\", "\n", "\r", "\t", "\x00", "\x1f", " ", "\x7f", "é", "€", "😀", "/", "long text"]
      let text := (List.range (pick 6)).map fun index => pieces.getD ((next / 7 + index * (next / 131)) % pieces.length) ""
      let bytes := (String.join text).toUTF8.data.toList
      (.text (if pick 3 == 0 then bytes ++ [255, 5, 50, 150] else bytes), next)
  | .seq element =>
      let (items, state) := many (if depth == 0 then 0 else pick 4) [element] next
      (.seq element items, state)
  | .named name =>
      let cases := ((decls.find name).map (·.cases)).getD []
      let index := if depth == 0 then 0 else pick (max 1 cases.length)
      let types := ((cases[index]?).map (·.fields.map (·.2))).getD []
      let (fields, state) := many 1 types next
      (.node name index fields.reverse, state)

/-- Values from outside and answers at their bounds. A value can nest as deep as
its numbers of links, so reading one back must not write out the path at each
level: at 60,000 links that took more memory than a machine has. -/
private def valueBounds (counter : IO.Ref Nat) : IO Unit := do
  let decls : Interpreter.Decls :=
    [⟨"Chain", [⟨"end", []⟩, ⟨"link", [("next", .named "Chain")]⟩]⟩, ⟨"Raw", [⟨"raw", [("bytes", .seq .int)]⟩]⟩]
  let chain (links : Nat) (last : Interpreter.Literal) : Interpreter.Literal :=
    (List.range links).foldl (fun inner _ => .node "Chain" 1 [inner]) last
  let stop : Interpreter.Literal := .node "Chain" 0 []
  let expect (name : String) (read : Except String Interpreter.Literal) (value : Except String Interpreter.Literal) :=
    expectThat counter s!"value bounds: {name}"
      (match read, value with | .ok read, .ok value => read == value | .error read, .error value => read == value | _, _ => false)
      (match read with | .error error => (error.take 300).toString | .ok _ => "another value")
  -- A value that a run made is read back at any depth.
  let long := chain 60000 stop
  expect "60,000 links are read back" (Firth.Agent.decodeLiteral decls "v" (Firth.Agent.literalJson decls long)) (.ok long)
  -- The path is still in an error, whole.
  let path (links : Nat) := String.join (List.replicate links ".link.next")
  let broken (links : Nat) := Firth.Agent.dataJson decls (chain links (.node "Chain" 1 [.int 5]))
  expect "an error far inside a value has its path"
    (Firth.Agent.decodeData decls "v" (.named "Chain") (broken 1000))
    (.error s!"v{path 1001}: expected an object with one case of Chain: end, link")
  -- From outside, 49,999 links and their end are 100,000 levels.
  let plain (links : Nat) :=
    Firth.Agent.readPlainData decls "v" (Firth.Agent.dataJson decls (chain links stop)) (some (.named "Chain"))
  expect "a value a person wrote may nest 100,000 levels" (plain 49999) (.ok (chain 49999 stop))
  expect "and no deeper" (plain 50000) (.error "v: a value nests deeper than 100000 levels")
  -- What a runner counts before it writes an answer is what it then writes, to
  -- the byte, for values of every kind.
  let long := "".pushn 'n' 300
  let counted : Interpreter.Decls := decls ++
    [⟨"Pair(Int,Seq(@Raw))", [⟨"p", [("a", .int), ("b-2", .seq (.named "Raw")), ("ok?", .bool)]⟩]⟩,
     ⟨"Many", [⟨"none", []⟩, ⟨long, [(long, .text)]⟩, ⟨"two", [("l", .named "Many"), ("r", .seq (.named "Many"))]⟩]⟩]
  let mut state := 1
  let mut sizes := 0
  let mut kinds : List String := []
  for index in List.range 3000 do
    let types : List Interpreter.DataType := [.int, .bool, .unit, .text, .seq .int, .seq .bool, .seq .text,
      .seq .unit, .seq (.seq .int), .named "Chain", .named "Raw", .named "Pair(Int,Seq(@Raw))", .named "Many",
      .seq (.named "Many"), .seq (.named "Pair(Int,Seq(@Raw))")]
    let (value, next) := generated counted (types.getD (index % types.length) .int) 4 state
    state := next
    let json := (Firth.Agent.literalJson counted value).compress
    let written := json.utf8ByteSize
    sizes := sizes + written
    for (kind, sign) in [("an escape", "\\"), ("a control character", "\\u00"), ("bytes", "{\"bytes\":["),
        ("no item", "[]"), ("a case with no field", "{\"none\":{}}"), ("a long case", s!"\{\"{long}\":"),
        ("a character of four bytes", "😀")] do
      if !kinds.contains kind && (json.splitOn sign).length > 1 then kinds := kind :: kinds
    if Firth.Agent.takeLiteral counted value written != some 0 ||
        (Firth.Agent.takeLiteral counted value (written - 1)).isSome then
      expectThat counter s!"value bounds: value {index} is counted as it is written" false
        s!"{written} written, {Firth.Agent.takeLiteral counted value (2 * written + 1000)} left of {2 * written + 1000}: {json.take 300}"
  expectThat counter "value bounds: 3000 values are counted as they are written, those of every kind among them"
    (kinds.length == 7 && sizes > 100000) s!"{sizes} bytes, {kinds}"
  expectThat counter "value bounds: a value of more than the limit is not counted to its end"
    ((Firth.Agent.takeLiteral decls ((List.range 60).foldl (fun inner _ => .seq .int [inner, inner]) (.seq .int []))
      Firth.Agent.maxResponseBytes).isNone)
  -- `{"bytes": [...]}` is a text only where every item is a byte, and the type
  -- at its position decides before its form does.
  let elaboration := Json.mkObj [("types", Firth.Agent.typesJson decls),
    ("erased_word_types", ← IO.ofExcept (Json.parse ("[{\"word\":\"w\",\"type\":{\"input\":{\"row\":null,\"items\":" ++
      "[{\"kind\":\"base\",\"name\":\"@Raw\",\"usage\":\"many\"}]},\"output\":{\"row\":null,\"items\":[]},\"row_variables\":[]}}]")))]
  for text in ["[{\"bytes\":[1000]}]", "[{\"bytes\":[-1]}]", "[{\"bytes\":[65]}]", "[{\"bytes\":[]}]"] do
    let given ← IO.ofExcept (Json.parse text)
    expectThat counter s!"value bounds: {text} may be a record" ((Pipeline.checkValues given).toBool)
    let read := Pipeline.startingValues elaboration "w" given
    expectThat counter s!"value bounds: {text} is a record where one is declared"
      (match read with
       | .ok [value] => value.compress ==
           "{\"kind\":\"literal\",\"literal\":{\"name\":\"Raw\",\"type\":\"node\",\"value\":" ++
             ((text.drop 1).dropEnd 1).toString ++ "}}"
       | _ => false)
      (match read with | .ok values => (Json.arr values.toArray).compress | .error error => error)

/-- The kernel programs of `examples/kernel`, whose values have types that no
source text can name yet: each case compiled, run on the three executors and
compared with the result written by hand in the file. Planted: an expected
result with one value changed, and a program that takes a text out of rows,
which the compiler's recheck must refuse, as it must one that takes the left of
a tree that may be a leaf for its integer. -/
private def kernelExamples (counter : IO.Ref Nat) : IO Unit := do
  let vm ← findVm none
  let root ← checkoutRoot
  let compile (program : Json) (entry : String) : IO Json := do
    let request := Json.mkObj [("request_id", .str "unit"), ("entry", .str entry),
      ("checked_words", (member program "checked_words").getD .null),
      ("erased_word_types", (member program "erased_word_types").getD .null),
      ("gamma_version", .str Pipeline.gammaVersion), ("target_version", .str Pipeline.targetVersion)]
    let request := match member program "types" with
      | some types => request.setObjVal! "types" types
      | none => request
    IO.ofExcept (Compiler.Compile.runRequest request.compress >>= Json.parse)
  for (file, count, key, wrongKey, planted) in
      [("rows", 9, "seq.at[Seq(Int)]", "seq.at[Text]", "[[9,2,3],[1,2,4]]"),
       ("texts", 7, "seq.at[Text]", "seq.at[Int]", "[\"zz\",\"abc\"]"),
       ("trees", 12, "node.get[Tree,0,0]", "node.get[Tree,1,0]",
        "[{\"branch\":{\"left\":{\"leaf\":{\"value\":9}},\"right\":{\"leaf\":{\"value\":2}}}},{\"leaf\":{\"value\":1}}]")] do
    let text ← IO.FS.readFile (root / "examples" / "kernel" / s!"{file}.json")
    let program ← IO.ofExcept (Json.parse text)
    let cases := ((member program "cases").bind asArray?).getD []
    expectThat counter s!"kernel example {file}: {count} cases" (cases.length == count)
    let decls ← IO.ofExcept (Pipeline.declaredTypes program)
    for case in cases do
      let some entry := (member case "entry").bind asStr? | throw <| IO.userError s!"{file}: no entry"
      let given := (member case "stack").getD .null
      let name := s!"kernel example {file}: {entry} {given.compress}"
      let some expect := ((member case "expect").map Cases.Expectation.stack).or
          (((member case "expect_trap").bind asStr?).map Cases.Expectation.trap)
        | throw <| IO.userError s!"{name}: no expected result"
      let compiled ← compile program entry
      let stack ← IO.ofExcept (Pipeline.startingValues program entry given)
      let request := Pipeline.vmRequest compiled stack defaultFuel "unit"
      let vmRun ← Pipeline.runVm vm request "unit"
      let target ← Pipeline.runTarget request "unit"
      let reference ← Pipeline.runReference program entry stack defaultFuel "unit" (decls := decls)
      let judged (expect : Cases.Expectation) : Outcome × String :=
        match classify vmRun target reference name defaultFuel (decls := decls) with
        | .agreed agreement =>
            let outcome := judge { name, source := "", entry, stack := given, world := none,
                                   fuel := defaultFuel, expect } agreement decls
            (outcome, match outcome with | .passed detail | .failed detail => detail | _ => "")
        | .disagreed reason | .unsupported reason | .exhausted reason => (.toolFailure reason, reason)
      let (outcome, detail) := judged expect
      expectThat counter name (outcome matches .passed _) detail
      -- `firth run` uses the VM's production executor.
      let production ← Pipeline.runVm vm
        (Pipeline.vmProductionRequest compiled stack 100000 "unit") "unit"
      expectThat counter s!"{name}, on the production executor"
        (["status", "trap", "stack"].all fun field => member production field == member vmRun field)
        production.compress
      if entry == "kept" || entry == "changed" then
        let (outcome, _) := judged (.stack (← IO.ofExcept (Json.parse planted)))
        expectThat counter s!"{name}: a planted result is a wrong result" (outcome matches .failed _)
    -- The planted key is well formed, and wrong only in its element type.
    let wrong ← IO.ofExcept (Json.parse (text.replace key wrongKey))
    let refused ← compile wrong "equal"
    expectThat counter s!"kernel example {file}: `{wrongKey}` in place of `{key}` is refused"
      ((member refused "compile_error").bind (member · "code") == some (.str "firth.compile.typecheck-failed"))
      refused.compress

/-! ## The memory a long run needs

A trace has an event for every step, up to 4096, so whatever an event repeats
is held that many times. Each check below runs in a process of its own and is
stopped as soon as its peak memory passes the limit. -/

/-- The peak resident memory of a process in kB, from Linux's `/proc`; `none`
once it has ended. On macOS it is what the process holds now, from `ps`, so a
peak between two looks is missed there. -/
private def peakKb (pid : UInt32) : IO (Option Nat) := do
  if onMac then
    return (← IO.Process.output { cmd := "ps", args := #["-o", "rss=", "-p", toString pid] }).stdout.trimAscii.toString.toNat?
  let .ok status ← (IO.FS.readFile s!"/proc/{pid}/status").toBaseIO | return none
  return (status.splitOn "\n").findSome? fun line =>
    if line.startsWith "VmHWM:" then ((line.splitOn " ").filter (!·.isEmpty))[1]?.bind (·.toNat?)
    else none

/-- Runs a command within `limitMb` of memory, and within `limitMs` when it is
given. `look` reads the peak every 5 ms, and a process that passes a limit is killed.
Gives the exit status, `none` if it was killed, the peak in kB and the time in ms. -/
private def runWithinMemory (cmd : String) (args : Array String) (limitMb : Nat)
    (limitMs : Option Nat := none) (look : UInt32 → IO (Option Nat) := peakKb) :
    IO (Option UInt32 × Nat × Nat) := do
  let start ← IO.monoMsNow
  let child ← IO.Process.spawn { cmd, args, cwd := ← checkoutRoot, stdin := .null, stdout := .null }
  let mut peak := 0
  let mut ended := none
  repeat
    let starting := (← IO.monoMsNow) - start < 1000
    if let some kb ← look child.pid then peak := max peak kb
    if peak > limitMb * 1024 then
      -- Until it is the command, the new process shows the peak of this one. Later a
      -- lower number takes nothing back: on macOS it only says that memory was given up.
      if !starting then break
      IO.sleep 200
      if let some kb ← look child.pid then peak := kb
      if peak > limitMb * 1024 then break
    if limitMs.any (· < (← IO.monoMsNow) - start) then break
    ended ← child.tryWait
    if ended.isSome then break
    IO.sleep 5
  if ended.isNone then
    child.kill
    let _ ← child.wait
  return (ended, peak, (← IO.monoMsNow) - start)

/-- A command that must exit with 0 within those limits. -/
private def expectWithinMemory (counter : IO.Ref Nat) (name : String) (cmd : String)
    (args : Array String) (limitMb : Nat) (limitMs : Option Nat := none) : IO Unit := do
  let (ended, peak, elapsed) ← runWithinMemory cmd args limitMb limitMs
  let limits := s!"{limitMb} MB" ++ (limitMs.map (s!" and {·} ms")).getD ""
  expectThat counter s!"{name}: exits with 0 within {limits}" (peak > 0 && ended == some 0)
    (if ended.isNone then s!"  stopped at {peak / 1024} MB after {elapsed} ms" else s!"  exit status {ended}, peak {peak / 1024} MB")

/-- What `firthCliTest reference-run world` and `reference-run quotation` do: a
reference run of 4200 steps that holds, throughout, a `World` with 1 MB of
standard input or a quotation of 4000 instructions. Each event shows only its
kind, and the final stack shows it whole, as does the world observation. -/
private def referenceRun (quotation : Bool) : IO UInt32 := do
  let atoms := [Json.mkObj [("kind", .str "lit"),
    ("value", Json.mkObj [("type", .str "int"), ("value", (1 : Json))])], Json.mkObj [("kind", .str "drop")]]
  let repeated (times : Nat) : Json := .arr (List.replicate times atoms).flatten.toArray
  let state := Json.mkObj [("args", .arr #[]), ("files", .arr #[]), ("stderr", .str ""),
    ("stdin", .str (String.join (List.replicate 10000 ("".pushn 'a' 99 ++ "\n")))), ("stdout", .str "")]
  let held := if quotation then
      Json.mkObj [("kind", .str "quotation"), ("body", repeated 2000), ("usage", .str "many")]
    else Json.mkObj [("kind", .str "world"), ("state", state)]
  let gamma := ("gamma_version", Json.str Pipeline.gammaVersion)
  let request := Json.mkObj [("request_id", .str "unit"), ("dictionary", .mkObj []), ("typing", .null), gamma,
    ("initial_stack", .arr #[held]), ("fuel", (5000 : Json)),
    ("checked_kernel", Json.mkObj [("checking_state", .str "checked"), ("proof_state", .str "available"),
      gamma, ("program", repeated 2100)])]
  let answer ← IO.ofExcept (Firth.ReferenceRun.runRequest request.compress >>= Json.parse)
  let events := ((member answer "trace").bind asArray?).getD []
  let marker := Json.mkObj [("kind", .str (if quotation then "quotation" else "world"))]
  let shown (event : Json) : Bool :=
    (((member event "stack").bind asArray?).getD []).head? == some marker
  let ok := member answer "status" == some (.str "success") && events.length == 4096 &&
    events.all shown && member answer "stack" == some (.arr #[held]) &&
    member answer "world_observation" ==
      some (Json.mkObj [("states", .arr (if quotation then #[] else #[state]))])
  return if ok then 0 else 1

/-- The runs above, and `firth test` on a program that runs a body of 4000
instructions twice, each in the memory allowed. Then `firth test` on a program
that writes 25,000 lines one at a time, which has a time limit too. It takes 1 to 2
seconds, and 161 when each write copies all the output before it, which grows with
the square of the lines (10,000 took 31, less than the limit of 35). What it must
write is made here, not by the program. A quotation of that size held
on the stack is not run through `firth test`: the VM's own trace repeats it and
passes the 64 MiB limit (`todo.reference-trace-residual-program`). -/
private def longRuns (counter : IO.Ref Nat) : IO Unit := do
  let build := (← checkoutRoot) / ".lake" / "build"
  -- 200 MB of bytes that are written, held for 20 s or until it is stopped.
  let (ended, peak, _) ← runWithinMemory "python3"
    #["-c", "import time; held = b'x' * 200000000; time.sleep(20)"] 100
  expectThat counter "planted: a process that holds more than its limit is stopped"
    (ended.isNone && peak > 100 * 1024) s!"{ended} {peak} kB"
  -- What `ps` may show on macOS: 200 MB once, 1.2 s after the start, and then 1 MB.
  let start ← IO.monoMsNow
  let shown ← IO.mkRef false
  let (ended, peak, _) ← runWithinMemory "sleep" #["3"] 100 (look := fun _ => do
    if (← IO.monoMsNow) - start < 1200 || (← shown.get) then return some 1024
    shown.set true
    return some (200 * 1024))
  expectThat counter "planted: a process that gives its memory up again is stopped too"
    (ended.isNone && peak == 200 * 1024) s!"{ended} {peak} kB"
  -- What this process holds, before the new one is the command.
  let shown ← IO.mkRef false
  let (ended, peak, _) ← runWithinMemory "sleep" #["1"] 100 (look := fun _ => do
    if ← shown.get then return some 1024
    shown.set true
    return some (200 * 1024))
  expectThat counter "the memory of the test itself is not taken for that of a command"
    (ended == some 0 && peak == 1024) s!"{ended} {peak} kB"
  for (kind, held) in [("world", "a World with 1 MB of input"), ("quotation", "a quotation of 4000 instructions")] do
    expectWithinMemory counter s!"4200 reference steps with {held} on the stack"
      (← IO.appPath).toString #["reference-run", kind] 400
  let base := build / "firth-cli-test-long-body"
  IO.FS.writeFile (base.addExtension "firth")
    (": pad (forall ρ; ρ -- ρ) " ++ String.join (List.replicate 2000 "0 drop ") ++
      ";\n: main (forall ρ; ρ -- ρ n:Int^many) pad pad 5 ;\n")
  IO.FS.writeFile (base.addExtension "cases.json")
    ("{\"schema\": \"firth.cases.v1\", \"source\": \"firth-cli-test-long-body.firth\", " ++
      "\"cases\": [{\"name\": \"long\", \"entry\": \"main\", \"stack\": [], \"expect\": [5]}]}\n")
  expectWithinMemory counter "firth test of 8000 steps through a body of 4000 instructions"
    (build / "bin" / "firth").toString #["test", "--trace", (base.addExtension "cases.json").toString] 400
  let text := String.join ((List.range 25000).map fun i =>
    let digits := toString (i + 1)
    "line ".pushn '0' (5 - digits.length) ++ digits ++ " of all\n")
  -- A case file names a source in its own directory.
  IO.FS.writeFile (build / "many-writes.firth")
    (← IO.FS.readFile ((← checkoutRoot) / "src" / "agent" / "cli-fixtures" / "many-writes.firth"))
  let cases := build / "firth-cli-test-many-writes.cases.json"
  IO.FS.writeFile cases (Json.mkObj [("schema", .str "firth.cases.v1"),
    ("source", .str "many-writes.firth"),
    ("cases", .arr #[Json.mkObj [("name", .str "25,000 lines"), ("fuel", (1000000 : Json)),
      ("world", Json.mkObj [("stdin", .str text)]),
      ("expect_world", Json.mkObj [("stdout", .str text), ("stdin_rest", .str "")])]])]).compress
  expectWithinMemory counter "firth test of a program that writes 25,000 lines"
    (build / "bin" / "firth").toString #["test", "--trace", cases.toString] 400 (some 35000)

/-- Worlds and recursion past the VM's own defaults, 1 MiB of request and 2^20
frames: `firth test` gives the VM the memory of the machine instead. The files
are made here, and what a program must leave is counted from them, not taken
from a run. The planted bugs: a wrong expected byte and a VM that reports one,
both past the first MiB, a wrong result past 2^20 frames, and files and requests
that the memory allowed cannot hold. -/
private def largerWorlds (counter : IO.Ref Nat) : IO Unit := do
  let root ← checkoutRoot
  let dir := root / ".lake" / "build" / "firth-cli-test-larger"
  IO.FS.createDirAll dir
  let cases := dir / "larger.cases.json"
  let write (source items : String) : IO Unit := IO.FS.writeFile cases
    ("{\"schema\": \"firth.cases.v1\", \"root\": \"../../..\", \"source\": \"../../../" ++ source ++
      "\", \"cases\": [" ++ items ++ "]}")
  let test (name : String) (status : UInt32) (parts : List String) (options : List String := []) : IO Unit := do
    let ran ← expectRun counter name (["test", cases.toString] ++ options) status
    for part in parts do
      expectThat counter s!"{name}: `{part}`" ((ran.stdout.splitOn part).length == 2) (ran.stdout.take 2000).toString
  -- 1,150 words, whose request is over 1 MiB and whose image is about 250,000
  -- bytes: the image has the only limit of a program's size.
  -- 1 < 2, so the last word adds: 1 + 2 + 1150 = 1153; for 5 and 2 it gives (5 - 2) * 1150 = 3450.
  let word (n : Nat) := s!": w{n} (a:Int b:Int -- r:Int) locals \{ a b } \{ a b prim < [ a b prim + {n} prim + ] [ a b prim - {n} prim * ] if };\n"
  IO.FS.writeFile (dir / "many.firth") (Nat.fold 1150 (fun n _ text => text ++ word (n + 1)) "")
  let last (stack expected : String) := s!"\{\"name\": \"{stack}\", \"entry\": \"w1150\", \"stack\": [{stack}], \"expect\": [{expected}]}"
  write ".lake/build/firth-cli-test-larger/many.firth" (last "1, 2" "1153" ++ ", " ++ last "5, 2" "3451")
  test "test a program of 1150 words" 66 ["ok    1, 2: [1153]", "FAIL  5, 2: wrong result: expected [3451], every executor gave [3450]"]
  let many ← expectRun counter "run a word of a program of 1150 words"
    ["run", (dir / "many.firth").toString, "--entry", "w1150", "--stack", "[5, 2]"] 0
  expectThat counter "run a word of a program of 1150 words: 3450" (many.stdout == "[3450]\n") many.stdout
  -- `reverse` holds a frame for each line. 1,100,000 lines are 2,200,000 bytes
  -- and more than 2^20 = 1,048,576 frames.
  let digit (n : Nat) := (toString (n % 10)).push '\n'
  let lines := 1100000
  IO.FS.writeFile (dir / "lines") (Nat.fold lines (fun n _ text => text ++ digit n) "")
  let reversed := Nat.fold lines (fun n _ text => text ++ digit (lines - 1 - n)) ""
  IO.FS.writeFile (dir / "reversed") reversed
  let changed := reversed.toUTF8.set! 2000000 'x'.toUInt8
  IO.FS.writeBinFile (dir / "changed") changed
  let reverse (name expected : String) := s!"\{\"name\": \"{name}\", \"fuel\": 100000000, \"world\": \{\"stdin\": \{\"file\": \"lines\"}}, " ++
    s!"\"expect_world\": \{\"stdin_rest\": \"\", \"stdout\": \{\"file\": \"{expected}\"}}}"
  write "src/agent/cli-fixtures/executors.firth" (reverse "right" "reversed" ++ ", " ++ reverse "a wrong byte" "changed")
  test "test 1100000 lines in reverse" 66 ["ok    right: stdout ", "stopped at their limit of 256 frames)",
    "FAIL  a wrong byte: wrong stdout: expected ", "2 cases: 1 passed, 1 failed, 0 disagreed, 0 tool failures"]
  -- `deep` costs 11 for each level and 8 for the last, by its source.
  let deep (expected : Nat) := s!"\{\"name\": \"deep {expected}\", \"entry\": \"deep\", \"stack\": [1100000], \"fuel\": 100000000, \"expect\": [{expected}]}"
  write "src/agent/cli-fixtures/executors.firth" (deep 1100000 ++ ", " ++ deep 1100001)
  test "test 1100000 levels" 66 ["ok    deep 1100000: [1100000] (kernel cost 12100008)",
    "FAIL  deep 1100001: wrong result: expected [1100001], the reference and the production executor gave [1100000]"]
  -- A copy of 1.5 MiB, UTF-8 and not, whose last byte alone is a `Z`.
  let size := 1536 * 1024
  for (kind, byte, last, planted) in [("text", 'a'.toUInt8, "Z\"", "Y\""), ("bytes", 255, ",90]", ",91]")] do
    let contents : ByteArray := ⟨(Array.replicate (size - 1) byte).push 'Z'.toUInt8⟩
    IO.FS.writeBinFile (dir / kind) contents
    IO.FS.writeBinFile (dir / s!"{kind}-changed") (contents.set! (size - 1) 'Y'.toUInt8)
    let file (name path : String) := s!"\{\"name\": \"{name}\", \"contents\": \{\"file\": \"{path}\"}}"
    let copy (name path : String) := s!"\{\"name\": \"{name}\", \"world\": \{\"args\": [\"a\", \"b\"], \"files\": [{file "a" kind}]}, " ++
      s!"\"expect_world\": \{\"files\": [{file "a" kind}, {file "b" path}]}}"
    write "examples/io/copy.firth" (copy "right" kind ++ ", " ++ copy "a wrong byte" s!"{kind}-changed")
    test s!"test a copy of 1.5 MiB of {kind}" 66 ["ok    right: stdout \"\", status 0 (kernel cost 45)",
      "FAIL  a wrong byte: wrong files: expected ", "2 cases: 1 passed, 1 failed, 0 disagreed, 0 tool failures"]
    let vm := dir / "changing-vm.sh"
    IO.FS.writeFile vm s!"#!/bin/sh\n{shq (← findVm none)} \"$@\" | sed 's/{last}/{planted}/'\n"
    IO.setAccessRights vm { user := { read := true, write := true, execution := true } }
    write "examples/io/copy.firth" (copy "right" kind)
    test s!"test a copy of 1.5 MiB of {kind} on a VM that changes its last byte" 67
      ["DIFF  right: the executors disagree: right: the world's files differs: conformance executor "] ["--vm", vm.toString]
  -- A copy of 2,900,000 control characters, each 6 bytes in JSON: the reference shows
  -- the two files twice, 69,600,000 bytes, over the 64 MiB that a trace may have.
  let control := 2900000
  IO.FS.writeBinFile (dir / "control") ⟨Array.replicate control 1⟩
  let file (name : String) := s!"\{\"name\": \"{name}\", \"contents\": \{\"file\": \"control\"}}"
  write "examples/io/copy.firth" (s!"\{\"name\": \"right\", \"world\": \{\"args\": [\"a\", \"b\"], \"files\": [{file "a"}]}, " ++
    s!"\"expect_world\": \{\"files\": [{file "a"}, {file "b"}]}}")
  test "test a case whose answer is over 64 MiB" 0 ["ok    right: stdout \"\", status 0 (kernel cost 45)"]
  -- The three files take 130 bytes of memory for each byte, 1,131,000,000: a case let
  -- through with no more than that is not stopped for its answer, nor one where the
  -- free memory is not known.
  for memory in [some 1131000000, none] do
    expectThat counter s!"the limit of an answer with {memory.getD 0} bytes of memory"
      (largestAnswer (3 * control) memory ≥ 24 * control && 24 * control > Pipeline.vmOutputLimit)
  -- 1,000,000 control characters held by each of 300 levels: the conformance executor
  -- and the target semantics stop with 256 of them, 1.5 GB of JSON if they showed it.
  -- 301 times the length is added up, so the status is 0; planted, 1 is expected.
  IO.FS.writeBinFile (dir / "held") ⟨Array.replicate 1000000 1⟩
  let held (name status : String) := s!"\{\"name\": \"{name}\", \"entry\": \"held-text\", \"world\": \{\"stdin\": \{\"file\": \"held\"}}, \"expect_world\": \{\"stdin_rest\": \"\", \"status\": {status}}}"
  write "src/agent/cli-fixtures/executors.firth" (held "right" "0" ++ ", " ++ held "a wrong status" "1")
  test "test a text held past 256 frames" 66 ["ok    right: stdout \"\", status 0", "stopped at their limit of 256 frames)",
    "FAIL  a wrong status: ", "2 cases: 1 passed, 1 failed, 0 disagreed, 0 tool failures"]
  -- The stack at a fault is compared, so every executor shows it: here 21 texts of
  -- 100,000 bytes.
  IO.FS.writeBinFile (dir / "held") ⟨Array.replicate 100000 1⟩
  write "src/agent/cli-fixtures/executors.firth" "{\"name\": \"fault\", \"entry\": \"held-text-fault\", \"world\": {\"stdin\": {\"file\": \"held\"}}, \"expect_trap\": \"primitive-fault\"}"
  test "test a fault over texts that are held" 0 ["ok    fault: every executor trapped with primitive-fault"]
  -- A case without a name is shown with its world as the file gives it.
  write "src/agent/cli-fixtures/executors.firth" "{\"entry\": \"held-text-fault\", \"world\": {\"stdin\": {\"file\": \"held\"}}, \"expect_trap\": \"primitive-fault\"}"
  test "test a case without a name whose input is a file" 0 ["held-text-fault {\"stdin\":{\"file\":\"held\"}}: every executor trapped"]
  -- What a case can name, and what it cannot.
  let named (path : String) := "{\"name\": \"n\", \"world\": {\"stdin\": " ++ path ++ "}, \"expect_world\": {}}"
  let _ ← (IO.FS.createDirAll (dir / "directory"))
  for (path, status, part) in [("{\"file\": \"none\"}", 69, "ERROR n: tool failure: cannot read "),
      ("{\"file\": \"directory\"}", 69, "directory: it is not a regular file")] do
    write "examples/io/line-count.firth" (named path)
    test s!"test a world whose input is {path}" status [part]
  for (path, part) in [("{\"file\": \"/dev/null\"}", "cases[0].world.stdin: /dev/null: absolute paths are not accepted"),
      ("{\"file\": \"\"}", "cases[0].world.stdin: expected a non-empty string"),
      ("{\"file\": 7}", "cases[0].world.stdin: expected a string or"),
      ("{\"file\": \"lines\", \"bytes\": []}", "cases[0].world.stdin: expected a string or")] do
    write "examples/io/line-count.firth" (named path)
    let ran ← expectRun counter s!"test a world whose input is {path}" ["test", cases.toString] 64
    expectThat counter s!"test a world whose input is {path}: the reason" ((ran.stderr.splitOn part).length > 1) ran.stderr
  -- Memory: a case is refused before it runs, and the VM says when it has none.
  write "examples/io/line-count.firth" (named "{\"file\": \"lines\"}")
  let suite ← IO.ofExcept (Cases.decode dir.toString (← IO.FS.readFile cases))
  let some case := suite.cases.head? | throw (IO.userError "no case")
  -- 2,200,000 bytes times 130.
  for (memory, fits) in [(286000000, true), (285999999, false)] do
    let loaded ← loadFiles case (some memory)
    expectThat counter s!"a file of 2200000 bytes with {memory} bytes of memory" (match loaded with
      | .ok (case, size) => fits && size == 2200000 && (case.world.map (·.stdin.length)) == some 2200000
      | .error error => !fits && (error.splitOn "nothing was run").length == 2 && (error.splitOn "2200000 bytes").length == 2)
  let loaded ← Pipeline.load "examples/io/line-count.firth" none
  let compiled ← Pipeline.compile loaded (← Pipeline.elaborate loaded "unit") "main" "unit"
  let world := Json.mkObj [("stdin", .str reversed), ("args", .arr #[]), ("files", .arr #[]), ("stdout", .str ""), ("stderr", .str "")]
  let request := Pipeline.vmProductionRequest compiled [] 100000000 "unit" (some world)
  if onMac then linuxOnly "a VM with too little memory for its request" "no `ulimit -v` can be set so low"
  else
    for memory in [6000000, 9000000] do
      let ran ← (Pipeline.runVm (← findVm none) request "unit" (memory := some memory)).toBaseIO
      expectThat counter s!"a VM with {memory} bytes of memory says that it has too little" (match ran with
        | .error error => (toString error).startsWith s!"firth-vm ran out of memory: {memory / 1048576} MiB was free or allowed when it started"
        | .ok _ => false) (match ran with | .error error => toString error | .ok _ => "it ran")
    -- With 1 MiB the VM is not even loaded.
    let ran ← (Pipeline.runVm (← findVm none) request "unit" (memory := some 1048576)).toBaseIO
    expectThat counter "a VM that cannot start names its memory limit" (match ran with
      | .error error => ((toString error).splitOn "its memory was limited to 1 MiB, what was free or allowed when it started").length == 2
      | .ok _ => false) (match ran with | .error error => toString error | .ok _ => "it ran")
  let killed := dir / "killed-vm.sh"
  IO.FS.writeFile killed "#!/bin/sh\nkill -SEGV $$\n"
  IO.setAccessRights killed { user := { read := true, write := true, execution := true } }
  let ran ← (Pipeline.runVm killed.toString request "unit" (memory := some 900000000)).toBaseIO
  expectThat counter "a VM killed by a signal names its memory limit" (match ran with
    | .error error => toString error == "firth-vm: exit 139: ; its memory was limited to 858 MiB, what was free or allowed when it started"
    | .ok _ => false) (match ran with | .error error => toString error | .ok _ => "it ran")
  -- A VM that answers with a fault for lack of memory, in place of the division by
  -- zero that the case expects: no verdict, whichever of the two subcodes it gives.
  let vm := dir / "allocation-vm.sh"
  for (trap, subcode) in [("resource-fault", "allocation-failure"), ("host-error", "allocation")] do
    IO.FS.writeFile vm (s!"#!/bin/sh\n{shq (← findVm none)} \"$@\" | sed 's/\"trap\":\"primitive-fault\"/\"trap\":\"{trap}\"/; " ++
      s!"s/\"trap_subcode\":[^,}]*/\"trap_subcode\":\"{subcode}\"/'\n")
    IO.setAccessRights vm { user := { read := true, write := true, execution := true } }
    write "examples/programs/division.firth" "{\"name\": \"n\", \"entry\": \"divmod\", \"stack\": [7, 0], \"expect_trap\": \"primitive-fault\"}"
    test s!"test on a VM that answers {subcode}" 69 ["ERROR n: tool failure: firth-vm ran out of memory"] ["--vm", vm.toString]
    let ran ← expectRun counter s!"run on a VM that answers {subcode}"
      ["run", "examples/programs/division.firth", "--root", ".", "--entry", "divmod", "--stack", "[7, 0]", "--vm", vm.toString]
      (if subcode == "allocation" then 69 else 70) (stdout := some "")
    expectThat counter s!"run on a VM that answers {subcode}: the reason" (ran.stderr.startsWith
      (if subcode == "allocation" then "firth: firth-vm ran out of memory"
        else "examples/programs/division.firth: `divmod` reached its memory limit at divmod@2: ")) ran.stderr
  -- An ordinary run has the memory as its limit, of frames too: 1,100,000 levels are
  -- more than 2^20 frames. An endless recursion ends at the limit of the memory, on a stack, as a program and as a built file, with what it wrote before.
  let _ ← expectRun counter "run 1100000 levels" ["run", "src/agent/cli-fixtures/executors.firth", "--entry", "deep",
    "--stack", "[1100000]"] 0 (stdout := some "[1100000]\n")
  let _ ← expectRun counter "run 1100000 levels in a program" ["run", "src/agent/cli-fixtures/deep-program.firth"] 7
    (stdout := some "") (stderr := some "")
  let built := dir / "endless"
  let _ ← expectRun counter "build an endless recursion" ["build", "src/agent/cli-fixtures/endless.firth", "-o", built.toString] 0
  -- A VM with 300,000 KiB, 292 MiB. `firth` itself needs about 4.5 GiB of address space.
  let small := dir / "small-vm.sh"
  IO.FS.writeFile small s!"#!/bin/sh\nulimit -v 300000\nexec {shq (← findVm none)} \"$@\"\n"
  IO.setAccessRights small { user := { read := true, write := true, execution := true } }
  let endless := "src/agent/cli-fixtures/endless.firth"
  let cause := "a recursion that never ends is a usual cause, or a value that only grows"
  let given := dir / "given"
  let telling := dir / "telling-vm.sh"
  if onMac then
    linuxOnly "an endless recursion, the size of an answer and a VM's own limit with `ulimit`" "macOS takes no limit so low"
    -- There the VM says how much is free. The planted fault: one that is not asked
    -- stops at the 2^20 frames of a run whose memory nobody knows.
    let ran ← expectRun counter "an endless recursion in the free memory" ["run", endless, "--entry", "levels", "--stack", "[0]"] 70
      (stdout := some "")
    expectThat counter "an endless recursion in the free memory: the limit is named"
      ((ran.stderr.splitOn "7/8 of the memory that was free").length == 2) ran.stderr
    let unasked := dir / "unasked-vm.sh"
    IO.FS.writeFile unasked s!"#!/bin/sh\n[ \"$1\" != free-memory ] || exit 2\nexec {shq (← findVm none)} \"$@\"\n"
    IO.setAccessRights unasked { user := { read := true, write := true, execution := true } }
    let ran ← expectRun counter "planted: 1100000 levels on a VM that does not say what is free" ["run",
      "src/agent/cli-fixtures/executors.firth", "--entry", "deep", "--stack", "[1100000]", "--vm", unasked.toString] 70 (stdout := some "")
    expectThat counter "planted: a VM that does not say what is free stops at the frames"
      ((ran.stderr.splitOn "(frame-limit)").length == 2) ran.stderr
    -- The VM says how large an answer may be too, whatever `--memory` gives. The answer has
    -- some hundred bytes more than the 64 MiB that hold where nobody says, and where 6 GB
    -- are free. With 3 GB it is less: 1/75.
    for (name, free, args, most) in [("where 20 GB are free", 20000000000, [], none),
        ("where 20 GB are free, with --memory", 20000000000, ["--memory", "2000"], none),
        ("where 6 GB are free, with --memory", 6000000000, ["--memory", "2000"], some 67108864),
        ("where 3 GB are free", 3000000000, [], some 40000000)] do
      IO.FS.writeFile telling s!"#!/bin/sh\n[ \"$1\" != free-memory ] || \{ echo {free}; exit 0; }\nexec {shq (← findVm none)} \"$@\"\n"
      IO.setAccessRights telling { user := { read := true, write := true, execution := true } }
      let ran ← firth (["run", "src/agent/cli-fixtures/copies.firth", "--entry", "held", "--stack", "[20, 8]", "--vm",
        telling.toString] ++ args)
      expectThat counter s!"an answer of more than 64 MiB {name}" (match most with
        | none => ran.status == 0 && ran.stdout.utf8ByteSize == 67108892
        | some most => ran.status == 69 && ran.stdout.isEmpty && (ran.stderr.splitOn s!"larger than {most} bytes").length == 2)
        s!"{ran.status} {ran.stdout.utf8ByteSize} {ran.stderr.take 300}"
  else
    -- `levels` calls itself at pc 2. For a VM that the user names, `firth` cannot
    -- say how much a word on a stack could have; the VM of a program says it itself.
    let allowed := s!"{cause}; it may have 292 MiB, the limit that was set with `ulimit -v`; a higher one, or none, gives it more\n"
    for (name, args, stdout, stderr) in [
        ("on a stack", ["run", endless, "--entry", "levels", "--stack", "[0]"], "",
          s!"{endless}: `levels` reached its memory limit at levels@2: {cause}\n"),
        ("in a program", ["run", endless], "before\n", s!"firth: memory-limit at levels@2: {allowed}"),
        ("in a built program", ["run", built.toString], "before\n", s!"firth: memory-limit at levels@2: {allowed}")] do
      let _ ← expectRun counter s!"an endless recursion {name}" (args ++ ["--vm", small.toString]) 70
        (stdout := some stdout) (stderr := some stderr)
    -- `small` sets 292 MiB, which `firth` does not see, so it does not say that 2000 is the limit.
    let _ ← expectRun counter "an endless recursion on a stack with --memory and a VM that sets less" ["run", endless,
      "--entry", "levels", "--stack", "[0]", "--memory", "2000", "--vm", small.toString] 70 (stdout := some "")
      (stderr := some s!"{endless}: `levels` reached its memory limit at levels@2: {cause}; `--memory` lets it have at most 2000 MiB, and the VM that was named, or a `ulimit`, may set less\n")
    -- `firth` holds an answer in what it has left of its own limits, most of which the
    -- stacks of its threads take: 32 texts of 2 MiB are refused, and 31, which are just
    -- under 64 MiB.
    -- An answer of many small values takes the most memory for its size. What fits is
    -- given by its size and its start.
    let two := "[[\"abcdefghabcdefgh\",\"abcdefghabcdefgh\"]]\n"
    for (limit, entry, stack, fits) in [("-v 6000000", "held", "[18, 32]", none), ("-v 6000000", "held", "[18, 31]", none),
        ("-v 5200000", "held", "[18, 20]", none), ("-d 5200000", "held", "[18, 31]", none),
        ("-v 6000000", "held", "[1, 2]", some (two.utf8ByteSize, two)),
        ("-v 5600000", "held", "[20, 1]", none), ("-v 5800000", "zeros", "[6600000]", none), ("-v 6000000", "nested", "[8000000]", none),
        ("-v 6000000", "zeros", "[4100000]", some (8200004, "[[0,0,")),
        -- Printing these two once took the allocator past the limit (`writeJson`).
        ("-v 5600000", "deletes", "[7100000]", some (42600005, "[\"\\u007f\\u007f")),
        ("-v 9000000", "not-utf8", "[8400000]", some (16800018, "[{\"bytes\":[255,0,0,")),
        ("-v 6000000", "nested", "[2000000]", some (8000004, "[[[0],[0],")),
        ("-v 6000000", "deep", "[1000000]", some (8000011, "[{\"k\":[{\"k\":[")), ("-v 6000000", "deep", "[2500000]", none)] do
      let file := if entry == "held" then "copies" else if entry == "deep" then "deep-value" else "zeros"
      let ran ← IO.Process.output
        { cmd := "/bin/sh"
          cwd := some root
          args := #["-c", s!"ulimit {limit}; exec .lake/build/bin/firth run src/agent/cli-fixtures/{file}.firth --entry {entry} --stack '{stack}'"] }
      expectThat counter s!"an answer of `{entry}` on {stack} with `ulimit {limit}`" (if let some (size, start) := fits then
          ran.exitCode == 0 && ran.stdout.utf8ByteSize == size && ran.stdout.startsWith start
        else ran.exitCode == 69 && ran.stdout.isEmpty && (ran.stderr.splitOn "larger than").length == 2)
        s!"{ran.exitCode} {ran.stdout.take 100} {ran.stderr.take 500}"
    let ran ← IO.Process.output
      { cmd := "/bin/sh"
        cwd := some root
        args := #["-c", "ulimit -v 5600000; exec .lake/build/bin/firth run src/agent/cli-fixtures/zeros.firth --entry deletes-then-trap --stack '[7100000]'"] }
    let start := "src/agent/cli-fixtures/zeros.firth: `deletes-then-trap` trapped with primitive-fault"
    expectThat counter "the stack at a trap, 42.6 MB when printed, with `ulimit -v 5600000`"
      (ran.exitCode == 70 && ran.stdout.isEmpty && ran.stderr.startsWith start &&
        ran.stderr.endsWith "\\u007f\\u007f\", 1, 0]\n" && ran.stderr.utf8ByteSize > 42600005 && ran.stderr.utf8ByteSize < 42600300)
      s!"{ran.exitCode} {ran.stderr.utf8ByteSize} {ran.stderr.take 300}"
    -- A word on a stack gets the limit too: the VM's own, as the VM finds it.
    IO.FS.writeFile telling s!"#!/bin/sh\nulimit -v >{shq given.toString}\nexec {shq (← findVm none)} \"$@\"\n"
    IO.setAccessRights telling { user := { read := true, write := true, execution := true } }
    -- 7/8 and not all of what is free just before or after: 15/16 lies between, and
    -- other programs may take or give memory meanwhile, so it is tried three times.
    let mut kept := false
    let mut seen := ""
    for _ in [0, 1, 2] do
      unless kept do
        let before := (← Pipeline.availableMemory).getD 0
        let _ ← expectRun counter "a word on a stack whose VM tells its limit" ["run",
          "src/agent/cli-fixtures/executors.firth", "--entry", "deep", "--stack", "[1]", "--vm", telling.toString] 0
          (stdout := some "[1]\n")
        let free := max before ((← Pipeline.availableMemory).getD 0)
        let limit := (← IO.FS.readFile given).trimAscii.toString
        kept := (limit.toNat?.map fun limit => limit > 0 && limit * 1024 ≤ free * 15 / 16) == some true
        seen := s!"{limit} KiB of {free} bytes"
    expectThat counter "the VM of a word on a stack may take 7/8 of the free memory" kept seen
  -- The same recursion with `--memory`, which the VM is told and keeps to itself. Where it ends
  -- depends on when it looks.
  let stated := s!": {cause}; it may have 64 MiB, the limit that was set with `--memory`; a higher one, or none, gives it more\n"
  for (name, args, stdout, start) in [
      ("on a stack", ["run", endless, "--entry", "levels", "--stack", "[0]"], "",
        s!"{endless}: `levels` reached its memory limit at levels@"),
      ("in a program", ["run", endless], "before\n", "firth: memory-limit at levels@"),
      ("in a built program", ["run", built.toString], "before\n", "firth: memory-limit at levels@")] do
    let ran ← expectRun counter s!"an endless recursion {name} with --memory" (args ++ ["--memory", "64"]) 70
      (stdout := some stdout)
    expectThat counter s!"an endless recursion {name} names --memory"
      (ran.stderr.startsWith start && ran.stderr.endsWith stated) ran.stderr
  let ran ← expectRun counter "an endless recursion on a stack with --memory and --vm" ["run", endless, "--entry", "levels",
    "--stack", "[0]", "--memory", "64", "--vm", ← findVm none] 70 (stdout := some "")
  expectThat counter "an endless recursion on a stack with --memory and --vm says the most it can have"
    (ran.stderr.endsWith s!": {cause}; `--memory` lets it have at most 64 MiB, and the VM that was named, or a `ulimit`, may set less\n") ran.stderr
  -- With `--memory` the VM gets that number and no limit of address space.
  IO.FS.writeFile telling s!"#!/bin/sh\necho \"$(ulimit -v) $*\" >{shq given.toString}\nexec {shq (← findVm none)} \"$@\"\n"
  IO.setAccessRights telling { user := { read := true, write := true, execution := true } }
  let _ ← expectRun counter "a word on a stack whose VM tells what it is given" ["run",
    "src/agent/cli-fixtures/executors.firth", "--entry", "deep", "--stack", "[1]", "--memory", "32", "--vm", telling.toString] 0
    (stdout := some "[1]\n")
  let said := (← IO.FS.readFile given).trimAscii.toString
  expectThat counter "the VM of a word on a stack is told the --memory"
    (said.startsWith "unlimited vm-run " && said.endsWith " --memory 32") said
  for (given, wrong) in [("31", true), ("0", true), ("", true), ("many", true), ("1_000", true), ("-1", true), ("64.5", true),
      ("9007199254740993", true), ("32", false), ("9007199254740992", false)] do
    for args in [["examples/mvp/double.firth", "--entry", "main", "--stack", "[21]"], [built.toString, "--fuel", "0"]] do
      let ran ← expectRun counter s!"run --memory {given.quote} {args}" (["run"] ++ args ++ ["--memory", given])
        (if wrong then 64 else if args.length == 3 then 70 else 0)
      if wrong then
        expectThat counter s!"run --memory {given.quote} {args}: the reason"
          (ran.stderr.startsWith "firth: --memory: expected an integer from 32 to 9007199254740992, a number of MiB") ran.stderr
  -- Where the system does not say how much is free, as on macOS, the VM is asked. Where
  -- that does not know either, or is older than the question, the counts stay.
  let unknown : IO (Option Nat) := pure none
  -- Other programs may take or give memory between the readings, as above.
  -- On macOS the bound is all the memory there is, since only the VM is told what is free.
  let most : IO Nat := do
    if onMac then
      let said ← IO.Process.output { cmd := "sysctl", args := #["-n", "hw.memsize"] }
      return said.stdout.trimAscii.toString.toNat?.getD 0
    return (← Pipeline.freeMemory).getD 0
  let mut right := false
  let mut seen := ""
  for _ in [0, 1, 2] do
    unless right do
      let before ← most
      let found ← Pipeline.wordMemory (← findVm none) none unknown
      let free := max before (← most)
      seen := s!"{found.limit} {found.measured} {free}"
      right := match found.limit, found.measured with
        | some (bytes, told), some mib => mib == bytes / 1048576 && bytes ≤ free && bytes ≥ (if onMac then 32 * 1048576 else free / 2) && (told.splitOn "7/8 of the memory that was free").length == 2
        | _, _ => false
  expectThat counter "the memory of a word on a stack, as the VM says it" right seen
  -- The least that a VM can be given, 32 MiB, is what is said too where 7/8 of the free
  -- memory is less, or just not: of 36 MiB it is 31.5, and of 37 it is 32.375.
  for (free, mib, told) in [(16, 32, "it may have 32 MiB, the least that a run gets, since 7/8 of the memory that was free when it started is less; "), (36, 32, "it may have 32 MiB, the least that a run gets, since 7/8 of the memory that was free when it started is less; "),
      (37, 32, "it may have 32 MiB, 7/8 of the memory that was free"), (800, 700, "it may have 700 MiB, 7/8 of the memory that was free")] do
    let vm := dir / "free-vm.sh"
    IO.FS.writeFile vm s!"#!/bin/sh\necho {free * 1048576}\n"
    IO.setAccessRights vm { user := { read := true, write := true, execution := true } }
    let found ← Pipeline.wordMemory vm.toString none unknown
    expectThat counter s!"the memory of a word on a stack where {free} MiB are free"
      (found.measured == some mib && found.limit.any fun (bytes, text) => bytes / 1048576 == mib && text.startsWith told) s!"{found.limit} {found.measured}"
  for (name, body) in [("knows no such command", "exit 2"), ("does not know", "echo 8000000000; exit 69"), ("says no number", "echo much")] do
    let vm := dir / "free-vm.sh"
    IO.FS.writeFile vm s!"#!/bin/sh\n{body}\n"
    IO.setAccessRights vm { user := { read := true, write := true, execution := true } }
    let found ← Pipeline.wordMemory vm.toString none unknown
    expectThat counter s!"the memory of a word on a stack with a VM that {name}" (found.limit.isNone && found.measured.isNone)
  -- One that hangs, or that leaves a process with its output open, does not hold `firth`
  -- up, and what it started ends with the question. That process would last 120 s.
  for (name, body, deadline) in [("hangs", "echo 8000000000; wait", 5000), ("leaves a process", "echo 8000000000", 30000)] do
    let vm := dir / "free-vm.sh"
    let pid := dir / "free-vm.pid"
    try IO.FS.removeFile pid catch _ => pure ()
    IO.FS.writeFile vm s!"#!/bin/sh\nsleep 120 &\necho $! >{shq pid}\n{body}\n"
    IO.setAccessRights vm { user := { read := true, write := true, execution := true } }
    let started ← IO.monoMsNow
    let found ← Pipeline.vmFreeMemory vm.toString (timeoutMs := deadline)
    let took := (← IO.monoMsNow) - started
    let ended ← IO.Process.output { cmd := "/bin/sh", args := #["-c",
      "read p <\"$1\" || exit 1; for turn in $(seq 150); do case $(ps -o stat= -p \"$p\") in Z*|'') exit 0 ;; esac; sleep 0.2; done; exit 1",
      "sh", pid.toString] }
    expectThat counter s!"the free memory, asked of a VM that {name}"
      (found == (if name == "hangs" then none else some 8000000000) && took < 60000 && ended.exitCode == 0)
      s!"{found} after {took} ms, its process ended: {ended.exitCode == 0}"
  -- How large an answer may be: 1/100 of what is free and 1/320 of what a `ulimit` leaves,
  -- and only where the system says neither, what the VM says.
  let vm := dir / "says-vm.sh"
  for (name, said, free, space, data, bytes) in [("what is free", 8000000000, some 5000, none, none, 50),
      ("`ulimit -v`", 8000000000, some 5000, some 3200, some 6400, 10), ("`ulimit -d`", 8000000000, some 5000, some 6400, some 3200, 10),
      ("a high `ulimit`", 8000000000, some 5000, some 32000, none, 50),
      ("a VM", 8000000000, none, none, none, 80000000), ("a VM, 64 MiB being safe", 6000000000, none, none, none, 67108864),
      ("a VM, 64 MiB not being safe", 3000000000, none, none, none, 40000000)] do
    IO.FS.writeFile vm s!"#!/bin/sh\n[ \"$*\" = free-memory ] && echo {said}\n"
    IO.setAccessRights vm { user := { read := true, write := true, execution := true } }
    let found ← Pipeline.answerLimit vm.toString (pure free) (pure (space, data))
    expectThat counter s!"the limit of an answer from {name}" (found == bytes) s!"{found}"
  let found ← Pipeline.answerLimit "/nonexistent/vm" (pure none) (pure (none, none))
  expectThat counter "the limit of an answer where nobody says" (found == Pipeline.vmOutputLimit) s!"{found}"
  let found ← Pipeline.wordMemory "/nonexistent/vm" (some 40) unknown
  expectThat counter "the memory of a word on a stack with --memory asks nobody"
    (found.limit.map (·.1) == some 41943040 && found.measured == some 40)
  -- What `--memory` gives replaces the 7/8, up and down, and a lower `ulimit` holds.
  for (space, given, bytes, told) in [(none, 900, 900, "`--memory`"), (none, 100, 100, "`--memory`"), (some 899, 900, 899, "`ulimit -v`")] do
    let memory := Pipeline.runMemory (some 800) space none (given := some given)
    expectThat counter s!"the memory of a run with --memory {given} and a limit of {space.getD 0}"
      (memory.map (·.1) == some bytes && memory.all fun (_, text) => (text.splitOn told).length == 2)
  for (free, space, data, bytes, told) in [(some 800, none, none, some 700, "7/8 of the memory that was free"),
      (some 800, some 701, some 702, some 700, "7/8 of the memory that was free"), (some 800, some 699, none, some 699, "`ulimit -v`"),
      (some 800, some 699, some 698, some 698, "`ulimit -d`"), (none, some 5, some 6, some 5, "`ulimit -v`"), (none, none, none, none, "")] do
    let memory := Pipeline.runMemory free space data
    expectThat counter s!"the memory of a run with {free.getD 0} bytes free and limits of {space.getD 0} and {data.getD 0}"
      (memory.map (·.1) == bytes && memory.all fun (_, text) => (text.splitOn told).length > 1)
  expectThat counter "the message of the memory limit gives the limit, unless the user names the VM"
    (let limit := Pipeline.runMemory (some 1073741824) (some 314572800) none
     let cause := "a recursion that never ends is a usual cause, or a value that only grows"
     Pipeline.memoryLimitText false limit == cause ++ "; it may have 300 MiB, the limit that was set with `ulimit -v`; a higher one, or none, gives it more" &&
     Pipeline.memoryLimitText true limit == cause && Pipeline.memoryLimitText false none == cause)
  -- The same two trees as in the tests of `src/runtime/vm/src/memory_limit.rs`, which say
  -- how the numbers come about.
  for (tree, free) in [("nested", some 161000000), ("container", some 150000000), ("none", none)] do
    let found ← Pipeline.freeMemory ((← checkoutRoot) / "src/runtime/vm/fixtures/memory" / tree)
    expectThat counter s!"available memory: the least that the machine and its groups leave, {tree}" (found == free) s!"{found}"
  let limits := "Limit                     Soft Limit           Hard Limit           Units     \n" ++
    "Max data size             unlimited            unlimited            bytes     \n" ++
    "Max address space         1536000000           unlimited            bytes     \n"
  expectThat counter "the limits of a process are read as the kernel writes them"
    (Pipeline.ownLimit "Max address space" limits == some 1536000000 && Pipeline.ownLimit "Max data size" limits == none)
  expectThat counter "what a process has already is read as the kernel writes it"
    (Pipeline.statusBytes "VmSize" "Name:\tfirth\nVmPeak:\t     900 kB\nVmSize:\t     800 kB\n" == 819200 &&
     Pipeline.statusBytes "VmData" "Name:\tfirth\n" == 0)
  let ran ← (Pipeline.runVm (← findVm none) request "unit").toBaseIO
  expectThat counter "the VM reads a request of 2.2 MB when it has the memory" (ran matches .ok _)
  expectThat counter "available memory: the line of /proc/meminfo, in KiB"
    (Pipeline.meminfoAvailable "MemTotal:  9 kB\nMemAvailable:    2048 kB\n" == some 2097152 &&
     Pipeline.meminfoAvailable "MemTotal:  9 kB\n" == none)
  -- The same texts as in the tests of `src/runtime/vm/src/memory_limit.rs`.
  let first (max used stat : String) := Pipeline.groupAvailable max used stat Pipeline.groupV1.cached
  let second (max used stat : String) := Pipeline.groupAvailable max used stat Pipeline.groupV2.cached
  expectThat counter "available memory: what a control group has left, its cached files counted as free"
    (second "1000\n" "700\n" "anon 600\nfile 160\nshmem 30\ninactive_file 100\nactive_file 50\nslab_reclaimable 7\nslab 9\n" == some 457 &&
     second "2147483648" "2126512128" "active_file 1610612736\ninactive_file 0\n" == some 1631584256 &&
     first "1000\n" "700\n" "inactive_file 1\nactive_file 2\ntotal_inactive_file 100\ntotal_active_file 200\ntotal_shmem 30\n" == some 600 &&
     second "max\n" "900\n" "" == none && second "1000\n" "1200\n" "" == some 0)
  expectThat counter "available memory: the control groups of a process, in both versions"
    (Pipeline.groupPaths "0::/user.slice/a:b\n" == ("", "/user.slice/a:b") &&
     Pipeline.groupPaths "5:cpu,cpuacct:/x\n4:memory:/box/run\n1:name=systemd:/y\n0::/\n" == ("/box/run", "/") &&
     Pipeline.groupPaths "3:hugetlb,memory:/z\n" == ("/z", ""))

/-- A value of the type `Nest` of `cli-fixtures/deep-value.firth`, `levels` deep, as an
answer has it. -/
private def nestValue (levels : Nat) : String :=
  String.join (List.replicate levels "{\"k\":[") ++ "{\"k\":[]}" ++ String.join (List.replicate levels "]}")

/-- A value as `firth` prints it, as one text. -/
private def printed (json : Json) : String :=
  let (last, text) := (writeJson (m := StateM String) (fun piece => modify (· ++ piece)) "" json).run ""
  text ++ last

/-- What `main` does with the arguments `answer <shape> <how>`: makes an answer as text, and
reads, checks and prints it as `firth run` does. `deep` is a value 1,000,000 levels deep. It
is run with `LEAN_STACK_SIZE_KB=8192`, which gives a thread of Lean 8 MiB of stack and not
1 GiB: 8 bytes for a level, less than any call takes. `wide` is 2,000,000 sequences of one
integer, and `many` a value with thirty sequences inside each other at each level and an
empty one beside each, which takes the most memory for its size that was found. `duplicates`, `parser` and `form` put back one of the three parts that `firth` had
before, which go into a value by recursion and make more copies, and `before` all of them. -/
private def readAnswer (shape how : String) : IO UInt32 := do
  let (literal, value) := if shape == "deep" then ("\"node\",\"name\":\"Nest\"", nestValue 1000000)
    else if shape == "many" then ("\"node\",\"name\":\"Many\"", let levels := 52000
      String.join (List.replicate levels ("{\"k\":" ++ "".pushn '[' 30)) ++ "{\"k\":[]}" ++
        String.join (List.replicate levels ("]" ++ String.join (List.replicate 29 ",[]]") ++ "}")))
    else ("\"seq\",\"element\":\"Seq(Int)\"", "[" ++ ",".intercalate (List.replicate 2000000 "[0]") ++ "]")
  let answer := "{\"request_id\":\"test\",\"stack\":[{\"kind\":\"literal\",\"literal\":{\"type\":" ++ literal ++
    ",\"value\":" ++ value ++ "}}]}"
  let decls : Interpreter.Decls := [{ name := "Nest", cases := [{ name := "pack", fields := [("k", .seq (.named "Nest"))] }] },
    { name := "Many", cases := [{ name := "pack", fields := [("k", Nat.repeat .seq 30 (.named "Many"))] }] }]
  let put (part : String) : Bool := how == part || how == "before"
  let read : IO UInt32 := do
    if put "duplicates" then
      if let .error _ := Firth.Agent.rejectDuplicateMembers answer then return 2
    let observation ← if put "parser" then IO.ofExcept (Json.parse answer) else Pipeline.parseResponse "vm-run" "test" answer.toUTF8
    let stack := (member observation "stack").getD .null
    if put "form" then
      let some [value] := asArray? stack | return 2
      let some literal := member value "literal" | return 2
      let value ← IO.ofExcept (Firth.Agent.decodeLiteral decls "" literal)
      if Firth.Agent.literalJson decls value != literal then return 2
    else IO.ofExcept (Compare.validatePortableStack stack "firth-vm" (decls := decls))
    -- Each piece is compared and dropped, as `firth run` writes it and drops it.
    let expected := "[" ++ value ++ "]"
    let seen ← IO.mkRef 0
    let same ← IO.mkRef true
    let check (piece : String) : IO Unit := do
      let start ← seen.get
      let stop := start + piece.utf8ByteSize
      if String.Pos.Raw.extract expected ⟨start⟩ ⟨stop⟩ != piece then same.set false
      seen.set stop
    check (← writeStack check "" stack)
    return if (← same.get) && (← seen.get) == expected.utf8ByteSize then 0 else 1
  IO.ofExcept (← IO.wait (← IO.asTask read .dedicated))

/-- How `firth` reads an answer of the VM: a value of any depth, in memory in proportion to
the answer, and only in its one form. -/
private def answers (counter : IO.Ref Nat) : IO Unit := do
  let self := (← IO.appPath).toString
  -- 5,000,000 levels, where `firth` once overflowed its own stack at 2,500,000.
  let ran ← firth ["run", "src/agent/cli-fixtures/deep-value.firth", "--entry", "deep", "--stack", "[5000000]"]
  expectThat counter "a program prints a value 5000000 levels deep"
    (ran.status == 0 && ran.stdout == "[" ++ nestValue 5000000 ++ "]\n") s!"{ran.status} {ran.stdout.utf8ByteSize} {ran.stderr.take 300}"
  for (how, name) in [("now", "a value 1000000 levels deep is read, checked and printed on 8 MiB of stack"),
      ("parser", "planted: Lean's parser overflows it"), ("duplicates", "planted: the scan for members named twice overflows it"),
      ("form", "planted: reading the value and writing it again overflows it")] do
    let ran ← IO.Process.output { cmd := self, args := #["answer", "deep", how], env := #[("LEAN_STACK_SIZE_KB", some "8192")] }
    -- An overflow ends the process by a signal, which is no status of `readAnswer`.
    expectThat counter name (if how == "now" then ran.exitCode == 0 else ran.exitCode > 2) s!"{ran.exitCode} {ran.stderr.take 300}"
  -- 8 MB each, which may take about 48 bytes for each byte, beside 80 MB for the process:
  -- 440 MiB. That is less than half of the 100 that `memoryPerRunAnswerByte` allows, and
  -- less than the reader before this one took.
  for (shape, name) in [("wide", "2000000 small sequences"), ("many", "sequences 1560000 deep in a record")] do
    let ended := (← runWithinMemory self #["answer", shape, "now"] 440)
    expectThat counter s!"an answer of {name} is read within about 48 bytes for each of its bytes" (ended.1 == some 0) s!"{ended}"
    let ended := (← runWithinMemory self #["answer", shape, "before"] 440)
    expectThat counter s!"planted: the reader before takes more for {name}" (ended.1.isNone) s!"{ended}"
  -- The reader takes what Lean's parser takes, but no number with two spellings.
  let shown (text : String) : String := match Firth.Agent.parseAnswer text.toUTF8 with
    | .ok json => printed json
    | .error .duplicate => "duplicate"
    | .error .malformed => "malformed"
  for (text, expected) in [("0", "0"), ("-12", "-12"), (" [ ] ", "[]"), ("{}", "{}"), ("[ [ ] , { } ]", "[[],{}]"),
      ("{ \"b\" : [ 1 , 256 , true ] , \"a\" : null }", "{\"a\":null,\"b\":[1,256,true]}"),
      ("\"a\\u00e9\\n\"", "\"aé\\n\""), ("[false,-9223372036854775809]", "[false,-9223372036854775809]"),
      ("{\"a\":1,\"a\":1}", "duplicate"), ("{\"a\":{\"b\":1,\"\\u0062\":2}}", "duplicate"),
      ("{\"a\":{\"b\":1},\"b\":2}", "{\"a\":{\"b\":1},\"b\":2}"),
      ("[[1,2],[3],[],{}]", "[[1,2],[3],[],{}]"), ("[[[]],[[4],5]]", "[[[]],[[4],5]]"),
      ("{\"a\":[{\"b\":[1],\"c\":[]},{}],\"d\\\"\":\"\\\\\"}", "{\"a\":[{\"b\":[1],\"c\":[]},{}],\"d\\\"\":\"\\\\\"}"),
      ("", "malformed"), ("[", "malformed"), ("[1", "malformed"), ("[1,]", "malformed"), ("[,1]", "malformed"),
      ("[1 2]", "malformed"), ("[1}", "malformed"), ("{\"a\"}", "malformed"), ("{\"a\":}", "malformed"),
      ("{\"a\":1,}", "malformed"), ("{\"a\":1]", "malformed"), ("{1:2}", "malformed"), ("1 2", "malformed"), ("[]]", "malformed"),
      ("01", "malformed"), ("-", "malformed"), ("-0", "0"), ("1.0", "malformed"), ("1e0", "malformed"), ("tru", "malformed"),
      ("nulls", "malformed"), ("\"a", "malformed"), ("\"\\ud800\"", "malformed"), ("\"\\q\"", "malformed")] do
    expectThat counter s!"an answer is read: {text}" (shown text == expected) (shown text)
  -- A text longer than a piece (64 KiB), with an escape, a pair of them or a character of
  -- several bytes at the end of one.
  let wrong := (List.range 16).filter fun more =>
    let start := "".pushn 'a' (65520 + more)
    let read := match Firth.Agent.parseAnswer (s!"[\"{start}é\\ud83d\\ude00\\u0001€\\n\\u007f{start}\"]").toUTF8 with
      | .ok (.arr #[.str text]) => text == s!"{start}é😀\x01€\n\x7f{start}"
      | _ => false
    !read || printed (.arr #[.str s!"{start}é😀\x01€\n\x7f{start}"]) != s!"[\"{start}é😀\\u0001€\\n\\u007f{start}\"]"
  expectThat counter "a text longer than a piece is read and printed whole" wrong.isEmpty s!"{wrong}"
  -- The form of a value, with the place of what is wrong. The last two are read,
  -- but are not as `firth-vm` writes them.
  let decls : Interpreter.Decls :=
    [{ name := "Chain", cases := [{ name := "stop", fields := [] }, { name := "next", fields := [("value", .named "Chain")] }] },
     { name := "Row", cases := [{ name := "pack", fields := [("cells", .seq .int), ("name", .text), ("more", .seq (.named "Chain"))] }] }]
  let row (cells name more : String) := s!"\{\"type\":\"node\",\"name\":\"Row\",\"value\":\{\"cells\":{cells},\"name\":{name},\"more\":{more}}}"
  let bad (what : String) := s!"v stack[0]: malformed result literal (v stack[0]{what})"
  let form := "v stack[0]: a result literal is not in its one portable form"
  -- A long path is cut in the middle: 30 levels, of which the first ten and the last ten are shown.
  let times (n : Nat) (text : String) := String.join (List.replicate n text)
  let deep := "{\"type\":\"node\",\"name\":\"Chain\",\"value\":" ++ times 30 "{\"next\":{\"value\":" ++ "7" ++ times 30 "}}" ++ "}"
  let found := match (Json.parse ("[{\"kind\":" ++ times 300 "[" ++ times 300 "]" ++ "}]")).bind
      (Compare.validatePortableStack · "v" (decls := decls)) with
    | .ok () => "ok"
    | .error error => error
  expectThat counter "the form of an answer: a kind that is a long value is cut"
    (found == "v stack[0]: unsupported result value kind " ++ times 240 "[" ++ "...") found
  let found := match (Json.parse ("[{\"kind\":\"literal\",\"literal\":" ++ deep ++ "}]")).bind
      (Compare.validatePortableStack · "v" (decls := decls)) with
    | .ok () => "ok"
    | .error error => error
  expectThat counter "the form of an answer: a long path is cut" (found == bad (".value" ++ times 10 ".next.value" ++ " ... " ++
    ".value" ++ times 9 ".next.value" ++ ": expected an object with one case of Chain: stop, next")) found
  for (literal, expected) in [
      ("{\"type\":\"unit\"}", "ok"), (row "[1,-2]" "\"é\"" "[{\"stop\":{}},{\"next\":{\"value\":{\"stop\":{}}}}]", "ok"),
      (row "[]" "{\"bytes\":[255]}" "[]", "ok"), ("{\"type\":\"seq\",\"element\":\"Seq(Int)\",\"value\":[[1],[]]}", "ok"),
      ("{\"type\":\"seq\",\"element\":\"Unit\",\"value\":[null]}", "ok"),
      (row "[1,true]" "\"a\"" "[]", bad ".value.cells[]: expected an integer"),
      (row "1" "\"a\"" "[]", bad ".value.cells: expected an array of Int"),
      (row "[]" "1" "[]", bad ".value.name: expected a string or an object with exactly the member bytes"),
      (row "[]" "{\"bytes\":[256]}" "[]", bad ".value.name: a text byte must be from 0 to 255"),
      (row "[]" "\"a\"" "[{\"next\":{\"value\":{\"none\":{}}}}]", bad ".value.more[].next.value: Chain has no case none; its cases are stop, next"),
      (row "[]" "\"a\"" "[{\"next\":{}}]", bad ".value.more[].next: missing field value"),
      (row "[]" "\"a\"" "[{\"stop\":{\"x\":1}}]", bad ".value.more[].stop: Chain has no field x here"),
      (row "[]" "\"a\"" "[{\"stop\":{},\"next\":{}}]", bad ".value.more[]: expected an object with one case of Chain: stop, next"),
      ("{\"type\":\"node\",\"name\":\"None\",\"value\":{}}", bad ".value: unknown type None"),
      ("{\"type\":\"node\",\"name\":\"Chain\",\"value\":{\"stop\":{}},\"x\":1}", bad ": unknown field"),
      ("{\"type\":\"node\",\"name\":\"Chain\"}", bad ": missing value"), ("{\"type\":\"unit\",\"value\":null}", bad ": unit has value"),
      ("{\"type\":\"seq\",\"element\":\"Text\",\"value\":[],\"x\":1}", bad ": unknown field"),
      ("{\"type\":\"seq\",\"element\":\"None\",\"value\":[]}", bad ".element: not the spelling of a type"),
      ("{\"type\":\"seq\",\"element\":\"Int\",\"value\":[1]}", bad ": a sequence of Int is written seq-int"),
      ("{\"type\":\"seq\",\"element\":\"Unit\",\"value\":[1]}", bad ".value[]: expected null, the one value of Unit"),
      ("{\"type\":\"seq\",\"element\":\"Text\",\"value\":[{\"bytes\":[104]}]}", form),
      (row "[9223372036854775808]" "\"a\"" "[]", "v stack[0]: a result literal holds an integer outside the signed 64-bit range")] do
    let found := match (Json.parse ("[{\"kind\":\"literal\",\"literal\":" ++ literal ++ "}]")).bind
        (Compare.validatePortableStack · "v" (decls := decls)) with
      | .ok () => "ok"
      | .error error => error
    expectThat counter s!"the form of an answer: {literal}" (found == expected) found
    -- What reads a value into the form of the reference says the same, but where more
    -- than one thing is wrong.
    let before : String := match Json.parse literal |>.bind (fun json => (·, json) <$> Firth.Agent.decodeLiteral decls "v stack[0]" json) with
      | .error error => s!"v stack[0]: malformed result literal ({error})"
      | .ok (value, json) => if Firth.Agent.literalJson decls value != json then form
          else if !value.inRange then "v stack[0]: a result literal holds an integer outside the signed 64-bit range" else "ok"
    expectThat counter s!"the form of an answer, as `decodeLiteral` and `literalJson` have it: {literal}" (before == expected) before

def main (args : List String) : IO UInt32 := do
  if let ["answer", shape, how] := args then return ← readAnswer shape how
  if let ["reference-run", kind] := args then return ← referenceRun (kind == "quotation")
  let counter ← failures
  longRuns counter
  dataValues counter
  answers counter
  valueBounds counter
  kernelExamples counter
  diagnosticTexts counter
  privates counter
  generics counter
  runs counter
  tests counter
  executors counter
  largerWorlds counter
  stateShown counter
  vmProcesses counter
  closedStreams counter
  commands counter
  programs counter
  builds counter
  standardLibrary counter
  installed counter
  classification counter
  followups counter
  caseFormat counter
  excerpts counter
  let failed ← counter.get
  IO.println (if failed == 0 then "firthCliTest: all checks passed" else s!"firthCliTest: {failed} checks failed")
  return if failed == 0 then 0 else 1
