import Lean.Data.Json
import FirthReferenceRun
import agent.Firth.Agent.JsonMembers
import compiler.Firth.Lowering

/-!
The `firth.compile.v1` adapter: one `firth.checked-kernel.v1` request in, one
`firth.target-program.v1` response out, as pinned by
`tools/loop/mvp_agent_manifest.toml`.

Caller-supplied checking/proof markers are compatibility assertions, not
proof. Every body and declared type is rechecked against the whole dictionary
by `Lowering.compileWords`, by the elaborator's checker and then by the proved
checker of the kernel's own rules (`dec.kernel-checked-elaboration`). An optional `source` envelope additionally triggers
real re-elaboration and exact dictionary comparison before lowering. The
source runner and differential harness always supply that envelope.

Kernel-only compilation is supported, but does not claim source origin.
Neither mode claims discharged source refinements or authenticates a target
image. Response verification metadata states these distinctions explicitly.
Malformed/unsupported transport and representations still fail closed.

The response carries the target program, the body digest of every word, and
the debug locations §5 asks for so a harness can aggregate target instructions
back to kernel atoms. Because the §3 table maps each atom to exactly one
instruction, and a quotation atom's body to the body of one `PUSH_QUOTE`, the
mapping is a path correspondence: `path` indexes the target instruction
through every enclosing quotation body and `kernel_path` the atom the same
way. The adapter checks that correspondence structurally at every depth
rather than asserting it.

A checked word may carry an optional `spans` member, one source span per atom
with a body per quotation atom, which the elaborate adapter emits. The member
is validated against the program's shape. For a source-bound request the
compiler compares it with its own re-elaboration and reports the re-elaborated
span and `source_path` on every debug entry; a kernel-only request has no
source to attribute a span to, so none is reported.
-/

namespace Firth.Compiler.Compile

open Lean
open Firth.Compiler

/-- The language `Gamma` version this adapter speaks. -/
def gammaVersion : String := "0.15"

/-- The target contract version this adapter compiles to. -/
def targetVersion : String := "0.1"

/-- The frozen target image format version (`target-spec.md` §7). -/
def formatVersion : Nat := Target.formatVersion

private def err (message : String) : Except String α := .error message

private def fields (context : String) : Json → Except String (List (String × Json))
  | .obj values => pure values.toList
  | _ => err s!"{context}: expected object"

private def field (name : String) : List (String × Json) → Option Json
  | [] => none
  | (key, value) :: rest => if key == name then some value else field name rest

private def object (context : String) (value : Json) (allowed : List String)
    (optional : List String := []) :
    Except String (List (String × Json)) := do
  let values ← fields context value
  if values.any (fun (key, _) => !(allowed ++ optional).any (· == key)) then
    err s!"{context}: unknown member"
  else if allowed.any (fun key => (field key values).isNone) then
    err s!"{context}: missing member"
  else pure values

private def required (context name : String) (values : List (String × Json)) :
    Except String Json :=
  match field name values with
  | some value => pure value
  | none => err s!"{context}: missing {name}"

private def str (context : String) : Json → Except String String
  | .str value => pure value
  | _ => err s!"{context}: expected string"

private def array (context : String) : Json → Except String (List Json)
  | .arr values => pure values.toList
  | _ => err s!"{context}: expected array"

private def reqStr (context name : String) (values : List (String × Json)) :
    Except String String := do
  str s!"{context}.{name}" (← required context name values)

private def reqNat (context name : String) (values : List (String × Json)) :
    Except String Nat := do
  match (← required context name values).getNat? with
  | .ok value => pure value
  | .error _ => err s!"{context}.{name}: expected a non-negative integer"

private def nonempty (context value : String) : Except String String :=
  if value.isEmpty then err s!"{context}: empty string" else pure value

private def usage (context : String) : Json → Except String WordType.Usage
  | .str "many" => pure .many
  | .str "linear" => pure .linear
  | _ => err s!"{context}: expected \"many\" or \"linear\""

mutual

  private partial def decodeValueType (value : Json) : Except String WordType.ValueType := do
    let values ← fields "value_type" value
    match ← str "value_type.kind" (← required "value_type" "kind" values) with
    | "base" =>
        let values ← object "value_type" value ["kind", "name", "usage"]
        pure (.base (← nonempty "value_type.name" =<< reqStr "value_type" "name" values)
          (← usage "value_type.usage" (← required "value_type" "usage" values)))
    | "quotation" =>
        let values ← object "value_type" value ["kind", "input", "output", "usage"]
        pure (.quotation
          (← decodeStackType (← required "value_type" "input" values))
          (← decodeStackType (← required "value_type" "output" values))
          (← usage "value_type.usage" (← required "value_type" "usage" values)))
    | kind => err s!"value_type: unknown kind {kind}"

  private partial def decodeItems : List Json → Except String (List WordType.ValueType)
    | [] => pure []
    | item :: rest => do pure ((← decodeValueType item) :: (← decodeItems rest))

  /-- A stack shape: an optional row variable at the bottom, then the value
  items in bottom-to-top order, which is the order the canonical target string
  writes them in. -/
  private partial def decodeStackType (value : Json) : Except String WordType.StackType := do
    let values ← object "stack_type" value ["row", "items"]
    let row ←
      match ← required "stack_type" "row" values with
      | .null => pure none
      | .str name => pure (some (← nonempty "stack_type.row" name))
      | _ => err "stack_type.row: expected string or null"
    pure (.mk row (← decodeItems (← array "stack_type.items" (← required "stack_type" "items" values))))

end

private def decodeScheme (value : Json) : Except String WordType.Scheme := do
  let values ← object "scheme" value ["row_variables", "input", "output"]
  let rows ← array "scheme.row_variables" (← required "scheme" "row_variables" values)
  let rec names : List Json → Except String (List String)
    | [] => pure []
    | item :: rest => do
        pure ((← nonempty "scheme.row_variables" =<< str "scheme.row_variables" item) :: (← names rest))
  pure { rowVariables := ← names rows
         input := ← decodeStackType (← required "scheme" "input" values)
         output := ← decodeStackType (← required "scheme" "output" values) }

/-- One source span of a checked atom, as the elaborate adapter reports it:
one-based line and column of a half-open range. -/
structure AtomSpan where
  startLine : Nat
  startColumn : Nat
  stopLine : Nat
  stopColumn : Nat
  deriving BEq, Repr

/-- Spans parallel to a kernel program: one node per atom, and a body per
quotation atom, in the same nesting as the program. -/
inductive SpanTree where
  | atom (span : AtomSpan)
  | quotation (span : AtomSpan) (body : List SpanTree)
  deriving BEq, Repr

private def decodePosition (context : String) (value : Json) : Except String (Nat × Nat) := do
  let values ← object context value ["line", "column"]
  pure (← reqNat context "line" values, ← reqNat context "column" values)

mutual

  private partial def decodeSpanTree (value : Json) : Except String SpanTree := do
    let values ← object "span" value ["start", "end"] ["body"]
    let (startLine, startColumn) ← decodePosition "span.start" (← required "span" "start" values)
    let (stopLine, stopColumn) ← decodePosition "span.end" (← required "span" "end" values)
    let span : AtomSpan := { startLine, startColumn, stopLine, stopColumn }
    match field "body" values with
    | none => pure (.atom span)
    | some body => pure (.quotation span (← decodeSpanTrees (← array "span.body" body)))

  private partial def decodeSpanTrees : List Json → Except String (List SpanTree)
    | [] => pure []
    | item :: rest => do pure ((← decodeSpanTree item) :: (← decodeSpanTrees rest))

end

/-- Whether a span list has exactly the program's shape: one node per atom,
a body for every quotation atom and for no other atom, at every depth. -/
private partial def spansMatch : Firth.Interpreter.Program → List SpanTree → Bool
  | .empty, [] => true
  | .cons (.quotation body) tail, .quotation _ spans :: rest =>
      spansMatch body spans && spansMatch tail rest
  | .cons (.quotation _) _, _ => false
  | .cons _ tail, .atom _ :: rest => spansMatch tail rest
  | _, _ => false

/-- A checked word exactly as the request states it, before lowering. -/
private structure RequestWord where
  name : String
  program : Firth.Interpreter.Program
  spans : Option (List SpanTree)

private def decodeCheckedWord (decls : Firth.Interpreter.Decls) (value : Json) : Except String RequestWord := do
  let values ← object "checked_word" value ["name", "checking_state", "proof_state", "program"]
    ["spans"]
  if (← reqStr "checked_word" "checking_state" values) != "checked" then
    err "checked_word: checking unavailable"
  if (← reqStr "checked_word" "proof_state" values) != "available" then
    err "checked_word: proof unavailable"
  let program ← Firth.ReferenceRun.decodeProgram decls (← required "checked_word" "program" values)
  let spans ← match field "spans" values with
    | none => pure none
    | some value =>
        let spans ← decodeSpanTrees (← array "checked_word.spans" value)
        if !spansMatch program spans then err "checked_word.spans: does not match the program"
        pure (some spans)
  pure { name := ← nonempty "checked_word.name" =<< reqStr "checked_word" "name" values
         program
         spans }

private def decodeErasedType (value : Json) : Except String (String × WordType.Scheme) := do
  let values ← object "erased_word_type" value ["word", "type"]
  pure (← nonempty "erased_word_type.word" =<< reqStr "erased_word_type" "word" values,
        ← decodeScheme (← required "erased_word_type" "type" values))

/-- One decoded `firth.checked-kernel.v1` request. `spans` is parallel to
`words`: the caller's span tree for each word, when it supplied one. -/
structure Request where
  requestId : String
  entry : String
  words : List Lowering.CheckedWord
  spans : List (Option (List SpanTree))
  /-- The types the program declares, in the order the request gives. -/
  decls : Firth.Interpreter.Decls := []
  source : Option Firth.Agent.Elaborate.Request := none

private def pairWords (words : List RequestWord) (types : List (String × WordType.Scheme)) :
    Except String (List Lowering.CheckedWord × List (Option (List SpanTree))) := do
  if words.length != types.length then
    err "erased_word_types does not cover checked_words"
  let mut checked : List Lowering.CheckedWord := []
  let mut spans : List (Option (List SpanTree)) := []
  for word in words do
    match types.find? (fun entry => entry.1 == word.name) with
    | none => throw s!"erased_word_types is missing {word.name}"
    | some (_, scheme) =>
        checked := checked ++ [{ name := word.name, scheme, program := word.program }]
        spans := spans ++ [word.spans]
  pure (checked, spans)

/-- The members of a request and its id, once the envelope is right: the member
names, the id and the versions. -/
private def decodeEnvelope (value : Json) : Except String (List (String × Json) × String) := do
  let values ← object "request" value
    ["request_id", "checked_words", "erased_word_types", "gamma_version", "target_version"]
    ["entry", "source", "types"]
  let requestId ← nonempty "request.request_id" =<< reqStr "request" "request_id" values
  if (← reqStr "request" "gamma_version" values) != gammaVersion then
    err "request: unsupported gamma version"
  if (← reqStr "request" "target_version" values) != targetVersion then
    err "request: unsupported target version"
  pure (values, requestId)

/-- Decodes a `firth.checked-kernel.v1` request. -/
def decodeRequest (value : Json) : Except String Request := do
  let (values, requestId) ← decodeEnvelope value
  let decls ← Firth.Agent.decodeTypesOf "request" (field "types" values)
  let rec decodeWords : List Json → Except String (List RequestWord)
    | [] => pure []
    | item :: rest => do pure ((← decodeCheckedWord decls item) :: (← decodeWords rest))
  let rec decodeTypes : List Json → Except String (List (String × WordType.Scheme))
    | [] => pure []
    | item :: rest => do pure ((← decodeErasedType item) :: (← decodeTypes rest))
  let words ← decodeWords (← array "request.checked_words" (← required "request" "checked_words" values))
  if words.isEmpty then err "request: checked_words is empty"
  let names := words.map (·.name)
  if names.eraseDups.length != names.length then err "request: duplicate checked word"
  let types ← decodeTypes
    (← array "request.erased_word_types" (← required "request" "erased_word_types" values))
  let typeNames := types.map (·.1)
  if typeNames.eraseDups.length != typeNames.length then err "request: duplicate erased word type"
  let (checked, spans) ← pairWords words types
  let entry ← match field "entry" values with
    | some value => nonempty "request.entry" =<< str "request.entry" value
    | none => match words with
      | [word] => pure word.name
      | _ => err "request.entry: required for multiple checked words"
  if !names.any (· == entry) then err s!"request.entry: unknown word {entry}"
  let source : Option Firth.Agent.Elaborate.Request ← match field "source" values with
    | none => pure none
    | some value =>
        let members ← object "source" value ["source_path", "source_text", "language_version"] ["files", "instances"]
        if (← reqStr "source" "language_version" members) != Firth.Agent.Elaborate.languageVersion then
          err "source: unsupported language version"
        let sourcePath ← nonempty "source.source_path" =<< reqStr "source" "source_path" members
        let sourceText ← reqStr "source" "source_text" members
        let files ← Firth.Agent.Elaborate.decodeFiles "source" sourcePath members
        -- The instances the elaboration was asked for by name, without which
        -- the source would elaborate to other words.
        let instances ← match field "instances" members with
          | none => pure []
          | some values => (← array "source.instances" values).mapM (str "source.instances")
        pure (some { requestId, sourcePath, sourceText, files, instances })
  pure { requestId, entry, words := checked, spans, decls, source }

private def quote (value : String) : String := (Json.str value).compress

private def obj (values : List (String × String)) : String :=
  "{" ++ String.intercalate "," (values.map fun (key, value) => quote key ++ ":" ++ value) ++ "}"

private def arr (values : List String) : String :=
  "[" ++ String.intercalate "," values ++ "]"

private def number (value : Nat) : String := toString value

mutual

  private partial def valueJson (decls : Firth.Interpreter.Decls) : Target.Value → String
    | .int value =>
        obj [("kind", quote "int"), ("value", toString value)]
    | .bool value =>
        obj [("kind", quote "bool"), ("value", if value then "true" else "false")]
    | .bytes value =>
        obj [("kind", quote "bytes"), ("value", quote (Digest.toHex value))]
    | .quotation code captures consumed =>
        obj [("kind", quote "quotation"), ("code", codeJson decls code),
             ("captures", arr (valuesJson decls captures)),
             ("consumed", arr (consumed.map (fun flag => if flag then "true" else "false")))]
    | .primitiveValue tag value =>
        obj [("kind", quote "primitive"), ("tag", number tag),
             ("bytes", quote (Digest.toHex value))]
    | .data literal =>
        obj [("kind", quote "literal"), ("literal", (Firth.Agent.literalJson decls literal).compress)]
    | .world _ => obj [("kind", quote "world")]

  private partial def valuesJson (decls : Firth.Interpreter.Decls) : List Target.Value → List String
    | [] => []
    | value :: rest => valueJson decls value :: valuesJson decls rest

  private partial def instructionJson (decls : Firth.Interpreter.Decls) : Target.Instruction → String
    | .pushLiteral value => obj [("op", quote "push-literal"), ("literal", valueJson decls value)]
    | .pushQuote code captures consumed =>
        obj [("op", quote "push-quote"),
             ("quotation", obj [("kind", quote "quotation"), ("code", codeJson decls code),
               ("captures", arr (valuesJson decls captures)),
               ("consumed", arr (consumed.map (fun flag => if flag then "true" else "false")))])]
    | .pushCapture index => obj [("op", quote "push-capture"), ("index", number index)]
    | .dup => obj [("op", quote "dup")]
    | .drop => obj [("op", quote "drop")]
    | .swap => obj [("op", quote "swap")]
    | .pick depth => obj [("op", quote "pick"), ("depth", number depth)]
    | .roll depth => obj [("op", quote "roll"), ("depth", number depth)]
    | .call => obj [("op", quote "call")]
    | .dip => obj [("op", quote "dip")]
    | .compose => obj [("op", quote "compose")]
    | .quote => obj [("op", quote "quote")]
    | .ifThenElse => obj [("op", quote "if")]
    | .callWord name => obj [("op", quote "call-word"), ("name", quote name)]
    | .prim key => obj [("op", quote "prim"), ("primitive", quote key.render)]

  private partial def instructionsJson (decls : Firth.Interpreter.Decls) : List Target.Instruction → List String
    | [] => []
    | instruction :: rest => instructionJson decls instruction :: instructionsJson decls rest

  private partial def codeJson (decls : Firth.Interpreter.Decls) (code : List Target.Instruction) : String :=
    arr (instructionsJson decls code)

end

private def wordJson (decls : Firth.Interpreter.Decls) (word : Target.WordEntry) : String :=
  obj [("name", quote word.name),
       ("erased_word_type", quote word.erasedWordType),
       ("code", codeJson decls word.code),
       ("body_digest", quote (Digest.toHex (Target.bodyDigest word.code))),
       ("kernel_evidence_digest", quote (Digest.toHex word.kernelEvidenceDigest)),
       ("refinement_evidence_digest", quote (Digest.toHex word.refinementEvidenceDigest)),
       ("generation", number word.generation)]

private def pathJson (path : List Nat) : String :=
  arr (path.map number)

private def spanJson (span : AtomSpan) : String :=
  obj [("start", obj [("line", number span.startLine), ("column", number span.startColumn)]),
       ("end", obj [("line", number span.stopLine), ("column", number span.stopColumn)])]

/-- The quotation body a target instruction carries, if any. -/
private def instructionBody : Target.Instruction → Option (List Target.Instruction)
  | .pushQuote code _ _ => some code
  | .pushLiteral (.quotation code _ _) => some code
  | _ => none

/-- The debug metadata §5 asks for: every target instruction, at every depth,
back to the kernel atom it came from. `path` and `kernel_path` are index
lists through enclosing quotation bodies; the two are equal because the §3
table emits one instruction per atom and one `PUSH_QUOTE` body per quotation
body, which `correspond` has already checked. When a source is bound, each
entry also names the source path and the atom's span. -/
private partial def debugEntries (source target : String) (sourcePath : Option String)
    (code : List Target.Instruction) (spans : List SpanTree) (above : List Nat) : List String :=
  (code.zipIdx.flatMap fun (instruction, index) =>
    let path := above ++ [index]
    let node := spans[index]?
    let location := match sourcePath, node with
      | some sourcePath, some (.atom span) | some sourcePath, some (.quotation span _) =>
          [("source_path", quote sourcePath), ("span", spanJson span)]
      | _, _ => []
    let entry := obj ([("word", quote source), ("target_word", quote target),
      ("path", pathJson path), ("kernel_path", pathJson path)] ++ location)
    let nested := match instructionBody instruction with
      | some body =>
          let bodySpans := match node with
            | some (.quotation _ bodySpans) => bodySpans
            | _ => []
          debugEntries source target sourcePath body bodySpans path
      | none => []
    entry :: nested)

/-- What re-elaborating a source envelope binds besides the words: the file
each word was defined in, and the path and digest of each imported file in
load order. Empty without a source. -/
private structure SourceBinding where
  paths : List (String × String) := []
  imported : List (String × String) := []

/-- The verification metadata. A source-bound request binds the root file by
`source_sha256` and each file it imports, in load order, by
`imported_sha256` (`dec.multi-file-imports`). -/
private def verificationJson (source : Option Firth.Agent.Elaborate.Request)
    (imported : List (String × String)) : String :=
  obj [("schema", quote "firth.compiler-verification.v1"),
    ("method", quote "kernel-type-and-linearity-recheck"),
    ("source_bound", if source.isSome then "true" else "false"),
    ("source_sha256", match source with
      | some request => quote (Digest.hexOfString request.sourceText)
      | none => "null"),
    ("imported_sha256", match source with
      | some _ => arr (imported.map fun (path, digest) =>
          obj [("source_path", quote path), ("source_sha256", quote digest)])
      | none => "null"),
    ("gamma_version", quote gammaVersion), ("target_version", quote targetVersion),
    ("refinements", quote "not-checked"),
    ("image_evidence", quote "legacy-content-identifiers-not-authenticated-proofs")]


private def successJson (requestId : String) (decls : Firth.Interpreter.Decls) (entry : Target.WordEntry)
    (sources : List (String × List SpanTree)) (words : List Target.WordEntry)
    (source : Option Firth.Agent.Elaborate.Request) (bound : SourceBinding) : String :=
  let program :=
    obj ([("format_version", number formatVersion), ("entry", quote entry.name)] ++
         (Firth.Agent.typesMember decls).map (fun (name, types) => (name, types.compress)) ++
         [("words", arr (words.map (wordJson decls)))])
  let digests :=
    obj ((sources.zip words).map fun ((source, _), word) =>
      (source, quote (Digest.toHex (Target.bodyDigest word.code))))
  let debug := arr ((sources.zip words).flatMap fun ((name, spans), word) =>
    let path := source.map fun request =>
      ((bound.paths.find? (·.1 == name)).map (·.2)).getD request.sourcePath
    debugEntries name word.name path word.code spans [])
  obj [("request_id", quote requestId), ("status", quote "success"),
       ("target_program", program), ("word_digests", digests),
       ("debug_locations", debug), ("verification", verificationJson source bound.imported)]

private def failureJson (requestId : String) (error : Lowering.CompileError) : String :=
  obj [("request_id", quote requestId), ("status", quote "failure"),
       ("compile_error", obj [("code", quote error.code), ("word", quote error.word),
         ("message", quote error.message)])]

/-- Re-elaborates exact source bytes without opening the diagnostic path.
This binds all bodies and types, including unused words, to what was actually
checked. A matching hash or public checking marker cannot substitute for it.
The source envelope's `files`, the files the root imports, are re-elaborated
with it, so a word from any file of the program is bound the same way.

Returns the span tree of every request word in request order, taken from the
re-elaboration. A caller-supplied span tree must agree with it exactly. Without
a source there is nothing to attribute a span to, so every word gets none. -/
private def verifySource (request : Request) : Except String (List (List SpanTree) × SourceBinding) := do
  match request.source with
  | none => pure (request.words.map fun _ => [], {})
  | some source =>
      let files := arr (source.files.map fun file =>
        obj [("source_path", quote file.path), ("source_text", quote file.text)])
      let input := obj [("request_id", quote request.requestId),
        ("source_path", quote source.sourcePath), ("source_text", quote source.sourceText),
        ("files", files), ("instances", arr (source.instances.map quote)),
        ("language_version", quote Firth.Agent.Elaborate.languageVersion),
        ("gamma_version", quote gammaVersion)]
      let response ← Firth.Agent.Elaborate.runRequest input
      let json ← Json.parse response
      let values ← fields "source elaboration" json
      if (← reqStr "source elaboration" "status" values) != "success" then
        err "source: elaboration failed; no source-bound artefact may be compiled"
      let checked ← required "source elaboration" "checked_words" values
      let types ← required "source elaboration" "erased_word_types" values
      let expected ← decodeRequest (← Json.parse (obj ((match field "types" values with
          | some types => [("types", types.compress)]
          | none => []) ++ [
        ("request_id", quote request.requestId), ("entry", quote request.entry),
        ("checked_words", checked.compress), ("erased_word_types", types.compress),
        ("gamma_version", quote gammaVersion), ("target_version", quote targetVersion)])))
      if expected.decls.sorted != request.decls.sorted then
        err "source: declared types mismatch"
      if expected.words.length != request.words.length then
        err "source: checked dictionary mismatch"
      let mut spans : List (List SpanTree) := []
      for (word, supplied) in request.words.zip request.spans do
        match (expected.words.zip expected.spans).find? (·.1.name == word.name) with
        | some (expectedWord, expectedSpans) =>
            if word != expectedWord then err s!"source: body/type mismatch for {word.name}"
            let expectedSpans := expectedSpans.getD []
            if let some supplied := supplied then
              if supplied != expectedSpans then err s!"source: span mismatch for {word.name}"
            spans := spans ++ [expectedSpans]
        | none => err s!"source: word not elaborated: {word.name}"
      -- Each file of the program in load order, the root last, with its words.
      let mut binding : SourceBinding := {}
      for entry in ← array "source elaboration.sources" (← required "source elaboration" "sources" values) do
        let members ← fields "source elaboration.sources" entry
        let path ← reqStr "source elaboration.sources" "source_path" members
        let digest ← reqStr "source elaboration.sources" "source_sha256" members
        for word in ← array "source elaboration.sources.words" (← required "source elaboration.sources" "words" members) do
          binding := { binding with paths := binding.paths ++ [(← str "source elaboration.sources.words" word, path)] }
        if path != source.sourcePath then
          binding := { binding with imported := binding.imported ++ [(path, digest)] }
      pure (spans, binding)

/-- Checks the §3 correspondence structurally: one instruction per atom, and
the body of a quotation atom against the body of its `PUSH_QUOTE`, at every
depth. Any mismatch is an internal error, never a response. -/
private partial def correspond (program : Firth.Interpreter.Program)
    (code : List Target.Instruction) (word : String) : Except String Unit :=
  match program, code with
  | .empty, [] => pure ()
  | .cons (.quotation body) tail, .pushQuote inner _ _ :: rest => do
      correspond body inner word
      correspond tail rest word
  | .cons (.quotation _) _, _ =>
      err s!"internal: {word} lowered a quotation atom to something other than a quotation"
  | .cons _ _, .pushQuote .. :: _ =>
      err s!"internal: {word} lowered a plain atom to a quotation"
  | .cons _ tail, _ :: rest => correspond tail rest word
  | _, _ => err s!"internal: {word} lowered a different number of instructions than atoms"

/-- Compiles one decoded request.

The entry is a source word name, not a target name or a position. Multiword
requests must select it explicitly. A single-word request may omit it for
backwards compatibility because its entry is unambiguous.

`compileWords` is the compiler. A test gives another one, to see the report of
a word that only a fault of the toolchain lets through to the kernel check. -/
def compileRequest (request : Request)
    (compileWords : List Lowering.CheckedWord → Firth.Interpreter.Decls →
      Except Lowering.CompileError (List Target.WordEntry) := fun words decls => Lowering.compileWords words decls) :
    Except String String := do
  let (spans, bound) ← verifySource request
  match compileWords request.words request.decls with
  | .error error => pure (failureJson request.requestId error)
  | .ok entries =>
      if entries.length != request.words.length then
        err "internal: compiled word count does not match the request"
      else
        for (word, entry) in request.words.zip entries do
          correspond word.program entry.code entry.name
        match (request.words.zip entries).find? (fun pair => pair.1.name == request.entry) with
        | none => err s!"request.entry: unknown word {request.entry}"
        | some (_, entry) =>
            -- A bound on the whole program names the entry, having no one
            -- word to name.
            if let some detail := Target.imageViolation entries request.decls then
              return failureJson request.requestId (.targetBoundExceeded request.entry detail)
            pure (successJson request.requestId request.decls.sorted entry
              ((request.words.map (·.name)).zip spans) entries request.source bound)

private def validateJsonMembers (input : String) : Except String Unit :=
  match Firth.Agent.rejectDuplicateMembers input with
  | .ok () => pure ()
  | .error .duplicate => err "duplicate JSON member"
  | .error .malformed => err "malformed JSON"

/-- The first type a kernel program in a request names, as a primitive's key
or as the element type of a literal, that nests too deep for the VM to read. No
reader takes such a spelling, so it is looked for before the program is decoded:
otherwise the report would be of an unknown primitive or a malformed literal. -/
private partial def tooDeepType? (json : Json) : Option String :=
  let member (json : Json) (name : String) : Option Json := (json.getObjVal? name).toOption
  let spelled (json : Json) (name : String) (tooDeep : String → Bool) : Option String := do
    let .str spelling ← member json name | none
    if tooDeep spelling then some spelling else none
  let nested := Firth.Interpreter.DataType.tooDeep
  -- The type a literal states. What it holds is data, and may say anything.
  let literal (json : Json) := (spelled json "element" nested).or (spelled json "name" (nested s!"@{·}"))
  match json with
  | .arr atoms => atoms.findSome? tooDeepType?
  | json => match member json "kind" with
    | some (.str "prim") => spelled json "name" Firth.Interpreter.PrimKey.tooDeep
    | some (.str "lit") => (member json "value").bind literal
    | some (.str "literal") => (member json "literal").bind literal
    | some (.str "push") => (member json "value").bind tooDeepType?
    | some (.str "quotation") => (member json "body").bind tooDeepType?
    | _ => none

/-- `firth.compile.type-too-deep` for a request whose envelope is right, with
the word that holds the type. -/
private def tooDeepRequest? (json : Json) (requestId : String) : Option String := do
  let .arr words ← (json.getObjVal? "checked_words").toOption | none
  words.findSome? fun word => do
    let .str name ← (word.getObjVal? "name").toOption | none
    let type ← tooDeepType? (← (word.getObjVal? "program").toOption)
    some (failureJson requestId (.typeTooDeep name type))

/-- The whole adapter: request bytes in, response bytes out. -/
def runRequest (input : String) : Except String String := do
  validateJsonMembers input
  let json ← match Json.parse input with
    | .ok value => pure value
    | .error error => err s!"malformed JSON: {error}"
  let (_, requestId) ← decodeEnvelope json
  match tooDeepRequest? json requestId with
  | some response => pure response
  | none => compileRequest (← decodeRequest json)

/-- Renders a refusal in the same shape the reference-run adapter uses. -/
def errorJson (message : String) : String :=
  obj [("status", quote "error"), ("error", quote message)]

/-- The executable entry point: one request on stdin, one response on stdout. -/
def main (args : List String) : IO Unit := do
  if !args.isEmpty then throw <| IO.userError "firthCompile accepts stdin JSON only"
  let input ← (← IO.getStdin).readToEnd
  match runRequest input with
  | .ok value => IO.println value
  | .error error =>
      IO.eprintln (errorJson error)
      throw <| IO.userError error

end Firth.Compiler.Compile
