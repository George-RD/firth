import Std.Data.HashMap
import elaborator.Firth.Pipeline

/-!
Giving names their files' marks (`dec.private-names`).

A file is checked with its names as it writes them. This module then renames
the ones it keeps to itself, in its checked words and in what its importers
get of it, so that a program can be one dictionary in which no private name
meets another.
-/

namespace Firth.Elaborator

open Firth.Interpreter (Atom Program Value)
open Firth.Elaborator.StackEffect

/-- New names for words, the operations of types included, and for types.
They are two tables because a word may be named as a built-in type is. -/
structure Renaming where
  words : Std.HashMap String String := {}
  types : Std.HashMap String String := {}

namespace Renaming

def word (names : Renaming) (name : String) : String := (names.words.get? name).getD name

def type (names : Renaming) (name : String) : String := (names.types.get? name).getD name

def addWord (names : Renaming) (before after : String) : Renaming :=
  { names with words := names.words.insert before after }

/-- `type`, and each word it generates, under the key `after`. -/
def addType (names : Renaming) (type : DeclaredType) (after : String) : Renaming :=
  (type.generated.zip { type with key := after }.generated).foldl
    (init := { names with types := names.types.insert type.key after })
    fun names ((before, _), (after, _)) => names.addWord before after

/-- The type as a source writes it. -/
partial def inTree (names : Renaming) : TypeTree → TypeTree
  | .name written span => .name (names.type written) span
  | .app head headSpan args span => .app (names.type head) headSpan (args.map names.inTree) span
  | .quotation input output span =>
      let side (items : List TypeItem) : List TypeItem := items.map fun
        | .value label type usage at_ => .value label (names.inTree type) usage at_
        | row => row
      .quotation (side input) (side output) span

def inEffect (names : Renaming) (effect : StackEffect) : StackEffect :=
  let side (items : List StackItem) : List StackItem := items.map fun
    | .value label type span => .value label { type with tree := names.inTree type.tree } span
    | row => row
  { effect with input := side effect.input, output := side effect.output }

def inDeclared (names : Renaming) (type : DeclaredType) : DeclaredType :=
  { type with
    key := names.type type.key
    cases := type.cases.map fun «case» => { «case» with
      fields := case.fields.map fun (name, held) => (name, { held with tree := names.inTree held.tree }) } }

mutual
  partial def inType (names : Renaming) : AType → AType
    | .con name args usage => .con (names.type name) (args.map names.inType) usage
    | .quotation input output usage => .quotation (names.inStack input) (names.inStack output) usage
    | type => type

  partial def inStack (names : Renaming) : AStack → AStack
    | .snoc rest value => .snoc (names.inStack rest) (names.inType value)
    | stack => stack
end

mutual
  private partial def inAtom (names : Renaming) : Atom → Atom
    | .word name => .word (names.word name)
    | .quotation body => .quotation (names.inBody body)
    | .push (.quotation body usage) => .push (.quotation (names.inBody body) usage)
    | atom => atom

  private partial def inBody (names : Renaming) : Program → Program
    | .empty => .empty
    | .cons atom rest => .cons (names.inAtom atom) (names.inBody rest)
end

partial def inProgram (names : Renaming) (program : KernelProgram) : KernelProgram :=
  program.map fun item => { item with atom := names.inAtom item.atom, children := names.inProgram item.children }

/-- A checked word. Its warnings are about the text of its own file, and
keep the names that has. -/
def inWord (names : Renaming) (word : CheckedWord) : CheckedWord :=
  { word with
    name := names.word word.name
    scheme := { word.scheme with
      input := names.inStack word.scheme.input, output := names.inStack word.scheme.output }
    program := names.inProgram word.program
    sites := word.sites.map fun site => { site with
      callee := if site.primitive then site.callee else names.word site.callee
      types := site.types.map fun (name, type) => (name, names.inType type) }
    needs := word.needs.map fun need => { need with holder := need.holder.map names.inType } }

def inChecked (names : Renaming) (program : CheckedProgram) : CheckedProgram :=
  { program with
    words := program.words.map names.inWord
    types := program.types.map names.inDeclared
    names := program.names.map fun (name, kind) =>
      (if kind matches .type _ then names.type name else names.word name, kind) }

/-- What a file gives its importers. Its words keep their written names there:
an importer calls only the exported ones, which have no others, and is told of
the rest by the names they are written with. -/
def inImported (names : Renaming) (imported : ImportedNames) : ImportedNames :=
  { words := imported.words.map fun word => { word with effect := names.inEffect word.effect }
    types := imported.types.map fun type => { type with type := names.inDeclared type.type } }

end Renaming

/-- The words and types of a file under the names it writes them with, each
under its new name: the ones it does not export, for which `private_` holds,
with `mark`. `private_` gets the names a word or type brings, the operations
of a type included. -/
def privateNames (declarations : List Declaration) (types : List DeclaredType) (mark : String)
    (private_ : List String → Bool := fun _ => true) : Renaming :=
  let exported := (exportedNames declarations).map (·.name)
  let names := (collectWords declarations).foldl (init := ({} : Renaming)) fun names word =>
    if exported.contains word.name || !private_ [word.name] then names
    else names.addWord word.name (word.name ++ mark)
  types.foldl (init := names) fun names type =>
    if exported.contains type.key || !private_ (type.key :: type.operations.map (s!"{type.key}.{·}")) then names
    else names.addType type (type.key ++ mark)

/-- What a file's imports give it, with each type that the file can only hold,
and that has a name of the file's own, `own`, under its file's mark; and the
names that takes back. A type another file exports has no mark, and the file
may still use its name when no file it imports exports it to it. -/
def ImportedNames.apart (imported : ImportedNames) (own : List String) : ImportedNames × Renaming :=
  let met := imported.types.filter fun type => !type.exported && !isPrivateName type.type.key &&
    (type.type.key :: type.type.operations.map (s!"{type.type.key}.{·}")).any own.contains
  let there := met.foldl (init := ({} : Renaming)) fun names type =>
    names.addType type.type (type.type.key ++ fileMark type.source)
  let back := met.foldl (init := ({} : Renaming)) fun names type =>
    names.addType { type.type with key := type.type.key ++ fileMark type.source } type.type.key
  (there.inImported imported, back)

/-- Both renamings, of names no two of which are the same. -/
def Renaming.and (first second : Renaming) : Renaming :=
  { words := second.words.fold (·.insert) first.words
    types := second.types.fold (·.insert) first.types }

/-- An instance that the root of a program asks for, by its names in the
program. Like an entry, its word is the root's own of that name, or else the
one that another file exports, and `none` when that is no generic word. So are
the types in it. `files` are the names of each file (`CheckedProgram.names`),
the root last. -/
def wantedInstance (files : List (List (String × NameKind))) (word : String) (types : List AType)
    (usages : List AUsage) : Option (String × List AType × List AUsage) :=
  let own := files.getLast?.getD []
  let found := (own.find? (writtenName ·.1 == word)).orElse fun _ =>
    files.flatten.find? fun (key, _) => key == word && !isPrivateName key
  let isType : NameKind → Bool := (· matches .type _)
  let elsewhere := (files.dropLast.flatten.filter (isType ·.2)).map (·.1)
  -- A word of the root hides a type of another file too, and its key is no
  -- type's; but one with the name of a built-in type does not hide that.
  let names := own.foldl (init := ({} : Renaming)) fun names (key, kind) =>
    if isType kind || elsewhere.contains (writtenName key) then
      { names with types := names.types.insert (writtenName key) key }
    else names
  match found with
  | some (key, .generic) => some (key, types.map names.inType, usages)
  | _ => none

/-- What is wrong with the joined files of a program: a name two of them
define, or a word of one that another calls although it is not exported.
Names were given out so that there is none, and this looks at what came of
it. `offered` are the names each file exports, the operations of its types
included. -/
partial def joinFaults (files : List (String × List String × CheckedProgram)) : List (String × ParseError) :=
  let fault (name : String) (span : Span) (files : List String) : ParseError :=
    { code := "firth.internal.private-name", primary := span, actual := some name, cause := .validation, files }
  let defined : List (String × String × Span × Bool) := files.flatMap fun (path, offered, program) =>
    program.words.map (fun word => (word.name, path, word.boundary, offered.contains word.name)) ++
      program.types.flatMap fun type =>
        let open_ := offered.contains type.key
        (type.key, path, type.name.span, open_) ::
          type.generated.map fun (name, _) => (name, path, type.name.span, open_)
  let (table, twice) := defined.foldl
    (init := (({} : Std.HashMap String (String × Bool)), ([] : List (String × ParseError))))
    fun (table, faults) (name, path, span, open_) => match table.get? name with
      | some (other, _) => (table, faults ++ [(path, fault name span [other])])
      | none => (table.insert name (path, open_), faults)
  let rec inside (path : String) (program : KernelProgram) : List (String × ParseError) :=
    program.flatMap fun item => match item.atom with
      | .word name => match table.get? name with
          | some (other, false) => if other == path then [] else [(path, fault name item.span [other])]
          | _ => []
      | _ => inside path item.children
  twice ++ files.flatMap fun (path, _, program) => program.words.flatMap (inside path ·.program)

end Firth.Elaborator
