import Lean.Data.Json
import agent.Firth.Agent.ElaboratorDiagnostics
import agent.Firth.Agent.JsonMembers
import agent.Firth.Agent.DataJson
import agent.Firth.Agent.WorldJson
import compiler.Firth.Digest

/-!
The `firth.elaborate.v1` adapter: one `firth.source.v1` request in, one
`firth.elaboration.v1` response out, as pinned by
`tools/loop/mvp_agent_manifest.toml`.

This is the entry point the MVP gate elaborates an application through. Its
output is shaped to be joined, not reconstructed: `checked_words` and
`erased_word_types` are byte-compatible with the `firth.checked-kernel.v1`
request the compile adapter accepts, and `kernel_programs` carries the
programs the reference-run request needs. The gate therefore hands one
adapter's output to the next rather than building records of its own, which is
where drift between two hand-written encoders would otherwise creep in.

Failure emits the versioned diagnostic envelopes of
`dec.agent-diagnostic-envelope` through `Firth.Agent.elaboratePipeline`, which
already sorts them. Nothing here prints a Lean representation.

The manifest's `[gamma]` primitives are resolved into the elaborator's
environments, so a source using `prim +` or `prim io.write-out` elaborates.
-/

namespace Firth.Agent.Elaborate

open Lean
open Firth.Elaborator
open Firth.Elaborator.StackEffect

/-- The language version this adapter speaks. -/
def languageVersion : String := "0.1"

/-- The `Gamma` version this adapter speaks. -/
def gammaVersion : String := "0.15"

private def err (message : String) : Except String α := .error message

private def fields (context : String) : Json → Except String (List (String × Json))
  | .obj values => pure values.toList
  | _ => err s!"{context}: expected object"

private def field (name : String) : List (String × Json) → Option Json
  | [] => none
  | (key, value) :: rest => if key == name then some value else field name rest

private def object (context : String) (value : Json) (allowed : List String) :
    Except String (List (String × Json)) := do
  let values ← fields context value
  if values.any (fun (key, _) => !allowed.any (· == key)) then
    err s!"{context}: unknown member"
  else if allowed.any (fun key => (field key values).isNone) then
    err s!"{context}: missing member"
  else pure values

private def reqStr (context name : String) (values : List (String × Json)) :
    Except String String :=
  match field name values with
  | some (.str value) => pure value
  | some _ => err s!"{context}.{name}: expected string"
  | none => err s!"{context}: missing {name}"

private def nonempty (context value : String) : Except String String :=
  if value.isEmpty then err s!"{context}: empty string" else pure value

/-- One decoded `firth.source.v1` request. `files` are the program's other
files, which the root file imports (`dec.multi-file-imports`). -/
structure Request where
  requestId : String
  sourcePath : String
  sourceText : String
  files : List Source := []
  /-- Instances of the program's generic words to check and return whether or
  not a word calls them (`dec.generic-words`), as `map[Int,Bool]`: how the
  exporter reaches a library's. -/
  instances : List String := []
  /-- What the loader says of the standard library, for the messages of import
  errors (`dec.standard-library-imports`). -/
  library : Library := {}

/-- Decodes the optional `library` member: `files`, the library's files, and
`reached`, the paths under the source root that are files of it. -/
private def decodeLibrary (values : List (String × Json)) : Except String Library := do
  let context := "request.library"
  let some value := field "library" values | pure {}
  let libraryPath (path : String) : Except String String :=
    if inLibrary path && normalisedPath path then pure path
    else err s!"{context}: {path} is not the path of a standard library file"
  let items (name : String) (members : List (String × Json)) : Except String (List Json) :=
    match field name members with
    | some (.arr items) => pure items.toList
    | _ => err s!"{context}.{name}: expected array"
  let members ← object context value ["files", "reached"]
  pure { files := ← (← items "files" members).mapM fun
           | .str path => libraryPath path
           | _ => err s!"{context}.files: expected strings"
         reached := ← (← items "reached" members).mapM fun item => do
           let entry ← object s!"{context}.reached" item ["source_path", "library_path"]
           pure (← reqStr s!"{context}.reached" "source_path" entry,
             ← libraryPath (← reqStr s!"{context}.reached" "library_path" entry)) }

/-- Decodes the optional `files` member of a source envelope: an array of
`{source_path, source_text}`, each path normalised relative to the source
root or that of a standard library file (`std:`), none repeated and none the
root file's own `rootPath`. When it names any file, `rootPath` must be
normalised too, since imports resolve against it. -/
def decodeFiles (context rootPath : String) (values : List (String × Json)) :
    Except String (List Source) := do
  match field "files" values with
  | none => pure []
  | some (.arr items) =>
      if !items.isEmpty && !normalisedPath rootPath then
        err s!"{context}.source_path: {rootPath} is not a normalised relative .firth path"
      let mut files : List Source := []
      for item in items.toList do
        let members ← object s!"{context}.files" item ["source_path", "source_text"]
        let path ← reqStr s!"{context}.files" "source_path" members
        if !normalisedPath path then
          err s!"{context}.files: {path} is not a normalised relative .firth path"
        if path == rootPath || files.any (·.path == path) then
          err s!"{context}.files: duplicate source path {path}"
        files := files ++ [{ path, text := ← reqStr s!"{context}.files" "source_text" members }]
      pure files
  | some _ => err s!"{context}.files: expected array"

/-- Decodes a `firth.source.v1` request. -/
def decodeRequest (value : Json) : Except String Request := do
  let values ← fields "request" value
  let required := ["request_id", "source_path", "source_text", "language_version", "gamma_version"]
  if values.any (fun (key, _) => !(required ++ ["files", "instances", "library"]).contains key) then
    err "request: unknown member"
  if required.any (fun key => (field key values).isNone) then
    err "request: missing member"
  if (← reqStr "request" "language_version" values) != languageVersion then
    err "request: unsupported language version"
  if (← reqStr "request" "gamma_version" values) != gammaVersion then
    err "request: unsupported gamma version"
  let sourcePath ← nonempty "request.source_path" =<< reqStr "request" "source_path" values
  pure { requestId := ← nonempty "request.request_id" =<< reqStr "request" "request_id" values
         sourcePath
         sourceText := ← reqStr "request" "source_text" values
         files := ← decodeFiles "request" sourcePath values
         library := ← decodeLibrary values
         instances := ← match field "instances" values with
           | none => pure []
           | some (.arr items) => items.toList.mapM fun
               | .str name => pure name
               | _ => err "request.instances: expected strings"
           | some _ => err "request.instances: expected array" }

private def surfaceUsage : Firth.Interpreter.Usage → AUsage
  | .many => .many
  | .linear => .linear

def surfaceData (usage : AUsage) : Firth.Interpreter.DataType → AType
  | .int => .con "Int" [] usage
  | .bool => .con "Bool" [] usage
  | .unit => .con "Unit" [] usage
  | .text => .con "Text" [] usage
  | .seq element => .seq (surfaceData .many element) usage
  | .named name => .con name [] usage

/-- The checker's type for a base type of the kernel. A declared type has its
canonical name, its arguments being part of it. -/
def surfaceBase (usage : AUsage) : Firth.Interpreter.BaseType → AType
  | .data type => surfaceData usage type
  | .world => .con "World" [] usage

mutual
  /-- A kernel stack type in surface terms. -/
  private partial def surfaceStack : Firth.Interpreter.StackType → AStack
    | .row name => .row (.rigid name)
    | .snoc rest value => .snoc (surfaceStack rest) (surfaceValue value)

  private partial def surfaceValue : Firth.Interpreter.ValueType → AType
    | .base type usage => surfaceBase (surfaceUsage usage) type
    | .quotation input output usage =>
        .quotation (surfaceStack input) (surfaceStack output) (surfaceUsage usage)
end

private def erasureUsage : Firth.Interpreter.Usage → Usage
  | .many => .many
  | .linear => .linear

/-- The ownership class of each value on a kernel stack type, top first: the
order the erasure reads a signature in, as `Pipeline` gives it a word's. -/
private def stackUsages : Firth.Interpreter.StackType → List Usage
  | .row _ => []
  | .snoc rest (.base _ usage) | .snoc rest (.quotation _ _ usage) =>
      erasureUsage usage :: stackUsages rest

/-- The kernel primitive a surface primitive names, as `standardGamma` defines
it, or a family's at the marker that stands for its type parameter.
`surfacePrimitives` is the one table all hosts read, and `genericPrimitives`
adds the families. -/
private def kernelSpec (name : String) : Option Firth.Interpreter.PrimitiveSpec :=
  if genericPrimitives.any (·.1 == name) then genericSpec? name
  else (Firth.Interpreter.standardGamma []).primitive (.ofSurface name)

/-- The row a kernel stack type sits on. -/
private def stackRow : Firth.Interpreter.StackType → String
  | .row name => name
  | .snoc rest _ => stackRow rest

/-- The manifest's `[gamma.primitive]` table, as the elaborator's erasure
signature: the ownership classes, and whether the rest of the stack is kept. -/
def gammaErasure : EffectEnv :=
  { primitive := fun name => (kernelSpec name).map fun spec =>
      { input := stackUsages spec.input, output := stackUsages spec.output
        rowPreserving := stackRow spec.input == stackRow spec.output } }

private def specScheme (spec : Firth.Interpreter.PrimitiveSpec) : Scheme :=
  { rowVariables := ["ρ"]
    input := surfaceStack spec.input
    output := surfaceStack spec.output }

/-- The same table as a typing scheme, read from `standardGamma` for every
surface primitive. A stack effect may declare only the types `sourceTypeTable`
gives, which the tests check are exactly the `sourceTypes`. -/
def gammaTyping : Env :=
  { typeInfo := some sourceTypeTable
    literal := defaultLiteralType
    primitive := fun name => if genericPrimitives.any (·.1 == name) then genericScheme? name
      else (kernelSpec name).map specScheme }

/-- `gammaTyping` for a kernel program, which may also name a key no source
name stands for, by its spelling (`seq.at[Text]`). The compiler rechecks
kernel programs with it, so it types every key of `standardGamma`, and a
literal, at the types the program declares. -/
def kernelTyping (decls : Firth.Interpreter.Decls) : Env :=
  { gammaTyping with
    literal := literalTypeUnder decls
    primitive := fun name => (gammaTyping.primitive name).orElse fun _ =>
      ((Firth.Interpreter.PrimKey.parse name).bind
        (Firth.Interpreter.standardGamma decls).primitive).map specScheme }

/-- A `find?` by key succeeds exactly when the key is listed. -/
private theorem find?_key_isSome {β : Type} (table : List (String × β)) (name : String) :
    (table.find? (·.1 == name)).isSome = (table.map (·.1)).contains name := by
  rw [Bool.eq_iff_iff]
  simp [List.find?_isSome]

/-- Every surface primitive's key has a `standardGamma` entry. -/
private theorem surface_primitives_specified :
    ∀ entry ∈ Firth.Interpreter.surfacePrimitives,
      ((Firth.Interpreter.standardGamma []).primitive entry.2).isSome = true := by
  decide

/-- So has every family, at the marker. -/
private theorem generic_primitives_specified :
    ∀ entry ∈ genericPrimitives, (genericSpec? entry.1).isSome = true := by
  decide

private theorem generic_isSome {name : String} (h : genericPrimitives.any (·.1 == name) = true) :
    (genericSpec? name).isSome = true := by
  obtain ⟨entry, member, same⟩ := List.any_eq_true.mp h
  exact eq_of_beq same ▸ generic_primitives_specified entry member

private theorem kernelSpec_isSome (name : String) :
    (kernelSpec name).isSome = languagePrimitives.contains name := by
  unfold kernelSpec languagePrimitives
  rw [List.contains_append]
  split
  · rename_i family
    rw [generic_isSome family]
    obtain ⟨entry, member, same⟩ := List.any_eq_true.mp family
    symm
    rw [Bool.or_eq_true]
    by_cases listed : (Firth.Interpreter.surfacePrimitives.map (·.1)).contains name = true
    · exact .inl listed
    · refine .inr (List.contains_iff_mem.mpr (List.mem_filter.mpr ⟨List.mem_map.mpr ⟨entry, member, eq_of_beq same⟩, ?_⟩))
      simpa using listed
  · rename_i family
    have absent : ((genericPrimitives.map (·.1)).filter
        fun name => !(Firth.Interpreter.surfacePrimitives.map (·.1)).contains name).contains name = false := by
      rw [Bool.eq_false_iff]
      intro h
      obtain ⟨entry, member, same⟩ := List.mem_map.mp (List.mem_filter.mp (List.contains_iff_mem.mp h)).1
      exact family (List.any_eq_true.mpr ⟨entry, member, beq_iff_eq.mpr same⟩)
    rw [absent, Bool.or_false, ← find?_key_isSome]
    unfold Firth.Interpreter.PrimKey.ofSurface
    cases found : Firth.Interpreter.surfacePrimitives.find? (·.1 == name) with
    | none => rfl
    | some entry =>
        simpa using surface_primitives_specified entry (List.mem_of_find?_eq_some found)

/-- `gammaTyping` gives a signature to exactly the `languagePrimitives`, the
list checker hints print, for every name. A primitive special-cased in
`gammaTyping` instead of added to `surfacePrimitives` or `genericPrimitives`
breaks this theorem. -/
theorem gammaTyping_primitive_isSome (name : String) :
    (gammaTyping.primitive name).isSome = languagePrimitives.contains name := by
  rw [← kernelSpec_isSome]
  unfold gammaTyping kernelSpec
  dsimp only
  split
  · exact Option.isSome_map
  · exact Option.isSome_map

/-- The same for `gammaErasure`. -/
theorem gammaErasure_primitive_isSome (name : String) :
    (gammaErasure.primitive name).isSome = languagePrimitives.contains name := by
  rw [← kernelSpec_isSome]
  exact Option.isSome_map

/- Each family has a signature in both, though `Γ` has no key of its name:
`PrimKey.ofSurface` gives a name without a type. -/
#guard ["=", "seq.empty", "seq.len", "seq.at", "seq.set", "seq.push", "seq.slice", "seq.concat"].all fun name =>
  ((gammaTyping.primitive name).any (!·.typeVariables.isEmpty)) && (gammaErasure.primitive name).isSome

private def quote (value : String) : String := (Json.str value).compress

private def obj (values : List (String × String)) : String :=
  "{" ++ String.intercalate "," (values.map fun (key, value) => quote key ++ ":" ++ value) ++ "}"

private def arr (values : List String) : String :=
  "[" ++ String.intercalate "," values ++ "]"

private def number (value : Nat) : String := toString value

mutual

  private def programJson : Firth.Interpreter.Program → String
    | .empty => arr []
    | .cons head tail => arr (atomJson head :: atomsJson tail)

  private def atomsJson : Firth.Interpreter.Program → List String
    | .empty => []
    | .cons head tail => atomJson head :: atomsJson tail

  private def atomJson : Firth.Interpreter.Atom → String
    | .lit value => obj [("kind", quote "lit"), ("value", (Firth.Agent.literalJson [] value).compress)]
    | .push value => obj [("kind", quote "push"), ("value", valueJson value)]
    | .quotation body => obj [("kind", quote "quotation"), ("body", programJson body)]
    | .dup => obj [("kind", quote "dup")]
    | .drop => obj [("kind", quote "drop")]
    | .swap => obj [("kind", quote "swap")]
    | .pick depth => obj [("kind", quote "pick"), ("depth", number depth)]
    | .roll depth => obj [("kind", quote "roll"), ("depth", number depth)]
    | .dip => obj [("kind", quote "dip")]
    | .call => obj [("kind", quote "call")]
    | .compose => obj [("kind", quote "compose")]
    | .quote => obj [("kind", quote "quote")]
    | .ifThenElse => obj [("kind", quote "if")]
    | .word name => obj [("kind", quote "word"), ("name", quote name)]
    | .prim key => obj [("kind", quote "prim"), ("name", quote key.render)]

  private def valueJson : Firth.Interpreter.Value → String
    | .literal value => obj [("kind", quote "literal"), ("literal", (Firth.Agent.literalJson [] value).compress)]
    | .quotation body usage =>
        obj [("kind", quote "quotation"), ("body", programJson body),
             ("usage", quote (match usage with | .many => "many" | .linear => "linear"))]
    | .world state => obj [("kind", quote "world"), ("state", (Firth.Agent.worldJson state).compress)]

end

/-- The kernel program of a located kernel sequence, in source order. -/
private def kernelProgram (program : KernelProgram) : Firth.Interpreter.Program :=
  program.foldr (fun located rest => .cons located.atom rest) .empty

private def usageJson : AUsage → Except String String
  | .many => pure (quote "many")
  | .linear => pure (quote "linear")
  | .mvar _ | .typeVar _ | .param _ => err "unresolved usage variable"
  | .meet left right => do
      -- `usageMeet` is linear unless both sides are many, so a meet is
      -- resolvable exactly when neither side is still a variable.
      match ← usageJson left, ← usageJson right with
      | a, b => pure (if a == quote "many" && b == quote "many" then quote "many" else quote "linear")

mutual

  /-- A type constructor is written as a `base` type with its canonical spelling,
  which every word type has for it (`dec.declared-data` section 3). -/
  private partial def typeJson : AType → Except String String
    | type@(.con _ _ usage) => do
        let some name := canonicalType type
          | err s!"no target type for {renderType type}"
        pure (obj [("kind", quote "base"), ("name", quote name), ("usage", ← usageJson usage)])
    | .quotation input output usage => do
        pure (obj [("kind", quote "quotation"), ("input", ← stackJson input),
                   ("output", ← stackJson output), ("usage", ← usageJson usage)])
    | .mvar _ _ | .var _ => err "unresolved type variable"

  /-- Flattens the `snoc` spine into bottom-to-top order, which is the order
  the canonical target grammar writes stack items in. -/
  private partial def stackItems : AStack → Except String (Option String × List String)
    | .empty => pure (none, [])
    | .row (.rigid name) => pure (some name, [])
    | .row (.mvar _) => err "unresolved row variable"
    | .snoc rest value => do
        let (row, items) ← stackItems rest
        pure (row, items ++ [← typeJson value])

  private partial def stackJson (stack : AStack) : Except String String := do
    let (row, items) ← stackItems stack
    pure (obj [("row", match row with | none => "null" | some name => quote name),
               ("items", arr items)])

end

private def schemeJson (scheme : Scheme) : Except String String := do
  pure (obj [("row_variables", arr (scheme.rowVariables.map quote)),
             ("input", ← stackJson scheme.input),
             ("output", ← stackJson scheme.output)])

private def spanJson (span : Span) : String :=
  obj [("start", obj [("line", number span.start.line), ("column", number span.start.column)]),
       ("end", obj [("line", number span.stop.line), ("column", number span.stop.column)])]

/-- One span per atom, with a `body` for every quotation atom, in exactly the
program's nesting. The compiler validates this shape against the program and
reports the spans in its debug metadata for source-bound requests. -/
private partial def spanTreeJson (located : LocatedKernel) : String :=
  match located.atom with
  | .quotation _ =>
      obj [("start", obj [("line", number located.span.start.line),
              ("column", number located.span.start.column)]),
           ("end", obj [("line", number located.span.stop.line),
              ("column", number located.span.stop.column)]),
           ("body", arr (located.children.map spanTreeJson))]
  | _ => spanJson located.span

private def spansJson (program : KernelProgram) : String :=
  arr (program.map spanTreeJson)

/-- A word's lint warnings. The range is in the word's own file, so each
warning names that file's path, as a diagnostic does. -/
private def warningsJson (source : Source) (word : CheckedWord) : List String :=
  word.warnings.map fun warning =>
    obj <| [("word", quote word.name), ("code", quote warning.code),
         ("source_path", quote source.path), ("range", spanJson warning.span)] ++
      -- For a local that hides a word: the word, and where it is defined.
      (warning.hides.map fun hides => ("hides", obj [("local", quote hides.localName), ("word", quote hides.word),
        ("source_path", quote (hides.source.getD source.path)), ("line", toString hides.line)])).toList

/-- Renders a successful elaboration.

`checked_words` carries legacy compatibility markers, not transferable proof.
Its entries can be passed verbatim to the compile and reference-run adapters.
The compiler independently rechecks them; source-backed callers also pass the
original source envelope to bind these entries by fresh re-elaboration. Each
entry also carries `spans`, the source span of every atom, so the compiler can
attribute its debug metadata to source positions. Each `warnings` entry
carries `word`, `code`, `source_path` (the word's own file) and `range`.

A name that a file keeps to itself has the file's mark in every member
(`dec.private-names`). `names` of each `sources` entry has every name the file
declares, each with its `kind`: `word`, `generic`, `record`, `variant` or
`operation`. What a name is, and whose, is asked there.

A generic word is not in `checked_words`: its instances are, under names such
as `map[Int,Bool]`. When the program has generic words, `generic_words` lists
them, each with its file and its instances' names, and their warnings are in
`warnings`. `types` has the declarations of the types the program reaches,
one for each choice of arguments, and is left out when there are none. -/
def successJson (request : Request) (programs : List (Source × CheckedProgram)) :
    Except String String := do
  let mut checked : List String := []
  let mut erased : List String := []
  let mut kernels : List String := []
  let mut warnings : List String := []
  for (source, word) in programs.flatMap fun (source, program) => program.words.map (source, ·) do
    let body := kernelProgram word.program
    checked := checked ++ [obj [("name", quote word.name),
      ("checking_state", quote "checked"), ("proof_state", quote "available"),
      ("program", programJson body), ("spans", spansJson word.program)]]
    erased := erased ++ [obj [("word", quote word.name), ("type", ← schemeJson word.scheme)]]
    kernels := kernels ++ [obj [("word", quote word.name), ("program", programJson body)]]
    warnings := warnings ++ warningsJson source word
  let generic := programs.flatMap fun (source, program) => program.generic.map fun word =>
    (source, word, (program.words.filter (sourceWordOf ·.name == word.name)).map (·.name))
  for (source, word, _) in generic do
    warnings := warnings ++ warningsJson source word
  -- Each file of the program in load order, the root last, with the words
  -- it defines (the compile adapter attributes debug locations to them), and
  -- every name it declares with what it is (`ownNames`).
  let sources := programs.map fun (source, program) =>
    obj ([("source_path", quote source.path),
         ("source_sha256", quote (Firth.Compiler.Digest.hexOfString source.text)),
         ("words", arr (program.words.map (quote ·.name))),
         ("names", arr (program.names.map fun (name, kind) => obj [("name", quote name), ("kind", quote kind.text)]))])
  let types := programs.flatMap (·.2.instances)
  pure (obj ([("request_id", quote request.requestId), ("status", quote "success"),
             ("checked_words", arr checked), ("erased_word_types", arr erased),
             ("kernel_programs", arr kernels), ("warnings", arr warnings),
             ("sources", arr sources)] ++
    -- As the compile and reference requests take them (`dec.declared-data`).
    (Firth.Agent.typesMember types).map (fun (name, value) => (name, value.compress)) ++
    if generic.isEmpty then [] else [("generic_words", arr (generic.map fun (source, word, instances) =>
      obj [("word", quote word.name), ("source_path", quote source.path),
           ("instances", arr (instances.map quote))]))]))

private def failureJson (request : Request) (diagnostics : List Envelope) : String :=
  obj [("request_id", quote request.requestId), ("status", quote "failure"),
       ("diagnostics", arr (diagnostics.map encode))]

private def validateJsonMembers (input : String) : Except String Unit :=
  match Firth.Agent.rejectDuplicateMembers input with
  | .ok () => pure ()
  | .error .duplicate => err "duplicate JSON member"
  | .error .malformed => err "malformed JSON"

/-- The whole adapter: request bytes in, response bytes out. -/
def runRequest (input : String) : Except String String := do
  validateJsonMembers input
  let json ← match Json.parse input with
    | .ok value => pure value
    | .error error => err s!"malformed JSON: {error}"
  let request ← decodeRequest json
  let context : EmissionContext :=
    { payloadId := request.requestId ++ ".elaborate"
      requestId := request.requestId
      source := .path request.sourcePath }
  let config : PipelineConfig :=
    { erasureEnv := gammaErasure
      typingEnv := gammaTyping
      requestId := request.requestId
      sourcePath := request.sourcePath }
  let instances ← request.instances.mapM fun name => match readInstanceName name with
    | some wanted => pure wanted
    | none => err s!"request.instances: {name} is not the name of an instance"
  match elaborateSources context { path := request.sourcePath, text := request.sourceText }
      request.files config instances request.library with
  | .ok programs =>
      -- One that names no generic word, not all its arguments, or a type the
      -- word cannot be used at (`monomorphise` passes these over).
      for (name, word, types, usages) in request.instances.zip instances do
        -- An instance is asked for by the names the root writes, and what was
        -- made has to be that one, not one that is written the same.
        let made : Option CheckedWord := do
          guard !isPrivateName name
          let (word, types, usages) ← wantedInstance (programs.map (·.2.names)) word types usages
          let key ← instanceName word types usages
          programs.findSome? fun (_, program) => program.words.find? (·.name == key)
        if made.isNone then
          err s!"request.instances: no generic word has the instance {name}: check the word's name, and that it can be used at each type"
      successJson request programs
  | .error diagnostics => pure (failureJson request diagnostics)

/-- Renders a refusal in the same shape the other adapters use. -/
def errorJson (message : String) : String :=
  obj [("status", quote "error"), ("error", quote message)]

/-- The executable entry point: one request on stdin, one response on stdout. -/
def main (args : List String) : IO Unit := do
  if !args.isEmpty then throw <| IO.userError "firthElaborate accepts stdin JSON only"
  let input ← (← IO.getStdin).readToEnd
  match runRequest input with
  | .ok value => IO.println value
  | .error error =>
      IO.eprintln (errorJson error)
      throw <| IO.userError error

end Firth.Agent.Elaborate
