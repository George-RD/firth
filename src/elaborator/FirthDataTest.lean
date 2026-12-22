import elaborator.Firth.Monomorphise
import agent.Firth.Agent.ElaborateAdapter

/-! Records, variants and `match` (`dec.typed-records-and-variants`,
`dec.declared-data`): which declarations, operations and matches are refused,
where and with what code, what the messages say, the instances of a program's
types, and the kernel program each operation and match is. The kernel programs
are written out by hand from `dec.declared-data`. Nothing runs here: the
kernel has no such operations yet (`todo.data-declarations-and-match`). -/

open Firth.Elaborator
open Firth.Elaborator.StackEffect
open Firth.Interpreter (Atom Program)
open Firth.Agent

private def fail (message : String) : IO α := throw <| IO.userError message

private def expectEq [BEq α] [Repr α] (actual expected : α) (message : String) : IO Unit :=
  if actual == expected then pure ()
  else fail s!"{message}\nactual: {repr actual}\nexpected: {repr expected}"

private def contains (text part : String) : Bool := (text.splitOn part).length > 1

/-- A report: its file, its code, the source text it points at, its message
and its hint. -/
private structure Report where
  file : String
  code : String
  text : String
  message : String
  hint : String
  deriving Repr

private def config : PipelineConfig :=
  { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }

/-- The files of a program checked as an agent has them checked, the first
being its root. -/
private def built (files : List (String × String)) :
    Except (List Report) (List (Source × CheckedProgram)) :=
  match files.map fun (path, text) => ({ path, text } : Source) with
  | [] => .error []
  | root :: others =>
      (elaborateSources { payloadId := "p", requestId := "r", source := .path root.path } root others config).mapError
        fun envelopes => envelopes.filterMap fun envelope => match envelope.body with
          | .diagnostic diagnostic =>
              let param (name : String) := ((diagnostic.messageParams.getObjValAs? String name).toOption).getD ""
              let file := match diagnostic.location.source with
                | .path path => path
                | _ => "?"
              some { file, code := diagnostic.code, message := param "message", hint := param "hint"
                     text := (((files.lookup file).map fun text => slice text diagnostic.location.range).getD "?") }
          | _ => none
where
  offset (text : String) (at_ : Firth.Agent.Position) : Nat :=
    let lines := text.splitOn "\n"
    ((lines.take (at_.line - 1)).map (·.length + 1)).sum + (at_.column - 1)
  slice (text : String) (range : Firth.Agent.SourceRange) : String :=
    String.ofList ((text.toList.take (offset text range.stop)).drop (offset text range.start))

mutual
  /-- A kernel program as text: `dup prim:node.case[Option(Int)] 1 [ drop ]`. -/
  private partial def atomText : Atom → String
    | .lit (.int value) => toString value
    | .lit (.bool value) => toString value
    | .lit (.text bytes) => s!"text:{bytes.length}"
    | .quotation body => s!"[ {programText body} ]"
    | .dup => "dup" | .drop => "drop" | .swap => "swap" | .dip => "dip" | .call => "call"
    | .compose => "compose" | .quote => "quote" | .ifThenElse => "if"
    | .pick depth => s!"pick:{depth}" | .roll depth => s!"roll:{depth}"
    | .word name => name
    | .prim name => s!"prim:{name}"
    | _ => "?"

  private partial def programText : Program → String
    | .empty => ""
    | .cons atom .empty => atomText atom
    | .cons atom rest => atomText atom ++ " " ++ programText rest
end

private def option : String := "variant Option T { some:T none }\n"
private def color : String := "variant Color { red green blue }\n"
private def item : String := "record Item { id:Int name:Text }\n"

/-- The program of each word of the root file. -/
private def programsOf (text : String) : IO (List (String × String)) :=
  match built [("main.firth", text)] with
  | .ok programs => pure (programs.flatMap fun (_, program) => program.words.map fun word =>
      (word.name, programText (toProgram word.program)))
  | .error reports => fail s!"refused: {text}\n{repr reports}"

/-! ## What is refused -/

/-- A refused source, its code, the text the report points at and words of
its message or hint that tell the author what to write. -/
private structure Refusal where
  source : String
  code : String
  text : String
  says : List String

private def refusals : List Refusal :=
  let f := " : f (forall ρ; ρ -- ρ) ;"
  let g (body : String) := option ++ s!": g (forall ρ; ρ o:Option Int -- ρ n:Int) {body} ;"
  let c (body : String) := color ++ s!": g (forall ρ; ρ c:Color -- ρ n:Int) {body} ;"
  [ -- Declarations.
    ⟨"record point { x:Int }" ++ f, "firth.type.type-name-case", "point", ["`Point`"]⟩,
    ⟨"record T { x:Int }" ++ f, "firth.type.reserved-type-name", "T", ["type variable"]⟩,
    ⟨"variant A1 { a b }" ++ f, "firth.type.reserved-type-name", "A1", ["type variable"]⟩,
    ⟨"record Text { x:Int }" ++ f, "firth.type.reserved-type-name", "Text", ["type of the language"]⟩,
    ⟨"record Pt { x:Int, y:Int }" ++ f, "firth.syntax.member-separator", ",", ["separated by spaces"]⟩,
    ⟨"variant Vt { a | b }" ++ f, "firth.syntax.member-separator", "|", ["separated by spaces"]⟩,
    ⟨"record Pt { x }" ++ f, "firth.syntax.field-without-type", "x", ["`x:Int`"]⟩,
    ⟨"variant Sh { circle Int dot }" ++ f, "firth.syntax.malformed-payload", "Int", ["`circle:Int`"]⟩,
    ⟨"variant Sh { circle(Int) dot }" ++ f, "firth.syntax.malformed-payload", "circle(", ["`circle:Int`"]⟩,
    ⟨"record Pt = { x:Int }" ++ f, "firth.syntax.malformed-type-declaration", "=", ["type parameters"]⟩,
    ⟨"record Pt a { x:Int }" ++ f, "firth.syntax.invalid-type-parameter", "a", ["one capital letter"]⟩,
    ⟨"record Pt T T { x:T }" ++ f, "firth.type.duplicate-type-parameter", "T", ["twice"]⟩,
    ⟨"struct Pt { x:Int }" ++ f, "firth.syntax.invalid-declaration", "struct", ["`record`", "`variant`"]⟩,
    ⟨"record Pt { }" ++ f, "firth.type.empty-record", "Pt", ["at least one"]⟩,
    ⟨"variant Vt { }" ++ f, "firth.type.too-few-cases", "Vt", ["at least two"]⟩,
    ⟨"variant Vt { a:Int }" ++ f, "firth.type.too-few-cases", "Vt", ["`a`", "declare a `record`"]⟩,
    ⟨"record Pt { a:Int a:Text }" ++ f, "firth.type.duplicate-field", "a", ["twice"]⟩,
    ⟨"variant Vt { a:Int a }" ++ f, "firth.type.duplicate-case", "a", ["twice"]⟩,
    ⟨"record Pt { pack:Int }" ++ f, "firth.type.reserved-field-name", "pack", ["Rename the field"]⟩,
    ⟨"record Pt { set-a:Int }" ++ f, "firth.type.reserved-field-name", "set-a", ["`set-f`"]⟩,
    ⟨"variant Vt { seq b }" ++ f, "firth.type.reserved-field-name", "seq", ["Rename the case"]⟩,
    ⟨"variant Vt { dup b }" ++ f, "firth.type.reserved-field-name", "dup", ["word of the language"]⟩,
    ⟨"record Pt { a:Int^linear }" ++ f, "firth.type.linear-field", "Int^linear", ["Leave out the `^linear`"]⟩,
    ⟨"variant Vt { a:Int^linear b }" ++ f, "firth.type.linear-field", "Int^linear", ["`a`"]⟩,
    ⟨"record Pt { w:World^linear }" ++ f, "firth.type.non-data-field", "World^linear", ["not data"]⟩,
    ⟨"record Pt { q:[ x:Int -- ] }" ++ f, "firth.type.non-data-field", "[ x:Int -- ]", ["not data"]⟩,
    ⟨"record Pt { a:Int{true} }" ++ f, "firth.syntax.refinement-in-type", "{true}", ["Leave it out"]⟩,
    ⟨"record Pt { a:int }" ++ f, "firth.type.unknown-type", "int", ["`Int`"]⟩,
    ⟨"record Pt { a:String }" ++ f, "firth.type.unknown-type", "String", ["`Text`"]⟩,
    ⟨"record Pt { a:Foo }" ++ f, "firth.type.unknown-type", "Foo", ["Declare it"]⟩,
    ⟨"record Pt { a:T }" ++ f, "firth.type.unknown-type-parameter", "T", ["`Pt T { ... }`"]⟩,
    ⟨option ++ "record Pt { a:Option }" ++ f, "firth.type.wrong-type-arity", "Option", ["takes 1 argument"]⟩,
    ⟨"record Pt { a:Seq Int Bool }" ++ f, "firth.type.wrong-type-arity", "Seq Int Bool", ["takes 1 argument"]⟩,
    -- The capital letter makes the second case the first one's argument.
    ⟨"variant Tr { leaf node:Tr None }" ++ f, "firth.type.wrong-type-arity", "Tr None", ["begin the name of a field or case with a small one"]⟩,
    ⟨option ++ "record Pt { a:Option World }" ++ f, "firth.type.non-data-type-argument", "World", ["not data"]⟩,
    ⟨option ++ "record Pt { a:Option [ -- ] }" ++ f, "firth.type.non-data-type-argument", "[ -- ]", ["not data"]⟩,
    ⟨"record Lp { next:Lp }" ++ f, "firth.type.uninhabited-type", "Lp", ["`Seq`"]⟩,
    ⟨"variant Lp { a:Lp b:Lp }" ++ f, "firth.type.uninhabited-type", "Lp", ["Add a case that holds none"]⟩,
    ⟨option ++ "variant Ne T { one:T more:Ne (Option T) }" ++ f, "firth.type.non-regular-recursive-type", "Ne (Option T)", ["without end"]⟩,
    -- Through another type.
    ⟨option ++ "variant Ne T { one:T more:Mo (Option T) } record Mo T { m:Ne T }" ++ f, "firth.type.non-regular-recursive-type", "Mo (Option T)", ["without end"]⟩,
    -- Names.
    ⟨item ++ "record Item { x:Int }" ++ f, "firth.name.duplicate-canonical", "Item", ["Rename"]⟩,
    ⟨item ++ "vocab Item { : id (forall ρ; ρ -- ρ n:Int) 1 ; }", "firth.name.duplicate-canonical", "id", ["`R.set-f`"]⟩,
    ⟨"vocab inv { record Item { x:Int } } use inv as Item;" ++ f, "firth.name.duplicate-alias", "use inv as Item;", ["another name"]⟩,
    ⟨item ++ "export Item.id;" ++ f, "firth.name.export-operation", "Item.id", ["`export Item;`"]⟩,
    ⟨item ++ ": f (forall ρ; ρ i:Item -- ρ n:Int) Item.size ;", "firth.name.unknown-field", "Item.size", ["`id` and `name`"]⟩,
    ⟨color ++ ": f (forall ρ; ρ -- ρ c:Color) Color.reed ;", "firth.name.unknown-case", "Color.reed", ["`red`, `green` and `blue`"]⟩,
    ⟨item ++ ": f (forall ρ; ρ i:Item -- ρ) Item ;", "firth.name.type-as-word", "Item", ["`Item.pack`"]⟩,
    ⟨item ++ ": f (forall ρ; ρ i:Item -- ρ n:Int) locals { i } { i.id } ;", "firth.name.field-of-local", "i.id", ["`i Item.id`"]⟩,
    ⟨item ++ ": f (forall ρ; ρ -- ρ i:Item) Item { id 1 } ;", "firth.syntax.record-literal", "Item {", ["`Item.pack`"]⟩,
    -- Types in stack effects.
    ⟨option ++ ": f (forall ρ; ρ o:Option -- ρ) drop ;", "firth.type.unknown-type", "Option", ["another number of arguments"]⟩,
    ⟨option ++ ": f (forall ρ; ρ o:Option World -- ρ) drop ;", "firth.type.unknown-type", "Option World", ["not data"]⟩,
    ⟨item ++ ": f (forall ρ; ρ o:Item^linear -- ρ) drop ;", "firth.type.composite-usage", "^linear", ["Leave it out"]⟩,
    ⟨item ++ ": f (forall ρ; ρ q:[ o:Item^linear -- ] -- ρ) drop ;", "firth.type.composite-usage", "^linear", ["Leave it out"]⟩,
    ⟨item ++ ": f (forall ρ; ρ o:Item{true} -- ρ) drop ;", "firth.syntax.refinement-in-type", "{true}", ["Leave it out"]⟩,
    ⟨option ++ ": f (forall ρ; ρ -- ρ) Option.none drop ;", "firth.type.undetermined-type-argument", "Option.none", ["whose stack effect declares its type"]⟩,
    ⟨item ++ ": f (forall ρ; ρ -- ρ i:Item) \"a\" 1 Item.pack ;", "firth.type.word-input-mismatch", "Item.pack", ["`Item.pack`"]⟩,
    -- Matches, as they are written.
    ⟨g "match { some [ ] none [ 0 ] }", "firth.syntax.match-without-type", "match", ["the variant's name"]⟩,
    ⟨g "locals { o } { match o { some [ ] none [ 0 ] } }", "firth.syntax.match-before-value", "match", ["after the value"]⟩,
    ⟨g "locals { o } { o match { some [ ] none [ 0 ] } }", "firth.type.match-not-type", "o", ["`Option`"]⟩,
    ⟨c "Colour match { red [ 1 ] green [ 2 ] blue [ 3 ] }", "firth.type.match-not-type", "Colour", ["`Color`"]⟩,
    ⟨g "Option match { some [ ] _ [ 0 ] }", "firth.syntax.wildcard-arm", "_", ["an arm for each case"]⟩,
    ⟨g "Option match { some [ ] else [ 0 ] }", "firth.type.match-unknown-case", "else", ["an arm for each"]⟩,
    ⟨g "Option match { some [ ], none [ 0 ] }", "firth.syntax.arm-separator", ",", ["Leave it out"]⟩,
    ⟨g "Option match { some(x) [ x ] none [ 0 ] }", "firth.syntax.arm-binding", "some(", ["`some [ locals { x } { ... } ]`"]⟩,
    ⟨g "Option match { some x [ x ] none [ 0 ] }", "firth.syntax.arm-binding", "some x", ["`some [ locals { x } { ... } ]`"]⟩,
    ⟨g "Option match { some => [ ] none [ 0 ] }", "firth.syntax.arm-body", "=", ["`some [ ... ]`"]⟩,
    ⟨g "Option match { Option.some [ ] none [ 0 ] }", "firth.syntax.qualified-case", "Option.some", ["`some [ ... ]`"]⟩,
    ⟨g "Option match { some [ ] none [ 0 ]", "firth.syntax.definition-ended-early", ";", ["a `match` opened with `{`"]⟩,
    ⟨item ++ ": f (forall ρ; ρ i:Item -- ρ n:Int) Item match { id [ ] } ;", "firth.type.match-not-type", "Item", ["`Item.unpack`"]⟩,
    -- Matches, by their arms.
    ⟨c "Color match { red [ 1 ] }", "firth.type.match-non-exhaustive", "Color match", ["no arm for `green` and `blue`"]⟩,
    ⟨c "Color match { red [ 1 ] geen [ 2 ] blue [ 3 ] }", "firth.type.match-unknown-case", "geen", ["`green`"]⟩,
    ⟨c "Color match { red [ 1 ] green [ 2 ] blue [ 3 ] red [ 4 ] }", "firth.type.match-duplicate-case", "red", ["second arm"]⟩,
    ⟨c "Color match { red [ 1 ] green [ true ] blue [ 3 ] }", "firth.type.match-arm-mismatch", "green [ true ]", ["`green` leaves", "`red` leaves"]⟩,
    ⟨c "Color match { red [ 1 ] green [ 2 ] blue [ 3 4 ] }", "firth.type.match-arm-mismatch", "blue [ 3 4 ]", ["`blue` ends with 2 values more", "`red` and `green`"]⟩,
    ⟨g "Option match { some [ 1 ] none [ 0 ] }", "firth.type.match-arm-mismatch", "none [ 0 ]", ["must `drop` it"]⟩,
    ⟨option ++ ": g (forall ρ; ρ o:Option Text -- ρ n:Int) Option match { some [ 1 prim + ] none [ 0 ] } ;",
      "firth.type.match-arm-input", "none [ 0 ]", ["the payload as if the value were `Option Int`, but it is `Option Text`"]⟩,
    ⟨option ++ ": g (forall ρ; ρ t:Text o:Option Int -- ρ n:Int) Option match { some [ prim + ] none [ prim text.len ] } ;",
      "firth.type.match-arm-input", "none [ prim text.len ]", ["`some`", "`Int` from below", "`Text`"]⟩,
    ⟨item ++ option ++ ": g (forall ρ; ρ i:Item -- ρ n:Int) Option match { some [ ] none [ 0 ] } ;",
      "firth.type.match-not-variant", "Option match", ["type `Item`, not `Option`"]⟩,
    ⟨option ++ ": g ( -- n:Int ) Option match { some [ ] none [ 0 ] } ;", "firth.type.match-not-variant", "Option match", ["the stack is empty"]⟩,
    ⟨c "Color match { }", "firth.type.match-non-exhaustive", "Color match", ["`red`, `green` and `blue`"]⟩,
    ⟨g "Option.match { some [ ] none [ 0 ] }", "firth.syntax.match-without-type", "Option.match", ["`Option match { ... }`"]⟩,
    ⟨"variant Sh { circle:Int rect:Int Int }" ++ f, "firth.syntax.malformed-payload", "Int", ["for more, declare a record"]⟩,
    ⟨option ++ ": g (forall ρ; ρ o:Option<Int> -- ρ) drop ;", "firth.syntax.expected-name", "<", ["`o:Option Int`"]⟩,
    -- A value that must be used once cannot be a local the arms share.
    ⟨option ++ ": g (forall ρ; ρ w:World^linear o:Option Int -- ρ w:World^linear n:Int) locals { w o } { o Option match { some [ w swap ] none [ w 2 ] } } ;",
      "firth.linearity.match-arm-capture", "some [ w swap ]", ["`w` from a local", "on the stack under the matched value"]⟩,
    ⟨option ++ ": g (forall ρ; ρ o:Option Int h:[ ρ n:Int -- ρ n:Int ]^linear -- ρ n:Int) locals { o h } { o Option match { some [ h call ] none [ 2 ] } } ;",
      "firth.linearity.match-arm-capture", "none [ 2 ]", ["`h` from a local"]⟩,
    -- An error inside an arm is reported there.
    ⟨g "Option match { some [ true prim + ] none [ 0 ] }", "firth.type.primitive-input-mismatch", "prim +", ["the payload of `some`"]⟩,
    ⟨g "Option match { some [ missing ] none [ 0 ] }", "firth.name.unresolved", "missing", ["`missing`"]⟩ ]

private def runRefusalTests : IO Unit := do
  for refusal in refusals do
    match built [("main.firth", refusal.source)] with
    | .ok _ => fail s!"accepted: {refusal.source}"
    | .error reports => match reports with
      | [report] =>
          expectEq (report.code, report.text) (refusal.code, refusal.text) s!"refusal of {refusal.source}"
          for part in refusal.says do
            if !contains (report.message ++ " " ++ report.hint) part then
              fail s!"the report on {refusal.source}\ndoes not say {part}: {report.message}\n{report.hint}"
          -- A name only the compiler writes must not reach an author.
          if contains (report.message ++ report.hint) "#" || contains (report.message ++ report.hint) "node." then
            fail s!"an internal name in the report on {refusal.source}: {report.message}\n{report.hint}"
      | _ => fail s!"{reports.length} reports on {refusal.source}: {repr reports}"
  -- Every fault of the declarations is reported at once, in source order, and no word is
  -- checked against a declaration that is none.
  match built [("main.firth", "record Aa { x:Foo x:Int } variant Bb { one } : f (forall ρ; ρ a:Aa -- ρ) 1 ;")] with
  | .error reports =>
      expectEq (reports.map (·.code))
        ["firth.type.unknown-type", "firth.type.duplicate-field", "firth.type.too-few-cases"] "every declaration's faults"
  | .ok _ => fail "bad declarations were accepted"

/-! ## What is accepted -/

/-- The match of `Color` in the kernel: the last case is tested first and the
first is what is left. -/
private def colorMatch (red green blue : String) : String :=
  s!"dup prim:node.case[Color] 2 prim:= [ drop {blue} ] [ dup prim:node.case[Color] 1 prim:= [ drop {green} ] [ drop {red} ] if ] if"

private def runLoweringTests : IO Unit := do
  let one (text : String) (expected : String) : IO Unit := do
    let found ← programsOf text
    expectEq (found.map (·.2)) [expected] text
  let itemWord (effect body : String) := item ++ s!": f (forall ρ; ρ {effect}) {body} ;"
  one (itemWord "id:Int name:Text -- ρ i:Item" "Item.pack") "prim:node.make[Item,0]"
  one (itemWord "i:Item -- ρ n:Int" "Item.id") "prim:node.get[Item,0,0]"
  one (itemWord "i:Item -- ρ n:Text" "Item.name") "prim:node.get[Item,0,1]"
  one (itemWord "i:Item n:Text -- ρ i:Item" "Item.set-name") "prim:node.put[Item,0,1]"
  one (itemWord "i:Item -- ρ id:Int name:Text" "Item.unpack")
    "dup prim:node.get[Item,0,0] swap prim:node.get[Item,0,1]"
  one "record Tri { a:Int b:Text c:Bool } : f (forall ρ; ρ t:Tri -- ρ a:Int b:Text c:Bool) Tri.unpack ;"
    "dup prim:node.get[Tri,0,0] swap dup prim:node.get[Tri,0,1] swap prim:node.get[Tri,0,2]"
  one "record One { a:Int } : f (forall ρ; ρ t:One -- ρ a:Int) One.unpack ;" "prim:node.get[One,0,0]"
  -- The order of the arms is the author's; the order of the tests is the
  -- declaration's.
  for arms in ["red [ 10 ] green [ 20 ] blue [ 30 ]", "blue [ 30 ] red [ 10 ] green [ 20 ]"] do
    one (color ++ s!": f (forall ρ; ρ c:Color -- ρ n:Int) Color match \{ {arms} } ;") (colorMatch "10" "20" "30")
  one (option ++ ": f (forall ρ; ρ o:Option Int -- ρ n:Int) Option match { none [ 0 ] some [ 1 prim + ] } ;")
    "dup prim:node.case[Option(Int)] 1 prim:= [ drop 0 ] [ prim:node.get[Option(Int),0,0] 1 prim:+ ] if"
  one (option ++ ": f (forall ρ; ρ -- ρ o:Option (Option Text)) \"a\" Option.some Option.some ;")
    "text:1 prim:node.make[Option(Text),0] prim:node.make[Option(@Option(Text)),0]"
  one (option ++ ": f (forall ρ; ρ -- ρ o:Option (Seq Int)) Option.none ;") "prim:node.make[Option(Seq(Int)),1]"
  -- A match in a quotation and in an arm, and one below which the world lies.
  one (option ++ ": f (forall ρ; ρ o:Option (Option Int) -- ρ n:Int) [ Option match { some [ Option match { some [ ] none [ 1 ] } ] none [ 2 ] } ] call ;")
    ("[ dup prim:node.case[Option(@Option(Int))] 1 prim:= [ drop 2 ] [ prim:node.get[Option(@Option(Int)),0,0] " ++
      "dup prim:node.case[Option(Int)] 1 prim:= [ drop 1 ] [ prim:node.get[Option(Int),0,0] ] if ] if ] call")
  one (option ++ ": f (forall ρ; ρ w:World^linear o:Option Int -- ρ w:World^linear) Option match { some [ drop ] none [ ] } ;")
    "dup prim:node.case[Option(Int)] 1 prim:= [ drop ] [ prim:node.get[Option(Int),0,0] drop ] if"
  -- An arm sees the locals around the match. What erasure makes of them is
  -- its own matter, so the words need only be accepted.
  for text in
      [ option ++ ": f (forall ρ; ρ o:Option Int k:Int -- ρ n:Int) locals { o k } { o Option match { some [ k prim + ] none [ k ] } } ;",
        option ++ ": f (forall ρ; ρ o:Option Int k:Int -- ρ n:Int) locals { o k } { o Option match { some [ locals { v } { v k prim * v prim + } ] none [ k ] } } ;",
        -- Names other languages would reserve.
        ": match (forall ρ; ρ s:Seq Int -- ρ n:Int) prim seq-int.len ; : record (forall ρ; ρ -- ρ n:Int) { 1 } match ; : variant (forall ρ; ρ -- ρ n:Int) record ;",
        "variant Re { match:Int skip } : f (forall ρ; ρ -- ρ r:Re) 1 Re.match ;",
        "record Tx { a:Int } : f (forall ρ; ρ t:Tx -- ρ n:Int) Tx.a ;",
        -- A permutation of the parameters reaches two instances, not many.
        "variant Sw A B { stop turn:Sw B A } : f (forall ρ; ρ s:Sw Int Bool -- ρ) drop ;",
        "vocab inv { record Item { qty:Int } } use inv as i; : f (forall ρ; ρ x:inv.Item -- ρ q:Int) i.Item.qty ;" ] do
    let _ ← programsOf text
  -- A file with only types is a library.
  expectEq (← programsOf item) [] "a file of types"

/-- The instances of the types a program uses, in its files. -/
private def instancesOf (files : List (String × String)) : IO (List (String × List TypeInstance)) :=
  match built files with
  | .ok programs => pure (programs.map fun (source, program) => (source.path, program.instances))
  | .error reports => fail s!"refused: {repr reports}"

private def runInstanceTests : IO Unit := do
  let one (text : String) (expected : List TypeInstance) : IO Unit := do
    expectEq (← instancesOf [("main.firth", text)]) [("main.firth", expected)] text
  let optionOf (name held : String) : TypeInstance := ⟨s!"Option({name})", [("some", [("value", held)]), ("none", [])]⟩
  -- The declaration in `dec.declared-data`, with what it holds.
  one ("variant Tree T { leaf:T node:Seq (Tree T) } : f (forall ρ; ρ t:Tree Int -- ρ) drop ;")
    [⟨"Tree(Int)", [("leaf", [("value", "Int")]), ("node", [("value", "Seq(@Tree(Int))")])]⟩]
  -- A generic word's types are those of its instances, and no more.
  one (option ++ ": wrap (forall ρ T; ρ x:T -- ρ o:Option T) Option.some ; : f (forall ρ; ρ -- ρ) 1 wrap drop \"a\" wrap wrap drop ;")
    [optionOf "Int" "Int", optionOf "Text" "Text", optionOf "@Option(Text)" "@Option(Text)"]
  one (option ++ ": wrap (forall ρ T; ρ x:T -- ρ o:Option T) Option.some ;") []
  one "variant Sw A B { stop:A turn:Sw B A } : f (forall ρ; ρ s:Sw Int Bool -- ρ) drop ;"
    [⟨"Sw(Int,Bool)", [("stop", [("value", "Int")]), ("turn", [("value", "@Sw(Bool,Int)")])]⟩,
     ⟨"Sw(Bool,Int)", [("stop", [("value", "Bool")]), ("turn", [("value", "@Sw(Int,Bool)")])]⟩]
  -- 32 deep is allowed and 33 is not, as the kernel has it.
  let deep (depth : Nat) : String :=
    let type := (List.range (depth - 1)).foldl (fun type _ => s!"Option ({type})") "Option Int"
    option ++ s!": f (forall ρ; ρ o:{type} -- ρ) drop ;"
  match built [("main.firth", deep 32)], built [("main.firth", deep 33)] with
  | .ok _, .error [report] => expectEq report.code "firth.type.type-nesting" "a type nested too deep"
  | .error reports, _ => fail s!"32 deep was refused: {repr (reports.map (·.code))}"
  | _, _ => fail "33 deep was accepted"

/-! ## Several files -/

private def runImportTests : IO Unit := do
  let a := ("a.firth", "export Item one;\nrecord Item { qty:Int }\n: one (forall ρ; ρ -- ρ i:Item) 1 Item.pack ;\n")
  let b := ("b.firth", "import \"a.firth\";\nexport Batch Item batch;\nrecord Batch { items:Seq Item last:Item }\n: batch (forall ρ; ρ xs:Seq Item -- ρ b:Batch) one Batch.pack ;\n")
  let c := ("main.firth", "import \"b.firth\";\n: f (forall ρ; ρ b:Batch -- ρ n:Int) Batch.last Item.qty ;\n")
  -- `Item` is one type under one key, declared where it is, whoever
  -- exports it again.
  match built [c, a, b] with
  | .error reports => fail s!"three files were refused: {repr reports}"
  | .ok programs =>
      expectEq ((programs.map fun (source, program) => (source.path, program.instances)))
        [("a.firth", [⟨"Item", [("pack", [("qty", "Int")])]⟩]),
         ("b.firth", [⟨"Batch", [("pack", [("items", "Seq(@Item)"), ("last", "@Item")])]⟩]),
         ("main.firth", [])] "instances of three files"
      expectEq (((programs.map (·.2)).flatMap (·.words)).filterMap fun word =>
          if word.name == "f" then some (programText (toProgram word.program)) else none)
        ["prim:node.get[Batch,0,1] prim:node.get[Item,0,0]"] "a type two files away"
  let refused (files : List (String × String)) (expected : String × String × String) (says : String) : IO Unit := do
    match built files with
    | .error [report] =>
        expectEq (report.file, report.code, report.text) expected s!"refusal of {repr files}"
        if !contains (report.message ++ report.hint) says then fail s!"does not say {says}: {report.message} {report.hint}"
    | .error reports => fail s!"several reports: {repr reports}"
    | .ok _ => fail s!"accepted: {repr files}"
  -- `b` without the second export: `c` can hold an `Item` but not name it.
  let closed := ("b.firth", b.2.replace "Batch Item batch" "Batch batch")
  match built [("main.firth", "import \"b.firth\";\n: f (forall ρ; ρ b:Batch -- ρ b:Batch) Batch.unpack Batch.pack ;\n"), a, closed] with
  | .ok _ => pure ()
  | .error reports => fail s!"a type that is only held was refused: {repr reports}"
  refused [c, a, closed] ("main.firth", "firth.name.not-exported", "Item.qty") "`export Item;`"
  refused [("main.firth", "import \"b.firth\";\n: f (forall ρ; ρ i:Item -- ρ) drop ;\n"), a, closed]
    ("main.firth", "firth.name.not-exported", "Item") "`export Item;`"
  refused [("main.firth", "import \"b.firth\";\nrecord My { i:Item }\n"), a, closed]
    ("main.firth", "firth.name.not-exported", "Item") "`export Item;`"
  refused [("main.firth", "import \"a.firth\";\nrecord Item { x:Int }\n"), a]
    ("main.firth", "firth.name.duplicate-canonical", "Item") "`a.firth`"
  -- A type two imports declare is one clash, not one for each operation.
  refused [("main.firth", "import \"a.firth\";\nimport \"d.firth\";\n: f (forall ρ; ρ -- ρ) ;\n"), a, ("d.firth", "record Item { x:Int }\n")]
    ("main.firth", "firth.name.duplicate-canonical", "import \"d.firth\"") "`a.firth` and `d.firth`"
  -- A match on an imported generic variant, at a type of this file.
  let library := ("lib.firth", "export Option;\n" ++ option)
  expectEq (← instancesOf [("main.firth", "import \"lib.firth\";\nrecord Mine { x:Int }\n: f (forall ρ; ρ o:Option Mine -- ρ n:Int) Option match { some [ Mine.x ] none [ 0 ] } ;\n"), library])
    [("lib.firth", [⟨"Option(@Mine)", [("some", [("value", "@Mine")]), ("none", [])]⟩]),
     ("main.firth", [⟨"Mine", [("pack", [("x", "Int")])]⟩])] "a library type at a type of its importer"

/-! ## The last check -/

/-- `program` with every primitive's key given to `rename`. -/
private partial def renamed (rename : String → String) (program : KernelProgram) : KernelProgram :=
  program.map fun item => match item.atom with
    | .prim name => { item with atom := .prim (rename name) }
    | .quotation _ => locatedQuotation item.span (renamed rename item.children)
    | _ => item

/-- `program` with the two quotations given to each `if` changed over. -/
private partial def swappedArms : KernelProgram → KernelProgram
  | first :: second :: last :: rest =>
      if last.atom == .ifThenElse then second :: first :: last :: swappedArms rest
      else first :: swappedArms (second :: last :: rest)
  | program => program

/-- The check `monomorphise` makes of a lowered word, on planted lowerings: a
field index, arms and a type argument that are wrong. -/
private def runRecheckTests : IO Unit := do
  let accepts (text : String) (change : KernelProgram → KernelProgram) : IO Bool := do
    match built [("main.firth", text)] with
    | .ok [(_, program)] =>
        let some word := program.words.head? | fail "no word"
        let keys := keySchemes program.instances
        let env : Env := { Elaborate.gammaTyping with
          primitive := fun name => (keys.get? name).orElse fun _ => Elaborate.gammaTyping.primitive name }
        pure (check env word.scheme (change word.program) word.boundary).isOk
    | _ => fail s!"refused: {text}"
  let field := item ++ ": f (forall ρ; ρ i:Item -- ρ n:Int) Item.id ;"
  let matched := option ++ ": f (forall ρ; ρ o:Option Int p:Option Text -- ρ o:Option Int n:Int) Option match { some [ prim text.len ] none [ 0 ] } ;"
  let depths := "variant Pick { one:Int two:Text } : f (forall ρ; ρ p:Pick -- ρ n:Int) Pick match { one [ ] two [ prim text.len ] } ;"
  for text in [field, matched, depths] do
    expectEq (← accepts text id) true s!"the lowering of {text}"
  expectEq (← accepts field (renamed (·.replace "node.get[Item,0,0]" "node.get[Item,0,1]"))) false "a wrong field index"
  expectEq (← accepts matched (renamed (·.replace "Option(Text)" "Option(Int)"))) false "a wrong type argument"
  expectEq (← accepts matched (renamed (·.replace "Option(Text)" "Option"))) false "a dropped type argument"
  expectEq (← accepts depths (renamed (·.replace "node.get[Pick,1,0]" "node.get[Pick,0,0]"))) false "a payload of another case"
  -- Arms changed over have the same types, so no check of types sees it:
  -- the kernel programs above, written by hand, do.
  let colors := color ++ ": f (forall ρ; ρ c:Color -- ρ n:Int) Color match { red [ 10 ] green [ 20 ] blue [ 30 ] } ;"
  expectEq (← accepts colors swappedArms) true "swapped arms have the same types"
  match built [("main.firth", colors)] with
  | .ok [(_, { words := [word], .. })] =>
      expectEq (programText (toProgram (swappedArms word.program)) == colorMatch "10" "20" "30") false "swapped arms are seen"
  | _ => fail "the colours were refused"

def main : IO Unit := do
  runRefusalTests
  runLoweringTests
  runInstanceTests
  runImportTests
  runRecheckTests
  IO.println "record, variant and match tests passed"
