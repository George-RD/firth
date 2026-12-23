import compiler.Firth.Compile
import agent.Firth.Agent.ElaborateAdapter

namespace Firth.ElaborateTest

open Firth.Agent.Elaborate

private def fail (message : String) : IO Unit := throw <| IO.userError message

private def expectContains (name input needle : String) : IO Unit := do
  match runRequest input with
  | .ok output =>
      if output.contains needle then pure ()
      else fail s!"{name}: missing {needle}\n{output}"
  | .error error => fail s!"{name}: unexpected error {error}"

private def expectMissing (name input needle : String) : IO Unit := do
  match runRequest input with
  | .ok output =>
      if output.contains needle then fail s!"{name}: unexpected {needle}\n{output}" else pure ()
  | .error error => fail s!"{name}: unexpected error {error}"

private def expectError (name input : String) : IO Unit := do
  match runRequest input with
  | .ok output => fail s!"{name}: accepted an invalid request\n{output}"
  | .error _ => pure ()

/-- Builds a request around a source. The source is embedded as a JSON string
so a test can hold a real multi-line definition. -/
private def request (source : String) : String :=
  "{\"request_id\":\"r1\",\"source_path\":\"test.firth\",\"source_text\":"
    ++ (Lean.Json.str source).compress
    ++ ",\"language_version\":\"0.1\",\"gamma_version\":\"0.15\"}"

private def literalInt : String :=
  ": literal-int\n  ( -- result:Int^many )\n  42;\n"

private def quotationCall : String :=
  ": quoted\n  ( -- result:Int^many )\n  [ 42 ] call;\n"

private def increment : String :=
  ": increment\n  (forall ρ; ρ n:Int^many -- ρ result:Int^many)\n  1 prim +;\n"

private def writeOnce : String :=
  ": write-once\n  (forall ρ; ρ w:World^linear t:Text^many\n"
    ++ "    -- ρ w2:World^linear)\n  locals { w t } { w t prim io.write-out };\n"

def main : IO Unit := do
  expectContains "a checked source elaborates" (request literalInt) "\"status\":\"success\""
  -- The checked-word entries must be usable verbatim as the compile and
  -- reference-run adapters' request members, evidence markers included.
  expectContains "checked words carry their evidence markers" (request literalInt)
    "\"checking_state\":\"checked\",\"proof_state\":\"available\""
  expectContains "checked words carry the kernel program" (request literalInt)
    "\"program\":[{\"kind\":\"lit\",\"value\":{\"type\":\"int\",\"value\":42}}]"
  expectContains "erased word types are structured, not rendered" (request literalInt)
    "\"type\":{\"row_variables\":[],\"input\":{\"row\":null,\"items\":[]}"
  expectContains "the erased output stack is bottom-to-top" (request literalInt)
    "\"output\":{\"row\":null,\"items\":[{\"kind\":\"base\",\"name\":\"Int\",\"usage\":\"many\"}]}"
  expectContains "kernel programs are indexed by word" (request literalInt)
    "\"kernel_programs\":[{\"word\":\"literal-int\","
  expectContains "a clean source has no warnings" (request literalInt) "\"warnings\":[]"
  -- Every atom's source span travels with the checked word, nested exactly as
  -- the program is, so the compiler can attribute debug metadata to source.
  expectContains "checked words carry one span per atom" (request literalInt)
    "\"spans\":[{\"start\":{\"line\":3,\"column\":3},\"end\":{\"line\":3,\"column\":5}}]"
  expectContains "quotation atoms carry the spans of their body" (request quotationCall)
    "\"body\":[{\"start\":{\"line\":3,\"column\":5},\"end\":{\"line\":3,\"column\":7}}]}"
  expectContains "spans follow the atom after a quotation" (request quotationCall)
    "{\"start\":{\"line\":3,\"column\":10},\"end\":{\"line\":3,\"column\":14}}]"

  -- The manifest's Gamma primitives resolve. Without them `prim +` fails with
  -- an unresolved effect, which is what the CLI did before this adapter.
  expectContains "the plus primitive resolves" (request increment) "\"status\":\"success\""
  expectContains "a row-polymorphic word keeps its binder" (request increment)
    "\"row_variables\":[\"ρ\"]"
  expectContains "the world-threading primitive resolves" (request writeOnce)
    "\"status\":\"success\""
  expectContains "a linear item keeps its usage" (request writeOnce) "\"usage\":\"linear\""

  -- Failure is structured diagnostics, never a Lean representation.
  expectContains "a type error is reported as a diagnostic"
    (request ": bad\n  ( -- result:Int^many )\n  drop;\n") "\"status\":\"failure\""
  expectContains "a diagnostic is a versioned envelope"
    (request ": bad\n  ( -- result:Int^many )\n  drop;\n") "\"schema_version\":\"1.0\""
  expectContains "a diagnostic carries its request id"
    (request ": bad\n  ( -- result:Int^many )\n  drop;\n") "\"request_id\":\"r1\""
  expectMissing "a failure carries no checked words"
    (request ": bad\n  ( -- result:Int^many )\n  drop;\n") "\"checked_words\""
  expectContains "an unknown primitive is a diagnostic, not an acceptance"
    (request ": bad\n  ( -- result:Int^many )\n  prim nope;\n") "\"status\":\"failure\""
  expectContains "a parse error is a diagnostic" (request ": unterminated\n") "\"status\":\"failure\""

  -- Generic words: the instances are checked words, and the words themselves
  -- are listed apart. A program with none has no such member.
  let generic := ": id\n  (forall ρ T; ρ a:T -- ρ b:T)\n  ;\n: main\n  ( -- n:Int )\n  1 id;\n"
  expectContains "an instance is a checked word" (request generic) "\"word\":\"id[Int]\""
  expectContains "a generic word is listed with its instances" (request generic)
    "\"generic_words\":[{\"word\":\"id\",\"source_path\":"
  expectContains "the instances of a generic word" (request generic) "\"instances\":[\"id[Int]\"]"
  expectMissing "no generic words, no list of them" (request increment) "\"generic_words\""
  -- The types a program declares travel beside its words: the example of
  -- `dec.declared-data` section 1.4, in words that only pass the values on,
  -- one of them generic, and nothing for a program that uses none.
  let declarations := "record Row { name:Text cells:Seq Int }\nvariant Tree T { leaf:T node:Seq (Tree T) }\n"
  let typesOf (label source : String) : IO (Option Lean.Json) := do
    match runRequest (request source) >>= Lean.Json.parse with
    | .ok answer =>
        expectContains label (request source) "\"status\":\"success\""
        pure (answer.getObjVal? "types").toOption
    | .error message => throw <| IO.userError s!"{label}: {message}"
  let example_ := "[{\"name\": \"Row\", \"cases\": [{\"name\": \"pack\", \"fields\": [
      {\"name\": \"name\", \"type\": \"Text\"}, {\"name\": \"cells\", \"type\": \"Seq(Int)\"}]}]},
    {\"name\": \"Tree(Int)\", \"cases\": [
      {\"name\": \"leaf\", \"fields\": [{\"name\": \"value\", \"type\": \"Int\"}]},
      {\"name\": \"node\", \"fields\": [{\"name\": \"value\", \"type\": \"Seq(@Tree(Int))\"}]}]}]"
  -- The order of the types means nothing.
  let isExample (types : Option Lean.Json) : Bool :=
    match types.bind (·.getArr?.toOption), (Lean.Json.parse example_).toOption.bind (·.getArr?.toOption) with
    | some found, some wanted => found.size == wanted.size && wanted.all found.contains
    | _, _ => false
  let passed := declarations ++ ": pass (forall ρ; ρ r:Row t:Tree Int -- ρ r:Row t:Tree Int) ;\n"
  let throughGeneric := declarations ++ ": id (forall ρ T; ρ a:T -- ρ a:T) ;\n: pass (forall ρ; ρ r:Row t:Tree Int -- ρ r:Row t:Tree Int) id ;\n"
  for source in [passed, throughGeneric] do
    unless isExample (← typesOf "the declared types" source) do
      fail s!"the types of {source} are not those of the record"
  if isExample (← typesOf "another field" ((passed.replace "cells:Seq Int" "cells:Seq Bool"))) then
    fail "the types of another program pass the comparison"
  expectContains "a declared type in a word's type" (request passed) "\"name\":\"@Tree(Int)\""
  unless (← typesOf "no declared type" increment).isNone && (← typesOf "a type no word uses" (declarations ++ increment)).isNone do
    fail "a program that uses no declared type states types"
  let asking (instances : String) : String :=
    "{\"request_id\":\"a\",\"source_path\":\"t\",\"source_text\":\": id (forall ρ T; ρ a:T -- ρ b:T) ;\"," ++
      "\"language_version\":\"0.1\",\"gamma_version\":\"0.15\",\"instances\":" ++ instances ++ "}"
  expectContains "an instance asked for by name" (asking "[\"id[Text]\"]") "\"word\":\"id[Text]\""
  expectContains "an instance at a sequence" (asking "[\"id[Seq(Seq(Text))]\"]") "\"word\":\"id[Seq(Seq(Text))]\""
  -- Spelt otherwise, of no generic word, or with too many types.
  for bad in ["[\"id[ Text]\"]", "[\"no[Text]\"]", "[\"id[Text,Int]\"]", "[\"id\"]", "[1]", "{}",
      -- Types that are none, spelt as one is or not.
      "[\"id[Foo]\"]", "[\"id[@Foo]\"]", "[\"id[Seq]\"]", "[\"id[Seq(World,Int)]\"]", "[\"id[SeqInt]\"]", "[\"id[Int(Int)]\"]",
      "[\"id[Seq(World)]\"]", "[\"id[Handle]\"]"] do
    expectError s!"instances {bad}" (asking bad)

  -- The world, of a word that copies its value itself or through another.
  let copying (instances : String) : String := (asking instances).replace ": id (forall ρ T; ρ a:T -- ρ b:T) ;"
    ": dbl (forall ρ T; ρ a:T -- ρ b:T c:T) dup ; : via (forall ρ T; ρ a:T -- ρ b:T c:T) dbl ;"
  expectContains "a copying word at a type of data" (copying "[\"via[Int]\"]") "\"word\":\"dbl[Int]\""
  for bad in ["[\"dbl[World]\"]", "[\"via[World]\"]"] do expectError s!"instances {bad}" (copying bad)
  -- `id[Int]` is `id` at a value that may be copied, whatever a word of the
  -- source would use it at.
  expectContains "a wanted instance cannot be made at `Int^linear`"
    ((asking "[\"id[Int]\"]").replace ": id (forall ρ T; ρ a:T -- ρ b:T) ;"
      ": id (forall ρ T; ρ a:T -- ρ b:T) ; : f (forall ρ; ρ a:Int^linear -- ρ b:Int^linear) id ;")
    "firth.linearity.type-argument-usage"

  -- Compiling an instance asked for by name, bound to its source: the source
  -- names it too, or the words are refused as not its own.
  let kernel := "{\"request_id\":\"a\",\"entry\":\"id[Int]\",\"checked_words\":[{\"name\":\"id[Int]\"," ++
    "\"checking_state\":\"checked\",\"proof_state\":\"available\",\"program\":[]}],\"erased_word_types\":[{\"word\":\"id[Int]\",\"type\":" ++
    "{\"row_variables\":[\"ρ\"],\"input\":{\"row\":\"ρ\",\"items\":[{\"kind\":\"base\",\"name\":\"Int\",\"usage\":\"many\"}]}," ++
    "\"output\":{\"row\":\"ρ\",\"items\":[{\"kind\":\"base\",\"name\":\"Int\",\"usage\":\"many\"}]}}}]," ++
    "\"gamma_version\":\"0.15\",\"target_version\":\"0.1\",\"source\":{\"source_path\":\"t\"," ++
    "\"source_text\":\": id (forall ρ T; ρ a:T -- ρ b:T) ;\",\"language_version\":\"0.1\""
  match Firth.Compiler.Compile.runRequest (kernel ++ ",\"instances\":[\"id[Int]\"]}}") with
  | .ok output => if !output.contains "\"status\":\"success\"" then fail s!"an instance was not compiled: {output}"
  | .error error => fail s!"an instance its source names was refused: {error}"
  for source in ["}}", ",\"instances\":[\"id[Text]\"]}}", ",\"instances\":[1]}}"] do
    if (Firth.Compiler.Compile.runRequest (kernel ++ source)) matches .ok _ then
      fail s!"an instance its source does not name was compiled: {source}"

  -- A local with the name of a word: the word and its line, in a vocabulary
  -- and by `use` too, and none for a name that would call nothing.
  let asked (source : String) : String :=
    "{\"request_id\":\"a\",\"source_path\":\"t\",\"source_text\":" ++ (Lean.Json.str source).compress ++
      ",\"language_version\":\"0.1\",\"gamma_version\":\"0.15\"}"
  let kind := ": kind ( -- r:Int ) 1;\n"
  let binds := ": a (forall ρ; ρ x:Int -- ρ r:Int) locals { kind } { kind };"
  let hides (word : String) := "\"hides\":{\"local\":\"kind\",\"word\":\"" ++ word ++ "\",\"source_path\":\"t\",\"line\":1}"
  expectContains "a local that hides a word" (asked (kind ++ binds)) (hides "kind")
  expectContains "in a quotation" (asked (kind ++ ": a (forall ρ; ρ x:Int -- ρ r:Int) [ locals { kind } { kind } ] call;")) (hides "kind")
  -- An outer local already has the name, so the inner one hides no word.
  let nested := kind ++ ": a (forall ρ; ρ x:Int -- ρ r:Int) locals { kind } { [ kind locals { kind } { kind } ] call };"
  match Firth.Agent.Elaborate.runRequest (asked nested) with
  | .ok output => if (output.splitOn "\"hides\"").length != 2 then fail s!"one warning for nested locals: {output}"
  | .error error => fail s!"nested locals: {error}"
  expectContains "a top-level word, in a vocabulary" (asked (kind ++ "vocab v { " ++ binds ++ " }")) (hides "kind")
  expectContains "a word a `use` brings in" (asked ("vocab v { " ++ kind ++ " } use v;\n" ++ binds)) (hides "v.kind")
  expectMissing "a word only its qualified name calls" (asked ("vocab v { " ++ kind ++ " }\n" ++ binds)) "\"hides\""
  expectMissing "a local with a name of its own" (asked (kind ++ binds.replace "kind" "other")) "\"hides\""

  -- Malformed and stale requests fail closed before elaboration.
  expectError "malformed JSON" "{"
  expectError "duplicate JSON member"
    "{\"request_id\":\"a\",\"request_id\":\"b\",\"source_path\":\"t\",\"source_text\":\"\",\
      \"language_version\":\"0.1\",\"gamma_version\":\"0.15\"}"
  expectError "unknown member"
    "{\"request_id\":\"a\",\"source_path\":\"t\",\"source_text\":\"\",\"extra\":1,\
      \"language_version\":\"0.1\",\"gamma_version\":\"0.15\"}"
  -- Every Lean adapter reads its request through the same member scanner,
  -- which refuses a `\u` escape of a lone surrogate (Lean's own decoder
  -- would read it as U+FFFD). Here the escapes are in `source_text`.
  for (name, escape) in [("high", "\\ud800"), ("low", "\\udc00"), ("high then letter", "\\ud800A")] do
    expectError s!"a lone {name} surrogate escape in the source is refused"
      ("{\"request_id\":\"a\",\"source_path\":\"t\",\"source_text\":\"" ++ escape ++
        "\",\"language_version\":\"0.1\",\"gamma_version\":\"0.15\"}")
  -- The pair is U+1F600, the bytes 240 159 152 128, so the literal is a
  -- four-byte text.
  expectContains "an escaped surrogate pair in the source is its character"
    ("{\"request_id\":\"a\",\"source_path\":\"t\",\"source_text\":" ++
      "\": smile ( -- t:Text^many ) \\\"\\ud83d\\ude00\\\" ;\"," ++
      "\"language_version\":\"0.1\",\"gamma_version\":\"0.15\"}")
    "{\"type\":\"text\",\"value\":\"😀\"}"
  expectError "missing member"
    "{\"request_id\":\"a\",\"source_path\":\"t\",\"language_version\":\"0.1\",\
      \"gamma_version\":\"0.15\"}"
  expectError "empty request id"
    "{\"request_id\":\"\",\"source_path\":\"t\",\"source_text\":\"\",\
      \"language_version\":\"0.1\",\"gamma_version\":\"0.15\"}"
  expectError "empty source path"
    "{\"request_id\":\"a\",\"source_path\":\"\",\"source_text\":\"\",\
      \"language_version\":\"0.1\",\"gamma_version\":\"0.15\"}"
  expectError "unsupported language version"
    "{\"request_id\":\"a\",\"source_path\":\"t\",\"source_text\":\"\",\
      \"language_version\":\"0.2\",\"gamma_version\":\"0.15\"}"
  for version in ["0.10", "0.11", "0.12", "0.13", "0.14", "0.16"] do
    match runRequest ("{\"request_id\":\"a\",\"source_path\":\"t\",\"source_text\":\"\",\
        \"language_version\":\"0.1\",\"gamma_version\":\"" ++ version ++ "\"}") with
    | .ok output => fail s!"gamma version {version}: accepted an invalid request\n{output}"
    | .error error =>
        if error != "request: unsupported gamma version" then
          fail s!"gamma version {version}: refused for {error}"

end Firth.ElaborateTest

def main : IO Unit := Firth.ElaborateTest.main
