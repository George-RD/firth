import elaborator.Firth.Monomorphise
import agent.Firth.Agent.ElaborateAdapter
import compiler.Firth.Target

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

/-- Runs `check` on each of `cases` and then reports every one that failed. -/
private def forEach (cases : List β) (check : β → IO Unit) : IO Unit := do
  let mut failed : List String := []
  for one in cases do
    try check one catch error => failed := failed ++ [toString error]
  unless failed.isEmpty do fail ("\n\n".intercalate failed)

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
    | .prim key => s!"prim:{key.surfaceName}"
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

private def somes (count : Nat) : String := " ".intercalate (List.replicate count "Option.some")
/-- `Option` around `type`, `depth` times. -/
private def optionsOf (depth : Nat) (type : String) : String :=
  (List.range (depth - 1)).foldl (fun type _ => s!"Option ({type})") s!"Option {type}"
private def pairs : String := "record Pair A B { first:A second:B }\n"
private def packs (count : Nat) : String := " ".intercalate (List.replicate count "dup Pair.pack")
private def holds : String := "record Ho T { v:T }\n"
private def two : String := ": two (forall ρ T; ρ v:T -- ρ a:T b:T) Ho.pack dup Ho.v swap Ho.v ;\n"
private def atWorld (word leaves : String) : String := s!": f (forall ρ; ρ w:World^linear -- ρ {leaves}) {word} ;"

private def refusals : List Refusal :=
  let f := " : f (forall ρ; ρ -- ρ) ;"
  let g (body : String) := option ++ s!": g (forall ρ; ρ o:Option Int -- ρ n:Int) {body} ;"
  let c (body : String) := color ++ s!": g (forall ρ; ρ c:Color -- ρ n:Int) {body} ;"
  [ -- A generic word is no operation of a type.
    ⟨": ignore (forall ρ T; ρ f:[ x:T -- ] -- ρ) drop; : main (forall ρ; ρ -- ρ) [ drop ] ignore;", "firth.type.undetermined-type-argument", "ignore",
      ["`ignore` in `main` is generic", "pass `[ ignore ]`"]⟩,
    -- As other languages write a case, its payload or a type's arguments.
    ⟨"variant Option T { Some(T), None }" ++ f, "firth.syntax.malformed-payload", "Some(", ["`Some:T`"]⟩,
    ⟨"variant Shape { Circle { r:Int } Empty }" ++ f, "firth.syntax.malformed-payload", "Circle {", ["`Circle:Int`"]⟩,
    ⟨"variant Shape { Box(Seq Int) Empty }" ++ f, "firth.syntax.malformed-payload", "Box(", ["`Box:Seq Int`"]⟩,
    ⟨option ++ ": f (forall ρ; ρ o:Option[Int] -- ρ n:Int) drop 1 ;", "firth.syntax.expected-name", "[", ["`[` does not start the arguments", "`o:Option Int`"]⟩,
    ⟨option ++ "record Pt { x:Option[Int] }" ++ f, "firth.syntax.expected-name", "[", ["`[` does not start the arguments", "`o:Option Int`"]⟩,
    ⟨option ++ "record Pt { x:Seq[Option[Int]] }" ++ f, "firth.syntax.expected-name", "[", ["`[` does not start the arguments"]⟩,
    ⟨g "Option match { some { x } => [ x ] none [ 0 ] }", "firth.syntax.arm-body", "=", ["`=` does not start the body of the arm `some`"]⟩,
    ⟨g "Option match { some { x } { x 1 prim + } none [ 0 ] }", "firth.syntax.arm-body", "{", ["`{` does not start"]⟩,
    ⟨g "Option match { some { drop } none [ 0 ] }", "firth.syntax.arm-body", "{", ["`some [ ... ]`"]⟩,
    ⟨g "Option match { some { _ } [ 1 ] none [ 0 ] }", "firth.syntax.arm-binder-names", "{ _ }", ["`_`", "does not use is dropped"]⟩,
    ⟨g "Option match { some { drop } [ 1 ] none [ 0 ] }", "firth.syntax.arm-binder-names", "{ drop }", ["`drop`", "no word of the language"]⟩,
    ⟨g "Option match { some { true } [ 1 ] none [ 0 ] }", "firth.syntax.arm-binder-names", "{ true }", ["`true`"]⟩,
    ⟨g "Option match { some { 5 } [ 1 ] none [ 0 ] }", "firth.syntax.arm-binder-names", "{ 5 }", ["`5`"]⟩,
    ⟨c "Color match { red [ 1 ]; green [ 2 ]; blue [ 3 ] }", "firth.syntax.arm-separator", ";", ["Leave it out"]⟩,
    ⟨g "Option match { some { x } [ x ]; none [ 0 ] }", "firth.syntax.arm-separator", ";", ["Leave it out"]⟩,
    ⟨"record Pt { x:Int\nexport Pt;" ++ f, "firth.syntax.type-not-closed", "Pt {", ["`}`"]⟩,
    ⟨"record Pt { x:Int\nvocab g { : h (forall ρ; ρ -- ρ) ; }" ++ f, "firth.syntax.type-not-closed", "Pt {", ["`}`"]⟩,
    ⟨"variant Vt { a b\nuse g as h;" ++ f, "firth.syntax.type-not-closed", "Vt {", ["`}`"]⟩,
    ⟨"variant Tok { import token }" ++ f, "firth.type.reserved-field-name", "import", ["`import`"]⟩,
    ⟨"variant Res T E { ok:T bad:E } record Pt { r:Res Void Text }" ++ f, "firth.type.unknown-type", "Void", ["Its name here is `Unit`"]⟩,
    ⟨"record Pt { u:Unit Int }" ++ f, "firth.syntax.type-without-field", "Int", ["a field starts with its name"]⟩,
    ⟨"variant Vt { unit none }" ++ f, "firth.type.reserved-field-name", "unit", ["it is a word of the language", "`unit-case`"]⟩,
    ⟨"record Pt { b:Int^many }" ++ f, "firth.type.composite-usage", "^many", ["`b`", "Leave it out"]⟩,
    ⟨"record Pt { b:Seq Int^many }" ++ f, "firth.type.composite-usage", "^many", ["`b`", "Leave it out"]⟩,
    -- An operation without its type.
    ⟨color ++ ": f (forall ρ; ρ c:Color -- ρ b:Bool) is-red ;", "firth.name.unresolved", "is-red", ["`Color.is-red`"]⟩,
    ⟨item ++ ": f (forall ρ; ρ i:Item -- ρ i:Item) 3 set-id ;", "firth.name.unresolved", "set-id", ["`Item.set-id`"]⟩,
    ⟨item ++ ": f (forall ρ; ρ -- ρ i:Item) 1 \"a\" pack ;", "firth.name.unresolved", "pack", ["`Item.pack`"]⟩,
    ⟨item ++ ": f (forall ρ; ρ -- ρ i:Item) 1 \"a\" item.pack ;", "firth.name.unresolved", "item.pack", ["`Item.pack`"]⟩,
    -- Declarations.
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
    ⟨"record Pt { set-a:Int }" ++ f, "firth.type.reserved-field-name", "set-a", ["`set-f`", "`a-field`"]⟩,
    ⟨"variant Vt { seq b }" ++ f, "firth.type.reserved-field-name", "seq", ["Rename the case"]⟩,
    ⟨"variant Vt { true b }" ++ f, "firth.type.reserved-field-name", "true", ["`yes`", "`bool:Bool`"]⟩,
    ⟨"record Pt { false:Int }" ++ f, "firth.type.reserved-field-name", "false", ["`no`"]⟩,
    -- Two members that would share an operation, in either order.
    ⟨"variant Vt { c is-c:Int }" ++ f, "firth.type.operation-clash", "is-c", ["`c` and `is-c`", "`Vt.is-c`"]⟩,
    ⟨"variant Vt { is-c c b }" ++ f, "firth.type.operation-clash", "is-c", ["`c` and `is-c`", "`Vt.is-c`"]⟩,
    ⟨"record Pt { a:Int set-a:Int }" ++ f, "firth.type.operation-clash", "set-a", ["`a` and `set-a`", "`Pt.set-a`"]⟩,
    ⟨"variant Vt { dup b }" ++ f, "firth.type.reserved-field-name", "dup", ["word of the language"]⟩,
    ⟨"record Pt { a:Int^linear }" ++ f, "firth.type.linear-field", "Int^linear", ["Leave out the `^linear`"]⟩,
    ⟨"variant Vt { a:Int^linear b }" ++ f, "firth.type.linear-field", "Int^linear", ["`a`"]⟩,
    ⟨item ++ "record Bx { i:Item^many }" ++ f, "firth.type.composite-usage", "^many", ["`Item`", "Leave it out"]⟩,
    ⟨item ++ "record Bx { i:Seq Item^many }" ++ f, "firth.type.composite-usage", "^many", ["`Seq Item`"]⟩,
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
    ⟨"record Pt { a:Int update-a:Int }" ++ f, "firth.type.operation-clash", "update-a", ["`a` and `update-a`", "`Pt.update-a`", "changes `a`"]⟩,
    ⟨"record Pt { update-a:Int a:Int }" ++ f, "firth.type.operation-clash", "update-a", ["`a` and `update-a`"]⟩,
    ⟨item ++ "vocab Item { : update-id (forall ρ; ρ -- ρ n:Int) 1 ; }", "firth.name.duplicate-canonical", "id", ["`R.update-f`"]⟩,
    -- The quotation of `R.update-f` takes the field and leaves one of its type.
    ⟨item ++ ": f (forall ρ; ρ i:Item -- ρ i:Item) [ 1 prim + ] Item.update-name ;", "firth.type.callback-mismatch", "Item.update-name", ["takes Text and leaves Text"]⟩,
    -- One that uses a linear local is refused there, and not at the `if` round it.
    ⟨item ++ ": f (forall ρ; ρ i:Item c:Bool h:[ n:Int -- m:Int ]^linear -- ρ i:Item) locals { i c h } { i c [ [ h call ] Item.update-id ] [ [ 0 h call prim + ] Item.update-id ] if } ;",
      "firth.linearity.callback-captures-linear", "Item.update-id", ["any number of times"]⟩,
    ⟨item ++ "vocab Item { : id (forall ρ; ρ -- ρ n:Int) 1 ; }", "firth.name.duplicate-canonical", "id", ["`R.set-f`"]⟩,
    -- At the member of that name, and not at one that a record would give it.
    ⟨"vocab Vee { : update-a ( -- n:Int ) 1; } variant Vee { a update-a }", "firth.name.duplicate-canonical", "update-a", ["`V.is-c`"]⟩,
    ⟨"vocab Vee { : is-a ( -- n:Int ) 1; } record Vee { a:Int is-a:Int }", "firth.name.duplicate-canonical", "is-a", ["`R.set-f`"]⟩,
    ⟨option ++ "vocab Option { : is-none (forall ρ; ρ -- ρ n:Int) 1 ; }", "firth.name.duplicate-canonical", "none", ["`V.is-c`"]⟩,
    ⟨"vocab inv { record Item { x:Int } } use inv as Item;" ++ f, "firth.name.duplicate-alias", "use inv as Item;", ["another name"]⟩,
    ⟨item ++ "export Item.id;" ++ f, "firth.name.export-operation", "Item.id", ["`export Item;`"]⟩,
    ⟨item ++ ": f (forall ρ; ρ i:Item -- ρ n:Int) Item.size ;", "firth.name.unknown-field", "Item.size", ["`id` and `name`"]⟩,
    ⟨color ++ ": f (forall ρ; ρ -- ρ c:Color) Color.reed ;", "firth.name.unknown-case", "Color.reed", ["`red`, `green` and `blue`", "`Color.is-c`"]⟩,
    ⟨color ++ ": f (forall ρ; ρ c:Color -- ρ b:Bool) Color.is-reed ;", "firth.name.unknown-case", "Color.is-reed", ["`red`, `green` and `blue`"]⟩,
    ⟨item ++ option ++ ": f (forall ρ; ρ i:Item -- ρ b:Bool) Option.is-some ;", "firth.type.word-input-mismatch", "Option.is-some", ["`Option.is-some`"]⟩,
    ⟨item ++ ": f (forall ρ; ρ i:Item -- ρ) Item ;", "firth.name.type-as-word", "Item", ["`Item.pack`"]⟩,
    ⟨item ++ ": f (forall ρ; ρ i:Item -- ρ n:Int) locals { i } { i.id } ;", "firth.name.field-of-local", "i.id", ["`i Item.id`"]⟩,
    ⟨item ++ ": f (forall ρ; ρ -- ρ i:Item) Item { id 1 } ;", "firth.syntax.record-literal", "Item {", ["`Item.pack`"]⟩,
    ⟨"vocab inv { " ++ item ++ "} : f (forall ρ; ρ -- ρ i:inv.Item) inv.Item { id 1 } ;", "firth.syntax.record-literal", "inv.Item {", ["`inv.Item.pack`"]⟩,
    -- A name of two types, or of a type and a word, says which.
    ⟨"record Item { a:Int } vocab inv { record Item { qty:Int } : f (forall ρ; ρ n:Item -- ρ n:Int) Item.qty ; }",
      "firth.name.ambiguous-use", "Item", ["`Item` can mean `inv.Item` and `Item` here" , "Write the full name", "rename one"]⟩,
    ⟨"record Item { a:Int } vocab inv { record Item { qty:Int } record Bx { i:Item } }",
      "firth.name.ambiguous-use", "Item", ["`inv.Item`"]⟩,
    ⟨"vocab a { record Item { x:Int } } vocab b { record Item { x:Int } } use a; use b; : f (forall ρ; ρ i:Item -- ρ) drop ;",
      "firth.name.ambiguous-use", "Item", ["Write the full name of the one you mean: `a.Item` or `b.Item`."]⟩,
    ⟨"vocab a { : w (forall ρ; ρ -- ρ) ; } vocab b { : w (forall ρ; ρ -- ρ) ; } use a; use b; : f (forall ρ; ρ -- ρ) w ;",
      "firth.name.ambiguous-use", "w", ["`a.w` or `b.w`"]⟩,
    ⟨"vocab Shape { : red (forall ρ; ρ -- ρ s:inv.Shape) inv.Shape.green ; } vocab inv { variant Shape { red green } : f (forall ρ; ρ -- ρ s:Shape) Shape.red ; }",
      "firth.name.ambiguous-use", "Shape.red", ["`Shape.red` and `inv.Shape.red`"]⟩,
    ⟨item ++ "use Item as It;" ++ f, "firth.name.type-as-word", "use Item as It;", ["`use` takes a vocabulary", "`Item.pack`"]⟩,
    -- Types in stack effects.
    ⟨option ++ ": f (forall ρ; ρ o:Option -- ρ) drop ;", "firth.type.unknown-type", "Option", ["`Option` takes 1 argument"]⟩,
    ⟨option ++ ": f (forall ρ; ρ o:Option World -- ρ) drop ;", "firth.type.unknown-type", "Option World", ["not data"]⟩,
    ⟨"record Pair A B { a:A b:B } : f (forall ρ; ρ p:Pair Int -- ρ) drop ;", "firth.type.unknown-type", "Pair Int", ["`Pair` takes 2 arguments"]⟩,
    ⟨option ++ ": f (forall ρ; ρ o:Seq Option Int -- ρ) drop ;", "firth.type.unknown-type", "Seq Option Int", ["`Seq (Option Int)`"]⟩,
    ⟨": f (forall ρ; ρ o:Seq World -- ρ) drop ;", "firth.type.unknown-type", "Seq World", ["a sequence holds data"]⟩,
    -- Types next to each other in a report.
    ⟨"record Pair A B { a:A b:B } : f (forall ρ; ρ p:Pair Int Text -- ρ p:Pair Int Text) dup ;", "firth.type.declared-effect-mismatch", "(forall ρ; ρ p:Pair Int Text -- ρ p:Pair Int Text)",
      ["leaves ρ Pair Int Text but its body leaves ρ (Pair Int Text) (Pair Int Text)."]⟩,
    ⟨"variant Result T E { ok:T err:E } : f (forall ρ; ρ n:Int -- ρ r:Result Int Text) Result.err ;", "firth.type.declared-effect-mismatch", "(forall ρ; ρ n:Int -- ρ r:Result Int Text)",
      ["its body leaves ρ Result _ Int.", "A `_` is a type that nothing in the program decides."]⟩,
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
    ⟨g "Option match { some [ ] _ [ 0 ] }", "firth.syntax.wildcard-arm", "_", ["an arm for each case", "`Option.is-some`"]⟩,
    ⟨g "Option match { some [ ] else [ 0 ] }", "firth.type.match-unknown-case", "else", ["an arm for each", "`Option.is-some`"]⟩,
    ⟨g "Option match { some [ ], none [ 0 ] }", "firth.syntax.arm-separator", ",", ["Leave it out"]⟩,
    ⟨g "Option match { some(x) [ x ] none [ 0 ] }", "firth.syntax.arm-binding", "some(", ["`some { x } [ ... ]`"]⟩,
    ⟨g "Option match { some v [ v ] none [ 0 ] }", "firth.syntax.arm-binding", "some v", ["`some { v } [ ... ]`"]⟩,
    ⟨g "Option match { some { } [ ] none [ 0 ] }", "firth.syntax.empty-arm-binder", "{ }", ["are empty", "leave them out"]⟩,
    ⟨g "Option match { some { } none { 0 } }", "firth.syntax.empty-arm-binder", "{ }", ["`some [ ... ]`"]⟩,
    ⟨g "Option match { some { x y } [ x ] none [ 0 ] }", "firth.syntax.arm-binder-names", "{ x y }", ["one value at most", "unpack it in the body"]⟩,
    ⟨g "Option match { some { x:Int } [ x ] none [ 0 ] }", "firth.syntax.arm-binder-names", "{ x:Int }", ["no type"]⟩,
    ⟨g "Option match { some [ ] none { x } [ 0 ] }", "firth.type.match-no-payload", "{ x }", ["`none` holds no value", "`none [ ... ]`"]⟩,
    -- A body in braces.
    ⟨g "Option match { some { 1 prim + } none { 0 } }", "firth.syntax.arm-body", "{", ["`some [ ... ]`"]⟩,
    ⟨g "Option match { some { x } none [ 0 ] }", "firth.syntax.arm-body", "{", ["`some { x } [ ... ]`"]⟩,
    ⟨g "Option match { some { x } [ missing ] none [ 0 ] }", "firth.name.unresolved", "missing", ["`missing`"]⟩,
    ⟨g "Option match { some { x } [ x true prim + ] none [ 0 ] }", "firth.type.primitive-input-mismatch", "prim +", ["Int"]⟩,
    ⟨g "Option match { some { x } [ x x ] none [ 0 ] }", "firth.type.match-arm-mismatch", "none [ 0 ]", ["`some` with 2 values more"]⟩,
    -- The name is known in its own arm only.
    ⟨g "Option match { some { x } [ x ] none [ x ] }", "firth.name.unresolved", "x", ["`x`"]⟩,
    ⟨g "Option match { some => [ ] none [ 0 ] }", "firth.syntax.arm-body", "=", ["`some [ ... ]`"]⟩,
    ⟨g "Option match { Option.some [ ] none [ 0 ] }", "firth.syntax.qualified-case", "Option.some", ["`some [ ... ]`"]⟩,
    ⟨g "Option match { some [ ] none [ 0 ]", "firth.syntax.definition-ended-early", ";", ["the `{` of a `match` at", "one `}` is missing"]⟩,
    ⟨item ++ ": f (forall ρ; ρ i:Item -- ρ n:Int) Item match { id [ ] } ;", "firth.type.match-not-type", "Item", ["`Item.unpack`"]⟩,
    -- Matches, by their arms.
    ⟨c "Color match { red [ 1 ] }", "firth.type.match-non-exhaustive", "Color match", ["no arm for `green` and `blue`", "`Color.is-red`"]⟩,
    ⟨c "Color match { red [ 1 ] geen [ 2 ] blue [ 3 ] }", "firth.type.match-unknown-case", "geen", ["`green`"]⟩,
    ⟨c "Color match { red [ 1 ] green [ 2 ] blue [ 3 ] red [ 4 ] }", "firth.type.match-duplicate-case", "red", ["second arm"]⟩,
    ⟨c "Color match { red [ 1 ] green [ true ] blue [ 3 ] }", "firth.type.match-arm-mismatch", "green [ true ]", ["the arm `green` leaves `ρ Bool`, and the arms `red` and `blue` leave `ρ Int`"]⟩,
    ⟨c "Color match { red [ 1 ] green [ 2 ] blue [ 3 4 ] }", "firth.type.match-arm-mismatch", "blue [ 3 4 ]", ["the arm `blue` ends with 2 values more than it started with, and the arms `red` and `green` with 1 value more than it started with"]⟩,
    ⟨g "Option match { some [ 1 ] none [ 0 ] }", "firth.type.match-arm-mismatch", "none [ 0 ]", ["must `drop` it"]⟩,
    ⟨option ++ ": g (forall ρ; ρ o:Option Text -- ρ n:Int) Option match { some [ 1 prim + ] none [ 0 ] } ;",
      "firth.type.primitive-input-mismatch", "prim +", ["the payload of `some`"]⟩,
    ⟨option ++ ": g (forall ρ; ρ t:Text o:Option Int -- ρ n:Int) Option match { some [ prim + ] none [ prim text.len ] } ;",
      "firth.type.primitive-input-mismatch", "prim +", ["`t`", "the payload of `some`"]⟩,
    -- The arm that is wrong is the one reported, wherever it is.
    ⟨color ++ ": g (forall ρ; ρ t:Text c:Color -- ρ n:Int) Color match { red [ prim text.len ] green [ 1 prim + ] blue [ prim text.len ] } ;",
      "firth.type.primitive-input-mismatch", "prim +", ["`t` (Text)"]⟩,
    ⟨color ++ ": g (forall ρ; ρ t:Text c:Color -- ρ n:Int) locals { t c } { t c Color match { blue [ 1 prim + ] red [ prim text.len ] green [ prim text.len ] } } ;",
      "firth.type.primitive-input-mismatch", "prim +", ["`t` (Text)"]⟩,
    ⟨"variant Dir { up down left right } : g (forall ρ; ρ d:Dir -- ρ n:Int) Dir match { up [ 1 ] down [ 2 ] left [ true ] right [ 4 ] } ;",
      "firth.type.match-arm-mismatch", "left [ true ]", ["the arm `left` leaves `ρ Bool`, and the arms `up`, `down` and `right` leave `ρ Int`"]⟩,
    ⟨"variant Dir { up down left right } : g (forall ρ; ρ d:Dir -- ρ n:Int) Dir match { up [ 1 1 ] down [ 2 ] left [ 3 ] right [ 4 ] } ;",
      "firth.type.match-arm-mismatch", "up [ 1 1 ]", ["`down`, `left` and `right`"]⟩,
    -- In a quotation that nothing runs, the stack below is not known.
    ⟨option ++ ": g (forall ρ; ρ -- ρ) [ Option match { some [ prim + ] none [ prim text.len ] } ] drop ;",
      "firth.type.match-arm-input", "none [ prim text.len ]", ["`none` takes `Text`, and the arm `some` takes `Int`"]⟩,
    ⟨option ++ ": g (forall ρ; ρ -- ρ) [ Option match { some [ drop 1 ] none [ 0 ] } ] drop ;",
      "firth.type.undetermined-type-argument", "Option match", ["which type the `T` of `Option` in `Option match`"]⟩,
    -- An arm that takes the matched value off, which the match has done.
    ⟨color ++ ": g ( c:Color -- n:Int ) Color match { red [ drop 1 ] green [ drop 2 ] blue [ drop 3 ] } ;",
      "firth.type.match-arm-input", "drop", ["`drop` in the arm `red`", "already taken its value off"]⟩,
    ⟨c "Color match { red [ drop 1 ] green [ drop 2 ] blue [ drop 3 ] }",
      "firth.type.match-arm-input", "drop", ["`drop` in the arm `red`", "already taken its value off"]⟩,
    ⟨option ++ ": g ( o:Option Int -- n:Int ) Option match { some [ prim + ] none [ drop 0 ] } ;",
      "firth.type.stack-underflow", "prim +", ["2 values", "1 value", "the payload of `some`"]⟩,
    -- A value that must be used once lies on top of the one to match.
    ⟨color ++ ": g (forall ρ; ρ w:World^linear c:Color -- ρ w:World^linear n:Int) swap Color match { red [ 1 ] green [ 2 ] blue [ 3 ] } ;",
      "firth.type.match-not-variant", "Color match", ["must be used exactly once", "with `swap`"]⟩,
    ⟨color ++ ": g (forall ρ; ρ c:Color h:[ ρ n:Int -- ρ n:Int ]^linear -- ρ n:Int) Color match { red [ 1 ] green [ 2 ] blue [ 3 ] } ;",
      "firth.type.match-not-variant", "Color match", ["must be used exactly once"]⟩,
    -- A match in an arm.
    ⟨color ++ option ++ ": g (forall ρ; ρ c:Color o:Option Color -- ρ n:Int) Option match { some [ swap drop Color match { red [ 1 ] green [ true ] blue [ 3 ] } ] none [ drop 0 ] } ;",
      "firth.type.match-arm-mismatch", "green [ true ]", ["the arm `green` leaves"]⟩,
    ⟨item ++ option ++ ": g (forall ρ; ρ i:Item -- ρ n:Int) Option match { some [ ] none [ 0 ] } ;",
      "firth.type.match-not-variant", "Option match", ["type `Item`, not `Option`"]⟩,
    ⟨option ++ ": g ( -- n:Int ) Option match { some [ ] none [ 0 ] } ;", "firth.type.match-not-variant", "Option match", ["the stack is empty"]⟩,
    ⟨c "Color match { }", "firth.type.match-non-exhaustive", "Color match", ["`red`, `green` and `blue`"]⟩,
    ⟨g "Option.match { some [ ] none [ 0 ] }", "firth.syntax.match-without-type", "Option.match", ["`Option match { ... }`"]⟩,
    ⟨"variant Sh { circle:Int rect:Int Int }" ++ f, "firth.syntax.malformed-payload", "Int", ["The case `rect` already holds `Int`", "For more, declare a record"]⟩,
    -- Declarations that run on.
    ⟨": f (forall ρ; ρ -- ρ) 1 drop\nvariant Option T { some:T none }", "firth.syntax.definition-not-ended", "drop", ["The word before `variant Option`", "Write `;` after `drop`"]⟩,
    ⟨": f (forall ρ; ρ -- ρ) [ 1 drop\nrecord Item { id:Int }", "firth.syntax.definition-not-ended", "drop", ["Write `] ;` after `drop`"]⟩,
    ⟨"record Item { id:Int\n: f (forall ρ; ρ -- ρ) ;", "firth.syntax.type-not-closed", "Item {", ["Write `}` after its last field"]⟩,
    ⟨"variant Vt { a b\n: f (forall ρ; ρ -- ρ) ;", "firth.syntax.type-not-closed", "Vt {", ["Write `}` after its last case"]⟩,
    ⟨"record Item { id:Int\nvariant Vt { a b }", "firth.syntax.type-not-closed", "Item {", ["the record `Item`"]⟩,
    ⟨"record Item { id:Int };" ++ f, "firth.syntax.invalid-declaration", ";", ["Leave it out"]⟩,
    ⟨"Record Item { id:Int }" ++ f, "firth.syntax.invalid-declaration", "Record", ["`record`"]⟩,
    -- Types where a member should be, and in brackets.
    ⟨item ++ "variant Sh { circle Item dot }" ++ f, "firth.syntax.malformed-payload", "Item", ["`circle:Item`"]⟩,
    ⟨item ++ "variant Sh { circle:Int Item dot }" ++ f, "firth.syntax.malformed-payload", "Item", ["The case `circle` already holds `Int`"]⟩,
    ⟨"variant Sh { circle Seq Int dot }" ++ f, "firth.syntax.malformed-payload", "Seq", ["`circle:Seq Int`"]⟩,
    ⟨option ++ "variant Sh { circle Option Int dot }" ++ f, "firth.syntax.malformed-payload", "Int", ["`circle:Option Int`"]⟩,
    ⟨"variant List T { nil cons:T List T }" ++ f, "firth.syntax.malformed-payload", "T", ["The case `cons` already holds `T`", "`record Cell T { head:T tail:List T }`"]⟩,
    ⟨"record It { Int a }" ++ f, "firth.syntax.type-without-field", "Int", ["`a:Int`"]⟩,
    ⟨"record It { Seq Int a b:Int }" ++ f, "firth.syntax.type-without-field", "Seq", ["`a:Seq Int`"]⟩,
    ⟨"record It T { a:T Int }" ++ f, "firth.syntax.type-without-field", "Int", ["`a:Int`"]⟩,
    ⟨"variant Sh { rect:(Int Int) dot }" ++ f, "firth.syntax.bracketed-type", "rect:(Int Int)", ["`rect:Int`", "one value at most"]⟩,
    ⟨"variant Sh { rect:{ w:Int h:Int } dot }" ++ f, "firth.syntax.bracketed-type", "rect:{ w:Int h:Int }", ["declare a record"]⟩,
    ⟨"record Item { a:[Int] }" ++ f, "firth.syntax.bracketed-type", "a:[Int]", ["`a:Seq Int`"]⟩,
    ⟨"record Item { a:Option<Int> }" ++ f, "firth.syntax.malformed-type-declaration", "<", ["`o:Option Int`"]⟩,
    ⟨": g (forall ρ; ρ t:Pair Int, Int -- ρ) drop ;", "firth.syntax.expected-name", ",", ["separated by spaces"]⟩,
    -- A match in a quotation that is given another value.
    ⟨"variant Vt { a b c d } : f (forall ρ; ρ v:Vt k:Int -- ρ n:Int) [ Vt match { a [ 1 ] b [ 1 ] c [ 1 ] d [ 1 ] } ] call ;",
      "firth.type.match-not-variant", "Vt match", ["`Int`, not `Vt`"]⟩,
    -- An arm that has values, but too few.
    ⟨option ++ ": mapo (forall ρ T U; ρ o:Option T f:[ x:T -- y:U ]^linear -- ρ r:Option U) swap Option match { some [ swap call Option.some ] none [ swap Option.some ] } ;",
      "firth.type.stack-underflow", "swap", ["needs 2 values", "`f` is a `^linear`"]⟩,
    -- A match on something else than a variant, or without braces.
    ⟨": g (forall ρ; ρ u:Unit -- ρ n:Int) Unit match { unit [ 1 ] } ;", "firth.syntax.literal-arm", "unit", ["`unit` is a literal", "nothing to choose between: `drop` it"]⟩,
    ⟨": g (forall ρ; ρ o:Bool -- ρ n:Int) Bool match { true [ 1 ] false [ 2 ] } ;", "firth.syntax.literal-arm", "true", ["`true` is a literal", "`condition [ when-true ] [ when-false ] if`"]⟩,
    ⟨g "Option match { 0 [ 1 ] none [ 2 ] }", "firth.syntax.literal-arm", "0", ["`prim =`"]⟩,
    ⟨g "Option match { \"some\" [ ] none [ 0 ] }", "firth.syntax.literal-arm", "\"some\"", ["the name of a case"]⟩,
    ⟨g "Option match { some [ ] [ 0 ] }", "firth.syntax.malformed-match", "[", ["`[` cannot start an arm"]⟩,
    ⟨g "Option match [ some [ ] none [ 0 ] ]", "firth.name.type-as-word", "Option", ["`Option match { ... }`"]⟩,
    ⟨g "Option Int match { some [ ] none [ 0 ] }", "firth.name.type-as-word", "Option", ["without its arguments"]⟩,
    ⟨item ++ ": f (forall ρ; ρ -- ρ i:Item) Item { 1 \"nut\" } ;", "firth.syntax.record-literal", "Item {", ["`Item.pack`"]⟩,
    -- A case or field without its type's name.
    ⟨option ++ ": f (forall ρ; ρ -- ρ o:Option Int) 1 some ;", "firth.name.unresolved", "some", ["`Option.some`"]⟩,
    ⟨option ++ ": f (forall ρ; ρ -- ρ o:Option Int) 1 Some ;", "firth.name.unresolved", "Some", ["`Option.some`"]⟩,
    ⟨item ++ ": f (forall ρ; ρ i:Item -- ρ n:Int) item.id ;", "firth.name.unresolved", "item.id", ["`Item.id`"]⟩,
    ⟨option ++ ": g (forall ρ; ρ o:Option<Int> -- ρ) drop ;", "firth.syntax.expected-name", "<", ["`o:Option Int`"]⟩,
    -- A local that must be used once is used in every arm or in none.
    ⟨option ++ ": g (forall ρ; ρ w:World^linear o:Option Int -- ρ w:World^linear n:Int) locals { w o } { o Option match { some [ w swap ] none [ 2 ] } } ;",
      "firth.linearity.match-arm-usage", "none [ 2 ]", ["the linear local `w`", "the arm `some` uses it", "the arm `none` does not"]⟩,
    ⟨option ++ ": g (forall ρ; ρ o:Option Int h:[ ρ n:Int -- ρ n:Int ]^linear -- ρ n:Int) locals { o h } { o Option match { some [ h call ] none [ 2 ] } } ;",
      "firth.linearity.match-arm-usage", "none [ 2 ]", ["the linear local `h`"]⟩,
    ⟨"variant Vt { a b c d } : g (forall ρ; ρ w:World^linear v:Vt -- ρ w:World^linear) locals { w v } { v Vt match { a [ w ] b [ w ] c [ ] d [ w ] } } ;",
      "firth.linearity.match-arm-usage", "c [ ]", ["the linear local `w`", "the arm `c` does not"]⟩,
    -- What a type holds is data, also where only the body of a generic word
    -- puts a value of its variable in one: `World` is refused at the call.
    ⟨holds ++ two ++ atWorld "two" "a:World^linear b:World^linear", "firth.type.non-data-type-argument", "two", ["`two` makes or uses `Ho T`", "main.firth:2:40", "`World^linear`"]⟩,
    ⟨holds ++ ": lose (forall ρ T; ρ v:T -- ρ) Ho.pack drop ;\n" ++ atWorld "lose" "", "firth.type.non-data-type-argument", "lose", ["`lose` makes or uses `Ho T`"]⟩,
    ⟨holds ++ two ++ ": mid (forall ρ U; ρ v:U -- ρ a:U b:U) two ;\n: out (forall ρ V; ρ v:V -- ρ a:V b:V) mid ;\n" ++ atWorld "out" "a:World^linear b:World^linear",
      "firth.type.non-data-type-argument", "out", ["`two` makes or uses `Ho T`", "main.firth:2:40"]⟩,
    ⟨option ++ ": lose (forall ρ T; ρ v:T -- ρ) [ Option.some drop ] call ;\n" ++ atWorld "lose" "", "firth.type.non-data-type-argument", "lose", ["`Option T`"]⟩,
    -- A type that is too large, where a generic word makes it: in the word
    -- when it is so at any type, else at the call that leads there.
    ⟨option ++ s!": deep (forall ρ T; ρ v:T -- ρ) {somes 32} Option.some drop ;", "firth.type.type-size", "Option.some", ["`Option.some` in `deep`"]⟩,
    ⟨option ++ s!": deep (forall ρ T; ρ v:T -- ρ) {somes 20} drop ;\n: f (forall ρ; ρ -- ρ) 1 {somes 20} deep ;", "firth.type.type-size", "deep",
      ["The call of `deep` in `f` leads to `Option.some` in `deep`"]⟩,
    -- 32 deep is allowed and is what `deep` is called at: what it makes is not.
    ⟨option ++ s!": deep (forall ρ T; ρ v:T -- ρ) Option.some drop ;\n: f (forall ρ; ρ -- ρ) 1 {somes 32} deep ;", "firth.type.type-size", "deep",
      ["The call of `deep` in `f` leads to `Option.some` in `deep`"]⟩,
    -- Sequence literals.
    ⟨": f (forall ρ; ρ -- ρ xs:Seq Text) { } ;", "firth.syntax.empty-sequence", "{ }", ["`prim seq.empty`"]⟩,
    ⟨": f (forall ρ; ρ -- ρ) { { 1 } { { true } } } drop ;", "firth.syntax.mixed-sequence", "{ { true } }", ["is of type `Seq (Seq Bool)`", "are of type `Seq Int`"]⟩,
    ⟨": f (forall ρ; ρ x:Int -- ρ) locals { x } { { 1 x } drop } ;", "firth.syntax.invalid-sequence-element", "x", ["`x` cannot be an element", "`prim seq.push`"]⟩,
    ⟨": f (forall ρ; ρ -- ρ n:Int) { \"a\" } prim seq-int.len ;", "firth.type.primitive-input-mismatch", "prim seq-int.len", ["Seq Text"]⟩,
    ⟨item ++ ": f (forall ρ; ρ -- ρ i:Item) Item { 1 \"nut\" } ;", "firth.syntax.record-literal", "Item {", ["`Item.pack`"]⟩,
    -- The primitives that take any type of data.
    ⟨": f (forall ρ; ρ -- ρ) [ prim = ] drop ;", "firth.type.undetermined-type-argument", "prim =", ["the `T` of `prim =` in `f`", "the values `prim =` is given"]⟩,
    -- The arm `none` is right: it lacks a type only because `some` is wrong.
    ⟨option ++ ": f (forall ρ; ρ o:Option Int -- ρ b:Bool) Option match { some { x } [ x 0 prim < x Option.some ] none [ Option.none ] } Option.is-some ;",
      "firth.type.match-arm-mismatch", "none [ Option.none ]", ["`none` ends with 1 value more", "`some` with 2 values more"]⟩,
    ⟨option ++ ": f (forall ρ; ρ o:Option Int -- ρ n:Int) Option match { some { x } [ prim seq.empty x prim seq.push 1 ] none [ prim seq.empty ] } prim seq.len ;",
      "firth.type.match-arm-mismatch", "none [ prim seq.empty ]", ["`none` ends with 1 value more", "`some` with 2 values more"]⟩,
    ⟨option ++ ": f (forall ρ; ρ o:Option Int -- ρ b:Bool) Option match { some { x } [ x ] none [ Option.none ] } Option.is-some ;",
      "firth.type.match-arm-mismatch", "none [ Option.none ]", ["`some` leaves `ρ Int`"]⟩,
    -- A name that is a word of the language is reported where it is declared,
    -- and not where the operation is used, before it or after it.
    ⟨"variant Answer { true maybe } : f (forall ρ; ρ -- ρ a:Answer) Answer.true ;", "firth.type.reserved-field-name", "true", ["a word of the language", "`yes`"]⟩,
    ⟨": f (forall ρ; ρ i:It -- ρ n:Int) It.use ; record It { use:Int }", "firth.type.reserved-field-name", "use", ["a word of the language", "`use-field`"]⟩,
    ⟨"variant Cmd { many other } : f (forall ρ; ρ -- ρ c:Cmd) Cmd.many ;", "firth.type.reserved-field-name", "many", ["`many-case`"]⟩,
    ⟨item ++ ": f (forall ρ; ρ i:Item -- ρ) Item.dup ;", "firth.name.unknown-field", "Item.dup", ["no field `dup`"]⟩,
    ⟨": f (forall ρ; ρ -- ρ) inv.dup ;", "firth.syntax.invalid-name", "inv.dup", []⟩,
    ⟨": f (forall ρ; ρ -- ρ) prim seq.empty drop ;", "firth.type.undetermined-type-argument", "prim seq.empty", ["the `T` of `prim seq.empty` in `f`"]⟩,
    ⟨": f (forall ρ; ρ xs:Seq Text -- ρ ys:Seq Text) 1 prim seq.push ;", "firth.type.primitive-input-mismatch", "prim seq.push", ["`1` (Int)", "takes there (Text)"]⟩,
    ⟨": f (forall ρ; ρ xs:Seq Text -- ρ y:Int) 0 prim seq.at ;", "firth.type.declared-effect-mismatch", "(forall ρ; ρ xs:Seq Text -- ρ y:Int)", ["leaves ρ Text"]⟩,
    ⟨item ++ ": f (forall ρ; ρ i:Item -- ρ b:Bool) 1 prim = ;", "firth.type.primitive-input-mismatch", "prim =", ["takes Item, Item"]⟩,
    ⟨option ++ ": f (forall ρ; ρ a:Option Int b:Option Text -- ρ b:Bool) prim = ;", "firth.type.primitive-input-mismatch", "prim =", ["(Option Text)", "takes there (Option Int)"]⟩,
    ⟨": f (forall ρ; ρ x:Int b:Bool -- ρ r:Bool) prim = ;", "firth.type.primitive-input-mismatch", "prim =", ["takes Int, Int"]⟩,
    ⟨": f (forall ρ; ρ q:[ -- ] -- ρ b:Bool) dup prim = ;", "firth.type.quotation-type-argument", "prim =", ["This primitive takes only data"]⟩,
    ⟨": f (forall ρ; ρ v:World^linear w:World^linear -- ρ b:Bool) prim = ;", "firth.linearity.usage-mismatch", "prim =", []⟩,
    ⟨": same (forall ρ T; ρ a:T b:T -- ρ b:Bool) prim = ;\n: f (forall ρ; ρ v:World^linear w:World^linear -- ρ b:Bool) same ;", "firth.type.non-data-type-argument", "same", ["a primitive that takes only data (main.firth:1:"]⟩,
    ⟨": one (forall ρ T; ρ a:T -- ρ b:Seq T) prim seq.empty swap prim seq.push ;\n: f (forall ρ; ρ w:World^linear -- ρ n:Int) one prim seq.len ;", "firth.type.non-data-type-argument", "one", ["`Seq (World^linear)`"]⟩,
    ⟨": f (forall ρ T; ρ a:T b:T -- ρ b:Bool) prim < ;", "firth.type.primitive-input-mismatch", "prim <", ["`T` stands for whatever type a caller chooses"]⟩,
    ⟨option ++ s!": g (forall ρ T; ρ o:{optionsOf 33 "T"} -- ρ) drop ;", "firth.type.type-size", optionsOf 33 "T", ["The type of `o` in the stack effect of `g` is too large"]⟩,
    ⟨option ++ s!": g (forall ρ T; ρ f:[ ρ x:T -- ρ o:{optionsOf 33 "T"} ] v:T -- ρ) drop drop ;", "firth.type.type-size", s!"[ ρ x:T -- ρ o:{optionsOf 33 "T"} ]", ["The type of `f`"]⟩,
    ⟨pairs ++ s!": f (forall ρ; ρ -- ρ) 1 {packs 9} [ {packs 1} drop ] call ;", "firth.type.type-size", "Pair.pack", ["`Pair.pack` in `f`"]⟩,
    ⟨pairs ++ s!": f (forall ρ T; ρ v:T -- ρ) {packs 9} [ {packs 1} drop ] call ;", "firth.type.type-size", "Pair.pack", ["`Pair.pack` in `f`"]⟩,
    -- An error inside an arm is reported there.
    ⟨g "Option match { some [ true prim + ] none [ 0 ] }", "firth.type.primitive-input-mismatch", "prim +", ["the payload of `some`"]⟩,
    ⟨option ++ ": f (forall ρ; ρ w:World^linear o:Option Int -- ρ w:World^linear n:Int) Option match { some [ ] none [ drop 1 1 ] } ;",
      "firth.linearity.copy", "drop", ["`drop`"]⟩,
    ⟨option ++ ": f (forall ρ; ρ w:World^linear o:Option Int -- ρ w:World^linear n:Int) Option match { some [ ] none [ prim text.len 1 ] } ;",
      "firth.linearity.usage-mismatch", "prim text.len", ["exactly once"]⟩,
    -- Whichever arm comes first, the one that differs is named.
    ⟨"variant Vt { a b c d } : f (forall ρ; ρ v:Vt k:Int -- ρ n:Int) [ locals { v k } { v Vt match { b [ k 1 prim + ] c [ k 2 prim + ] d [ k 3 prim + ] a [ k prim text.len ] } } ] call ;",
      "firth.type.primitive-input-mismatch", "prim text.len", ["`k`"]⟩,
    ⟨"variant Vt { a b c d } : f (forall ρ; ρ v:Vt k:Int -- ρ n:Int) [ locals { v k } { v Vt match { a [ k prim text.len ] b [ k 1 prim + ] c [ k 2 prim + ] d [ k 3 prim + ] } } ] call ;",
      "firth.type.primitive-input-mismatch", "prim text.len", ["`k`"]⟩,
    -- No local is in this one.
    ⟨"variant Vt { a b c d } : sink (forall ρ; ρ w:World^linear -- ρ) sink ; : f (forall ρ; ρ w:World^linear v:Vt -- ρ) [ Vt match { a [ sink ] b [ sink ] c [ sink ] d [ drop ] } ] call ;",
      "firth.linearity.match-arm-usage", "d [ drop ]", ["the arm `d`", "copies or drops"]⟩,
    ⟨g "Option match { some [ missing ] none [ 0 ] }", "firth.name.unresolved", "missing", ["`missing`"]⟩ ]

private def runRefusalTests : IO Unit := do
  forEach refusals fun refusal => do
    match built [("main.firth", refusal.source)] with
    | .ok _ => fail s!"accepted: {refusal.source}"
    | .error reports => match reports with
      | [report] =>
          expectEq (report.code, report.text) (refusal.code, refusal.text) s!"refusal of {refusal.source}"
          for part in refusal.says do
            if !contains (report.message ++ " " ++ report.hint) part then
              fail s!"the report on {refusal.source}\ndoes not say {part}: {report.message}\n{report.hint}"
          -- A name only the compiler writes must not reach an author.
          if contains (report.message ++ report.hint) "#" || contains (report.message ++ report.hint) "?t" || contains (report.message ++ report.hint) "node." then
            fail s!"an internal name in the report on {refusal.source}: {report.message}\n{report.hint}"
      | _ => fail s!"{reports.length} reports on {refusal.source}: {repr reports}"
  -- An `import` after a declaration that is not closed is out of place too.
  match built [("main.firth", "variant Vt { a b\nimport \"x.firth\"; : f (forall ρ; ρ -- ρ) ;")] with
  | .error reports =>
      expectEq (reports.map fun report => (report.code, report.text))
        [("firth.syntax.type-not-closed", "Vt {"), ("firth.syntax.misplaced-import", "import")] "an unclosed type before an import"
  | .ok _ => fail "an unclosed type was accepted"
  -- Every fault of the declarations is reported at once, in source order, and no word is
  -- checked against a declaration that is none.
  match built [("main.firth", "record Aa { x:Foo x:Int } variant Bb { one } : f (forall ρ; ρ a:Aa -- ρ) 1 ;")] with
  | .error reports =>
      expectEq (reports.map (·.code))
        ["firth.type.unknown-type", "firth.type.duplicate-field", "firth.type.too-few-cases"] "every declaration's faults"
  | .ok _ => fail "bad declarations were accepted"

/-! ## What is accepted -/

/-- Edits that a report's hint shows, with the text of the hint that shows
each: the source, what the author replaces and by what. -/
private def edits : List (String × String × String × String) :=
  let g (body : String) := option ++ s!": g (forall ρ; ρ o:Option Int -- ρ n:Int) {body} ;"
  let c (effect body : String) := color ++ s!": g (forall ρ; ρ c:Color -- ρ {effect}) {body} ;"
  [ (g "Option match { some(v) [ v ] none [ 0 ] }", "some(v)", "some { v }", "`some { v } [ ... ]`"),
    (g "Option match { some v [ v ] none [ 0 ] }", "some v", "some { v }", "`some { v } [ ... ]`"),
    (g "Option match { some { } [ ] none [ 0 ] }", "some { }", "some", "`some [ ... ]`"),
    (g "Option match { some { } [ ] none [ 0 ] }", "{ } [ ]", "{ x } [ x ]", "`some { x } [ ... ]`"),
    (g "Option match { some { x y } [ x ] none [ 0 ] }", "x y", "x", "`some { x } [ ... ]`"),
    ("record Two { l:Int r:Int } variant Vt { two:Two no } : g (forall ρ; ρ v:Vt -- ρ n:Int) Vt match { two { a b } [ a b prim + ] no [ 0 ] } ;",
      "two { a b } [ a b prim + ]", "two [ Two.unpack locals { a b } { a b prim + } ]", "`two [ R.unpack locals { a b } { ... } ]`"),
    (g "Option match { some [ ] none { x } [ 0 ] }", "none { x }", "none", "`none [ ... ]`"),
    (g "Option match { some { 1 prim + } none [ 0 ] }", "{ 1 prim + }", "[ 1 prim + ]", "`some [ ... ]`"),
    (c "b:Bool" "Color match { red [ true ] _ [ false ] }", "Color match { red [ true ] _ [ false ] }", "Color.is-red", "`Color.is-red`"),
    (c "b:Bool" "Color match { red [ true ] else [ false ] }", "Color match { red [ true ] else [ false ] }", "Color.is-red", "`Color.is-red`"),
    (c "b:Bool" "Color match { red [ true ] }", "Color match { red [ true ] }", "Color.is-red", "`Color.is-red`"),
    (c "n:Int" "Color match { red [ 1 ] blue [ 2 ] }", "blue [ 2 ]", "blue [ 2 ] green [ 3 ]", "`green [ ... ]`"),
    ("variant Vt { true false }", "true false", "yes no", "`yes`"),
    ("variant Vt { true none }", "true", "bool:Bool", "`bool:Bool`"),
    ("variant Vt { false none }", "false", "no", "`no`"),
    ("variant Vt { dup none }", "dup", "dup-case", "`dup-case`"),
    ("record Pt { set-a:Int }", "set-a", "a-field", "`a-field`"),
    ("record Pt { pack:Int }", "pack", "pack-field", "`pack-field`"),
    (item ++ ": g (forall ρ; ρ i:Item -- ρ n:Int) locals { i } { i.id } ;", "i.id", "i Item.id", "`i Item.id`"),
    ("record point { x:Int }", "point", "Point", "`Point`"),
    (": g (forall ρ; ρ -- ρ) 1 drop\nrecord Item { id:Int }", "drop", "drop ;", "Write `;` after `drop`"),
    (": g (forall ρ; ρ -- ρ) [ 1 drop\nrecord Item { id:Int }", "drop\n", "drop ] call ;\n", "Write `] ;` after `drop`"),
    ("record Item { id:Int\n: g (forall ρ; ρ -- ρ) ;", "id:Int", "id:Int }", "Write `}` after its last field"),
    (item ++ "variant Sh { circle Item dot }", "circle Item", "circle:Item", "`circle:Item`"),
    ("variant Sh { circle Seq Int dot }", "circle Seq Int", "circle:Seq Int", "`circle:Seq Int`"),
    (option ++ "variant Sh { circle Option Int dot }", "circle Option Int", "circle:Option Int", "`circle:Option Int`"),
    ("variant List T { nil cons:T List T }", "variant List T { nil cons:T List T }",
      "record Cell T { head:T tail:List T } variant List T { nil cons:Cell T }", "`record Cell T { head:T tail:List T }` and `variant List T { nil cons:Cell T }`"),
    ("record It { Seq Int a b:Int }", "Seq Int a", "a:Seq Int", "`a:Seq Int`"),
    ("record Item { a:[Int] }", "[Int]", "Seq Int", "`a:Seq Int`"),
    ("record Item { id:Int };", ";", "", "Leave it out"),
    (option ++ ": g (forall ρ; ρ -- ρ o:Option Int) 1 some ;", "1 some", "1 Option.some", "`Option.some`"),
    (option ++ ": g (forall ρ; ρ o:Seq Option Int -- ρ) drop ;", "Seq Option Int", "Seq (Option Int)", "`Seq (Option Int)`"),
    (color ++ ": g (forall ρ; ρ w:World^linear c:Color -- ρ w:World^linear n:Int) swap Color match { red [ 1 ] green [ 2 ] blue [ 3 ] } ;",
      ") swap", ")", "Every arm then starts with the other one"),
    (color ++ ": g ( c:Color -- n:Int ) Color match { red [ drop 1 ] green [ drop 2 ] blue [ drop 3 ] } ;", "[ drop", "[", "an arm does not `drop` it"),
    -- The row that a caller below its inputs needs, and nothing else.
    (item ++ ": outer ( i:Item -- i:Item j:Int ) dup Item.id ; : g ( -- n:Int k:Item j:Int ) 1 1 \"a\" Item.pack outer ;",
      "( i:Item -- i:Item j:Int )", "(forall ρ; ρ i:Item -- ρ i:Item j:Int^many)", "(forall ρ; ρ i:Item -- ρ i:Item j:Int^many)"),
    ("record Pt { x }", "x", "x:Int", "`x:Int`"),
    ("record Pt { a:T }", "Pt", "Pt T", "`Pt T { ... }`"),
    (option ++ ": g (forall ρ; ρ o:Option<Int> -- ρ) drop ;", "Option<Int>", "Option Int", "`o:Option Int`"),
    (g "Option.match { some [ ] none [ 0 ] }", "Option.match", "Option match", "`Option match { ... }`"),
    (item ++ "export Item.id;", "Item.id", "Item", "`export Item;`"),
    -- What is said of a word's declared output.
    (option ++ ": g (forall ρ; ρ n:Int -- ρ o:Option Text) Option.some ;", "Text", "Int", "change the declared output type"),
    (option ++ ": g (forall ρ; ρ n:Int -- ρ) Option.some ;", "-- ρ)", "-- ρ o:Option Int)", "declare it in the signature's output"),
    (option ++ ": g (forall ρ; ρ n:Int -- ρ) Option.some ;", "Option.some", "Option.some drop", "`drop` it before the end"),
    (option ++ ": g (forall ρ; ρ o:Option Int -- ρ b:Bool) dup Option.is-some ;", "-- ρ b", "-- ρ p:Option Int b", "under the others"),
    (item ++ ": g (forall ρ; ρ i:Item -- ρ n:Text) Item.unpack ;", "ρ n:Text)", "ρ m:Int n:Text)", "under the others"),
    (option ++ ": g (forall ρ; ρ -- ρ b:Bool) Option.none Option.is-none ;", ": g (forall ρ; ρ -- ρ b:Bool) Option.none",
      ": made (forall ρ; ρ -- ρ x:Option Int) Option.none ; : g (forall ρ; ρ -- ρ b:Bool) made", "in a word whose stack effect declares its type") ]

private def runEditTests : IO Unit := do
  forEach edits fun (source, before, after, shown) => do
    match built [("main.firth", source)] with
    | .ok _ => fail s!"accepted: {source}"
    | .error reports =>
        if !reports.any fun report => contains report.hint shown then
          fail s!"no hint for {source}\nshows {shown}: {repr reports}"
    if !contains source before then fail s!"{source}\ndoes not have {before}"
    let edited := source.replace before after
    match built [("main.firth", edited)] with
    | .ok _ => pure ()
    | .error reports => fail s!"the edit a hint shows is refused: {edited}\n{repr reports}"

/-- One test of a match in the kernel: whether the case comes before `middle`. -/
private def halved (type : String) (middle : Nat) (before others : String) : String :=
  s!"dup prim:node.case[{type}] {middle} prim:< [ {before} ] [ {others} ] if"

/-- The match of `Color` in the kernel, by hand. -/
private def colorMatch (red green blue : String) : String :=
  s!"dup prim:node.case[Color] 1 prim:< [ drop {red} ] [ dup prim:node.case[Color] 2 prim:< [ drop {green} ] [ drop {blue} ] if ] if"

private def runLoweringTests : IO Unit := do
  let one (text : String) (expected : String) : IO Unit := do
    let found ← programsOf text
    expectEq (found.map (·.2)) [expected] text
  let itemWord (effect body : String) := item ++ s!": f (forall ρ; ρ {effect}) {body} ;"
  one (itemWord "id:Int name:Text -- ρ i:Item" "Item.pack") "prim:node.make[Item,0]"
  one (itemWord "i:Item -- ρ n:Int" "Item.id") "prim:node.get[Item,0,0]"
  one (itemWord "i:Item -- ρ n:Text" "Item.name") "prim:node.get[Item,0,1]"
  one (itemWord "i:Item n:Text -- ρ i:Item" "Item.set-name") "prim:node.put[Item,0,1]"
  -- An update, by hand: of the only field, the first, the last and one between.
  one "record One { a:Int } : f (forall ρ; ρ t:One -- ρ t:One) [ 1 prim + ] One.update-a ;"
    "[ 1 prim:+ ] swap prim:node.get[One,0,0] swap call prim:node.make[One,0]"
  one (itemWord "i:Item -- ρ i:Item" "[ 1 prim + ] Item.update-id")
    "[ 1 prim:+ ] swap dup prim:node.get[Item,0,1] quote swap prim:node.get[Item,0,0] swap [ swap call ] dip call prim:node.make[Item,0]"
  one (itemWord "i:Item -- ρ i:Item" "[ drop \"\" ] Item.update-name")
    "[ drop text:0 ] swap dup prim:node.get[Item,0,0] quote swap prim:node.get[Item,0,1] swap [ swap call ] dip dip prim:node.make[Item,0]"
  one "record Four { a:Int b:Text c:Bool d:Int } : f (forall ρ; ρ t:Four -- ρ t:Four) [ prim not ] Four.update-c ;"
    ("[ prim:not ] swap dup prim:node.get[Four,0,0] quote swap dup prim:node.get[Four,0,1] quote swap [ compose ] dip " ++
      "dup prim:node.get[Four,0,3] quote swap prim:node.get[Four,0,2] " ++
      "swap [ swap [ swap call ] dip dip ] dip call prim:node.make[Four,0]")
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
    "dup prim:node.case[Option(Int)] 1 prim:< [ prim:node.get[Option(Int),0,0] 1 prim:+ ] [ drop 0 ] if"
  -- The trees of 4, 5 and 7 cases, by hand: each half, and then each half of
  -- that. The arm of case `ci` leaves `1i`, whatever order the arms are in.
  let a (index : Nat) := s!"drop 1{index}"
  for (count, tree) in [
      (4, halved "Vt" 2 (halved "Vt" 1 (a 0) (a 1)) (halved "Vt" 3 (a 2) (a 3))),
      (5, halved "Vt" 2 (halved "Vt" 1 (a 0) (a 1)) (halved "Vt" 3 (a 2) (halved "Vt" 4 (a 3) (a 4)))),
      (7, halved "Vt" 3 (halved "Vt" 1 (a 0) (halved "Vt" 2 (a 1) (a 2)))
        (halved "Vt" 5 (halved "Vt" 4 (a 3) (a 4)) (halved "Vt" 6 (a 5) (a 6))))] do
    let cases := List.range count
    for order in [cases, cases.reverse, cases.drop 2 ++ cases.take 2, cases.filter (· % 2 == 1) ++ cases.filter (· % 2 == 0)] do
      let arms := " ".intercalate (order.map fun index => s!"c{index} [ 1{index} ]")
      one s!"variant Vt \{ {" ".intercalate (cases.map (s!"c{·}"))} } : f (forall ρ; ρ v:Vt -- ρ n:Int) Vt match \{ {arms} } ;" tree
  -- `match`, `record` and `variant` are ordinary names where no declaration
  -- and no arm follows them.
  expectEq (← programsOf (option ++ ": match (forall ρ; ρ -- ρ) ; : record (forall ρ; ρ -- ρ) ; : f (forall ρ; ρ a:Int o:Option Int -- ρ n:Int) record match swap swap Option match { some [ prim + ] none [ ] } ;")).getLast?
    (some ("f", "record match swap swap dup prim:node.case[Option(Int)] 1 prim:< [ prim:node.get[Option(Int),0,0] prim:+ ] [ drop ] if")) "words named `match` and `record`"
  -- Arms that share a local that must be used once: each moves it, `some` by
  -- bringing `w` above `x` and then `x` above `w`.
  one (option ++ ": g (forall ρ; ρ w:World^linear o:Option Int -- ρ w:World^linear n:Int) locals { w o } { o Option match { some { x } [ w x ] none [ w 2 ] } } ;")
    "dup prim:node.case[Option(Int)] 1 prim:< [ prim:node.get[Option(Int),0,0] swap swap ] [ drop 2 ] if"
  -- The primitives that take any type of data, at the type each is used at.
  one ": f (forall ρ; ρ a:Int b:Int -- ρ b:Bool) prim = ;" "prim:="
  one ": f (forall ρ; ρ a:Bool b:Bool -- ρ b:Bool) prim = ;" "prim:eq[Bool]"
  one ": f (forall ρ; ρ a:Text b:Text -- ρ b:Bool) prim = ;" "prim:text.eq"
  one (item ++ ": f (forall ρ; ρ a:Item b:Item -- ρ b:Bool) prim = ;") "prim:eq[@Item]"
  one (option ++ ": f (forall ρ; ρ a:Option Int b:Option Int -- ρ b:Bool) prim = ;") "prim:eq[@Option(Int)]"
  one (item ++ ": f (forall ρ; ρ a:Seq Item b:Seq Item -- ρ b:Bool) prim = ;") "prim:eq[Seq(@Item)]"
  one ": f (forall ρ; ρ xs:Seq Int i:Int -- ρ x:Int) prim seq.at ;" "prim:seq-int.at"
  one ": f (forall ρ; ρ xs:Seq Bool -- ρ n:Int) prim seq.len ;" "prim:seq-bool.len"
  one (item ++ ": f (forall ρ; ρ i:Item -- ρ xs:Seq Item) prim seq.empty swap prim seq.push ;")
    "prim:seq.empty[@Item] swap prim:seq.push[@Item]"
  one ": f (forall ρ; ρ xs:Seq (Seq Int) i:Int x:Seq Int -- ρ ys:Seq (Seq Int)) prim seq.set ;" "prim:seq.set[Seq(Int)]"
  one ": f (forall ρ; ρ xs:Seq Text -- ρ ys:Seq Text) 0 1 prim seq.slice ;" "0 1 prim:seq.slice[Text]"
  one ": f (forall ρ; ρ xs:Seq Text ys:Seq Text -- ρ zs:Seq Text) prim seq.concat ;" "prim:seq.concat[Text]"
  -- In a quotation, and in each instance of a generic word.
  one ": f (forall ρ; ρ a:Text b:Text -- ρ b:Bool) [ prim = ] call ;" "[ prim:text.eq ] call"
  expectEq (← programsOf (item ++ ": same (forall ρ T; ρ a:T b:T -- ρ b:Bool) prim = ;\n: f (forall ρ; ρ i:Item -- ρ b:Bool c:Bool) dup same 1 2 same ;"))
    [("same[@Item]", "prim:eq[@Item]"), ("same[Int]", "prim:="), ("f", "dup same[@Item] 1 2 same[Int]")] "an equality in a generic word"
  -- `V.is-c` takes the value and compares its case.
  one (color ++ ": f (forall ρ; ρ c:Color -- ρ b:Bool) Color.is-red ;") "prim:node.case[Color] 0 prim:="
  one (color ++ ": f (forall ρ; ρ c:Color -- ρ b:Bool) Color.is-blue ;") "prim:node.case[Color] 2 prim:="
  one (option ++ ": f (forall ρ; ρ o:Option (Seq Int) -- ρ b:Bool) Option.is-none ;") "prim:node.case[Option(Seq(Int))] 1 prim:="
  -- A name in braces, by hand once (its last use is brought up with `swap`, as
  -- `spec/surface/syntax.md` section 5.1 has it) and then beside the `locals` it means.
  one (option ++ ": f (forall ρ; ρ o:Option Int -- ρ n:Int) Option match { some { x } [ x x prim * ] none [ 0 ] } ;")
    "dup prim:node.case[Option(Int)] 1 prim:< [ prim:node.get[Option(Int),0,0] dup swap prim:* ] [ drop 0 ] if"
  for (body, effect) in
      [ ("x x prim *", "o:Option Int -- ρ n:Int"), ("", "o:Option Int -- ρ"), ("k x prim -", "k:Int o:Option Int -- ρ n:Int"),
        ("[ x k prim + ] call", "k:Int o:Option Int -- ρ n:Int") ] do
    let program (arm : String) := do
      let none := if body.isEmpty then "" else "0"
      let arms := s!"Option match \{ {arm} none [ {none} ] }"
      let body := if contains effect "k:Int" then s!"locals \{ k o } \{ o {arms} }" else arms
      programsOf (option ++ s!": f (forall ρ; ρ {effect}) {body} ;")
    expectEq (← program s!"some \{ x } [ {body} ]") (← program s!"some [ locals \{ x } \{ {body} } ]") s!"a named payload in {body}"
  one (option ++ ": f (forall ρ; ρ -- ρ o:Option (Option Text)) \"a\" Option.some Option.some ;")
    "text:1 prim:node.make[Option(Text),0] prim:node.make[Option(@Option(Text)),0]"
  one (option ++ ": f (forall ρ; ρ -- ρ o:Option (Seq Int)) Option.none ;") "prim:node.make[Option(Seq(Int)),1]"
  -- A match in a quotation and in an arm, and one below which the world lies.
  one (option ++ ": f (forall ρ; ρ o:Option (Option Int) -- ρ n:Int) [ Option match { some [ Option match { some [ ] none [ 1 ] } ] none [ 2 ] } ] call ;")
    ("[ dup prim:node.case[Option(@Option(Int))] 1 prim:< [ prim:node.get[Option(@Option(Int)),0,0] " ++
      "dup prim:node.case[Option(Int)] 1 prim:< [ prim:node.get[Option(Int),0,0] ] [ drop 1 ] if ] [ drop 2 ] if ] call")
  one (option ++ ": f (forall ρ; ρ w:World^linear o:Option Int -- ρ w:World^linear) Option match { some [ drop ] none [ ] } ;")
    "dup prim:node.case[Option(Int)] 1 prim:< [ prim:node.get[Option(Int),0,0] drop ] [ drop ] if"
  -- An arm sees the locals around the match. What erasure makes of them is
  -- its own matter, so the words need only be accepted.
  for text in
      [ option ++ ": f (forall ρ; ρ o:Option Int k:Int -- ρ n:Int) locals { o k } { o Option match { some [ k prim + ] none [ k ] } } ;",
        option ++ ": f (forall ρ; ρ o:Option Int k:Int -- ρ n:Int) locals { o k } { o Option match { some [ locals { v } { v k prim * v prim + } ] none [ k ] } } ;",
        -- One arm names its payload and the other starts with it.
        "variant Ei { l:Int r:Int } : f (forall ρ; ρ e:Ei -- ρ n:Int) Ei match { l { x } [ x x prim + ] r [ 1 prim + ] } ;",
        -- Alone, a case may begin with `is-`.
        "variant Is { is-a b } : f (forall ρ; ρ i:Is -- ρ b:Bool) Is.is-is-a ;",
        -- Names other languages would reserve.
        ": match (forall ρ; ρ s:Seq Int -- ρ n:Int) prim seq-int.len ; : record (forall ρ; ρ -- ρ n:Int) { 1 } match ; : variant (forall ρ; ρ -- ρ n:Int) record ;",
        "variant Re { match:Int skip } : f (forall ρ; ρ -- ρ r:Re) 1 Re.match ;",
        "record Tx { a:Int } : f (forall ρ; ρ t:Tx -- ρ n:Int) Tx.a ;",
        -- A permutation of the parameters reaches two instances, not many.
        "variant Sw A B { stop turn:Sw B A } : f (forall ρ; ρ s:Sw Int Bool -- ρ) drop ;",
        "vocab inv { record Item { qty:Int } } use inv as i; : f (forall ρ; ρ x:inv.Item -- ρ q:Int) i.Item.qty ;",
        -- A qualified type is an argument like any other, also through an alias.
        "vocab inv { variant Option T { some:T none } record Item { x:Int } record Two { a:Option Item b:Option inv.Item c:Int } } : f (forall ρ; ρ o:inv.Option inv.Item n:Int -- ρ b:Int) drop inv.Option match { some { x } [ x inv.Item.x ] none [ 0 ] } ;",
        "vocab inv { record Pair A B { a:A b:B } record Item { x:Int } } use inv as l; record Box { s:Seq l.Item p:l.Pair Int l.Item n:Int } : f (forall ρ; ρ s:Seq inv.Item p:l.Pair l.Item Int -- ρ) drop drop ;" ] do
    let _ ← programsOf text
  -- A file with only types is a library.
  expectEq (← programsOf item) [] "a file of types"

/-- A declaration of the kernel: its name, and its cases with their fields and
the spelling of each field's type. -/
private abbrev Declared := String × List (String × List (String × String))

private def declared (decls : Firth.Interpreter.Decls) : List Declared :=
  decls.map fun type => (type.name, type.cases.map fun «case» =>
    («case».name, «case».fields.map fun (name, held) => (name, held.render)))

/-- The instances of the types a program uses, in its files, which the kernel
finds well formed together. -/
private def instancesOf (files : List (String × String)) : IO (List (String × List Declared)) :=
  match built files with
  | .ok programs => do
      expectEq (Firth.Interpreter.Decls.fault? (programs.flatMap (·.2.instances))) none "the declarations a program carries"
      pure (programs.map fun (source, program) => (source.path, declared program.instances))
  | .error reports => fail s!"refused: {repr reports}"

private def runInstanceTests : IO Unit := do
  let one (text : String) (expected : List Declared) : IO Unit := do
    expectEq (← instancesOf [("main.firth", text)]) [("main.firth", expected)] text
  let optionOf (name held : String) : Declared := (s!"Option({name})", [("some", [("value", held)]), ("none", [])])
  -- The declaration in `dec.declared-data`, with what it holds.
  one ("variant Tree T { leaf:T node:Seq (Tree T) } : f (forall ρ; ρ t:Tree Int -- ρ) drop ;")
    [("Tree(Int)", [("leaf", [("value", "Int")]), ("node", [("value", "Seq(@Tree(Int))")])])]
  -- A generic word's types are those of its instances, and no more.
  one (option ++ ": wrap (forall ρ T; ρ x:T -- ρ o:Option T) Option.some ; : f (forall ρ; ρ -- ρ) 1 wrap drop \"a\" wrap wrap drop ;")
    [optionOf "Int" "Int", optionOf "Text" "Text", optionOf "@Option(Text)" "@Option(Text)"]
  one (option ++ ": wrap (forall ρ T; ρ x:T -- ρ o:Option T) Option.some ;") []
  one "variant Sw A B { stop:A turn:Sw B A } : f (forall ρ; ρ s:Sw Int Bool -- ρ) drop ;"
    [("Sw(Int,Bool)", [("stop", [("value", "Int")]), ("turn", [("value", "@Sw(Bool,Int)")])]),
     ("Sw(Bool,Int)", [("stop", [("value", "Bool")]), ("turn", [("value", "@Sw(Int,Bool)")])])]
  -- A field of a generic word's parameter that is a sequence of any data.
  let stack (at_ : String) := "record Stack T { items:Seq T } : clear (forall ρ T; ρ s:Stack T -- ρ) Stack.items drop ;" ++
    s!" : f (forall ρ; ρ s:Stack {at_} -- ρ) clear ;"
  one (stack "Text") [("Stack(Text)", [("pack", [("items", "Seq(Text)")])])]
  one (stack "(Seq Int)") [("Stack(Seq(Int))", [("pack", [("items", "Seq(Seq(Int))")])])]
  -- 32 deep is allowed and 33 is not, as the kernel has it.
  let deep (depth : Nat) : String :=
    let type := (List.range (depth - 1)).foldl (fun type _ => s!"Option ({type})") "Option Int"
    option ++ s!": f (forall ρ; ρ o:{type} -- ρ) drop ;"
  match built [("main.firth", deep 32)], built [("main.firth", deep 33)] with
  | .ok _, .error [report] => expectEq report.code "firth.type.type-size" "a type nested too deep"
  | .error reports, _ => fail s!"32 deep was refused: {repr (reports.map (·.code))}"
  | _, _ => fail "33 deep was accepted"

/-! ## Programs that are large -/

/-- Whether `source` is accepted, or its codes, once it is known within
`limit` milliseconds. A check that has not ended by then ends the test. -/
private def within (limit : Nat) (name source : String) : IO (List String) := do
  let task ← IO.asTask (prio := .dedicated) do
    match built [("main.firth", source)] with
    | .ok _ => pure []
    | .error reports => pure (reports.map (·.code))
  let start ← IO.monoMsNow
  while !(← IO.hasFinished task) do
    if (← IO.monoMsNow) - start > limit then
      IO.eprintln s!"{name} takes more than {limit} ms"
      IO.Process.exit 1
    IO.sleep 10
  IO.ofExcept task.get

private def runSizeTests : IO Unit := do
  let f := ": f (forall ρ; ρ -- ρ) ;"
  let lines := "\n".intercalate
  let within_ (limit : Nat) (name source : String) (expected : List String) : IO Unit := do
    expectEq (← within limit name source) expected name
  let each := within_ 5000
  -- Each holds the one before at a pair of its own parameter, so following
  -- them doubles the type each time.
  let doubling (count : Nat) (last : String) : String := lines <|
    ["record Pr A B { a:A b:B }", "record La0 T { x:T }"] ++
    (List.range count).map (fun i => s!"record La{i + 1} T \{ x:La{i} (Pr T T) }") ++ [last]
  each "twenty-four doubling records" (doubling 24 f) []
  each "a doubling record at `Int`" (doubling 24 ": f (forall ρ; ρ x:La24 Int -- ρ) drop ;") ["firth.type.type-size"]
  each "a doubling record that is small enough" (doubling 8 ": f (forall ρ; ρ x:La8 Int -- ρ) drop ;") []
  -- Every order of the parameters is an instance.
  for count in [7, 12] do
    let params := (List.range count).map fun i => s!"A{i}"
    let turned := params.drop 1 ++ params.take 1
    let swapped := (params.take 2).reverse ++ params.drop 2
    each s!"a variant with {count} parameters that go round" (lines
      [s!"variant Pm {" ".intercalate params} \{ stop swp:Pm {" ".intercalate swapped} rot:Pm {" ".intercalate turned} }", f]) []
  -- Here `Pm` has a value only when all its arguments do, seven of fifteen do
  -- not, and there are C(15, 7) = 6435 places for them.
  let params := (List.range 15).map fun i => s!"A{i}"
  let around (names : List String) := " ".intercalate (names.drop 1 ++ names.take 1)
  let swap (names : List String) := " ".intercalate ((names.take 2).reverse ++ names.drop 2)
  each "too many questions about which types have a value" (lines
    ["record Inn { f:Int }", s!"record Al {" ".intercalate params} \{ {" ".intercalate (params.map fun name => s!"f{name}:{name}")} }",
      s!"record Lp \{ p:Pm {" ".intercalate (List.replicate 7 "Lp" ++ List.replicate 8 "Int")} }",
      s!"variant Pm {" ".intercalate params} \{ stop:Al {" ".intercalate params} swp:Pm {swap params} rot:Pm {around params} }", f]) ["firth.type.recursion-limit"]
  -- The declaration that takes the steps is named, not the first of the file.
  let turning := (List.range 12).map fun i => s!"A{i}"
  let asks := s!"record Rec \{ go:Cy {" ".intercalate (List.replicate 6 "Rec" ++ List.replicate 6 "Int")} }"
  let costly := [s!"variant Cy {" ".intercalate turning} \{ stop:Al {" ".intercalate turning} swp:Cy {swap turning} rot:Cy {around turning} mix:Cy {" ".intercalate ("A0" :: "A0" :: turning.drop 2)} }",
      s!"record Al {" ".intercalate turning} \{ {" ".intercalate (turning.map fun name => s!"f{name}:{name}")} }"]
  let blamed (files : List (String × String)) (name : String) : IO Unit := do
    match built files with
    | .error reports =>
        let found := reports.map fun report => (report.file, report.code, report.text)
        expectEq found [("main.firth", "firth.type.recursion-limit", name)] "the costly declaration"
    | .ok _ => fail "a costly declaration was accepted"
  blamed [("main.firth", lines (["record Inn { f:Int }", asks] ++ costly ++ [f]))] "Cy"
  -- An imported one, through the declaration of this file that leads to it.
  let library := lines (["export Cy Al;"] ++ costly)
  expectEq (built [("lib.firth", library)]).isOk true "the costly declaration alone"
  blamed [("main.firth", lines ["import \"lib.firth\";", "record Inn { f:Int }", asks, f]), ("lib.firth", library)] "Rec"
  for order in [id, List.reverse] do
    each "a chain of 200 records" (lines (order ((List.range 200).map fun i =>
      s!"record Rx{i} \{ x:{if i == 0 then "Int" else s!"Rx{i - 1}"} }") ++ [f])) []
  each "a ring of 200 records" (lines ((List.range 200).map (fun i => s!"record Rx{i} \{ x:Rx{(i + 1) % 200} }") ++ [f]))
    (List.replicate 200 "firth.type.uninhabited-type")
  -- A long name counts for more, so that no instance's name passes what the
  -- kernel takes: 65,536 bytes. The type here has 511 records and 512 `Int`s.
  let named (bytes : Nat) : String :=
    let name := "P" ++ String.ofList (List.replicate (bytes - 1) 'p')
    s!"record {name} A B \{ first:A second:B }\n: f (forall ρ; ρ -- ρ) 1 {(packs 9).replace "Pair" name} drop ;"
  let longest ← instancesOf [("main.firth", named 60)]
  let bytes := (longest.flatMap (·.2.map (·.1.utf8ByteSize))).foldl max 0
  unless 30000 < bytes && bytes ≤ 65536 do fail s!"the longest name has {bytes} bytes"
  each "names of 61 bytes" (named 61) ["firth.type.type-size"]
  let letters (count : Nat) := String.ofList (List.replicate count 'a')
  each "a field's name of 65,536 bytes" s!"record Re \{ {letters 65536}:Int }\n{f}" []
  each "a field's name of 65,537 bytes" s!"record Re \{ {letters 65537}:Int }\n{f}" ["firth.type.name-too-long"]
  each "a case's name of 65,537 bytes" s!"variant Va \{ {letters 65537} b }\n{f}" ["firth.type.name-too-long"]
  each "a type's name of 65,537 bytes" s!"record R{letters 65536} \{ a:Int }\n{f}" ["firth.type.name-too-long"]
  let calls (count : Nat) : String := lines
    ["record Pair A B { a:A b:B }", ": p (forall ρ T; ρ x:T -- ρ o:Pair T T) locals { x } { x x Pair.pack } ;",
      s!": g (forall ρ; ρ -- ρ) 1 {" ".intercalate (List.replicate count "p")} drop ;"]
  each "eight doubling calls" (calls 8) []
  each "forty doubling calls" (calls 40) ["firth.type.type-size"]
  -- Each quotation multiplies the size of what it is given by 128, and only
  -- the call says what that is.
  let inside (levels packed : Nat) (effect : String) : String :=
    let body := (List.range (levels - 1)).foldl (fun body _ => s!"{packs packed} dup [ {body} ] call drop") s!"{packs packed} drop"
    pairs ++ s!": f ({effect}) {body} ;"
  each "types that grow in one quotation" (inside 2 4 "forall ρ; ρ n:Int -- ρ") []
  for (levels, packed) in [(3, 7), (4, 7), (5, 4), (12, 7)] do
    each s!"types that grow in {levels} quotations" (inside levels packed "forall ρ; ρ n:Int -- ρ") ["firth.type.type-size"]
    each s!"types that grow in {levels} quotations of a generic word" (inside levels packed "forall ρ T; ρ n:T -- ρ") ["firth.type.type-size"]
  let nested (depth : Nat) : String :=
    let type := (List.range (depth - 1)).foldl (fun type _ => s!"Option ({type})") "Option Int"
    option ++ s!"record Dp \{ x:{type} y:Int }\n{f}"
  -- A match halves its cases, so its depth and what `locals` capture at each
  -- level grow with the logarithm of their number.
  let matched (count : Nat) (names : List String) : String :=
    let arms := " ".intercalate ((List.range count).map fun index =>
      s!"c{index} [ {" ".intercalate names} {" ".intercalate (names.drop 1 |>.map fun _ => "prim +")} {index}{if names.isEmpty then "" else " prim +"} ]")
    let on := s!"Op match \{ {arms} }"
    s!"variant Op \{ {" ".intercalate ((List.range count).map (s!"c{·}"))} }\n: f (forall ρ; ρ {" ".intercalate (names.map (s!"{·}:Int"))} op:Op -- ρ n:Int) " ++
      (if names.isEmpty then on else s!"locals \{ {" ".intercalate names} op } \{ op {on} }") ++ " ;"
  -- A body that takes values from the stack is erased with more and more of
  -- them until it has enough, and each match and quotation is inside others.
  let takes (count values : Nat) : String :=
    let arms := " ".intercalate ((List.range count).map fun index =>
      s!"c{index} [ {" ".intercalate (List.replicate (values - 1) "prim +")} {index} prim + ]")
    s!"variant Op \{ {" ".intercalate ((List.range count).map (s!"c{·}"))} }\n" ++
      s!": f (forall ρ; ρ {" ".intercalate ((List.range values).map (s!"n{·}:Int"))} op:Op -- ρ n:Int) Op match \{ {arms} } ;"
  within_ 2000 "a match on 64 cases whose arms take 4 values" (takes 64 4) []
  let eight := " ".intercalate ((List.range 8).map (s!"c{·}"))
  let inEachOther (levels : Nat) : String :=
    let body := (List.range levels).foldl (init := "") fun body level =>
      let arms := " ".intercalate ((List.range 8).map fun index =>
        s!"c{index} [ {if index == 3 && level > 0 then body else String.join (List.replicate level "drop ") ++ toString index} ]")
      s!"Op match \{ {arms} }"
    s!"variant Op \{ {eight} }\n: f (forall ρ; ρ {" ".intercalate ((List.range levels).map (s!"o{·}:Op"))} -- ρ n:Int) {body} ;"
  within_ 2000 "four matches on 8 cases inside each other" (inEachOther 4) []
  let around (levels : Nat) (body : String) : String := (List.range levels).foldl (fun body _ => s!"[ {body} ] call") body
  let chosen := "Option match { some { x } [ x ] none [ 0 ] }"
  within_ 2000 "a match under 31 quotations" (option ++ s!": f (forall ρ; ρ o:Option Int -- ρ n:Int) {around 31 chosen} ;") []
  within_ 2000 "a match under 32 quotations" (option ++ s!": f (forall ρ; ρ o:Option Int -- ρ n:Int) {around 32 chosen} ;") ["firth.type.match-nesting"]
  within_ 2000 "a drop under 60 quotations" s!": f (forall ρ; ρ o:Int -- ρ n:Int) {around 60 "drop 1"} ;" []
  within_ 2000 "a word that takes too much under 60 quotations" s!": f (forall ρ; ρ o:Int -- ρ n:Int) {around 60 "drop drop 1"} ;" ["firth.type.quotation-input-mismatch"]
  each "a match on 100 cases" (matched 100 []) []
  each "a match on 100 cases with 4 locals" (matched 100 ["va", "vb", "vc", "vd"]) []
  -- Finding which arm is wrong checks each of them.
  each "a match on 100 cases with a wrong arm" ((matched 100 ["va", "vb", "vc", "vd"]).replace "prim + 70 prim +" "prim + 70 prim <")
    ["firth.type.match-arm-mismatch"]
  -- Nothing inside a match may be deeper than the compiler takes it.
  expectEq maxQuotationNesting Firth.Compiler.Target.maxNesting "the deepest nesting"
  let inside (depth : Nat) : String :=
    let body := (List.range (depth - 1)).foldl (fun body _ => s!"[ {body} ] call") "1"
    option ++ s!": f (forall ρ; ρ o:Option Int -- ρ n:Int) Option match \{ some [ drop {body} ] none [ 0 ] } ;"
  each "quotations 32 deep in a match" (inside 32) []
  each "quotations 33 deep in a match" (inside 33) ["firth.type.match-nesting"]
  each "a field nested 32 deep" (nested 32) []
  each "a field nested 33 deep" (nested 33) ["firth.type.type-size"]

/-- Which types have no value, where that depends on the arguments. -/
private def runInhabitedTests : IO Unit := do
  let none_ (source : String) (expected : List String) : IO Unit := do
    let found := match built [("main.firth", source)] with
      | .ok _ => []
      | .error reports => reports.map fun report => if report.code == "firth.type.uninhabited-type" then report.text else report.code
    expectEq found expected s!"the types without a value in {source}"
  none_ "record Pair A B { a:A b:B } record Lp { p:Pair Lp Int }" ["Lp"]
  none_ "variant Opt T { some:T none } record Lp { p:Opt Lp }" []
  none_ "variant Ei A B { l:A r:B } record Lp { p:Ei Lp Int }" []
  none_ "variant Ei A B { l:A r:B } record Lp { p:Ei Lp Lp }" ["Lp"]
  none_ "variant Pm A B C { stop:A swp:Pm B A C rot:Pm B C A } record Lp { p:Pm Lp Lp Int } record Mp { p:Pm Mp Mp Mp }" ["Mp"]
  none_ "record Aa { x:Bb } variant Bb { a:Cc b:Aa } record Cc { x:Seq Aa y:Dd } record Dd { x:Int }" []
  none_ "record Aa { x:Bb } variant Bb { a:Cc b:Aa } record Cc { x:Aa y:Dd } record Dd { x:Int }" ["Aa", "Bb", "Cc"]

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
      expectEq ((programs.map fun (source, program) => (source.path, declared program.instances)))
        [("a.firth", [("Item", [("pack", [("qty", "Int")])])]),
         ("b.firth", [("Batch", [("pack", [("items", "Seq(@Item)"), ("last", "@Item")])])]),
         ("main.firth", [])] "instances of three files"
      expectEq (((programs.map (·.2)).flatMap (·.words)).filterMap fun word =>
          if word.name == "f" then some (programText (toProgram word.program)) else none)
        ["prim:node.get[Batch,0,1] prim:node.get[Item,0,0]"] "a type two files away"
  let refused (files : List (String × String)) (expected : String × String × String) (says : String) : IO Unit := do
    -- An importer of a file with errors says only that.
    match (built files).mapError (·.filter (·.code != "firth.name.import-failed")) with
    | .error [report] =>
        expectEq (report.file, report.code, report.text) expected s!"refusal of {repr files}"
        if !contains (report.message ++ report.hint) says then fail s!"does not say {says}: {report.message} {report.hint}"
    | .error reports => fail s!"several reports: {repr reports}"
    | .ok _ => fail s!"accepted: {repr files}"
  -- A file that does no more than pass a type on.
  let passed := ("b.firth", "import \"a.firth\";\nexport Item;\n")
  match built [("main.firth", "import \"b.firth\";\n: f (forall ρ; ρ i:Item -- ρ n:Int) Item.qty ;\n"), a, passed] with
  | .ok _ => pure ()
  | .error reports => fail s!"a file that only passes a type on was refused: {repr reports}"
  match built [("main.firth", "import \"a.firth\";\n"), a] with
  | .error [report] => expectEq report.code "firth.elaboration.empty-program" "a file with one import"
  | _ => fail "a file that says nothing was accepted"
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
  refused [("main.firth", "import \"a.firth\";\nimport \"d.firth\";\n: f (forall ρ; ρ -- ρ) ;\n"), a, ("d.firth", "export Item;\nrecord Item { x:Int }\n")]
    ("main.firth", "firth.name.duplicate-canonical", "import \"d.firth\"") "`a.firth` and `d.firth`"
  -- Unless each keeps it to itself: a type of its own for each file, also as the
  -- argument of one generic type and of one generic word.
  let pairs (path field : String) := (path, s!"import \"box.firth\";\nexport {field}s;\nrecord Pair \{ {field}:Int }\n: {field}s (forall ρ; ρ -- ρ b:Box Pair) 1 Pair.pack Box.pack keep ;\n")
  let box := ("box.firth", "export Box keep;\nrecord Box T { held:T }\n: keep (forall ρ T; ρ x:T -- ρ x:T) ;\n")
  let shared := ("main.firth", "import \"box.firth\";\nimport \"a.firth\";\nimport \"b.firth\";\nrecord Pair { mine:Bool }\n: f (forall ρ; ρ -- ρ) xs drop ys drop true Pair.pack Box.pack keep drop ;\n")
  expectEq (← instancesOf [shared, box, pairs "a.firth" "x", pairs "b.firth" "y"])
    [("box.firth", [("Box(@Pair..a)", [("pack", [("held", "@Pair..a")])]), ("Box(@Pair..b)", [("pack", [("held", "@Pair..b")])]),
       ("Box(@Pair)", [("pack", [("held", "@Pair")])])]),
     ("a.firth", [("Pair..a", [("pack", [("x", "Int")])])]), ("b.firth", [("Pair..b", [("pack", [("y", "Int")])])]),
     ("main.firth", [("Pair", [("pack", [("mine", "Bool")])])])] "three types of one name"
  -- One does not pass for another, and the report says whose it is.
  refused [("main.firth", "import \"box.firth\";\nimport \"a.firth\";\nrecord Pair { mine:Bool }\n: f (forall ρ; ρ -- ρ b:Box Pair) xs ;\n"), box, pairs "a.firth" "x"]
    ("main.firth", "firth.type.declared-effect-mismatch", "(forall ρ; ρ -- ρ b:Box Pair)") "Box Pair@a.firth"
  -- A type two files away that this file cannot name does not take its name either.
  let apart := ("main.firth", "import \"b.firth\";\nrecord Item { mine:Bool }\n: f (forall ρ; ρ b:Batch -- ρ b:Batch i:Item) Batch.unpack Batch.pack true Item.pack ;\n")
  match built [apart, a, closed] with
  | .ok programs =>
      expectEq ((programs.map fun (source, program) => (source.path, declared program.instances)))
        [("a.firth", [("Item", [("pack", [("qty", "Int")])])]),
         ("b.firth", [("Batch", [("pack", [("items", "Seq(@Item)"), ("last", "@Item")])])]),
         ("main.firth", [("Item..!", [("pack", [("mine", "Bool")])])])] "a type of the name of one that is only held"
  | .error reports => fail s!"a type of the name of one that is only held was refused: {repr reports}"
  refused [("main.firth", apart.2.replace "true Item.pack" "dup Batch.last"), a, closed]
    ("main.firth", "firth.type.declared-effect-mismatch", "(forall ρ; ρ b:Batch -- ρ b:Batch i:Item)") "Item@a.firth"
  -- An alias does not reach a type that its file keeps to itself.
  let hidden := ("a.firth", "export mk;\nvocab inv { record Item { qty:Int } }\n: mk (forall ρ; ρ -- ρ i:inv.Item) 1 inv.Item.pack ;\n")
  let aliased (rest : String) := ("main.firth", "import \"a.firth\";\nvocab mine { : w (forall ρ; ρ -- ρ) ; }\nuse mine as inv;\n" ++ rest)
  refused [aliased ": f (forall ρ; ρ i:inv.Item -- ρ i:inv.Item) ;\n", hidden]
    ("main.firth", "firth.type.unknown-type", "inv.Item") "`mine.Item`"
  refused [aliased "record Rec { i:inv.Item }\n", hidden] ("main.firth", "firth.type.unknown-type", "inv.Item") "`mine.Item`"
  -- A type two files away that neither file exports: which one declares it,
  -- and following the hint, what is still missing.
  let far := ("a.firth", "export w;\nrecord Item { q:Int }\n: w (forall ρ; ρ -- ρ i:Item) 1 Item.pack ;\n")
  let near (names : String) := ("b.firth", s!"import \"a.firth\";\nexport {names};\n: v (forall ρ; ρ -- ρ i:Item) w ;\n".replace "i:Item) w" "n:Int) w drop 1")
  let user := ("main.firth", "import \"b.firth\";\n: f (forall ρ; ρ i:Item -- ρ) drop ;\n")
  refused [user, far, near "v"] ("main.firth", "firth.name.not-exported", "Item") "is declared in `a.firth`"
  refused [user, far, near "v"] ("main.firth", "firth.name.not-exported", "Item") "`export Item;` in `b.firth`"
  refused [user, far, near "v Item"] ("b.firth", "firth.name.not-exported", "Item") "`export Item;`"
  match built [user, ("a.firth", far.2.replace "export w;" "export w Item;"), near "v Item"] with
  | .ok _ => pure ()
  | .error reports => fail s!"a type exported twice was refused: {repr reports}"
  -- A vocabulary with nothing exported.
  refused [("main.firth", "import \"a.firth\";\nuse inv;\n: f (forall ρ; ρ i:Item -- ρ i:Item) ;\n"), hidden]
    ("main.firth", "firth.name.not-exported", "use inv;") "`export inv.Item;` in `a.firth`"
  match built [("main.firth", "import \"a.firth\";\nuse inv;\n: f (forall ρ; ρ i:Item -- ρ i:Item) ;\n"), ("a.firth", hidden.2.replace "export mk;" "export mk inv.Item;")] with
  | .ok _ => pure ()
  | .error reports => fail s!"an exported vocabulary was refused: {repr reports}"
  refused [("main.firth", "import \"a.firth\";\nuse inv;\n: f (forall ρ; ρ i:Item -- ρ) drop ;\n"),
      ("a.firth", "export inv.mk;\nvocab inv { record Item { qty:Int } : mk (forall ρ; ρ -- ρ i:Item) 1 Item.pack ; }\n")]
    ("main.firth", "firth.name.not-exported", "Item") "`export inv.Item;`"
  -- A match on an imported generic variant, at a type of this file.
  let library := ("lib.firth", "export Option;\n" ++ option)
  expectEq (← instancesOf [("main.firth", "import \"lib.firth\";\nrecord Mine { x:Int }\n: f (forall ρ; ρ o:Option Mine -- ρ n:Int) Option match { some [ Mine.x ] none [ 0 ] } ;\n"), library])
    [("lib.firth", [("Option(@Mine)", [("some", [("value", "@Mine")]), ("none", [])])]),
     ("main.firth", [("Mine", [("pack", [("x", "Int")])])])] "a library type at a type of its importer"

/-! ## The last check -/

/-- `program` with every primitive's key given to `rename`. -/
private partial def renamed (rename : String → String) (program : KernelProgram) : KernelProgram :=
  program.map fun item => match item.atom with
    | .prim key =>
        let name := rename key.render
        { item with atom := .prim ((Firth.Interpreter.PrimKey.parse name).getD (.named name)) }
    | .quotation _ => locatedQuotation item.span (renamed rename item.children)
    | _ => item

/-- `program` with the two quotations given to each `if` changed over. -/
private partial def swappedArms : KernelProgram → KernelProgram
  | first :: second :: last :: rest =>
      if last.atom == .ifThenElse then second :: first :: last :: swappedArms rest
      else first :: swappedArms (second :: last :: rest)
  | program => program

/-- The program of `text` made again from its checked words, without what they
say they need of their variables: the code it is refused with, if it is. -/
private def withoutNeeds (text : String) : IO (Option String) :=
  match elaborateWith config text with
  | .failure errors => fail s!"refused before its instances: {repr errors}"
  | .success program =>
      let program := { program with words := program.words.map fun word => { word with needs := [] } }
      match monomorphise config.typingEnv [({ path := "main.firth", text }, program)] with
      | .ok _ => pure none
      | .error reports => pure (reports.head?.map fun (_, report) => match report with
          | .stackEffect diagnostic => diagnostic.code
          | _ => "?")

/-- An instance is held to what its own calls may be given even when nothing
was recorded for its callers. -/
private def runBackstopTests : IO Unit := do
  for text in [holds ++ two ++ atWorld "two" "a:World^linear b:World^linear",
      holds ++ two ++ ": out (forall ρ V; ρ v:V -- ρ a:V b:V) two ;\n" ++ atWorld "out" "a:World^linear b:World^linear"] do
    expectEq (← withoutNeeds text) (some "firth.internal.instance-recheck") s!"the world in a record: {text}"
  expectEq (← withoutNeeds (holds ++ two ++ ": f (forall ρ; ρ -- ρ a:Int b:Int) 1 two ;")) none "an integer in a record"

/-- The check `monomorphise` makes of a lowered word, on planted lowerings: a
field index, arms and a type argument that are wrong. -/
private def runRecheckTests : IO Unit := do
  let accepts (text : String) (change : KernelProgram → KernelProgram) : IO Bool := do
    match built [("main.firth", text)] with
    | .ok [(_, program)] =>
        let some word := program.words.head? | fail "no word"
        let env : Env := { Elaborate.gammaTyping with
          primitive := fun name => (keyScheme? program.instances name).orElse fun _ => Elaborate.gammaTyping.primitive name }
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

/-- A clash with a generated name is reported at the member the name comes from,
by the words its kind of type generates. -/
private def runOperationSpanTests : IO Unit := do
  -- `declaration`, the operation and the column of the member it comes from.
  forEach [
      ("variant Vee { a update-a }", "update-a", 17), ("variant Vee { a set-a }", "set-a", 17),
      ("variant Vee { a b }", "is-a", 15), ("variant Vee { a b }", "b", 17),
      ("record Vee { a:Int is-a:Int }", "is-a", 20), ("record Vee { b:Int a:Int }", "a", 20),
      ("record Vee { b:Int a:Int }", "set-a", 20), ("record Vee { b:Int a:Int }", "update-a", 20),
      ("record Vee { a:Int }", "pack", 8),
      -- Two members give the name: the one that has it.
      ("record Vee { a:Int set-a:Int }", "set-a", 20), ("record Vee { set-a:Int a:Int }", "set-a", 14),
      ("record Vee { a:Int update-a:Int }", "update-a", 20), ("variant Vee { a is-a }", "is-a", 17),
      ("variant Vee { is-a a }", "is-a", 15)] fun (declaration, operation, column) => do
    let file ← match parse declaration with
      | .success file => pure file
      | .failure error => fail s!"{declaration}: {repr error}"
    let found := (typeKeys file.declarations).filterMap fun (key, span) =>
      if key == s!"Vee.{operation}" then some span.start.column else none
    unless found == [column] do fail s!"{declaration}: {operation} is at {found}, expected {column}"

def main : IO Unit := do
  forEach [runRefusalTests, runEditTests, runLoweringTests, runInstanceTests, runSizeTests,
    runInhabitedTests, runOperationSpanTests, runImportTests, runRecheckTests, runBackstopTests] id
  IO.println "record, variant and match tests passed"
