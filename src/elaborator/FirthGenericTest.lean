import elaborator.Firth.Monomorphise
import agent.Firth.Agent.ElaborateAdapter

/-! Generic words (`dec.generic-words`): how type variables are read, which
programs that use them are refused, at which call and with what code, which
instances a program needs and what they are called, and what they do when they
run. Expected stacks are worked out by hand in the comments. -/

open Firth.Elaborator
open Firth.Elaborator.StackEffect
open Firth.Interpreter
open Firth.Agent

private def fail (message : String) : IO α := throw <| IO.userError message

private def expectEq [BEq α] [Repr α] (actual expected : α) (message : String) : IO Unit :=
  if actual == expected then pure ()
  else fail s!"{message}\nactual: {repr actual}\nexpected: {repr expected}"

/-- A report: its file, its code, and the source text it points at. -/
private abbrev Report := String × String × String

private def textAt (text : String) (span : Span) : String :=
  (String.fromUTF8? (text.toUTF8.extract span.start.offset span.stop.offset)).getD "?"

private partial def reportOf (source : Source) : PipelineDiagnostic → Report
  | .stackEffect d => (source.path, d.code, textAt source.text d.primary)
  | .parse d => (source.path, d.code, textAt source.text d.primary)
  | .assumes _ _ _ inner => reportOf source inner
  | other => (source.path, "other", (other.span?.map (textAt source.text)).getD (toString (repr other)))

private def typing : Env := Elaborate.gammaTyping

/-- A program checked file by file, before its instances are made. -/
private def checked (files : List (String × String)) (env : Env := typing)
    (erasure : EffectEnv := Elaborate.gammaErasure) :
    Except (List Report) (List (Source × CheckedProgram)) :=
  let sources := files.map fun (path, text) => ({ path, text } : Source)
  match sources with
  | [] => .error []
  | root :: others =>
      elaborateProgram
        (fun source imported =>
          match elaborateWith { erasureEnv := erasure, typingEnv := env, sourcePath := source.path, imported } source.text with
          | .success program => .ok program
          | .failure reports => .error (reports.map (reportOf source)))
        (fun source error => reportOf source (.parse error)) root others

private def built (files : List (String × String)) (env : Env := typing)
    (erasure : EffectEnv := Elaborate.gammaErasure)
    (wanted : List (String × List AType × List AUsage) := []) (limit : Nat := maxInstances) :
    Except (List Report) (List (Source × CheckedProgram)) :=
  match checked files env erasure with
  | .error reports => .error reports
  | .ok programs => match monomorphise env programs wanted limit with
      | .ok programs => .ok programs
      | .error reports => .error (reports.map fun (source, report) => reportOf source report)

/-- The words of a program, in dictionary order. -/
private def namesOf (files : List (String × String)) : IO (List (String × List String)) :=
  match built files with
  | .ok programs => pure (programs.map fun (source, program) => (source.path, program.words.map (·.name)))
  | .error reports => fail s!"refused: {repr reports}"

private def main? (text : String) : List (String × String) := [("main.firth", text)]

/-! ## Reading -/

private def runReadingTests : IO Unit := do
  for (source, code, text) in
      [ (": f (forall ρ foo; ρ x:Int -- ρ x:Int) ;", "firth.syntax.invalid-type-binder", "foo"),
        -- One letter and digits: a second letter makes it another name.
        (": f (forall ρ T Tx; ρ x:T -- ρ x:T) ;", "firth.syntax.invalid-type-binder", "Tx"),
        (": f (forall ρ Int; ρ x:Int -- ρ x:Int) ;", "firth.syntax.invalid-type-binder", "Int"),
        (": f (forall ρ T T; ρ x:T -- ρ x:T) ;", "firth.syntax.duplicate-type-variable", "T"),
        (": f (forall ρ T; ρ x:T^linear -- ρ x:T) ;", "firth.syntax.usage-on-type-variable", "T^linear"),
        (": f (forall ρ T; ρ x:T^many -- ρ x:T) ;", "firth.syntax.usage-on-type-variable", "T^many"),
        (": f (forall ρ T; ρ f:[ x:T^many -- ] -- ρ) ;", "firth.syntax.usage-on-type-variable", "T^many"),
        -- A `forall` that was not closed still says so.
        (": f (forall ρ T x:T -- ρ x:T) ;", "firth.syntax.missing-forall-separator", "x"),
        -- The effect's own errors, each at the name.
        (": f (forall ρ; ρ x:T -- ρ x:Int) ;", "firth.type.unbound-type-variable", "T"),
        (": f (forall ρ T; ρ x:T g:[ y:Seq U1 -- ] -- ρ x:T) ;", "firth.type.unbound-type-variable", "U1"),
        (": f (forall ρ T; ρ -- ρ x:Int) 1 ;", "firth.type.undetermined-type-variable", "T"),
        (": f (forall ρ T U; ρ x:T -- ρ g:[ x:U -- ]) drop [ drop ] ;",
          "firth.type.undetermined-type-variable", "U") ] do
    match built (main? source) with
    | .error (report :: _) => expectEq report ("main.firth", code, text) s!"refusal of {source}"
    | _ => fail s!"{source} was not refused"
  -- Several variables, one with a digit, and one mentioned only in a
  -- quotation the word takes, which counts as an input.
  match checked (main? ": f (forall ρ T U1; ρ x:T g:[ y:U1 -- ] -- ρ x:T) drop ;") with
  | .ok [(_, { words := [word], .. })] =>
      expectEq (word.scheme.typeVariables, word.scheme.rowVariables) (["T", "U1"], ["ρ"]) "binders"
  | result => fail s!"two type variables were not read: {repr (result.toOption.map (·.length))}"

/-! ## Names -/

private def int : AType := .con "Int" [] .many
private def boolean : AType := .con "Bool" [] .many
private def world : AType := .con "World" [] .linear
private def unit : AType := .con "Unit" [] .many
private def seq (type : AType) : AType := .con "Seq" [type] .many

private def runNameTests : IO Unit := do
  let calls : List (String × List AType × List AUsage × String) :=
    [ ("map", [int, boolean], [], "map[Int,Bool]"),
      ("core.map", [seq (seq int), .con "Text" [] .many], [], "core.map[Seq(Seq(Int)),Text]"),
      ("map", [unit, seq (seq unit)], [], "map[Unit,Seq(Seq(Unit))]"),
      ("map", [.con "Result" [unit, .con "Text" [] .many] .many], [], "map[@Result(Unit,Text)]"),
      ("apply", [], [.many], "apply[^many]"),
      ("apply", [], [.linear], "apply[^linear]"),
      ("apply", [world, int], [.linear, .many], "apply[World,Int,^linear,^many]"),
      -- A declared type has `@` before its name, which may have a point, `?`
      -- or `!` in it, as in a primitive's key.
      ("map", [.con "Request" [] .many], [], "map[@Request]"),
      ("map", [.con "Ok?" [] .many, .con "Go!" [] .many], [], "map[@Ok?,@Go!]"),
      ("map", [.con "geo.Point" [int, seq (.con "Id" [] .many)] .many], [], "map[@geo.Point(Int,Seq(@Id))]") ]
  for (word, types, usages, name) in calls do
    expectEq (instanceName word types usages) (some name) s!"name of {name}"
    match readInstanceName name with
    | some read => expectEq read (word, types, usages) s!"{name} read back"
    | none => fail s!"{name} was not read back"
    expectEq (sourceWordOf name) word s!"word of {name}"
  -- No two calls share a name. A planted naming that leaves the usage out
  -- gives two of these one name, so the check would see it.
  let distinct (names : List String) := names.eraseDups.length == names.length
  expectEq (distinct (calls.map (·.2.2.2))) true "names are distinct"
  expectEq (distinct (calls.filterMap fun (word, types, _) => instanceName word types [])) false
    "a naming that drops the usages is caught"
  -- Not a name: an open type, and any other spelling of one.
  expectEq (instanceName "map" [.var "T"] []) none "an open type has no name"
  expectEq (instanceName "map" [.con "Int" [int] .many] []) none "`Int Int` has no name"
  for text in ["map", "map[]", "map[Int", "map[ Int]", "map[Int,]", "map[^many,Int]", "map[T]", "[Int]",
      "map[Seq(Int]", "map[Seq(Int))]", "map[Int]x", "map[Request]", "map[@Int]", "map[@World]", "map[@Unit]", "map[Unit(Int)]", "map[@Seq(Int)]",
      "map[@]", "map[@1x]", "map[@a b]", "map[Seq]", "map[Int(Int)]", "map[Seq(Int,Int)]", "map[@P()]"] do
    match readInstanceName text with
    | none => pure ()
    | some read => fail s!"{text} was read as an instance: {repr read}"

/-! ## Calls that are refused -/

private def runRefusalTests : IO Unit := do
  let cases : List (String × String × String) :=
    [ -- Nothing says what `T` is.
      (": z (forall ρ T; ρ f:[ x:T -- ] -- ρ) drop ;\n: m (forall ρ; ρ -- ρ) [ drop ] z ;",
        "firth.type.undetermined-type-argument", "z"),
      -- Two inputs say different things.
      (": two (forall ρ T; ρ a:T b:T -- ρ a:T) drop ;\n: m (forall ρ; ρ -- ρ a:Int) 1 true two ;",
        "firth.type.conflicting-type-argument", "two"),
      -- A linear value where the word copies it, drops it, or hands it to a
      -- word that does.
      (": d (forall ρ T; ρ a:T -- ρ a:T b:T) dup ;\n: m (forall ρ; ρ w:World^linear -- ρ w:World^linear v:World^linear) d ;",
        "firth.linearity.type-argument-copied", "d"),
      (": d (forall ρ T; ρ a:T -- ρ) drop ;\n: m (forall ρ; ρ w:World^linear -- ρ) d ;",
        "firth.linearity.type-argument-copied", "d"),
      (": d (forall ρ T; ρ a:T -- ρ) drop ;\n: e (forall ρ U; ρ a:U -- ρ) d ;\n: m (forall ρ; ρ w:World^linear -- ρ) e ;",
        "firth.linearity.type-argument-copied", "e"),
      -- As a local one branch of an `if` uses and the other drops.
      (": d (forall ρ T; ρ a:T c:T b:Bool -- ρ a:T) locals { a c b } { b [ a ] [ c ] if } ;\n: m (forall ρ; ρ v:World^linear w:World^linear -- ρ w:World^linear) true d ;",
        "firth.linearity.type-argument-copied", "d"),
      -- Types that are none a variable may stand for.
      (": i (forall ρ T; ρ a:T -- ρ a:T) ;\n: m (forall ρ; ρ -- ρ f:[ x:Int -- y:Int ]) [ 1 prim + ] i ;",
        "firth.type.quotation-type-argument", "i"),
      -- A usage that is not the type's own, which no name would tell from
      -- the type's: at the call, whatever else calls the word.
      (": i (forall ρ T; ρ a:T -- ρ a:T) ;\n: m (forall ρ; ρ n:Int^linear -- ρ n:Int^linear) i ;",
        "firth.linearity.type-argument-usage", "i"),
      (": i (forall ρ T; ρ a:T -- ρ a:T) ;\n: m (forall ρ; ρ n:Int^linear -- ρ n:Int^linear) i ;\n: k (forall ρ; ρ -- ρ n:Int) 1 i ;",
        "firth.linearity.type-argument-usage", "i"),
      (": i (forall ρ T; ρ a:T -- ρ a:T) ;\n: m (forall ρ; ρ w:World -- ρ w:World) i ;",
        "firth.linearity.type-argument-usage", "i"),
      -- `T` is `World`, which makes `Seq World`.
      (": n (forall ρ T; ρ a:T f:[ s:Seq T -- ] -- ρ a:T) drop ;\n: m (forall ρ; ρ w:World^linear -- ρ w:World^linear) [ drop ] n ;",
        "firth.type.non-data-type-argument", "n"),
      -- The same, one generic word further in: at the call outside both.
      (": n (forall ρ T; ρ a:T f:[ s:Seq T -- ] -- ρ a:T) drop ;\n: o (forall ρ T; ρ a:T -- ρ a:T) [ drop ] n ;\n: m (forall ρ; ρ w:World^linear -- ρ w:World^linear) o ;",
        "firth.type.non-data-type-argument", "o"),
      -- `T` is itself a `Seq World`, which has no canonical name either: it is
      -- refused as no data type, not as an instance that could not be named.
      (": h (forall ρ T; ρ a:T -- ρ xs:Seq T) h ;\n: id (forall ρ T; ρ a:T -- ρ b:T) ;\n: eat (forall ρ T; ρ a:T -- ρ) eat ;\n: f (forall ρ T; ρ a:T -- ρ) [ id eat ] swap h swap call ;\n: main (forall ρ; ρ w:World^linear -- ρ) f ;",
        "firth.type.non-data-type-argument", "f"),
      -- A word that calls itself at `Seq T`, and two that call each other.
      (": lift (forall ρ T; ρ f:[ x:T -- ] -- ρ g:[ x:Seq T -- ]) drop [ drop ] ;\n: g (forall ρ T; ρ f:[ x:T -- ] -- ρ) lift g ;",
        "firth.type.polymorphic-recursion", "g"),
      (": lift (forall ρ T; ρ f:[ x:T -- ] -- ρ g:[ x:Seq T -- ]) drop [ drop ] ;\n: g (forall ρ T; ρ f:[ x:T -- ] -- ρ) h ;\n: h (forall ρ T; ρ f:[ x:T -- ] -- ρ) lift g ;",
        "firth.type.polymorphic-recursion", "g"),
      -- A generic word no other word uses is checked all the same: its body
      -- treats `T` as an `Int`.
      (": inc (forall ρ T; ρ a:T -- ρ b:T) 1 prim + ;\n: m (forall ρ; ρ -- ρ x:Int) 1 ;",
        "firth.type.primitive-input-mismatch", "prim +"),
      (": pair (forall ρ T U; ρ a:T b:U -- ρ b:U a:T) ;",
        "firth.type.declared-effect-mismatch", "(forall ρ T U; ρ a:T b:U -- ρ b:U a:T)") ]
  for (source, code, text) in cases do
    match built (main? source) with
    | .error (report :: _) => expectEq report ("main.firth", code, text) s!"refusal of {source}"
    | .error [] => fail s!"{source} was refused with no report"
    | .ok _ => fail s!"{source} was not refused"
  -- The same from two files: the one at fault is refused, and the other
  -- file's call is not.
  let once := ("a.firth", "import \"id.firth\";\nexport once;\n: once (forall ρ; ρ n:Int^linear -- ρ n:Int^linear) id ;")
  let id := ("id.firth", "export id;\n: id (forall ρ T; ρ x:T -- ρ y:T) ;")
  match built [("main.firth", "import \"a.firth\";\nimport \"id.firth\";\n: main (forall ρ; ρ -- ρ n:Int) 1 id ;"), once, id] with
  | .error reports => expectEq reports.head? (some ("a.firth", "firth.linearity.type-argument-usage", "id")) "usage in an import"
  | .ok _ => fail "`Int^linear` was accepted for a type variable"
  -- Each call outside a generic word is reported, not only the first.
  match built (main? (": d (forall ρ T; ρ a:T -- ρ) drop ;\n: m (forall ρ; ρ w:World^linear -- ρ) d ;\n" ++
      ": n (forall ρ; ρ w:World^linear -- ρ) d ;")) with
  | .error reports =>
      expectEq (reports.map (·.2.1))
        ["firth.linearity.type-argument-copied", "firth.linearity.type-argument-copied"] "both calls"
  | .ok _ => fail "two copies of the world were accepted"

/-! ## Instances -/

private def runInstanceTests : IO Unit := do
  -- One for each choice of types, once however often it is called, and in
  -- the generic word's place among its file's words.
  expectEq (← namesOf (main? (": before (forall ρ; ρ -- ρ x:Int) 1 id 2 id drop ;\n" ++
      ": id (forall ρ T; ρ a:T -- ρ a:T) ;\n: after (forall ρ; ρ -- ρ b:Bool) true id ;")))
    [("main.firth", ["before", "id[Int]", "id[Bool]", "after"])] "one instance for each type"
  expectEq (← namesOf (main? (": id (forall ρ T; ρ a:T -- ρ a:T) ;\n" ++
      ": m (forall ρ; ρ -- ρ u:Unit v:Seq Unit) unit id { unit } id ;")))
    [("main.firth", ["id[Unit]", "id[Seq(Unit)]", "m"])] "instances at `Unit`"
  -- A word calling itself at the same types needs one, and one that swaps
  -- them, two.
  expectEq (← namesOf (main? (": loop (forall ρ T; ρ a:T n:Int -- ρ a:T)\n" ++
      "  locals { a n } { n 0 prim = [ a ] [ a n 1 prim - loop ] if } ;\n" ++
      ": turn (forall ρ T U; ρ a:T b:U n:Int -- ρ)\n" ++
      "  locals { a b n } { n 0 prim = [ ] [ b a n 1 prim - turn ] if } ;\n" ++
      ": m (forall ρ; ρ -- ρ x:Int) 7 3 loop 1 true 5 turn ;")))
    [("main.firth", ["loop[Int]", "turn[Int,Bool]", "turn[Bool,Int]", "m"])] "recursion"
  -- A local that both branches of an `if` use once is moved, never copied,
  -- so it may be of a type that must be used once.
  expectEq (← namesOf (main? (": d (forall ρ T; ρ a:T b:Bool -- ρ a:T) locals { a b } { b [ a ] [ a ] if } ;\n" ++
      ": m (forall ρ; ρ w:World^linear -- ρ w:World^linear) true d ;")))
    [("main.firth", ["d[World]", "m"])] "a linear local in both branches"
  -- A `^linear` quotation parameter takes a quotation that may be used many
  -- times and one that captured the world, by an instance for each.
  expectEq (← namesOf (main? (": once (forall ρ T; ρ x:T f:[ x:T -- y:T ]^linear -- ρ y:T) call ;\n" ++
      ": c (forall ρ; ρ w:World^linear -- ρ w:World^linear) locals { w } { 1 [ drop w ] leave } ;\n" ++
      ": leave (forall ρ T; ρ x:Int f:[ x:Int -- y:T ]^linear -- ρ y:T) call ;\n" ++
      ": a (forall ρ; ρ x:Int -- ρ y:Int) [ 1 prim + ] once ;\n" ++
      ": pass (forall ρ; ρ x:Int f:[ x:Int -- y:Int ]^linear -- ρ y:Int) once ;\n" ++
      ": b (forall ρ; ρ x:Int -- ρ y:Int) [ 2 prim + ] pass ;")))
    [("main.firth", ["once[Int,^many]", "c", "leave[World,^linear]", "a", "pass[^many]", "b"])] "usages"
  match built (main? (": once (forall ρ; ρ w:World^linear f:[ w:World^linear -- w:World^linear ]^linear -- ρ w:World^linear) call ;\n" ++
      ": m (forall ρ; ρ w:World^linear g:[ w:World^linear -- w:World^linear ]^linear -- ρ w:World^linear) once ;")) with
  | .ok [(_, program)] =>
      -- `m` is generic in `g`'s usage too, so nothing reaches either.
      expectEq (program.words.map (·.name), program.generic.map (·.name)) ([], ["once", "m"]) "no roots"
  | result => fail s!"a `^linear` parameter passed on: {repr (result.toOption.map (·.length))}"
  -- Asked for by name, as the exporter does, with what each needs.
  let library := ": once (forall ρ; ρ x:Int f:[ x:Int -- y:Int ]^linear -- ρ y:Int) call ;\n" ++
    ": m (forall ρ; ρ x:Int g:[ x:Int -- y:Int ]^linear -- ρ y:Int) once ;"
  match readInstanceName "m[^linear]" with
  | none => fail "m[^linear] is a name"
  | some wanted => match built (main? library) (wanted := [wanted]) with
      | .ok [(_, program)] =>
          expectEq (program.words.map (·.name)) ["once[^linear]", "m[^linear]"] "a wanted instance"
          expectEq (program.words.map fun word => (word.scheme.typeVariables, word.scheme.usageParams))
            [([], []), ([], [])] "an instance quantifies rows only"
      | result => fail s!"m[^linear] was not made: {repr (result.toOption.map (·.length))}"
  -- A usage nothing decides is `many`, in one made of others too.
  expectEq (← namesOf (main? (": run (forall ρ; ρ f:[ ρ -- ρ ]^linear -- ρ) call ;\n" ++
      ": m (forall ρ; ρ -- ρ) [ compose run ] drop ;")))
    [("main.firth", ["run[^many]", "m"])] "an undecided usage"
  -- The limit on instances is a report at the call, not a loop.
  match built (main? (": id (forall ρ T; ρ a:T -- ρ a:T) ;\n: m (forall ρ; ρ -- ρ) 1 id drop true id drop \"a\" id drop ;"))
      (limit := 2) with
  | .error [report] => expectEq report ("main.firth", "firth.type.instance-limit", "id") "the instance limit"
  | _ => fail "a third instance was made under a limit of two"

/-- Three files: a library, one that builds on it with generic words of its
own, and a program. Each instance is in the file of its word. -/
private def runImportTests : IO Unit := do
  let library := ("lib/base.firth", "export both;\n" ++
    ": both (forall ρ T; ρ a:T f:[ a:T -- ] -- ρ a:T) locals { a f } { a f call a } ;\n")
  let middle := ("lib/mid.firth", "import \"base.firth\";\nexport twice;\n" ++
    ": twice (forall ρ U; ρ a:U f:[ a:U -- ] -- ρ a:U) locals { a f } { a f both f both } ;\n")
  let root := ("main.firth", "import \"lib/mid.firth\";\n" ++
    ": m (forall ρ; ρ -- ρ a:Int b:Bool) 1 [ drop ] twice true [ drop ] twice ;\n")
  expectEq (← namesOf [root, middle, library])
    [("lib/base.firth", ["both[Int]", "both[Bool]"]), ("lib/mid.firth", ["twice[Int]", "twice[Bool]"]),
     ("main.firth", ["m"])] "instances of three files"
  -- A report about a word two imports away is at the program's own call.
  let bad := ("main.firth", "import \"lib/mid.firth\";\n" ++
    ": m (forall ρ; ρ w:World^linear f:[ w:World^linear -- ] -- ρ w:World^linear) twice ;\n")
  match built [bad, middle, library] with
  | .error [report] =>
      expectEq report
        ("main.firth", "firth.linearity.type-argument-copied", "twice") "a report across files"
  | result => fail s!"the world was copied two files away: {repr (result.toOption.map (·.length))}"

/-! ## The second check -/

/-- A planted rewriting that forgets the bodies of quotations. -/
private def renameOutside (names : List (Nat × String)) (program : KernelProgram) : KernelProgram :=
  program.zipIdx.map fun (item, index) => match item.atom with
    | .word name => { item with atom := .word ((names.lookup index).getD name) }
    | _ => item

private partial def sourceNames (program : KernelProgram) : List String :=
  program.flatMap fun item => match item.atom with
    | .word name => [name]
    | _ => sourceNames item.children

/-- Every word the pass writes is checked again against the instances. A
rewriting that misses a call, misplaces one, or leaves a quotation's two
forms at odds does not get past that check. -/
private def runRecheckTests : IO Unit := do
  let source := ": id (forall ρ T; ρ a:T -- ρ a:T) ;\n" ++
    ": m (forall ρ; ρ -- ρ a:Int b:Bool) 1 id [ true id ] call ;"
  let (.ok [(_, before)], .ok [(_, after)]) := (checked (main? source), built (main? source))
    | fail "the program with a call inside a quotation was refused"
  let some word := before.words.find? (·.name == "m") | fail "no word m"
  let some written := after.words.find? (·.name == "m") | fail "no word m afterwards"
  expectEq (sourceNames written.program) ["id[Int]", "id[Bool]"] "both calls are named"
  let env : Env := { typing with word := fun name => (after.words.find? (·.name == name)).map (·.scheme) }
  let accepts (program : KernelProgram) := (check env word.scheme program word.boundary).toBool
  expectEq (accepts written.program) true "the rewritten program"
  expectEq (accepts (renameOutside [(1, "id[Int]")] word.program)) false
    "a rewriting that forgets quotations"
  -- The two names exchanged, and each one call too far.
  expectEq (accepts (resolveCalls (word.sites.map fun site => { site with index := 1 - site.index }) word.program))
    false "names exchanged"
  expectEq (accepts (resolveCalls (word.sites.map fun site => { site with index := site.index + 1 }) word.program))
    false "names one call too far"
  -- A quotation whose body was rewritten and whose located atoms were not.
  expectEq (accepts (written.program.zip word.program |>.map fun (new, old) => { new with children := old.children }))
    false "a quotation's two forms at odds"

/-- In the comparison with the source, a primitive may become a key of its own
family and no other. -/
private def runPrimitiveNameTests : IO Unit := do
  let written : KernelProgram := [located emptySpan (.prim (.named "="))]
  let keyed (key : PrimKey) : KernelProgram := [located emptySpan (.prim key)]
  expectEq (onlyNamed written (keyed (.eq .text))) true "the equality of texts"
  expectEq (onlyNamed written (keyed (.cmp .lt))) false "another primitive"
  expectEq (onlyNamed written (keyed (.seq .push .text))) false "another family"
  let push : KernelProgram := [located emptySpan (.prim (.named "seq.push"))]
  expectEq (onlyNamed push (keyed (.seq .push .text))) true "a push of texts"
  expectEq (onlyNamed push (keyed (.seq .at .text))) false "another operation on sequences"

/-- `monomorphise` itself refuses what it would write, on files whose words
were tampered with after they were checked. Without its checks, each of these
is accepted. -/
private def runTamperedTests : IO Unit := do
  let refusedAs (source : String) (tamper : CheckedWord → CheckedWord) (word reason : String) : IO Unit := do
    let .ok files := checked (main? source) | fail s!"{source} was refused"
    let files := files.map fun (file, program) => (file, { program with words := program.words.map tamper })
    match monomorphise typing files with
    | .error [(_, .stackEffect report)] =>
        expectEq (report.code, report.instanceFailure) ("firth.internal.instance-recheck", some (word, reason)) source
    | .error _ => fail s!"{source}: another report was expected"
    | .ok _ => fail s!"{source}: a tampered program was accepted"
  -- The world copied, once the need that forbids it is forgotten: only the
  -- ordinary checker sees it.
  refusedAs (": d (forall ρ T; ρ a:T -- ρ b:T c:T) dup ;\n" ++
      ": m (forall ρ; ρ w:World^linear -- ρ w:World^linear v:World^linear) d ;")
    (fun word => { word with needs := [] }) "d[World]" "firth.linearity.usage-mismatch"
  -- A call named at another type.
  refusedAs ": i (forall ρ T; ρ a:T -- ρ b:T) ;\n: m (forall ρ; ρ -- ρ b:Bool) true i ;"
    (fun word => { word with sites := word.sites.map fun site => { site with types := [("T", int)] } })
    "m" "firth.type.word-input-mismatch"
  -- A call sent to another word of the same type: the checker accepts it,
  -- and the comparison with the source does not.
  refusedAs (": one (forall ρ T; ρ a:T b:T -- ρ a:T) drop ;\n: two (forall ρ T; ρ a:T b:T -- ρ b:T) swap drop ;\n" ++
      ": m (forall ρ; ρ -- ρ n:Int) 1 2 one 3 two ;")
    (fun word => { word with sites := word.sites.map fun site => { site with callee := "two" } })
    "m" "its program is not the one written"
  -- `onlyNamed` on a changed literal, a lost atom, and a changed quotation.
  let some (word : CheckedWord) := (match checked (main? (": i (forall ρ T; ρ a:T -- ρ a:T) ;\n" ++
      ": m (forall ρ; ρ -- ρ a:Int) 1 [ 2 prim + i ] call ;")) with
    | .ok files => files.findSome? fun ((_, program) : Source × CheckedProgram) => program.words.find? (·.name == "m")
    | .error _ => none) | fail "no word m to compare"
  let named := resolveCalls word.sites word.program
  expectEq (named == word.program) false "a call was named"
  expectEq (onlyNamed word.program named) true "only names differ"
  expectEq (onlyNamed word.program (named.drop 1)) false "an atom lost"
  expectEq (onlyNamed word.program (named.map fun (item : LocatedKernel) => match item.atom with
    | .lit _ => { item with atom := .lit (.int 7) }
    | _ => item)) false "a literal changed"
  expectEq (onlyNamed word.program (named.map fun (item : LocatedKernel) => match item.atom with
    | .quotation _ => { item with atom := .quotation .empty }
    | _ => item)) false "a quotation emptied"
  runPrimitiveNameTests

/-! ## A primitive with a type parameter -/

/-- The language has none yet, so two are added here: `prim seq.at` at any
element type, and `prim seq.empty`, whose type only what follows can say.
An instance is checked again under its key, which `seq.at` has at `Int` and
`Bool` and `seq.empty` at `Int`. -/
private def runPrimitiveTests : IO Unit := do
  let at_ (type : AType) : Scheme :=
    { rowVariables := ["ρ"], input := .snoc (.snoc (.row (.rigid "ρ")) (seq type)) int
      output := .snoc (.row (.rigid "ρ")) type }
  let empty (type : AType) : Scheme :=
    { rowVariables := ["ρ"], input := .row (.rigid "ρ"), output := .snoc (.row (.rigid "ρ")) (seq type) }
  let env : Env := { typing with primitive := fun
    | "seq.at" => some { at_ (.var "T") with typeVariables := ["T"] }
    | "seq.at[Int]" => some (at_ int)
    | "seq.at[Bool]" => some (at_ boolean)
    | "seq.empty" => some { empty (.var "T") with typeVariables := ["T"] }
    | "seq.one" => some { rowVariables := ["ρ"], typeVariables := ["T"], input := .snoc (.row (.rigid "ρ")) (.var "T")
                          output := .snoc (.row (.rigid "ρ")) (seq (.var "T")) }
    | "seq.empty[Int]" => some (empty int)
    | name => typing.primitive name }
  let erasure : EffectEnv := { Elaborate.gammaErasure with primitive := fun
    | "seq.at" => some { input := [.many, .many], output := [.many], rowPreserving := true }
    | "seq.empty" => some { input := [], output := [.many], rowPreserving := true }
    | "seq.one" => some { input := [.many], output := [.many], rowPreserving := true }
    | name => Elaborate.gammaErasure.primitive name }
  let primitives (program : KernelProgram) := program.filterMap fun item => match item.atom with
    | .prim key => some key.render
    | _ => none
  match built (main? (": first (forall ρ T; ρ xs:Seq T -- ρ x:T) 0 prim seq.at ;\n" ++
      ": m (forall ρ; ρ xs:Seq Int ys:Seq Bool -- ρ x:Int y:Bool) locals { xs ys } { xs first ys first } ;\n" ++
      ": n (forall ρ; ρ -- ρ xs:Seq Int) prim seq.empty ;")) env erasure with
  | .ok [(_, program)] =>
      expectEq (program.words.map fun word => (word.name, primitives word.program))
        [("first[Int]", ["seq.at[Int]"]), ("first[Bool]", ["seq.at[Bool]"]), ("m", []),
         ("n", ["seq.empty[Int]"])] "each primitive at its type"
  | .ok _ => fail "one file was expected"
  | .error reports => fail s!"generic primitives were refused: {repr reports}"
  -- An instance is rechecked under the name it was given: this environment has
  -- no `seq-int.at` to find instead.
  let spelled : Env := { env with
    primitive := fun callee => if callee.startsWith "seq-" then none else env.primitive callee }
  match built (main? (": first (forall ρ T; ρ xs:Seq T -- ρ x:T) 0 prim seq.at ;\n" ++
      ": m (forall ρ; ρ xs:Seq Int -- ρ x:Int) first ;")) spelled erasure with
  | .ok [(_, program)] =>
      expectEq (program.words.map fun word => (word.name, primitives word.program))
        [("first[Int]", ["seq.at[Int]"]), ("m", [])] "a primitive found by its key"
  | .ok _ => fail "one file was expected"
  | .error reports => fail s!"a primitive known only by its key was refused: {repr reports}"
  match built (main? ": m (forall ρ; ρ -- ρ) prim seq.empty drop ;") env erasure with
  | .error [report] =>
      expectEq report
        ("main.firth", "firth.type.undetermined-type-argument", "prim seq.empty") "an element type nothing says"
  | result => fail s!"an element type nothing says was accepted: {repr (result.toOption.map (·.length))}"
  -- What a primitive holds is data, as what a declared type holds is.
  match built (main? (": lose (forall ρ T; ρ x:T -- ρ) prim seq.one drop ;\n: via (forall ρ U; ρ x:U -- ρ) lose ;\n" ++
      ": m (forall ρ; ρ w:World^linear -- ρ) via ;")) env erasure with
  | .error [report] =>
      expectEq report ("main.firth", "firth.type.non-data-type-argument", "via") "the world in a sequence"
  | result => fail s!"the world in a sequence: {repr (result.toOption.map (·.length))}"

/-! ## Running -/

private def run? (source entry : String) (stack : List Value) : IO (List Value) := do
  match built (main? source) with
  | .ok [(_, program)] =>
      let entries := program.words.map fun word =>
        (word.name, ({ type := { rowVariables := ["ρ"], input := .row "ρ", output := .row "ρ" }
                       body := toProgram word.program } : WordEntry))
      match entries.lookup entry with
      | none => fail s!"no word {entry}"
      | some word =>
          match run (standardGamma []) (entries.lookup ·) defaultCosts 10000
              { stack := stack.reverse, program := word.body } with
          | .terminal final _ _ => pure final.stack.reverse
          | result => fail s!"{entry} did not finish: {repr result}"
  | .ok _ => fail "one file was expected"
  | .error reports => fail s!"{entry} was refused: {repr reports}"

/-- `fold`, `map` and `filter` written once and used at `Int` and `Bool`. -/
private def runResultTests : IO Unit := do
  let library :=
    ": fold (forall ρ T U; ρ xs:Seq T acc:U len:[ xs:Seq T -- n:Int ] at:[ xs:Seq T i:Int -- x:T ] f:[ acc:U x:T -- acc:U ] -- ρ r:U)\n" ++
    "  locals { xs acc len at f } { xs 0 acc len at f fold-from } ;\n" ++
    ": fold-from (forall ρ T U; ρ xs:Seq T i:Int acc:U len:[ xs:Seq T -- n:Int ] at:[ xs:Seq T i:Int -- x:T ] f:[ acc:U x:T -- acc:U ] -- ρ r:U)\n" ++
    "  locals { xs i acc len at f } {\n" ++
    "    i xs len call prim <\n" ++
    "    [ xs i 1 prim + acc xs i at call f call len at f fold-from ] [ acc ] if } ;\n" ++
    ": map (forall ρ T U; ρ xs:Seq T ys:Seq U len:[ xs:Seq T -- n:Int ] at:[ xs:Seq T i:Int -- x:T ] push:[ ys:Seq U y:U -- ys:Seq U ] f:[ x:T -- y:U ] -- ρ ys:Seq U)\n" ++
    "  locals { xs ys len at push f } { xs ys len at [ f call push call ] fold } ;\n" ++
    ": filter (forall ρ T; ρ xs:Seq T ys:Seq T len:[ xs:Seq T -- n:Int ] at:[ xs:Seq T i:Int -- x:T ] push:[ ys:Seq T y:T -- ys:Seq T ] keep:[ x:T -- b:Bool ] -- ρ ys:Seq T)\n" ++
    "  locals { xs ys len at push keep } { xs ys len at [ locals { ys x } { x keep call [ ys x push call ] [ ys ] if } ] fold } ;\n"
  let ints (values : List Int) : Value := .literal (.intSeq values)
  let bools (values : List Bool) : Value := .literal (.boolSeq values)
  let ofInt := "[ prim seq-int.len ] [ prim seq-int.at ]"
  let ofBool := "[ prim seq-bool.len ] [ prim seq-bool.at ]"
  for (body, effect, input, expected) in
      [ -- ((0 + 3) + 4) + 5 = 12, and `100` below is left alone.
        (s!"0 {ofInt} [ prim + ] fold", "xs:Seq Int -- ρ r:Int", ints [3, 4, 5], .literal (.int 12)),
        -- `true` counted: 1 + 0 + 1.
        (s!"0 {ofBool} [ [ 1 prim + ] [ ] if ] fold", "xs:Seq Bool -- ρ r:Int", bools [true, false, true], .literal (.int 2)),
        -- One type to another: 3 > 3, 4 > 3, 5 > 3.
        (s!"prim seq-bool.empty {ofInt} [ prim seq-bool.push ] [ 3 prim > ] map", "xs:Seq Int -- ρ r:Seq Bool",
          ints [3, 4, 5], bools [false, true, true]),
        (s!"prim seq-int.empty {ofBool} [ prim seq-int.push ] [ [ 7 ] [ 9 ] if ] map", "xs:Seq Bool -- ρ r:Seq Int",
          bools [true, false], ints [7, 9]),
        (s!"prim seq-int.empty {ofInt} [ prim seq-int.push ] [ 4 prim = prim not ] filter", "xs:Seq Int -- ρ r:Seq Int",
          ints [3, 4, 5, 4], ints [3, 5]),
        (s!"prim seq-bool.empty {ofBool} [ prim seq-bool.push ] [ ] filter", "xs:Seq Bool -- ρ r:Seq Bool",
          bools [true, false, true], bools [true, true]) ] do
    let below : Value := .literal (.int 100)
    expectEq (← run? (library ++ s!": f (forall ρ; ρ {effect}) {body} ;") "f" [below, input])
      [below, expected] s!"result of {body}"
  -- The two instances of a word with a `^linear` parameter: one given a
  -- quotation that captured the world, which it leaves in place of its input,
  -- and one that captured nothing, 5 + 1.
  let world : Value := .world { (default : Firth.World.State) with stdin := [3] }
  let once := ": once (forall ρ T; ρ x:Int f:[ x:Int -- y:T ]^linear -- ρ y:T) call ;\n"
  expectEq (← run? (once ++ ": f (forall ρ; ρ w:World^linear x:Int -- ρ w:World^linear) locals { w x } { x [ drop w ] once } ;")
      "f" [.literal (.int 9), world, .literal (.int 5)])
    [.literal (.int 9), world] "a quotation that captured the world"
  expectEq (← run? (once ++ ": f (forall ρ; ρ x:Int -- ρ y:Int) [ 1 prim + ] once ;") "f" [.literal (.int 5)])
    [.literal (.int 6)] "a `many` quotation"

def main : IO Unit := do
  runReadingTests
  runNameTests
  runRefusalTests
  runInstanceTests
  runImportTests
  runRecheckTests
  runTamperedTests
  runPrimitiveTests
  runResultTests
  IO.println "generic word tests passed"
