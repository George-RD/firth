import elaborator.Firth.Parser

open Firth.Elaborator

private def fail (message : String) : IO Unit := throw <| IO.userError message

private def success (source : String) : IO SourceFile :=
  match parse source with
  | .success file => pure file
  | .failure errors => do
      IO.println (repr errors)
      throw (IO.userError s!"expected success: {source}")

private def failureCode (source : String) : Option String :=
  match parse source with
  | .success _ => none
  | .failure (error :: _) => some error.code
  | .failure [] => none

private def expectFailure (source code : String) : IO Unit :=
  if failureCode source == some code then pure () else fail s!"expected {code} for {source}"

private def expectEq [BEq α] (actual expected : α) (message : String) : IO Unit :=
  if actual == expected then pure () else fail message

private def expectEofFailure (source code : String) (position : Position) : IO Unit :=
  match parse source with
  | .failure [error] => do
      expectEq error.code code "EOF failure code"
      expectEq error.primary (Span.mk position position) "EOF failure span"
  | _ => fail s!"expected one EOF failure for {source}"

private def expectSpanFailure (source code : String) (start stop : Nat) : IO Unit :=
  match parse source with
  | .failure [error] => do
      expectEq error.code code s!"lex failure code for {source}"
      expectEq error.primary.start.offset start s!"lex failure start for {source}: {repr error.primary}"
      expectEq error.primary.stop.offset stop s!"lex failure stop for {source}: {repr error.primary}"
      expectEq error.primary.start.line 1 "lex failure start line"
      expectEq error.primary.start.column (start + 1) "lex failure start column"
      expectEq error.primary.stop.line 1 "lex failure stop line"
      expectEq error.primary.stop.column (stop + 1) "lex failure stop column"
      if start == stop then fail "lex failure span must be non-zero" else pure ()
  | _ => fail s!"expected one span failure for {source}"

/-- Every syntax error of a source, by code, line and column. -/
private def errorsOf (source : String) : List (String × Nat × Nat) :=
  match parse source with
  | .success _ => []
  | .failure found =>
      found.map fun error => (error.code, error.primary.start.line, error.primary.start.column)

private def expectErrors (source : String) (errors : List (String × Nat × Nat)) : IO Unit := do
  if errors.isEmpty then fail s!"no errors are expected for {source}"
  let found := errorsOf source
  expectEq found errors s!"errors for {source}: {repr found}"

/-- Code and byte offsets only, for sources whose columns are not offsets. -/
private def expectOffsets (source code : String) (start stop : Nat) : IO Unit :=
  match parse source with
  | .failure [error] => do
      expectEq error.code code s!"code for {source}"
      expectEq (error.primary.start.offset, error.primary.stop.offset) (start, stop) s!"span for {source}: {repr error.primary}"
  | _ => fail s!"expected one failure for {source}"

private def expectEofExpected (source what : String) : IO Unit :=
  match parse source with
  | .failure [error] => do
      expectEq error.code "firth.syntax.unexpected-eof" s!"EOF code for {source}"
      expectEq error.expected (some what) s!"EOF expected for {source}"
  | _ => fail s!"expected one EOF failure for {source}"

private def expectEarlyEndNoFix (source : String) (start stop : Nat) : IO Unit :=
  match parse source with
  | .failure [error] => do
      expectEq error.code "firth.syntax.definition-ended-early" s!"early-end code for {source}"
      expectEq (error.primary.start.offset, error.primary.stop.offset) (start, stop) s!"early-end span for {source}"
      expectEq (error.closedBy.map fun (_, _, f) => f) none s!"early-end hint for {source}"
  | _ => fail s!"expected one early-end failure for {source}"

private def expectWordBoundary (source : String) (inputCount outputCount : Nat) : IO Unit :=
  match parse source with
  | .success { declarations := [.word word], .. } => do
      expectEq word.span.start.offset 0 "worked example word start"
      expectEq word.span.stop.offset source.toUTF8.size "worked example word stop"
      expectEq word.effect.input.length inputCount "worked example input shape"
      expectEq word.effect.output.length outputCount "worked example output shape"
  | _ => fail "expected one worked example word"

private def stackItemShape : StackItem → String
  | .row name _ => "row:" ++ name
  | .value name type _ =>
      name ++ ":" ++ type.name ++ match type.usage with | .many => "^many" | .linear => "^linear"

private def expectEffectShape (source : String) (rows : List String) (input output : List String) : IO Unit :=
  match parse source with
  | .success { declarations := [.word word], .. } => do
      expectEq (word.effect.rowBinders.map (·.name)) ["ρ"] "worked example row binders"
      expectEq word.effect.rows rows "worked example rows"
      expectEq (word.effect.input.map stackItemShape) input "worked example input entries"
      expectEq (word.effect.output.map stackItemShape) output "worked example output entries"
      if word.effect.span.start.offset >= word.effect.span.stop.offset then fail "worked example effect span" else pure ()
  | _ => fail "expected worked example effect"

/-- After an error in a body whose end is certain the next declaration is read,
and after any other error none is. -/
private def runRecoveryTests : IO Unit := do
  -- The last error is where the parser stops: in a stack effect.
  expectErrors ": f ( -- r:Int ) [ 1 ;\n: g ( -- r:Int ) 1 } ;\n: h ( -- r:Int ) 1 ;\n: k ( -- r:Int 1 ;"
    [("firth.syntax.definition-ended-early", 1, 22), ("firth.syntax.invalid-item", 2, 20),
      ("firth.syntax.unexpected-eof", 4, 19)]
  -- Inside a vocabulary, whose `}` comes straight after the last word's `;`, and after it.
  expectErrors "vocab v {\n  : f ( -- r:Int ) [ 1 ;\n  : g ( -- r:Int ) 1 ] ;\n}\n: h ( -- r:Int ) 1 ] ;"
    [("firth.syntax.definition-ended-early", 2, 24), ("firth.syntax.invalid-item", 3, 22),
      ("firth.syntax.invalid-item", 5, 20)]
  -- Every declaration that may follow a word starts one.
  for next in ["record Ab { x:Int }", "variant Ab { x y }", "use f;", "vocab v { }", "export f;", ": h ( -- r:Int ) 2 ;"] do
    expectErrors s!": f ( -- r:Int ) 1 ] ;\n{next}\n: g ( -- r:Int ) 1 ] ;"
      [("firth.syntax.invalid-item", 1, 20), ("firth.syntax.invalid-item", 3, 20)]
  -- An `import` cannot follow one, nor can what has its place in no vocabulary.
  for (before, next, after) in [("", "import \"x.firth\";", ""), ("", "import x;", ""), ("vocab v { ", "vocab w { }", "}"), ("vocab v { ", "export f;", "}"),
      -- No single `;`, or something between it and the next declaration.
      ("", ";", ""), ("", "] ;", ""), ("", "2 ;", ""), ("", "}", ""), ("", "f ( -- r:Int ) 1 ;", ""), ("", "fn f ( -- r:Int ) 1 ;", ""),
      ("", "record", ""), ("", ": ( -- r:Int ) 1 ;", "")] do
    let source := s!"{before}: f ( -- r:Int ) 1 ] ;\n{next}\n: g ( -- r:Int ) 1 ] ;{after}"
    expectErrors source [("firth.syntax.invalid-item", 1, before.length + 20)]
  -- A word with no `;`, or with a part of another declaration before it.
  for (body, next) in [("] ", ": g ( -- r:Int ) 2 ;"), ("] ", "record Ab { x:Int } : g ( -- r:Int ) 1 ;"), ("] ", "use v as w;"),
      ("] ", ": g 2 ;"), ("] ", "export f;"), ("] ", "record Ab { x };"), ("] ", "variant Ab A { x } ;"), ("] ", "record ab { x };"), ("] ", "g ( -- ) ;"), ("] vocab ; ", ": g ( -- r:Int ) 2 ;")] do
    expectErrors s!": f ( -- r:Int ) 1 {body}\n{next}\n: h ( -- r:Int ) 1 ] ;" [("firth.syntax.invalid-item", 1, 20)]
  -- `record` as the name of a local, which starts no declaration.
  for body in ["record Pt.x", "record locals { x } { x }", "record Opt match { a [ 1 ] }", "record"] do
    expectErrors s!": f ( -- r:Int ) [ {body} } ;\n: h ( -- r:Int ) 1 ] ;"
      [("firth.syntax.invalid-item", 1, 21 + body.length), ("firth.syntax.invalid-item", 2, 20)]
  -- The error of a file with vocabularies that do not close as they should.
  expectErrors "vocab v {\n  : f ( -- r:Int ) [ 1 ; ] }\n}\n: h ( -- r:Int ) 1 ] ;"
    [("firth.syntax.definition-ended-early", 2, 24)]
  expectErrors "vocab v {\n  : f ( -- r:Int ) [ 1 ; }\n  : h ( -- r:Int ) 1 ;\n}"
    [("firth.syntax.definition-ended-early", 2, 24)]
  expectErrors "vocab v {\n  : f ( -- r:Int ) [ 1 ;\n: h ( -- r:Int ) 1 ] ;"
    [("firth.syntax.definition-ended-early", 2, 24)]
  -- What is no error of a body.
  expectErrors "record Ab { x }\n: f ( -- r:Int ) 1 ] ;" [("firth.syntax.field-without-type", 1, 13)]
  expectErrors "record Ab { x:Int };\n: f ( -- r:Int ) 1 } ;" [("firth.syntax.invalid-declaration", 1, 20)]
  expectErrors "import x;\nimport \"y.firth\";\n: f ( -- r:Int ) 1 ] ;" [("firth.syntax.unexpected-token", 1, 8)]
  expectErrors ": f ( -- r:Int ) 1 ;\nimport \"x.firth\";\nimport \"y.firth\";" [("firth.syntax.misplaced-import", 2, 1)]
  expectErrors ": f ( -- r:Int ) 1\n: g ( -- r:Int ) 2 ;" [("firth.syntax.invalid-item", 2, 1)]
  -- A name with a `_`: the words before it have their reports, and those after it none.
  expectErrors ": a_b ( -- r:Int ) 1 ;\n: f ( -- r:Int ) a_b ;\n: g ( -- r:Int ) c_d ;"
    [("firth.syntax.underscore-in-name", 1, 3)]
  expectErrors ": f ( -- r:Int ) 1 ] ;\n: g ( -- r:Int ) c_d ;\n: h ( -- r:Int ) 1 ] ;"
    [("firth.syntax.invalid-item", 1, 20), ("firth.syntax.underscore-in-name", 2, 18)]
  -- A lexical error likewise. What is before it is no end of the file.
  expectErrors ": f ( -- r:Int ) 1 ] ;\n: g ( -- r:Int ) 1 ] ;\n$ : h ( -- r:Int ) 1 ] ;"
    [("firth.syntax.invalid-item", 1, 20), ("firth.syntax.invalid-item", 2, 20)]
  -- The `:` of a label starts no definition, and a word of the language that
  -- is used as a name starts no declaration.
  expectErrors ": f (xs : Seq (Seq Int) -- ys : Seq (Seq Int)) } ;\n: g (x:Int -- y:Int) 1 prim + } ;"
    [("firth.syntax.invalid-item", 1, 48), ("firth.syntax.invalid-item", 2, 31)]
  for (source, error) in [
      (": f (xs:Seq Text -- ys: :Seq (Seq Int)) xs ;", ("firth.syntax.expected-name", 1, 25)),
      ("record Box { a:Int^zz xs : Seq (Seq Int) }", ("firth.syntax.invalid-usage", 1, 20)),
      (": f (n:Int -- y:Int)\n  dup locals { export n } {\n    export n prim +\n  };", ("firth.syntax.invalid-name", 2, 16))] do
    expectErrors (source ++ "\n: g (x:Int -- y:Int) 1 prim + } ;") [error]
  expectErrors ": f (n:Int -- y:Int) [\n   import 7 ] call;" [("firth.syntax.invalid-name", 2, 4)]
  -- What is compared is refused when an error is missing, is one too many or
  -- is a column off.
  let two := ": f ( -- r:Int ) [ 1 ;\n: g ( -- r:Int ) 1 } ;"
  let first := ("firth.syntax.definition-ended-early", 1, 22)
  for wrong in [[("firth.syntax.invalid-item", 2, 20)], [first], [first, ("firth.syntax.invalid-item", 2, 21)],
      [first, ("firth.syntax.invalid-item", 2, 20), ("firth.syntax.invalid-item", 2, 20)]] do
    if (← (expectErrors two wrong).toBaseIO) matches .ok _ then
      fail s!"wrong errors were taken for those of {two}: {repr wrong}"
  -- Whether the words that did parse can be checked: not after an error elsewhere.
  let known (source : String) : Bool := (parseEach source).file.isSome
  expectEq (known ": f ( -- r:Int ) 1 ] ;") true "a word that did not parse is still known"
  expectEq (known "record Ab { x }\n: f ( -- r:Int ) 1 ;") false "a type that did not parse is not"
  expectEq (known ": 1f ( -- r:Int ) 1 ;") false "nor is a word whose name is none"
  for source in ["use ;", "import x;", "fn f ( -- r:Int ) 1 ;", "drop ;", "vocab v { vocab w { } }"] do
    expectEq (known (source ++ "\n: g ( -- r:Int ) 1 ;")) false s!"what a file declares after {source}"

/-- A word with a closing bracket of every kind and place. -/
private def bracketed : String := ": blend
  (forall ρ; ρ xs:Seq Int i:Int low:Int high:Int -- ρ n:Int)
  locals { xs i low high }
  { i xs prim seq.len prim >=
    [ 0 ]
    [ xs i prim seq.at locals { x }
      { x low prim <
        [ low ]
        [ x high prim >
          [ high ]
          [ x 2 prim = [ 5 ] [ x ] if ] if ] if
        locals { own }
        { own xs i 1 prim + low high blend prim + } } ] if };"

/-- Each closing bracket of `bracketed` left out, written twice and exchanged:
one of the changes that close every bracket gives back the word as it was. -/
private def runRepairTests : IO Unit := do
  let chars := bracketed.toList
  -- The tokens after `;`, or a bracket, that keeps the word from being read.
  let bodyOf (source : String) : IO (List TokenKind) := do
    match (parseEach source).words with
    | [word] => pure (word.body.map (·.kind))
    | _ => throw (IO.userError s!"expected one word that does not parse: {source}")
  let _ ← success bracketed
  let whole := (← bodyOf ((bracketed.dropEnd 1).toString ++ "];")).filter (· != .symbol ";") |>.dropLast
  let restores (source : String) (whole : List TokenKind) : IO Bool := do
    let tokens := match (parseEach source).words with
      | [word] => word.body.toArray
      | _ => #[]
    let some (edits, _) := Brackets.closingEdits tokens 100000 | pure false
    pure (edits.any fun edit => ((edit.apply tokens).toList.map (·.kind)).filter (· != .symbol ";") == whole)
  let mut tried := 0
  for (c, i) in chars.zipIdx do
    if c != ']' && c != '}' then continue
    -- Not the braces round the names of a `locals`.
    if (chars.drop (i + 1)).dropWhile (·.isWhitespace) |>.head? |>.any (· == '{') then continue
    let other := if c == ']' then '}' else ']'
    for middle in [[], [c, ' ', c], [other]] do
      let edited := String.ofList (chars.take i ++ middle ++ chars.drop (i + 1))
      tried := tried + 1
      if !(← restores edited whole) then fail s!"no change gives back the word: {edited}"
      -- Nor does one give a word with another bracket: the comparison tells.
      if ← restores edited (whole ++ [.symbol "]"]) then fail s!"a word with a bracket too many was taken for the right one: {edited}"
  expectEq tried 33 "the brackets tried"
  -- Without enough work allowed there is no answer, not a part of one.
  if (Brackets.closingEdits ((← bodyOf ((bracketed.dropEnd 1).toString ++ "];")).toArray |>.map fun kind =>
      { kind, span := ⟨⟨0, 1, 1⟩, ⟨1, 1, 2⟩⟩ }) 100).isSome then fail "a search was cut short and answered"

/-- A file that parses is read in time in proportion to its length. Reading
on to the end of the file at every word took over a minute for this one. -/
private def runLongFileTest : IO Unit := do
  let source := "\n".intercalate ((List.range 8000).map fun i => s!": w{i} (x:Int -- y:Int) 1 prim + ;")
  let started ← IO.monoMsNow
  let file ← success source
  let took := (← IO.monoMsNow) - started
  expectEq file.declarations.length 8000 "the words of a long file"
  if took > 20000 then fail s!"a file of 8000 words took {took} ms to read"
  -- Nor is the rest of the file read again at every declaration that is
  -- broken: in the body, in the stack effect, and in types with a bracket.
  let words (close branch : String) := String.join ((List.range 1000).map fun i =>
    s!": w{i} (forall ρ; ρ n:Int -- ρ r:Int{close}\n  locals \{ n }\n  \{ n 0 prim = [ 1 {branch}\n    [ n 1 prim - w{i} ] if };\n")
  let many (line : Nat → String) := String.join ((List.range 2000).map line)
  for (source, count) in [(words ")" "", 1000), (words "" "", 1), (many fun i => s!"variant Shape{i} \{ circle(Int) square(Int) none }\n", 1),
      (many fun i => s!"variant Shape{i} \{ a(x:Int) b(x:Int) c(x:Int) }\n", 1),
      (many fun i => s!"record Rec{i} \{ x:(Int) y:Int }\n", 1)] do
    let started ← IO.monoMsNow
    let errors := (parseEach source).errors
    let took := (← IO.monoMsNow) - started
    expectEq errors.length count "the reports on a long file of broken declarations"
    if took > 10000 then fail s!"a long file of broken declarations took {took} ms to read"

private def runFirstErrorTests : IO Unit := do
  -- The first error in the source is reported, lexical or not.
  expectSpanFailure ": f ( -- Bool ) @ ;" "firth.syntax.unnamed-stack-item" 9 13
  expectSpanFailure ": f ( -- Bool ) a_b @ ;" "firth.syntax.unnamed-stack-item" 9 13
  -- A lexical error with only valid tokens before it stays the report; the
  -- cut is not an error of its own.
  expectSpanFailure ": f ( -- r:Int ) @ Bool ( ;" "firth.syntax.invalid-token" 17 18
  -- The cut that the lexical error makes is not an error of its own.
  expectSpanFailure ": f ( -- r:Int @ ;" "firth.syntax.invalid-token" 15 16
  expectSpanFailure ": f ( -- r:Int ) dup [ @ ;" "firth.syntax.invalid-token" 23 24
  -- A name with `_` before the lexical error is the report, unless a parse
  -- error comes before it.
  expectSpanFailure ": f ( -- r:Int ) a_b @ ;" "firth.syntax.underscore-in-name" 17 20
  expectSpanFailure ": f ( -- r:Int ) a_b : @ ;" "firth.syntax.underscore-in-name" 17 20
  -- A lexical error that starts where the name with `_` does loses the tie.
  expectSpanFailure ": f ( -- ) a_b' ;" "firth.syntax.underscore-in-name" 11 14
  -- A cut inside a refinement is not an error of its own (the stack effect
  -- needs its `)`), while an unterminated one before the error still is.
  expectSpanFailure ": f ( -- x:Int{positive @ } ) ;" "firth.syntax.invalid-token" 24 25
  expectSpanFailure ": f ( x:Int{positive ) @ ;" "firth.syntax.unterminated-refinement" 11 12
  -- An unterminated refinement is not blamed on a later definition's valid
  -- one: the nested reading stops at a `{` or `;` inside braces.
  expectSpanFailure ": f ( x:Int{positive x -- y:Int ) ;\n: g ( n:Int -- r:Int{positive r} ) ;" "firth.syntax.unterminated-refinement" 11 12
  expectSpanFailure "vocab d { : f ( x:Int{ a -- y:Int ) ; }\n: g ( -- ) ) ;" "firth.syntax.unterminated-refinement" 21 22
  -- The earliest start decides, not the earliest stop.
  expectSpanFailure ": f ( Seq Foo_bar -- ) @ ;" "firth.syntax.unnamed-stack-item" 6 17
  -- A lexical error that starts where a parse error does is the report: it
  -- describes what was written.
  expectSpanFailure ": dup' ( -- ) ;" "firth.syntax.quote-in-name" 2 6
  expectSpanFailure "use dup' ;" "firth.syntax.quote-in-name" 4 8
  -- A stack effect cut by the lexical error is validated as far as it goes:
  -- an error the cut cannot change is reported when it comes first.
  expectSpanFailure ": f ( -- x:Int -- @ ) ;" "firth.syntax.multiple-separators" 6 8
  expectSpanFailure ": f ( -- Bool x:Int @ ) ;" "firth.syntax.unnamed-stack-item" 9 13
  -- The cut token may change the item, so a type last before the cut is not
  -- reported as unnamed.
  expectSpanFailure ": f ( -- Bool @ ) ;" "firth.syntax.invalid-token" 14 15
  expectSpanFailure ": f ( -- Seq Int' ) ;" "firth.syntax.quote-in-name" 13 17
  expectSpanFailure ": f ( Bool -- x:Int @ ) ;" "firth.syntax.unnamed-stack-item" 6 10
  expectSpanFailure ": f ( forall r x:Int @ ) ;" "firth.syntax.missing-forall-separator" 13 14
  -- Without a lexical error, an effect cut by the end of the source is the
  -- end-of-input report, as before.
  expectEofExpected ": f ( -- x:Int -- y:Int" ")"
  expectEofExpected ": f ( -- Bool" ")"
  expectEofExpected ": f ( Bool --" ")"
  expectEofExpected ": f ( -- x:Int" ")"
  -- Each kept binder error of a cut effect.
  expectOffsets ": f ( forall ρa ρa @ ) ;" "firth.syntax.duplicate-row" 17 20
  expectOffsets ": f ( ρ @ ) ;" "firth.syntax.unbound-row" 6 8
  expectOffsets ": f ( ρ -- @ ) ;" "firth.syntax.unbound-row" 6 8
  expectOffsets ": f ( forall ; @ ) ;" "firth.syntax.missing-row-binder" 13 14
  expectOffsets ": f ( forall ρ ; forall @ ) ;" "firth.syntax.repeated-forall" 18 24
  -- A token right after the type, before the cut, decides it is unnamed.
  expectSpanFailure ": f ( -- Bool^ @ ) ;" "firth.syntax.unnamed-stack-item" 9 13
  -- `Text` is a base type like `Bool`: unnamed, with or without the cut.
  expectSpanFailure ": f ( -- Text ) ;" "firth.syntax.unnamed-stack-item" 9 13
  expectSpanFailure ": f ( -- Text^ @ ) ;" "firth.syntax.unnamed-stack-item" 9 13
  -- Not an error of the cut's making: the `--` or `;` may follow.
  expectSpanFailure ": f ( x:Int @ -- ) ;" "firth.syntax.invalid-token" 12 13
  expectSpanFailure ": f ( x: @ ) ;" "firth.syntax.invalid-token" 9 10
  -- The cut hides what follows a `;`, so its early-end report names no fix
  -- that claims no `;` follows.
  expectEarlyEndNoFix ": f ( -- ) [ 1 ; ] @ ;" 15 16
  expectEarlyEndNoFix ": f ( -- ) locals { a } { a ; } @ ;" 28 29
  expectEarlyEndNoFix ": f ( -- ) [ 1 ; ] dup @ ;" 15 16
  expectEarlyEndNoFix ": f ( -- ) locals { a } { a ; } dup @ ;" 28 29

/-- A type tree with the byte offsets of each part, as `head@start-stop`,
arguments in brackets and the whole application's span after them. -/
private partial def treeShape : TypeTree → String
  | .name written at_ => s!"{written}@{at_.start.offset}-{at_.stop.offset}"
  | .app head headSpan args at_ =>
      s!"{head}@{headSpan.start.offset}-{headSpan.stop.offset}[{",".intercalate (args.map treeShape)}]@{at_.start.offset}-{at_.stop.offset}"
  | .quotation input output at_ =>
      let side (items : List TypeItem) := " ".intercalate (items.map fun
        | .row name _ written => if written then name else s!"({name})"
        | .value name type usage span =>
            s!"{name}:{treeShape type}{if usage == .linear then "^linear" else ""}@{span.start.offset}-{span.stop.offset}")
      s!"[{side input} -- {side output}]@{at_.start.offset}-{at_.stop.offset}"

/-- The types of a one-word source's stack effect, input then output, each
as `treeShape`, its usage, and its whole span. -/
private def effectTypes (source : String) : IO (List String) := do
  match (← success source).declarations with
  | [.word word] =>
      pure ((word.effect.input ++ word.effect.output).filterMap fun
        | .value _ type _ =>
            some s!"{treeShape type.tree} {match type.usage with | .many => "many" | .linear => "linear"} {type.span.start.offset}-{type.span.stop.offset}"
        | .row _ _ => none)
  | _ => throw (IO.userError s!"expected one word: {source}")

/-- Types are read as trees (`todo.type-expression-trees`): a type
application is read generally, its arguments nest in parentheses, and the
stack effect closes at its own `)`. The expected shapes are written out by
hand from the sources' byte offsets. -/
private def runTypeTreeTests : IO Unit := do
  let expectShapes (actual expected : List String) (message : String) : IO Unit :=
    if actual == expected then pure () else fail s!"{message}: got {actual}"
  -- `Seq Int` and `Seq Bool` are applications of `Seq`; a usage after the
  -- whole type belongs to the item, not to the argument.
  expectShapes (← effectTypes ": f ( x:Seq Int -- y:Seq Bool^linear ) ;")
    ["Seq@8-11[Int@12-15]@8-15 many 8-15", "Seq@21-24[Bool@25-29]@21-29 linear 21-36"]
    "Seq Int and Seq Bool as applications"
  -- An argument with arguments of its own is written in parentheses, and
  -- the `)` that closes it does not close the stack effect.
  expectShapes (← effectTypes ": f ( x:Seq (Seq Int) -- y:Int ) drop 0 ;")
    ["Seq@8-11[Seq@13-16[Int@17-20]@13-20]@8-21 many 8-21", "Int@27-30 many 27-30"]
    "Seq (Seq Int) as a nested application"
  expectShapes (← effectTypes ": f ( x:Int -- y:Seq (Seq Bool)^linear ) ;")
    ["Int@8-11 many 8-11", "Seq@17-20[Seq@22-25[Bool@26-30]@22-30]@17-31 linear 17-38"]
    "a nested application among the outputs"
  -- A head outside the language's types is read the same way; the checker,
  -- not the parser, refuses it.
  expectShapes (← effectTypes ": f ( x:Option Int y:Int -- ) drop drop ;")
    ["Option@8-14[Int@15-18]@8-18 many 8-18", "Int@21-24 many 21-24"]
    "a type application of any head"
  expectShapes (← effectTypes ": f ( x:Seq Int Bool -- ) drop ;")
    ["Seq@8-11[Int@12-15,Bool@16-20]@8-20 many 8-20"]
    "every argument is read"
  expectShapes (← effectTypes ": f ( x:Seq (Int) -- ) drop ;")
    ["Seq@8-11[Int@13-16]@8-17 many 8-17"]
    "a parenthesised argument with no arguments"
  -- A capitalised name followed by `:` labels the next item, a type that
  -- takes no arguments takes none, and a row name or lower-case name ends
  -- the type.
  expectShapes (← effectTypes ": f ( x:Seq Int Int:Int -- ) drop drop ;")
    ["Seq@8-11[Int@12-15]@8-15 many 8-15", "Int@20-23 many 20-23"]
    "a capitalised label ends the arguments"
  expectSpanFailure ": f ( a:Int Bool -- ) drop ;" "firth.syntax.unnamed-stack-item" 12 16
  -- Every type that takes no arguments takes none: a type after it is an
  -- item with no name, at that type.
  for nullary in ["Int", "Bool", "Unit", "Text", "World"] do
    expectSpanFailure s!": f ( a:{nullary} Int -- ) drop ;" "firth.syntax.unnamed-stack-item"
      (9 + nullary.length) (12 + nullary.length)
  -- A row name after a type is not an argument: the parse ends the type
  -- there (the checker refuses the row's place later), and a lower-case
  -- name is not an argument either.
  expectShapes (← effectTypes ": f ( forall ρ; x:Seq Int ρ -- ρ ) drop ;")
    ["Seq@19-22[Int@23-26]@19-26 many 19-26"]
    "a row ends the arguments"
  expectSpanFailure ": f ( x:Seq int -- ) drop ;" "firth.syntax.unexpected-token" 16 18
  -- The tree renders as the source writes it.
  match (← success ": f ( x:Seq (Seq Int) -- ) drop ;").declarations with
  | [.word { effect := { input := [.value _ type _], .. }, .. }] =>
      expectEq type.name "Seq (Seq Int)" "a nested type rendered"
  | _ => fail "a nested type rendered: shape"
  -- A usage belongs to the whole item, so it cannot be written inside an
  -- argument's parentheses.
  expectSpanFailure ": f ( x:Seq (Seq Int^linear) -- ) drop ;" "firth.syntax.usage-in-type-argument" 20 27
  expectSpanFailure ": f ( x:Seq (Seq Int^) -- ) drop ;" "firth.syntax.usage-in-type-argument" 20 21
  -- A `(` that nothing closes is reported where it is, as before arguments
  -- could be parenthesised, and a parenthesised argument left open is
  -- reported at the token where its `)` is missing, or where the input ends.
  expectSpanFailure ": f ( a:Int ( -- ) drop ;" "firth.syntax.expected-name" 12 13
  expectSpanFailure ": f ( a:Int ( -- ) drop ;\n: g ( -- ) ;" "firth.syntax.expected-name" 12 13
  expectSpanFailure ": f ( x:Seq (Seq Int -- ) drop ;" "firth.syntax.unexpected-token" 21 23
  expectEofExpected ": f ( x:Seq (Seq Int)" ")"
  expectEofExpected ": f ( x:Seq (Seq Int" ")"
  -- The same reports when a lexical error follows (`$` and `@` are not
  -- tokens): the `(` and the missing `)` come before it, so they are
  -- reported, not the lexical error (`todo.lexical-error-hides-earlier-parse-error`).
  expectSpanFailure ": f ( a:Int ( -- n:Int ) drop $ ;" "firth.syntax.expected-name" 12 13
  expectSpanFailure ": f ( a:Int ( -- n:Int ) drop 0 ;\n: g ( -- n:Int ) 1 $ ;" "firth.syntax.expected-name" 12 13
  expectSpanFailure ": f ( a:Int ( b:Int ) -- @ ;" "firth.syntax.expected-name" 12 13
  expectSpanFailure ": f ( x:Seq (Seq Int -- n:Int ) drop 0 ;\n: g ( -- n:Int ) 1 $ ;" "firth.syntax.unexpected-token" 21 23
  -- A refinement's braces are not type syntax: a parenthesis inside them
  -- does not open a group, so the effect still closes at its own `)`, and
  -- the reports after it are main's (the pipeline refuses the refinement
  -- itself, `FirthPipelineTest`).
  expectShapes (← effectTypes ": f ( x:Int{ ( } -- ) drop ;")
    ["Int@8-11 many 8-16"]
    "a parenthesis inside a refinement"
  expectSpanFailure ": f ( x:Int{ ( } -- ) drop ; : g ( -- ) ) ;" "firth.syntax.parenthesis-in-body" 40 41
  expectSpanFailure ": f ( x:Int{ ( } -- y:Int ) dup ) ;" "firth.syntax.parenthesis-in-body" 32 33

def runParserTests : IO Unit := do
  let source := "\\ ignored comment\nuse core.math as math;\nvocab demo { : inc (forall ρ; ρ n:Int^many{positive n} -- ρ n:Int^many) 1 prim math.add [ false ] if ; }"
  let file ← success source
  expectEq file.span.start.offset 0 "source start offset"
  expectEq file.span.stop.offset source.toUTF8.size "source trailing extent"
  expectEq file.span.stop.line 3 "source end line"
  expectEq file.span.stop.column 105 "source end column"
  match file.declarations with
  | [.use useDecl, .vocabulary vocabName [.word wordDecl] vocabSpan] =>
      expectEq useDecl.name "core.math" "use name"
      expectEq useDecl.alias (some "math") "use alias"
      expectEq useDecl.span.start.offset 18 "use start"
      expectEq useDecl.span.stop.offset 40 "use closing semicolon"
      expectEq vocabName "demo" "vocabulary name"
      expectEq vocabSpan.start.offset 41 "vocabulary start"
      expectEq vocabSpan.stop.offset source.toUTF8.size "vocabulary closing brace"
      expectEq wordDecl.name "inc" "word name"
      expectEq wordDecl.span.start.offset 54 "word start"
      expectEq wordDecl.span.stop.offset 146 "word closing semicolon byte offset"
      expectEq wordDecl.effect.rowBinders.length 1 "row binder"
      expectEq wordDecl.effect.rows ["ρ", "ρ"] "row references"
      expectEq wordDecl.effect.input.length 2 "input stack shape"
      expectEq wordDecl.effect.output.length 2 "output stack shape"
      match wordDecl.effect.input, wordDecl.effect.output, wordDecl.body with
      | [.row "ρ" _, .value "n" inputType _], [.row "ρ" _, .value "n" outputType _],
          [.literal _ _, .primitive "math.add" _, .quotation [.literal _ _] _, .atom "if" _] =>
          expectEq inputType.name "Int" "input type"
          expectEq inputType.usage Usage.many "input usage"
          expectEq inputType.refinements.length 1 "refinement shape"
          expectEq (inputType.refinements.head? |>.map (·.tokens))
            (some [TokenKind.identifier "positive", TokenKind.identifier "n"]) "refinement tokens"
          expectEq outputType.usage Usage.many "output usage"
      | _, _, _ => fail "deep AST shape"
  | _ => fail "declaration shape"

  let commentFile ← success "\\ abcdef\n: q ( -- ) ;"
  match commentFile.declarations with
  | [.word word] => expectEq word.span.start.offset 9 "line comment offset"
  | _ => fail "comment declaration"

  let trailingTrivia := "\\ comment\n: q ( -- ) ;  \t(* trailing *)\n"
  let trailingFile ← success trailingTrivia
  expectEq trailingFile.span.stop.offset trailingTrivia.toUTF8.size "trailing trivia byte extent"
  expectEq trailingFile.span.stop.line 3 "trailing trivia line"
  expectEq trailingFile.span.stop.column 1 "trailing trivia column"

  let multiRow ← success ": rows (forall ρ ρ2; ρ ρ2 a:Int{positive a,nonzero a} -- ρ2 ρ) ;"
  match multiRow.declarations with
  | [.word word] =>
      expectEq (word.effect.rowBinders.map (fun binder => binder.name)) ["ρ", "ρ2"] "multiple row binders"
      expectEq word.effect.input.length 3 "multiple row input"
      match word.effect.input with
      | [_, _, .value "a" type _] =>
          expectEq type.refinements.length 1 "single refinement block"
          expectEq (type.refinements.head? |>.map (·.tokens))
            (some [TokenKind.identifier "positive", TokenKind.identifier "a", TokenKind.symbol ",",
              TokenKind.identifier "nonzero", TokenKind.identifier "a"]) "comma-separated predicates"
      | _ => fail "multiple row input shape"
  | _ => fail "multiple row declaration shape"

  let printableCharacter ← success ": chars ( -- ) 'a' ;"
  match printableCharacter.declarations with
  | [.word { body := [.literal { value := .character 'a', .. } _], .. }] => pure ()
  | _ => fail "printable character declaration"
  let rawBackslash ← success ": slash ( -- ) '\\' ;"
  match rawBackslash.declarations with
  | [.word { body := [.literal { value := .character value, .. } _], .. }] =>
      expectEq value '\\' "raw printable backslash character"
  | _ => fail "raw backslash character shape"

  let payloads ← success ": payloads ( -- ) \"a\\n\\\\b\" 'z' ;"
  match payloads.declarations with
  | [.word word] =>
      match word.body with
      | [.literal { value := .string stringValue, .. } _, .literal { value := .character characterValue, .. } _] =>
          expectEq stringValue "a\n\\b" "decoded string payload"
          expectEq characterValue 'z' "decoded character payload"
      | _ => fail "literal payload shape"
  | _ => fail "literal payload declaration"

  let escapePayloads := ": escapes ( -- ) \"" ++ "\\\"" ++ "\\r" ++ "\\t" ++ "\" ;"
  let escaped ← success escapePayloads
  match escaped.declarations with
  | [.word { body := [.literal { value := .string value, .. } _], .. }] =>
      expectEq value "\"\r\t" "all decoded string escapes"
  | _ => fail "string escape payload shape"

  let refinementPayloads ← success ": payloads ( -- x:Int{\"a\\n\" 'z'} ) ;"
  match refinementPayloads.declarations with
  | [.word word] =>
      match word.effect.output with
      | [.value "x" type _] =>
          expectEq (type.refinements.head? |>.map (·.tokens))
            (some [TokenKind.string "a\n", TokenKind.character 'z']) "refinement literal payloads"
      | _ => fail "refinement payload stack shape"
  | _ => fail "refinement payload declaration"

  let workedInc := ": inc ( forall ρ; ρ n:Int^many -- ρ n:Int^many ) 1 prim + ;"
  let workedChoose := ": choose-inc ( forall ρ; ρ n:Int^many b:Bool^many -- ρ n:Int^many )\n  [ 1 prim + ] [ ] if ;"
  let workedLocals := ": add-top-two ( forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many )\n  locals { a b } { a b prim + } ;"
  let workedLinear := ": write-once ( forall ρ; ρ w:World^linear t:Text^many -- ρ w:World^linear )\n  locals { w t } { w t prim io.write-out } ;"
  let _ ← success workedInc
  let _ ← success workedChoose
  let _ ← success workedLocals
  let _ ← success workedLinear
  expectWordBoundary workedInc 2 2
  expectWordBoundary workedChoose 3 2
  expectWordBoundary workedLocals 3 2
  expectWordBoundary workedLinear 3 2
  expectEffectShape workedInc ["ρ", "ρ"] ["row:ρ", "n:Int^many"] ["row:ρ", "n:Int^many"]
  expectEffectShape workedChoose ["ρ", "ρ"] ["row:ρ", "n:Int^many", "b:Bool^many"] ["row:ρ", "n:Int^many"]
  expectEffectShape workedLocals ["ρ", "ρ"] ["row:ρ", "a:Int^many", "b:Int^many"] ["row:ρ", "r:Int^many"]
  expectEffectShape workedLinear ["ρ", "ρ"] ["row:ρ", "w:World^linear", "t:Text^many"] ["row:ρ", "w:World^linear"]
  let qualifiedReference ← success ": ref ( -- ) arith.inc ;"
  match qualifiedReference.declarations with
  | [.word { body := [.word "arith.inc" _], .. }] => pure ()
  | _ => fail "qualified worked reference AST shape"
  match parse ": primitive-pi ( -- ) prim π ;" with
  | .success { declarations := [.word { body := [.primitive "π" _], .. }], .. } => pure ()
  | _ => fail "primitive pi AST shape"
  -- `prim <=` and `prim >=` are one name each, so the checker can say
  -- there is no such primitive; `prim < =`, spaced, stays two items.
  match parse ": le ( -- ) prim <= prim >= ;" with
  | .success { declarations := [.word { body := [.primitive "<=" s1, .primitive ">=" s2], .. }], .. } =>
      expectEq (s1.start.column, s1.stop.column, s2.start.column, s2.stop.column) (13, 20, 21, 28)
        "comparison name spans"
  | _ => fail "prim <= and prim >= AST shape"
  match parse ": lt ( -- ) prim < = ;" with
  | .success _ => fail "prim < = parsed as one name"
  | .failure _ => pure ()
  match parse workedInc with
  | .success { declarations := [.word { body := [.literal { value := .integer 1, .. } _, .primitive "+" _], .. }], .. } => pure ()
  | _ => fail "inc worked example AST shape"
  match parse workedChoose with
  | .success { declarations := [.word { body := [.quotation [.literal { value := .integer 1, .. } _, .primitive "+" _] _, .quotation [] _, .atom "if" _], .. }], .. } => pure ()
  | _ => fail "choose-inc worked example AST shape"
  match parse ": neg ( -- ) -3 { -1 0 2 } prim - ;" with
  | .success { declarations := [.word { body := [.literal { value := .integer (-3), .. } _,
      .literal { value := .sequence .int [.int (-1), .int 0, .int 2], .. } _, .primitive "-" _], .. }], .. } => pure ()
  | _ => fail "negative literals and the minus primitive AST shape"
  match parse ": xs ( -- ) { 1 2 3 } { true false } ;" with
  | .success { declarations := [.word { body := [.literal { value := .sequence .int [.int 1, .int 2, .int 3], .. } _,
      .literal { value := .sequence .bool [.bool true, .bool false], .. } _], .. }], .. } => pure ()
  | _ => fail "sequence literal AST shape"
  match parse ": xs ( -- ) [ { 4 } ] ;" with
  | .success { declarations := [.word { body := [.quotation [.literal { value := .sequence .int [.int 4], .. } _] _], .. }], .. } => pure ()
  | _ => fail "sequence literal inside a quotation"
  -- `Int` followed by `:` labels the next stack item; it is not an element type.
  match parse ": xs ( x:Seq Int:Bool -- x:Seq Int:Bool ) ;" with
  | .success { declarations := [.word { effect := { input := [.value "x" { tree := .name "Seq" _, .. } _, .value "Int" { tree := .name "Bool" _, .. } _], .. }, .. }], .. } => pure ()
  | _ => fail "Seq followed by a labelled item"
  expectFailure ": xs ( -- ) { } ;" "firth.syntax.empty-sequence"
  expectFailure ": xs ( -- ) { 1 true } ;" "firth.syntax.mixed-sequence"
  expectFailure ": xs ( -- ) { 1 dup } ;" "firth.syntax.invalid-sequence-element"
  expectFailure ": xs ( -- ) { { 1 } [ ] } ;" "firth.syntax.invalid-sequence-element"
  -- Elements of any type of literal, and sequences of them. A `{ }` has the
  -- type of the elements beside it, however deep, before or after it.
  let sequences : List (String × Firth.Interpreter.DataType × List Firth.Interpreter.Literal) := [
    ("{ \"a\" \"\" }", .text, [.text [97], .text []]),
    ("{ 'a' 2 }", .int, [.int 97, .int 2]),
    ("{ unit unit }", .unit, [.unit, .unit]),
    ("{ { } { unit } }", .seq .unit, [.seq .unit [], .seq .unit [.unit]]),
    ("{ { 1 2 } { 3 } }", .seq .int, [.seq .int [.int 1, .int 2], .seq .int [.int 3]]),
    ("{ { } { true } }", .seq .bool, [.seq .bool [], .seq .bool [.bool true]]),
    ("{ { { } } { } { { \"a\" } } }", .seq (.seq .text),
      [.seq (.seq .text) [.seq .text []], .seq (.seq .text) [], .seq (.seq .text) [.seq .text [.text [97]]]])]
  for (text, element, values) in sequences do
    match parse s!": xs ( -- ) {text} ;" with
    | .success { declarations := [.word { body := [.literal { value := .sequence type found, .. } _], .. }], .. } =>
        unless type == element && found == values do fail s!"{text} is {repr type}, {repr found}"
    | _ => fail s!"{text} is no sequence literal"
  for (text, code, at_) in [
      ("{ { } }", "firth.syntax.empty-sequence", "{ }"), ("{ { } { { } } }", "firth.syntax.empty-sequence", "{ }"),
      ("{ 1 2 \"a\" }", "firth.syntax.mixed-sequence", "\"a\""), ("{ { 1 } 2 }", "firth.syntax.mixed-sequence", "2"),
      ("{ { 1 } { true } }", "firth.syntax.mixed-sequence", "{ true }"), ("{ unit true }", "firth.syntax.mixed-sequence", "true"), ("{ { { } } { 1 } }", "firth.syntax.mixed-sequence", "{ 1 }"),
      ("{ 1 { 2 x } }", "firth.syntax.invalid-sequence-element", "x")] do
    let source := s!": xs ( -- ) {text} ;"
    match parse source with
    | .failure (error :: _) =>
        let found := String.ofList ((source.toList.take error.primary.stop.offset).drop error.primary.start.offset)
        unless error.code == code && found == at_ do fail s!"{text}: {error.code} at {found}"
    | _ => fail s!"{text} was accepted"
  let nested (depth : Nat) := String.join (List.replicate depth "{ ") ++ "1" ++ String.join (List.replicate depth " }")
  match parse s!": xs ( -- ) {nested 32} ;" with
  | .success _ => pure ()
  | .failure _ => fail "32 sequences inside one another"
  expectFailure s!": xs ( -- ) {nested 33} ;" "firth.syntax.sequence-nesting"
  expectFailure ": xs ( -- ) { 1 2 " "firth.syntax.unexpected-eof"
  -- Parentheses only enclose a stack effect; `;` ends a definition even
  -- inside an open bracket (S7 run 8, samples 4 and 5).
  expectFailure ": f ( n:Int -- r:Int ) locals { n } { (n 1 prim +) } ;" "firth.syntax.parenthesis-in-body"
  expectFailure ": f ( n:Int -- r:Int ) n 1 prim + ) ;" "firth.syntax.parenthesis-in-body"
  expectFailure ": f ( n:Int -- r:Int ) locals { n } { n true [ 1 ] [ 2 ] if ;" "firth.syntax.definition-ended-early"
  expectFailure ": f ( n:Int -- r:Int ) n true [ 1 ; ] [ 2 ] if ;" "firth.syntax.definition-ended-early"
  expectFailure ": f ( n:Int -- r:Int ) n 1 = ;" "firth.syntax.invalid-item"
  match parse workedLocals with
  | .success { declarations := [.word { body := [.locals [{ name := "a", span := _ }, { name := "b", span := _ }] [.word "a" _, .word "b" _, .primitive "+" _] _], .. }], .. } => pure ()
  | _ => fail "add-top-two worked example AST shape"
  match parse workedLinear with
  | .success { declarations := [.word { body := [.locals [{ name := "w", span := _ }, { name := "t", span := _ }] [.word "w" _, .word "t" _, .primitive "io.write-out" _] _], .. }], .. } => pure ()
  | _ => fail "write-once worked example AST shape"

  let qualifiedBody ← success ": qualified ( -- ) foo.bar.baz ;"
  match qualifiedBody.declarations with
  | [.word word] =>
      match word.body with
      | [.word "foo.bar.baz" _] => pure ()
      | _ => fail "qualified body name"
  | _ => fail "qualified body declaration"

  expectFailure ": foo.bar ( -- ) ;" "firth.syntax.invalid-name"
  expectFailure "vocab outer { vocab inner { } }" "firth.syntax.nested-vocabulary"
  expectFailure ": true ( -- ) ;" "firth.syntax.invalid-name"
  expectFailure ": as ( -- ) ;" "firth.syntax.invalid-name"
  -- `unit` is a literal, so it names nothing else, and a longer name is no
  -- literal.
  expectFailure ": unit ( -- ) ;" "firth.syntax.invalid-name"
  expectFailure ": f ( unit:Int -- ) drop ;" "firth.syntax.invalid-stack-name"
  expectFailure ": f ( n:Int -- ) locals { unit } { } ;" "firth.syntax.invalid-name"
  match parse ": f ( -- ) unit unit-price units core.units ;" with
  | .success { declarations := [.word { body := [.literal { value := .unit, .. } _, .word "unit-price" _,
      .word "units" _, .word "core.units" _], .. }], .. } => pure ()
  | _ => fail "the unit literal AST shape"
  -- `pick` and `roll` are kernel atoms that locals erase to, so no word may take the name.
  expectFailure ": pick ( -- ) ;" "firth.syntax.invalid-name"
  expectFailure ": roll ( -- ) ;" "firth.syntax.invalid-name"
  expectFailure ": ρfoo ( -- ) ;" "firth.syntax.invalid-name"
  expectFailure ": x (forall ρ ρ -- ρ) ;" "firth.syntax.duplicate-row"
  expectFailure ": x (forall ρ; forall ρ2; ρ -- ρ) ;" "firth.syntax.repeated-forall"
  expectFailure ": x (forall ; ρ -- ρ) ;" "firth.syntax.missing-row-binder"
  expectFailure ": x (forall ρ ρ2 ρ -- ρ) ;" "firth.syntax.duplicate-row"
  expectFailure ": x (forall ρ ρ2 -- ρ) ;" "firth.syntax.missing-forall-separator"
  expectFailure ": x (ρ -- ρ) ;" "firth.syntax.unbound-row"
  expectFailure ": x (forall ρ; ρ -- ρ -- ρ) ;" "firth.syntax.multiple-separators"
  expectFailure ": x ( -- ) locals { } { } ;" "firth.syntax.empty-locals"
  expectFailure ": x (forall ρ; ρ n:Int^banana -- ρ) ;" "firth.syntax.invalid-usage"
  expectFailure ": x (forall ρ; ρ n:Int^many{positive,} -- ρ) ;" "firth.syntax.invalid-refinement"
  expectFailure ": x (forall ρ; ρ n:Int{,positive} -- ρ) ;" "firth.syntax.invalid-refinement"
  expectFailure ": x (forall ρ; ρ n:Int{positive}{nonzero} -- ρ) ;" "firth.syntax.multiple-refinements"
  expectFailure ": x (forall ρ; ρ n:Int{positive,,nonzero} -- ρ) ;" "firth.syntax.invalid-refinement"
  expectFailure ": x (forall ρ; ρ n:Int^many{positive n -- ρ) ;" "firth.syntax.unterminated-refinement"
  expectFailure ": x ( -- )" "firth.syntax.unexpected-eof"
  expectFailure "\\ abcdef\n: x ( -- )" "firth.syntax.unexpected-eof"
  let malformedWithTrivia := ": x ( -- )   (* trailing *)\n"
  expectEofFailure malformedWithTrivia "firth.syntax.unexpected-eof"
    { offset := malformedWithTrivia.toUTF8.size, line := 2, column := 1 }
  expectFailure ": x ( -- ) ^banana ;" "firth.syntax.invalid-item"
  expectFailure ": x ( -- ) dup.foo ;" "firth.syntax.invalid-name"
  expectFailure ": x ( -- ) forall ;" "firth.syntax.invalid-name"
  expectFailure ": x ( -- ) '\n' ;" "firth.syntax.invalid-character"
  expectFailure ": x ( -- ) '\r' ;" "firth.syntax.invalid-character"
  expectFailure (": x ( -- ) '" ++ String.singleton (Char.ofNat 1) ++ "' ;") "firth.syntax.invalid-character"
  expectFailure (": x ( -- ) '" ++ String.singleton (Char.ofNat 133) ++ "' ;") "firth.syntax.invalid-character"
  expectFailure (": x ( -- ) \"" ++ String.singleton (Char.ofNat 1) ++ "\" ;") "firth.syntax.invalid-character"
  expectSpanFailure ": x ( -- ) \"\\q\" ;" "firth.syntax.invalid-escape" 12 14
  expectSpanFailure ": x ( -- ) '\\q' ;" "firth.syntax.invalid-escape" 11 15
  expectSpanFailure ": x ( -- ) '\\0' ;" "firth.syntax.invalid-escape" 11 15
  expectSpanFailure ": x ( -- ) '\\n' ;" "firth.syntax.invalid-escape" 11 15
  expectSpanFailure ": x ( -- ) '\\r' ;" "firth.syntax.invalid-escape" 11 15
  expectSpanFailure ": x ( -- ) '\\t' ;" "firth.syntax.invalid-escape" 11 15
  expectSpanFailure ": x ( -- ) '\\q" "firth.syntax.invalid-escape" 11 14
  expectSpanFailure ": x ( -- ) 'ab' ;" "firth.syntax.overlong-character" 11 15
  expectSpanFailure ": x ( -- ) 'abcdef' ;" "firth.syntax.overlong-character" 11 19
  expectSpanFailure ": x ( -- ) 'a" "firth.syntax.unterminated-character" 11 13
  expectSpanFailure ": x ( -- ) '" "firth.syntax.unterminated-character" 11 12
  expectSpanFailure ": x ( -- ) 'abc" "firth.syntax.overlong-character" 11 15
  expectSpanFailure ": x ( a:Int -- q':Int ) a ;" "firth.syntax.quote-in-name" 15 17
  expectSpanFailure ": x ( a':Int b':Int -- r:Int ) a ;" "firth.syntax.quote-in-name" 6 8
  -- A closed literal against a name keeps the literal's own error.
  expectSpanFailure ": x ( -- ) dup'ab' ;" "firth.syntax.overlong-character" 14 18
  expectFailure ": x ( -- ) dup'\\q' ;" "firth.syntax.invalid-escape"
  -- A literal separated from the name before it is still a character.
  match (← success ": chars ( -- ) dup 'a' ;").declarations with
  | [.word { body := [_, .literal { value := .character 'a', .. } _], .. }] => pure ()
  | _ => fail "character literal after a name"
  -- So is a whole literal written against the name, as in `dup'a'`.
  match (← success ": chars ( -- ) dup'a' ;").declarations with
  | [.word { body := [_, .literal { value := .character 'a', .. } _], .. }] => pure ()
  | _ => fail "character literal against a name"
  expectSpanFailure ": x ( -- ) \"abc" "firth.syntax.unterminated-string" 11 15
  expectSpanFailure (": x ( -- ) \"abc" ++ "\\") "firth.syntax.unterminated-string" 11 16
  expectSpanFailure ": x ( -- ) (*" "firth.syntax.unterminated-comment" 11 13
  expectSpanFailure ": x ( -- ) @ ;" "firth.syntax.invalid-token" 11 12
  expectSpanFailure (": x ( -- ) \"" ++ String.singleton (Char.ofNat 1))
    "firth.syntax.invalid-character" 12 13
  expectSpanFailure (": x ( -- ) '" ++ String.singleton (Char.ofNat 1) ++ "' ;")
    "firth.syntax.invalid-character" 11 14
  runFirstErrorTests
  runTypeTreeTests
  IO.println "parser tests passed"

def main : IO Unit := do
  runParserTests
  runRecoveryTests
  runLongFileTest
  runRepairTests
