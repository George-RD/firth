import elaborator.Firth.Pipeline
import agent.Firth.Agent.ElaborateAdapter

open Firth.Elaborator
open Firth.Elaborator.StackEffect
open Firth.Interpreter


private def mixedUsageConfig : PipelineConfig :=
  let signature : Signature := { input := [.linear], output := [] }
  let scheme : Scheme :=
    { rowVariables := ["ρ"]
      input := .snoc (.row (.rigid "ρ")) (.con "Int" [] .linear)
      output := .row (.rigid "ρ") }
  { erasureEnv :=
      { primitive := fun name =>
          if name == "consumeLinear" then some signature else none }
    typingEnv :=
      { literal := defaultLiteralType
        primitive := fun name =>
          if name == "consumeLinear" then some scheme else none } }

private def linearUsageConfig : PipelineConfig :=
  let signature : Signature := { input := [.linear], output := [] }
  let scheme : Scheme :=
    { rowVariables := ["ρ"]
      input := .snoc (.row (.rigid "ρ")) (.con "World" [] .linear)
      output := .row (.rigid "ρ") }
  { erasureEnv :=
      { primitive := fun name =>
          if name == "consumeLinear" then some signature else none }
    typingEnv :=
      { literal := defaultLiteralType
        primitive := fun name =>
          if name == "consumeLinear" then some scheme else none } }

private def externalWordConfig : PipelineConfig :=
  let signature : Signature := { input := [], output := [] }
  let scheme : Scheme := { rowVariables := [], input := .empty, output := .empty }
  { erasureEnv :=
      { word := fun name =>
          if name == "helper" then some signature else none }
    typingEnv :=
      { literal := defaultLiteralType
        word := fun name =>
          if name == "helper" then some scheme else none } }

private def fail (message : String) : IO α := throw <| IO.userError message

private def expectTrue (condition : Bool) (message : String) : IO Unit :=
  if condition then pure () else fail message

private def expectEq [BEq α] [Repr α] (actual expected : α) (message : String) : IO Unit :=
  if actual == expected then pure ()
  else fail s!"{message}\nactual: {repr actual}\nexpected: {repr expected}"

private def isLinearCopyAtSpan (error : ErasureError) (expectedStart expectedStop : Nat) : Bool :=
  match error with
  | .linearCopy name sourceSpan .. =>
      name == "h" && sourceSpan.start.offset == expectedStart &&
        sourceSpan.stop.offset == expectedStop
  | _ => false

private def isLinearUnusedAtSpan (error : ErasureError) (expectedStart expectedStop : Nat) : Bool :=
  match error with
  | .linearUnused name sourceSpan .. =>
      name == "h" && sourceSpan.start.offset == expectedStart &&
        sourceSpan.stop.offset == expectedStop
  | _ => false

def runPipelineTests : IO Unit := do
  match elaborate "vocab core { : id ( a:Int^many -- a:Int^many ) ; }" with
  | .success program =>
      expectEq (program.words.map (·.name)) ["core.id"] "vocabulary words preserve their canonical identity"
      expectEq program.words.length 1 "one checked word is returned"
      match program.words with
      | [word] =>
          expectEq word.program.length 0 "empty body lowers to an empty kernel program"
      | _ => fail "checked word is absent"
  | .failure diagnostics => fail s!"valid source failed: {repr diagnostics}"
  let stdlibSource ← IO.FS.readFile "stdlib/core.firth"
  -- `core.min-int` and `core.max-int` compare with `prim <`, so the core
  -- vocabulary is checked against the manifest's primitive table.
  let stdlibConfig : PipelineConfig :=
    { sourcePath := "stdlib/core.firth"
      erasureEnv := Firth.Agent.Elaborate.gammaErasure
      typingEnv := Firth.Agent.Elaborate.gammaTyping }
  match elaborateWith stdlibConfig stdlibSource with
  | .success { words := [identity, duplicate, discard, exchange, exampleWord, minInt, maxInt], names } =>
      expectEq names [("core.identity", .word), ("core.duplicate-int", .word), ("core.discard-int", .word),
          ("core.exchange-int", .word), ("core.example", .word), ("core.min-int", .word), ("core.max-int", .word)]
        "the names core declares are its seven words"
      expectEq (identity.program.map (·.atom)) []
        "core identity lowers to an empty kernel program"
      expectEq (duplicate.program.map (·.atom)) [.dup]
        "core duplicate-int lowers to dup"
      expectEq (discard.program.map (·.atom)) [.drop]
        "core discard-int lowers to drop"
      expectEq (exchange.program.map (·.atom)) [.swap]
        "core exchange-int lowers to swap"
      expectEq (exampleWord.program.map (·.atom))
        [.lit (.int 7), .word "core.duplicate-int", .word "core.discard-int", .word "core.identity"]
        "core example uses the checked vocabulary words"
      -- The locals lower to stack shuffles; the two words differ only in
      -- which local the true branch reads.
      let keep (first second : Atom) : List Atom :=
        [.pick 1, .pick 1, .prim (.cmp .lt), first, second, .ifThenElse]
      -- Each branch drops the local it does not leave.
      let below : Atom := .quotation (.cons .swap (.cons .drop .empty))
      let top : Atom := .quotation (.cons .drop .empty)
      expectEq (minInt.program.map (·.atom)) (keep top below)
        "core min-int lowers to a comparison and a choice between its locals"
      expectEq (maxInt.program.map (·.atom)) (keep below top)
        "core max-int lowers to the same comparison with the branches read the other way"
  | .success program => fail s!"unexpected core vocabulary words: {program.words.map (·.name)}"
  | .failure diagnostics => fail s!"core vocabulary failed: {repr diagnostics}"


  match elaborate
      ": id ( forall ρ; ρ -- ρ ) ; : caller ( h:World^linear -- h:World^linear ) id ;" with
  | .success program =>
      expectEq (program.words.map (·.name)) ["id", "caller"]
        "row-polymorphic words remain usable at concrete linear stacks"
  | .failure diagnostics => fail s!"row-polymorphic word failed: {repr diagnostics}"

  match elaborateWith externalWordConfig ": caller ( -- ) helper ;" with
  | .success program =>
      expectEq (program.words.map (·.name)) ["caller"]
        "configured external words remain available to dictionary checking"
  | .failure diagnostics => fail s!"external word failed: {repr diagnostics}"

  match elaborateWith mixedUsageConfig
      ": producer ( a:Int^linear -- a:Int^linear b:Int^many ) 1 ; : discard ( x:Int^many -- ) drop ; : consume ( x:Int^linear -- ) producer swap prim consumeLinear discard ;" with
  | .success program =>
      expectEq (program.words.map (·.name)) ["producer", "discard", "consume"]
        "referenced mixed-usage outputs retain bottom-to-top source order"
  | .failure diagnostics => fail s!"mixed-usage reference failed: {repr diagnostics}"

  match elaborate
      ": choose ( b:Bool^many -- x:Int^many ) [ 1 ] [ 2 ] if ;" with
  | .success { words := [word], names := [("choose", .word)] } =>
      match word.program.map (·.atom) with
      | [Atom.quotation (Program.cons (Atom.lit (.int 1)) Program.empty),
          Atom.quotation (Program.cons (Atom.lit (.int 2)) Program.empty),
          Atom.ifThenElse] => pure ()
      | atoms => fail s!"quotation branch lowering changed: {repr atoms}"
  | result => fail s!"quotation branch inference failed: {repr result}"

  match elaborate
      ": bad-branch ( b:Bool^many -- x:Int^many ) [ 1 ] [ true ] if ;" with
  | .failure [.stackEffect diagnostic] =>
      expectEq diagnostic.code "firth.type.branch-mismatch"
        "quotation branch mismatches retain the structured stage diagnostic"
  | result => fail s!"quotation branch mismatch was not rejected: {repr result}"
  let duplicateLinear := ": duplicate ( h:World^linear -- ) locals { h } { h h } ;"
  match elaborate duplicateLinear with
  | .failure [.erasure "duplicate" error] =>
      expectTrue (isLinearCopyAtSpan error 51 52)
        "duplicate linear use identifies the exact local use and reports its source span"
  | result => fail s!"duplicate linear use was not rejected: {repr result}"

  let discardedLinear := ": discard ( h:World^linear -- ) locals { h } { } ;"
  match elaborate discardedLinear with
  | .failure [.erasure "discard" error] =>
      expectTrue (isLinearUnusedAtSpan error 41 42)
        "discarded linear value identifies the exact binding and reports its source span"
  | result => fail s!"discarded linear value was not rejected: {repr result}"

  match elaborateWith linearUsageConfig
      ": single-use ( h:World^linear -- ) locals { h } { h prim consumeLinear } ;" with
  | .success { words := [word], names := [("single-use", .word)] } =>
      expectEq (word.program.map (·.atom)) [.prim (.named "consumeLinear")]
        "a linear value consumed exactly once elaborates successfully"
  | result => fail s!"single-use linear value failed: {repr result}"



  -- An unknown word is refused by the resolver with the normative name code
  -- before erasure can report it as an unresolved effect.
  match elaborate ": bad ( -- ) missing ;" with
  | .failure [.parse error] =>
      expectEq error.code "firth.name.unresolved" "unknown words are name-resolution failures"
      expectEq error.actual (some "missing") "the unresolved reference is named"
  | result => fail s!"expected a name diagnostic, got {repr result}"

  -- A configured external word resolves, and the resolver still refuses a
  -- name the environment does not supply.
  match elaborateWith externalWordConfig ": bad ( -- ) missing ;" with
  | .failure [.parse error] =>
      expectEq error.code "firth.name.unresolved"
        "an external environment does not accept arbitrary unknown words"
  | result => fail s!"expected a name diagnostic under an external environment, got {repr result}"

  -- An unknown primitive is still an unresolved effect: nothing but the
  -- erasure environment can say whether a primitive exists.
  match elaborate ": bad ( -- ) prim nope ;" with
  | .failure [.erasure "bad" (.unresolvedEffect "nope" _)] => pure ()
  | result => fail s!"expected an unresolved primitive effect, got {repr result}"

  match elaborate ": bad ( -- ) 1 ;" with
  | .failure [.stackEffect diagnostic] =>
      expectEq diagnostic.code "firth.type.declared-effect-mismatch"
        "stack-effect diagnostics retain the stage code"
  | result => fail s!"expected a stack-effect diagnostic, got {repr result}"

  -- The default pipeline refuses a type outside `sourceTypeNames`, as the
  -- agent's does (`dec.source-type-names`), and accepts one inside it; with
  -- no list (`types := none`) the same program checks.
  match elaborate ": keep ( x:Foo -- x:Foo ) ;" with
  | .failure [.stackEffect diagnostic] =>
      expectEq diagnostic.code "firth.type.unknown-type" "the default pipeline refuses an unknown type"
      expectEq diagnostic.subject (some "Foo") "the unknown type is named"
  | result => fail s!"expected an unknown type to be refused, got {repr result}"
  match elaborate ": keep ( w:World^linear -- w:World^linear ) ;" with
  | .success _ => pure ()
  | result => fail s!"expected World to be accepted, got {repr result}"
  match elaborateWith { typingEnv := { literal := defaultLiteralType } } ": keep ( x:Foo -- x:Foo ) ;" with
  | .success _ => pure ()
  | result => fail s!"expected an unrestricted environment to accept Foo, got {repr result}"

  -- The default pipeline has sequences of any data, and of nothing else;
  -- with no table a type is held as the tree it is.
  for source in [": keep ( x:Seq (Seq Int) -- x:Seq (Seq Int) ) ;", ": keep ( x:Seq Text -- x:Seq Text ) ;"] do
    match elaborate source with
    | .success _ => pure ()
    | result => fail s!"{source} was refused: {repr result}"
  match elaborate ": keep ( x:Seq World -- x:Seq World ) ;" with
  | .failure [.stackEffect diagnostic] =>
      expectEq diagnostic.code "firth.type.unknown-type" "the default pipeline refuses Seq World"
      expectEq diagnostic.subject (some "Seq World") "Seq World is named"
      expectEq diagnostic.unknownReason (some .notAdmitted) "Seq does not take World"
  | result => fail s!"expected Seq World to be refused, got {repr result}"
  match elaborateWith { typingEnv := { literal := defaultLiteralType } }
      ": keep ( x:Seq (Seq Int) -- x:Seq (Seq Int) ) ;" with
  | .success { words := [word], names := [("keep", .word)] } =>
      let nested : AType := .con "Seq" [.con "Seq" [.con "Int" [] .many] .many] .many
      expectEq word.scheme.input (.snoc .empty nested) "Seq (Seq Int) as a tree, unrestricted"
  | result => fail s!"expected an unrestricted environment to accept Seq (Seq Int), got {repr result}"

  match elaborate ":" with
  | .failure [.parse error] =>
      expectTrue (error.code.startsWith "firth.syntax") "parse diagnostic retains its syntax code"
  | result => fail s!"expected a parse diagnostic, got {repr result}"
  match elaborate ": one ( -- x:Int ) 1 ;" with
  | .success { words := [word], names := [("one", .word)] } =>
      expectEq (word.program.map (·.atom)) [.lit (.int 1)]
        "literal source lowers to the expected kernel atom"
  | result => fail s!"checked kernel output failed: {repr result}"

  match elaborate ": recursive ( -- ) recursive ;" with
  | .success { words := [word], names := [("recursive", .word)] } =>
      expectEq word.name "recursive" "recursive dictionary word is checked"
      expectEq (word.program.map (·.atom)) [.word "recursive"]
        "recursive reference lowers to the dictionary word atom"
  | result => fail s!"recursive dictionary failed: {repr result}"
  match elaborate ": recursive ( -- ) recursive 1 ;" with
  | .failure [.stackEffect diagnostic] =>
      expectEq diagnostic.code "firth.type.declared-effect-mismatch"
        "invalid recursive body retains its stack-effect diagnostic"
  | result => fail s!"invalid recursive dictionary accepted: {repr result}"

  -- A source refinement annotation is refused, not checked (PRD goal G4 is
  -- open): the code is stable and the span is the annotation's braces.
  let refined := ": main ( -- n:Int^many{n > 0} ) 1 ;"
  match elaborate refined with
  | .failure [.parse error] =>
      expectEq error.code "firth.refinement.unsupported-source"
        "a source refinement annotation is refused"
      expectEq (error.primary.start.offset, error.primary.stop.offset) (22, 29)
        "the refusal is at the annotation"
      expectEq error.actual (some "main") "the refusal names the word"
  | result => fail s!"source refinement annotation was not refused: {repr result}"
  -- A parenthesis inside a refinement is not type syntax, so the effect
  -- closes at its own `)` and the refinement is what is refused, at its
  -- braces, also when later lines follow; a balanced one is read whole.
  for (source, stop) in [(": f ( x:Int{ ( } -- ) drop ;", 16), (": f ( x:Int{ (a } -- ) drop ;", 17),
      (": f ( x:Int{ ( } -- y:Int ) ;\n: g ( a:Int -- b:Int ) ;\n: main ( -- ) ;", 16),
      (": f ( x:Int{ (positive x) } -- ) drop ;", 27)] do
    match elaborate source with
    | .failure [.parse error] =>
        expectEq error.code "firth.refinement.unsupported-source" s!"a refinement with a parenthesis: {source}"
        expectEq (error.primary.start.offset, error.primary.stop.offset) (11, stop)
          s!"the refusal is at the braces: {source}"
    | result => fail s!"a refinement with a parenthesis: {source}: {repr result}"

  let deterministicSource := ": stable ( -- x:Int ) 1 ;"
  expectEq (elaborate deterministicSource) (elaborate deterministicSource)
    "repeated elaboration is deterministic"
  expectEq (elaborateWith externalWordConfig deterministicSource)
    (elaborateWith externalWordConfig deterministicSource)
    "repeated configured elaboration"

  let deterministicFailure := ": unstable ( -- x:Int ) true ;"
  let firstFailure := elaborate deterministicFailure
  let secondFailure := elaborate deterministicFailure
  match firstFailure, secondFailure with
  | .failure [.stackEffect firstDiagnostic], .failure [.stackEffect secondDiagnostic] =>
      expectEq firstDiagnostic.code "firth.type.declared-effect-mismatch"
        "deterministic failure fixture retains the expected diagnostic"
      expectEq firstDiagnostic secondDiagnostic
        "repeated elaboration produces identical structured diagnostics"
  | first, second =>
      fail s!"deterministic failure fixture changed shape: {repr first}, {repr second}"

  IO.println "pipeline tests passed"

def main : IO Unit := runPipelineTests
