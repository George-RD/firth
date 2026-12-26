import agent.Firth.Agent.Sources
import agent.Firth.Cli.Main
import compiler.Firth.Compile
import compiler.Firth.KernelTyping

/-!
Every program of the repository through the kernel type checker
(`dec.kernel-checked-elaboration`).

Each file is loaded and elaborated as `firth check` does, the answer is
decoded with the compiler's own decoder, and `KernelTyping.check` types the
words the compiler would lower. A file the elaborator refuses is a failure,
not a pass, and one with no kernel word has to be in `withoutWords`. Files that
`src/exports/manifest.json` exports are elaborated with the instances it asks
for, so the words that proofs are about are among them.

What can fail (AGENTS.md rule 9): elaborators with a planted fault, whose
wrong programs the elaborator's own checker accepts; and wrong kernel programs
and declared types made from the corpus, some of them with results
worked out by hand. The checker is also compared with the elaborator's
(`StackEffect.check`) on small bodies over every kind of atom but a call to a
word and a pushed value, and two planted elaborators show that the comparison
finds a fault in an atom's rule. Words that join quotations whose usages are not
known yet are decided by hand, and both checkers have to say the same. The cases of the checker alone are in
`src/interpreter/FirthKernelCheckTest.lean`.
-/

namespace Firth.KernelCorpusTest

open Lean (Json)
open Firth.Interpreter
open Firth.Compiler
open Firth.Compiler.KernelTyping (Word)
open Firth.Agent

private def fail (message : String) : IO α := throw <| IO.userError message

/-! ## Elaboration -/

private def requestFor (program : Sources.Program) (instances : List String) : Json :=
  Json.mkObj ([("request_id", .str "corpus"), ("source_path", .str program.main.path),
    ("source_text", .str program.main.text),
    ("files", .arr (program.files.map fun file =>
      Json.mkObj [("source_path", .str file.path), ("source_text", .str file.text)]).toArray),
    ("instances", .arr (instances.map Json.str).toArray),
    ("language_version", .str Elaborate.languageVersion), ("gamma_version", .str Elaborate.gammaVersion)] ++
    Sources.libraryMember program.library)

/-- The compile request for an elaborator's answer, as the compiler decodes it
and with no source; none if the program has no word to compile. -/
private def compileRequestOf (answer : String) : Except String (Option Compile.Request) := do
  let json ← Json.parse answer
  match json.getObjVal? "status" with
  | .ok (.str "success") => pure ()
  | _ => throw s!"the elaborator refuses it: {answer.take 2000}"
  let words ← json.getObjVal? "checked_words"
  let some first := (← words.getArr?)[0]? | return none
  some <$> Compile.decodeRequest (Json.mkObj ([("request_id", .str "corpus"),
    ("entry", ← first.getObjVal? "name"), ("checked_words", words),
    ("erased_word_types", ← json.getObjVal? "erased_word_types"),
    ("gamma_version", .str Compile.gammaVersion), ("target_version", .str Compile.targetVersion)] ++
    match json.getObjVal? "types" with
      | .ok types => [("types", types)]
      | .error _ => []))

/-- The words of an elaborator's answer, with the types the program declares. -/
private def wordsOf (answer : String) : Except String (Decls × List Word) := do
  let some request ← compileRequestOf answer | return ([], [])
  return (request.decls, request.words.map (·.kernelWord))

/-- The generic words of an answer, each after its file, with whether it has an
instance. -/
private def genericWords (answer : String) : Except String (List (String × Bool)) := do
  let .ok generic := (← Json.parse answer).getObjVal? "generic_words" | return []
  (← generic.getArr?).toList.mapM fun word => do
    return (s!"{← (← word.getObjVal? "source_path").getStr?}: {← (← word.getObjVal? "word").getStr?}",
      !(← (← word.getObjVal? "instances").getArr?).isEmpty)

/-- The generic words with no instance in any answer. -/
private def uninstantiated (generic : List (String × Bool)) : List String :=
  (generic.map (·.1)).eraseDups.filter fun word => !generic.contains (word, true)

private def answer (program : Sources.Program) (instances : List String := []) : Except String String :=
  Elaborate.runRequest (requestFor program instances).compress

private def elaborated (program : Sources.Program) : Except String (Decls × List Word) :=
  answer program >>= wordsOf

private def source (text : String) : Sources.Program := { main := { path := "planted.firth", text }, files := [] }

/-! ## The corpus -/

/-- Files whose words are all generic and have no instance of their own, and
files that only declare types: nothing in them has a kernel program. -/
private def withoutWords : List String :=
  ["examples/programs/options.firth", "examples/tools/json/value.firth", "stdlib/option.firth", "stdlib/result.firth"]

/-- Generic words that nothing in the corpus uses at a type. Only an instance has
a kernel program, so the check says nothing of these: each needs a use, or a
place here. -/
private def withoutInstances : List String := []

/-- Files that must be among those found, so that a search that misses them fails. -/
private def required : List String :=
  ["calc", "count", "csv", "inventory", "json"].map (fun tool => s!"examples/tools/{tool}/{tool}.firth") ++
  ["bytes", "checked", "core", "decimal", "map", "option", "result", "sequence", "text"].map (s!"stdlib/{·}.firth") ++
  ["examples/inventory/allocator.firth", "examples/inventory/policy-change/partial.firth",
   "examples/programs/factorial.firth", "examples/io/wc.firth", "examples/s5/protocol-handler.firth",
   "src/prooftests/pairs.firth"]

/-- Every `.firth` file of the examples, but those that show refusals, the
library and the proof tests. -/
private def corpusFiles : IO (List String) := do
  let mut files : List String := []
  for root in ["examples", "stdlib", "src/prooftests"] do
    for path in ← System.FilePath.walkDir root (fun path => pure (path.toString != "examples/programs/refused")) do
      if path.extension == some "firth" && !(← path.isDir) then files := path.toString :: files
  return files.mergeSort (· ≤ ·)

/-- The instances `src/exports/manifest.json` asks of each source. -/
private def exportedInstances : IO (List (String × List String)) := do
  let text ← IO.FS.readFile "src/exports/manifest.json"
  IO.ofExcept do
    (← (← Json.parse text).getArr?).toList.mapM fun entry => do
      let asked := (entry.getObjVal? "instances").toOption.getD (.arr #[])
      return (← (← entry.getObjVal? "source").getStr?, ← (← asked.getArr?).toList.mapM (·.getStr?))

/-- A program of the corpus after the check: its entries and its types. -/
private structure Checked where
  file : String
  decls : Decls
  entries : Entries

private def checkCorpus : IO (List Checked) := do
  let files ← corpusFiles
  for file in required do
    unless files.contains file do fail s!"{file} was not found"
  let asked ← exportedInstances
  let mut checked : List Checked := []
  let mut empty : List String := []
  let mut failures : List String := []
  let mut generic : List (String × Bool) := []
  for file in files do
    let program ← Sources.load "." file
    let answer := answer program ((asked.lookup file).getD [])
    generic := (← IO.ofExcept (answer >>= genericWords)) ++ generic
    match answer >>= wordsOf with
    | .error message => failures := s!"{file}: {message}" :: failures
    | .ok (_, []) => empty := file :: empty
    | .ok (decls, words) =>
        match KernelTyping.check decls words with
        | .error error => failures := s!"{file}: {error.message}" :: failures
        | .ok entries =>
            if entries.map (·.1) != words.map (·.1) then failures := s!"{file}: checked other words" :: failures
            checked := { file, decls, entries } :: checked
  unless failures.isEmpty do fail (String.intercalate "\n" failures.reverse)
  if empty.reverse != withoutWords then
    fail s!"files with no kernel word: {empty.reverse}, expected {withoutWords}"
  let words := (checked.flatMap fun program => program.entries.map (·.1)).eraseDups
  IO.println s!"{files.length} files, {checked.length} with kernel words: every one of their words is typed ({words.length} names)"
  let unused := (uninstantiated generic).mergeSort (· ≤ ·)
  if unused != withoutInstances then
    fail s!"generic words that nothing uses at a type, and so not checked: {unused}, expected {withoutInstances}"
  IO.println s!"  {(generic.map (·.1)).eraseDups.length} generic words, {unused.length} of them with no instance"
  return checked.reverse

/-- Planted: a generic word that nothing uses is found, beside one that is used. -/
private def checkUninstantiated : IO Unit := do
  let text := ": used (forall ρ T; ρ a:T -- ρ) drop ; : unused (forall ρ T; ρ a:T -- ρ) drop ; : w (forall ρ; ρ a:Int -- ρ) used ;"
  let found ← IO.ofExcept (answer (source text) >>= genericWords)
  unless uninstantiated found == ["planted.firth: unused"] do
    fail s!"generic words with no instance: {uninstantiated found}, expected `unused`"

/-! ## Planted: elaborators with a fault

Each is the real elaborator with one entry wrong in the tables that its checker
and its erasure read. It accepts a wrong program, and the kernel's check has
to refuse it. -/

private def honest : Firth.Elaborator.PipelineConfig :=
  { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping, sourcePath := "planted.firth" }

private def answerWith (config : Firth.Elaborator.PipelineConfig) (text : String) : Except String String := do
  let main : Firth.Elaborator.Source := { path := "planted.firth", text }
  match elaborateSources { payloadId := "planted", requestId := "planted", source := .path main.path } main [] config with
  | .ok programs => Elaborate.successJson { requestId := "planted", sourcePath := main.path, sourceText := text } programs
  | .error reports => throw (" ".intercalate (reports.map encode))

private def elaboratedWith (config : Firth.Elaborator.PipelineConfig) (text : String) :
    Except String (Decls × List Word) :=
  answerWith config text >>= wordsOf

private def withPrimitive (name : String) (change : Firth.Elaborator.StackEffect.Scheme → Firth.Elaborator.StackEffect.Scheme) :
    Firth.Elaborator.PipelineConfig :=
  { honest with
    typingEnv.primitive := fun asked => (Elaborate.gammaTyping.primitive asked).map fun scheme =>
      if asked == name then change scheme else scheme }

private def int : Firth.Elaborator.StackEffect.AType := .con "Int" [] .many
private def bool : Firth.Elaborator.StackEffect.AType := .con "Bool" [] .many

/-- The fault, the elaborator that has it, a wrong program it accepts, and the
whole message of the kernel's check. -/
private def faults : List (String × Firth.Elaborator.PipelineConfig × String × String) := [
  ("`+` gives a Bool",
    withPrimitive "+" fun scheme => { scheme with output := .snoc (.row (.rigid "ρ")) bool },
    ": w (forall ρ; ρ a:Int b:Int -- ρ c:Bool) prim + ;",
    "the kernel's rules do not give `w` its declared type `( ρ Int^many Int^many -- ρ Bool^many )`: at its end the stack is `ρ Int^many`, where `ρ Bool^many` is wanted"),
  ("`not` takes an Int",
    withPrimitive "not" fun scheme => { scheme with input := .snoc (.row (.rigid "ρ")) int },
    ": w (forall ρ; ρ a:Int -- ρ c:Bool) prim not ;",
    "the kernel's rules do not give `w` its declared type `( ρ Int^many -- ρ Bool^many )`: at `prim not` the stack is `ρ Int^many`, where `ρ Bool^many` is wanted"),
  -- The search has no choices for the whole word, and those it found take the
  -- report to the atom at fault and not to the first quotation.
  ("`not` takes an Int, in a quotation",
    withPrimitive "not" fun scheme => { scheme with input := .snoc (.row (.rigid "ρ")) int },
    ": w (forall ρ; ρ a:Int -- ρ c:Bool) [ prim not ] call ;",
    "the kernel's rules do not give `w` its declared type `( ρ Int^many -- ρ Bool^many )`: at `call` the stack is `ρ Int^many`, where `ρ Bool^many` is wanted"),
  ("a number is a Bool",
    { honest with typingEnv.literal := fun _ => some bool },
    ": w (forall ρ; ρ -- ρ c:Bool) 1 ;",
    "the kernel's rules do not give `w` its declared type `( ρ -- ρ Bool^many )`: at its end the stack is `ρ Int^many`, where `ρ Bool^many` is wanted"),
  ("`io.arg-count` gives a World that may be dropped",
    { withPrimitive "io.arg-count" (fun scheme =>
        { scheme with output := .snoc (.snoc (.row (.rigid "ρ")) (.con "World" [] .many)) int }) with
      erasureEnv.primitive := fun asked => (Elaborate.gammaErasure.primitive asked).map fun signature =>
        if asked == "io.arg-count" then { signature with output := [.many, .many] } else signature },
    ": w (forall ρ; ρ w:World^linear -- ρ) prim io.arg-count drop drop ;",
    "the kernel's rules do not give `w` its declared type `( ρ World^linear -- ρ )`: at `drop` the stack is `ρ World^linear`")]

private def checkFaults : IO Unit := do
  for (fault, elaborator, text, expected) in faults do
    if (elaborated (source text)) matches .ok _ then fail s!"{fault}: the elaborator without the fault accepts {text}"
    match elaboratedWith elaborator text with
    | .error message => fail s!"{fault}: the elaborator with the fault does not accept {text}: {message}"
    | .ok (decls, words) => match KernelTyping.check decls words with
      | .ok _ => fail s!"{fault}: the kernel's check accepts {text}"
      | .error error =>
          unless error.message == expected do fail s!"{fault}: reported as\n{error.message}\nexpected\n{expected}"
  -- A right program passes through an elaborator with a fault it does not meet.
  match elaboratedWith { honest with typingEnv.literal := fun _ => some bool } ": w (forall ρ; ρ a:Int b:Int -- ρ c:Int) prim + ;" with
  | .ok (decls, words) =>
      if (KernelTyping.check decls words) matches .error _ then fail "the honest twin of a planted fault is refused"
  | .error message => fail message

/-! ## The report

What `firth check` prints when only the kernel check refuses a word, or gives
up on it. The compiler's recheck has tables of its own, and refuses the faults
above first, so a second fault is planted here: a recheck that accepts
everything. -/

private def compiledWith (config : Firth.Elaborator.PipelineConfig) (text : String)
    (compileWords : List Lowering.CheckedWord → Decls → Except Lowering.CompileError (List Target.WordEntry)) :
    Except String (Json × Json) := do
  let answer ← answerWith config text
  let some request ← compileRequestOf answer | throw "nothing to compile"
  return (← Json.parse answer, ← Json.parse (← Compile.compileRequest request compileWords))

private def printed (text : String) (elaboration compiled : Json) : String :=
  Firth.Cli.refusalText { root := "/", rootShown := ".", main := { path := "planted.firth", text }, files := []
                          mainShown := "planted.firth", libraryShown := "stdlib" } elaboration (some compiled)

private def checkReports : IO Unit := do
  let acceptAll : Decls → List Lowering.CheckedWord → Except Lowering.CompileError Unit := fun _ _ => .ok ()
  let limited (limit : Nat) := fun words decls => Lowering.compileWordsWith acceptAll limit words decls
  let some (_, faulty, wrong, detail) := faults.head? | fail "no planted fault"
  -- With no quotation it would need no search.
  let right := ": w (forall ρ; ρ a:Int b:Int -- ρ c:Int) [ prim + ] call ;"
  let names := (List.range 24).map (s!"q{·}")
  let join := " ".intercalate
  let manyCopies := ": w (forall ρ; ρ x:Int -- ρ y:Int h:[ a:Int -- b:Int ]) " ++
    s!"{join (names.map fun _ => "[ 1 prim + ]")} locals \{ x {join names} } \{ " ++
    s!"{join ((names ++ names).map (s!"x {·} call"))} {join (List.replicate 47 "prim +")} q0 } ;"
  let refusal := "planted.firth: error: the compiler refused `w`: this is a defect of the Firth toolchain and not an error in the program, " ++
    s!"so please report it with the source: the checker accepts the word, but {detail}\n  word: w\n  code: firth.compile.kernel-check-refused\n\nplanted.firth: refused (1 error)"
  let gaveUp := "planted.firth: error: the compiler refused `w`: the kernel check gave up before it could tell whether the word is well typed: " ++
    "its types are so large that the search for them stopped after 5 steps. A word that does the same in smaller parts may pass\n" ++
    "  word: w\n  code: firth.compile.kernel-check-gave-up\n\nplanted.firth: refused (1 error)"
  let cases : List (String × Firth.Elaborator.PipelineConfig × String ×
      (List Lowering.CheckedWord → Decls → Except Lowering.CompileError (List Target.WordEntry)) × Option String) := [
    ("a wrong word", faulty, wrong, limited Search.workLimit, some refusal),
    ("a wrong word past the limit", faulty, wrong, limited 5, some gaveUp),
    ("a right word past the limit", honest, right, limited 5, some gaveUp),
    ("a right word", honest, right, limited Search.workLimit, none),
    -- One that needs copies, and is too deep to compile with any of its locals parked.
    -- Were one use of each local left as it is, their types would nest until the check
    -- gives up (`dec.quotation-copies`).
    ("a word with many copies", honest, manyCopies, limited Search.workLimit, none)]
  for (which, elaborator, text, compileWords, expected) in cases do
    let (elaboration, compiled) ← IO.ofExcept (compiledWith elaborator text compileWords)
    let status := (compiled.getObjVal? "status").toOption
    match expected with
    | none => if status != some (.str "success") then fail s!"{which}: {compiled.compress}"
    | some expected =>
        if status != some (.str "failure") then fail s!"{which} is compiled: {compiled.compress}"
        let found := printed text elaboration compiled
        unless found == expected do fail s!"{which}: reported as\n{found}\nexpected\n{expected}"
  -- With the recheck that the compiler has, the same word is refused before.
  let (_, compiled) ← IO.ofExcept (compiledWith faulty wrong fun words decls => Lowering.compileWords words decls)
  unless ((compiled.getObjVal? "compile_error").toOption.bind fun error => (error.getObjVal? "code").toOption) ==
      some (.str "firth.compile.typecheck-failed") do
    fail s!"the compiler's own recheck: {compiled.compress}"

/-! ## The types words are checked at

The mapping from a signature to the kernel's word type, against types written
here by hand: the one reading that the check and the elaborator would
otherwise share. -/

private abbrev ρ : StackType := .row "ρ"
private abbrev none_ : StackType := .row "·closed"
private abbrev I : ValueType := .base .int .many
private abbrev B : ValueType := .base .bool .many
private abbrev W : ValueType := .base .world .linear

private def signatures : List (String × StackType × StackType) := [
  (": w (forall ρ; ρ a:Int b:Bool -- ρ c:Bool d:Int) swap ;", .snoc (.snoc ρ I) B, .snoc (.snoc ρ B) I),
  -- No row, at the top and inside a quotation type.
  (": w (-- a:Int) 1 ;", none_, .snoc none_ I),
  (": w (f:[ a:Int -- b:Bool ] --) drop ;", .snoc none_ (.quotation (.snoc none_ I) (.snoc none_ B) .many), none_),
  -- A quotation taken that names no row runs on the word's, and one given has
  -- a row of its own (`dec.quotation-parameter-rows`).
  (": w (forall ρ; ρ f:[ a:Int -- b:Bool ] -- ρ) drop ;",
    .snoc ρ (.quotation (.snoc ρ I) (.snoc ρ B) .many), ρ),
  (": w (forall ρ; ρ -- ρ f:[ a:Int -- b:Int ]) [ 1 prim + ] ;",
    ρ, .snoc ρ (.quotation (.snoc (.row "ρ1") I) (.snoc (.row "ρ1") I) .many)),
  (": w (forall ρ; ρ w:World^linear -- ρ w:World^linear) ;", .snoc ρ W, .snoc ρ W),
  (": w (forall ρ; ρ a:Seq (Seq Text) -- ρ) drop ;", .snoc ρ (.base (.data (.seq (.seq .text))) .many), ρ),
  ("record Zone { from:Int to:Int } : w (forall ρ; ρ a:Zone b:Seq Zone -- ρ a:Zone) drop ;",
    .snoc (.snoc ρ (.base (.data (.named "Zone")) .many)) (.base (.data (.seq (.named "Zone"))) .many),
    .snoc ρ (.base (.data (.named "Zone")) .many)),
  -- A linear quotation. (A word that takes one is generic in its usage.)
  (": w (forall ρ; ρ g:[ ρ c:[ ρ -- ρ w:World^linear ]^linear -- ρ w:World^linear ] -- ρ) drop ;",
    .snoc ρ (.quotation (.snoc ρ (.quotation ρ (.snoc ρ W) .linear)) (.snoc ρ W) .many), ρ),
  -- Two rows.
  (": w (forall ρ ρ2; ρ f:[ ρ2 a:Int -- ρ2 ] -- ρ) drop ;",
    .snoc ρ (.quotation (.snoc (.row "ρ2") I) (.row "ρ2") .many), ρ)]

private def checkSignatures : IO Unit := do
  for (text, input, output) in signatures do
    let (_, words) ← match elaborated (source text) with
      | .ok answer => pure answer
      | .error message => fail s!"{text}: {message}"
    let some (_, scheme, body) := words.find? (·.1 == "w") | fail s!"{text}: has no word `w`"
    match KernelTyping.entryOf ("w", scheme, body) with
    | none => fail s!"{text}: has no kernel type"
    | some (_, entry) =>
        unless entry.type.input == input && entry.type.output == output do
          fail s!"{text}: read as {repr entry.type}"
  -- The row under a signature with none is one no source can write.
  if (elaborated (source s!": w (forall {KernelTyping.closedRow}; {KernelTyping.closedRow} -- {KernelTyping.closedRow}) ;")) matches .ok _ then
    fail s!"source can name the row {KernelTyping.closedRow}"

/-! ## Wrong programs and wrong declared types

Each class is what a fault of an elaborator could emit, made at every atom of
every word of the corpus. Two words with one name are both taken, unless their
programs are equal too. Not every one is ill typed: a wrong program of
the right type passes, as it should. -/

/-- Every program that `change` makes at one atom of a program, at any depth. -/
private def variants (change : Atom → List (Program → Program)) : Program → List Program
  | .empty => []
  | .cons (.quotation body) tail =>
      (change (.quotation body)).map (· tail) ++
      (variants change body).map (fun body => .cons (.quotation body) tail) ++
      (variants change tail).map (.cons (.quotation body) ·)
  | .cons head tail => (change head).map (· tail) ++ (variants change tail).map (.cons head ·)

private def put (atom : Atom) : Atom → List (Program → Program) := fun next => [fun tail => .cons atom (.cons next tail)]

private def programFaults : List (String × (Atom → List (Program → Program))) := [
  ("atom left out", fun _ => [id]),
  ("`drop` put in", put .drop),
  ("`dup` put in", put .dup),
  ("`swap` put in", put .swap),
  ("depth one more", fun
    | .roll depth => [.cons (.roll (depth + 1))]
    | .pick depth => [.cons (.pick (depth + 1))]
    | _ => []),
  ("branches exchanged", fun | .ifThenElse => put .swap .ifThenElse | _ => [])]

private def outputFaults : List (String × (StackType → Option StackType)) := [
  ("output type wrong", fun
    | .snoc rest (.base .bool usage) => some (.snoc rest (.base .int usage))
    | .snoc rest (.base _ .many) => some (.snoc rest (.base .bool .many))
    | _ => none),
  ("output one short", fun | .snoc rest _ => some rest | _ => none),
  ("output one more", fun output => some (.snoc output I))]

private def refuses (decls : Decls) (D : Dictionary) (entry : WordEntry) : Bool :=
  !(checkEntry (standardGamma decls) D entry (Search.forEntry (standardGamma decls) D entry)).toBool

/-- How many of the faults of each class are refused, of how many. -/
private def refusals (program : Checked) (name : String) (entry : WordEntry) : List (String × Nat × Nat) :=
  let D := program.entries.dictionary
  (programFaults.map fun (fault, change) =>
    let changed := (variants change entry.body).filter (· != entry.body)
    (fault, (changed.filter fun body => refuses program.decls D { entry with body }).length, changed.length)) ++
  outputFaults.map fun (fault, change) =>
    match change entry.type.output with
    | none => (fault, 0, 0)
    | some output =>
        let wrong := { entry with type := { entry.type with output } }
        (fault, if refuses program.decls (fun asked => if asked == name then some wrong else D asked) wrong then 1 else 0, 1)

/-- Worked out by hand from the source. `fact` is `1 swap fact-acc`: without
`swap` it still takes the two integers it needs, so that one fault is typed.
`fact-acc` has 14 atoms and one `if`, whose branches can be exchanged: both
take `ρ Int Int` to `ρ Int`. -/
private def byHand : List (String × List (String × Nat × Nat)) := [
  ("fact", [("atom left out", 2, 3), ("`drop` put in", 3, 3), ("`dup` put in", 3, 3),
    ("branches exchanged", 0, 0), ("output type wrong", 1, 1), ("output one short", 1, 1), ("output one more", 1, 1)]),
  ("fact-acc", [("atom left out", 14, 14), ("`drop` put in", 14, 14), ("`dup` put in", 14, 14),
    ("branches exchanged", 0, 1), ("output type wrong", 1, 1), ("output one short", 1, 1), ("output one more", 1, 1)])]

private def checkWrongPrograms (corpus : List Checked) : IO Unit := do
  let some factorial := corpus.find? (·.file == "examples/programs/factorial.firth") | fail "no factorial"
  for (name, expected) in byHand do
    let some entry := factorial.entries.lookup name | fail s!"no word {name}"
    let found := refusals factorial name entry
    for (fault, refused, all) in expected do
      unless found.lookup fault == some (refused, all) do
        fail s!"{name}, {fault}: {repr (found.lookup fault)} refused, expected {refused} of {all}"
  let mut seen : List (String × Program) := []
  let mut totals : List (String × Nat × Nat) := []
  let mut typed : List (String × String) := []
  for program in corpus do
    for (name, entry) in program.entries do
      if seen.any fun (other, body) => other == name && body == entry.body then continue
      seen := (name, entry.body) :: seen
      let found := refusals program name entry
      for (fault, refused, all) in found do
        if fault.startsWith "output" && refused < all then typed := (name, fault) :: typed
      totals := if totals.isEmpty then found else
        (totals.zip found).map fun ((fault, refused, all), (_, refused', all')) => (fault, refused + refused', all + all')
  IO.println s!"wrong programs and types made from {seen.length} words, equal ones left out"
  for (fault, refused, all) in totals do IO.println s!"  {fault}: {refused} of {all} refused"
  -- A word that never returns has any output, and the corpus has none.
  unless typed.isEmpty do fail s!"wrong declared outputs that are typed: {repr typed.reverse}"
  for (fault, refused, _) in totals do
    if refused == 0 && fault != "branches exchanged" then fail s!"{fault}: nothing refused"

/-! ## Agreement with the elaborator's checker

Small bodies at small declared effects, through both checkers. They share the
tables of literals and primitives and nothing else. Three sets are compared:

- every body of one and two of the atoms `quotationAtoms`, on one and two values
  of the types `quotationTypes`, linear quotations among them;
- every one of the atoms `allAtoms`, on up to three values of `allTypes`, which
  have a Bool and a World;
- every body of two of `allAtoms`, on up to one value of `allTypes`.

Not compared: a call to a word, a pushed value, a depth above 2, and all
primitives but three. -/

private def surfaceUsage : Usage → Firth.Elaborator.StackEffect.AUsage
  | .many => .many
  | .linear => .linear

open Firth.Elaborator.StackEffect in
mutual
  /-- A type of the sets below for the elaborator, with `world` as the usage of a World. -/
  private def surfaceType (world : AUsage) : ValueType → AType
    | .base .world _ => .con "World" [] world
    | .base .bool usage => .con "Bool" [] (surfaceUsage usage)
    | .base _ usage => .con "Int" [] (surfaceUsage usage)
    | .quotation input output usage =>
        .quotation (surfaceStack world input) (surfaceStack world output) (surfaceUsage usage)
  private def surfaceStack (world : AUsage) : StackType → AStack
    | .row name => .row (.rigid name)
    | .snoc rest type => .snoc (surfaceStack world rest) (surfaceType world type)
end

private def fn (input output : StackType) (usage : Usage := .many) : ValueType := .quotation input output usage
private def quoted (body : List Atom) : Atom := .quotation (body.foldr .cons .empty)

private def quotationTypes : List ValueType :=
  let many := fn ρ ρ
  let linear := fn ρ ρ .linear
  [many, linear, fn ρ (.snoc ρ linear), fn ρ (.snoc ρ many), fn (.snoc ρ linear) ρ, fn (.snoc ρ many) ρ, I]

private def quotationAtoms : List Atom :=
  let simple : List Atom := [.dup, .drop, .swap, .call, .compose, .quote, .dip]
  let pairs : List (List Atom) := [[.swap, .compose], [.quote, .compose], [.dup, .compose], [.compose, .call], [.call, .compose]]
  simple ++ (([] :: simple.map ([·])) ++ pairs).map quoted

private def allTypes : List ValueType :=
  [I, B, W, fn ρ ρ, fn ρ ρ .linear, fn ρ (.snoc ρ I), fn (.snoc ρ I) ρ, fn (.snoc ρ W) (.snoc ρ W), fn (.snoc ρ W) ρ .linear]

private def allAtoms : List Atom :=
  let simple : List Atom := [.dup, .drop, .swap, .call, .compose, .quote, .dip, .ifThenElse, .pick 0, .pick 1, .pick 2,
    .roll 0, .roll 1, .roll 2, .lit (.int 1), .lit (.bool true)] ++
    ["+", "not", "io.arg-count"].map fun name => .prim (PrimKey.ofSurface name)
  simple ++ ([] :: simple.map ([·])).map quoted

private def bodies (atoms : List Atom) : Nat → List (List Atom)
  | 0 => [[]]
  | count + 1 => (bodies atoms count).flatMap fun body => atoms.map (· :: body)

/-- The stacks of so many values over `ρ`. -/
private def stacks (types : List ValueType) : Nat → List StackType
  | 0 => [ρ]
  | count + 1 => (stacks types count).flatMap fun below => types.map (.snoc below ·)

private def isTyped (type : WordType) (body : Program) : Bool := !refuses [] emptyDictionary { type, body }

/-- The output the kernel gives a body on `input`, if it gives one, and wrong or
likely ones: `input`, what is under each of its values, and `input` with one of
its values copied. -/
private def outputsOf (body : Program) (input : StackType) : List StackType :=
  let rec values : StackType → List ValueType
    | .row _ => []
    | .snoc rest type => type :: values rest
  let given := match Search.find (standardGamma []) emptyDictionary body input with
    | .ok choices => match checkProgram (standardGamma []) emptyDictionary body input choices with
      | .ok (output, _) => [output]
      | .error _ => []
    | .error _ => []
  let rec below : StackType → List StackType
    | .row _ => []
    | .snoc rest _ => rest :: below rest
  (given ++ below input ++ input :: (values input).map (.snoc input ·)).eraseDups

/-- Whether an elaborator's checker accepts a body at `( input -- output )`. -/
private abbrev SmallChecker := StackType → StackType → List Atom → Bool

private def elaboratorAccepts (world : Firth.Elaborator.StackEffect.AUsage := .linear) : SmallChecker := fun input output body =>
  let position : Firth.Elaborator.Position := { line := 1, column := 1, offset := 0 }
  let span : Firth.Elaborator.Span := { start := position, stop := position }
  (Firth.Elaborator.StackEffect.check (Elaborate.kernelTyping [])
    { rowVariables := ["ρ"], input := surfaceStack world input, output := surfaceStack world output }
    (body.map fun atom => { span, atom }) span).toBool

/-- Compares an elaborator's checker with the kernel's on every case, up to the
first difference. Gives how many cases there are and how many are typed. -/
private def agreement (accepts : SmallChecker) (bodies : List (List Atom)) (inputs : List StackType)
    (outputs : Program → StackType → List StackType) : Except String (Nat × Nat) := do
  let mut cases := 0
  let mut typed := 0
  for body in bodies do
    let program : Program := body.foldr .cons .empty
    for input in inputs do
      for output in outputs program input do
        let elaborator := accepts input output body
        let kernel := isTyped { rowVariables := ["ρ"], input, output } program
        if elaborator != kernel then
          throw s!"{repr program} at ( {KernelTyping.stackText input} -- {KernelTyping.stackText output} ): the elaborator's checker says {elaborator} and the kernel's {kernel}"
        cases := cases + 1
        if kernel then typed := typed + 1
  return (cases, typed)

private def singleAtoms (accepts : SmallChecker) : Except String (Nat × Nat) :=
  agreement accepts (bodies allAtoms 1) ((List.range 4).flatMap (stacks allTypes)) outputsOf

private def checkAgreement : IO Unit := do
  let one := stacks quotationTypes 1
  let sets : List (String × (Unit → Except String (Nat × Nat))) := [
      ("one and two atoms on quotations", fun () => agreement elaboratorAccepts (bodies quotationAtoms 1 ++ bodies quotationAtoms 2)
        (one ++ stacks quotationTypes 2) fun _ _ => ρ :: one),
      ("one atom of any kind", fun () => singleAtoms elaboratorAccepts),
      ("two atoms of any kind", fun () => agreement elaboratorAccepts (bodies allAtoms 2) (ρ :: stacks allTypes 1) outputsOf)]
  for (which, result) in sets do
    match result () with
    | .error difference => fail difference
    | .ok (cases, typed) =>
        IO.println s!"the two checkers agree on {cases} cases of {which}, {typed} of them typed"
        if typed == 0 || typed == cases then fail s!"{which}: all typed or all refused"

/-- Elaborators whose rule for one atom has a fault, made from the real checker
by what it is given, and the first difference that the comparison has to
report. -/
private def ruleFaults : List (String × SmallChecker × String) := [
  -- A word with a `pick` is checked with a World that may be copied.
  ("`pick` copies a World",
    fun input output body => elaboratorAccepts (if body.any (· matches .pick _) then .many else .linear) input output body,
    "Firth.Interpreter.Program.cons (Firth.Interpreter.Atom.pick 0) (Firth.Interpreter.Program.empty) at ( ρ World^linear -- ρ World^linear World^linear ): the elaborator's checker says true and the kernel's false"),
  -- The value under the two branches is replaced by `true` before the `if`.
  ("`if` takes any condition that may be dropped",
    fun input output body => elaboratorAccepts .linear input output <| body.flatMap fun
      | .ifThenElse => [.roll 2, .drop, .lit (.bool true), .roll 2, .roll 2, .ifThenElse]
      | atom => [atom],
    "Firth.Interpreter.Program.cons (Firth.Interpreter.Atom.ifThenElse) (Firth.Interpreter.Program.empty) at ( ρ Int^many [ ρ -- ρ ]^many [ ρ -- ρ ]^many -- ρ ): the elaborator's checker says true and the kernel's false")]

private def checkRuleFaults : IO Unit := do
  for (fault, accepts, expected) in ruleFaults do
    match singleAtoms accepts with
    | .ok _ => fail s!"{fault}: the comparison of the two checkers does not find it"
    | .error difference =>
        unless difference == expected do fail s!"{fault}: reported as\n{difference}\nexpected\n{expected}"

/-! ## Quotations joined before their usages are known

`compose` makes a quotation that is `many` when both of its parts are. Inside
`[ compose ]` nothing says yet what the parts are, so a checker has to keep what
their use asks of them and look at it again
(`todo.linear-meet-unsolved`). Each verdict is worked out by hand from the
kernel's rules, and the note says how. -/

private def meetCases : List (String × List ValueType × List Atom × List ValueType × Bool) :=
  let m := fn ρ ρ
  let l := fn ρ ρ .linear
  let takes (values : List ValueType) := fn (values.foldl .snoc ρ) ρ
  let q := quoted
  let k : List Atom := [q [.compose], .swap, .compose, .call]
  let k3 : List Atom := [q [.compose], q [.call], .compose, .call]
  let three : List Atom := [q [.compose, .compose], .swap, .compose, .call]
  let branches : List Atom := [.lit (.bool true), q [.compose], q [.swap, .compose], .ifThenElse]
  let again : List Atom := [q [.pick 1, .compose], .dup, .compose, .call]
  let copied : List Atom := [q [.compose, .dup, .drop], .call]
  [ ("`k`: many of many and many, and linear wanted", [m, m, takes [l]], k, [], false),
    ("linear of linear and many", [l, m, takes [l]], k, [], true),
    ("linear of many and linear", [m, l, takes [l]], k, [], true),
    ("many of many and many", [m, m, takes [m]], k, [], true),
    ("linear, and many wanted", [l, m, takes [m]], k, [], false),
    ("`k2`: never run, and some two parts give linear", [takes [l]], [q [.compose], .swap, .compose, .drop], [], true),
    ("never run, but the parts are one that is copied, so many", [takes [l]], [q [.dup, .compose], .swap, .compose, .drop], [], false),
    ("the same with many wanted", [takes [m]], [q [.dup, .compose], .swap, .compose, .drop], [], true),
    ("`k3`: the parts are said last", [l, m], k3, [], true),
    ("the same with many parts", [m, m], k3, [], true),
    ("three many parts", [m, m, m, takes [l]], three, [], false),
    ("three parts, the first linear", [l, m, m, takes [l]], three, [], true),
    ("three parts, the last linear", [m, m, l, takes [l]], three, [], true),
    ("left at the end: both parts declared many", [takes [l]], [q [.compose], .swap, .compose], [takes [m, m]], false),
    ("left at the end: one declared linear", [takes [l]], [q [.compose], .swap, .compose], [takes [m, l]], true),
    ("left at the end: both declared linear", [takes [l]], [q [.compose], .swap, .compose], [takes [l, l]], true),
    ("two branches with one meet, many", [m, m], branches, [m], true),
    ("two branches with one meet, linear", [l, m], branches, [l], true),
    ("two branches, linear left as many", [l, m], branches, [m], false),
    ("two branches, many left as linear", [m, m], branches, [l], false),
    ("a meet with itself in it, many", [m, m], again, [m, m], true),
    ("a meet with itself in it, linear", [m, l], again, [m, l], true),
    ("a meet with itself in it, linear left as many", [m, l], again, [m, m], false),
    ("a meet with itself in it, a linear one picked", [l, m], again, [l, l], false),
    ("many copied", [m, m], copied, [m], true),
    ("linear copied", [l, m], copied, [l], false)]

/-- The first case that a checker decides in another way than by hand. -/
private def wrongMeet (accepts : SmallChecker) : Option String :=
  meetCases.findSome? fun (name, input, body, output, typed) =>
    if accepts (input.foldl .snoc ρ) (output.foldl .snoc ρ) body == typed then none else some name

private def checkMeets : IO Unit := do
  let kernel : SmallChecker := fun input output body =>
    isTyped { rowVariables := ["ρ"], input, output } (body.foldr .cons .empty)
  if let some name := wrongMeet kernel then fail s!"the kernel's checker, on quotations joined: {name}"
  if let some name := wrongMeet elaboratorAccepts then fail s!"the elaborator's checker, on quotations joined: {name}"
  -- A checker that forgets what a use asked of an unsolved meet: it takes a
  -- quotation that may be copied where a linear one is wanted.
  let rec loose : StackType → StackType
    | .snoc rest (.quotation (.snoc below (.quotation i o .linear)) after usage) =>
        .snoc (loose rest) (.quotation (.snoc below (.quotation i o .many)) after usage)
    | .snoc rest type => .snoc (loose rest) type
    | row => row
  let forgets : SmallChecker := fun input output body =>
    elaboratorAccepts .linear input output body || elaboratorAccepts .linear (loose input) output body
  unless wrongMeet forgets == some "`k`: many of many and many, and linear wanted" do
    fail s!"a checker that forgets the meet: {wrongMeet forgets}"
  IO.println s!"both checkers decide {meetCases.length} cases of quotations joined as by hand"

def main : IO Unit := do
  checkFaults
  checkReports
  checkSignatures
  checkUninstantiated
  let corpus ← checkCorpus
  checkWrongPrograms corpus
  checkAgreement
  checkRuleFaults
  checkMeets
  IO.println "Kernel corpus tests passed"

end Firth.KernelCorpusTest

def main : IO Unit := Firth.KernelCorpusTest.main
