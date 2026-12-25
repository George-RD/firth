import agent.Firth.Agent.Sources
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
(`StackEffect.check`) on every small body over a few quotation types, linear
ones among them. The cases of the checker alone are in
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

/-- The words of an elaborator's answer as the compiler decodes them, with the
types the program declares. -/
private def wordsOf (answer : String) : Except String (Decls × List Word) := do
  let json ← Json.parse answer
  match json.getObjVal? "status" with
  | .ok (.str "success") => pure ()
  | _ => throw s!"the elaborator refuses it: {answer.take 2000}"
  let words ← json.getObjVal? "checked_words"
  let some first := (← words.getArr?)[0]? | return ([], [])
  let request ← Compile.decodeRequest (Json.mkObj ([("request_id", .str "corpus"),
    ("entry", ← first.getObjVal? "name"), ("checked_words", words),
    ("erased_word_types", ← json.getObjVal? "erased_word_types"),
    ("gamma_version", .str Compile.gammaVersion), ("target_version", .str Compile.targetVersion)] ++
    match json.getObjVal? "types" with
      | .ok types => [("types", types)]
      | .error _ => []))
  pure (request.decls, request.words.map fun word => (word.name, word.scheme, word.program))

/-- The generic words of an answer, each with whether it has an instance. -/
private def genericWords (answer : String) : Except String (List (String × Bool)) := do
  let .ok generic := (← Json.parse answer).getObjVal? "generic_words" | return []
  (← generic.getArr?).toList.mapM fun word => do
    return (← (← word.getObjVal? "word").getStr?, !(← (← word.getObjVal? "instances").getArr?).isEmpty)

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
  -- A generic word has no kernel program of its own: only its instances do.
  let unused := (generic.map (·.1)).eraseDups.filter fun word => !generic.contains (word, true)
  IO.println s!"  generic words that nothing uses at a type, and so not checked: {unused.reverse}"
  return checked.reverse

/-! ## Planted: elaborators with a fault

Each is the real elaborator with one entry wrong in the tables that its checker
and its erasure read. It accepts a wrong program, and the kernel's check has
to refuse it. -/

private def honest : Firth.Elaborator.PipelineConfig :=
  { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping, sourcePath := "planted.firth" }

private def elaboratedWith (config : Firth.Elaborator.PipelineConfig) (text : String) :
    Except String (Decls × List Word) := do
  let main : Firth.Elaborator.Source := { path := "planted.firth", text }
  match elaborateSources { payloadId := "planted", requestId := "planted", source := .path main.path } main [] config with
  | .ok programs => Elaborate.successJson { requestId := "planted", sourcePath := main.path, sourceText := text } programs >>= wordsOf
  | .error reports => throw (" ".intercalate (reports.map encode))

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
  -- The fault that main's elaborator has (`todo.linear-meet-unsolved`): it accepts
  -- this word, which has no typing (`meetBody_untyped`). Once it is repaired
  -- the elaborator refuses it itself.
  let unsolved := ": k (forall ρ; ρ a:[ ρ -- ρ ] b:[ ρ -- ρ ] g:[ ρ c:[ ρ -- ρ ]^linear -- ρ ] -- ρ) [ compose ] swap compose call ;"
  if let .ok (decls, words) := elaborated (source unsolved) then
    match KernelTyping.check decls words with
    | .error (.illTyped "k" _ _) => pure ()
    | _ => fail "the kernel's check does not refuse the word `k`"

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
every word of the corpus. Not every one is ill typed: a wrong program of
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
  let mut seen : List String := []
  let mut totals : List (String × Nat × Nat) := []
  let mut typed : List (String × String) := []
  for program in corpus do
    for (name, entry) in program.entries do
      if seen.contains name then continue
      seen := name :: seen
      let found := refusals program name entry
      for (fault, refused, all) in found do
        if fault.startsWith "output" && refused < all then typed := (name, fault) :: typed
      totals := if totals.isEmpty then found else
        (totals.zip found).map fun ((fault, refused, all), (_, refused', all')) => (fault, refused + refused', all + all')
  for (fault, refused, all) in totals do IO.println s!"  {fault}: {refused} of {all} refused"
  -- A word that never returns has any output, and the corpus has none.
  unless typed.isEmpty do fail s!"wrong declared outputs that are typed: {repr typed.reverse}"
  for (fault, refused, _) in totals do
    if refused == 0 && fault != "branches exchanged" then fail s!"{fault}: nothing refused"

/-! ## Agreement with the elaborator's checker

Every body of one and two atoms over a few quotation types, linear ones among
them, at every declared effect over those types, through both checkers. They
share the tables of literals and primitives and nothing else. -/

open Firth.Elaborator.StackEffect in
mutual
  private def surfaceType : ValueType → AType
    | .base .world _ => .con "World" [] .linear
    | .base _ _ => .con "Int" [] .many
    | .quotation input output usage =>
        .quotation (surfaceStack input) (surfaceStack output) (match usage with | .many => .many | .linear => .linear)
  private def surfaceStack : StackType → AStack
    | .row name => .row (.rigid name)
    | .snoc rest type => .snoc (surfaceStack rest) (surfaceType type)
end

private def fn (input output : StackType) (usage : Usage := .many) : ValueType := .quotation input output usage

private def smallTypes : List ValueType :=
  let many := fn ρ ρ
  let linear := fn ρ ρ .linear
  [many, linear, fn ρ (.snoc ρ linear), fn ρ (.snoc ρ many), fn (.snoc ρ linear) ρ, fn (.snoc ρ many) ρ, I]

private def smallAtoms : List Atom :=
  let simple : List Atom := [.dup, .drop, .swap, .call, .compose, .quote, .dip]
  let pairs : List (List Atom) := [[.swap, .compose], [.quote, .compose], [.dup, .compose], [.compose, .call], [.call, .compose]]
  simple ++ (([] :: simple.map ([·])) ++ pairs).map fun body => .quotation (body.foldr .cons .empty)

private def bodies : Nat → List (List Atom)
  | 0 => [[]]
  | count + 1 => (bodies count).flatMap fun body => smallAtoms.map (· :: body)

private def checkAgreement : IO Unit := do
  let position : Firth.Elaborator.Position := { line := 1, column := 1, offset := 0 }
  let span : Firth.Elaborator.Span := { start := position, stop := position }
  let env := Elaborate.kernelTyping []
  let one := smallTypes.map (.snoc ρ ·)
  let inputs := one ++ one.flatMap fun below => smallTypes.map (.snoc below ·)
  let mut accepted := 0
  let mut refused := 0
  for body in bodies 1 ++ bodies 2 do
    let program : Program := body.foldr .cons .empty
    for input in inputs do
      for output in ρ :: one do
        let elaborator := Firth.Elaborator.StackEffect.check env
          { rowVariables := ["ρ"], input := surfaceStack input, output := surfaceStack output }
          (body.map fun atom => { span, atom }) span
        let kernel := !refuses [] emptyDictionary { type := { rowVariables := ["ρ"], input, output }, body := program }
        if elaborator.toBool != kernel then
          fail s!"{repr program} at ( {KernelTyping.stackText input} -- {KernelTyping.stackText output} ): the elaborator's checker says {elaborator.toBool} and the kernel's {kernel}"
        if kernel then accepted := accepted + 1 else refused := refused + 1
  IO.println s!"the two checkers agree on {accepted + refused} small words, {accepted} of them typed"
  if accepted == 0 || refused == 0 then fail "the small words are all typed or all refused"

def main : IO Unit := do
  checkFaults
  checkSignatures
  let corpus ← checkCorpus
  checkWrongPrograms corpus
  checkAgreement
  IO.println "Kernel corpus tests passed"

end Firth.KernelCorpusTest

def main : IO Unit := Firth.KernelCorpusTest.main
