import elaborator.Firth.Imports
import compiler.Firth.Compile
import agent.Firth.Agent.Sources
import compiler.Firth.ExportLean

/-!
Programs of several files (`dec.multi-file-imports`): load order, name
resolution across files, every import error, checking against imported
effects, the elaborate adapter's `files` and `sources`, and the compiler's
source binding of imported files. Each refusal below is a known-bad program
the import checks must reject.
-/

namespace Firth.ImportsTest

open Firth.Elaborator

private def fail (message : String) : IO α := throw <| IO.userError message

private def src (path text : String) : Source := { path, text }

/-- The program whose root is `root`, checked file by file with the pipeline. -/
private def program (root : Source) (files : List Source) :
    Except (List (String × PipelineDiagnostic)) (List (Source × CheckedProgram)) :=
  elaborateProgram
    (fun source imported =>
      let config : PipelineConfig := { erasureEnv := Firth.Agent.Elaborate.gammaErasure
                                       typingEnv := Firth.Agent.Elaborate.gammaTyping
                                       sourcePath := source.path, imported }
      match elaborateWith config source.text with
      | .success program => .ok program
      | .failure diagnostics => .error (diagnostics.map (source.path, ·)))
    (fun source error => (source.path, .parse error)) root files

private def accept (name : String) (root : Source) (files : List Source)
    (expected : List (String × List String)) : IO Unit := do
  match program root files with
  | .ok programs =>
      let got := programs.map fun (source, program) => (source.path, program.words.map (·.name))
      if got != expected then fail s!"{name}: files and words {repr got}, expected {repr expected}"
  | .error diagnostics => fail s!"{name}: refused {repr diagnostics}"

/-- The code, file and other files of a parse-stage report. -/
private def summary : String × PipelineDiagnostic → String × String × List String
  | (path, .parse error) => (error.code, path, error.files)
  | (path, other) => (s!"{repr other}", path, [])

private def reject (name : String) (root : Source) (files : List Source)
    (expected : List (String × String × List String)) : IO Unit := do
  match program root files with
  | .ok _ => fail s!"{name}: accepted"
  | .error diagnostics =>
      let got := diagnostics.map summary
      if got != expected then fail s!"{name}: reports {repr got}, expected {repr expected}"

/-- Some report of `diagnostics` in `path` is not a parse-stage one: the
checker, not name resolution, refused that file. -/
private def checkerRefused (name path : String) (root : Source) (files : List Source) : IO Unit := do
  match program root files with
  | .ok _ => fail s!"{name}: accepted"
  | .error diagnostics =>
      if !diagnostics.any fun (file, diagnostic) =>
          file == path && !(diagnostic matches .parse _) then
        fail s!"{name}: no checker report in {path}: {repr diagnostics}"

private def lib : Source := src "lib.firth" "export double;
: double (forall ρ; ρ n:Int^many -- ρ m:Int^many) dup prim +;
: helper (forall ρ; ρ n:Int^many -- ρ m:Int^many) 1 prim +;"

private def main₀ (body : String) : Source :=
  src "main.firth" ("import \"lib.firth\";\n: main ( -- r:Int^many ) " ++ body ++ ";")

/-- An elaborate request for `root` with `files`. -/
private def elaborateRequest (root : Source) (files : List Source) : String :=
  let file (source : Source) : String :=
    "{\"source_path\":" ++ (Lean.Json.str source.path).compress ++ ",\"source_text\":"
      ++ (Lean.Json.str source.text).compress ++ "}"
  "{\"request_id\":\"r1\",\"source_path\":" ++ (Lean.Json.str root.path).compress
    ++ ",\"source_text\":" ++ (Lean.Json.str root.text).compress
    ++ ",\"files\":[" ++ ",".intercalate (files.map file) ++ "]"
    ++ ",\"language_version\":\"0.1\",\"gamma_version\":\"0.15\"}"

private def elaborateJson (root : Source) (files : List Source) : IO (List (String × Lean.Json)) := do
  match Firth.Agent.Elaborate.runRequest (elaborateRequest root files) with
  | .error error => fail s!"elaborate: {error}"
  | .ok output => match Lean.Json.parse output with
    | .ok (.obj values) => pure values.toList
    | _ => fail s!"elaborate: not an object: {output}"

private def member (values : List (String × Lean.Json)) (name : String) : IO Lean.Json :=
  match values.find? (·.1 == name) with
  | some (_, value) => pure value
  | none => fail s!"missing {name}"

/-- The compile response for `entry` of the program, bound to `boundFiles`
as its source's imported files. -/
private def compileWith (root : Source) (files boundFiles : List Source) (entry : String) :
    IO (Except String (List (String × Lean.Json))) := do
  let elaboration ← elaborateJson root files
  let file (source : Source) : String :=
    "{\"source_path\":" ++ (Lean.Json.str source.path).compress ++ ",\"source_text\":"
      ++ (Lean.Json.str source.text).compress ++ "}"
  let request := "{\"request_id\":\"r1\",\"entry\":" ++ (Lean.Json.str entry).compress
    ++ ",\"checked_words\":" ++ (← member elaboration "checked_words").compress
    ++ ",\"erased_word_types\":" ++ (← member elaboration "erased_word_types").compress
    ++ ",\"gamma_version\":\"0.15\",\"target_version\":\"0.1\",\"source\":{\"source_path\":"
    ++ (Lean.Json.str root.path).compress ++ ",\"source_text\":" ++ (Lean.Json.str root.text).compress
    ++ ",\"files\":[" ++ ",".intercalate (boundFiles.map file) ++ "],\"language_version\":\"0.1\"}}"
  match Firth.Compiler.Compile.runRequest request with
  | .error error => pure (.error error)
  | .ok output => match Lean.Json.parse output with
    | .ok (.obj values) => pure (.ok values.toList)
    | _ => fail s!"compile: not an object: {output}"

private def bytes : Source := src "std:bytes.firth" "export newline; : newline (forall ρ; ρ -- ρ b:Int) 10;"

private def libraryLines : Source := src "std:lines.firth" "import \"bytes.firth\"; export ends; : ends (forall ρ; ρ -- ρ b:Int) newline;"

/-- The standard library (`dec.standard-library-imports`). A library file is one
file whichever way it is imported, and its files come with an error only for a
wrong name of one. The adapter takes what the loader says of the library, and
only `std:` paths there. -/
private def libraryNames : IO Unit := do
  accept "a library file and one it imports"
    (src "app/main.firth" "import \"std:lines.firth\"; import \"std:bytes.firth\"; : main ( -- r:Int ) ends newline prim +;")
    [bytes, libraryLines] [("std:bytes.firth", ["newline"]), ("std:lines.firth", ["ends"]), ("app/main.firth", ["main"])]
  accept "a library file as the root" libraryLines [bytes] [("std:bytes.firth", ["newline"]), ("std:lines.firth", ["ends"])]
  -- A file of the program with the same name is another file, and is not read.
  reject "the program's own file is not the library's"
    (src "main.firth" "import \"std:bytes.firth\"; : main ( -- ) ;") [{ bytes with path := "bytes.firth" }]
    [("firth.name.import-not-found", "main.firth", ["std:bytes.firth"])]
  reject "a library file does not import the program's"
    (src "main.firth" "import \"std:out.firth\"; : main ( -- ) ;")
    [src "std:out.firth" "import \"../lib.firth\"; : out ( -- ) ;", lib]
    [("firth.name.import-path", "std:out.firth", []), ("firth.name.import-failed", "main.firth", ["std:out.firth"])]
  let library : Library := { files := ["std:bytes.firth", "std:lines.firth"], reached := [("stdlib/bytes.firth", "std:bytes.firth")] }
  let importErrors (text : String) := (loadProgram (src "main.firth" text) [] library).flatMap fun file =>
    file.errors.map fun error => (error.code, error.files)
  for (path, expected) in [
      ("std:byte.firth", ("firth.name.import-not-found", ["std:byte.firth", "std:bytes.firth", "std:lines.firth"])),
      ("std:../bytes.firth", ("firth.name.import-path", ["std:bytes.firth", "std:lines.firth"])),
      ("STD:bytes.firth", ("firth.name.import-path", [])),
      ("bytes.firth", ("firth.name.import-not-found", ["bytes.firth"])),
      ("stdlib/bytes.firth", ("firth.name.import-library", ["std:bytes.firth"]))] do
    let got := importErrors s!"import \"{path}\"; : main ( -- ) ;"
    if got != [expected] then fail s!"import {path}: {repr got}, expected {repr expected}"
  -- Nobody is told to export a word from the library: its own words are named instead.
  let shown := src "std:shown.firth" "export shown also; : shown ( -- ) ; : also ( -- ) ; : hidden ( -- ) ;"
  let silent := src "std:silent.firth" ": hidden ( -- ) ;"
  for (file, hint) in [(shown, "Use one it exports (`shown`, `also`), or define"), (silent, "It exports none: define")] do
    match Firth.Agent.Elaborate.runRequest
        (elaborateRequest (src "main.firth" s!"import \"{file.path}\"; : main ( -- ) hidden;") [file]) with
    | .ok output =>
        if !(output.contains "firth.name.not-exported" && output.contains hint) || output.contains "Add the word" then
          fail s!"adapter: hint for an unexported word of {file.path}: {output}"
    | .error error => fail s!"adapter: {error}"
  -- A type the library exports is used like any other, and so is a word's result
  -- of a type that comes with it.
  let option := src "std:option.firth" ("export Option wrap hold;\nvariant Option T { some:T none }\nrecord Held { x:Int }\n" ++
    ": wrap (forall ρ T; ρ x:T -- ρ o:Option T) Option.some;\n: hold (forall ρ; ρ x:Int -- ρ h:Held) Held.pack;")
  let chosen := src "std:chosen.firth" ("import \"option.firth\"; export choose;\n" ++
    ": choose (forall ρ; ρ -- ρ o:Option Int) 7 Option.some;")
  accept "types of the library"
    (src "main.firth" ("import \"std:option.firth\"; import \"std:chosen.firth\";\n" ++
      ": main (forall ρ; ρ -- ρ r:Int) 1 hold drop choose Option match { some [ ] none [ 0 wrap drop 2 ] };"))
    [option, chosen]
    [("std:option.firth", ["wrap", "hold"]), ("std:chosen.firth", ["choose"]), ("main.firth", ["main"])]
  -- One it does not export, by each way to name it, is not to be exported by
  -- the author of the program: what the file exports is named, types included.
  let importing (path body : String) := src "main.firth" s!"import \"{path}\";\n{body}"
  let ofOption := "Use one it exports (`Option`, `wrap`, `hold`), or declare the type"
  for (root, hint) in [
      (importing "std:option.firth" ": main (forall ρ; ρ -- ρ) 1 Held.pack drop;", ofOption),
      (importing "std:option.firth" ": main (forall ρ; ρ h:Held -- ρ) drop;", ofOption),
      (importing "std:option.firth" "record Mine { h:Held }\n: main (forall ρ; ρ -- ρ) ;", ofOption),
      (importing "std:option.firth" "export Held;\n: main (forall ρ; ρ -- ρ) ;", ofOption),
      (importing "std:chosen.firth" ": main (forall ρ; ρ -- ρ) 1 Option.some drop;",
        "Import `std:option.firth` here, if it exports the type, or use one `std:chosen.firth` exports (`choose`), or declare")] do
    match Firth.Agent.Elaborate.runRequest (elaborateRequest root [option, chosen]) with
    | .ok output =>
        if !(output.contains "firth.name.not-exported" && output.contains hint) || output.contains "rite `export" then
          fail s!"adapter: hint for an unexported type of the library in {root.text}: {output}"
    | .error error => fail s!"adapter: {error}"
  let withLibrary (library : String) (root : Source) := (elaborateRequest root []).replace "\"files\":[]" ("\"library\":" ++ library)
  let wrongName := src "main.firth" "import \"std:decmal.firth\"; : main ( -- ) ;"
  match Firth.Agent.Elaborate.runRequest
      (withLibrary "{\"files\":[\"std:core.firth\",\"std:decimal.firth\"],\"reached\":[]}" wrongName) with
  | .ok output =>
      if !output.contains "Its files are `std:core.firth`, `std:decimal.firth`." then
        fail s!"adapter: a wrong library name does not list the files {output}"
  | .error error => fail s!"adapter: {error}"
  let linked := src "main.firth" "import \"std:alias.firth\"; : main ( -- ) ;"
  match Firth.Agent.Elaborate.runRequest (withLibrary
      "{\"files\":[],\"reached\":[{\"source_path\":\"std:alias.firth\",\"library_path\":\"std:core.firth\"}]}" linked) with
  | .ok output =>
      if !(output.contains "firth.name.import-library" && output.contains "second name" &&
          output.contains "Write `import \\\"std:core.firth\\\";`") then
        fail s!"adapter: a link inside the library {output}"
  | .error error => fail s!"adapter: {error}"
  for library in ["[]", "{\"files\":[]}", "{\"files\":[\"core.firth\"],\"reached\":[]}",
      "{\"files\":[\"std:../core.firth\"],\"reached\":[]}", "{\"files\":[1],\"reached\":[]}",
      "{\"files\":[],\"reached\":[{\"source_path\":\"a.firth\",\"library_path\":\"a.firth\"}]}",
      "{\"files\":[],\"reached\":[],\"root\":\"/lib\"}"] do
    if (Firth.Agent.Elaborate.runRequest (withLibrary library wrongName)) matches .ok _ then
      fail s!"adapter: accepted library {library}"

/-- Names that a file keeps to itself (`dec.private-names`). -/
private def privateNames : IO Unit := do
  -- Two paths never have one mark, and what a name has after it can be told
  -- from the path.
  let marks := [("lib.firth", "..lib"), ("lib/a.firth", "..lib!a"), ("lib-a.firth", "..lib-a"), ("lib.a.firth", "..lib?da"),
    ("lib_a.firth", "..lib?ua"), ("std:text.firth", "..std!!text"), ("std/text.firth", "..std!text"),
    ("std:lib/text.firth", "..std!!lib!text"), ("my program.firth", "..my?x20?program"), ("é.firth", "..?xe9?"), ("a", "..a"),
    (".firth", "..?dfirth"), ("lib/.firth", "..lib!"), ("std:.firth", "..std!!")]
  for (path, mark) in marks do
    if fileMark path != mark then fail s!"the mark of {path}: {fileMark path}"
  let files := marks.map (·.1)
  if (files.map fileMark ++ [programMark]).eraseDups.length != files.length + 1 then fail "two files have one mark"
  for (text, here, expected) in [
      ("Pair..lib.first", "main.firth", "Pair.first@lib.firth"), ("Pair..lib.first", "lib.firth", "Pair.first"),
      ("map..lib!a[@Pair..std!!text,Seq(@Pair..lib)]", "lib.firth", "map@lib/a.firth[@Pair@std:text.firth,Seq(@Pair)]"),
      ("it is Pair..lib. Then", "main.firth", "it is Pair@lib.firth. Then"), ("low..!", "main.firth", "low"),
      -- What only looks like a mark is left as it is.
      ("wait... no", "main.firth", "wait... no"), ("x..elsewhere", "main.firth", "x..elsewhere"),
      ("../lib/x.firth", "main.firth", "../lib/x.firth"), ("text.find", "main.firth", "text.find")] do
    if showNames here files text != expected then fail s!"shown in {here}: {showNames here files text}, expected {expected}"
  -- A name with its file: only where it stands whole.
  for (text, expected) in [("Item has", "Item@a.firth has"), ("Seq(@Item) `Item`.", "Seq(@Item@a.firth) `Item@a.firth`."),
      ("an Item.", "an Item@a.firth."), ("Item..! Item..b Item.x v.Item Items MyItem", "Item..! Item..b Item.x v.Item Items MyItem")] do
    if nameWithFile "Item" "a.firth" text != expected then fail s!"Item with its file: {nameWithFile "Item" "a.firth" text}"
  -- The library's private word clashes with nothing, and each file calls its own.
  let text := src "std:text.firth" ("export text.find;\nvocab text {\n: space-start (forall ρ; ρ n:Int -- ρ r:Int) 10 prim *;\n" ++
    ": find (forall ρ; ρ n:Int -- ρ r:Int) space-start;\n}")
  let own := src "main.firth" "import \"std:text.firth\"; vocab text { : space-start ( -- r:Int ) 2; } : main ( -- r:Int ) text.space-start 4 text.find prim +;"
  let calls (program : CheckedProgram) (word : String) : List String :=
    ((program.words.find? (·.name == word)).map (·.program)).getD [] |>.filterMap fun item =>
      match item.atom with | .word name => some name | _ => none
  match program own [text] with
  | .ok [(_, library), (_, main)] =>
      if (calls library "text.find", calls main "main") != (["text.space-start..std!!text"], ["text.space-start", "text.find"]) then
        fail s!"each file calls its own word: {calls library "text.find"} {calls main "main"}"
  | .ok _ => fail "not two files"
  | .error diagnostics => fail s!"a private word clashes: {repr diagnostics}"
  accept "two libraries with one private name" (src "main.firth" "import \"lib.firth\"; import \"b.firth\"; : main ( -- r:Int ) 1 double twice;")
    [lib, src "b.firth" "export twice; : twice (forall ρ; ρ n:Int -- ρ r:Int) helper; : helper (forall ρ; ρ n:Int -- ρ r:Int) 2 prim *;"]
    [("lib.firth", ["double", "helper..lib"]), ("b.firth", ["twice", "helper..b"]), ("main.firth", ["main"])]
  -- A mark cannot be written, so a private word is out of reach for good.
  for written in ["helper..lib", "lib.helper", "helper@lib.firth"] do
    if (program (main₀ s!"2 {written}") [lib]) matches .ok _ then fail s!"`{written}` was accepted"
  -- A file has the same words alone as in a program that imports it.
  accept "a library alone" lib [] [("lib.firth", ["double", "helper..lib"])]
  accept "a program alone" (src "main.firth" ": helper ( -- ) ; : main ( -- ) helper;") [] [("main.firth", ["helper", "main"])]
  -- A name the root cannot see: its own word takes a mark and the library's
  -- does not, so the library's words are the same in every program.
  let low := src "low.firth" "export low; : low (forall ρ; ρ -- ρ n:Int) 7;"
  let mid := src "mid.firth" "import \"low.firth\"; export mid; : mid (forall ρ; ρ -- ρ n:Int) low 1 prim +;"
  let top (exports : String) := src "top.firth" s!"import \"mid.firth\"; {exports} : low ( -- n:Int ) 100; : both ( -- n:Int ) low mid prim +;"
  accept "a name exported out of sight" (top "") [low, mid]
    [("low.firth", ["low"]), ("mid.firth", ["mid"]), ("top.firth", ["low..!", "both"])]
  match program (top "") [low, mid] with
  | .ok [_, (_, middle), (_, main)] =>
      if (calls middle "mid", calls main "both") != (["low"], ["low..!", "mid"]) then
        fail s!"calls of a name exported out of sight: {calls middle "mid"} {calls main "both"}"
  | _ => fail "a name exported out of sight"
  reject "a name exported twice, once out of sight" (top "export low;") [low, mid]
    [("firth.name.duplicate-canonical", "top.firth", ["low.firth"])]
  -- What is exported to a file has one meaning in it, exported again or not.
  reject "a private word of an imported name" (src "main.firth" "import \"lib.firth\"; : double ( -- ) ;") [lib]
    [("firth.name.duplicate-canonical", "main.firth", ["lib.firth"])]
  let item := src "item.firth" "export Item; record Item { x:Int }"
  let passes := src "passes.firth" "import \"item.firth\"; export Item;"
  reject "a private type of the name of one passed on" (src "main.firth" "import \"passes.firth\"; record Item { y:Int }") [item, passes]
    [("firth.name.duplicate-canonical", "main.firth", ["item.firth"])]
  -- The last look at the joined files: known-bad joins it must refuse. Names
  -- left as they are meet; and a call out of a file, or a mark lost on one
  -- side, reaches a word that is not exported.
  let checked (source : Source) : IO CheckedProgram := match program source [] with
    | .ok [(_, program)] => pure program
    | _ => fail s!"{source.path} was refused"
  let plain (source : Source) : IO CheckedProgram := do
    let marked ← checked source
    let back := marked.words.foldl (init := ({} : Renaming)) fun names word => names.addWord word.name (writtenName word.name)
    pure (back.inChecked marked)
  let other := src "other.firth" "export w; : w (forall ρ; ρ n:Int -- ρ m:Int) helper; : helper (forall ρ; ρ n:Int -- ρ m:Int) 2 prim +;"
  let faults (files : List (String × List String × CheckedProgram)) :=
    (joinFaults files).map fun (path, error) => (error.code, path, error.actual, error.files)
  let good := faults [("lib.firth", ["double"], ← checked lib), ("other.firth", ["w"], ← checked other)]
  if !good.isEmpty then fail s!"a good join was refused: {repr good}"
  let unmarked := faults [("lib.firth", ["double"], ← plain lib), ("other.firth", ["w"], ← plain other)]
  if !unmarked.contains ("firth.internal.private-name", "other.firth", some "helper", ["lib.firth"]) then
    fail s!"a join that leaves private names as they are: {repr unmarked}"
  let reaching := faults [("lib.firth", ["double"], ← checked lib), ("other.firth", ["w"],
    ({} : Renaming).addWord "helper..other" "helper..lib" |>.inChecked { (← checked other) with
      words := (← checked other).words.filter (·.name == "w") })]
  if reaching != [("firth.internal.private-name", "other.firth", some "helper..lib", ["lib.firth"])] then
    fail s!"a join in which a file calls another's private word: {repr reaching}"
  -- A mark counts in the size of a type, since the kernel's limit is for the
  -- whole name: 511 names, each of one part or, with this path, of four.
  let nest := (List.range 8).foldl (init := "Ee") fun inner _ => s!"Pp ({inner}) ({inner})"
  let large (path : String) := src path ("export go; record Ee { n:Int } record Pp A B { a:A b:B }\n" ++
    s!": hold ( x:{nest} -- y:{nest} ) ; : go ( -- n:Int ) 1;")
  for (path, refused) in [("a.firth", false), ("".pushn 'd' 180 ++ ".firth", true)] do
    match Firth.Agent.Elaborate.runRequest (elaborateRequest (large path) []) with
    | .ok output => if output.contains "firth.type.type-size" != refused || output.contains "counts with the file's path" != refused then
        fail s!"adapter: a large private type in {path}: {output.take 400}"
    | .error error => fail s!"adapter: {error}"
  -- The same where nothing uses the type: in a generic word's effect, in its
  -- body alone and in a field. `Pp.pack` eight times over makes the 511 names.
  let nestT := (List.range 8).foldl (init := "T") fun inner _ => s!"Pp ({inner}) ({inner})"
  let packs := String.join (List.replicate 8 "dup Pp.pack ")
  for (place, declared) in [("effect", s!": keep (forall ρ T; ρ x:{nestT} -- ρ x:{nestT}) ;"),
      ("body", s!": keep (forall ρ T; ρ x:T -- ρ) {packs}drop;"), ("field", s!"record Big T \{ v:{nestT} }")] do
    for (path, refused) in [("a.firth", false), ("".pushn 'd' 180 ++ ".firth", true)] do
      let source := src path ("export go; record Pp A B { a:A b:B }\n: go ( -- n:Int ) 1;\n" ++ declared)
      match Firth.Agent.Elaborate.runRequest (elaborateRequest source []) with
      | .ok output => if output.contains "\"status\":\"success\"" == refused || output.contains "firth.type.type-size" != refused ||
            output.contains "counts with the file's path" != refused then
          fail s!"adapter: a large type in the {place} of what nothing uses, in {path}: {output.take 400}"
      | .error error => fail s!"adapter: {error}"
  -- A report about an instance says its word as it is written, with its file.
  let generic := src "gen.firth" ("export keep;\n: keep (forall ρ T; ρ x:T -- ρ x:T) twice;\n" ++
    ": twice (forall ρ T; ρ x:T -- ρ x:T) dup drop;")
  match Firth.Agent.Elaborate.runRequest (elaborateRequest
      (src "main.firth" "import \"gen.firth\"; : main (forall ρ; ρ w:World^linear -- ρ w:World^linear) keep;") [generic]) with
  | .ok output =>
      if !(output.contains "firth.linearity.type-argument-copied" && output.contains "`twice@gen.firth`") || output.contains "twice..gen" then
        fail s!"adapter: a report about another file's private word {output}"
  | .error error => fail s!"adapter: {error}"
  -- An instance of the root's own word is asked for by its written name.
  let asked := (elaborateRequest { generic with path := "std:gen.firth" } []).replace "\"files\":[]" "\"instances\":[\"twice[Int]\"]"
  match Firth.Agent.Elaborate.runRequest asked with
  | .ok output => if !output.contains "\"name\":\"twice..std!!gen[Int]\"" then fail s!"adapter: an instance by its written name {output}"
  | .error error => fail s!"adapter: {error}"
  -- It is the root's own word of the name, or one that another file exports,
  -- and never the name in the dictionary. `far.firth`, which the root cannot
  -- see, exports `plain`, `Item` and `Tag`, and uses `plain[Int]`, `Item.pack`
  -- and `keep[@Item]`; for the root `plain` is an ordinary word, `Item` another
  -- type, of the world and so of no instance, and `tag` nothing.
  let far := src "far.firth" ("export plain keep Item Tag made; record Item { x:Int } record Tag { t:Int }\n" ++
    ": plain (forall ρ T; ρ x:T -- ρ x:T); : keep (forall ρ T; ρ x:T -- ρ x:T); : hid (forall ρ T; ρ x:T -- ρ x:T);\n" ++
    ": made ( -- i:Item ) 1 plain hid Item.pack keep;")
  let near := src "near.firth" "import \"far.firth\"; export via; : via ( -- n:Int ) made Item.x;"
  for head in ["", "export own;"] do
    let root := src "main.firth" ("import \"near.firth\"; " ++ head ++ " record Item { y:Bool }\n" ++
      ": plain ( n:Int -- n:Int ); : Tag ( -- n:Int ) 1; : own (forall ρ T; ρ x:T -- ρ x:T); : main ( -- n:Int ) via;")
    let mark := if head.isEmpty then "..!" else "..main"
    let ask (name : String) := Firth.Agent.Elaborate.runRequest ((elaborateRequest root [far, near]).replace
      "\"language_version\"" s!"\"instances\":[\"{name}\"],\"language_version\"")
    for (name, key) in [("own[Int]", "own[Int]"), ("keep[Int]", "keep[Int]"),
        ("keep[@Item]", s!"keep[@Item{mark}]")] do
      match ask name with
      | .ok output => if !output.contains s!"\"name\":\"{key}\"" then fail s!"adapter: the instance {name} is {key}: {output.take 600}"
      | .error error => fail s!"adapter: the instance {name}: {error}"
    for name in ["plain[Int]", "hid[Int]", "hid..far[Int]", s!"keep[@Item{mark}]", "own[@Tag]", "Item[Int]", "via[Int]"] do
      match ask name with
      | .ok output => fail s!"adapter: the instance {name} was given: {output.take 600}"
      | .error error => if !error.contains s!"no generic word has the instance {name}" then fail s!"adapter: the instance {name}: {error}"

/-- The loader with a standard library in `scratch`, the source root. `outside`
is a directory beside it that holds `secret.firth`, and `scratch` holds
`lib.firth`. -/
private def libraryLoading (scratch outside : System.FilePath) : IO Unit := do
  -- The standard library, in a directory of its own beside the program.
  let own := scratch / "own"
  IO.FS.createDirAll (own / "text")
  IO.FS.writeFile (own / "bytes.firth") bytes.text
  IO.FS.writeFile (own / "text" / "lines.firth") (libraryLines.text.replace "bytes.firth" "../bytes.firth")
  let loadWith (library : Option String) (path : String) : IO (Except String (Source × List Source × Library)) := do
    match ← (Firth.Agent.Sources.load scratch.toString path library).toBaseIO with
    | .ok { main, files, library } => pure (.ok (main, files, library))
    | .error error => pure (.error (toString error))
  let read (path text : String) (library : Option String := own.toString) := do
    if !text.isEmpty then IO.FS.writeFile (scratch / path) text
    loadWith library path
  let expectLoad (name : String) (got : Except String (Source × List Source × Library)) (main : String)
      (files : List String) (library : Library := {}) : IO Unit := do
    match got with
    | .ok (root, found, said) =>
        if (root.path, found.map (·.path), said) != (main, files, library) then
          fail s!"loader: {name}: {root.path} {found.map (·.path)} {repr said}"
    | .error error => fail s!"loader: {name}: {error}"
  let expectError (name : String) (got : Except String (Source × List Source × Library)) (part : String) : IO Unit := do
    match got with
    | .ok (root, found, _) => fail s!"loader: {name}: loaded {root.path} {found.map (·.path)}"
    | .error error => if !error.contains part then fail s!"loader: {name}: {error}"
  expectLoad "a library import" (← read "uses.firth" "import \"std:text/lines.firth\"; : u ( -- r:Int ) ends;")
    "uses.firth" ["std:bytes.firth", "std:text/lines.firth"]
  -- Its files as the root have the paths they have in any program.
  expectLoad "a library file as the root" (← read "own/text/lines.firth" "") "std:text/lines.firth" ["std:bytes.firth"]
  -- A relative path to one, or a link, is left for the elaborator to refuse.
  expectLoad "a relative path into the library" (← read "relative.firth" "import \"own/bytes.firth\"; : r ( -- ) ;")
    "relative.firth" [] { reached := [("own/bytes.firth", "std:bytes.firth")] }
  let ln (target name : System.FilePath) : IO Unit := do
    let ran ← IO.Process.output { cmd := "ln", args := #["-s", target.toString, name.toString] }
    if ran.exitCode != 0 then fail s!"loader: ln failed {ran.stderr}"
  ln (own / "bytes.firth") (scratch / "linked.firth")
  expectLoad "a link into the library" (← read "to-link.firth" "import \"linked.firth\"; : r ( -- ) ;")
    "to-link.firth" [] { reached := [("linked.firth", "std:bytes.firth")] }
  -- With another library the same file is one of the program's own.
  expectLoad "the same file beside another library" (← loadWith outside.toString "relative.firth")
    "relative.firth" ["own/bytes.firth"]
  expectLoad "a wrong library name" (← read "wrong.firth" "import \"std:byte.firth\"; : w ( -- ) ;")
    "wrong.firth" [] { files := ["std:bytes.firth", "std:text/lines.firth"] }
  -- A link inside the library is no second name of a file, and is not listed as one.
  ln (own / "bytes.firth") (own / "alias.firth")
  ln "." (own / "loop")
  expectLoad "a link to a library file" (← read "alias.firth" "import \"std:bytes.firth\"; import \"std:alias.firth\"; : a ( -- ) ;")
    "alias.firth" ["std:bytes.firth"] { reached := [("std:alias.firth", "std:bytes.firth")] }
  expectLoad "a linked directory of the library" (← read "loop.firth" "import \"std:loop/text/lines.firth\"; : l ( -- ) ;")
    "loop.firth" [] { reached := [("std:loop/text/lines.firth", "std:text/lines.firth")] }
  expectLoad "a wrong library name beside links" (← loadWith own.toString "wrong.firth")
    "wrong.firth" [] { files := ["std:bytes.firth", "std:text/lines.firth"] }
  -- A link out of the library is refused, also into the program.
  ln (outside / "secret.firth") (own / "leak.firth")
  expectError "a link out of the library" (← read "leaks.firth" "import \"std:leak.firth\"; : l ( -- ) ;")
    "std:leak.firth is outside the standard library"
  -- No library: named, an error; the toolchain's own, only when it is needed.
  let gone := (scratch / "gone").toString
  expectError "a named library that is not there" (← loadWith gone "lib.firth") s!"no standard library at {gone}"
  -- A name on disk cannot pass for the library's.
  expectError "a file named as a library file" (← read "std:mine.firth" ": m ( -- ) ;") "only the standard library's files"

/-- A file with a syntax error has that one report, whatever it imports. Only
its hint may depend on the files it imports: there is none when one of them
cannot be read, has an error itself or clashes. -/
private def brokenWords (lib : Source) : IO Unit := do
  let outcome (root : Source) (files : List Source) : Option Brackets.Outcome := match program root files with
    | .error [(path, .parse { code := "firth.syntax.invalid-item", brackets := some report, .. })] =>
        if path == root.path then some report.outcome else none
    | _ => none
  let main (head body : String) := src "main.firth" s!"{head}\n: main (n:Int -- r:Int) {body}"
  let likely (found : Option Brackets.Outcome) : Bool := found matches some (.likely ..)
  let importing := "import \"lib.firth\";"
  if !likely (outcome (main importing "double ] ;") [lib]) then fail "no change was suggested for a word that calls an imported one"
  for (what, head, body, files) in [
      ("is missing", importing, "double ] ;", []),
      ("is missing and not used", importing, "] ;", []),
      ("does not parse", importing, "] ;", [src "lib.firth" ": f ( -- r:Int ) 1 ] ;"]),
      ("is no path", "import \"../lib.firth\";", "] ;", [lib]),
      ("imports a file that is missing", importing, "] ;", [src "lib.firth" "import \"gone.firth\";"]),
      ("exports a name of the file", importing ++ "\n: double ( -- ) ;", "] ;", [lib])] do
    if outcome (main head body) files != some .untried then fail s!"a hint, or another report, beside an import that {what}"
  -- The sizes of the files it imports count with its own (`Brackets.Size.most`).
  let many (count : Nat) (one : Nat → String) := String.join ((List.range count).map one)
  let chain (count : Nat) := (List.range count).map fun i => src (if i == 0 then "lib.firth" else s!"l{i}.firth")
    (if i + 1 == count then "export l;\n: l ( -- ) ;" else s!"import \"l{i + 1}.firth\";")
  let pair (text : Nat → String) := [src "lib.firth" ("import \"l1.firth\";\n" ++ text 0), src "l1.firth" (text 1)]
  let names (count file : Nat) := "export" ++ many count (fun i => s!" w{file}-{i}") ++ ";\n" ++ many count fun i => s!": w{file}-{i} ( -- ) ;\n"
  for (what, allowed, over) in [
      ("files", chain 49, chain 50),
      ("characters", pair fun _ => "\\ " ++ many 95000 fun _ => "c", pair fun _ => "\\ " ++ many 100000 fun _ => "c"),
      ("tokens", pair fun file => many 3600 fun i => s!": w{file}-{i} ( -- ) ;\n", pair fun file => many 4500 fun i => s!": w{file}-{i} ( -- ) ;\n"),
      ("exports", pair (names 145), pair (names 150))] do
    if !likely (outcome (main importing "1 ] prim + ;") allowed) then fail s!"no change was suggested with fewer {what} in all"
    if outcome (main importing "1 ] prim + ;") over != some .untried then fail s!"a change was looked for with too many {what} in all"
  -- Of several files that do not parse, the first has the search.
  match program (src "main.firth" "import \"a.firth\"; import \"b.firth\"; : main ( -- ) ;")
      [src "a.firth" ": f ( -- r:Int ) 1 ] ;", src "b.firth" ": f ( -- r:Int ) 1 ] ;"] with
  | .error [(_, .parse { brackets := some one, .. }), (_, .parse { brackets := some two, .. }), _, _] =>
      if !likely (some one.outcome) || two.outcome != .untried then fail "the search in two files that do not parse"
  | other => fail s!"two files that do not parse: {repr other}"
  -- A local that hides an imported word: `main` of 2 is 5 with the `}` before
  -- the second `n`, and 4 with it before the `;`.
  let masked := src "main.firth" "import \"n.firth\";\n: main (forall ρ; ρ n:Int -- ρ r:Int) locals { n } { n n prim + ;"
  match program masked [src "n.firth" "export n;\n: n (forall ρ; ρ -- ρ r:Int) 3 ;"] with
  | .error [(_, .parse { brackets := some { outcome := .several, .. }, .. })] => pure ()
  | .error diagnostics => fail s!"a local that hides an imported word: {repr diagnostics}"
  | .ok _ => fail "a word without its `}` was accepted"

/-- No more is read for the hint than it can use: of a chain of 60 files the
first 50, and of three long ones two. -/
private def loaderLimits (scratch : System.FilePath) : IO Unit := do
  for i in List.range 60 do IO.FS.writeFile (scratch / s!"c{i}.firth") s!"import \"c{i + 1}.firth\";"
  for i in List.range 3 do
    IO.FS.writeFile (scratch / s!"long{i}.firth") (s!"import \"long{i + 1}.firth\"; \\ " ++ String.ofList (List.replicate 150000 'c'))
  for (imported, count) in [("c0", 50), ("long0", 2)] do
    IO.FS.writeFile (scratch / "broken.firth") s!"import \"{imported}.firth\";\n: b ( -- r:Int ) 1 ] ;"
    let { files := found, .. } ← Firth.Agent.Sources.load scratch.toString "broken.firth"
    if found.length != count then fail s!"loader: {found.length} files read for a broken one that imports {imported}"

def main : IO Unit := do
  -- Paths: relative to the importing file's directory, inside the root.
  let paths := [("main.firth", "lib.firth", some "lib.firth"),
    ("app/main.firth", "../lib.firth", some "lib.firth"),
    ("app/main.firth", "./util/x.firth", some "app/util/x.firth"),
    ("app/main.firth", "../../lib.firth", none), ("main.firth", "/lib.firth", none),
    ("main.firth", "lib.txt", none), ("main.firth", "a//lib.firth", none),
    ("main.firth", "a\\lib.firth", none), ("main.firth", ".firth", none),
    ("main.firth", "lib .firth", none),
    -- Files of the standard library: `std:` and a path that stays inside it,
    -- whoever the importer is, and relative paths between them. Nothing else
    -- has a prefix, and a library file cannot name one of the program's.
    ("app/main.firth", "std:core.firth", some "std:core.firth"),
    ("main.firth", "std:text/./a/../lines.firth", some "std:text/lines.firth"),
    ("std:text/lines.firth", "../core.firth", some "std:core.firth"),
    ("std:text/lines.firth", "bytes.firth", some "std:text/bytes.firth"),
    ("std:text/lines.firth", "std:core.firth", some "std:core.firth"),
    ("std:text/lines.firth", "../../core.firth", none), ("std:core.firth", "../main.firth", none),
    ("app/main.firth", "std:../x.firth", none), ("main.firth", "std:a/../../x.firth", none),
    ("main.firth", "std:/x.firth", none), ("main.firth", "std:", none), ("main.firth", "std:.firth", none),
    ("main.firth", "std:x", none), ("main.firth", "std:std:x.firth", none), ("main.firth", "std::x.firth", none),
    ("main.firth", "STD:x.firth", none), ("main.firth", "foo:x.firth", none), ("main.firth", ":x.firth", none),
    ("main.firth", "./std:x.firth", none), ("main.firth", "a/std:x.firth", none),
    ("main.firth", " std:x.firth", none)]
  for (importer, target, expected) in paths do
    if resolveImportPath importer target != expected then
      fail s!"resolveImportPath {importer} {target}: {repr (resolveImportPath importer target)}"

  -- An imported word is checked against, and named by, its own file's key.
  accept "import" (main₀ "2 double") [lib]
    [("lib.firth", ["double", "helper..lib"]), ("main.firth", ["main"])]
  -- Files the program does not import are left out.
  accept "unused file" (main₀ "2 double") [lib, src "other.firth" ": other ( -- ) ;"]
    [("lib.firth", ["double", "helper..lib"]), ("main.firth", ["main"])]
  -- The importer is checked against the imported effect: `double` leaves an
  -- Int, so treating its result as a Bool is a type error in main.
  checkerRefused "imported effect" "main.firth" (main₀ "2 double [ 1 ] [ 2 ] if") [lib]
  -- Words an import defines but does not export are not visible.
  reject "not exported" (main₀ "2 helper") [lib] [("firth.name.not-exported", "main.firth", ["lib.firth"])]
  -- Exports name words of their own file, once.
  let badExport := src "lib.firth" "export missing; : w ( -- ) ;"
  reject "unresolved export" (main₀ "1") [badExport]
    [("firth.name.unresolved", "lib.firth", []), ("firth.name.import-failed", "main.firth", ["lib.firth"])]
  -- An importer of a refused file is not checked, even for a key it shares with that file.
  reject "refused import before its collision" (src "main.firth" "import \"lib.firth\"; : w ( -- ) ;") [badExport]
    [("firth.name.unresolved", "lib.firth", []), ("firth.name.import-failed", "main.firth", ["lib.firth"])]
  -- A file with a bad import still reports a collision among the files it did load.
  reject "bad import beside a collision"
    (src "main.firth" "import \"lib.firth\"; import \"absent.firth\"; : double ( -- ) ;") [lib]
    [("firth.name.import-not-found", "main.firth", ["absent.firth"]),
     ("firth.name.duplicate-canonical", "main.firth", ["lib.firth"])]
  reject "duplicate export" (src "main.firth" "export w w; : w ( -- ) ;") []
    [("firth.name.duplicate-export", "main.firth", [])]
  -- Import errors, each at its import.
  reject "not found" (main₀ "1") [] [("firth.name.import-not-found", "main.firth", ["lib.firth"])]
  reject "bad path" (src "main.firth" "import \"../lib.firth\"; : main ( -- ) ;") [lib]
    [("firth.name.import-path", "main.firth", [])]
  reject "duplicate import" (src "main.firth" "import \"lib.firth\"; import \"./lib.firth\"; : main ( -- ) ;") [lib]
    [("firth.name.duplicate-import", "main.firth", ["lib.firth"])]
  -- A repeat is a duplicate even when the first import named a missing file
  -- or closed a cycle.
  reject "duplicate missing import" (src "main.firth" "import \"gone.firth\"; import \"./gone.firth\"; : main ( -- ) ;") []
    [("firth.name.import-not-found", "main.firth", ["gone.firth"]),
     ("firth.name.duplicate-import", "main.firth", ["gone.firth"])]
  reject "duplicate self import" (src "main.firth" "import \"main.firth\"; import \"main.firth\"; : main ( -- ) ;") []
    [("firth.name.import-cycle", "main.firth", ["main.firth", "main.firth"]),
     ("firth.name.duplicate-import", "main.firth", ["main.firth"])]
  reject "self import" (src "main.firth" "import \"main.firth\"; : main ( -- ) ;") []
    [("firth.name.import-cycle", "main.firth", ["main.firth", "main.firth"])]
  let a := src "a.firth" "import \"b.firth\"; export a; : a ( -- ) ;"
  let b := src "b.firth" "import \"a.firth\"; export b; : b ( -- ) ;"
  reject "cycle" a [b]
    [("firth.name.import-cycle", "b.firth", ["a.firth", "b.firth", "a.firth"]),
     ("firth.name.import-failed", "a.firth", ["b.firth"])]
  brokenWords lib
  libraryNames
  privateNames
  -- `import` opens the file; `export` stays out of vocabularies.
  reject "import after a word" (src "main.firth" ": w ( -- ) ; import \"lib.firth\";") [lib]
    [("firth.syntax.misplaced-import", "main.firth", [])]
  reject "import in a vocabulary" (src "main.firth" "vocab v { import \"lib.firth\"; }") [lib]
    [("firth.syntax.misplaced-import", "main.firth", [])]
  reject "export in a vocabulary" (src "main.firth" "vocab v { : w ( -- ) ; export w; }") []
    [("firth.syntax.misplaced-export", "main.firth", [])]

  -- A diamond loads its base once, after nothing it does not import, and
  -- the load order follows the imports as written, not the order of `files`.
  let base := src "base.firth" "export one; : one (forall ρ; ρ -- ρ r:Int^many) 1;"
  let left := src "left.firth" "import \"base.firth\"; export l; : l (forall ρ; ρ -- ρ r:Int^many) one;"
  let right := src "right.firth" "import \"base.firth\"; export r; : r (forall ρ; ρ -- ρ r:Int^many) one one prim +;"
  let top := src "top.firth" "import \"left.firth\";\nimport \"right.firth\";\n: top ( -- r:Int^many ) l r prim +;"
  let order := [("base.firth", ["one"]), ("left.firth", ["l"]), ("right.firth", ["r"]), ("top.firth", ["top"])]
  accept "diamond" top [base, left, right] order
  accept "diamond, files reversed" top [right, left, base] order
  -- Imports are not transitive.
  reject "transitive" (src "top.firth" "import \"left.firth\"; : top ( -- r:Int^many ) one;") [base, left]
    [("firth.name.unresolved", "top.firth", [])]

  -- One dictionary: a key two files export is refused, at the importer's
  -- own word or at the second import that brings it in.
  reject "own word collides" (src "main.firth" "import \"lib.firth\"; : double ( -- ) ;") [lib]
    [("firth.name.duplicate-canonical", "main.firth", ["lib.firth"])]
  let other := src "other.firth" "export w double; : w ( -- ) ; : double ( -- ) ;"
  reject "imports collide" (src "main.firth" "import \"lib.firth\"; import \"other.firth\"; : main ( -- ) ;")
    [lib, other] [("firth.name.duplicate-canonical", "main.firth", ["lib.firth", "other.firth"])]

  -- A collision is reported once, where it happens; a file that imports that
  -- one gets the failed import, not the collision again.
  let mid := src "mid.firth" "import \"lib.firth\"; export m double; : m ( -- ) ; : double ( -- ) ;"
  reject "collision reported once" (src "top.firth" "import \"mid.firth\"; : top ( -- ) m;") [lib, mid]
    [("firth.name.duplicate-canonical", "mid.firth", ["lib.firth"]),
     ("firth.name.import-failed", "top.firth", ["mid.firth"])]
  let pair := src "pair.firth" "import \"lib.firth\"; import \"other.firth\"; export p; : p ( -- ) ;"
  reject "import collision reported once" (src "top.firth" "import \"pair.firth\"; : top ( -- ) p;")
    [lib, other, pair]
    [("firth.name.duplicate-canonical", "pair.firth", ["lib.firth", "other.firth"]),
     ("firth.name.import-failed", "top.firth", ["pair.firth"])]

  -- A vocabulary of an imported file is a `use` target, with or without an alias.
  let core := src "core.firth" "vocab core { : id ( forall ρ; ρ -- ρ ) ; : hidden ( forall ρ; ρ -- ρ ) ; }\nexport core.id;"
  accept "use" (src "main.firth" "import \"core.firth\"; use core; : main ( -- ) id;") [core]
    [("core.firth", ["core.id", "core.hidden..core"]), ("main.firth", ["main"])]
  accept "use as" (src "main.firth" "import \"core.firth\"; use core as c; : main ( -- ) c.id core.id;") [core]
    [("core.firth", ["core.id", "core.hidden..core"]), ("main.firth", ["main"])]
  reject "hidden vocabulary word" (src "main.firth" "import \"core.firth\"; : main ( -- ) core.hidden;") [core]
    [("firth.name.not-exported", "main.firth", ["core.firth"])]
  reject "unexported vocabulary" (src "main.firth" "import \"lib.firth\"; use core; : main ( -- ) ;") [lib]
    [("firth.name.unresolved", "main.firth", [])]

  -- An imported word exported from outside any vocabulary is a candidate
  -- inside the importer's vocabularies too, beside their own words.
  accept "top-level import in a vocabulary"
    (src "main.firth" "import \"lib.firth\"; vocab app { : main ( -- r:Int^many ) 2 double; }") [lib]
    [("lib.firth", ["double", "helper..lib"]), ("main.firth", ["app.main"])]
  reject "unexported top-level import in a vocabulary"
    (src "main.firth" "import \"lib.firth\"; vocab app { : main ( -- r:Int^many ) 2 helper; }") [lib]
    [("firth.name.not-exported", "main.firth", ["lib.firth"])]
  reject "top-level import beside a vocabulary word"
    (src "main.firth" ("import \"lib.firth\"; vocab app { : double (forall ρ; ρ n:Int^many -- ρ m:Int^many) ; "
      ++ ": main ( -- r:Int^many ) 2 double; }")) [lib]
    [("firth.name.ambiguous-use", "main.firth", [])]

  -- A refused import stops its importers, not the files beside it.
  let broken := src "broken.firth" "export bad; : bad ( -- r:Int^many ) true;"
  let ok := src "ok.firth" "export good; : good ( -- r:Int^many ) 1; : wrong ( -- r:Int^many ) false;"
  match program (src "main.firth" "import \"broken.firth\"; import \"ok.firth\"; : main ( -- ) ;") [broken, ok] with
  | .ok _ => fail "broken import: accepted"
  | .error diagnostics =>
      let files := diagnostics.map (·.1)
      if !(files.contains "broken.firth" && files.contains "ok.firth") then
        fail s!"broken import: expected reports in both imports: {repr diagnostics}"
      if (diagnostics.filter (·.1 == "main.firth")).map summary !=
          [("firth.name.import-failed", "main.firth", ["broken.firth"]),
           ("firth.name.import-failed", "main.firth", ["ok.firth"])] then
        fail s!"broken import: main's reports {repr diagnostics}"

  -- The elaborate adapter: `files` in, `sources` out, diagnostics by path.
  let elaboration ← elaborateJson (main₀ "2 double") [lib]
  if (← member elaboration "status") != .str "success" then fail "adapter: refused"
  let sources := (← member elaboration "sources").compress
  if !(sources.contains "\"source_path\":\"lib.firth\"" && sources.contains "\"words\":[\"double\",\"helper..lib\"]") then
    fail s!"adapter: sources {sources}"
  -- A warning's range is in its word's own file, so the warning names that file.
  let deep (name : String) : String :=
    s!": {name} ( a:Int^many b:Int^many c:Int^many d:Int^many e:Int^many -- ) locals \{ a b c d e } \{ a b swap swap swap swap swap drop drop } ;"
  let warned := src "warned.firth" (deep "lib-deep" ++ "\nexport lib-deep;")
  let warnedMain := src "main.firth" ("import \"warned.firth\";\n" ++ deep "main-deep")
  let warnings ← match (← member (← elaborateJson warnedMain [warned]) "warnings").getArr? with
    | .ok values => pure values.toList
    | .error error => fail s!"adapter: warnings {error}"; pure []
  -- Five locals give each word one `LOCAL_DEPTH`, and five `swap`s written in
  -- a row one `STACK_JUGGLE`.
  let warningPaths (warnings : List Lean.Json) :=
    warnings.map fun warning =>
      ((warning.getObjValAs? String "word").toOption, (warning.getObjValAs? String "code").toOption,
       (warning.getObjValAs? String "source_path").toOption)
  let expectedPaths := ["lib-deep", "main-deep"].flatMap fun word =>
    let path := if word == "lib-deep" then "warned.firth" else "main.firth"
    ["LOCAL_DEPTH", "STACK_JUGGLE"].map fun code => (some word, some code, some path)
  if warningPaths warnings != expectedPaths then
    fail s!"adapter: warning paths {repr (warningPaths warnings)}"
  -- Known-bad responses the check must reject: the path dropped, and every
  -- warning named with the root's path.
  let dropped := warnings.map fun warning => Lean.Json.mkObj
    [("word", warning.getObjValD "word"), ("code", warning.getObjValD "code"),
     ("range", warning.getObjValD "range")]
  let rootOnly := warnings.map (·.setObjVal! "source_path" (.str "main.firth"))
  for bad in [dropped, rootOnly] do
    if warningPaths bad == expectedPaths then
      fail s!"adapter: the warning-path check accepted {repr (warningPaths bad)}"
  match Firth.Agent.Elaborate.runRequest (elaborateRequest (main₀ "2 helper") [lib]) with
  | .ok output =>
      if !(output.contains "firth.name.not-exported" && output.contains "\"path\":\"main.firth\"") then
        fail s!"adapter: not-exported report {output}"
  | .error error => fail s!"adapter: {error}"
  -- The hint names the export by the word's canonical key, whatever the reference's spelling.
  let core := src "core.firth" "vocab core { : id ( forall ρ; ρ -- ρ ) ; : hidden ( forall ρ; ρ -- ρ ) ; }\nexport core.id;"
  match Firth.Agent.Elaborate.runRequest
      (elaborateRequest (src "main.firth" "import \"core.firth\"; use core; : main ( -- ) hidden;") [core]) with
  | .ok output =>
      if !(output.contains "firth.name.not-exported" && output.contains "export core.hidden;") then
        fail s!"adapter: not-exported hint {output}"
  | .error error => fail s!"adapter: {error}"
  match Firth.Agent.Elaborate.runRequest (elaborateRequest (main₀ "1") [badExport]) with
  | .ok output =>
      if !(output.contains "\"path\":\"lib.firth\"" && output.contains "firth.name.import-failed") then
        fail s!"adapter: a report in lib.firth carries its own path {output}"
  | .error error => fail s!"adapter: {error}"
  for files in [[lib, lib], [{ lib with path := "../lib.firth" }], [{ lib with path := "main.firth" }]] do
    if (Firth.Agent.Elaborate.runRequest (elaborateRequest (main₀ "2 double") files)) matches .ok _ then
      fail s!"adapter: accepted files {repr (files.map (·.path))}"
  -- Imports resolve against the root's path, so with files it is normalised.
  let dotted := { main₀ "2 double" with path := "app/./main.firth" }
  if (Firth.Agent.Elaborate.runRequest (elaborateRequest dotted [{ lib with path := "app/lib.firth" }])) matches .ok _ then
    fail "adapter: accepted files beside a root path that is not normalised"

  -- The compiler binds every file: debug locations name each word's file,
  -- the imported file's digest is recorded, and an imported file other than
  -- the one checked is refused.
  match ← compileWith (main₀ "2 double") [lib] [lib] "main" with
  | .error error => fail s!"compile: {error}"
  | .ok response =>
      let debug := (← member response "debug_locations").compress
      if !(debug.contains "\"word\":\"double\"" && debug.contains "\"source_path\":\"lib.firth\""
          && debug.contains "\"source_path\":\"main.firth\"") then
        fail s!"compile: debug locations {debug}"
      let verification := (← member response "verification").compress
      if !verification.contains ("\"imported_sha256\":[{\"source_path\":\"lib.firth\",\"source_sha256\":\""
          ++ Firth.Compiler.Digest.hexOfString lib.text ++ "\"}]") then
        fail s!"compile: verification {verification}"
      -- The image digest of an imported word is the one it has compiled alone.
      let digests := (← member response "word_digests").compress
      match ← compileWith lib [] [] "double" with
      | .ok alone =>
          let digest := (← member alone "word_digests").getObjValD "double"
          if !digests.contains ("\"double\":" ++ digest.compress) then
            fail s!"compile: digest of double {digests} differs from alone {digest.compress}"
      | .error error => fail s!"compile alone: {error}"
  -- An instance at `Unit` has its type in its name and, through the primitives
  -- it uses, in its digest, which does not depend on the caller.
  let generic := src "one.firth" "export one;\n: one (forall ρ T; ρ a:T -- ρ s:Seq T) prim seq.empty swap prim seq.push ;"
  let digestsOf (outputs body : String) := do
    let root := src "main.firth" ("import \"one.firth\";\n: main (forall ρ; ρ -- ρ " ++ outputs ++ ") " ++ body ++ " ;")
    match ← compileWith root [generic] [generic] "main" with
    | .ok response => member response "word_digests"
    | .error error => fail s!"compile `{body}`: {error}"
  let every ← digestsOf "a:Seq Unit b:Seq Int c:Seq (Seq Unit)" "unit one 1 one { unit } one"
  let names := ["one[Unit]", "one[Int]", "one[Seq(Unit)]"]
  let found := names.map fun name => (every.getObjValD name).compress
  if found.contains "null" || found.eraseDups.length != names.length then
    fail s!"compile: instances of `one` have digests {every.compress}"
  let alone := (← digestsOf "a:Seq Unit" "unit one").getObjValD "one[Unit]"
  if some alone.compress != found[0]? then
    fail s!"compile: digest of one[Unit] {alone.compress} differs from {found}"
  let tampered := { lib with text := lib.text.replace "dup prim +" "dup prim *" }
  if (← compileWith (main₀ "2 double") [lib] [tampered] "main") matches .ok _ then
    fail "compile: accepted a source envelope whose imported file differs from the checked one"
  if (← compileWith (main₀ "2 double") [lib] [] "main") matches .ok _ then
    fail "compile: accepted a source envelope without its imported file"
  -- The loader reads a program's files from disk, in load order, and refuses
  -- a file whose real path leaves the source root.
  let scratch ← IO.FS.createTempDir
  let outside ← IO.FS.createTempDir
  try
    IO.FS.createDirAll (scratch / "app")
    IO.FS.writeFile (scratch / "lib.firth") lib.text
    IO.FS.writeFile (scratch / "app" / "main.firth") "import \"../lib.firth\";\n: main ( -- r:Int^many ) 2 double;"
    let { main := root, files, .. } ← Firth.Agent.Sources.load scratch.toString "app/main.firth"
    if root.path != "app/main.firth" || files != [lib] then
      fail s!"loader: {repr root} {repr files}"
    -- A missing import is left for the elaborator to report.
    IO.FS.writeFile (scratch / "gone.firth") "import \"absent.firth\"; : g ( -- ) ;"
    let { files := loadedFiles, .. } ← Firth.Agent.Sources.load scratch.toString "gone.firth"
    if !loadedFiles.isEmpty then fail s!"loader: read files for a missing import {repr loadedFiles}"
    IO.FS.writeFile (outside / "secret.firth") ": secret ( -- ) ;"
    let link ← IO.Process.output { cmd := "ln", args := #["-s", (outside / "secret.firth").toString,
      (scratch / "secret.firth").toString] }
    if link.exitCode != 0 then fail s!"loader: ln failed {link.stderr}"
    IO.FS.writeFile (scratch / "leak.firth") "import \"secret.firth\"; : leak ( -- ) secret;"
    let leaked ← try
        let _ ← Firth.Agent.Sources.load scratch.toString "leak.firth"
        pure true
      catch _ => pure false
    if leaked then fail "loader: read a file through a link out of the source root"
    -- The same through a linked directory, and for the root file itself.
    let dirLink ← IO.Process.output { cmd := "ln", args := #["-s", outside.toString,
      (scratch / "elsewhere").toString] }
    if dirLink.exitCode != 0 then fail s!"loader: ln failed {dirLink.stderr}"
    IO.FS.writeFile (scratch / "via-dir.firth") "import \"elsewhere/secret.firth\"; : via ( -- ) secret;"
    let refuses (path : String) : IO Bool := do
      try
        let _ ← Firth.Agent.Sources.load scratch.toString path
        pure false
      catch _ => pure true
    if !(← refuses "via-dir.firth") then
      fail "loader: read a file through a linked directory out of the source root"
    -- An absolute path is no path under the root, even of a file that is there.
    if !(← refuses ((← IO.FS.realPath scratch) / "lib.firth").toString) then
      fail "loader: read a root file by an absolute path"
    if !(← refuses "elsewhere/secret.firth") then
      fail "loader: read a root file through a link out of the source root"
    -- A source root of `/` reads the same files as their own directory.
    let absolute := (← IO.FS.realPath scratch).toString
    let { files := fromSlash, .. } ← Firth.Agent.Sources.load "/" ((absolute.drop 1).toString ++ "/app/main.firth")
    if fromSlash.map (·.text) != [lib.text] then
      fail s!"loader: a source root of / read {repr fromSlash}"
    -- The exporter reads `./app/main.firth` as `app/main.firth` under the working directory.
    let (exportRoot, exportPath) := Firth.Compiler.ExportLean.sourceLocation "./app/main.firth"
    if (exportRoot, exportPath) != (".", "app/main.firth") then
      fail s!"exporter: ./app/main.firth is read as {exportPath} under {exportRoot}"
    let { files := exported, .. } ← Firth.Agent.Sources.load scratch.toString exportPath
    if exported != [lib] then fail s!"exporter: ./app/main.firth loaded {repr exported}"
    -- A root that imports nothing may have a name outside the import-path
    -- grammar; one that imports a file may not.
    IO.FS.writeFile (scratch / "my program.firth") ": alone ( -- ) ;"
    let { main := spaced, files := rest, .. } ← Firth.Agent.Sources.load scratch.toString "my program.firth"
    if spaced.text != ": alone ( -- ) ;" || !rest.isEmpty then
      fail s!"loader: a standalone root with a space in its name read {repr spaced} {repr rest}"
    IO.FS.writeFile (scratch / "my main.firth") "import \"lib.firth\"; : m ( -- ) ;"
    if !(← refuses "my main.firth") then
      fail "loader: read imports for a root path outside the import-path grammar"
    -- A file that is not UTF-8 is refused rather than decoded.
    IO.FS.writeBinFile (scratch / "latin.firth") (ByteArray.mk #[0x3a, 0x20, 0xe9, 0x20, 0x3b])
    IO.FS.writeFile (scratch / "reads-latin.firth") "import \"latin.firth\"; : r ( -- ) ;"
    if !(← refuses "reads-latin.firth") then fail "loader: read a file that is not UTF-8"
    -- Beside a syntax error an import that cannot be read is no failure of the
    -- loader, which reads the others for the hint (`importsOfBroken`).
    for (imported, expected) in [("latin.firth", []), ("secret.firth", []), ("absent.firth", []), ("lib.firth", ["lib.firth"])] do
      IO.FS.writeFile (scratch / "broken.firth") s!"import \"{imported}\";\n: b ( -- r:Int ) 1 ] ;"
      let { files := found, .. } ← Firth.Agent.Sources.load scratch.toString "broken.firth"
      if found.map (·.path) != expected then fail s!"loader: a broken file that imports {imported}: {repr (found.map (·.path))}"
    -- No file is given twice, as the root is when a broken file imports it.
    IO.FS.writeFile (scratch / "broken.firth") "import \"round.firth\";\n: b ( -- r:Int ) 1 ] ;"
    IO.FS.writeFile (scratch / "round.firth") "import \"broken.firth\"; : r ( -- ) ;"
    let { files := found, .. } ← Firth.Agent.Sources.load scratch.toString "round.firth"
    if found.map (·.path) != ["broken.firth"] then fail s!"loader: a broken file that imports the root: {repr (found.map (·.path))}"
    loaderLimits scratch
    libraryLoading scratch outside
  finally
    IO.FS.removeDirAll scratch
    IO.FS.removeDirAll outside
  IO.println "imports: ok"

end Firth.ImportsTest

def main : IO Unit := Firth.ImportsTest.main
