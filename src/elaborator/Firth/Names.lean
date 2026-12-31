import Std.Data.HashMap
import Std.Data.HashSet
import elaborator.Firth.Parser

namespace Firth.Elaborator

def qualified (scopeName name : String) : String :=
  if scopeName.isEmpty then name else scopeName ++ "." ++ name

def nameError (code name : String) (span : Span) : ParseError :=
  { code, primary := span, actual := some name, cause := .validation }

/-! ### Marks of private names

A name that a file does not export is private to it (`dec.private-names`).
Where the files of a program are joined (`Imports.lean`) it gets its file's
mark, `..` and the file's path without `.firth`: `text.space-start` in
`std:text.firth` is `text.space-start..std!!text`. No source can write it, since
no part of a dotted name is empty. It has only characters that the name of a
declared type may have in the kernel, and `.` is none of the path's, so what
follows the mark can be told from it: `Pair..lib.first`. -/

/-- A path in the characters of a mark. Two paths never have one spelling: a
letter, a digit and `-` stand for themselves, `/` is `!`, and every other
character is `?` and what says which it is. -/
private def markedPath (path : String) : String :=
  String.join (path.toList.map fun c =>
    if ('a' ≤ c && c ≤ 'z') || ('A' ≤ c && c ≤ 'Z') || ('0' ≤ c && c ≤ '9') || c == '-' then c.toString
    else match c with
      | '/' => "!"
      | '.' => "?d"
      | '_' => "?u"
      | c => s!"?x{String.ofList (Nat.toDigits 16 c.toNat)}?")

/-- The mark of the private names of the file at `path`. `std:` is written
`std!!`, which no other path is, since none has two `/` together. A path that
is `.firth` alone keeps it, so that no mark is empty. Two paths that differ
only by the ending have one mark, but are never in one program: a file whose
path no import could have imports nothing (`normalisedPath`). -/
def fileMark (path : String) : String :=
  let path := if path.endsWith ".firth" && path != ".firth" then (path.dropEnd ".firth".length).toString else path
  ".." ++ if path.startsWith "std:" then "std!!" ++ markedPath (path.drop 4).toString else markedPath path

/-- The mark of a name that the root of a program keeps to itself and a file
it does not import exports. No path is `/`, so it is no file's. -/
def programMark : String := "..!"

/-- `text` with each marked name in it given to `replace`: the mark, and what
follows it of the name (`.first` in `Pair..lib.first`). -/
private partial def mapMarks (replace : String → String → String) (text : String) : String :=
  let isNameChar (c : Char) : Bool := c.isAlphanum || c == '-' || c == '!' || c == '?'
  let rec suffix : List Char → List Char × List Char
    | '.' :: c :: rest =>
        if c.isAlpha then
          let (name, rest) := (c :: rest).span isNameChar
          let (more, rest) := suffix rest
          ('.' :: (name ++ more), rest)
        else ([], '.' :: c :: rest)
    | rest => ([], rest)
  let rec go (before : Option Char) (done : List Char) : List Char → List Char
    | '.' :: '.' :: rest =>
        let (mark, after) := rest.span isNameChar
        if mark.isEmpty || !before.any isNameChar then go (some '.') ('.' :: '.' :: done) rest else
        let (more, after) := suffix after
        let shown := (replace (".." ++ String.ofList mark) (String.ofList more)).toList
        go (some 'x') (shown.reverse ++ done) after
    | c :: rest => go (some c) (c :: done) rest
    | [] => done.reverse
  String.ofList (go none [] text.toList)

/-- A canonical key as its own file writes it: without its mark. -/
def writtenName (key : String) : String := mapMarks (fun _ more => more) key

/-- Whether a key is private to a file. -/
def isPrivateName (key : String) : Bool := writtenName key != key

/-- `text` as a person reads it who looks at the file `here`: the private
names of that file as it writes them, and those of the others in `files` with
their file, `Pair@std:text.firth`. -/
def showNames (here : String) (files : List String) (text : String) : String :=
  let own := fileMark here
  mapMarks (fun mark more =>
    if mark == own || mark == programMark then more else
    match files.find? (fileMark · == mark) with
    | some file => s!"{more}@{file}"
    | none => mark ++ more) text

/-- `text` with the file of the name `key` after it wherever it stands whole:
for a name another file exports, where the reader has one of their own that is
written the same and has `programMark` in `text`. -/
partial def nameWithFile (key file text : String) : String :=
  let isNamePart (c : Char) : Bool := c.isAlphanum || c == '-' || c == '!' || c == '?' || c == '_'
  let sign := key.toList
  -- `Item.` may end a sentence, but `Item.x` and `Item..!` are other names.
  let ends : List Char → Bool
    | '.' :: c :: _ => !(c == '.' || isNamePart c)
    | c :: _ => !isNamePart c
    | [] => true
  let rec go (before : Option Char) (done : List Char) : List Char → List Char
    | [] => done.reverse
    | c :: rest =>
        let after := (c :: rest).drop sign.length
        if !before.any (fun c => isNamePart c || c == '.') && sign.isPrefixOf (c :: rest) && ends after then
          go (some 'x') ((sign ++ '@' :: file.toList).reverse ++ done) after
        else go (some c) (c :: done) rest
  if sign.isEmpty then text else String.ofList (go none [] text.toList)

private partial def collectNamedWords (scopeName : String) : List Declaration → List WordDefinition
  | [] => []
  | .import _ :: rest | .export _ _ :: rest | .use _ :: rest | .type _ :: rest =>
      collectNamedWords scopeName rest
  | .word word :: rest =>
      { word with name := qualified scopeName word.name } :: collectNamedWords scopeName rest
  | .vocabulary name body _ :: rest =>
      collectNamedWords (qualified scopeName name) body ++ collectNamedWords scopeName rest

/-- Canonical dictionary keys retain vocabulary identity. -/
def collectWords (declarations : List Declaration) : List WordDefinition :=
  collectNamedWords "" declarations

private partial def collectVocabularies (scopeName : String) : List Declaration → List (String × Span)
  | [] => []
  | .import _ :: rest | .export _ _ :: rest | .use _ :: rest => collectVocabularies scopeName rest
  | .word _ :: rest | .type _ :: rest => collectVocabularies scopeName rest
  | .vocabulary name body span :: rest =>
      let key := qualified scopeName name
      (key, span) :: (collectVocabularies key body ++ collectVocabularies scopeName rest)

/-! ### Declared types -/

/-- A case of a declared type: a variant's case, with one field `value` when
it has a payload, or the one case `pack` of a record, with the record's
fields (`dec.declared-data`). -/
structure DeclaredCase where
  name : LocatedName
  fields : List (LocatedName × TypeExpr)
  deriving Repr, BEq

/-- A type declaration under its canonical key, with every type its fields
name under its own. -/
structure DeclaredType where
  key : String
  kind : TypeKind
  name : LocatedName
  params : List String
  cases : List DeclaredCase
  deriving Repr, BEq

/-- The fields of a record, or none for a variant. -/
def DeclaredType.fields (type : DeclaredType) : List (LocatedName × TypeExpr) :=
  match type.kind with
  | .record => type.cases.flatMap (·.fields)
  | .variant => []

/-- The names of the operations a type generates, each with the field or case it
is generated for, if any. Two members may give one name, which is refused
(`firth.type.operation-clash`). -/
def DeclaredType.operationSources (type : DeclaredType) : List (String × Option LocatedName) :=
  match type.kind with
  | .record => ("pack", none) :: ("unpack", none) :: type.fields.flatMap fun (name, _) =>
      [(name.name, some name), ("set-" ++ name.name, some name), ("update-" ++ name.name, some name)]
  | .variant => type.cases.map (fun «case» => (case.name.name, some case.name)) ++
      type.cases.map fun «case» => ("is-" ++ case.name.name, some case.name)

/-- What follows the type's name in each operation it generates: `pack`,
`unpack`, `f`, `set-f` and `update-f` for a record, and `c` and `is-c` for a variant. A name
written twice is refused in the declaration (`Declarations.lean`) and counts
once here. -/
def DeclaredType.operations (type : DeclaredType) : List String :=
  (type.operationSources.map (·.1)).eraseDups

/-- Whether `operation` is one of `operations`, without the list. -/
def DeclaredType.hasOperation (type : DeclaredType) (operation : String) : Bool :=
  let field (name : String) := type.cases.any (·.fields.any (·.1.name == name))
  let «case» (name : String) := type.cases.any (·.name.name == name)
  match type.kind with
  | .record => operation == "pack" || operation == "unpack" || field operation ||
      (operation.startsWith "set-" && field (operation.drop 4).toString) ||
      (operation.startsWith "update-" && field (operation.drop 7).toString)
  | .variant => «case» operation || (operation.startsWith "is-" && «case» (operation.drop 3).toString)

/-- The names an author chose: a record's fields or a variant's cases. -/
def DeclaredType.members (type : DeclaredType) : List String :=
  match type.kind with
  | .record => type.fields.map (·.1.name)
  | .variant => type.cases.map (·.name.name)

/-- A type declared in another file that a directly imported file exports,
or that one it exports is made of. `via` is that imported file and `source`
the file the type is declared in. Only an exported one can be named; the key
of another may have its file's mark (`fileMark`). -/
structure ImportedType where
  type : DeclaredType
  exported : Bool
  via : String
  source : String
  deriving Repr, BEq

/-- A type declaration with its canonical key and where it is written, which
is where the types it names are looked up. -/
private structure TypeEntry where
  key : String
  decl : TypeDecl
  scopeName : String
  uses : List UseDecl

private partial def collectTypes (scopeName : String) (uses : List UseDecl) :
    List Declaration → List TypeEntry
  | [] => []
  | .use use :: rest => collectTypes scopeName (uses ++ [use]) rest
  | .type decl :: rest =>
      { key := qualified scopeName decl.name.name, decl, scopeName, uses } :: collectTypes scopeName uses rest
  | .vocabulary name body _ :: rest =>
      collectTypes (qualified scopeName name) uses body ++ collectTypes scopeName uses rest
  | _ :: rest => collectTypes scopeName uses rest

/-- The keys of the types a file declares, in source order. -/
def declaredTypeKeys (declarations : List Declaration) : List (String × Span) :=
  (collectTypes "" [] declarations).map fun entry => (entry.key, entry.decl.name.span)

private def TypeEntry.toType (entry : TypeEntry) (members : List MemberDecl) : DeclaredType :=
  let payload (member : MemberDecl) : List (LocatedName × TypeExpr) :=
    member.type.toList.map fun type => ({ name := "value", span := member.name.span }, type)
  { key := entry.key, kind := entry.decl.kind, name := entry.decl.name
    params := entry.decl.params.map (·.name)
    cases := match entry.decl.kind with
      | .record => [{ name := { name := "pack", span := entry.decl.name.span }
                      fields := members.filterMap fun member => member.type.map (member.name, ·) }]
      | .variant => members.map fun member => { name := member.name, fields := payload member } }

/-- The names of every `export` declaration in the file, in order. -/
def exportedNames (declarations : List Declaration) : List LocatedName :=
  declarations.flatMap fun
    | .export names _ => names
    | _ => []

/-- What a name that a file declares is. -/
inductive NameKind where
  | word
  /-- A word that a call chooses types or usages for (`Scheme.isGeneric`). Only
  the checker tells it from any other word. -/
  | generic
  | type (kind : TypeKind)
  /-- A word that a type generates. -/
  | operation
  deriving Repr, BEq

/-- How an answer of the elaborator writes a kind. -/
def NameKind.text : NameKind → String
  | .word => "word"
  | .generic => "generic"
  | .type kind => kind.keyword
  | .operation => "operation"

/-- A name a file declares. An operation of a type belongs to the type. -/
structure OwnName where
  key : String
  kind : NameKind
  span : Span
  /-- The word or type an `export` has to list to offer it. -/
  owner : String
  exported : Bool

/-- Where each operation of a type is written: at the member of its name, or
else at the one it is generated for. `record R { a:Int set-a:Int }`, which is
refused, has both for `set-a`. -/
private def writtenOperations (type : DeclaredType) : Std.HashMap String Span :=
  type.operationSources.foldl (init := {}) fun spans (operation, member) =>
    match member with
    | none => spans
    | some member => if member.name == operation then spans.insert operation member.span
        else spans.insertIfNew operation member.span

/-- `ownNames` in source order. Each kind of declaration has a case of its own
here, so that a new one cannot be forgotten. -/
private partial def declaredNames (exported : List String) (scopeName : String) : List Declaration → List OwnName
  | [] => []
  | .import _ :: rest | .export _ _ :: rest | .use _ :: rest => declaredNames exported scopeName rest
  | .word word :: rest =>
      let key := qualified scopeName word.name
      { key, kind := .word, span := word.span, owner := key, exported := exported.contains key } ::
        declaredNames exported scopeName rest
  | .type decl :: rest =>
      let key := qualified scopeName decl.name.name
      let type := ({ key, decl, scopeName, uses := [] } : TypeEntry).toType decl.members
      let spans := writtenOperations type
      { key, kind := .type decl.kind, span := decl.name.span, owner := key, exported := exported.contains key } ::
        (type.operations.map fun operation =>
          { key := key ++ "." ++ operation, kind := .operation
            span := (spans.get? operation).getD decl.name.span, owner := key, exported := exported.contains key }) ++
        declaredNames exported scopeName rest
  -- The name of a vocabulary names no word or type, and a word may have the
  -- same: `: a` beside `vocab a { ... }`.
  | .vocabulary name body _ :: rest =>
      declaredNames exported (qualified scopeName name) body ++ declaredNames exported scopeName rest

/-- Every name a file declares: its words, and then its types, each with the
operations it generates. They share one table, so that no name has two
meanings, and whoever asks what a name is asks this list. -/
def ownNames (declarations : List Declaration) : List OwnName :=
  let (words, types) := (declaredNames ((exportedNames declarations).map (·.name)) "" declarations).partition (·.kind == .word)
  words ++ types

/-- The keys of a file's types and of the operations they generate, each with
where it is written. -/
def typeKeys (declarations : List Declaration) : List (String × Span) :=
  ((ownNames declarations).filter (·.kind != .word)).map fun name => (name.key, name.span)

private def checkUnique (values : List (String × Span)) : Except ParseError Unit := do
  let mut seen : Std.HashSet String := {}
  for (name, span) in values do
    if seen.contains name then throw (nameError "firth.name.duplicate-canonical" name span)
    seen := seen.insert name

private def expandAlias (uses : List UseDecl) (name : String) : String :=
  match name.splitOn "." with
  | scopeName :: suffix =>
      match uses.find? (fun use => use.alias == some scopeName) with
      | some use => use.name ++ "." ++ String.intercalate "." suffix
      | none => name
  | _ => name

/-- A word of a directly imported file, as name resolution sees it: its
canonical key, whether that file exports it, and that file's path. -/
structure ImportedName where
  name : String
  exported : Bool
  source : String
  deriving Repr, BEq

/-- A reference with no candidate: `firth.name.not-exported` when it would
name a word an imported file defines but does not export, so the author
learns where the word is and why it is not visible (`expected` is the
word's canonical key, the name an `export` of it must give), and
`firth.name.unresolved` otherwise. -/
private def missingName (hidden : List ImportedName) (keys : List String) (name : String)
    (span : Span) : ParseError :=
  match keys.findSome? fun key => hidden.find? (·.name == key) with
  | some word =>
      { nameError "firth.name.not-exported" name span with files := [word.source], expected := some word.name }
  | none => nameError "firth.name.unresolved" name span

/-- An error of a name that an imported file has and does not export, with the
words and types that file does export. -/
def withExports (words : List ImportedName) (types : List ImportedType) (error : ParseError) : ParseError :=
  if error.code != "firth.name.not-exported" then error else
  let from_ (file : String) : Bool := error.files.head? == some file
  { error with exports := (types.filter fun type => type.exported && from_ type.via).map (·.type.key) ++
      (words.filter fun word => word.exported && from_ word.source).map (·.name) }

/-- The types a file can see: its own and the ones its imports export, which
it can name, and the ones it can only hold (`ImportedType`). -/
structure TypeScope where
  types : List DeclaredType := []
  hidden : List ImportedType := []

/-- The declared type a name written in `scopeName` names. Lookup is the one
words use: the vocabulary around it, the top level, the vocabularies `use`
makes visible, and a qualified name after its alias is expanded. `none` when
no declared type has the name; a type the file may not name is
`firth.name.not-exported`. -/
def resolveTypeName (scope : TypeScope) (scopeName : String) (uses : List UseDecl)
    (name : String) (span : Span) : Except ParseError (Option DeclaredType) :=
  let visible := if (name.splitOn ".").length > 1 then [expandAlias uses name] else
    qualified scopeName name :: (if scopeName.isEmpty then [] else [name]) ++
      uses.map fun declaration => qualified declaration.name name
  let found := visible.eraseDups.filterMap fun key => scope.types.find? (·.key == key)
  match found with
  | [type] => pure (some type)
  | [] => match scope.hidden.find? fun type => visible.contains (writtenName type.type.key) with
      | some type => throw { nameError "firth.name.not-exported" name span with
          files := [type.via, type.source].eraseDups, expected := some (writtenName type.type.key) }
      | none => pure none
  | _ => throw { nameError "firth.name.ambiguous-use" name span with listed := found.map (·.key) }

/-- `tree` with each declared type in it named by its canonical key. A name
that is no type is left for the check of types to refuse, with its alias
expanded: as written it could be the key of a type the file cannot see. -/
private partial def resolveTree (uses : List UseDecl) (resolve : String → Span → Except ParseError (Option DeclaredType)) :
    TypeTree → Except ParseError TypeTree
  | .name written span => do
      if isTypeVariable written then return .name written span
      pure (.name (((← resolve written span).map (·.key)).getD (expandAlias uses written)) span)
  | .app head headSpan args span => do
      let args ← args.mapM (resolveTree uses resolve)
      pure (.app (((← resolve head headSpan).map (·.key)).getD (expandAlias uses head)) headSpan args span)
  | .quotation input output span => do
      let side (items : List TypeItem) : Except ParseError (List TypeItem) := items.mapM fun
        | .value name type usage at_ => do pure (.value name (← resolveTree uses resolve type) usage at_)
        | row => pure row
      pure (.quotation (← side input) (← side output) span)

/-- The report of a case whose name is that of a type the file can use, after
the cases `before`. -/
private def strayPayload (before : List MemberDecl) (name : LocatedName) : ParseError :=
  { nameError "firth.syntax.malformed-payload" name.name name.span with
    expected := match before.getLast? with
      | some { name := «case», type := none } => some s!"{case.name}:{name.name}"
      | _ => none
    listed := match before.getLast? with
      | some { name := «case», type := some type } => [case.name, type.name]
      | _ => [] }

/-- The types a file declares, with the types their fields name resolved, and
the first name in each that a file may not use or that means two types. -/
def resolveTypes (declarations : List Declaration) (imported : List ImportedType := []) :
    List DeclaredType × List ParseError :=
  let entries := collectTypes "" [] declarations
  let (visible, hidden) := imported.partition (·.exported)
  -- Only the keys matter here, so the declarations as written do.
  let scope : TypeScope :=
    { types := entries.map (fun entry => entry.toType entry.decl.members) ++ visible.map (·.type), hidden }
  entries.foldl (init := (([] : List DeclaredType), ([] : List ParseError))) fun (types, errors) entry =>
    let resolve := resolveTypeName scope entry.scopeName entry.uses
    let (members, found) := entry.decl.members.foldl
      (init := (([] : List MemberDecl), ([] : List ParseError))) fun (members, found) member =>
        match member.type with
        -- `variant Shape { circle Item }`, for `circle:Item`.
        | none => (members ++ [member], found ++ match resolve member.name.name member.name.span with
            | .ok (some _) => if entry.decl.kind == .record then [] else
                [strayPayload (entry.decl.members.takeWhile (·.name.span != member.name.span)) member.name]
            | _ => [])
        | some type => match resolveTree entry.uses resolve type.tree with
            | .ok tree => (members ++ [{ member with type := some { type with tree } }], found)
            | .error error => (members ++ [member], found ++ [error])
    (types ++ [entry.toType members], errors ++ found)

/-- `effect` with every declared type named by its canonical key. -/
private def resolveEffectTypes (scope : TypeScope) (scopeName : String) (uses : List UseDecl)
    (effect : StackEffect) : Except ParseError StackEffect := do
  let side (items : List StackItem) : Except ParseError (List StackItem) := items.mapM fun
    | .value name type span => do
        let tree ← resolveTree uses (resolveTypeName scope scopeName uses) type.tree
        pure (.value name { type with tree } span)
    | row => pure row
  pure { effect with input := ← side effect.input, output := ← side effect.output }

/-- A name that would be an operation of a declared type: the operation's
key, or a report that the type has none of that name. `none` when what comes
before the last point is no declared type. -/
private def resolveOperation (scope : TypeScope) (scopeName : String) (uses : List UseDecl)
    (name : String) (span : Span) : Except ParseError (Option String) := do
  let segments := name.splitOn "."
  let operation := segments.getLastD name
  let some type ← resolveTypeName scope scopeName uses (".".intercalate segments.dropLast) span
    | return none
  if type.hasOperation operation then return some (type.key ++ "." ++ operation)
  throw { nameError (match type.kind with
      | .record => "firth.name.unknown-field"
      | .variant => "firth.name.unknown-case") operation span with
    expected := some type.key, listed := type.members }

/-- An error of a name that is an operation without its type, whatever its
capitals, lists the operations it was likely meant for: `Option.some` for
`some`, `Pt.set-x` for `set-x`, and `Item.id` for `item.id`. Every record has
a `pack`, so there may be many. -/
private def withOperations (types : List DeclaredType) (name : String) (error : ParseError) : ParseError :=
  if error.code != "firth.name.unresolved" then error else
  let lower := name.toLower
  { error with listed := (types.flatMap fun type => type.operations.filterMap fun operation =>
      let key := type.key ++ "." ++ operation
      if operation.toLower == lower || key.toLower == lower then some key else none).take 6 }

/-- Resolves one word reference to its canonical dictionary key.

`external` names the words the caller's environment supplies outside this
file, such as a configured helper. A reference is a candidate only when it
names a dictionary key or an external word; a reference with no candidate is
`firth.name.unresolved` here, from the resolver, and never reaches erasure as
an unresolved effect. `keys` holds the file's own words and the words its
imports export; `hidden` the words its imports define and do not export. -/
private def resolveWord (keys : List String) (hidden : List ImportedName) (types : TypeScope)
    (external : String → Bool) (scopeName : String) (uses : List UseDecl) (locals : List String) (name : String) (span : Span) :
    Except ParseError String := do
  if locals.contains name then return name
  if (name.splitOn ".").length > 1 then
    let canonical := expandAlias uses name
    if keys.contains canonical || external canonical then
      -- `Shape.red` may be a word of a vocabulary and an operation of a type
      -- in scope.
      let parts := name.splitOn "."
      if let .ok (some type) := resolveTypeName types scopeName uses (".".intercalate parts.dropLast) span then
        let operation := parts.getLastD name
        let key := type.key ++ "." ++ operation
        if key != canonical && type.hasOperation operation then
          throw { nameError "firth.name.ambiguous-use" name span with listed := [canonical, key] }
      return canonical
    if let some operation ← resolveOperation types scopeName uses name span then return operation
    -- `r.id`, as other languages read a field.
    if let [held, field] := name.splitOn "." then
      if locals.contains held then
        throw { nameError "firth.name.field-of-local" name span with
          expected := some field
          listed := types.types.filterMap fun type =>
            if type.kind == .record && type.members.contains field then some type.key else none }
    throw (withOperations types.types name (missingName hidden [canonical] name span))
  let imported : List String := uses.map (fun (declaration : UseDecl) => qualified declaration.name name)
  -- A word declared outside any vocabulary has no qualified spelling, so
  -- inside a vocabulary its key is a candidate too (`dec.top-level-words-in-vocabularies`).
  let topLevel : List String := if scopeName.isEmpty then [] else [name]
  let visible : List String := qualified scopeName name :: topLevel ++ imported
  let candidates := (visible.filter (fun key => keys.contains key)).eraseDups
  match candidates with
  | [candidate] => return candidate
  | [] =>
      if external name then return name
      if let some type ← resolveTypeName types scopeName uses name span then
        throw { nameError "firth.name.type-as-word" name span with
          expected := some type.kind.keyword
          listed := type.operations.map (type.key ++ "." ++ ·) }
      throw (withOperations types.types name (missingName hidden visible name span))
  | _ => throw { nameError "firth.name.ambiguous-use" name span with listed := candidates }

private partial def resolveItems (keys : List String) (hidden : List ImportedName) (types : TypeScope)
    (external : String → Bool) (scopeName : String) (uses : List UseDecl) (locals : List String) :
    List Item → Except ParseError (List Item)
  | [] => pure []
  | item :: rest => do
      let resolved : Item ← match item with
        | .word name span => do
            match resolveWord keys hidden types external scopeName uses locals name span, rest with
            | .ok canonical, _ => pure (Item.word canonical span)
            -- `Option match [ ... ]` and `Option Int match { ... }`.
            | .error error, .word "match" _ :: _ | .error error, .matchOn .. :: _ =>
                throw (if error.code == "firth.name.type-as-word" then { error with expected := some "match" } else error)
            | .error error, _ => throw error
        | .quotation body span => do
            let body ← resolveItems keys hidden types external scopeName uses locals body
            pure (Item.quotation body span)
        | .locals names body span => do
            let body ← resolveItems keys hidden types external scopeName uses (names.map (·.name) ++ locals) body
            pure (Item.locals names body span)
        | .matchOn type arms keyword span => do
            let some declared ← resolveTypeName types scopeName uses type.name type.span
              | throw { nameError "firth.type.match-not-type" type.name type.span with
                  expected := if locals.contains type.name || keys.contains type.name then some "value" else none
                  -- The variants with these cases, the ones it may mean.
                  listed := types.types.filterMap fun candidate =>
                    if candidate.kind == .variant && !arms.isEmpty &&
                      arms.all (candidate.members.contains ·.caseName.name) then some candidate.key else none }
            let arms ← arms.mapM fun arm => do
              pure { arm with body := ← resolveItems keys hidden types external scopeName uses locals arm.body }
            pure (Item.matchOn { type with name := declared.key } arms keyword span)
        | other => pure other
      let tail ← resolveItems keys hidden types external scopeName uses locals rest
      pure (resolved :: tail)

private def effectNames (items : List StackItem) : List String :=
  items.filterMap fun
    | .value name _ _ => some name
    | .row _ _ => none

/-- A name the word's stack effect declares is not in scope in its body: the
effect documents the stack, and only `locals` binds names. When an
unresolved name is one of them, the error carries the effect's names so the
diagnostic can say so. -/
private def withEffectNames (effect : StackEffect) (error : ParseError) : ParseError :=
  let inputs := effectNames effect.input
  let outputs := effectNames effect.output
  match error.code, error.actual with
  | "firth.name.unresolved", some name =>
      if inputs.contains name || outputs.contains name then
        { error with effectInputs := inputs, effectOutputs := outputs }
      else error
  | _, _ => error

/-- A `use` declaration names a vocabulary the file does not declare and no
directly imported file exports a word of, or an alias already taken. -/
private def badUse (vocabularies : List String) (hidden : List ImportedName) (types : TypeScope)
    (scopeName : String) (uses : List UseDecl) (use : UseDecl) : Option ParseError :=
  if !vocabularies.contains use.name then
    let inside (key : String) := key.startsWith (use.name ++ ".")
    let notExported (key : String) (files : List String) : ParseError :=
      { nameError "firth.name.not-exported" use.name use.span with
        files, expected := some key, listed := ["vocabulary"] }
    match hidden.find? (inside ·.name), types.hidden.find? (inside ·.type.key),
        resolveTypeName types scopeName uses use.name use.span with
    | some word, _, _ => some (notExported word.name [word.source])
    | none, some type, _ => some (notExported (writtenName type.type.key) [type.via, type.source].eraseDups)
    | none, none, .ok (some type) => some { nameError "firth.name.type-as-word" use.name use.span with
        expected := some "use", listed := type.operations.map (type.key ++ "." ++ ·) }
    | none, none, _ => some (nameError "firth.name.unresolved" use.name use.span)
  else match use.alias with
    | some alias =>
        if uses.any (fun prior => prior.alias == some alias) ||
            vocabularies.any (fun name => (name.splitOn ".").head? == some alias) ||
            -- An alias is expanded first, so one that is a type's name would
            -- make `R.pack` another vocabulary's word.
            types.types.any (fun type => (type.key.splitOn ".").head? == some alias ||
              (type.key.splitOn ".").getLast? == some alias) then
          some (nameError "firth.name.duplicate-alias" alias use.span)
        else none
    | none => none

/-- Resolves the names of a body where a word stands. -/
abbrev BodyResolver := List Item → Except ParseError (List Item)

/-- Every word in source order, its body resolved, or as written together with
the first name in it that does not resolve, and what resolves another body in
its place. A bad `use` declaration ends the
walk: the words before it are returned with it, since the ones after it
cannot be resolved as their author meant. -/
private partial def resolveScope (keys vocabularies : List String) (hidden : List ImportedName)
    (types : TypeScope)
    (external : String → Bool) (scopeName : String) (uses : List UseDecl) :
    List Declaration → List ((WordDefinition × Option ParseError) × BodyResolver) × Option ParseError
  | [] => ([], none)
  | .import _ :: rest | .export _ _ :: rest | .type _ :: rest =>
      resolveScope keys vocabularies hidden types external scopeName uses rest
  | .use use :: rest =>
      match badUse vocabularies hidden types scopeName uses use with
      | some error => ([], some error)
      | none => resolveScope keys vocabularies hidden types external scopeName (uses ++ [use]) rest
  | .word word :: rest =>
      let name := qualified scopeName word.name
      -- The types of the stack effect come first: with one refused, the
      -- others are still named by their keys for the words that call this one.
      let resolve : BodyResolver := resolveItems keys hidden types external scopeName uses []
      let this := match resolveEffectTypes types scopeName uses word.effect with
        | .error error => ({ word with name }, some error)
        | .ok effect => match resolve word.body with
            | .ok body => ({ word with name, effect, body }, none)
            | .error error => ({ word with name, effect }, some (withEffectNames word.effect error))
      let (tail, stop) := resolveScope keys vocabularies hidden types external scopeName uses rest
      ((this, resolve) :: tail, stop)
  | .vocabulary name body _ :: rest =>
      match resolveScope keys vocabularies hidden types external (qualified scopeName name) uses body with
      | (inside, some error) => (inside, some error)
      | (inside, none) =>
          let (outside, stop) := resolveScope keys vocabularies hidden types external scopeName uses rest
          (inside ++ outside, stop)

/-- The locals a body binds whose names no local around them (`bound`) has. -/
private partial def bodyBinders (bound : List String) : List Item → List LocatedName
  | [] => []
  | .quotation items _ :: rest => bodyBinders bound items ++ bodyBinders bound rest
  | .locals names items _ :: rest =>
      names.filter (!bound.contains ·.name) ++
        bodyBinders (names.map (·.name) ++ bound) items ++ bodyBinders bound rest
  | _ :: rest => bodyBinders bound rest

/-- Each local whose name, written in the same body where no local has it,
would call a word of `keys`: the word that binds it, the local and that
word's key. -/
partial def localsHidingWords (keys : List String) (declarations : List Declaration)
    (scopeName : String := "") (uses : List UseDecl := []) : List (String × LocatedName × String) :=
  match declarations with
  | [] => []
  | .use use :: rest => localsHidingWords keys rest scopeName (uses ++ [use])
  | .word word :: rest =>
      (bodyBinders [] word.body).filterMap (fun bound =>
        match resolveWord keys [] {} (fun _ => false) scopeName uses [] bound.name bound.span with
        | .ok key => some (qualified scopeName word.name, bound, key)
        | .error _ => none) ++ localsHidingWords keys rest scopeName uses
  | .vocabulary name body _ :: rest =>
      localsHidingWords keys body (qualified scopeName name) uses ++ localsHidingWords keys rest scopeName uses
  | _ :: rest => localsHidingWords keys rest scopeName uses

private def freshBinder (name : String) (taken : List String) : Nat → Nat → String
  | 0, _ => name
  | fuel + 1, suffix =>
      let candidate := s!"{name}{suffix}"
      if taken.contains candidate then freshBinder name taken fuel (suffix + 1) else candidate

/-- The names a `locals` block can bind for these inputs. A stack effect may
repeat a label (`n:Int n:Int`), but `locals` refuses a repeated name, so each
repeat gets the first numbered name (`n2`, `n3`, ...) that no input uses.
A label in `reserved` is numbered the same way. -/
def localBinders (inputs : List String) (reserved : List String := []) : List String :=
  inputs.foldl (init := []) fun bound name =>
    if bound.contains name || reserved.contains name then
      let taken := inputs ++ bound ++ reserved
      bound ++ [freshBinder name taken (taken.length + 1) 2]
    else bound ++ [name]

/-- The names inner `locals` blocks of a body bind, at any depth. -/
private partial def innerBinders : List Item → List String
  | [] => []
  | .quotation items _ :: rest => innerBinders items ++ innerBinders rest
  | .locals names items _ :: rest => names.map (·.name) ++ innerBinders items ++ innerBinders rest
  | .matchOn _ arms _ _ :: rest => arms.flatMap (innerBinders ·.body) ++ innerBinders rest
  | _ :: rest => innerBinders rest

/-- Every name a body refers to or binds, at any depth. -/
private partial def bodyNames : List Item → List String
  | [] => []
  | .word name _ :: rest => name :: bodyNames rest
  | .quotation items _ :: rest => bodyNames items ++ bodyNames rest
  | .locals names items _ :: rest => names.map (·.name) ++ bodyNames items ++ bodyNames rest
  | .matchOn _ arms _ _ :: rest => arms.flatMap (bodyNames ·.body) ++ bodyNames rest
  | _ :: rest => bodyNames rest

/-- The `locals` block that opens a word's body, when a name the stack
effect gives to one input binds another. The block binds the inputs the last
name to the top, so `locals { b a }` for inputs `a b` binds `b` to the value
the effect calls `a`; when the two share a type the body still checks and
computes the wrong result. Names the effect does not declare, and blocks that
reach below the declared inputs, are left to the checker.

The block to write binds every input from the deepest one the block names up
to the top, so that every declared name holds the value the stack effect
gives it. Each declared name in the old block claims its input. The author's
reading is that the block names the top inputs and leaves the rest on the
stack, so the old block left, as the deepest of the inputs no name claims, as
many values as the body found on the stack below its names: the body now
pushes those first. Each undeclared name stands for one of the other
unclaimed inputs, in order, and the body writes that input's name for it.
When the old block was a reordering of the new one, the body stays as it
is. -/
private def misorderedInputLocals (word : WordDefinition) (written : List Item) :
    Option (LocatedName × LocalsBlock) :=
  match word.body with
  -- A block that repeats a name is refused as `firth.name.duplicate-local`,
  -- which says more.
  | .locals names _ _ :: _ =>
      if (names.map (·.name)).eraseDups.length != names.length then none else
      let inputs := word.effect.input.filterMap fun
        | .value name type _ => some (name, StackEffect.typeOfTree type.tree .many)
        | .row _ _ => none
      if names.length > inputs.length then none else
      let start := inputs.length - names.length
      let pairs := names.zip (inputs.drop start)
      let declared := inputs.map (·.1)
      (pairs.find? fun (bound, input, _) => declared.contains bound.name && bound.name != input).map
        fun (bound, _) =>
          -- The deepest input the block names, by the name the effect gives it.
          let first := (names.filterMap fun name => declared.idxOf? name.name).foldl min start
          let positions := (List.range declared.length).filter (first ≤ ·)
          -- A declared name claims the first input with that label the new
          -- block binds; a label the effect repeats is claimed once.
          let (claimed, fresh) := names.foldl (init := (([] : List Nat), ([] : List String)))
            fun (claimed, fresh) name =>
              match positions.find? fun index => declared[index]? == some name.name && !claimed.contains index with
              | some index => (claimed ++ [index], fresh)
              | none => (claimed, fresh ++ [name.name])
          let unclaimed := positions.filter (!claimed.contains ·)
          -- Names the body uses that the old block does not bind, words it
          -- calls and inner locals, which a new binder must not shadow. They
          -- are read from the body as written, before word names are
          -- resolved, since the author edits that text. The old block's
          -- names that are to be renamed are reserved too, so that a
          -- numbered binder is never one of them (`b2` for a repeated `b`
          -- where the old block binds `b2` to another input).
          let items := match written with
            | .locals _ items _ :: _ => items
            | _ => []
          let reserved := (bodyNames items).filter (fun name => !names.any (·.name == name)) ++ fresh
          -- A name to rename that an inner block binds again means two
          -- things in the body, so "write `b` for `x`" would be read for
          -- both: no edit is stated.
          let rebound := fresh.any fun name => (innerBinders items).contains name
          let binders := localBinders declared reserved
          let binder (index : Nat) : String := binders[index]?.getD ""
          (bound, { word := word.name
                    pairs := pairs.map fun (bound, input, type) => (bound.name, input, type)
                    block := binders.drop first
                    renames := fresh.zip ((unclaimed.drop (start - first)).map binder)
                    prelude := (unclaimed.take (start - first)).map binder
                    rebound })
  | _ => none

private partial def renameItems (renames : List (String × String)) : List Item → List Item
  | [] => []
  | .word name span :: rest => .word ((renames.lookup name).getD name) span :: renameItems renames rest
  | .quotation items span :: rest => .quotation (renameItems renames items) span :: renameItems renames rest
  | .locals names items span :: rest =>
      .locals names (renameItems renames items) span :: renameItems renames rest
  | .matchOn type arms keyword span :: rest =>
      .matchOn type (arms.map fun arm => { arm with body := renameItems renames arm.body }) keyword span ::
        renameItems renames rest
  | item :: rest => item :: renameItems renames rest

/-- The word with the edit `block` states applied, as an author reading the
diagnostic would apply it: the new block, each renamed name written in its
place throughout the body, and the prelude names first. -/
def applyLocalsBlock (word : WordDefinition) (block : LocalsBlock) : WordDefinition :=
  match word.body with
  | .locals _ items span :: rest =>
      let names := block.block.map fun name => ({ name := name, span := span } : LocatedName)
      let prelude := block.prelude.map fun name => Item.word name span
      { word with body := .locals names (prelude ++ renameItems block.renames items) span :: rest }
  | _ => word

/-- Every word whose opening `locals` block binds its inputs out of order,
refused as one `firth.name.locals-order` error at the first such name, so an
author sees each block to fix in one report. `written` gives the words as
written, before their names are resolved. -/
def checkInputLocals (words : List WordDefinition) (written : List WordDefinition := words) :
    Except ParseError Unit :=
  let body (word : WordDefinition) : List Item :=
    ((written.find? (·.name == word.name)).map (·.body)).getD word.body
  match words.filterMap fun word => misorderedInputLocals word (body word) with
  | [] => pure ()
  | blocks@((bound, block) :: _) =>
      throw { code := "firth.name.locals-order", primary := bound.span, cause := .validation,
              actual := some block.word, localsBlocks := blocks.map (·.2) }

/-- `resolveEach`, with what resolves another body in the place of each word. -/
def resolveBodies (declarations : List Declaration) (external : String → Bool := fun _ => false)
    (imported : List ImportedName := []) (importedTypes : List ImportedType := []) :
    Except ParseError (List ((WordDefinition × Option ParseError) × BodyResolver) × Option ParseError) := do
  let words := collectWords declarations
  let vocabularies := collectVocabularies "" declarations
  checkUnique ((ownNames declarations).map fun name => (name.key, name.span))
  checkUnique (vocabularies ++ declaredTypeKeys declarations)
  let (exported, hidden) := imported.partition (·.exported)
  let (visibleTypes, hiddenTypes) := importedTypes.partition (·.exported)
  let types : TypeScope :=
    { types := (resolveTypes declarations importedTypes).1 ++ visibleTypes.map (·.type), hidden := hiddenTypes }
  -- A vocabulary of an imported file is a `use` target when the file exports
  -- a word of it.
  let importedVocabularies := ((exported.map (·.name) ++ visibleTypes.map (·.type.key)).filterMap fun name =>
    match name.splitOn "." with
    | vocabulary :: _ :: _ => some vocabulary
    | _ => none).eraseDups
  let ownVocabularies := vocabularies.map (·.1)
  let withExports := withExports imported importedTypes
  let (resolved, stop) := resolveScope (words.map (·.name) ++ exported.map (·.name))
    (ownVocabularies ++ importedVocabularies.filter (!ownVocabularies.contains ·)) hidden types external "" []
    declarations
  pure (resolved.map fun ((word, error), resolve) => ((word, error.map withExports), resolve), stop.map withExports)

/-- Name resolution word by word. Duplicate canonical names are refused for
the whole file. Otherwise each word comes back with its body resolved, or as
written together with the first name in it that does not resolve, and a bad
`use` declaration comes last, ending the words that could be resolved.
Local names remain sugar; they must not be rewritten into dictionary calls.
`external` names words the caller's environment defines outside the file; any
other reference without a candidate is refused as `firth.name.unresolved`. -/
def resolveEach (declarations : List Declaration) (external : String → Bool := fun _ => false)
    (imported : List ImportedName := []) (importedTypes : List ImportedType := []) :
    Except ParseError (List (WordDefinition × Option ParseError) × Option ParseError) :=
  (resolveBodies declarations external imported importedTypes).map fun (words, stop) => (words.map (·.1), stop)

/-- Each `export` name that is neither a word or type this file declares nor
a type a file it imports exports (`firth.name.unresolved`), that is an
operation of a type, which its type's export brings
(`firth.name.export-operation`), or that is listed again
(`firth.name.duplicate-export`), in source order. -/
def checkExports (declarations : List Declaration) (importedTypes : List ImportedType := []) :
    List ParseError :=
  let types := (resolveTypes declarations importedTypes).1 ++
    (importedTypes.filter (·.exported)).map (·.type)
  let words := (collectWords declarations).map (·.name) ++ types.map (·.key)
  let operationOf (name : String) := types.find? fun type =>
    name.startsWith (type.key ++ ".") && type.hasOperation (name.drop (type.key.length + 1)).toString
  let (_, errors) := (exportedNames declarations).foldl (init := (([] : List String), ([] : List ParseError)))
    fun (seen, errors) name =>
      if let some type := operationOf name.name then
        (seen, errors ++ [{ nameError "firth.name.export-operation" name.name name.span with
          expected := some type.key }])
      else if let some type := importedTypes.find? fun type =>
          !type.exported && writtenName type.type.key == name.name && !words.contains name.name then
        (seen, errors ++ [{ nameError "firth.name.not-exported" name.name name.span with
          files := [type.via, type.source].eraseDups, expected := some name.name }])
      else if !words.contains name.name then (seen, errors ++ [nameError "firth.name.unresolved" name.name name.span])
      else if seen.contains name.name then
        (seen, errors ++ [nameError "firth.name.duplicate-export" name.name name.span])
      else (seen ++ [name.name], errors)
  errors

/-- Resolve lexical imports and canonical word names before erasure/checking,
refusing at the first error in the source (`resolveEach`). -/
def resolveNames (declarations : List Declaration) (external : String → Bool := fun _ => false) :
    Except ParseError (List WordDefinition) := do
  let (words, stop) ← resolveEach declarations external
  match words.findSome? (·.2), stop with
  | some error, _ => throw error
  | none, some error => throw error
  | none, none => pure (words.map (·.1))

end Firth.Elaborator
