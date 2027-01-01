import elaborator.Firth.PrivateNames

/-!
Programs of several files (`dec.multi-file-imports`), some of which may come
from the standard library (`dec.standard-library-imports`).

A file names the files it uses with `import "path";` and offers words to them
with `export name ...;`. This module finds the files of a program, puts them
in their load order, and checks them one at a time with the single-file
pipeline: each against the declared effects of the words its direct imports
export. Then it gives the names a file keeps to itself the file's mark
(`dec.private-names`), so that they meet no other file's. It never reads the file system; the caller supplies every file.
-/

namespace Firth.Elaborator

/-- One source file of a program: its path, normalised relative to the
source root, or `std:` and its path in the standard library, and its text. -/
structure Source where
  path : String
  text : String
  deriving Repr, BEq

private def pathChar (c : Char) : Bool :=
  ('a' ≤ c && c ≤ 'z') || ('A' ≤ c && c ≤ 'Z') || ('0' ≤ c && c ≤ '9') ||
    c == '.' || c == '_' || c == '-'

/-- The directories of a normalised path, outermost first. -/
private def directoryOf (path : String) : List String :=
  (path.splitOn "/").dropLast

/-- What the path of a standard library file starts with. `:` is allowed
nowhere else in an import path, so no file of a program's own has such a path. -/
def libraryPrefix : String := "std:"

/-- Whether a normalised path names a file of the standard library. -/
def inLibrary (path : String) : Bool := path.startsWith libraryPrefix

/-- `target` from `directories`, normalised relative to the root that those are
under, or `none` when it is not a relative import path or climbs above that
root. -/
private def resolveFrom (directories : List String) (target : String) : Option String :=
  let segments := target.splitOn "/"
  let fileName := segments.getLast?.getD ""
  if segments.any (·.isEmpty) || !target.all (fun c => c == '/' || pathChar c) ||
      !fileName.endsWith ".firth" || fileName.length ≤ ".firth".length then none
  else
    let step (directories : Option (List String)) (segment : String) : Option (List String) :=
      directories.bind fun directories =>
        if segment == "." then some directories
        else if segment == ".." then
          if directories.isEmpty then none else some directories.dropLast
        else some (directories ++ [segment])
    (segments.foldl step (some directories)).map ("/".intercalate ·)

/-- The path `target` names when written in the file at `importer`, or `none`
when it is not an import path: empty, absolute, with an empty segment or
another character than ASCII letters, digits, `.`, `_` and `-`, not ending in a
`.firth` file name, or climbing above its root. That root is the source root,
which the path is normalised relative to. After `std:`, and for a relative path
in a file of the standard library, it is the library's own root, and the path
starts with `std:`. No other prefix is one. -/
def resolveImportPath (importer target : String) : Option String :=
  if inLibrary target then
    (resolveFrom [] (target.drop libraryPrefix.length).toString).map (libraryPrefix ++ ·)
  else if inLibrary importer then
    (resolveFrom (directoryOf (importer.drop libraryPrefix.length).toString) target).map (libraryPrefix ++ ·)
  else resolveFrom (directoryOf importer) target

/-- What the loader says of the standard library when an import needs it said:
the elaborator reads no file, so it cannot know. Both are empty otherwise. -/
structure Library where
  /-- The library's files, as `std:` paths, for an import of one that is not
  there. -/
  files : List String := []
  /-- Other paths of files of the library, under the source root or through a
  link inside the library, each with the file's own `std:` path. An import may
  not reach a library file this way. -/
  reached : List (String × String) := []
  deriving Repr, BEq

/-- Whether `path` is already a normalised path, relative to the source root or
of a standard library file. -/
def normalisedPath (path : String) : Bool :=
  resolveImportPath "" path == some path

/-- A file of the program in its load order. `declarations` is `none` when the
file does not parse; checking it then reports why. `imports` are the files
its valid imports name, each with its declaration, and `errors` the import
errors found in it. -/
structure LoadedFile where
  source : Source
  declarations : Option (List Declaration)
  imports : List (ImportDecl × String) := []
  errors : List ParseError := []

private def importError (code : String) (decl : ImportDecl) (files : List String := []) :
    ParseError :=
  { code, primary := decl.span, actual := some decl.path, cause := .validation, files }

private def importsOf (declarations : List Declaration) : List ImportDecl :=
  declarations.filterMap fun
    | .import decl => some decl
    | _ => none

private structure LoadState where
  /-- Files whose imports are being loaded, outermost first. -/
  active : List String := []
  /-- Loaded files, in load order. -/
  loaded : List LoadedFile := []

/-- For a file that does not parse, its declarations, where the parser can say
them (`BrokenWord.declarations`), and a file with its imports alone. -/
def importsOfBroken (source : Source) : Option (List Declaration × Source) := do
  -- Before it is parsed, as a long number takes long there.
  if source.text.utf8ByteSize > Brackets.Size.most.characters || !(sizeOfSource source.text).fits then none else
  let .failure [error] := parse source.text | none
  let declarations ← (← brokenWord source.text error).declarations
  pure (declarations, { source with text := "\n".intercalate ((importsOf declarations).map fun decl => s!"import \"{decl.path}\";") })

/-- The files that `source` imports, when it parses. -/
def importedFiles (source : Source) : List String :=
  match parse source.text with
  | .success file => (importsOf file.declarations).filterMap fun decl => resolveImportPath source.path decl.path
  | .failure _ => []

/-- Loads `source` and, first, every file it imports that is not loaded yet,
following its imports in the order they are written. -/
private partial def load (files : List Source) (library : Library) (source : Source)
    (state : LoadState) : LoadState :=
  match parse source.text with
  | .failure _ =>
      { state with loaded := state.loaded ++ [{ source, declarations := none }] }
  | .success file =>
      let state := { state with active := state.active ++ [source.path] }
      -- `named` holds every file an import of this one has named so far,
      -- whether or not it could be loaded, so a repeat is reported as one.
      let (state, imports, errors, _) := (importsOf file.declarations).foldl
        (init := (state, ([] : List (ImportDecl × String)), ([] : List ParseError), ([] : List String)))
        fun (state, imports, errors, named) decl =>
          -- The library's files, for a wrong name of one.
          let known := if inLibrary decl.path || inLibrary source.path then library.files else []
          match resolveImportPath source.path decl.path with
          | none => (state, imports, errors ++ [importError "firth.name.import-path" decl known], named)
          | some target =>
              if named.contains target then
                (state, imports, errors ++ [importError "firth.name.duplicate-import" decl [target]], named)
              else
                let named := named ++ [target]
                if state.active.contains target then
                  let cycle := state.active.drop (state.active.idxOf target) ++ [target]
                  (state, imports, errors ++ [importError "firth.name.import-cycle" decl cycle], named)
                else if state.loaded.any (·.source.path == target) then
                  (state, imports ++ [(decl, target)], errors, named)
                else match files.find? (·.path == target) with
                  | none =>
                      let error := match library.reached.lookup target with
                        | some path => importError "firth.name.import-library" decl [path]
                        | none => importError "firth.name.import-not-found" decl (target :: known)
                      (state, imports, errors ++ [error], named)
                  | some imported => (load files library imported state, imports ++ [(decl, target)], errors, named)
      { active := state.active.dropLast
        loaded := state.loaded ++ [{ source, declarations := some file.declarations, imports, errors }] }

/-- The files of the program whose root is `root`, in load order: each file
after every file it imports, the root last. `files` are the other files
available, by normalised path; the ones the program does not import are left
out. `library` is what the errors may say of the standard library. -/
def loadProgram (root : Source) (files : List Source) (library : Library := {}) : List LoadedFile :=
  (load files library root {}).loaded

/-- A name a file exports, with what an `export` lists to offer it, and the
file it is defined in. -/
private structure Offered where
  key : String
  owner : String
  source : String

/-- What a file's program and its importers have of it: every name that it or
a file it imports, directly or not, exports; and those that its own importers
can write. -/
private structure Exports where
  path : String
  all : List Offered
  visible : List Offered

/-- The names of a loaded file that clash with another's: two files of one
program may not export one name, and a file may not define a name that a file
it imports exports to it, since the name would mean two things there. They are
reported as `firth.name.duplicate-canonical` in the first file whose program
holds both: at the import that brings the second in, or at the word when the
file defines it itself. A file's set keeps the first file for each key, so a
collision is reported once, and a file that imports one where it was reported
gets `firth.name.import-failed` instead. A name that a file does not export
clashes with none that the file cannot see. -/
private def collisions (loaded : List LoadedFile) : List (String × List ParseError) :=
  let step (done : List Exports × List (String × List ParseError)) (file : LoadedFile) :=
    let (known, errors) := done
    let imports := file.imports.filterMap fun (decl, path) => (known.find? (·.path == path)).map (decl, ·)
    let (brought, found) := imports.foldl (init := (([] : List Offered), ([] : List ParseError)))
      fun (brought, found) (decl, exports) =>
        exports.all.foldl (init := (brought, found)) fun (brought, found) name =>
          match brought.find? (·.key == name.key) with
          | some other =>
              if other.source == name.source then (brought, found)
              else (brought, found ++ [{ code := "firth.name.duplicate-canonical", primary := decl.span
                                         actual := some name.key, cause := .validation, files := [other.source, name.source] }])
          | none => (brought ++ [name], found)
    let seen := imports.flatMap (·.2.visible)
    let own := (file.declarations.map ownNames).getD []
    let found := found ++ own.filterMap fun name =>
      ((if name.exported then brought else seen).find? (·.key == name.key)).map fun other =>
        { code := "firth.name.duplicate-canonical", primary := name.span, actual := some name.key
          cause := .validation, files := [other.source] }
    let offered := own.filterMap fun name =>
      if name.exported then some { key := name.key, owner := name.owner, source := file.source.path } else none
    let listed := ((file.declarations.map exportedNames).getD []).map (·.name)
    (known ++ [{ path := file.source.path
                 all := brought ++ offered.filter fun name => !brought.any (·.key == name.key)
                 visible := offered ++ seen.filter (listed.contains ·.owner) }],
      errors ++ [(file.source.path, found.filter (!repeats found ·))])
  (loaded.foldl step ([], [])).2
where
  /-- Whether `error` is about an operation of a type that another of `errors`
  reports for the same files. -/
  repeats (errors : List ParseError) (error : ParseError) : Bool :=
    errors.any fun type => type.primary == error.primary && type.files == error.files &&
      match type.actual, error.actual with
      | some key, some operation => operation.startsWith (key ++ ".")
      | _, _ => false

/-- What a loaded file gives the files that import it, where `imported` is
what its own imports give it. Its words come with their stack effects, whose
types have their canonical keys. Its types come with every type they are made
of, those of other files included, which an importer can hold and pass on but
not name; the ones the file lists in an `export`, its own or imported, can be
named. -/
def interfaceOf (file : LoadedFile) (imported : ImportedNames) : ImportedNames :=
  match file.declarations with
  | none => {}
  | some declarations =>
      let exported := (exportedNames declarations).map (·.name)
      let words : List WordDefinition := match resolveEach declarations (fun _ => true)
          (imported.words.map fun word => { name := word.name, exported := word.exported, source := word.source })
          imported.types with
        | .ok (words, _) => words.map (·.1)
        | .error _ => []
      { words := words.map fun word =>
          { name := word.name, effect := word.effect, exported := exported.contains word.name
            source := file.source.path }
        types := ((resolveTypes declarations imported.types).1.map fun type =>
            { type, exported := exported.contains type.key, via := file.source.path, source := file.source.path }) ++
          imported.types.map fun type =>
            { type with exported := type.exported && exported.contains type.type.key, via := file.source.path } }

/-- What several files give a file that imports them all. A type two of them
bring is one type, which can be named when either exports it. -/
def joinInterfaces (interfaces : List ImportedNames) : ImportedNames :=
  { words := interfaces.flatMap (·.words)
    types := (interfaces.flatMap (·.types)).foldl (init := []) fun types type =>
      match types.find? (·.type.key == type.type.key) with
      | none => types ++ [type]
      | some earlier =>
          if earlier.exported || !type.exported then types
          else types.map fun other => if other.type.key == type.type.key then type else other }

/-- The names of a file that get a mark, where `root` is the program's root and
`loaded` its files (`dec.private-names`). A library file, which exports
something or is in the standard library, has its file's on every name it does
not export, so that its words are the same in every program and alone. So has
any other imported file. A root that exports nothing is a program, and keeps
its names; one that a file it does not import exports gets `programMark`, so
that the library's stays as it is. -/
def renamingOf (root : Source) (loaded : List LoadedFile) (file : LoadedFile) (types : List DeclaredType) : Renaming :=
  let declarations := file.declarations.getD []
  let path := file.source.path
  if path != root.path || inLibrary path || !(exportedNames declarations).isEmpty then
    privateNames declarations types (fileMark path)
  else
    let elsewhere := (loaded.filter (·.source.path != path)).flatMap fun file =>
      ((ownNames (file.declarations.getD [])).filter (·.exported)).map (·.key)
    privateNames declarations types programMark (·.any elsewhere.contains)

/-- Checks a program file by file in load order. `check` checks one file
against the words of its direct imports, as `elaborateWith` does, and
`report` renders an import error of that file. A file with import errors is
refused with them and with any collision in its program; a file that imports a refused file is not checked, not
even for collisions, and is refused with `firth.name.import-failed` at each
such import; a file whose program holds a clash is refused with it
(`collisions`). Every other file is checked, with its names as it writes them.
The program is accepted with each file's checked words, in load order, when
every file is, and then has the names of `renamingOf`. -/
private def elaborateLoaded {α : Type} (check : Source → ImportedNames → Except (List α) CheckedProgram)
    (report : Source → ParseError → α) (root : Source) (loaded : List LoadedFile) :
    Except (List α) (List (Source × CheckedProgram)) :=
  let clashes := collisions loaded
  let (outcomes, _) := loaded.foldl
    (init := (([] : List (Source × Except (List α) CheckedProgram)), ([] : List (String × ImportedNames))))
    fun (outcomes, interfaces) file =>
      let clash := ((clashes.find? (·.1 == file.source.path)).map (·.2)).getD []
      let refused := file.imports.filter fun (_, path) =>
        outcomes.any fun (source, outcome) => source.path == path && outcome matches .error _
      let declarations := file.declarations.getD []
      let (imported, back) := (joinInterfaces (file.imports.filterMap fun (_, path) => interfaces.lookup path)).apart
        ((ownNames declarations).map (·.key))
      let outcome : Except (List α) CheckedProgram :=
        if !file.errors.isEmpty then .error ((file.errors ++ clash).map (report file.source))
        else if !refused.isEmpty then
          .error (refused.map fun (decl, path) => report file.source
            (importError "firth.name.import-failed" decl [path]))
        else if !clash.isEmpty then .error (clash.map (report file.source))
        else check file.source imported
      match outcome with
      | .ok program =>
          let names := (renamingOf root loaded file program.types).and back
          (outcomes ++ [(file.source, .ok (names.inChecked program))],
            interfaces ++ [(file.source.path, names.inImported (interfaceOf file imported))])
      -- Only the interface of a file that was accepted is read.
      | .error _ => (outcomes ++ [(file.source, outcome)], interfaces)
  match outcomes.flatMap (fun (_, outcome) => match outcome with | .error diagnostics => diagnostics | .ok _ => []) with
  | [] =>
      let programs := outcomes.filterMap fun (source, outcome) => match outcome with
        | .ok program => some (source, program)
        | .error _ => none
      let faults := joinFaults (programs.zip loaded |>.map fun ((source, program), file) =>
        (source.path, ((ownNames (file.declarations.getD [])).filter (·.exported)).map (·.key), program))
      if faults.isEmpty then .ok programs else
        .error (faults.filterMap fun (path, error) =>
          (loaded.find? (·.source.path == path)).map fun file => report file.source error)
  | diagnostics => .error diagnostics

/-- What the imports of a file that does not parse give it, for the hint of its
error only (`withBrackets`). Nothing is said of them, and they are not checked.
They are not `known` when one of them cannot be read, a name clashes, or the
files are not small together (`Brackets.Size.most`). -/
private def importedByBroken (source : Source) (files : List Source) (library : Library) : ImportedNames :=
  let found : Option ImportedNames := do
    if (files.map (·.text.utf8ByteSize)).sum > Brackets.Size.most.characters then none else
    let (declarations, imports) ← importsOfBroken source
    let loaded := loadProgram imports files library
    if loaded.any fun file => file.declarations.isNone || !file.errors.isEmpty then none else
    let others := (loaded.map (·.source)).filter (·.path != source.path)
    if !(others.foldl (·.and <| sizeOfSource ·.text) (sizeOfSource source.text)).fits then none else
    let loaded := loaded.map fun file =>
      if file.source.path == source.path then { file with declarations := some declarations } else file
    let check (file : Source) (imported : ImportedNames) : Except (List (Option ImportedNames)) CheckedProgram :=
      if file.path == source.path then .error [some imported] else
      let declarations := ((loaded.find? (·.source.path == file.path)).bind (·.declarations)).getD []
      .ok { words := [], types := (resolveTypes declarations imported.types).1 }
    match elaborateLoaded check (fun _ _ => none) source loaded with
    | .error [imported] => imported
    | _ => none
  found.getD { known := false }

@[inherit_doc elaborateLoaded]
def elaborateProgram {α : Type} (check : Source → ImportedNames → Except (List α) CheckedProgram)
    (report : Source → ParseError → α) (root : Source) (files : List Source)
    (library : Library := {}) : Except (List α) (List (Source × CheckedProgram)) :=
  let loaded := loadProgram root files library
  -- Only the first file that does not parse, so that the work does not grow
  -- with the number of files.
  let searched := (loaded.find? (·.declarations.isNone)).map (·.source.path)
  let check (source : Source) (imported : ImportedNames) :=
    let broken := loaded.any fun file => file.source.path == source.path && file.declarations.isNone
    check source (if !broken then imported else if searched == some source.path then importedByBroken source files library
      else { known := false })
  elaborateLoaded check report root loaded

end Firth.Elaborator
