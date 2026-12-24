import Lean.Data.Json
import compiler.Firth.Compile
import agent.Firth.Agent.Sources

/-!
Exporting a Firth source's erased kernel programs as a Lean module.

A proof about a Firth word has to be about the program the VM runs, not about
a hand-written model of it. This file turns one source file into a Lean module
that defines, for every word, the kernel `Program` the elaborator checked and
the compiler lowered, next to the `body_digest` the compiler put in the image.

The pipeline is the one the compile adapter's source binding already uses:
elaborate the source (`Firth.Agent.Elaborate.runRequest`), decode the checked
dictionary with the compile adapter's own decoder, and pass it through
`Lowering.compileWords`, which rechecks every body's type and ownership. A
source that fails any of those steps exports nothing.

Two checks keep the module honest after it is checked in:

* `tools/loop/update_kernel_exports.py --check` regenerates every module from
  its source and fails on any difference, so an edit to a source, to the
  elaborator or to erasure cannot leave a stale export behind.
* `FirthExportsTest` lowers each exported `body` again with `Lowering.bodyDigest`
  and fails unless it hashes to the recorded `bodyDigest`, so the Lean term
  itself, not only its text, is bound to the image's digest.

A program that declares types is exported with them: `types`, and `gamma`, the
registry they give, so that a proof can only be stated over what the program
declares (`dec.proofs-over-declared-types`).

The module states nothing about the program. It is the input to proofs, not a
proof.
-/

namespace Firth.Compiler.ExportLean
open Lean (Json)
open Firth.Interpreter

private def err (message : String) : Except String α := .error message

private def quote (value : String) : String := (Json.str value).compress

/-- A Lean term for an integer, parenthesised when negative so it can stand as
an argument. -/
private def intTerm (value : Int) : String :=
  if value < 0 then s!"({value})" else toString value

private def listTerm (items : List String) : String :=
  "[" ++ ", ".intercalate items ++ "]"

/-- The last part of an enumeration constructor's name. -/
private def constructor [Repr α] (value : α) : String :=
  "." ++ (reprStr value |>.splitOn ".").getLastD ""

private def dataTypeTerm : DataType → String
  | .seq element => s!"(.seq {dataTypeTerm element})"
  | .named name => s!"(.named {quote name})"
  | base => constructor base

private partial def literalTerm : Literal → String
  | .int value => s!"(.int {intTerm value})"
  | .bool value => s!"(.bool {value})"
  | .unit => ".unit"
  | .text bytes => s!"(.text {listTerm (bytes.map fun byte => toString byte.toNat)})"
  | .seq .int items => s!"(.intSeq {listTerm (items.map scalar)})"
  | .seq .bool items => s!"(.boolSeq {listTerm (items.map scalar)})"
  | .seq element items => s!"(.seq {dataTypeTerm element} {listTerm (items.map literalTerm)})"
  | .node type case fields =>
      s!"(.node {quote type} {case} {listTerm (fields.map literalTerm)})"
where
  /-- An item of `intSeq` or `boolSeq`, which take the bare values. -/
  scalar : Literal → String
    | .int value => intTerm value
    | .bool value => toString value
    | other => literalTerm other

private def usageTerm : Usage → String
  | .many => ".many"
  | .linear => ".linear"

private def nodeOpTerm : NodeOp → String
  | .make => ".make"
  | .get field => s!"(.get {field})"
  | .put field => s!"(.put {field})"

/-- The key itself, not its spelling, so that a proof about an export needs no
parser. -/
private def keyTerm : PrimKey → String
  | .int op => s!"(.int {constructor op})"
  | .cmp op => s!"(.cmp {constructor op})"
  | .bool op => s!"(.bool {constructor op})"
  | .eq type => s!"(.eq {dataTypeTerm type})"
  | .seq op element => s!"(.seq {constructor op} {dataTypeTerm element})"
  | .text op => s!"(.text {constructor op})"
  | .node op type case => s!"(.node {nodeOpTerm op} {quote type} {case})"
  | .caseOf type => s!"(.caseOf {quote type})"
  | .io op => s!"(.io {constructor op})"
  | .named name => s!"(.named {quote name})"

private def atomsOf : Program → List Atom
  | .empty => []
  | .cons head tail => head :: atomsOf tail

mutual
  /-- A program as a right-nested `.cons` chain, one atom per line, so that the
  term is structurally the `Program` value and a diff of two exports reads
  atom by atom. `indent` is the column the chain's atoms start at. A program
  holding a World is refused: a World is the state of the outside while a
  program runs, and no word has one in its body. -/
  partial def programTerm (indent : Nat) : Program → Except String String
    | .empty => pure ".empty"
    | program => do
        let atoms := atomsOf program
        let pad := "".pushn ' ' indent
        let lines ← atoms.mapM fun atom => do
          pure (pad ++ s!".cons {← atomTerm (indent + 2) atom} <|")
        pure ("\n" ++ "\n".intercalate lines ++ "\n" ++ pad ++ ".empty")

  private partial def valueTerm (indent : Nat) : Value → Except String String
    | .literal literal => pure s!"(.literal {literalTerm literal})"
    | .quotation body usage => do
        pure s!"(.quotation ({← programTerm indent body}) {usageTerm usage})"
    | .world _ => err "a World value has no export"

  private partial def atomTerm (indent : Nat) : Atom → Except String String
    | .lit literal => pure s!"(.lit {literalTerm literal})"
    | .push value => do pure s!"(.push {← valueTerm indent value})"
    | .quotation body => do pure s!"(.quotation ({← programTerm indent body}))"
    | .dup => pure ".dup"
    | .drop => pure ".drop"
    | .swap => pure ".swap"
    | .dip => pure ".dip"
    | .call => pure ".call"
    | .compose => pure ".compose"
    | .quote => pure ".quote"
    | .ifThenElse => pure ".ifThenElse"
    | .pick depth => pure s!"(.pick {depth})"
    | .roll depth => pure s!"(.roll {depth})"
    | .word name => pure s!"(.word {quote name})"
    | .prim key => pure s!"(.prim {keyTerm key})"
end

/-- A word name as one Lean identifier component. Surface names such as
`allocate-from` are not Lean identifiers, so every name is written between
French quotes, which the Lean lexer reads verbatim. A name that could not be
written that way is refused rather than rewritten, because two words must
never share an export name. -/
private def identifier (name : String) : Except String String :=
  if name.any (fun c => c == '«' || c == '»' || c == '\n' || c == '\r' || c == '\t') then
    err s!"word name cannot be written as a Lean identifier: {name}"
  else pure s!"«{name}»"

/-- A Lean module name: dot-separated components, each an ASCII identifier
starting with an upper-case letter, as the files under `src/exports/` use. -/
private def validModule (name : String) : Bool :=
  let parts := name.splitOn "."
  !parts.isEmpty && parts.all fun part =>
    match part.toList with
    | first :: rest => first.isUpper && rest.all (fun c => c.isAlphanum || c == '_')
    | [] => false

/-- The declarations as a Lean term, one case to a line. -/
private def typesTerm (types : Decls) : String :=
  let field : String × DataType → String := fun (name, type) => s!"({quote name}, {dataTypeTerm type})"
  let case (case : CaseDecl) := s!"    \{ name := {quote case.name}, fields := {listTerm (case.fields.map field)} }"
  let decl (decl : TypeDecl) :=
    s!"  \{ name := {quote decl.name}, cases := [\n{",\n".intercalate (decl.cases.map case)}] }"
  if types.isEmpty then "[]" else s!"[\n{",\n".intercalate (types.map decl)}]"

/-- One exported word. -/
structure ExportedWord where
  name : String
  program : Program
  erasedType : String
  bodyDigest : String

/-- What a source exports: the types it declares, in the order an image has them
(by name), and its words. -/
structure Exported where
  types : Decls
  words : List ExportedWord

/-- Elaborates `sourceText`, with `files` the files it imports
(`dec.multi-file-imports`), and accepts its dictionary exactly as the compile
adapter's source binding does, returning the types it and its imports declare
and every word in load order: each imported file's words, then the source's
own, in declaration order. A generic
word has no program of its own (`dec.generic-words`): the instances the
program reaches are exported in its place, and those `instances` names
(`map[Int,Bool]`), for a library that calls none. -/
def exportedWords (sourcePath sourceText : String) (files : List Firth.Elaborator.Source := [])
    (instances : List String := []) :
    Except String Exported := do
  let request := Json.mkObj ([("request_id", Json.str "kernel-export"), ("source_path", Json.str sourcePath),
    ("source_text", Json.str sourceText),
    ("language_version", Json.str Firth.Agent.Elaborate.languageVersion),
    ("gamma_version", Json.str Compile.gammaVersion)] ++
    (if files.isEmpty then [] else [("files", Json.arr (files.map fun file =>
      Json.mkObj [("source_path", Json.str file.path), ("source_text", Json.str file.text)]).toArray)]) ++
    if instances.isEmpty then [] else [("instances", Json.arr (instances.map Json.str).toArray)])
  let response ← Json.parse (← Firth.Agent.Elaborate.runRequest request.compress)
  if response.getObjValD "status" != "success" then
    err s!"{sourcePath}: elaboration failed; nothing is exported\n{response.compress}"
  let checked := response.getObjValD "checked_words"
  -- The compile request names an entry word; an export covers every word, so
  -- any member of the dictionary will do and the first is used.
  let entry := match checked.getArrVal? 0 with
    | .ok first => first.getObjValD "name"
    | .error _ => Json.null
  let refused (message : String) : String := s!"{sourcePath}: compile admission failed: {message}"
  let decoded ← (Compile.decodeRequest (Json.mkObj ([("request_id", Json.str "kernel-export"),
    ("entry", entry), ("checked_words", checked),
    ("erased_word_types", response.getObjValD "erased_word_types"),
    ("gamma_version", Compile.gammaVersion), ("target_version", Compile.targetVersion)] ++
    match response.getObjVal? "types" with
    | .ok types => [("types", types)]
    | .error _ => []))).mapError refused
  match Lowering.compileWords decoded.words decoded.decls with
  | .error error => err (refused error.message)
  | .ok entries =>
      if entries.length != decoded.words.length then
        err "internal: compiled word count does not match the dictionary"
      pure { types := decoded.decls.sorted, words := (decoded.words.zip entries).map fun (word, entry) =>
        { name := word.name, program := word.program, erasedType := entry.erasedWordType,
          bodyDigest := Digest.toHex (Target.bodyDigest entry.code) } }

/-- The generated module for `sourcePath`, whose contents are `sourceText`.
`files` are the files it imports, with `rootPath` its own path relative to
the same source root; a source without imports needs neither. `instances` are
instances of its generic words to export besides those it reaches. -/
def exportModule (sourcePath sourceText moduleName : String)
    (files : List Firth.Elaborator.Source := []) (rootPath : String := sourcePath)
    (instances : List String := []) :
    Except String String := do
  if !validModule moduleName then err s!"invalid export module name: {moduleName}"
  let { types, words } ← exportedWords (if files.isEmpty then sourcePath else rootPath) sourceText files instances
  let imported := if files.isEmpty then "" else
    let rows := files.map fun file =>
      s!"  ({quote file.path}, {quote (Digest.hexOfString file.text)})"
    s!"
/-- The files `{sourcePath}` imports, in load order, each with the SHA-256 of
its text. Their words come first in `words` and `dictionary`. -/
def importedSources : List (String × String) := [
{",\n".intercalate rows}]
"
  let mut sections : List String := []
  let mut dictionary : List String := []
  let mut listed : List String := []
  let mut entries : List String := []
  for word in words do
    let ident ← identifier word.name
    sections := sections ++ [s!"namespace {ident}

/-- The erased kernel program of `{word.name}`. -/
def body : Program :={← programTerm 2 word.program}

/-- The image's `body_digest` for `{word.name}`: SHA-256 of `body` lowered to
target code, hex encoded. -/
def bodyDigest : String := {quote word.bodyDigest}

/-- The erased word type the image records for `{word.name}`. -/
def erasedType : String := {quote word.erasedType}

end {ident}
"]
    dictionary := dictionary ++ [s!"  | {quote word.name} => some \{ type := adapterWordType, body := {ident}.body }"]
    -- `(rfl)` and not `rfl`, which would have Lean check the lemma once more for
    -- `dsimp`. No proof needs that, and it is slow with many words.
    entries := entries ++ [s!"theorem {ident}.entry :
    dictionary {quote word.name} = some \{ type := adapterWordType, body := {ident}.body } := (rfl)
"]
    listed := listed ++ [s!"  ({quote word.name}, {ident}.body, {ident}.bodyDigest, {ident}.erasedType)"]
  -- A search by name through the declarations is slow to repeat in a proof, so
  -- each case's answer is stated once, as each word's entry is.
  let fields ← types.flatMapM fun decl => do
    let ident ← identifier decl.name
    pure (decl.cases.zipIdx.map fun (case, index) =>
      s!"theorem {ident}.fields_{index} :
    types.fields? {quote decl.name} {index} = some {listTerm (case.fields.map (dataTypeTerm ·.2))} := rfl
")
  let registry := if types.isEmpty then "" else s!"
/-- The registry the reference runner executes these words with: the one
those declarations give. A contract about a word here is stated over it. -/
abbrev gamma : Gamma := standardGamma types

/-! The fields of each case, which a proof about a primitive on it needs. -/

{"\n".intercalate fields}"
  let namespaceName := s!"Firth.Exports.{moduleName}"
  pure s!"import FirthReferenceRun

/-!
Generated by `lake exe firthExportLean` from `{sourcePath}`. Do not edit:
`python3 tools/loop/update_kernel_exports.py` regenerates it, and CI fails when
this file differs from what the elaborator produces from that source.

Each word's `body` is the erased kernel program the elaborator checked and the
compiler accepted, and `bodyDigest` is the `body_digest` of that program in the
VM image. `FirthExportsTest` lowers every `body` again and fails unless it
hashes to `bodyDigest`.

`dictionary`, `standardGamma types` and `defaultCosts` are exactly what the
reference runner executes these words with.
-/

namespace {namespaceName}
open Firth.Interpreter
open Firth.ReferenceRun

/-- SHA-256 of the source text these definitions were generated from. -/
def sourceDigest : String := {quote (Digest.hexOfString sourceText)}
{imported}
/-- The types the program declares, in the order an image has them. -/
def types : Decls := {typesTerm types}
{registry}
{"\n".intercalate sections}
/-- Every word, in declaration order: its name, body, body digest and erased
type. -/
def words : List (String × Program × String × String) := [
{",\n".intercalate listed}]

/-- The dictionary the reference runner builds for this source. -/
def dictionary : Dictionary
{"\n".intercalate dictionary}
  | _ => none

/-! Each word's dictionary entry, which a proof unfolding a call to it needs. -/

{"\n".intercalate entries}
end {namespaceName}
"

/-- The source root and the path under it that `firthExportLean` reads
`sourcePath` from. A relative path, normalised (`./a/b.firth` is
`a/b.firth`), is read from the working directory as the source root; an
absolute one from its own directory. -/
def sourceLocation (sourcePath : String) : String × String :=
  let path : System.FilePath := sourcePath
  if path.isAbsolute
    then ((path.parent.getD ".").toString, path.fileName.getD sourcePath)
    else (".", (Firth.Elaborator.resolveImportPath "" sourcePath).getD sourcePath)

/-- `firthExportLean SOURCE MODULE [INSTANCE...]`: prints the module for
`SOURCE`, with the named instances of its generic words. -/
def main (args : List String) : IO UInt32 := do
  match args with
  | sourcePath :: moduleName :: instances =>
      -- The source and the files it imports.
      let (root, relative) := sourceLocation sourcePath
      let { main, files, .. } ← Firth.Agent.Sources.load root relative
      match exportModule sourcePath main.text moduleName files main.path instances with
      | .ok text =>
          IO.print text
          pure 0
      | .error message =>
          IO.eprintln message
          pure 1
  | _ =>
      IO.eprintln "usage: firthExportLean SOURCE MODULE [INSTANCE...]"
      pure 2

end Firth.Compiler.ExportLean
