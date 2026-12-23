import elaborator.Firth.Pipeline

/-!
Programs of several files (`dec.multi-file-imports`), some of which may come
from the standard library (`dec.standard-library-imports`).

A file names the files it uses with `import "path";` and offers words to them
with `export name ...;`. This module finds the files of a program, puts them
in their load order, and checks them one at a time with the single-file
pipeline: each against the declared effects of the words its direct imports
export. It never reads the file system; the caller supplies every file.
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

/-- Every canonical key a loaded file brings into a program, with the path of
the file defining it: its own words and, before them, everything its imports
bring in. Two files defining one key are reported as
`firth.name.duplicate-canonical` in the first file whose program holds both:
at the import that brings the second in, or at the word when the file
defines it itself. A file's set keeps the first file for each key, so a
collision is reported once, and a file that imports one where it was
reported gets `firth.name.import-failed` instead. -/
private def collisions (loaded : List LoadedFile) : List (String × List ParseError) :=
  let step (done : List (String × List (String × String)) × List (String × List ParseError))
      (file : LoadedFile) :=
    let (closures, errors) := done
    let own : List (String × Span) := match file.declarations with
      | some declarations => (collectWords declarations).map (fun word => (word.name, word.span)) ++
          typeKeys declarations
      | none => []
    let (brought, found) := file.imports.foldl (init := (([] : List (String × String)), ([] : List ParseError)))
      fun (brought, found) (decl, path) =>
        let closure := ((closures.find? (·.1 == path)).map (·.2)).getD []
        closure.foldl (init := (brought, found)) fun (brought, found) (key, source) =>
          match brought.find? (·.1 == key) with
          | some (_, other) =>
              if other == source then (brought, found)
              else (brought, found ++ [{ code := "firth.name.duplicate-canonical", primary := decl.span
                                         actual := some key, cause := .validation, files := [other, source] }])
          | none => (brought ++ [(key, source)], found)
    let found := found ++ own.filterMap fun (key, span) =>
      (brought.find? (·.1 == key)).map fun (_, other) =>
        { code := "firth.name.duplicate-canonical", primary := span, actual := some key
          cause := .validation, files := [other] }
    let fresh := own.filter fun (key, _) => !brought.any (·.1 == key)
    (closures ++ [(file.source.path, brought ++ fresh.map fun (key, _) => (key, file.source.path))],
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

/-- Checks a program file by file in load order. `check` checks one file
against the words of its direct imports, as `elaborateWith` does, and
`report` renders an import error of that file. A file with import errors is
refused with them and with any collision in its program; a file that imports a refused file is not checked, not
even for collisions, and is refused with `firth.name.import-failed` at each
such import; a file whose program holds a key twice is refused with the
collision. Every other file is checked. The program is accepted with each file's checked words, in load
order, when every file is. -/
def elaborateProgram {α : Type} (check : Source → ImportedNames → Except (List α) CheckedProgram)
    (report : Source → ParseError → α) (root : Source) (files : List Source)
    (library : Library := {}) : Except (List α) (List (Source × CheckedProgram)) :=
  let loaded := loadProgram root files library
  let clashes := collisions loaded
  let (outcomes, _) := loaded.foldl
    (init := (([] : List (Source × Except (List α) CheckedProgram)), ([] : List (String × ImportedNames))))
    fun (outcomes, interfaces) file =>
      let clash := ((clashes.find? (·.1 == file.source.path)).map (·.2)).getD []
      let refused := file.imports.filter fun (_, path) =>
        outcomes.any fun (source, outcome) => source.path == path && outcome matches .error _
      let imported := joinInterfaces (file.imports.filterMap fun (_, path) => interfaces.lookup path)
      let outcome : Except (List α) CheckedProgram :=
        if !file.errors.isEmpty then .error ((file.errors ++ clash).map (report file.source))
        else if !refused.isEmpty then
          .error (refused.map fun (decl, path) => report file.source
            (importError "firth.name.import-failed" decl [path]))
        else if !clash.isEmpty then .error (clash.map (report file.source))
        else check file.source imported
      -- Only the interface of a file that was accepted is read.
      (outcomes ++ [(file.source, outcome)], interfaces ++ [(file.source.path,
        if outcome matches .ok _ then interfaceOf file imported else {})])
  match outcomes.flatMap (fun (_, outcome) => match outcome with | .error diagnostics => diagnostics | .ok _ => []) with
  | [] => .ok (outcomes.filterMap fun (source, outcome) => match outcome with
      | .ok program => some (source, program)
      | .error _ => none)
  | diagnostics => .error diagnostics

end Firth.Elaborator
