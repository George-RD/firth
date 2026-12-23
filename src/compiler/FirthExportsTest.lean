import compiler.Firth.ExportLean
import exports.All
import Lean.Data.Json

/-!
Checks that every kernel export under `src/exports/` is bound to its source
and to the VM image.

For each exported word this lowers the Lean `body` term again with
`Lowering.bodyDigest` and requires the recorded `bodyDigest`, then
re-elaborates the source and requires the types it declares and the
elaborator's program to equal the Lean terms structurally. The first ties the definition a proof would mention to
the image's digest; the second catches a rendering that would print stably but
denote a different program.
-/

namespace Firth.ExportsTest

open Firth.Compiler
open Firth.Interpreter

private def fail (message : String) : IO Unit := throw <| IO.userError message

private def digestOf (names : List String) (name : String) (program : Program) (types : Decls := []) :
    Except String String :=
  match Lowering.bodyDigest names name program types with
  | .ok digest => .ok (Digest.toHex digest)
  | .error error => .error error.message

/-- The instances `src/exports/manifest.json` asks for besides those a program
reaches, by module. -/
private def manifestInstances : IO (List (String × List String)) := do
  let text ← IO.FS.readFile "src/exports/manifest.json"
  let read : Except String (List (String × List String)) := do
    (← (← Lean.Json.parse text).getArr?).toList.mapM fun entry => do
      let asked := match entry.getObjVal? "instances" with
        | .ok asked => asked
        | .error _ => .arr #[]
      return (← (← entry.getObjVal? "module").getStr?,
        ← (← asked.getArr?).toList.mapM (·.getStr?))
  match read with
  | .ok modules => return modules
  | .error message => throw <| IO.userError s!"src/exports/manifest.json: {message}"

private def checkModule (asked : List (String × List String)) (module source : String) (types : Decls)
    (words : List (String × Program × String × String)) :
    IO Unit := do
  let names := words.map (·.1)
  if words.isEmpty then fail s!"{module}: exports no words"
  for (name, program, digest, _) in words do
    match digestOf names name program types with
    | .error message => fail s!"{module}.{name}: does not lower: {message}"
    | .ok actual =>
        if actual != digest then
          fail s!"{module}.{name}: body lowers to {actual}, recorded {digest}"
  -- The source and the files it imports, from the repository root.
  let { main, files, .. } ← Firth.Agent.Sources.load "." source
  -- The export is made with the instances the manifest asks for, by the names
  -- the source writes (`dec.private-names`). The others are reached by the
  -- program, and it cannot ask for those private to a file it imports.
  let some instances := asked.lookup module | fail s!"{module} is not in src/exports/manifest.json"
  let path := if files.isEmpty then source else main.path
  match ExportLean.exportedWords path main.text files instances with
  | .error message => fail s!"{module}: {source} no longer exports: {message}"
  | .ok { types := freshTypes, words := fresh } =>
      if freshTypes != types then
        fail s!"{module}: {source} now declares {repr freshTypes}, exported {repr types}"
      if fresh.map (·.name) != names then
        fail s!"{module}: {source} now defines {fresh.map (·.name)}, exported {names}"
      for (word, (_, program, digest, erasedType)) in fresh.zip words do
        if word.program != program then
          fail s!"{module}.{word.name}: the Lean body differs from the elaborator's program"
        if word.bodyDigest != digest then
          fail s!"{module}.{word.name}: the source now compiles to {word.bodyDigest}"
        if word.erasedType != erasedType then
          fail s!"{module}.{word.name}: the source now has erased type {word.erasedType}"

/-- The check must be able to fail: one changed atom changes the digest. -/
private def checkDigestSeesEdits : IO Unit := do
  let names := Firth.Exports.Programs.Fib.words.map (·.1)
  let edited : Program := .cons .drop Firth.Exports.Programs.Fib.«fib».body
  match digestOf names "fib" edited with
  | .ok digest =>
      if digest == Firth.Exports.Programs.Fib.«fib».bodyDigest then
        fail "an edited body kept the recorded digest"
  | .error message => fail s!"edited body did not lower: {message}"

/-- An exported instance that its source does not have is refused. -/
private def checkUnknownInstance : IO Unit := do
  match ExportLean.exportedWords "planted.firth" ": id (forall ρ T; ρ a:T -- ρ b:T) ;" []
      ["id[Int]", "id[Int,Bool]"] with
  | .ok { words, .. } => fail s!"id[Int,Bool] is no instance, but {words.map (·.name)} were exported"
  | .error message =>
      unless message.contains "no generic word has the instance id[Int,Bool]" do
        fail s!"id[Int,Bool]: {message}"

/-- A program's types are exported as it declares them, in the order of their
names, with every type an instance or an import adds. Two fields of one type
that change places change the types and leave the words as they were. -/
private def checkDeclaredTypes : IO Unit := do
  let exported (fields : String) : IO ExportLean.Exported :=
    match ExportLean.exportedWords "planted.firth"
        ("record Zone { " ++ fields ++ " }\nvariant Maybe T { some:T none }\n" ++
          ": f (forall ρ; ρ a:Int b:Int -- ρ m:Maybe Zone) Zone.pack Maybe.some;") with
    | .ok exported => pure exported
    | .error message => throw <| IO.userError message
  let expected : Decls := [
    { name := "Maybe(@Zone)", cases := [⟨"some", [("value", .named "Zone")]⟩, ⟨"none", []⟩] },
    { name := "Zone", cases := [⟨"pack", [("from", .int), ("to", .int)]⟩] }]
  let straight ← exported "from:Int to:Int"
  if straight.types != expected then fail s!"exported the types {repr straight.types}"
  let exchanged ← exported "to:Int from:Int"
  if exchanged.types == expected then fail "exchanged fields exported the same types"
  if exchanged.words.map (·.bodyDigest) != straight.words.map (·.bodyDigest) then
    fail "exchanged fields changed a word"

/-- The exported dictionary runs under the reference runner's registry. -/
private def checkRuns : IO Unit := do
  let config : Config :=
    { stack := [.literal (.int 20)], program := .cons (.word "fib") .empty }
  match run Firth.Logic.int64Gamma Firth.Exports.Programs.Fib.dictionary defaultCosts
      100000 config with
  | .terminal final _ _ =>
      if final.stack != [.literal (.int 6765)] then
        fail s!"fib 20 from the export left {repr final.stack}"
  | _ => fail "fib 20 from the export did not terminate"

/-- A World is the state of a run, never part of a word, so a body holding
one is refused rather than written out, however deep it is. -/
private def checkWorldIsRefused : IO Unit := do
  let held : Program := .cons (.push (.world default)) .empty
  for program in [held, .cons .dup (.cons (.quotation held) .empty),
      .cons (.push (.quotation held .linear)) .empty] do
    match ExportLean.programTerm 2 program with
    | .ok term => fail s!"exported a World value: {term}"
    | .error message =>
        if message != "a World value has no export" then fail s!"unexpected refusal: {message}"

def main : IO Unit := do
  if Firth.Exports.all.isEmpty then fail "no kernel exports"
  let asked ← manifestInstances
  for (module, source, types, words) in Firth.Exports.all do
    checkModule asked module source types words
  checkDigestSeesEdits
  checkUnknownInstance
  checkDeclaredTypes
  checkRuns
  checkWorldIsRefused
  IO.println s!"kernel exports: {Firth.Exports.all.length} modules bound to their sources and digests"

end Firth.ExportsTest

def main : IO Unit := Firth.ExportsTest.main
