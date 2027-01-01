import Lean.Data.Json
import elaborator.Firth.Imports
import agent.Firth.Agent.JsonMembers

/-!
The source loader (`lake exe firthSources`): reads a program's root file and
every file it imports, transitively, from a directory on disk and from the
standard library, and returns them as the source part of a `firth.source.v1`
request (`source_path`, `source_text`, `files` and, for the messages of import
errors, `library`). The elaborator itself never reads the file system
(`dec.multi-file-imports`).

Request: `{"request_id", "source_root", "source_path"}`, where `source_root`
is a directory and `source_path` the root file's path relative to it, and
optionally `library_root`, the standard library's directory, by default the one
that comes with this executable (`defaultLibrary`). A root that imports files
must have a normalised path, since its imports resolve against it; one that
imports nothing may have any name. Imports are found with the elaborator's own
parser and path rules (`Firth.Elaborator.loadProgram`), so the loader and the
checker cannot disagree on which files a program has. An import naming no file
on disk is left out, and the elaborator reports it as
`firth.name.import-not-found`. A file whose real path is outside the source
root, through a symbolic link for example, or that is not UTF-8, is an error.

A file of the standard library has one path, `std:` and its path there,
wherever the library is and however the file was reached
(`dec.standard-library-imports`): the root file takes that path when it is one,
and an import that reaches one by another path, relative or through a link
inside the library, is left out and refused by the elaborator
(`firth.name.import-library`), since the two names would make two files of it.
-/

namespace Firth.Agent.Sources

open Lean
open Firth.Elaborator

private def quote (value : String) : String := (Json.str value).compress

private def obj (values : List (String × String)) : String :=
  "{" ++ ",".intercalate (values.map fun (key, value) => quote key ++ ":" ++ value) ++ "}"

private def arr (values : List String) : String := "[" ++ ",".intercalate values ++ "]"

private def str (values : List (String × Json)) (name : String) : Except String String :=
  match values.find? (·.1 == name) with
  | some (_, .str value) => if value.isEmpty then .error s!"request.{name}: empty string" else pure value
  | some _ => .error s!"request.{name}: expected string"
  | none => .error s!"request: missing {name}"

/-- Where this executable is, and so where what comes with it is. -/
inductive Home where
  /-- In the checkout at `root` that built it, as `<root>/.lake/build/bin/<name>`. -/
  | checkout (root : System.FilePath)
  /-- Installed under `top`, as `<top>/bin/<name>`, from an archive of
  `tools/release/make_archive.py`. -/
  | installed (top : System.FilePath)

/-- The home of this executable, by its real path, so that a link to it changes
nothing. Only its place decides, not what is found there: a missing part is
reported and never looked for elsewhere, where another version's might be. -/
def home : IO Home := do
  let app ← IO.appPath
  let some bin := app.parent | throw <| IO.userError "cannot locate this executable"
  let some top := bin.parent | throw <| IO.userError "cannot locate this executable"
  match top.fileName, top.parent >>= (·.fileName), top.parent >>= (·.parent) with
  | some "build", some ".lake", some root => pure (.checkout root)
  | _, _, _ => pure (.installed top)

/-- The checkout this executable was built in, if it is still there. -/
def checkout : IO (Option System.FilePath) := do
  match ← home with
  | .checkout root => pure (some root)
  | .installed _ => pure none

/-- Where an installed toolchain keeps what is not a command. -/
def Home.libraryDir (top : System.FilePath) : System.FilePath := top / "lib" / "firth"

/-- Where the standard library that comes with this executable is, whether or
not it is there: `stdlib` in its checkout, `lib/firth/stdlib` where it is
installed. -/
def defaultLibrary : IO System.FilePath := do
  match ← home with
  | .checkout root => pure (root / "stdlib")
  | .installed top => pure (Home.libraryDir top / "stdlib")

/-- A program read from disk. -/
structure Program where
  main : Source
  /-- The files it imports, in load order. -/
  files : List Source
  /-- What an import error needs said of the standard library. -/
  library : Library := {}

/-- What is at a path of the program. -/
private inductive Found where
  | text (text : String)
  /-- A file of the standard library, by its `std:` path, reached by another
  path: one from the source root, or a link inside the library. -/
  | libraryFile (path : String)
  | absent

/-- The path of `real` under the directory `root`, both real paths. -/
private def under? (root real : String) : Option String :=
  let rootPrefix := if root.endsWith "/" then root else root ++ "/"
  if real.startsWith rootPrefix then some (real.drop rootPrefix.length).toString else none

/-- The text of the file at `real`; `path` names it in an error. -/
private def readText (path : String) (real : System.FilePath) : IO String := do
  match String.fromUTF8? (← IO.FS.readBinFile real) with
  | some text => pure text
  | none => throw <| IO.userError s!"{path} is not UTF-8"

/-- Reads the standard library file `path`, a `std:` path. A link inside the
library gives a file a second path there; only the real one names it. -/
private def readLibrary (library path : String) : IO Found := do
  let full := System.FilePath.mk library / (path.drop libraryPrefix.length).toString
  if !(← full.pathExists) then return .absent
  let real ← IO.FS.realPath full
  let some inside := under? library real.toString
    | throw <| IO.userError s!"{path} is outside the standard library {library}"
  if ← real.isDir then return .absent
  if libraryPrefix ++ inside != path then return .libraryFile (libraryPrefix ++ inside)
  .text <$> readText path real

/-- Reads the file at `path`, relative to the source root whose real path is
`root`. `library` is the real path of the standard library. -/
private def readSource (library : Option String) (root path : String) : IO Found := do
  -- Not `root / path`, which is `path` alone when that is absolute.
  let full : System.FilePath := (if root.endsWith "/" then root else root ++ "/") ++ path
  if !(← full.pathExists) then return .absent
  let real ← IO.FS.realPath full
  if let some inside := library.bind (under? · real.toString) then
    return if ← real.isDir then .absent else .libraryFile (libraryPrefix ++ inside)
  if (under? root real.toString).isNone then
    throw <| IO.userError s!"{path} is outside the source root"
  if ← real.isDir then return .absent
  .text <$> readText path real

/-- The files of the standard library that can be imported, as `std:` paths in
order, without the links among them, which are no names of a file. Only for a
message, so a directory that cannot be read lists nothing. -/
private def libraryFiles (library : String) : IO (List String) := do
  let isReal (path : System.FilePath) : IO Bool := do
    match ← (IO.FS.realPath path).toBaseIO with
    | .ok real => pure (real == path)
    | .error _ => pure false
  match ← (System.FilePath.walkDir library isReal).toBaseIO with
  | .error _ => pure []
  | .ok entries =>
      let files ← entries.toList.filterM isReal
      let paths := files.filterMap fun file =>
        ((under? library file.toString).map (libraryPrefix ++ ·)).filter normalisedPath
      pure (paths.mergeSort (· ≤ ·))

/-- The root file and the files it imports, in load order without the root.
Imports resolve against the root's path, so a root that imports a file must
have a normalised relative path; one that imports nothing may have any name
inside the source root, such as `my program.firth`. `libraryRoot` is the
standard library's directory, `defaultLibrary` when it is not given. -/
def load (sourceRoot sourcePath : String) (libraryRoot : Option String := none) : IO Program := do
  let root := (← IO.FS.realPath sourceRoot).toString
  if !(← System.FilePath.isDir root) then throw <| IO.userError "source_root is not a directory"
  -- One that is named must be there; the default is missed only by a program
  -- that imports from it.
  let libraryDir : System.FilePath ← match libraryRoot with
    | some dir => pure (System.FilePath.mk dir)
    | none => defaultLibrary
  let library : Option String ← if ← libraryDir.isDir then
      pure (some (← IO.FS.realPath libraryDir).toString)
    else if libraryRoot.isSome then
      throw <| IO.userError s!"there is no standard library at {libraryDir}: it is not a directory"
    else pure none
  let read (path : String) : IO Found := do
    if !inLibrary path then return ← readSource library root path
    let some library := library
      | throw <| IO.userError s!"`{path}` is imported, but there is no standard library at {libraryDir}, where this toolchain's own should be"
    readLibrary library path
  if inLibrary sourcePath then
    throw <| IO.userError s!"{sourcePath} has a name that starts with `{libraryPrefix}`, which only the standard library's files have"
  let main : Source ← match ← read sourcePath with
    | .text text => pure { path := sourcePath, text }
    | .libraryFile path => match ← read path with
      | .text text => pure { path, text }
      | _ => throw <| IO.userError s!"{sourcePath} does not exist"
    | .absent => throw <| IO.userError s!"{sourcePath} does not exist"
  if !normalisedPath main.path then
    let imports := (loadProgram main []).any fun file =>
      file.source.path == main.path &&
        (file.declarations.getD []).any (· matches .import _)
    if imports then
      throw <| IO.userError s!"source_path {main.path} imports files, so it must be a normalised relative .firth path"
    return { main, files := [] }
  -- Load what is known, read every import that was not found, and repeat
  -- until a round finds no new file.
  let mut files : List Source := []
  let mut absent : List String := []
  let mut reached : List (String × String) := []
  repeat
    let wanted := ((loadProgram main files).flatMap (·.errors)).filterMap fun error =>
      if error.code == "firth.name.import-not-found" then error.files.head? else none
    let fresh := wanted.eraseDups.filter (!absent.contains ·)
    if fresh.isEmpty then break
    for path in fresh do
      match ← read path with
      | .text text => files := files ++ [{ path, text }]
      | .libraryFile name =>
          absent := absent ++ [path]
          reached := reached ++ [(path, name)]
      | .absent => absent := absent ++ [path]
  let loaded := loadProgram main files { reached }
  -- The hint of a syntax error may ask what the file imports
  -- (`importedByBroken`). An import that cannot be read is no error then.
  -- It asks nothing of a program that is not small.
  let mut asked : List Source := []
  if let some (_, imports) := (loaded.find? (·.declarations.isNone)).bind (importsOfBroken ·.source) then
    let most := Firth.Elaborator.Brackets.Size.most
    let mut wanted := importedFiles imports
    let mut seen := [imports.path]
    let mut characters := 0
    repeat
      let path :: rest := wanted | break
      wanted := rest
      if seen.contains path then continue
      seen := path :: seen
      let file ← match (main :: files).find? (·.path == path) with
        | some file => pure (some file)
        | none => match ← (read path).toBaseIO with
          | .ok (.text text) =>
              let file : Source := { path, text }
              asked := asked ++ [file]
              pure (some file)
          | _ => pure none
      let some file := file | break
      characters := characters + file.text.utf8ByteSize
      if seen.length > most.files || characters > most.characters then break
      wanted := importedFiles file ++ wanted
  -- A wrong name of a library file is reported with the names there are.
  let misnamed := (loaded.flatMap (·.errors)).any fun error =>
    (error.code == "firth.name.import-not-found" && error.files.head?.any inLibrary) ||
      (error.code == "firth.name.import-path" && error.actual.any inLibrary)
  let known ← match library with
    | some library => if misnamed then libraryFiles library else pure []
    | none => pure []
  pure { main, files := (loaded.map (·.source) ++ asked).filter fun file => file.path != main.path
         library := { files := known, reached } }

/-- The `library` member of an elaborate request: nothing unless an import
error needs it. -/
def libraryMember (library : Library) : List (String × Json) :=
  if library == {} then [] else
    [("library", Json.mkObj [("files", .arr (library.files.map Json.str).toArray),
      ("reached", .arr (library.reached.map fun (source, path) =>
        Json.mkObj [("source_path", .str source), ("library_path", .str path)]).toArray)])]

def runRequest (input : String) : IO String := do
  match Firth.Agent.rejectDuplicateMembers input with
  | .ok () => pure ()
  | .error _ => throw <| IO.userError "duplicate or malformed JSON member"
  let json ← IO.ofExcept (Json.parse input)
  let values ← match json with
    | .obj values => pure values.toList
    | _ => throw <| IO.userError "request: expected object"
  if values.any (fun (key, _) => !["request_id", "source_root", "source_path", "library_root"].contains key) then
    throw <| IO.userError "request: unknown member"
  let requestId ← IO.ofExcept (str values "request_id")
  let libraryRoot ← if values.any (·.1 == "library_root") then
      some <$> IO.ofExcept (str values "library_root") else pure none
  let { main, files, library } ← load (← IO.ofExcept (str values "source_root"))
    (← IO.ofExcept (str values "source_path")) libraryRoot
  pure (obj ([("request_id", quote requestId), ("status", quote "success"),
    ("source_path", quote main.path), ("source_text", quote main.text),
    ("files", arr (files.map fun file =>
      obj [("source_path", quote file.path), ("source_text", quote file.text)]))] ++
    (libraryMember library).map fun (key, value) => (key, value.compress)))

/-- One request on stdin, one response on stdout; an error is reported as
`{"status": "error", "error": ...}` on stderr with exit status 1. -/
def main (args : List String) : IO UInt32 := do
  if !args.isEmpty then
    IO.eprintln "firthSources accepts stdin JSON only"
    return 2
  let input ← (← IO.getStdin).readToEnd
  try
    IO.println (← runRequest input)
    return 0
  catch error =>
    IO.eprintln (obj [("status", quote "error"), ("error", quote (toString error))])
    return 1

end Firth.Agent.Sources
