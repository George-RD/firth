import agent.Firth.Agent.ElaboratorDiagnostics
import agent.Firth.Agent.ElaborateAdapter
import agent.Firth.Agent.Validation
import agent.Firth.Agent.DiagnosticEnvelopeTest
import FirthReferenceRun

namespace Firth.Agent.Test

open Firth.Agent
open Firth.Elaborator

private def point (line column : Nat) : Firth.Elaborator.Position :=
  { offset := column - 1, line, column }

private def span (line start stop : Nat) : Span :=
  { start := point line start, stop := point line stop }

private def location : Location := .path "main.fth" {
  start := { line := 1, column := 1 }
  stop := { line := 1, column := 2 } }

private def fix : ProposedFix := {
  fixId := "fix-1"
  kind := "replace"
  titleKey := "fix.replace"
  applicability := "needs-review"
  edits := [{ location, replacement := "dup" }] }

private def context (payloadId : String) : EmissionContext := {
  payloadId
  requestId := "request-1"
  source := .path "main.fth"
  proposedFixes := [fix]
  related := [{ relation := "origin", location }] }

private def contextWithSource (payloadId path : String) : EmissionContext :=
  { context payloadId with source := .path path }

private def expectSortedFirst (name expected : String) (left right : Envelope) : IO Unit :=
  match sortDiagnosticEnvelopes [left, right] with
  | first :: _ => expectEqual name first.payloadId expected
  | [] => fail s!"{name}: diagnostic sorting dropped both envelopes"

private def expectValidCode (name expectedCode source : String) : IO Unit := do
  match validate source with
  | .error error => fail s!"{name}: invalid emitted envelope {error.code}"
  | .ok _ =>
      match Lean.Json.parse source with
      | .error parseError => fail s!"{name}: emitted invalid JSON {parseError}"
      | .ok json =>
          match json.getObjVal? "body" >>= (·.getObjVal? "code") >>= (·.getStr?) with
          | .ok code => expectEqual name code expectedCode
          | .error jsonError => fail s!"{name}: missing code {jsonError}"

private def expectedStackState (stack : Firth.Elaborator.StackEffect.AStack) : Lean.Json :=
  .mkObj [
    ("encoding", .str "opaque"),
    ("value", .mkObj [
      ("lean_repr", .str s!"{repr stack}"),
      ("firth", .str (Firth.Elaborator.StackEffect.renderStack stack))]),
    ("display_hint", .str "firth")]

private def expectCauseState (name source : String)
    (expected : Firth.Elaborator.StackEffect.AStack) : IO Unit :=
  match Lean.Json.parse source with
  | .error parseError => fail s!"{name}: emitted invalid JSON {parseError}"
  | .ok json =>
      match json.getObjVal? "body" >>= (·.getObjVal? "cause") >>=
          (·.getObjVal? "data") >>= (·.getObjVal? "state") with
      | .ok state =>
          expectEqual name state.compress (expectedStackState expected).compress
      | .error jsonError => fail s!"{name}: missing cause.data.state {jsonError}"

/-- The start of an envelope's structured stack field holding `stack`. -/
private def structuredStack (field stack : String) : String :=
  s!"\"{field}\":\{\"encoding\":\"opaque\",\"value\":\{\"firth\":\"{stack}\""

private def warningByCode (code : String) : List Firth.Elaborator.LintWarning →
    Option Firth.Elaborator.LintWarning
  | [] => none
  | warning :: rest => if warning.code == code then some warning else warningByCode code rest

/-- The reports with this code, of a refused program. -/
private def reportsWithCode (result : StructuredElaborationResult) (code : String) : List Envelope :=
  match result with
  | .failure envelopes => envelopes.filter fun envelope =>
      match Lean.Json.parse (encode envelope) with
      | .ok json => ((json.getObjValD "body").getObjValD "code").getStr?.toOption == some code
      | .error _ => false
  | .success _ => []

/-- The reports in this word, of a refused program. -/
private def reportsIn (result : StructuredElaborationResult) (word : String) : List Envelope :=
  match result with
  | .failure envelopes => envelopes.filter fun envelope =>
      match Lean.Json.parse (encode envelope) with
      | .ok json => (((json.getObjValD "body").getObjValD "message_params").getObjValD "word").getStr?.toOption == some word
      | .error _ => false
  | .success _ => []

/-- Syntax errors say what the text is, not that the input ended (S7 run 8:
answers grouped arguments in parentheses, or closed a branch with `] if;`
inside a `locals` body, and were told "Unexpected the end of the input"). -/
private def runSyntaxMessageTests : IO Unit := do
  let pipelineContext := contextWithSource "pipeline-syntax" "main.fth"
  let agentConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }
  -- An escape in a character literal: the hint gives the numbers to write.
  match elaboratePipeline pipelineContext ": g ( -- n:Int ) '\\n' ;" agentConfig with
  | .success _ => fail "an escape in a character literal was accepted"
  | .failure envelopes =>
      unless envelopes.any (fun envelope => ((encode envelope).splitOn "write the number, `10` for a newline, `9` for a tab").length > 1) do
        fail s!"an escape in a character literal: {envelopes.map encode}"
  let paramsOf (envelope : Envelope) : String × String × String :=
    match Lean.Json.parse (encode envelope) with
    | .ok json =>
        let body := json.getObjValD "body"
        let params := body.getObjValD "message_params"
        ((body.getObjValD "code").getStr?.toOption.getD "",
          (params.getObjValD "message").getStr?.toOption.getD "",
          (params.getObjValD "hint").getStr?.toOption.getD "")
    | .error _ => ("", "", "")
  let cases : List (String × String × String × String) := [
    (": main (forall ρ; ρ n:Int^many -- ρ r:Int^many)\n  locals { n } { (n 1 prim +) };",
      "firth.syntax.parenthesis-in-body",
      "`(` is not allowed in a word's body: parentheses only enclose the stack effect after the word's name.",
      "write `n 1 prim +`, not `(n 1 prim +)`"),
    -- Run 8 sample 2 used parentheses as a comment.
    (": main (forall ρ; ρ n:Int^many -- ρ r:Int^many)\n  n (copy of n) ;",
      "firth.syntax.parenthesis-in-body",
      "`(` is not allowed in a word's body: parentheses only enclose the stack effect after the word's name.",
      "A comment is written `(* ... *)`"),
    (": main (forall ρ; ρ n:Int^many -- ρ r:Int^many)\n  locals { n } { n 0 prim = [ 0 ] [ n ] if;",
      "firth.syntax.definition-ended-early",
      "`;` ends the definition here, but the `{` of a `locals` body at line 2, column 16 is still open.",
      "Likely one `}` is missing among the closing brackets that start at line 2, column 39: write them as `] if };`. With that, `main` type-checks."),
    (": main (forall ρ; ρ n:Int^many -- ρ r:Int^many)\n  n 0 prim = [ 0 ; ] [ n ] if ;",
      "firth.syntax.definition-ended-early",
      "`;` ends the definition here, but the `[` at line 2, column 14 is still open.",
      "up to the `]` on line 2, so delete this `;`"),
    -- Run 8's shape: `] if;` closing a branch, and `};` on the next line.
    (": main (forall ρ; ρ n:Int^many -- ρ r:Int^many)\n  locals { n } { n 0 prim = [ 0 ] [ n [ 1 ] [ 2 ] if; ] if\n  };",
      "firth.syntax.definition-ended-early",
      "`;` ends the definition here, but the `[` at line 2, column 35 is still open, and so is one bracket around it.",
      "up to the `}` on line 3, so delete this `;`"),
    (": main (forall ρ; ρ n:Int^many -- ρ r:Int^many)\n  n 0 prim = [ 0 ;",
      "firth.syntax.definition-ended-early",
      "`;` ends the definition here, but the `[` at line 2, column 14 is still open.",
      "No single change of a closing bracket that was tried makes `main` type-check: there may be another mistake in it."),
    -- The brackets after the `;` close in the wrong order, so it is not the one to delete.
    (": main (forall ρ; ρ n:Int^many -- ρ r:Int^many)\n  locals { n } { n [ 0 ; } } ;",
      "firth.syntax.definition-ended-early",
      "`;` ends the definition here, but the `[` at line 2, column 20 is still open, and so is one bracket around it.",
      "Open here: the `[` at line 2, column 20; the `{` of a `locals` body at line 2, column 16."),
    -- No `;` follows the bracket, so deleting this one would leave the word open.
    (": main (forall ρ; ρ n:Int^many -- ρ r:Int^many)\n  n [ 0 ; ]",
      "firth.syntax.definition-ended-early",
      "`;` ends the definition here, but the `[` at line 2, column 5 is still open.",
      "no `;` ends the word after it, so move this `;` to just after that `]`"),
    -- The later `;` is inside another quotation, so it does not end the word either,
    -- and the body goes on after the `]`.
    (": main (forall ρ; ρ n:Int^many -- ρ r:Int^many)\n  n [ 1 ; ] [ 2 ; ]",
      "firth.syntax.definition-ended-early",
      "`;` ends the definition here, but the `[` at line 2, column 5 is still open.",
      "delete this `;` and end the word with `;` after its last item"),
    (": f ( n:Int -- r:Int ) locals { n } { n ; } 1 prim +",
      "firth.syntax.definition-ended-early",
      "`;` ends the definition here, but the `{` of a `locals` body at line 1, column 37 is still open.",
      "up to the `}` on line 1, and the body goes on after it"),
    -- The `}` closes the vocabulary, so the `;` after it does not end the word.
    ("vocab v { : f ( -- r:Int ) [ 1 ; ] };",
      "firth.syntax.definition-ended-early",
      "`;` ends the definition here, but the `[` at line 1, column 28 is still open.",
      "no `;` ends the word after it, so move this `;` to just after that `]`"),
    ("vocab V {\n: f ( n:Int -- r:Int ) locals { n } { n ; }\n}",
      "firth.syntax.definition-ended-early",
      "`;` ends the definition here, but the `{` of a `locals` body at line 2, column 37 is still open.",
      "up to the `}` on line 2, but no `;` ends the word after it, so move this `;`"),
    -- The next `;` belongs to the next definition.
    (": main (forall ρ; ρ n:Int^many -- ρ r:Int^many)\n  locals { n } { n ;\n  }\n: g ( -- ) ;",
      "firth.syntax.definition-ended-early",
      "`;` ends the definition here, but the `{` of a `locals` body at line 2, column 16 is still open.",
      "up to the `}` on line 3, but no `;` ends the word after it, so move this `;`"),
    -- Another `;` comes before the brackets close.
    (": main (forall ρ; ρ n:Int^many -- ρ r:Int^many)\n  locals { n } { n [ 0 ; ] ; } ;",
      "firth.syntax.definition-ended-early",
      "`;` ends the definition here, but the `[` at line 2, column 20 is still open, and so is one bracket around it.",
      "Open here: the `[` at line 2, column 20; the `{` of a `locals` body at line 2, column 16."),
    (": main (forall ρ; ρ n:Int^many -- ρ r:Int^many) n 1 = ;",
      "firth.syntax.invalid-item", "`=` cannot start an item in a word's body.", ""),
    (": divmod (forall ρ; ρ a:Int^many -- ρ q':Int^many) a ;",
      "firth.syntax.quote-in-name",
      "`q'` is not a name: a name cannot contain `'`.",
      "Rename it without the `'`"),
    (": main (forall ρ; ρ -- ρ c:Int^many) 'ab' ;",
      "firth.syntax.overlong-character",
      "A character literal holds exactly one character between its quotes, as in `'a'`.",
      "Write exactly one character between the quotes"),
    (": x (forall ; ρ -- ρ) ;",
      "firth.syntax.missing-row-binder", "This is not valid here (missing row binder).", ""),
    (": main (forall ρ; ρ -- ρ r:Int^many) locals n ;",
      "firth.syntax.unexpected-token", "Unexpected `n`, expected `{`.", ""),
    (": main (forall ρ; ρ n:Int^many -- ρ r:Int^many) n",
      "firth.syntax.unexpected-eof", "The source ends here, but no `;` has ended `main`.",
      "End the word with `;` after `n`, at line 1, column 50.")]
  for (source, code, message, hint) in cases do
    match elaboratePipeline pipelineContext source agentConfig with
    | .failure (envelope :: _) =>
        let (gotCode, gotMessage, gotHint) := paramsOf envelope
        expectEqual s!"syntax message: code for {source}" gotCode code
        expectEqual s!"syntax message: message for {source}" gotMessage message
        unless hint.isEmpty || (gotHint.splitOn hint).length > 1 do
          fail s!"syntax message: the hint for {source} does not contain {hint}: {gotHint}"
    | _ => fail s!"syntax message: expected a refusal for {source}"

/-- What a report is expected to say: its code, line and column, and words of
its message and of its hint. -/
private structure Told where
  code : String
  line : Nat
  column : Nat
  message : String
  hint : String

/-- Where the reports of a program differ from the ones expected, if they do. -/
private def misreported (reports : List Envelope) (expected : List Told) : Option String :=
  let say (reports : List Envelope) := "\n".intercalate (reports.map encode)
  if reports.length != expected.length then
    some s!"{reports.length} reports for {expected.length}: {say reports}" else
  (reports.zip expected).findSome? fun (envelope, told) =>
    match envelope.body with
    | .diagnostic body =>
        let param (key : String) := ((body.messageParams.getObjValD key).getStr?.toOption).getD ""
        let says (key part : String) := part.isEmpty || ((param key).splitOn part).length > 1
        let start := body.location.range.start
        if body.code != told.code || (start.line, start.column) != (told.line, told.column) ||
            !says "message" told.message || !says "hint" told.hint then
          some s!"expected {told.code} at {told.line}:{told.column}, {told.message} {told.hint}: {encode envelope}"
        else none
    | _ => some "no diagnostic"

/-- A wrong count of closing brackets: the one report says which bracket is open
and what the likely mistake is. Nothing after a syntax error is read or said
to be wrong. The expected reports are written by hand. -/
def runBracketTests : IO Unit := do
  let pipelineContext := contextWithSource "pipeline-brackets" "main.fth"
  let agentConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }
  let reportsOf (source : String) : List Envelope :=
    match elaboratePipeline pipelineContext source agentConfig with
    | .failure envelopes => envelopes
    | .success _ => []
  let sum (last : String) := ": sum (forall ρ; ρ xs:Seq Int i:Int -- ρ n:Int)\n  locals { xs i }\n  { i xs prim seq.len prim >=\n" ++
    s!"    [ 0 ]\n    [ xs i prim seq.at locals \{ x }\n      \{ x xs i 1 prim + sum prim + {last};\n"
  let twice := ": twice (forall ρ; ρ n:Int -- ρ r:Int) dup dup prim * ;"
  let grade (last : String) := ": grade (forall ρ; ρ n:Int -- ρ r:Int)\n  locals { n }\n  { n 1 prim = [ 10 ]\n    [ n 2 prim = [ 20 ]\n" ++
    s!"      [ n 3 prim = [ 30 ] [ 40 {last};\n"
  let main := ": main (forall ρ; ρ -- ρ r:Int) 3 grade true prim + ;"
  -- After a word with a bracket too many, a second line that is no whole
  -- definition: that gets no report, and no word is said to be undefined.
  let inc := "(forall ρ; ρ x:Int -- ρ y:Int) 1 prim + ;"
  let extra : Told := ⟨"firth.syntax.invalid-item", 1, 24, "`]` closes nothing: every bracket that `f` opened is closed before it.",
    "Remove a closing bracket that is not meant, or open the one it was to close."⟩
  let after (line : String) := s!": f (n:Int -- r:Int) 1 ] prim + ;\n{line}\n: main ( -- r:Int) 1 inc ;\n: ty ( -- r:Int) true ;"
  let then_ (first : String) := first ++ "\n: g (-- r:Int) true ;"
  let opt := "variant Opt T { some:T none }\n"
  -- What the parser stops at, with the error the file has first and no other.
  let stops : List (String × List Told) := [
    (after s!": {inc}", [extra]),
    (after s!": inc: {inc}", [extra]),
    (after s!"  inc {inc}", [extra]),
    (after s!": 1g {inc}", [extra]),
    (after s!"; inc {inc}", [extra]),
    (after inc, [extra]),
    (": f (forall ρ;\nρ x:Int -- ρ y:Int 1 prim + ;\n: last ( -- r:Int) true ;", [
      ⟨"firth.syntax.multiple-separators", 2, 9, "", ""⟩]),
    ("vocab v {\n: f (forall ρ;\nρ x:Int -- ρ y:Int 1 prim + ;\n: g ( -- r:Int) true ;\n}\n: last ( -- r:Int) true ;", [
      ⟨"firth.syntax.multiple-separators", 3, 9, "", ""⟩]),
    (then_ ": f_x ( -- r:Int) 1 ;", [⟨"firth.syntax.underscore-in-name", 1, 3, "`f_x`", ""⟩]),
    (then_ ": f (n:Int -- r:Int) 1 ] ; drop ;", [extra]),
    (then_ ": f (n:Int -- r:Int) 1 prim + ; ;", [⟨"firth.syntax.invalid-declaration", 1, 33, "", ""⟩]),
    (then_ ": f (n:Int -- r:Int) 1 prim + ; drop ;", [⟨"firth.syntax.invalid-declaration", 1, 33, "", ""⟩]),
    (": a (n:Int -- r:Int) locals { n_x } { n_x } ;\n: b (n:Int -- r:Int) locals { n_x } { true } ;", [
      ⟨"firth.syntax.underscore-in-name", 1, 31, "`n_x`", ""⟩]),
    (then_ "fn f (n:Int -- r:Int) 1 prim + ;", [⟨"firth.syntax.invalid-declaration", 1, 1, "`fn` does not start a declaration.", ""⟩]),
    (then_ "vocab v { : f (n:Int -- r:Int) 1 prim + ;", [⟨"firth.syntax.unexpected-eof", 2, 22, "", ""⟩]),
    (then_ "vocab v { : f (n:Int -- r:Int) [ 1 ; ] prim + }", [
      ⟨"firth.syntax.definition-ended-early", 1, 36, "the `[` at line 1, column 32 is still open.", ""⟩]),
    (then_ "vocab v { : f (n:Int -- r:Int) 1 prim + ; } }", [⟨"firth.syntax.invalid-declaration", 1, 45, "", ""⟩]),
    (then_ "vocab v { vocab w { : f (n:Int -- r:Int) 1 prim + ; } }", [⟨"firth.syntax.nested-vocabulary", 1, 11, "", ""⟩]),
    (": f (forall ρ; ρ x:Int -- ρ y:Int) 1 ] prim + ;\nstruct Pair { x:Int }\n: main ( -- r:Int) 1 f ;", [
      ⟨"firth.syntax.invalid-item", 1, 38, "`]` closes nothing", ""⟩]),
    (String.join ((List.range 25).map fun i => s!": w{i} (n:Int -- r:Int 1 prim + ;\n"), [
      ⟨"firth.syntax.unexpected-eof", 26, 1, "", ""⟩]),
    (": The other words\nimport \"std:text.firth\";\n: f ( -- r:Int) 1 ;", [
      ⟨"firth.syntax.unexpected-token", 1, 7, "Unexpected `other`, expected `(`.", ""⟩]),
    (": z (n:Int -- r:Int) 1 prim +\n vocab v {\n  : g ( -- r:Int) true ;\n  }\n: last ( -- r:Int) true ;", [
      ⟨"firth.syntax.invalid-name", 2, 2, "", ""⟩]),
    ("vocab v {\n  fn a ( -- r:Int) 1 ;\n  : f ( -- r:Int) 1 ;\n}\n: g ( -- r:Int) 1 ;\n}\n: h ( -- r:Int) 1 ] ;", [
      ⟨"firth.syntax.invalid-declaration", 2, 3, "`fn` does not start a declaration.", ""⟩]),
    -- How the vocabularies close is not certain after a word whose brackets do
    -- not: here the `}` after the `;` may be the word's, or the last is missing.
    ("vocab v {\n  : f (n:Int -- r:Int) locals { n } { n ; }\n  : g ( -- r:Int) h ;\n  : h ( -- r:Int) 1 ;\n}\n: m ( -- r:Int) v.h ;", [
      ⟨"firth.syntax.definition-ended-early", 2, 41, "the `{` of a `locals` body at line 2, column 37 is still open.",
        "move this `;` to just after that `}`"⟩]),
    ("vocab v {\n  : f (n:Int -- r:Int) 1 ] prim + ;\n: g ( -- r:Int) true ;", [
      ⟨"firth.syntax.invalid-item", 2, 26, "`]` closes nothing", ""⟩])]
  -- Where the rest of the file can be read, a change is suggested.
  let searched : List (String × List Told) := [
    ("vocab geo { variant Box T { some:T none } }\n: f (n:Int -- r:Int) 1 ] prim + ;\n: g (x : geo.Box (Seq Int) -- r:Int) drop 1 ;\n: last ( -- r:Int) true ;", [
      ⟨"firth.syntax.invalid-item", 2, 24, "`]` closes nothing", "Likely the `]` at line 2, column 24 is one too many"⟩]),
    ("vocab v {\n  : f (n:Int -- r:Int) locals { n } { n ;\n}\n: g ( -- r:Int) true ;", [
      ⟨"firth.syntax.definition-ended-early", 2, 41, "is still open.", "Likely one `}` is missing after `n`"⟩]),
    -- Used in an arm of a `match`: of 1 and `none`, `total` is 10 with the `}`
    -- at the end, and 1 with it before `Opt`, where `x` is the outer one.
    (opt ++ ": total (forall ρ; ρ x:Int o:Opt Int -- ρ r:Int)\n  locals { x o }\n  { x 10 prim * locals { x }\n    { o Opt match {\n        some { y } [ y x prim + ]\n        none [ x ] } } ;", [
      ⟨"firth.syntax.definition-ended-early", 7, 24, "is still open.", "It does with other single changes too"⟩]),
    -- In a nested `locals`: of 1, `next` is 7 or 6.
    (": next (forall ρ; ρ n:Int -- ρ r:Int)\n  locals { n }\n  { n 1 prim + locals { n }\n    { 5 locals { k } { k n prim + } } ;", [
      ⟨"firth.syntax.definition-ended-early", 4, 39, "is still open.", "It does with other single changes too"⟩]),
    -- The same where the name hides a word: `use-it` of 1 is 6 or 12.
    (": n (forall ρ; ρ -- ρ r:Int) 7 ;\n: use-it (forall ρ; ρ n:Int -- ρ r:Int)\n  locals { n }\n  { n 5 locals { k }\n    { k prim + n prim + } ;", [
      ⟨"firth.syntax.definition-ended-early", 5, 27, "is still open.", "It does with other single changes too"⟩]),
    -- Other bodies that do not parse are left empty, and not reported.
    ("\n".intercalate ((List.range 9).map fun i => s!": w{i} ( -- r:Int) 1 ] ;") ++ "\n: z ( -- r:Int) true ;", [
      ⟨"firth.syntax.invalid-item", 1, 20, "every bracket that `w0` opened", "is one too many: remove it."⟩]),
    -- A name that is not known elsewhere: where the words end is not certain.
    (": f (n:Int -- r:Int) 1 ] prim + ;\n: g ( -- r:Int) nowhere ;", [
      ⟨"firth.syntax.invalid-item", 1, 24, "`]` closes nothing", "Remove a closing bracket that is not meant"⟩])] ++
    ["export nowhere;", "record Ab { x:Foo }", "use nowhere;", ": f ( -- r:Int) 1 ;", "vocab v { : g ( -- r:Int) 1 ;"].map fun next =>
      (": f (n:Int -- r:Int) 1 ] prim + ;\n" ++ next, [
        ⟨"firth.syntax.invalid-item", 1, 24, "`]` closes nothing", "Remove a closing bracket that is not meant"⟩])
  -- One mistake each, which earlier versions of this report gave a second,
  -- false report for, or a worse hint.
  let single : List (String × List Told) := [
    ("vocab core {\n  : add-one (x:Int -- r:Int)\n    locals { x } { x 1 prim + ; } ;\n  : two ( -- r:Int) 2 ;\n}", [
      ⟨"firth.syntax.definition-ended-early", 3, 31, "column 18 is still open.", "delete this `;` and keep the `;` that ends the word after that `}`."⟩]),
    ("vocab m {\n  : f (n:Int -- r:Int) locals { n } { n 1 prim +; };\n  : g ( -- r:Int) 2 ;\n}", [
      ⟨"firth.syntax.definition-ended-early", 2, 49, "column 37 is still open.", "delete this `;` and keep the `;` that ends the word after that `}`."⟩]),
    ("vocab m {\n  : f (b:Bool -- r:Int) [ 1; ] [ 2; ] if ;\n  : g ( -- r:Int) 2 ;\n}", [
      ⟨"firth.syntax.definition-ended-early", 2, 28, "the `[` at line 2, column 25 is still open.", "delete this `;`"⟩]),
    ("vocab core {\n  : two ( -- r:Int) 2 } ;\n: main ( -- r:Int) core.two ;\nexport main;", [
      ⟨"firth.syntax.invalid-item", 2, 23, "`}` closes nothing", "If the word ends here, write its `;` first."⟩]),
    ("vocab a {\n  : f ( -- r:Int) 1 } ;\n: g ( -- r:Int) 2 ;\nvocab b {\n  : h ( -- r:Int) g ;\n}", [
      ⟨"firth.syntax.invalid-item", 2, 21, "`}` closes nothing", "If the word ends here, write its `;` first."⟩]),
    ("record Item { name:Text quantity:Int }\n: f (record:Item -- r:Int) locals { record } { ; record Item.quantity } ;\n: g ( -- r:Int) 2 ;", [
      ⟨"firth.syntax.definition-ended-early", 2, 48, "column 46 is still open.", "delete this `;`"⟩]),
    (opt ++ ": f (variant:Opt Int -- r:Int) locals { variant } { ; variant Opt match { some { y } [ y ] none [ 0 ] } } ;\n: g ( -- r:Int) 2 ;", [
      ⟨"firth.syntax.definition-ended-early", 2, 53, "column 51 is still open.", "delete this `;`"⟩]),
    (": f ( -- r:Int) 1 ] ; record record prim + prim + ;\n: record ( -- r:Int) 1 ;", [
      ⟨"firth.syntax.invalid-item", 1, 19, "`]` closes nothing", "Remove a closing bracket"⟩]),
    (": f ( -- r:Int) 1 ]\nvariant Colour { red green }\n;\n: g ( -- r:Int) 2 ;", [
      ⟨"firth.syntax.invalid-item", 1, 19, "`]` closes nothing", ""⟩]),
    (": f (x:Int -- r:Int) locals { x } { x ; }\n: g ( -- r:Int) 2 ;", [
      ⟨"firth.syntax.definition-ended-early", 1, 39, "is still open.", "move this `;` to just after that `}`"⟩]),
    -- With a `}` before the `;` the word type-checks, but the next `}` closes
    -- the vocabulary, and `v.g` and `a.g` are no words.
    ("vocab v {\n  : f (x:Int -- r:Int) locals { x } { x ; }\n  : g ( -- r:Int) 2 ;\n: h ( -- r:Int) v.g ;", [
      ⟨"firth.syntax.definition-ended-early", 2, 41, "is still open.", "move this `;` to just after that `}`"⟩]),
    ("vocab a {\n  : f (x:Int -- r:Int) locals { x } { x ; }\n  : g ( -- r:Int) 2 ;\nvocab b {\n  : h ( -- r:Int) a.g ;\n}", [
      ⟨"firth.syntax.definition-ended-early", 2, 41, "is still open.", "move this `;` to just after that `}`"⟩]),
    -- Comments of other languages, and strings without their first quote.
    (": f (n:Int -- r:Int) -- adds one; use it with care\n  1 prim + ;\n: g ( -- r:Int) 2 ;", [
      ⟨"firth.syntax.invalid-item", 1, 22, "`--` cannot start an item", "A definition looks like"⟩]),
    (": f (n:Int -- r:Int)\n  // the sum; record it below\n  1 prim + ;\n: g ( -- r:Int) 2 ;", [
      ⟨"firth.syntax.invalid-item", 2, 3, "`/` cannot start an item", ""⟩]),
    (": f (n:Int -- r:Int)\n  /* the sum; use it once */\n  1 prim + ;\n: g ( -- r:Int) 2 ;", [
      ⟨"firth.syntax.invalid-item", 2, 3, "`/` cannot start an item", ""⟩]),
    ("vocab m {\n  : f (b:Bool -- r:Int) { return 1; } ;\n  : g ( -- r:Int) 2 ;\n}", [
      ⟨"firth.syntax.invalid-sequence-element", 2, 27, "`return`", ""⟩]),
    ("vocab css {\n  : rule ( -- r:Text) p { color red; }\" ;\n  : g ( -- r:Int) 1 ;\n}", [
      ⟨"firth.syntax.invalid-sequence-element", 2, 27, "`color`", ""⟩]),
    (": usage ( -- r:Text) { int main; : name type\" ;\n: g ( -- r:Int) 1 ;", [
      ⟨"firth.syntax.invalid-sequence-element", 1, 24, "`int`", ""⟩]),
    (": usage ( -- r:Text) Words end in prim ; record them\" ;\n: g ( -- r:Int) 1 ;", [
      ⟨"firth.syntax.invalid-name", 1, 40, "Unexpected `;`", ""⟩]),
    (": f (n:Int -- r:Int) locals { n } { (n 1 prim +) } ;\n: g ( -- r:Int) true ;", [
      ⟨"firth.syntax.parenthesis-in-body", 1, 37, "`(` is not allowed", ""⟩])]
  let cases : List (String × List Told) := [
    -- One too few, with a type error in the next word.
    (sum "] if }" ++ twice, [
      ⟨"firth.syntax.invalid-item", 6, 36, "`]` cannot close the `{` of a `locals` body at line 6, column 7, which is still open.",
        "Likely one `}` is missing among the closing brackets that start at line 6, column 36: write them as `} ] if };`. With that, `sum` type-checks."⟩]),
    -- One too many.
    (sum "} } ] if }" ++ twice, [
      ⟨"firth.syntax.invalid-item", 6, 38, "`}` cannot close the `[` at line 5, column 5, which is still open.",
        "Likely there is one `}` too many among the closing brackets that start at line 6, column 36: write them as `} ] if };`. With that, `sum` type-checks."⟩]),
    -- The two in the wrong order.
    (sum "] if } }" ++ twice, [
      ⟨"firth.syntax.invalid-item", 6, 36, "`]` cannot close the `{` of a `locals` body at line 6, column 7, which is still open.",
        "Likely `] if` and `}` are in the wrong order among the closing brackets that start at line 6, column 36: write them as `} ] if };`. With that, `sum` type-checks."⟩]),
    -- A `] if` too few in a chain, and one with a `}` in its place.
    (grade "] if ] if }" ++ main, [
      ⟨"firth.syntax.invalid-item", 5, 42, "`}` cannot close the `[` at line 4, column 5, which is still open.",
        "Likely one `] if` is missing among the closing brackets that start at line 5, column 32: write them as `] if ] if ] if };`. With that, `grade` type-checks."⟩]),
    (grade "] if ] if } }" ++ main, [
      ⟨"firth.syntax.invalid-item", 5, 42, "`}` cannot close the `[` at line 4, column 5, which is still open.",
        "Likely a `}` stands where a `] if` belongs among the closing brackets that start at line 5, column 32: write them as `] if ] if ] if };`. With that, `grade` type-checks."⟩]),
    -- Nothing is open for the last `}`.
    (grade "] if ] if ] if } }" ++ main, [
      ⟨"firth.syntax.invalid-item", 5, 49, "`}` closes nothing: every bracket that `grade` opened is closed before it.",
        "Likely there is one `}` too many among the closing brackets that start at line 5, column 32: write them as `] if ] if ] if };`. With that, `grade` type-checks."⟩]),
    -- The bracket that is missing is on the line before: the next one starts
    -- as far left as the `[` that is open.
    (": pickn (forall ρ; ρ b:Bool n:Int -- ρ r:Int)\n  locals { b n }\n  { b\n    [ n 1 prim +\n    [ n ] if };", [
      ⟨"firth.syntax.invalid-item", 5, 14, "`}` cannot close the `[` at line 4, column 5, which is still open.",
        "Likely one `]` is missing after `+`, at line 4, column 17: write `]` there. With that, `pickn` type-checks."⟩]),
    -- The bracket to replace, or to leave out, is the only one there.
    (": pickr (forall ρ; ρ b:Bool n:Int -- ρ r:Int)\n  locals { b n }\n  { b\n    [ n 1 prim + }\n    [ n ] if };", [
      ⟨"firth.syntax.invalid-item", 4, 18, "`}` cannot close the `[` at line 4, column 5, which is still open.",
        "Likely a `}` stands where a `]` belongs among the closing brackets that start at line 4, column 18: write them as `]`. With that, `pickr` type-checks."⟩]),
    (": inc (forall ρ; ρ n:Int -- ρ r:Int) 1 } prim + ;", [
      ⟨"firth.syntax.invalid-item", 1, 40, "`}` closes nothing: every bracket that `inc` opened is closed before it.",
        "Likely the `}` at line 1, column 40 is one too many: remove it. With that, `inc` type-checks."⟩]),
    -- The word has another error, so no change is known to be meant.
    (": f (forall ρ; ρ n:Int -- ρ r:Int)\n  locals { n }\n  { n 0 prim = [ true ] [ n ] if ;", [
      ⟨"firth.syntax.definition-ended-early", 3, 34, "the `{` of a `locals` body at line 3, column 3 is still open.",
        "No single change of a closing bracket that was tried makes `f` type-check: there may be another mistake in it. Close each open bracket first, innermost first. Open here: the `{` of a `locals` body at line 3, column 3. If it is the `}` of the innermost that is missing, it belongs between there and here."⟩]),
    -- The place between two items of a line that the types allow.
    (": up (forall ρ; ρ n:Int -- ρ r:Int)\n  locals { n } { n [ 1 prim + call };", [
      ⟨"firth.syntax.invalid-item", 2, 36, "`}` cannot close the `[` at line 2, column 20, which is still open.",
        "Likely one `]` is missing after `+`, at line 2, column 30: write `]` there. With that, `up` type-checks."⟩]),
    -- The last word of a vocabulary: the `}` after its `;` is the vocabulary's.
    ("vocab v {\n  : same (forall ρ; ρ n:Int -- ρ r:Int)\n    locals { n } { n ;\n}", [
      ⟨"firth.syntax.definition-ended-early", 3, 22, "the `{` of a `locals` body at line 3, column 18 is still open.",
        "Likely one `}` is missing after `n`, at line 3, column 21: write `}` there. With that, `same` type-checks."⟩]),
    -- After the body `n` is the word, so where the body ends matters: `main`
    -- of 2 is 5 with the `}` before the second `n`, and 4 with it before `;`.
    (": n (forall ρ; ρ -- ρ r:Int) 3 ;\n: main (forall ρ; ρ n:Int -- ρ r:Int) locals { n } { n n prim + ;", [
      ⟨"firth.syntax.definition-ended-early", 2, 65, "the `{` of a `locals` body at line 2, column 52 is still open.",
        "More than one single change of a closing bracket would make `main` type-check, so none is suggested."⟩]),
    -- Used in a branch: of 3, `next` is 4 with the `}` before the `;`, and 3
    -- with it after `last`, where `n` is the outer one.
    (": next (forall ρ; ρ n:Int -- ρ r:Int)\n  locals { n }\n  { n 1 prim + n 9 prim = locals { n last }\n    { last [ 0 ] [ n ] if };", [
      ⟨"firth.syntax.definition-ended-early", 4, 28, "the `{` of a `locals` body at line 3, column 3 is still open.",
        "More than one single change of a closing bracket would make `next` type-check, so none is suggested."⟩]),
    -- The same of an outer local.
    (": main (forall ρ; ρ a:Int n:Int -- ρ r:Int) locals { a n } { a locals { n } { n n prim + } ;", [
      ⟨"firth.syntax.definition-ended-early", 1, 92, "the `{` of a `locals` body at line 1, column 60 is still open.",
        "More than one single change of a closing bracket would make `main` type-check, so none is suggested."⟩]),
    -- The lines of a `locals` body in the column of its `{`.
    (": zero (forall ρ; ρ n:Int -- ρ r:Int)\n  locals { n }\n  { n 0 prim =\n  [ 1 ]\n  [ n ] if ;", [
      ⟨"firth.syntax.definition-ended-early", 5, 12, "the `{` of a `locals` body at line 3, column 3 is still open.",
        "Likely one `}` is missing among the closing brackets that start at line 5, column 7: write them as `] if };`. With that, `zero` type-checks."⟩]),
    -- Three changes type-check, and leave 12, 11 and 1 for 0. No line is
    -- indented, so nothing tells which is meant.
    (": main (forall ρ; ρ n:Int -- ρ r:Int)\ndup 0 prim = [\ndrop 1 ] [\n1 prim = [ 2 ] [ 3 ] if\n10 prim + ;", [
      ⟨"firth.syntax.definition-ended-early", 5, 11, "the `[` at line 3, column 10 is still open.",
        "More than one single change of a closing bracket would make `main` type-check, so none is suggested. Close each open bracket first, innermost first. Open here: the `[` at line 3, column 10. If it is the `]` of the innermost that is missing, it belongs between there and here."⟩]),
    -- Indented, the lines tell: `10 prim +` is not inside the second branch.
    (": main (forall ρ; ρ n:Int -- ρ r:Int)\n  dup 0 prim =\n  [ drop 1 ]\n  [ 1 prim =\n    [ 2 ]\n    [ 3 ] if\n  10 prim + ;", [
      ⟨"firth.syntax.definition-ended-early", 7, 13, "the `[` at line 4, column 3 is still open.",
        "Likely one `] if` is missing among the closing brackets that start at line 6, column 9: write them as `] if ] if`. With that, `main` type-checks. It does with other single changes too; this one fits the indentation of the lines best."⟩]),
    -- Indented, but no line tells which: the `] if` may go after the `if` or
    -- before the `;`, and the same with a line that is deeper for no reason.
    (": main (forall ρ; ρ n:Int -- ρ r:Int)\n  dup 0 prim =\n    [ drop 1 ]\n    [ 1 prim = [ 2 ] [ 3 ] if 10 prim + 20 prim + ;", [
      ⟨"firth.syntax.definition-ended-early", 4, 51, "the `[` at line 4, column 5 is still open.",
        "More than one single change of a closing bracket would make `main` type-check, so none is suggested."⟩]),
    (": main (forall ρ; ρ n:Int -- ρ r:Int)\n  dup 0 prim = [ drop 1 ] [\n  1 prim = [ 2 ] [ 3 ] if\n    10 prim + ;", [
      ⟨"firth.syntax.definition-ended-early", 4, 15, "the `[` at line 2, column 27 is still open.",
        "More than one single change of a closing bracket would make `main` type-check, so none is suggested."⟩]),
    -- The last line is deeper than the branch above it, which closed, so it
    -- belongs inside the second one.
    (": main (forall ρ; ρ n:Int -- ρ r:Int)\n  dup 0 prim =\n  [ drop 1 ]\n  [ 1 prim = [ 2 ] [ 3 ] if\n    10 prim + ;", [
      ⟨"firth.syntax.definition-ended-early", 5, 15, "the `[` at line 4, column 3 is still open.",
        "Likely one `] if` is missing after `+`, at line 5, column 14: write `] if` there."⟩]),
    -- The last line is not as deep as the line of the open `[`, so it comes after it.
    (": main (forall ρ; ρ n:Int -- ρ r:Int)\n  dup 0 prim =\n    [ drop 1 ]\n    [ 1 prim = [ 2 ] [ 3 ] if\n  10 prim + ;", [
      ⟨"firth.syntax.definition-ended-early", 5, 13, "the `[` at line 4, column 5 is still open.",
        "Likely one `] if` is missing among the closing brackets that start at line 4, column 26: write them as `] if ] if`."⟩]),
    -- Refused for the instances it would need, which only the calls of the
    -- word with its body show.
    (": deeper (forall ρ T; ρ a:T n:Int -- ρ r:Int)\n  locals { a n }\n  { n 0 prim = [ 0 ] [ prim seq.empty a prim seq.push n 1 prim - deeper ] if;", [
      ⟨"firth.syntax.definition-ended-early", 3, 77, "is still open.", "No single change of a closing bracket that was tried makes `deeper` type-check"⟩]),
    (": back (forall ρ T; ρ a:T n:Int -- ρ r:Int) deeper ;\n: deeper (forall ρ T; ρ a:T n:Int -- ρ r:Int)\n  locals { a n }\n  { n 0 prim = [ 0 ] [ prim seq.empty a prim seq.push n 1 prim - back ] if;", [
      ⟨"firth.syntax.definition-ended-early", 4, 75, "is still open.", "Close each open bracket first"⟩]),
    -- Two closing brackets too many.
    (": main (forall ρ; ρ n:Int -- ρ r:Int)\n  0 prim = [ 1 ] ] [ 2 ] if ] if ;", [
      ⟨"firth.syntax.invalid-item", 2, 18, "`]` closes nothing", "No single change of a closing bracket that was tried makes `main` type-check"⟩]),
    -- A label with a space before its `:` starts no definition.
    (": f (xs : Seq (Seq Int) -- ys : Seq (Seq Int)) } ;\n: g (x:Int -- y:Int) 1 prim + ;", [
      ⟨"firth.syntax.invalid-item", 1, 48, "`}` closes nothing: every bracket that `f` opened is closed before it.",
        "Likely the `}` at line 1, column 48 is one too many: remove it. With that, `f` type-checks."⟩]),
    -- A type that is none in the stack effect, and a bracket in the body. No
    -- body would do.
    (": f (x:Foo -- y:Int) 1 ] ;", [
      ⟨"firth.syntax.invalid-item", 1, 24, "`]` closes nothing: every bracket that `f` opened is closed before it.",
        "No single change of a closing bracket that was tried makes `f` type-check: there may be another mistake in it."⟩]),
    -- The syntax error alone is reported, not the field's unknown type.
    ("record Aa { x:Foo }\n: f (-- r:Int) 1 ] ;", [
      ⟨"firth.syntax.invalid-item", 2, 18, "`]` closes nothing", ""⟩]),
    -- A word without its `;`: where it ends is not certain, so its report is
    -- the only one.
    ("vocab m {\n  : a (forall ρ; ρ x:Int -- ρ y:Int) 1 prim +\n  : b (forall ρ; ρ x:Int -- ρ y:Int) dup ;\n  : c (forall ρ; ρ x:Int -- ρ y:Int) [ 1 ;\n}\n: main ( -- r:Int) true ;", [
      ⟨"firth.syntax.invalid-item", 3, 3, "`:` starts the next definition here, but no `;` has ended `a`.", "End the word with `;` after `+`, at line 2, column 46."⟩]),
    ("vocab m {\n  : b (forall ρ; ρ x:Int -- ρ y:Int) dup ;\n  : c (forall ρ; ρ x:Int -- ρ y:Int) 1 prim +\n}\n: main ( -- r:Int) true ;", [
      ⟨"firth.syntax.invalid-item", 4, 1, "`}` closes nothing", "If the word ends here, write its `;` first."⟩]),
    -- After an error in a stack effect no other word is checked either.
    ("vocab m {\n  : a (forall ρ; ρ x -- ρ y:Int) 1 prim +\n  : b (forall ρ; ρ x:Int -- ρ y:Int) dup ;\n}\n: main ( -- r:Int) true ;", [
      ⟨"firth.syntax.unexpected-token", 2, 22, "expected `:`", ""⟩]),
    -- A name cut by a space: who calls the whole name has no mistake.
    (": sum list (forall ρ; ρ xs:Seq Int -- ρ n:Int)\n  0 [ prim + ] fold ;\n: main ( -- r:Int) { 1 2 3 } sum-list ;\n: twice ( -- r:Int) { 1 2 3 } sum-list 2 prim * ;", [
      ⟨"firth.syntax.unexpected-token", 1, 7, "Unexpected `list`, expected `(`.", ""⟩]),
    (": f 1 prim + ;\n: h (n:Int -- r:Int) f ;\n: g (-- r:Int) true ;", [
      ⟨"firth.syntax.unexpected-token", 1, 5, "Unexpected `1`, expected `(`.", ""⟩]),
    -- A definition whose head is wrong, after a word that is broken itself.
    (": f (forall ρ; ρ x:Int -- ρ y:Int) 1 ] prim + ;\ncounts-from (forall ρ; ρ x:Int -- ρ y:Int) 1 prim + ;\n: main ( -- r:Int) 1 counts-from f ;", [
      ⟨"firth.syntax.invalid-item", 1, 38, "`]` closes nothing", ""⟩]),
    ("vocab v {\n  : f (n:Int -- r:Int) [ 1 ;\n  fn g (n:Int -- r:Int) 1 prim + ;\n}", [
      ⟨"firth.syntax.definition-ended-early", 2, 28, "is still open", ""⟩]),
    -- The rest of a word after a `;` too early is no such definition.
    (": f (n:Int -- r:Int)\n0 prim = [ 1 ;\n] [ 2 ] if ;", [
      ⟨"firth.syntax.definition-ended-early", 2, 14, "is still open", ""⟩]),
    (": f (n:Int -- r:Int)\n0 prim = [ 1 ;\ndrop 2 ] [ 2 ] if ;", [
      ⟨"firth.syntax.definition-ended-early", 2, 14, "is still open", ""⟩]),
    -- A mistyped first import and a mistyped vocabulary.
    ("Import \"std:option.firth\";\nimport \"std:text.firth\";\n: f ( -- r:Int) 1 ;", [
      ⟨"firth.syntax.invalid-declaration", 1, 1, "", ""⟩]),
    ("vocabulary geo {\n  : f ( -- r:Int) 1 ;\n  : k ( -- r:Int) 2 ;\n}", [
      ⟨"firth.syntax.invalid-declaration", 1, 1, "", ""⟩]),
    -- A `;` or a `}` for the `:` of a definition, and one `:` too many.
    (": f ( -- r:Int) g ;\n; g ( -- r:Int) 1 ;", [⟨"firth.syntax.invalid-declaration", 2, 1, "", ""⟩]),
    ("vocab v {\n  : f ( -- r:Int) 1 ;\n  } g ( -- r:Int) 1 ;\n}", [
      ⟨"firth.syntax.invalid-declaration", 3, 5, "", ""⟩]),
    (": f\n  (forall ρ; : a:Int b:Int -- ρ r:Int)\n  drop ;", [⟨"firth.syntax.expected-name", 2, 14, "", ""⟩]),
    -- One report for a mistake inside or at the end of a stack effect, and
    -- where the input ends inside a vocabulary's word.
    (": f (a:Seq My_type -- r:Int) drop 1 ;", [⟨"firth.syntax.underscore-in-name", 1, 12, "`My_type`", ""⟩]),
    (": main ( -- r:Int)", [⟨"firth.syntax.unexpected-eof", 1, 19, "expected `;`", ""⟩]),
    ("vocab v {\n  : f ( -- r:Int) 1 ;\n  : g ( -- r:Int)", [⟨"firth.syntax.unexpected-eof", 3, 18, "expected `;`", ""⟩]),
    (": f (n:Int^banana -- r:Int) 1;\n: h (-- r:Int) true;", [
      ⟨"firth.syntax.invalid-usage", 1, 12, "", ""⟩]),
    (": lo ( n_max:Int -- r:Int ) 1 ;\n: hi ( n_max:Int -- r:Int ) 1 ;\n: a ( -- r:Int ) 1 lo ;\n: b ( -- r:Int ) 1 hi ;", [
      ⟨"firth.syntax.underscore-in-name", 1, 8, "`n_max`", ""⟩]),
    -- Two mistakes: no one change closes every bracket, and none is suggested.
    (": f (forall ρ; ρ n:Int -- ρ r:Int)\n  locals { n }\n  { n 0 prim =\n    [ n 1 prim = [ 1 ] [ 2 ] ]\n    [ [ 3 } ] if ;", [
      ⟨"firth.syntax.invalid-item", 5, 11, "`}` cannot close the `[` at line 5, column 7, which is still open.",
        "Close each open bracket first, innermost first. Open here: the `[` at line 5, column 7; the `[` at line 5, column 5; the `{` of a `locals` body at line 3, column 3."⟩]),
    (": one (forall ρ; ρ -- ρ r:Int) 1\n: two (forall ρ; ρ -- ρ r:Int) one true ;", [
      ⟨"firth.syntax.invalid-item", 2, 1, "`:` starts the next definition here, but no `;` has ended `one`.",
        "End the word with `;` after `1`, at line 1, column 33."⟩]),
    -- No other word is checked, as `h` shows: it has a type error.
    (": f (forall ρ; ρ n:Int -- ρ r:Int) [ ;\n: g (forall ρ; ρ -- ρ r:Int) 1 f ;\n: h (forall ρ; ρ -- ρ r:Int) true f ;", [
      ⟨"firth.syntax.definition-ended-early", 1, 38, "the `[` at line 1, column 36 is still open", ""⟩]),
    (": f (forall ρ; ρ n Int -- ρ r:Int) ;\n: g (forall ρ; ρ -- ρ r:Int) 1 f ;\n: h (forall ρ; ρ -- ρ r:Int) true ;", [
      ⟨"firth.syntax.unexpected-token", 1, 20, "expected `:`", ""⟩]),
    -- No word is checked where a type is not known.
    ("record Ab { x }\n: f (forall ρ; ρ a:Ab -- ρ) Ab.x drop ;\n: g (forall ρ; ρ -- ρ r:Int) true ;", [
      ⟨"firth.syntax.field-without-type", 1, 13, "", ""⟩]),
    -- Two bad words and a duplicate name.
    (": f (forall ρ; ρ -- ρ) [ ;\n: g (forall ρ; ρ -- ρ) ;\n: g (forall ρ; ρ -- ρ) ;", [
      ⟨"firth.syntax.definition-ended-early", 1, 26, "", ""⟩])] ++ stops ++ searched ++ single
  for (source, expected) in cases do
    if let some wrong := misreported (reportsOf source) expected then
      fail s!"brackets: {source}\n{wrong}"
  -- The comparison refuses a report one line or one column off, one that
  -- counts otherwise, one too many and one too few.
  let source := sum "] if }" ++ twice
  let right : Told := ⟨"firth.syntax.invalid-item", 6, 36, "", "Likely one `}` is missing"⟩
  for planted in [[{ right with line := 5 }], [{ right with column := 37 }],
      [{ right with hint := "Likely 2 `}` are missing" }], [], [right, right]] do
    if (misreported (reportsOf source) planted).isNone then
      fail "brackets: a wrong expected report was not noticed"
  -- A word that is too much work to try the changes on gets none, and one that is
  -- nested very deeply still gets its report.
  let chain := ": main (forall ρ; ρ n:Int -- ρ r:Int)\nlocals { n }\n{\nn 0 prim = [ 0 ]\n" ++
    String.join ((List.range 200).map fun i => s!"[ n {i + 1} prim = [ {7 * i} ]\n") ++ "[ 0 " ++
    String.join (List.replicate 200 "] if ") ++ "} ;"
  let deep := ": main (forall ρ; ρ -- ρ) " ++ String.join (List.replicate 20000 "[ ") ++ "} " ++
    String.join (List.replicate 20000 "] ") ++ ";"
  for source in [chain, deep] do
    match reportsOf source with
    | [report] => if ((encode report).splitOn "Likely").length > 1 || ((encode report).splitOn "single change").length > 1 ||
          ((encode report).splitOn "Open here").length < 2 then
          fail s!"brackets: a very large word: {(encode report).take 600}"
    | reports => fail s!"brackets: {reports.length} reports on a very large word"
  let words (count : Nat) (one : Nat → String) := String.join ((List.range count).map one)
  let hintOf (source : String) : IO String := match reportsOf source with
    | [report] => pure (hintIn report)
    | reports => fail s!"brackets: {reports.length} reports on {source.take 200}"
  -- The sizes past which nothing is looked for: each is allowed, and one more
  -- is not (`Brackets.Size.most` and the limits after it).
  let last := ": last ( -- r:Int) 1 ] ;"
  let ints (count : Nat) := words count fun i => s!" a{i}:Int"
  let sizes : List (String × String × String) := [
    ("compositions", ": last ( -- r:Int) [ ]" ++ words 4 (fun _ => " dup compose") ++ " drop 1 ] ;",
      ": last ( -- r:Int) [ ]" ++ words 5 (fun _ => " dup compose") ++ " drop 1 ] ;"),
    ("items in a body", ": last ( -- r:Int) 1" ++ words 748 (fun _ => " 1 drop") ++ " ] ;",
      ": last ( -- r:Int) 1" ++ words 749 (fun _ => " 1 drop") ++ " ] ;"),
    ("values on a stack", ": last ( -- r:Int)" ++ words 100 (fun _ => " 1") ++ words 99 (fun _ => " drop") ++ " ] ;",
      ": last ( -- r:Int)" ++ words 101 (fun _ => " 1") ++ words 100 (fun _ => " drop") ++ " ] ;"),
    -- The stack effect has three tokens for each input, and eight others.
    ("a stack effect", s!": g (forall ρ; ρ{ints 78} -- ρ) ;\n{last}", s!": g (forall ρ; ρ{ints 82} -- ρ) ;\n{last}"),
    ("fields", s!"record Wide \{{ints 331} }\n{last}", s!"record Wide \{{ints 333} }\n{last}"),
    ("cases", "variant Wide {" ++ words 990 (fun i => s!" a{i}") ++ s!" }\n{last}",
      "variant Wide {" ++ words 997 (fun i => s!" a{i}") ++ s!" }\n{last}"),
    ("type parameters", "record Wide" ++ words 245 (fun i => s!" T{i}") ++ " {" ++ words 245 (fun i => s!" a{i}:T{i}") ++ s!" }\n{last}",
      "record Wide" ++ words 251 (fun i => s!" T{i}") ++ " {" ++ words 251 (fun i => s!" a{i}:T{i}") ++ s!" }\n{last}"),
    ("types that hold another", "record Aa0 { x:Int }\n" ++ words 124 (fun i => s!"record Aa{i + 1} \{ x:Aa{i} }\n") ++ last,
      "record Aa0 { x:Int }\n" ++ words 143 (fun i => s!"record Aa{i + 1} \{ x:Aa{i} }\n") ++ last),
    ("exports", words 100 (fun i => s!"export w{i};\n: w{i} ( -- r:Int) {i} ;\n") ++ last,
      words 101 (fun i => s!"export w{i};\n: w{i} ( -- r:Int) {i} ;\n") ++ last),
    ("`use` lines", words 8 (fun i => s!"vocab v{i} \{ : w ( -- r:Int) {i} ; }\nuse v{i} as a{i};\n") ++ last,
      words 9 (fun i => s!"vocab v{i} \{ : w ( -- r:Int) {i} ; }\nuse v{i} as a{i};\n") ++ last),
    ("a name", ": " ++ words 300 (fun _ => "n") ++ s!" ( -- ) ;\n{last}", ": " ++ words 301 (fun _ => "n") ++ s!" ( -- ) ;\n{last}"),
    ("a number", ": last ( -- r:Int) 1" ++ words 299 (fun _ => "0") ++ " drop 1 ] ;", ": last ( -- r:Int) 1" ++ words 300 (fun _ => "0") ++ " drop 1 ] ;"),
    -- Ten tokens each, and ten in the last word.
    ("tokens", words 4160 (fun i => s!": w{i} ( -- r:Int) 1 ;\n") ++ last, words 5000 (fun i => s!": w{i} ( -- r:Int) 1 ;\n") ++ last),
    ("characters", "\\ " ++ words 199000 (fun _ => "c") ++ s!"\n{last}", "\\ " ++ words 200000 (fun _ => "c") ++ s!"\n{last}")]
  for (what, allowed, over) in sizes do
    let (allowed, over) := (← hintOf allowed, ← hintOf over)
    if !says allowed "single change" && !says allowed "Likely" then fail s!"brackets: no search with fewer {what}: {allowed}"
    if says over "single change" || says over "Likely" then fail s!"brackets: a search with too many of {what}: {over}"
  -- Files that took seconds or all memory before there were such sizes.
  let call := ": h ( -- r:Int) 1 ;\n: last ( -- r:Int)"
  let wide (count : Nat) := s!"({ints count} --{ints count})"
  let long := words 1000 fun _ => "n"
  for (what, source) in [
      ("calls that pile up", call ++ words 10000 (fun _ => " h") ++ " ] ;"),
      ("literals", ": last (n:Int -- r:Int) locals { n } { n" ++ words 40000 (fun _ => " 1") ++ " ;"),
      ("wide calls", s!": g {wide 300} ;\n: last {wide 300}" ++ words 50000 (fun _ => " g") ++ " [ 1 ] ] drop ;"),
      ("a wide type of its own", s!": nop ( -- ) ;\n: last (q:[{ints 1000} -- ] -- q:[{ints 1000} -- ] f:[ -- ]) [" ++ words 600 (fun _ => " nop") ++ " ;"),
      ("a long name", s!": {long} ( -- ) ;\n: last ( -- f:[ -- ]) [" ++ words 850 (fun _ => s!" {long}") ++ " ;"),
      ("a long number", ": last ( -- f:[ -- ]) [ " ++ words 20000 (fun _ => "9") ++ words 300 (fun _ => " drop 1") ++ " drop ;"),
      ("a generic record", "record Wide" ++ words 2000 (fun i => s!" T{i}") ++ " {" ++ words 2000 (fun i => s!" a{i}:T{i}") ++ s!" }\n{last}"),
      ("a large record", s!"record Wide \{{ints 8000} }\n{last}"),
      ("records in records", "record Aa0 { x:Int }\n" ++ words 4000 (fun i => s!"record Aa{i + 1} \{ x:Aa{i} }\n") ++ last),
      ("many exports", words 5000 (fun i => s!"export w{i};\n: w{i} ( -- r:Int) {i} ;\n") ++ last),
      ("many `use` lines", words 300 (fun i => s!"vocab v{i} \{ : w ( -- r:Int) {i} ; }\nuse v{i} as a{i};\n") ++
        words 300 (fun i => s!": x{i} ( -- r:Int) 0" ++ words 20 (fun j => s!" a{j}.w prim +") ++ " ;\n") ++ last),
      ("many locals", ": last ( -- r:Int) locals {" ++ words 10000 (fun i => s!" n{i}") ++ " } {" ++ words 10000 (fun i => s!" n{i}") ++ " } ] ;")] do
    let hint ← hintOf source
    if says hint "single change" || says hint "Likely" then fail s!"brackets: a search with {what}: {hint}"
  -- Each change is little work here, and all of them together too much. What is
  -- counted for it is, in turn: what erasure refuses, what the type check refuses,
  -- what is accepted, the lookup of names, and reading.
  let nop := ": nop (forall ρ; ρ -- ρ) ;\n"
  for (what, source) in [
      ("refused by erasure", s!"{nop}: last ( -- r:Int)" ++ words 80 (fun _ => " 1") ++ words 80 (fun _ => " drop") ++ words 200 (fun _ => " 1 drop") ++
        " drop [" ++ words 100 (fun _ => " nop") ++ " ;"),
      ("refused by the check", s!"{nop}: last (b:Bool -- r:Int) [" ++ words 60 (fun _ => " true") ++ words 500 (fun _ => " nop") ++ " prim + ;"),
      -- Too much only with the last change, which must not be checked first.
      ("the last one", s!"{nop}: last (b:Bool -- r:Int) [" ++ words 60 (fun _ => " true") ++ words 180 (fun _ => " nop") ++ " prim + ;"),
      -- Each is checked twice, and all of them once would do.
      ("accepted", s!"{nop}: last (forall ρ; ρ -- ρ f:[ ρ -- ρ ])" ++ words 30 (fun _ => " 1") ++ words 250 (fun _ => " nop") ++
        words 30 (fun _ => " drop") ++ " [" ++ words 60 (fun _ => " nop") ++ " ;"),
      ("names", words 4000 (fun i => s!": w{i} ( -- r:Int) 1 ;\n") ++ ": last ( -- r:Int) [ 0" ++ words 40 (fun i => s!" w{i} prim +") ++ " ;"),
      ("reading", ": last ( -- r:Int) [" ++ words 140 (fun _ => " \"" ++ words 290 (fun _ => "s") ++ "\" drop") ++ " ;"),
      ("types of many parts", "record Two A B { x:A y:B }\n" ++ nop ++ ": last ( -- f:[ -- ] ) 1" ++ words 9 (fun _ => " dup Two.pack") ++
        words 80 (fun _ => " dup") ++ words 81 (fun _ => " drop") ++ " [" ++ words 50 (fun _ => " nop") ++ " ;"),
      ("effects of many values", ": p (forall ρ; ρ -- ρ" ++ ints 45 ++ s!") ;\n{nop}: last ( -- f:[ -- ]) [ p p ]" ++ words 20 (fun _ => " dup") ++
        words 21 (fun _ => " drop") ++ " [" ++ words 50 (fun _ => " nop") ++ " ;")] do
    let hint ← hintOf source
    if says hint "single change" || says hint "Likely" then fail s!"brackets: too much work, {what}: {hint}"
  -- What a hint says to do, done: the file is read to its end, and the word is accepted.
  let rest := ": last ( -- r:Int) [ 1 ] locals { f } { [ f call ] call } 2 prim +;"
  let goods := [sum "} ] if }" ++ rest, grade "] if ] if ] if }" ++ rest,
    opt ++ ": get (o:Opt Int -- r:Int)\n  Opt match {\n    some { x } [ x 0 prim = [ 1 ] [ x ] if ]\n    none [ 0 [ 1 prim + ] call ]\n  };\n" ++ rest,
    ": f (b:Bool -- r:Int)\n  locals { b }\n  { b [ 1 [ 4 prim + ] call ] [ b [ 2 ] [ 3 ] if ] if };\nvocab v {\n  : h (b:Bool -- r:Int) [ 1 ] [ 2 ] if 3 prim +;\n}\n: g ( -- r:Int) 2;"]
  let mut followed := 0
  let mut added := 0
  for good in goods do
    if let .failure reports := elaboratePipeline pipelineContext good agentConfig then fail s!"brackets: {good}\n{reports.map encode}"
    for at_ in List.range good.length do
      let character := ((good.toList[at_]?).map (·.toString)).getD ""
      if !["]", "}", ";"].contains character then continue
      for instead in ["", "]", "}", ";", character ++ character, "] if"] do
        let broken := String.ofList (good.toList.take at_) ++ instead ++ String.ofList (good.toList.drop (at_ + 1))
        let [report] := reportsOf broken | continue
        let hint := hintIn report
        if !says hint "Likely" then continue
        let some changed := follow broken hint | fail s!"brackets: cannot do what the hint says: {hint}"
        followed := followed + 1
        if says hint "the word" then added := added + 1
        if let .failure reports := elaboratePipeline pipelineContext changed agentConfig then
          fail s!"brackets: {broken}\n{hint}\nleaves {changed}\n{reports.map encode}"
  if followed < 100 || added < 20 then fail s!"brackets: only {followed} hints were followed, {added} with a `;`"
  for (source, expected) in [
      (": f ( -- r:Int ) 1 ]\n: g ( -- r:Int ) 2 ;", "Likely the `]` at line 1, column 20 stands where the `;` of the word belongs: write `;` in its place."),
      (": g ( -- r:Int ) 2 ;\n: f ( -- r:Int ) 3 [ 4 prim + ] call }", "Likely the `}` at line 2, column 38 stands where the `;` of the word belongs: write `;` in its place."),
      (": f ( -- r:Int ) [ 1 call 2 prim +\n: g ( -- r:Int ) 2 ;",
        "Likely one `]` is missing after `1`, at line 1, column 21: write `]` there. End the word with `;` after `+`, at line 1, column 35."),
      (": f ( -- r:Int ) 1 ] 2 prim +\n: g ( -- r:Int ) 2 ;",
        "Likely the `]` at line 1, column 20 is one too many: remove it. End the word with `;` after `+`, at line 1, column 30.")] do
    let hint ← hintOf source
    if !says hint expected then fail s!"brackets: {source}\nexpected {expected}\n{hint}"
    let some changed := follow source hint | fail s!"brackets: cannot do what the hint says: {hint}"
    if let .failure reports := elaboratePipeline pipelineContext changed agentConfig then
      fail s!"brackets: {hint}\nleaves {changed}\n{reports.map encode}"
  -- With the change its hint gives, the word is accepted.
  match elaboratePipeline pipelineContext (sum "} ] if }") agentConfig with
  | .success _ => pure ()
  | .failure reports => fail s!"brackets: the repaired word is refused: {reports.map encode}"
where
  hintIn (envelope : Envelope) : String := match envelope.body with
    | .diagnostic body => ((body.messageParams.getObjValD "hint").getStr?.toOption).getD ""
    | _ => ""
  says (text part : String) : Bool := (text.splitOn part).length > 1
  /-- `source` after the edit that `hint` names, by its words alone. -/
  follow (source hint : String) : Option String := do
    let between (text before after : String) : Option String := do
      (((← (text.splitOn before)[1]?).splitOn after)[0]?)
    let place (text : String) : Option Nat := do
      let line ← (← between text "line " ",").toNat?
      let column ← ((← (text.splitOn "column ")[1]?).takeWhile (·.isDigit)).toString.toNat?
      pure ((((source.splitOn "\n").take (line - 1)).map (·.length + 1)).sum + column - 1)
    let put (text : String) (from_ stop : Nat) (new : String) : String :=
      String.ofList (text.toList.take from_) ++ new ++ String.ofList (text.toList.drop stop)
    -- The later of two edits first, so that the other's place stays.
    let source ← match (hint.splitOn "End the word with `;` after")[1]? with
      | some rest => do let at_ ← place rest; pure (put source at_ at_ ";")
      | none => pure source
    let rest ← (hint.splitOn "Likely ")[1]?
    let at_ ← place rest
    let closer ← between rest "`" "`"
    if says rest "one too many: remove it" then pure (put source at_ (at_ + closer.length) "")
    else if says rest "write `;` in its place" then pure (put source at_ (at_ + closer.length) ";")
    else if says rest "` there" then pure (put source at_ at_ s!" {← between rest "write `" "`"} ")
    else
      let run ← between rest "write them as `" "`"
      -- The closing brackets there, each with its `if`, and the `;`.
      let mut stop := at_
      let text := source.toList.toArray
      for i in [at_:text.size] do
        let some c := text[i]? | break
        if c == '[' || c == '{' || c.isDigit || c == ':' || (c.isAlpha && !(c == 'i' || c == 'f')) then break
        if !c.isWhitespace then stop := i + 1
        if c == ';' then break
      pure (put source at_ stop run)

/-- What a hint says of a word that is too large to be checked with its edit:
the search for the stacks of `q0` and `q1` stops within the limit of an edit,
and not within that of a word. The first report of such a search is no error of
the edited word, so the hint names none. -/
private def runUndecidedEditTests : IO Unit := do
  let pipelineContext := contextWithSource "pipeline-undecided-edit" "main.fth"
  let agentConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }
  let ints (text : String) := " ".intercalate (List.replicate 1200 text)
  let quotations := "[ 1 prim + ] [ 1 prim + ] locals { q0 q1 }"
  let search := "true [ 7 q0 call 8 q1 call ] [ 7 q1 apRow 0 q0 call ] if " ++ s!"[ 1 {ints "1"} {ints "prim +"} ] call drop"
  let program (effect body : String) := ": apRow (forall ρ; ρ x:Int f:[ ρ a:Int -- ρ b:Int ] -- ρ y:Int) call ;\n" ++
    ": sub (forall ρ; ρ t:Text n:Int -- ρ r:Int) swap drop ;\n: add (forall ρ; ρ i:Int v:Int -- ρ r:Int) prim + ;\n" ++
    ": take (forall ρ; ρ n:Int b:Bool -- ρ r:Int) drop ;\n" ++
    ": f (forall ρ; ρ xs:Seq Int i:Int v:Int -- ρ r:Int) drop drop drop 0 ;\n" ++
    s!": a (forall ρ; {effect} -- ρ a:Int b:Int c:Int)\n{body} ;"
  let stopped := " With that edit, `a` was not checked to the end: the check stopped at its limit."
  let codeAndHint (envelope : Envelope) : String × String :=
    match Lean.Json.parse (encode envelope) with
    | .ok json =>
        let body := json.getObjValD "body"
        ((body.getObjValD "code").getStr?.toOption.getD "",
          ((body.getObjValD "message_params").getObjValD "hint").getStr?.toOption.getD "")
    | .error _ => ("", "")
  for (code, source, hint) in [
      ("firth.type.word-input-mismatch", program "ρ" s!"{quotations} \{ 3 \"t\" sub {search} }",
        "write `\"t\" 3` in place of `3 \"t\"` on line 7." ++ stopped),
      -- What fills the stack may be only the uses of a local.
      ("firth.type.word-input-mismatch",
        program "ρ i:Int" ("locals { i } { 3 \"t\" sub " ++
          s!"{quotations} \{ true [ 7 q0 call 8 q1 call ] [ 7 q1 apRow 0 q0 call ] if " ++
          s!"[ [ {" ".intercalate (List.replicate 900 "i")} ] drop ] drop } }"),
        "write `\"t\" 3` in place of `3 \"t\"` on line 7." ++ stopped),
      ("firth.type.stack-underflow", program "ρ" s!"{quotations} \{ 3 add 4 {search} }",
        "Write `4 add` in place of `add 4` on line 7." ++ stopped),
      ("firth.type.branch-mismatch",
        program "ρ xs:Seq Int i:Int v:Int"
          s!"locals \{ xs i v } \{ i v prim < [ i 1 prim + v f ] [ 0 ] if {quotations} \{ {search} } }",
        "write `xs i 1 prim + v f` in place of `i 1 prim + v f` on line 7." ++ stopped),
      ("firth.type.expected-bool", program "ρ" s!"{quotations} \{ true [ [ 1 ] [ 2 ] true if 3 4 ]\n[ 1 {search} ] if }",
        "write `true [ 1 ] [ 2 ] if` in place of `[ 1 ] [ 2 ] true if` on line 7." ++ stopped),
      ("firth.name.locals-order", program "ρ i:Int v:Int" s!"locals \{ v i } \{ i v prim - {quotations} \{ {search} } }",
        "In `a` the block that binds the inputs by their own names is `locals { i v }`. Whether the body can stay as it is with that block was not found out, as the check stopped at its limit."),
      -- Whether `n` after `take` is for `take` or for `prim +` is told by how far
      -- each edit gets, and that is not known.
      ("firth.type.stack-underflow",
        program "ρ n:Int" s!"locals \{ n } \{ true take n prim + {quotations} \{ {search} } }", "") ] do
    match elaboratePipeline pipelineContext source agentConfig with
    | .failure (envelope :: _) =>
        let (gotCode, got) := codeAndHint envelope
        expectEqual s!"undecided edit: code for {hint}" gotCode code
        unless (got.splitOn hint).length > 1 || hint.isEmpty do
          fail s!"undecided edit: the hint does not contain {hint}: {got}"
        if hint.isEmpty && (got.splitOn "in place of").length > 1 then
          fail s!"undecided edit: the hint names an edit: {got}"
    | _ => fail s!"undecided edit: expected a refusal: {hint}"
  let many (text : String) := " ".intercalate (List.replicate 1300 text)
  -- The first report of the stopped search is of a quotation given to `apRow`. Moved
  -- to `take`, which lacks a value and takes no quotation, it says nothing of one.
  match elaboratePipeline pipelineContext (program "ρ n:Int" (s!"[ {quotations.replace "{ q0" "{ n q0"} \{ true take drop " ++
      "2 q1 apRow drop true [ 0 q1 apRow q0 apRow ] [ 7 q1 apRow 0 q1 call prim + ] if " ++
      s!"[ 1 {many "1"} {many "prim +"} ] call drop 1 1 } ] call")) agentConfig with
  | .failure (envelope :: _) =>
      let text := encode envelope
      unless (text.splitOn "`take` in `a` takes 2 values (n:Int, b:Bool), bottom to top, but only 1 value is on the stack before it").length > 1 do
        fail s!"undecided edit: the value `take` lacks is not reported: {text}"
  | _ => fail "undecided edit: expected a refusal of `take`"
  -- So the hint may not speak of an error: with the first edit made there is none.
  match elaboratePipeline pipelineContext (program "ρ" s!"{quotations} \{ \"t\" 3 sub {search} }") agentConfig with
  | .success .. => pure ()
  | .failure _ => fail "undecided edit: the edited word is refused"

/-- What a word that takes quotations is told when it is given the wrong one,
and what a quotation type written wrongly is told: each names the parameter
or the row, and says what to write. -/
private def runQuotationMessageTests : IO Unit := do
  let pipelineContext := contextWithSource "pipeline-quotation" "main.fth"
  let agentConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }
  let prelude := ": apply (forall ρ; ρ x:Int f:[ x:Int -- y:Int ] -- ρ y:Int) call ;\n" ++
    ": once (forall ρ; ρ x:Int f:[ x:Int -- y:Int ]^linear -- ρ y:Int) call ;\n"
  let held := (List.range 64).map fun index => s!"q{index}"
  let searched := ": a (forall ρ; ρ x:Int -- ρ h:[ x:Int -- y:Int ]) " ++
    s!"{" ".intercalate (held.map fun _ => "[ 1 prim + ]")} locals \{ x {" ".intercalate held} } \{ " ++
    s!"{" ".intercalate ((held ++ held).map (s!"x [ {·} call ] call drop"))} q0 } ;"
  let linearUse := "`g` is a `^linear` quotation parameter: use it exactly once on every path"
  let cases : List (String × String × String × String) := [
    (": a (forall ρ; ρ a:Int b:Int -- ρ r:Int) [ prim + ] apply ;",
      "firth.type.callback-mismatch",
      "`apply` in `a` declares `f` as a quotation that takes Int and leaves Int, but the one it is given takes Int Int and leaves Int.",
      "Write a quotation that takes Int and leaves Int. A value it needs from around it can be a local"),
    (": a (forall ρ; ρ x:Int -- ρ r:Bool) [ 0 prim < ] apply ;",
      "firth.type.callback-mismatch",
      "`apply` in `a` declares `f` as a quotation that takes Int and leaves Int, but the one it is given takes Int and leaves Bool.",
      "The top value it leaves is Bool, not Int."),
    (": a (forall ρ; ρ b:Bool x:Int -- ρ r:Int s:Int) [ drop drop 1 2 ] apply ;",
      "firth.type.callback-changes-stack",
      "`apply` in `a` declares `f` as a quotation that takes Int and leaves Int, but the one it is given takes any any and leaves Int Int. So it changes the stack below the values `apply` gives it.",
      "only when it leaves the same types in the same places"),
    (": a (forall ρ; ρ g:[ x:Int -- y:Int ]^linear -- ρ r:Int) locals { g } { 1 [ g call ] apply } ;",
      "firth.linearity.callback-captures-linear",
      "`apply` in `a` is given a quotation for `f` that must be used exactly once, because it is declared `^linear` or captured a linear value, but `apply` may run `f` any number of times, or never.",
      "use a word that declares its quotation `^linear`"),
    (": a (forall ρ; ρ x:Int g:[ x:Int -- y:Int ]^linear -- ρ r:Int) apply ;",
      "firth.linearity.callback-captures-linear",
      "`apply` in `a` is given a quotation for `f` that must be used exactly once, because it is declared `^linear` or captured a linear value, but `apply` may run `f` any number of times, or never.", linearUse),
    (": a (forall ρ; ρ x:Int g:[ x:Int -- y:Int ]^linear -- ρ r:Int) locals { x g } { x g apply } ;",
      "firth.linearity.callback-captures-linear",
      "`apply` in `a` is given a quotation for `f` that must be used exactly once, because it is declared `^linear` or captured a linear value, but `apply` may run `f` any number of times, or never.", linearUse),
    (": a (forall ρ; ρ x:Int g:[ x:Int -- y:Int ]^linear -- ρ r:Int) locals { x g } { x g call g call } ;",
      "firth.linearity.copy", "", linearUse),
    (": a (forall ρ; ρ x:Int g:[ x:Int -- y:Int ]^linear -- ρ r:Int) locals { x g } { x g dup call } ;",
      "firth.linearity.copy", "`dup` would copy `g`, which is linear.", linearUse),
    (": a (forall ρ; ρ x:Int g:[ x:Int -- y:Int ]^linear -- ρ r:Int) locals { x g } { x } ;",
      "firth.linearity.unconsumed-resource", "The linear local `g` is never used.", linearUse),
    (": take (forall ρ; ρ s:Seq Int -- ρ) drop ;\n: a (forall ρ; ρ s:Seq Int^linear -- ρ) take ;",
      "firth.linearity.usage-mismatch",
      "`take` in `a` is given a linear value for an input that it may copy or drop.", "declares that input `^linear`"),
    -- One local whose uses need two stacks: run on the word's and then returned.
    -- The other use is named by its column, or by its line when that is another.
    (": adder (forall ρ; ρ n:Int -- ρ f:[ x:Int -- y:Int ]) locals { n } { [ n prim + ] } ;\n: a (forall ρ; ρ -- ρ r:Int h:[ x:Int -- y:Int ])\n3 adder locals { q } { 1 q apply q } ;",
      "firth.type.quotation-two-stacks",
      "The quotation in the local `q` in `a` would need two stacks: its use here needs another than its use at line 5, column 26. A quotation has one stack below what it takes, the same wherever it is used.",
      "write the `[ ... ]` again in place of one `q`, or run again there the word or the `if` that left it"),
    (": a (forall ρ; ρ x:Int -- ρ r:Int h:[ x:Int -- y:Int ]) [ 1 prim + ] locals { x q } { x q call\nq } ;",
      "firth.type.quotation-two-stacks",
      "The quotation in the local `q` in `a` would need two stacks: its use here needs another than its use at line 3. A quotation has one stack below what it takes, the same wherever it is used.",
      "Make a quotation for each of the two uses"),
    -- The second use is in a call that the checker had more to say of.
    (": accept (forall ρ ρ1; ρ ref:[ ρ1 x:Int -- ρ1 y:Int ] f:[ ρ1 x:Int -- ρ1 y:Int ] -- ρ) drop drop ;\n: a (forall ρ ρ1; ρ x:Int ref:[ ρ1 x:Int -- ρ1 y:Int ] -- ρ y:Int)\n[ 1 prim + ] locals { x ref q } { x q apply ref q accept } ;",
      "firth.type.quotation-two-stacks",
      "The quotation in the local `q` in `a` would need two stacks: its use here needs another than its use at line 5, column 37. A quotation has one stack below what it takes, the same wherever it is used.",
      "Make a quotation for each of the two uses"),
    -- The search stopped at its limit: the checker's own report, and what to do.
    (searched, "firth.type.occurs-check", "",
      "This word may be right all the same, or have another fault: the search for how to run each quotation in a local, or for the two uses that are at odds, stopped at its limit. Split the word into shorter words, with fewer quotations or fewer values on the stack in each."),
    -- One that never returns has no known effect, so its uses are not brought
    -- to one stack.
    (": loop (forall ρ ρ2; ρ -- ρ2) loop ;\n: a (forall ρ; ρ -- ρ r:Int s:Int) [ drop loop ] locals { q } { 1 q apply 2 q apply } ;",
      "firth.type.callback-mismatch",
      "`apply` in `a` runs `f` on another stack than the one that the quotation it is given runs on.",
      "make this code a word that takes the quotation as an input"),
    -- A copy made on the stack lies where the quotation is to run.
    (": a (forall ρ; ρ -- ρ r:Int s:Int) [ 1 ] dup compose call ;",
      "firth.type.occurs-check",
      "The type of a value given to `compose` in `a` would have to contain itself; the stack before it is ρ [ .. -- .. Int ] [ .. -- .. Int ]. Expected .. Int, found ...",
      "one quotation cannot run on two different stacks, nor on one that holds a copy of itself"),
    -- With no quotation, nothing is said of one.
    (": a (forall ρ; ρ -- ρ n:Int) prim seq.empty dup prim seq.push prim seq.len ;",
      "firth.type.occurs-check",
      "The type of a value given to `prim seq.push` in `a` would have to contain itself; the stack before it is ρ Seq _ Seq _. Expected .. Seq T T, found ρ Seq _ Seq _.",
      "No type contains itself, so a value cannot have the type of what holds it"),
    -- Nor where a quotation holds it and none runs.
    (": a (forall ρ; ρ -- ρ n:Int) prim seq.empty locals { s } { s [ s ] prim seq.push prim seq.len } ;",
      "firth.type.occurs-check", "", "No type contains itself, so a value cannot have the type of what holds it"),
    -- Tied to the word's stack because it was run there: the word is given none.
    (": a (forall ρ; ρ -- ρ z:Int) [ 7 ] locals { q } { q call true [ q ] [ [ 1 prim + ] ] if call } ;",
      "firth.type.branch-mismatch", "",
      "because it runs a quotation this word was given, or was itself run there, and it takes 1 value fewer"),
    -- A wrong value given to a quotation used twice is reported as one.
    (": a (forall ρ; ρ t:Text -- ρ r:Int s:Int) [ 1 prim + ] locals { t q } { t q call 2 q call } ;",
      "firth.type.quotation-input-mismatch", "", "Check what the quotation body consumes"),
    -- Returned with no row in its type, by a word that runs it as well.
    (": a (forall ρ; ρ f:[ x:Int -- y:Int ] -- ρ r:Int h:[ x:Int -- y:Int ]) locals { f } { 1 f call f } ;",
      "firth.type.declared-effect-mismatch", "", "or was itself run there"),
    (": a (forall ρ; ρ g:[ x:Int -- y:Int ]^linear b:Bool -- ρ r:Int) [ 1 swap call ] [ 2 ] if ;",
      "firth.type.branch-mismatch",
      "The two branches of `if` in `a` leave different stacks. Below the condition and the two quotations the stack is ρ [ ρ Int -- ρ Int ]^linear; the true branch leaves ρ Int and the false branch leaves ρ [ ρ Int -- ρ Int ]^linear Int.",
      linearUse),
    -- A linear quotation that a parameter returns, and one that an `if`
    -- chooses between: erasure keeps the usage, so the report names the local.
    (": a (forall ρ; ρ f:[ -- q:[ x:Int -- y:Int ]^linear ] -- ρ y:Int) locals { f } { f call locals { q } { 1 q call q call } } ;",
      "firth.linearity.copy", "The linear local `q` is used more than once: first at line 3, column 106, and again here.", "A linear value must be used exactly once."),
    (": a (forall ρ; ρ f:[ -- q:[ x:Int -- y:Int ]^linear ] g:[ x:Int -- y:Int ] c:Bool -- ρ) locals { f g c } { c [ f call ] [ g ] if locals { q } { } } ;",
      "firth.linearity.unconsumed-resource", "The linear local `q` is never used.", "A linear value must be used exactly once."),
    -- No `drop` is offered for a linear value.
    (": a (forall ρ; ρ g:[ x:Int -- ]^linear c:Bool -- ρ) [ 5 swap call ] [ ] if ;",
      "firth.type.branch-mismatch", "", "Either use it up in the false branch, or push"),
    (": a (forall ρ; ρ f:[ x:Int -- y:Int ] g:[ x:Int -- y:Int ] -- ρ h:[ x:Int -- y:Int ]) compose ;",
      "firth.type.declared-effect-mismatch",
      "`a` declares that it leaves ρ [ ρ1 Int -- ρ1 Int ] but its body leaves ρ [ ρ Int -- ρ Int ].",
      "Write the row first on both sides of that type, as in `[ ρ x:Int -- ρ y:Int ]`."),
    (": a (forall ρ; ρ f:[ x:Int -- y:Int -- ρ) drop ;",
      "firth.syntax.unterminated-quotation-type",
      "The type of a quotation that starts here is missing its closing `]`.", "as in `f:[ x:Int -- y:Int ]`"),
    (": a (forall ρ ρ2; ρ f:[ x:Int -- ] -- ρ2) drop ;",
      "firth.syntax.ambiguous-quotation-row",
      "`f:[ x:Int -- ]` does not say which row the quotation runs on, and this word has more than one (ρ ρ2).",
      "as in `f:[ ρ x:Int -- ρ ]`"),
    (": a (forall ρ; ρ f:[ ρ x:Int -- ] -- ρ) drop ;",
      "firth.syntax.one-sided-quotation-row",
      "This quotation type names the row `ρ` on one side of its `--` only.", "Write a row on both sides"),
    (": a (forall ρ; ρ f:[ x:Int ρ -- ρ ] -- ρ) drop ;",
      "firth.syntax.misplaced-quotation-row",
      "The row `ρ` is not the first item on its side of this quotation type.", "it comes before every value"),
    (": a (forall ρ; ρ f:[ x:Int{ p } -- ] -- ρ) drop ;",
      "firth.syntax.refinement-in-quotation-type",
      "A refinement is written inside a quotation's type, where none is allowed.", "Remove it."),
    (": a (forall ρ; ρ x:Int g:[ x:Int -- y:Int ]^linear -- ρ) drop drop ;",
      "firth.linearity.unconsumed-resource", "`drop` would discard `g`, which is linear.", linearUse),
    (": a (forall ρ; ρ g:[ x:Int -- y:Int ]^linear -- ρ) ;",
      "firth.type.declared-effect-mismatch", "", "Consume it before the end of the word"),
    (": same (forall ρ1; ρ1 b:Bool g:[ ρ1 b:Bool x:Int -- ρ1 b:Bool y:Int ] -- ρ1 g:[ ρ1 b:Bool x:Int -- ρ1 b:Bool y:Int ]) swap drop ;\n: a (forall ρ; ρ -- ρ r:Int) true [ 1 prim + ] same 5 swap apply ;",
      "firth.type.callback-mismatch",
      "`apply` in `a` declares `f` as a quotation that takes Int and leaves Int, but the one it is given takes Bool Int and leaves Bool Int. So it needs Bool on the stack below the values `apply` gives it, and that is not what lies there.",
      "put what it needs next below the inputs of `apply`"),
    (": a (forall ρ; ρ f:[ x:Int -- y:Int ] g:[ y:Int -- z:Bool ] -- ρ h:[ ρ x:Int -- ρ z:Bool ]) swap compose ;",
      "firth.type.quotation-compose-mismatch",
      "`compose` in `a` joins two quotations that do not fit: the first leaves Bool where the second takes Int.",
      "`f g compose` runs `f` and then `g`"),
    -- A quotation left by one given to a word, or by a branch, that runs one
    -- the word was given and takes fewer values than it has to.
    (": mkr (forall ρ; ρ x:Int r:[ x:Int -- q:[ x:Int -- y:Int ] ] -- ρ y:Int) locals { x r } { x 6 r call call } ;\n: a (forall ρ; ρ b:Int f:[ x:Int -- z:Bool ] -- ρ r:Int) locals { b f } { b [ drop [ b f call drop ] ] mkr } ;",
      "firth.type.callback-mismatch", "",
      "That quotation runs on the stack ρ, because it runs a quotation this word was given, or was itself run there, and it takes 1 value fewer than it has to: that value would lie between its inputs and ρ. Let it name everything it has to take and put it back first, as in `[ locals { x } { x … } ]`, where `…` is what it does now."),
    (": a (forall ρ; ρ b:Int f:[ x:Int -- z:Bool ] c:Bool -- ρ) locals { b f c } { 1 c [ [ b f call drop ] ] [ [ drop 5 ] ] if drop drop } ;",
      "firth.type.branch-mismatch", "", "takes 1 value fewer than it has to"),
    -- The value it has to take besides its own input lies below that input.
    (": a (forall ρ; ρ f:[ x:Int -- y:Int ] c:Bool -- ρ) locals { f c } { c [ [ f call ] ] [ [ swap prim not swap ] ] if drop } ;",
      "firth.type.branch-mismatch", "", "as in `[ locals { x y } { x y … } ]`"),
    (": w (forall ρ; ρ r:[ x:Int -- q:[ a:Int b:Int c:Int d:Int -- a:Int b:Int c:Int d:Int ] ] -- ρ) drop ;\n: a (forall ρ; ρ b:Int f:[ x:Int -- z:Bool ] -- ρ) locals { b f } { [ drop [ b f call drop ] ] w } ;",
      "firth.type.callback-mismatch", "", "as in `[ locals { x1 x2 x3 x4 } { x1 x2 x3 x4 … } ]`"),
    -- The two differ only in the stack they run on.
    (": a (forall ρ ρ1; ρ f:[ ρ x:Int -- ρ y:Int ] g:[ ρ1 y:Int -- ρ1 ] -- ρ) compose drop ;",
      "firth.type.quotation-compose-mismatch",
      "`compose` in `a` joins two quotations that do not fit: the first leaves ρ where the second takes ρ1.",
      "`f g compose` runs `f` and then `g`"),
    -- Its input and output rows differ, so it does more than read a value.
    (": a (forall ρ ρ1 ρ2; ρ x:Int g:[ ρ1 b:Bool x:Int -- ρ2 b:Bool y:Int ] -- ρ y:Int) apply ;",
      "firth.type.callback-changes-stack", "", "leaves the stack below those values to its caller"),
    (": a (forall ρ; ρ x:Int g:[ x:Int -- y:Int ] c:Bool -- ρ r:Int) locals { x g c } { [ 5 ] c [ 1 g call drop ] [ drop [ drop ] ] if call x prim + } ;",
      "firth.elaboration.untracked-local", "", "declare its type in the stack effect"),
    -- A right word that the compiler cannot confirm it erased rightly. The
    -- report says whose limit it is, and names the word and the local.
    (": with (forall ρ ρ1; ρ f:[ ρ -- ρ1 ] g:[ ρ1 -- ρ1 ] -- ρ1 h:[ ρ1 -- ρ1 ]) swap dip ;\n: a (forall ρ; ρ -- ρ r:Int) 5 [ ] [ ] with locals { d q } { q call d } ;",
      "firth.elaboration.misplaced-value",
      "The compiler could not confirm that `a`, as compiled, keeps the local `d` in its place on the stack here, so it refuses `a` rather than risk a wrong result.",
      "This is a limit of the compiler, not a mistake in the word.")]
  for (source, code, message, hint) in cases do
    match elaboratePipeline pipelineContext (prelude ++ source) agentConfig with
    | .failure (envelope :: _) =>
        match Lean.Json.parse (encode envelope) with
        | .ok json =>
            let body := json.getObjValD "body"
            let text (key : String) : String :=
              ((body.getObjValD "message_params").getObjValD key).getStr?.toOption.getD ""
            expectEqual s!"quotation message: code for {source}"
              ((body.getObjValD "code").getStr?.toOption.getD "") code
            unless message.isEmpty do
              expectEqual s!"quotation message: message for {source}" (text "message") message
            unless ((text "hint").splitOn hint).length > 1 do
              fail s!"quotation message: the hint for {source} does not contain {hint}: {text "hint"}"
        | .error error => fail error
    | _ => fail s!"quotation message: expected a refusal for {source}"

/-- What an author reads about a generic word (`dec.generic-words`): the
word's own name and its type variables, never an instance's name. -/
private def runGenericMessageTests : IO Unit := do
  let agentConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }
  let prelude := ": both (forall ρ T; ρ a:T -- ρ a:T b:T) dup ;\n" ++
    ": first (forall ρ T; ρ a:T b:T -- ρ a:T) drop ;\n" ++
    ": same (forall ρ T; ρ a:T -- ρ a:T) ;\n" ++
    ": again (forall ρ U; ρ a:U -- ρ a:U b:U) both ;\n" ++
    ": count (forall ρ T; ρ xs:Seq T -- ρ n:Int) drop 0 ;\n"
  let cases : List (String × String × String × String) := [
    (": m (forall ρ; ρ w:World^linear -- ρ w:World^linear v:World^linear) both ;",
      "firth.linearity.type-argument-copied",
      "`both` in `m` is used with `World^linear` for its `T`, but `both` copies or drops a value of that type (main.fth:1:41), and a `World^linear` value must be used exactly once.",
      "Use a word that passes the value on exactly once on every path"),
    (": m (forall ρ; ρ -- ρ r:Int) 1 true first ;",
      "firth.type.conflicting-type-argument",
      "`first` in `m` needs one type for its `T`, but `a` makes it `Int` and `b` makes it `Bool`.",
      "Every `T` in the stack effect of `first` stands for the same type at one call."),
    (": m (forall ρ; ρ -- ρ) [ drop ] same drop ;",
      "firth.type.quotation-type-argument", "", "not for a quotation's type"),
    (": bad (forall ρ T; ρ x:T -- ρ y:Int) 1 prim + ;",
      "firth.type.primitive-input-mismatch",
      "`prim +` in `bad` takes Int, Int, bottom to top, but here it gets, bottom to top, the input `x` (T) and `1` (Int).",
      "`T` stands for whatever type a caller chooses"),
    (": m (forall ρ; ρ n:Int^linear -- ρ n:Int^linear) same ;",
      "firth.linearity.type-argument-usage",
      "`same` in `m` would have `Int^linear` for its `T`, and a type variable stands for a type with its own usage: `Int`.",
      "use a word that declares that type"),
    -- Inside a branch, where erasure writes a `compose`: the report is at the
    -- author's own call, with the edit.
    (": bad (forall ρ T; ρ x:T i:Int -- ρ x:T) locals { x i } { i 0 prim < [ x ] [ i 1 prim - x bad ] if } ;",
      "firth.type.word-input-mismatch",
      "`bad` in `bad` takes x:T, i:Int, bottom to top, but here it gets, bottom to top, the result of `prim -` (Int) and `x` (T).",
      "write `x i 1 prim -` in place of `i 1 prim - x`"),
    (": bad (forall ρ; ρ x:Bool i:Int -- ρ x:Bool) locals { x i } { i 0 prim < [ x ] [ 1 true first drop x ] if } ;",
      "firth.type.conflicting-type-argument", "", ""),
    -- The values that are not quotations say what `T` is, and the lower
    -- quotation is the one at fault.
    (": find (forall ρ T; ρ xs:Seq T at:[ xs:Seq T i:Int -- x:T ] p:[ x:T -- b:Bool ] -- ρ b:Bool) locals { xs at p } { xs 0 at call p call } ;\n: m (forall ρ; ρ xs:Seq Int -- ρ b:Bool) [ prim seq-bool.at ] [ prim not ] find ;",
      "firth.type.callback-mismatch",
      "`find` in `m` declares `at` as a quotation that takes Seq Int Int and leaves Int, but the one it is given takes Seq Bool Int and leaves Bool.", ""),
    -- `U` is known only from the type of `g`.
    (": conv (forall ρ T U; ρ x:T f:[ x:T -- y:U ] -- ρ y:U) call ;\n: bad (forall ρ; ρ a:Int g:[ x:Int -- y:Bool ] -- ρ r:Int) locals { a g } { a 0 prim < [ a ] [ a g conv a prim + ] if } ;",
      "firth.type.primitive-input-mismatch",
      "`prim +` in `bad` takes Int, Int, bottom to top, but here it gets, bottom to top, the result of `conv` (Bool) and `a` (Int).", ""),
    -- A quotation the word was given that does not fit is reported where it is
    -- given, as it is outside a branch, for a generic word or not.
    (": conv (forall ρ T U; ρ x:T f:[ x:T -- y:U ] -- ρ y:U) call ;\n: bad (forall ρ; ρ a:Int g:[ x:Bool -- y:Int ] -- ρ r:Int) locals { a g } { a 0 prim < [ a ] [ a g conv 1 prim + ] if } ;",
      "firth.type.callback-mismatch",
      "`conv` in `bad` declares `f` as a quotation that takes Int and leaves any, but the one it is given takes Bool and leaves Int.",
      "The top value it takes is Bool, not Int."),
    (": app (forall ρ; ρ x:Int f:[ x:Int -- y:Int ] -- ρ y:Int) call ;\n: bad (forall ρ; ρ a:Int g:[ x:Bool -- y:Int ] -- ρ r:Int) locals { a g } { a 0 prim < [ a ] [ a g app 1 prim + ] if } ;",
      "firth.type.callback-mismatch",
      "`app` in `bad` declares `f` as a quotation that takes Int and leaves Int, but the one it is given takes Bool and leaves Int.",
      "The top value it takes is Bool, not Int."),
    -- The same inside the type of a quotation that takes one.
    (": only (forall ρ U; ρ d:U h:[ f:[ x:Int -- y:U ] -- z:Int ] -- ρ y:U) drop ;\n: bad (forall ρ; ρ a:Int d:Bool h:[ f:[ x:Int -- y:Int ] -- z:Int ] -- ρ r:Int) locals { a d h } { a 0 prim < [ a ] [ d h only 1 prim + ] if } ;",
      "firth.type.callback-mismatch",
      "`only` in `bad` declares `h` as a quotation that takes [ ρ Int -- ρ Bool ] and leaves Int, but the one it is given takes [ ρ Int -- ρ Int ] and leaves Int.", ""),
    -- And read there: only the type of `h` says that `U` is Bool.
    (": gen (forall ρ U; ρ h:[ f:[ x:Int -- y:U ] -- z:Int ] -- ρ y:U) gen ;\n: bad (forall ρ; ρ a:Int h:[ f:[ x:Int -- y:Bool ] -- z:Int ] -- ρ r:Int) locals { a h } { a 0 prim < [ a ] [ h gen a prim + ] if } ;",
      "firth.type.primitive-input-mismatch",
      "`prim +` in `bad` takes Int, Int, bottom to top, but here it gets, bottom to top, the result of `gen` (Bool) and `a` (Int).", ""),
    -- A quotation that also passes on a value from below fits, so the mistake
    -- after the call is the one reported.
    (": conv (forall ρ T U; ρ x:T f:[ x:T -- y:U ] -- ρ y:U) call ;\n: bad (forall ρ; ρ a:Int g:[ b:Bool x:Int -- b:Bool y:Int ] -- ρ r:Int) locals { a g } { a 0 prim < [ a ] [ true a g conv prim + ] if } ;",
      "firth.type.primitive-input-mismatch",
      "`prim +` in `bad` takes Int, Int, bottom to top, but here it gets, bottom to top, `true` (Bool) and the result of `conv` (Int).", ""),
    (": bad (forall ρ; ρ x:t -- ρ y:t) ;", "firth.type.unknown-type", "", "binds a type variable, one capital letter"),
    (": bad (forall ρ; ρ x:T -- ρ y:T) ;",
      "firth.type.unbound-type-variable",
      "`T` in the stack effect of `bad` is a type variable that its `forall` does not bind.",
      "Bind it after the row, as in `(forall ρ T; ρ x:T -- ρ y:T)`."),
    (": bad (forall ρ T; ρ -- ρ) ;",
      "firth.type.undetermined-type-variable",
      "The type variable `T` of `bad` is in none of the word's inputs, so no call could say which type it is.",
      "Give the word an input whose type mentions `T`"),
    (": bad (forall ρ T T; ρ x:T -- ρ x:T) ;",
      "firth.syntax.duplicate-type-variable", "", ""),
    (": bad (forall ρ Int; ρ x:Int -- ρ x:Int) ;",
      "firth.syntax.invalid-type-binder", "", ""),
    (": bad (forall ρ T; ρ x:T^linear -- ρ x:T) ;",
      "firth.syntax.usage-on-type-variable",
      "A usage cannot be written on the type variable `T`.", "Write `T` alone.")]
  for (source, code, message, hint) in cases do
    match elaborateSources (contextWithSource "generic" "main.fth") { path := "main.fth", text := prelude ++ source }
        [] agentConfig with
    | .error (envelope :: _) =>
        match Lean.Json.parse (encode envelope) with
        | .ok json =>
            let body := json.getObjValD "body"
            let text (key : String) : String :=
              ((body.getObjValD "message_params").getObjValD key).getStr?.toOption.getD ""
            expectEqual s!"generic message: code for {source}"
              ((body.getObjValD "code").getStr?.toOption.getD "") code
            unless message.isEmpty do
              expectEqual s!"generic message: message for {source}" (text "message") message
            unless hint.isEmpty || ((text "hint").splitOn hint).length > 1 do
              fail s!"generic message: the hint for {source} does not contain {hint}: {text "hint"}"
            if (text "message").contains "[Int" then
              fail s!"generic message: an instance's name in the message for {source}: {text "message"}"
        | .error error => fail error
    | _ => fail s!"generic message: expected a refusal for {source}"

/-- What `firth check` says of a local that hides a word, and of an import
above the source root. -/
private def runHiddenWordTest : IO Unit := do
  let hides := { localName := "kind", word := "ast.kind", source := some "lib/ast.firth", line := 3 }
  expectEqual "a hidden word" (warningExplanation "LOCAL_HIDES_WORD" "a" (some hides)).1
    "The local `kind` in `a` hides the word `ast.kind` (`lib/ast.firth`, line 3): in its block, the name is the local's value and does not call the word."
  expectEqual "its code" (warningDiagnosticCode "LOCAL_HIDES_WORD") "firth.elaboration.local-hides-word"
  let climbs := encodeParseError (context "root") {
    code := "firth.name.import-path", primary := span 1 1 2, actual := some "../lib.firth", cause := .validation }
  if !climbs.contains "`--root DIR`" then fail s!"the hint does not name --root: {climbs}"

/-- What `expected` shows for a quotation refused by a generic word is what
the message says the word takes there. -/
private def runGenericExpectedTest : IO Unit := do
  let source := ": conv (forall ρ T U; ρ x:T f:[ x:T -- y:U ] d:U -- ρ y:U) drop call ;\n: m (forall ρ; ρ -- ρ b:Bool) 1 [ prim not ] true conv ;"
  match Firth.Elaborator.elaborateWith { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping } source with
  | .failure [.stackEffect report] =>
      expectEqual "expected at a generic call" ((report.expected.map Firth.Elaborator.StackEffect.renderStack).getD "")
        ".. Int [ .. Int -- .. Bool ] Bool"
  | _ => fail "expected at a generic call: one report was expected"

/-- A refused program gets the first error of each word it refuses, in
source order, each naming its word. Other words are checked against a word's
declared effect, whatever its body does, and a word whose declared effect is
no type scheme leaves its callers unchecked, each reported as such. -/
private def runEveryErrorTests : IO Unit := do
  let pipelineContext := contextWithSource "pipeline-every" "main.fth"
  let agentConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }
  -- `f` adds a Bool. `sub` binds its inputs out of order and then adds a
  -- Bool too: only the first is its error. `k` calls `f` as declared and
  -- is fine; `k2` hands `f` a Bool. `u` puts its row in the middle, so
  -- `c`, which calls it, cannot be checked, and is reported as unchecked
  -- rather than left silent. So is `c2`, which calls `u` on an empty stack:
  -- erasing it against `u`'s refused effect would report an underflow that
  -- says nothing about `c2`. `g` names a word that does not
  -- exist. The checker that stopped at the first error reported only
  -- `g`'s, the only name error.
  let source := String.intercalate "\n" [
    ": f ( a:Int -- b:Int ) true prim + ;",
    ": sub ( a:Int b:Int -- r:Int ) locals { b a } { a b prim - true prim + } ;",
    ": k ( -- b:Int ) 1 f ;",
    ": k2 ( -- b:Int ) true f ;",
    ": u (forall ρ; x:Int ρ -- ρ) drop ;",
    ": c ( -- ) 1 u ;",
    ": c2 ( -- ) u ;",
    ": g ( -- b:Int ) 1 bar ;"]
  let expected : List (String × String × Nat × Nat) := [
    ("f", "firth.type.primitive-input-mismatch", 1, 29),
    ("sub", "firth.name.locals-order", 2, 41),
    ("k2", "firth.type.word-input-mismatch", 4, 24),
    ("u", "firth.type.invalid-signature", 5, 22),
    ("c", "firth.type.unchecked-word", 6, 14),
    ("c2", "firth.type.unchecked-word", 7, 13),
    ("g", "firth.name.unresolved", 8, 20)]
  let summary (envelope : Envelope) : String × String × Nat × Nat :=
    match Lean.Json.parse (encode envelope) with
    | .ok json =>
        let body := json.getObjValD "body"
        let start := ((body.getObjValD "location").getObjValD "range").getObjValD "start"
        (((body.getObjValD "message_params").getObjValD "word").getStr?.toOption.getD "",
          (body.getObjValD "code").getStr?.toOption.getD "",
          (start.getObjValD "line").getNat?.toOption.getD 0,
          (start.getObjValD "column").getNat?.toOption.getD 0)
    | .error _ => ("", "", 0, 0)
  match elaboratePipeline pipelineContext source agentConfig with
  | .success _ => fail "every error: the program was accepted"
  | .failure envelopes =>
      expectEqual "every error: one report per refused word, in source order"
        (envelopes.map summary) expected
      -- One response, so the protocol needs distinct payload ids.
      match validateBatch (envelopes.map encode) with
      | .ok _ => pure ()
      | .error error => fail s!"every error: the reports are not a valid batch: {error.code}"
  -- Each word's report is the one the program with only that word as
  -- written gets: the others reduced to a call to themselves, which checks
  -- against the declared effect. `u`'s effect is refused whatever its body,
  -- so `u`, `c` and `c2` are left out, except for `u`, `c` and `c2`
  -- themselves, which are kept together.
  let unusable := ["u", "c", "c2"]
  for (word, code, line, column) in expected do
    let alone := String.intercalate "\n" ((source.splitOn "\n").map fun text =>
      match (text.splitOn " ").drop 1 with
      | name :: _ =>
          if name == word || (unusable.contains word && unusable.contains name) then text
          else if unusable.contains name then ""
          else (text.splitOn ")").headD "" ++ ") " ++ name ++ " ;"
      | [] => text)
    let reports := match elaboratePipeline pipelineContext alone agentConfig with
      | .failure envelopes => envelopes.map summary
      | .success _ => []
    let wanted := if unusable.contains word then expected.filter (unusable.contains ·.1)
      else [(word, code, line, column)]
    expectEqual s!"every error: `{word}` alone" reports wanted
  -- A bad `use` ends the words that can be resolved: the ones before it
  -- are reported, then the `use`.
  match elaboratePipeline pipelineContext ": f ( -- b:Int ) foo ;\nuse nope;\n: g ( -- b:Int ) bar ;" agentConfig with
  | .failure envelopes =>
      expectEqual "every error: a bad use ends the file"
        (envelopes.map fun envelope => let (_, code, line, column) := summary envelope; (code, line, column))
        [("firth.name.unresolved", 1, 18), ("firth.name.unresolved", 2, 1)]
  | .success _ => fail "every error: a bad use was accepted"
  -- The words before a bad `use` are checked against every word's declared
  -- effect, those after it included: `a` calls `b`, declared after the
  -- `use`, as `b` declares, and `a2` hands `b` its values in the wrong
  -- order. The report names them by their sources, walking `b` too.
  let beforeUse := String.intercalate "\n" [
    ": a",
    "  (forall ρ; ρ xs:Seq Int^many -- ρ r:Int^many)",
    "  locals { xs } { xs 0 b };",
    ": a2",
    "  (forall ρ; ρ xs:Seq Int^many -- ρ r:Int^many)",
    "  locals { xs } { 0 xs b };",
    "use nope;",
    ": b",
    "  (forall ρ; ρ xs:Seq Int^many i:Int^many -- ρ r:Int^many)",
    "  prim seq-int.at;"]
  match elaboratePipeline pipelineContext beforeUse agentConfig with
  | .failure envelopes =>
      expectEqual "every error: a word before a bad use calls one declared after it"
        (envelopes.map fun envelope => let (word, code, line, column) := summary envelope; (word, code, line, column))
        [("a2", "firth.type.word-input-mismatch", 6, 24), ("", "firth.name.unresolved", 7, 1)]
      let message := match envelopes.head? >>= fun envelope => (Lean.Json.parse (encode envelope)).toOption with
        | some json => ((((json.getObjValD "body").getObjValD "message_params").getObjValD "message").getStr?).toOption.getD ""
        | none => ""
      expectEqual "every error: a call to a word after a bad use names its values"
        message "`b` in `a2` takes xs:Seq Int, i:Int, bottom to top, but here it gets, bottom to top, `0` (Int) and `xs` (Seq Int)."
  | .success _ => fail "every error: a bad use was accepted"
  -- A word whose own effect is refused reports that, even when it also
  -- calls a word whose effect is refused.
  match elaboratePipeline pipelineContext
      ": u (forall ρ; x:Int ρ -- ρ) drop ;\n: w (forall ρ; y:Int ρ -- ρ) u ;" agentConfig with
  | .failure envelopes =>
      expectEqual "every error: a word's own refused effect comes before an unchecked call"
        (envelopes.map fun envelope => let (word, code, _, _) := summary envelope; (word, code))
        [("u", "firth.type.invalid-signature"), ("w", "firth.type.invalid-signature")]
  | .success _ => fail "every error: two refused effects were accepted"

/-- A report found against the declared effect of a word that has an error
of its own says so, and names that word: fixing its effect instead of its
body can change the report. Only a report found against the effects of
called words (erasure, typing, refinements) says it, and a word's call to
itself does not count. -/
private def runAssumesTests : IO Unit := do
  let pipelineContext := contextWithSource "pipeline-assumes" "main.fth"
  let agentConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }
  -- `f` adds a Bool. `g`, `two` and `three` hand `f` a Bool, found against
  -- `f`'s declared effect. `two` calls `g` only after that, so its report
  -- does not depend on `g`; `three` calls `g` first. `short` underflows at
  -- `f`, an erasure error that depends on `f`. `h` binds its inputs out of
  -- order and `opens` underflows at its own `locals`, both found from the
  -- word alone, though they call `f`; `early` underflows before its call.
  -- `r` calls only itself. The branches of `other` leave different numbers
  -- of values, one of them through `f`. `hidden`'s true branch underflows
  -- on its own: `k`'s effect changes nothing the report shows, only what
  -- it does not. `m` hands `p` its values out of order, and the checked
  -- edit in its hint depends on `q` too. `typed` fails after its call to
  -- `same`, at two values it pushed itself: the message names only those,
  -- but the report's stack does change with `same`'s effect. `br` hands
  -- `cb`, in one branch of an `if`, its values out of order; a probe that
  -- changes `cb`'s shape gives a typing error after the report, which
  -- shows the report depends on `cb`. `longest` (from a recorded answer)
  -- does the same with `run`, where only `run`'s own effect with other
  -- types shows it. The checked edits in the
  -- hints of `h` and `m` depend on `f` and `q`, which the reports do not:
  -- the hint says so instead. So does `h2`'s, where the check found that
  -- the edit alone does not fix the word. `quiet` and `late` call `f` in a
  -- quotation they drop: a probe that makes `f` refuse its input stops the
  -- check there, before the report, which says nothing about the report.
  -- `pos` drops what `f` leaves, but its report shows the whole stack, and
  -- an `f` that takes nothing leaves the `5` there. `lu` leaves its linear input unused, found at the end of its
  -- `locals` block though placed where it is bound, so an underflow at `f`
  -- comes before it. `fp` leaves the wrong first type; with only that type fixed,
  -- `gp` gets past its first `prim +` and fails at the second, with
  -- another stack. `rg` (the reviewer's case) has a branch that shows what
  -- `rf` leaves, so a fix to `rf`'s output type alone changes the report.
  -- In `g3`, the branches swap `f3`'s two outputs, so only a fix that
  -- changes both output types and keeps the input gets past the `if`.
  -- In `hs`, the edited word's erasure stops at the second `drop`, after
  -- the call to `q` and before the one to `f`, so its hint names `q` only.
  -- `hl` uses its linear `a` twice. Erasure finds that at the first `a`,
  -- before it reads `q`, though it reports it at the second (Codex on #176),
  -- so its hint names nothing.
  -- `m2` misfeeds `p` too; with the hint's edit it fails at `prim +` in
  -- typing, before it calls `q`, but erasure has read `q`'s effect by then:
  -- with three inputs for `q`, the edited word underflows at `q` instead.
  let source := String.intercalate "\n" [
    ": f ( a:Int -- b:Int ) true prim + ;",
    ": g ( -- b:Int ) true f ;",
    ": h ( a:Int b:Int -- r:Int ) locals { b a } { a f b prim + } ;",
    ": hs ( a:Int b:Int -- r:Int ) locals { b a } { a q b prim + drop drop f } ;",
    ": hl ( a:Int^linear b:Int^linear -- r:Int ) locals { b a } { a q a } ;",
    ": r ( n:Int -- m:Int ) r true prim + ;",
    ": two ( -- b:Int ) true f 1 g prim + ;",
    ": three ( -- b:Int ) g true f prim + ;",
    ": short ( -- b:Int ) f ;",
    ": opens ( -- r:Int ) locals { x } { x f } ;",
    ": early ( a:Int -- b:Int ) swap f ;",
    ": other ( a:Int -- b:Int ) true [ f ] [ drop drop 0 ] if ;",
    ": k (forall ρ; ρ xs:Seq Bool^many i:Int^many b:Bool^many -- ρ r:Bool^many) 1 prim + ;",
    ": hidden (forall ρ; ρ xs:Seq Bool^many -- ρ b:Bool^many) dup prim seq-bool.len 0 prim = [ drop drop true ] [ swap 0 true k ] if ;",
    ": p (forall ρ; ρ a:Int^many b:Bool^many -- ρ r:Int^many) prim + ;",
    ": q (forall ρ; ρ r:Int^many -- ρ s:Int^many) true prim + ;",
    ": m (forall ρ; ρ -- ρ r:Int^many) true 1 p q ;",
    ": same (forall ρ; ρ -- ρ) drop ;",
    ": typed (forall ρ; ρ a:Int^many b:Int^many c:Int^many -- ρ r:Int^many) same true 1 prim + ;",
    ": cb (forall ρ; ρ a:Int^many b:Bool^many -- ρ r:Int^many) prim + ;",
    ": br (forall ρ; ρ x:Int^many -- ρ r:Int^many) dup 0 prim = [ true 1 cb prim + ] [ ] if ;",
    ": hc (forall ρ; ρ acc:Int^many k:Int^many xs:Seq Int^many -- ρ r:Int^many) true prim + ;",
    ": h2 (forall ρ; ρ xs:Seq Int^many k:Int^many -- ρ n:Int^many) locals { k xs } { 0 xs k hc } ;",
    ": run (forall ρ; ρ xs:Seq Int^many prev:Int^many n:Int^many most:Int^many i:Int^many -- ρ r:Int^many) true prim + ;",
    ": longest (forall ρ; ρ xs:Seq Int^many -- ρ r:Int^many) locals { xs } { xs prim seq-int.len 0 prim = [ 0 ] [ xs 0 prim seq-int.at 1 0 1 xs run ] if } ;",
    ": quiet ( -- r:Int ) [ 5 f ] drop true 1 prim + ;",
    ": pos ( -- r:Int ) 5 f drop true 1 prim + ;",
    ": late ( -- r:Bool ) [ 5 f ] drop 7 ;",
    ": lu ( a:Int^linear -- r:Int ) locals { a } { 5 f } ;",
    ": m2 (forall ρ; ρ -- ρ r:Int^many) true 1 p true prim + q ;",
    ": fp ( -- a:Int b:Int ) true 1 ;",
    ": gp ( -- r:Int ) fp 1 prim + true 1 prim + ;",
    ": rf ( forall ρ; ρ s:Seq Int n:Int -- ρ r:Seq Int ) true prim + ;",
    ": rg ( -- r:Int ) true [ [ 0 ] ] [ prim seq-int.empty 5 rf ] if ;",
    ": f3 ( n:Int -- a:Bool b:Bool ) 1 ;",
    ": g3 ( -- r:Int ) 5 f3 true [ ] [ swap ] if true 1 prim + ;"]
  let summary (envelope : Envelope) : String × (List String × List String) × String × String :=
    match Lean.Json.parse (encode envelope) with
    | .ok json =>
        let params := (json.getObjValD "body").getObjValD "message_params"
        let names (key : String) := match params.getObjValD key with
          | .arr callees => callees.toList.filterMap (·.getStr?.toOption)
          | _ => []
        ((params.getObjValD "word").getStr?.toOption.getD "", (names "assumes", names "edit_assumes"),
          (params.getObjValD "message").getStr?.toOption.getD "",
          (params.getObjValD "hint").getStr?.toOption.getD "")
    | .error _ => ("", ([], []), "", "")
  match elaboratePipeline pipelineContext source agentConfig with
  | .success _ => fail "assumes: the program was accepted"
  | .failure envelopes =>
      let reports := envelopes.map summary
      expectEqual "assumes: the words whose reports depend on another reported word"
        (reports.map fun (word, assumes, _) => (word, assumes.1))
        [("f", []), ("g", ["f"]), ("h", []), ("hs", []), ("hl", []), ("r", []), ("two", ["f"]), ("three", ["g", "f"]),
         ("short", ["f"]), ("opens", []), ("early", []), ("other", ["f"]),
         ("k", []), ("hidden", []), ("p", []), ("q", []), ("m", ["p"]),
         ("same", []), ("typed", ["same"]), ("cb", []), ("br", ["cb"]), ("hc", []), ("h2", []), ("run", []), ("longest", ["run"]),
         ("quiet", []), ("pos", ["f"]), ("late", []), ("lu", []),
         ("m2", ["p"]), ("fp", []), ("gp", ["fp"]),
         ("rf", []), ("rg", ["rf"]), ("f3", []), ("g3", ["f3"])]
      expectEqual "assumes: the words whose hint's checked edit depends on another reported word"
        ((reports.filter fun (_, assumes, _) => !assumes.2.isEmpty).map fun (word, assumes, _) => (word, assumes.2))
        [("h", ["f"]), ("hs", ["q"]), ("m", ["q"]), ("h2", ["hc"]), ("m2", ["q"])]
      let endsWith (word clause : String) (hint : Bool := false) : IO Unit :=
        match reports.find? (·.1 == word) with
        | some (_, _, message, hintText) =>
            let text := if hint then hintText else message
            unless text.endsWith clause do
              fail s!"assumes: `{word}`'s {if hint then "hint" else "message"} does not end with the clause: {text}"
        | none => fail s!"assumes: no report for `{word}`"
      endsWith "g" "`g` calls `f`, which has an error of its own; this report assumes `f` keeps its stack effect."
      endsWith "two" "`two` calls `f`, which has an error of its own; this report assumes `f` keeps its stack effect."
      endsWith "three" "`three` calls `g` and `f`, which have errors of their own; this report assumes they keep their stack effects."
      endsWith "m" "That edit was checked assuming `q`, which has an error of its own, keeps its stack effect." (hint := true)
      endsWith "h" "That edit was checked assuming `f`, which has an error of its own, keeps its stack effect." (hint := true)
      for (word, _, message, _) in reports do
        if ["f", "h", "r", "opens", "early", "hidden", "quiet", "late", "lu"].contains word && (message.splitOn "this report assumes").length > 1 then
          fail s!"assumes: `{word}`'s report says it depends on another word: {message}"
      match validateBatch (envelopes.map encode) with
      | .ok _ => pure ()
      | .error error => fail s!"assumes: the reports are not a valid batch: {error.code}"
  -- merge-sorted at cec3707 (haiku-firth-2, answer 1), verbatim. `merge-loop`
  -- calls `merge-loop-y` only in the true branch of its outer `if`, and the
  -- report is about the false branch. A probe that changes
  -- `merge-loop-y`'s shape stops the check at the inner `if` of the true
  -- branch, before the report.
  let mergeSorted := ": main\n  (forall ρ; ρ xs:Seq Int^many ys:Seq Int^many -- ρ merged:Seq Int^many)\n  locals { xs ys } { 0 0 prim seq-int.empty xs ys merge-loop };\n\n: merge-loop\n  (forall ρ; ρ i:Int^many j:Int^many result:Seq Int^many xs:Seq Int^many ys:Seq Int^many -- ρ final:Seq Int^many)\n  locals { i j result xs ys } {\n    i xs prim seq-int.len prim =\n    [\n      j ys prim seq-int.len prim =\n      [ result ]\n      [ ys j prim seq-int.at result prim seq-int.push j 1 prim + ys xs merge-loop-y ]\n      if\n    ]\n    [\n      j ys prim seq-int.len prim =\n      [ xs i prim seq-int.at result prim seq-int.push i 1 prim + xs ys merge-loop ]\n      [\n        xs i prim seq-int.at ys j prim seq-int.at prim <\n        [ xs i prim seq-int.at result prim seq-int.push i 1 prim + xs ys merge-loop ]\n        [ ys j prim seq-int.at result prim seq-int.push j 1 prim + xs ys merge-loop ]\n        if\n      ]\n      if\n    ]\n    if\n  };\n\n: merge-loop-y\n  (forall ρ; ρ j:Int^many result:Seq Int^many ys:Seq Int^many xs:Seq Int^many -- ρ final:Seq Int^many)\n  locals { j result ys xs } {\n    j ys prim seq-int.len prim =\n    [ result ]\n    [ ys j prim seq-int.at result prim seq-int.push j 1 prim + ys xs merge-loop-y ]\n    if\n  };\n"
  match elaboratePipeline pipelineContext mergeSorted agentConfig with
  | .success _ => fail "assumes: merge-sorted was accepted"
  | .failure envelopes =>
      expectEqual "assumes: merge-sorted's reports depend on no other word"
        (envelopes.map fun envelope => let (word, assumes, _) := summary envelope; (word, assumes.1))
        [("merge-loop", []), ("merge-loop-y", [])]
  -- merge-sorted at c6a964a (haiku-firth-2, answer 1), verbatim. The hint
  -- for `merge-loop`'s misordered `locals` checks an edit whose first error is
  -- a typing one before the calls to `append-rest`, but erasure has read
  -- every call's arity by then: give `append-rest` no outputs and the edited
  -- word's first error moves.
  let appendRest := ": main\n  (forall ρ; ρ xs:Seq Int^many ys:Seq Int^many -- ρ merged:Seq Int^many)\n  prim seq-int.empty swap swap 0 0 merge-loop;\n\n: merge-loop\n  (forall ρ; ρ result:Seq Int^many xs:Seq Int^many ys:Seq Int^many i:Int^many j:Int^many -- ρ merged:Seq Int^many)\n  locals { result xs ys i j } {\n    i xs prim seq-int.len prim < [\n      j ys prim seq-int.len prim < [\n        i xs prim seq-int.at j ys prim seq-int.at prim < [\n          i xs prim seq-int.at result prim seq-int.push\n          xs ys i 1 prim + j merge-loop\n        ] [\n          j ys prim seq-int.at result prim seq-int.push\n          xs ys i j 1 prim + merge-loop\n        ] if\n      ] [\n        result xs i append-rest\n      ] if\n    ] [\n      result ys j append-rest\n    ] if\n  };\n\n: append-rest\n  (forall ρ; ρ result:Seq Int^many xs:Seq Int^many idx:Int^many -- ρ merged:Seq Int^many)\n  locals { result xs idx } {\n    idx xs prim seq-int.len prim < [\n      idx xs prim seq-int.at result prim seq-int.push xs idx 1 prim + append-rest\n    ] [ result ] if\n  };\n"
  match elaboratePipeline pipelineContext appendRest agentConfig with
  | .success _ => fail "assumes: merge-sorted (c6a964a) was accepted"
  | .failure envelopes =>
      expectEqual "assumes: merge-sorted (c6a964a)'s checked edits and the words they read"
        (envelopes.map fun envelope => let (word, assumes, _) := summary envelope; (word, assumes))
        [("merge-loop", ([], ["append-rest"])), ("append-rest", ([], []))]

/-- An underflow where the values missing can only have come from the word's
caller says how many inputs the word declares and how many its body takes;
one where a local, or a quotation, may be what is missing does not. -/
private def runDeclaredInputsTests : IO Unit := do
  let pipelineContext := contextWithSource "pipeline-declared-inputs" "main.fth"
  let agentConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }
  let underflow := "firth.type.stack-underflow"
  -- The report says each of `needles`, and with the inputs it says the word
  -- takes declared, written here by hand as `fixed`, the source has no
  -- underflow left.
  let declaredCase (label source : String) (needles : List String) (fixed : String) : IO Unit := do
    match reportsWithCode (elaboratePipeline pipelineContext source agentConfig) underflow with
    | [envelope] =>
        let emitted := encode envelope
        expectValidCode label underflow emitted
        for needle in needles do
          unless emitted.contains needle do
            fail s!"{label}: the report does not say {needle}: {emitted}"
        match elaboratePipeline pipelineContext fixed agentConfig with
        | .success _ => pure ()
        | .failure envelopes =>
            unless (envelopes.filter fun envelope => (encode envelope).contains underflow).isEmpty do
              fail s!"{label}: with the inputs declared, the body still runs short: {envelopes.map encode}"
    | envelopes => fail s!"{label}: expected one {underflow} diagnostic, got {envelopes.length}"
  let notDeclared (label source : String) (needles : List String := []) : IO Unit := do
    match reportsWithCode (elaboratePipeline pipelineContext source agentConfig) underflow with
    | [envelope] =>
        let emitted := encode envelope
        if emitted.contains " declares " then
          fail s!"{label}: the report blames the declared inputs: {emitted}"
        for needle in needles do
          unless emitted.contains needle do
            fail s!"{label}: the report does not say {needle}: {emitted}"
    | envelopes => fail s!"{label}: expected one {underflow} diagnostic, got {envelopes.length}"
  -- Copied verbatim from seq-sum in round 1 of S7 run 8, sample 2
  -- (eval/s7/runs/2026-09-29-haiku-4c379e0/haiku-firth-2/solutions-2.json).
  -- The report used to be "A `locals` block or an operation here needs
  -- more values than the stack holds."
  let seqSum := ": sum-acc\n  (forall ρ; ρ xs:Seq Int^many i:Int^many acc:Int^many -- ρ result:Int^many)\n  locals { xs i acc } {\n    i xs prim seq-int.len prim < [\n      xs\n      i 1 prim +\n      xs i prim seq-int.at acc prim +\n      sum-acc\n    ] [\n      acc\n    ] if\n  };\n\n: main\n  ( -- result:Int^many)\n  locals { xs } {\n    xs 0 0\n    sum-acc\n  };\n"
  declaredCase "no inputs declared" seqSum
    ["`locals { xs }` in `main` names 1 value, but no value is on the stack before it. `main` declares no inputs, but its body takes 1 input.",
      "declare 1 more input in its stack effect. Otherwise push them before `locals { xs }`."]
    (seqSum.replace "( -- result:Int^many)" "( xs:Seq Int^many -- result:Int^many)")
  -- The block names the declared input and one more.
  declaredCase "one more than declared" ": f ( a:Int^many -- r:Int^many ) locals { a b } { a b prim + } ;\n"
    ["`locals { a b }` in `f` names 2 values, but only 1 value is on the stack before it. `f` declares 1 input, but its body takes 2 inputs."]
    ": f ( a:Int^many b:Int^many -- r:Int^many ) locals { a b } { a b prim + } ;\n"
  -- The declared input is used up before a later block.
  declaredCase "inputs used up" ": f ( a:Int^many -- r:Int^many ) locals { a } { a drop locals { b c } { b c prim + } } ;\n"
    ["`f` declares 1 input, but its body takes 3 inputs.", "declare 2 more inputs in its stack effect."]
    ": f ( b:Int^many c:Int^many a:Int^many -- r:Int^many ) locals { a } { a drop locals { b c } { b c prim + } } ;\n"
  -- With one input declared the body runs short again, at the second block:
  -- it takes two.
  declaredCase "short twice" ": f ( -- r:Int^many ) locals { xs } { xs 1 prim + locals { y z } { y z prim + } } ;\n"
    ["`f` declares no inputs, but its body takes 2 inputs."]
    ": f ( p:Int^many xs:Int^many -- r:Int^many ) locals { xs } { xs 1 prim + locals { y z } { y z prim + } } ;\n"
  -- An operation, not a block.
  declaredCase "an operation" ": f ( -- r:Int^many ) 1 prim + ;\n"
    ["`prim +` in `f` takes 2 values", "`f` declares no inputs, but its body takes 1 input."]
    ": f ( a:Int^many -- r:Int^many ) 1 prim + ;\n"
  -- A call to a word whose effect has a row, short of one value, and of both.
  let rowCallee := ": g (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many) prim + ;\n"
  declaredCase "a call to a word with a row" (rowCallee ++ ": f ( -- r:Int^many ) 1 g ;\n")
    ["`g` in `f` takes 2 values", "`f` declares no inputs, but its body takes 1 input."]
    (rowCallee ++ ": f ( a:Int^many -- r:Int^many ) 1 g ;\n")
  declaredCase "a call to a word with a row, given nothing" (rowCallee ++ ": f ( -- r:Int^many ) g ;\n")
    ["`f` declares no inputs, but its body takes 2 inputs."]
    (rowCallee ++ ": f ( a:Int^many b:Int^many -- r:Int^many ) g ;\n")
  -- A call to a word whose effect has no row: the pipeline has no account of
  -- the values it gets, so erasure says how many it needs.
  let closedCallee := ": g ( a:Int^many b:Int^many -- r:Int^many ) prim + ;\n"
  declaredCase "a call to a word with no row" (closedCallee ++ ": f ( -- r:Int^many ) 1 g ;\n")
    ["`g` in `f` needs 2 values, but only 1 value is on the stack before it. `f` declares no inputs, but its body takes 1 input.",
      "declare 1 more input in its stack effect. Otherwise push them before `g`."]
    (closedCallee ++ ": f ( a:Int^many -- r:Int^many ) 1 g ;\n")
  -- The call named as the source writes it, not by its canonical name.
  let inVocab := "vocab v {\n: g ( a:Int^many b:Int^many -- r:Int^many ) prim + ;\n}\nuse v as w;\n"
  declaredCase "a call through an alias" (inVocab ++ ": f ( -- r:Int^many ) 1 w.g ;\n")
    ["`w.g` in `f` needs 2 values", "Otherwise push them before `w.g`."]
    (inVocab ++ ": f ( a:Int^many -- r:Int^many ) 1 w.g ;\n")
  -- Kernel atoms.
  declaredCase "swap" ": f ( -- x:Int^many y:Int^many ) swap ;\n"
    ["`swap` in `f` needs 2 values, but no value is on the stack before it. `f` declares no inputs, but its body takes 2 inputs.",
      "declare 2 more inputs in its stack effect. Otherwise push them before `swap`."]
    ": f ( a:Int^many b:Int^many -- x:Int^many y:Int^many ) swap ;\n"
  declaredCase "dup" ": f ( -- r:Int^many ) dup prim + ;\n"
    ["`dup` in `f` needs 1 value, but no value is on the stack before it. `f` declares no inputs, but its body takes 1 input."]
    ": f ( a:Int^many -- r:Int^many ) dup prim + ;\n"
  declaredCase "drop" ": f ( a:Int^many -- r:Bool^many ) drop drop true ;\n"
    ["`drop` in `f` needs 1 value, but no value is on the stack before it. `f` declares 1 input, but its body takes 2 inputs."]
    ": f ( a:Int^many b:Int^many -- r:Bool^many ) drop drop true ;\n"
  declaredCase "quote" ": f ( -- r:Int^many ) quote call ;\n"
    ["`quote` in `f` needs 1 value, but no value is on the stack before it. `f` declares no inputs, but its body takes 1 input."]
    ": f ( a:Int^many -- r:Int^many ) quote call ;\n"
  -- `call` and `dip` count the values the quotation they run takes, and the
  -- values missing go below the quotation, not just before the atom:
  -- `[ prim + ] x call` would run `x`. Each hint is followed in `fixed`
  -- below: the value pushed before the quotation, or the condition, checks.
  declaredCase "call" ": f ( a:Int^many -- r:Int^many ) [ prim + ] call ;\n"
    ["`call` in `f` needs 3 values, but only 2 values are on the stack before it. `f` declares 1 input, but its body takes 2 inputs.",
      "Otherwise push them before the quotation `call` runs."]
    ": f ( a:Int^many b:Int^many -- r:Int^many ) [ prim + ] call ;\n"
  declaredCase "dip" ": f ( -- r:Int^many ) [ 1 ] dip prim + ;\n"
    ["`dip` in `f` needs 2 values, but only 1 value is on the stack before it. `f` declares no inputs, but its body takes 1 input.",
      "Otherwise push them before the quotation `dip` runs."]
    ": f ( a:Int^many -- r:Int^many ) [ 1 ] dip prim + ;\n"
  -- `if` counts its condition and the values its branches take.
  declaredCase "if" ": f ( -- r:Int^many ) true [ prim + ] [ prim - ] if ;\n"
    ["`if` in `f` needs 5 values, but only 3 values are on the stack before it. `f` declares no inputs, but its body takes 2 inputs.",
      "Otherwise push them before the condition `if` tests."]
    ": f ( a:Int^many b:Int^many -- r:Int^many ) true [ prim + ] [ prim - ] if ;\n"
  declaredCase "dip keeping a value" ": f ( -- r:Int^many ) 5 [ prim + ] dip prim + ;\n"
    ["`f` declares no inputs, but its body takes 2 inputs.", "Otherwise push them before the value `dip` keeps."]
    ": f ( a:Int^many b:Int^many -- r:Int^many ) 5 [ prim + ] dip prim + ;\n"
  declaredCase "if with no condition" ": f ( -- r:Int^many ) [ 1 ] [ 2 ] if ;\n"
    ["`f` declares no inputs, but its body takes 1 input.",
      "Otherwise push them before the quotations `if` chooses between. The value missing is the `Bool` that `if` tests."]
    ": f ( c:Bool^many -- r:Int^many ) [ 1 ] [ 2 ] if ;\n"
  -- The condition is among the values missing, and goes on top of the
  -- others: `true 1 2 [ prim + ] [ prim - ] if` would test `2` (below).
  declaredCase "if with no condition, short of more" ": f ( -- r:Int^many ) [ prim + ] [ prim - ] if ;\n"
    ["`if` in `f` needs 5 values, but only 2 values are on the stack before it. `f` declares no inputs, but its body takes 3 inputs.",
      "Otherwise push them before the quotations `if` chooses between. Either way, the `Bool` that `if` tests goes last, on top of the others."]
    ": f ( a:Int^many b:Int^many c:Bool^many -- r:Int^many ) [ prim + ] [ prim - ] if ;\n"
  -- With an input declared, the new inputs may not go on top of it, so only
  -- pushing them is given an order.
  declaredCase "if with no condition, an input declared" ": f ( a:Int^many -- r:Int^many ) drop [ prim + ] [ prim - ] if ;\n"
    ["`f` declares 1 input, but its body takes 4 inputs.",
      "Otherwise push them before the quotations `if` chooses between. If you push them, the `Bool` that `if` tests goes last, on top of the others."]
    ": f ( x:Int^many y:Int^many c:Bool^many a:Int^many -- r:Int^many ) drop [ prim + ] [ prim - ] if ;\n"
  -- The hint's other way, followed as written for each case above: the
  -- values pushed where it says, and the word checks.
  for (label, pushed) in [
      ("call", ": f ( a:Int^many -- r:Int^many ) 7 [ prim + ] call ;\n"),
      ("dip", ": f ( -- r:Int^many ) 5 [ 1 ] dip prim + ;\n"),
      ("dip keeping a value", ": f ( -- r:Int^many ) 7 8 5 [ prim + ] dip prim + ;\n"),
      ("if", ": f ( -- r:Int^many ) 3 4 true [ prim + ] [ prim - ] if ;\n"),
      ("if with no condition", ": f ( -- r:Int^many ) true [ 1 ] [ 2 ] if ;\n"),
      ("if with no condition, short of more", ": f ( -- r:Int^many ) 1 2 true [ prim + ] [ prim - ] if ;\n"),
      ("if with no condition, an input declared",
        ": f ( a:Int^many -- r:Int^many ) drop 1 2 true [ prim + ] [ prim - ] if ;\n")] do
    match elaboratePipeline pipelineContext pushed agentConfig with
    | .success _ => pure ()
    | .failure envelopes => fail s!"{label}: pushed where the hint says, the word is refused: {envelopes.map encode}"
  -- The order matters: with the condition pushed first, `if` tests `2` and
  -- its branches get `true`. The refusal must be that one, not another.
  match elaboratePipeline pipelineContext ": f ( -- r:Int^many ) true 1 2 [ prim + ] [ prim - ] if ;\n" agentConfig with
  | .success _ => fail "the condition pushed first: the word checks, so the hint need not give an order"
  | .failure [envelope] =>
      let emitted := encode envelope
      unless emitted.contains "firth.type.primitive-input-mismatch" && emitted.contains "`true` (Bool)" do
        fail s!"the condition pushed first: refused, but not for its branches getting `true`: {emitted}"
  | .failure envelopes => fail s!"the condition pushed first: expected one report, got {envelopes.map encode}"
  -- A quotation whose effect rests on a call to a word with no row is not
  -- exact, since typing has that word take the whole stack. The count still
  -- holds: had the call been refused with the input declared, it would be
  -- refused inside the quotation, before the `call`, and nothing would be said.
  let closedOne := ": w ( -- x:Int^many ) 1 ;\n"
  declaredCase "an inexact quotation" (closedOne ++ ": f ( -- r:Int^many ) [ drop w ] call ;\n")
    ["`f` declares no inputs, but its body takes 1 input."]
    (closedOne ++ ": f ( a:Int^many -- r:Int^many ) [ drop w ] call ;\n")
  -- The body takes one input and leaves nothing: the comparison with the
  -- declared result is made at the signature, before the `drop`, but after
  -- the body is checked, so it does not stop the count.
  declaredCase "a result missing too" ": f ( -- r:Int^many ) drop ;\n"
    ["`f` declares no inputs, but its body takes 1 input."]
    ": f ( a:Int^many -- r:Int^many ) drop ;\n"
  -- With one input declared, the inner block is short while `x` is an
  -- unused local, which is not blamed on the inputs: the body takes at
  -- least one.
  match reportsWithCode (elaboratePipeline pipelineContext
      ": f ( -- r:Int^many ) locals { x } { locals { y } { x y prim + } } ;\n" agentConfig) underflow with
  | [envelope] =>
      let emitted := encode envelope
      for needle in ["`f` declares no inputs, but its body takes at least 1 input.", "declare 1 more input in its stack effect, or more."] do
        unless emitted.contains needle do
          fail s!"short with a local unused: the report does not say {needle}: {emitted}"
  | envelopes => fail s!"short with a local unused: expected one {underflow} diagnostic, got {envelopes.length}"
  -- The local `a` is not used yet: the inner block was meant to name a
  -- value, not a new input.
  notDeclared "a local unused" ": f ( a:Int^many -- r:Int^many ) locals { a } { locals { b } { a b prim + } } ;\n"
    ["A `locals` block or an operation here needs more values than the stack holds."]
  -- Both inputs are locals, which are not values on the stack.
  notDeclared "an operation under locals" ": f ( a:Int^many b:Int^many -- r:Int^many ) locals { a b } { prim + } ;\n"
    ["The locals here, `a` and `b`, are not values on the stack"]
  -- A word with a row takes the values below its inputs from its caller.
  notDeclared "an effect with a row"
    ": f (forall ρ; ρ a:Int^many -- ρ r:Int^many) locals { a } { a drop locals { b c } { b c prim + } } ;\n"
    ["A `locals` block or an operation here needs more values than the stack holds."]
  -- An operation inside a `locals` block: a local may have been meant.
  notDeclared "an atom under locals" ": f ( a:Int^many -- r:Int^many ) locals { a } { a swap prim - } ;\n"
    ["`swap` needs more values than the stack holds here."]
  -- A quotation is what is missing.
  notDeclared "call with no quotation" ": f ( -- r:Int^many ) call ;\n"
    ["`call` needs more values than the stack holds here."]
  notDeclared "dip with no quotation" ": f ( a:Int^many -- r:Int^many ) dip ;\n"
    ["`dip` needs more values than the stack holds here."]
  notDeclared "if with one branch" ": f ( a:Bool^many -- r:Int^many ) [ 1 ] if ;\n"
    ["`if` needs more values than the stack holds here."]
  notDeclared "compose" ": f ( -- r:Int^many ) [ 1 ] compose call ;\n"
    ["`compose` needs more values than the stack holds here."]
  -- A word whose effect has no row takes the whole stack, so with inputs
  -- declared the call to `g`, before the underflow, is refused: declaring
  -- them is not the fix.
  let closedPush := ": g ( -- x:Int^many ) 1 ;\n"
  notDeclared "an operation after a call to a word with no row" (closedPush ++ ": f ( -- r:Int^many ) g prim + ;\n")
  notDeclared "a block after a call to a word with no row"
    (closedPush ++ ": main ( -- r:Int^many ) g locals { a b } { a b prim + } ;\n")
    ["A `locals` block or an operation here needs more values than the stack holds."]
  -- The stack is not tracked after a quotation of unknown effect ran:
  -- erasure counts the quotations `call` ran as still there, so the third
  -- `drop` looks short of one value where the body takes two.
  notDeclared "an untracked stack" ": f ( -- r:Int^many ) [ 2 ] [ call ] call drop drop drop 5 ;\n"
    ["`drop` needs more values than the stack holds here."]

/-- A word whose effect has no row takes the whole stack, so a call to it
with more on the stack is refused. The report names the word, says its effect
has no row, and writes the effect with a row; the test writes that effect in
place of the declared one and the program then checks. Typing names the word
only when giving it a row, and only it, removes the refusal
(`closedCallFor`), so a call with a row, or a closed call given values of the
wrong types, is not told this. -/
private def runClosedCalleeTests : IO Unit := do
  let pipelineContext := contextWithSource "pipeline-closed" "main.fth"
  let agentConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }
  let hintOf (envelope : Envelope) : String :=
    match Lean.Json.parse (encode envelope) with
    | .ok json => (((json.getObjValD "body").getObjValD "message_params").getObjValD "hint").getStr?.toOption.getD ""
    | .error _ => ""
  let closedText := "takes the whole stack: its effect has no row"
  -- The report, the effect its hint writes for `word`, and the program
  -- with that effect in place of `declared` checks.
  let closedCase (label code source word declared : String) (needles : List String) : IO Unit := do
    match reportsWithCode (elaboratePipeline pipelineContext source agentConfig) code with
    | [envelope] =>
        let emitted := encode envelope
        expectValidCode label code emitted
        for needle in (closedText :: needles) do
          unless emitted.contains needle do
            fail s!"{label}: the report does not say {needle}: {emitted}"
        if emitted.contains "own body is refused" then
          fail s!"{label}: the report says the callee's body is then refused: {emitted}"
        let marker := s!"declare it `: {(word.splitOn ".").getLastD word} "
        let written := (((hintOf envelope).splitOn marker)[1]?.map fun rest => (rest.splitOn "`")[0]!).getD ""
        unless written.startsWith "(forall " do
          fail s!"{label}: the hint does not write `{word}` with a row: {hintOf envelope}"
        unless (source.splitOn declared).length == 2 do
          fail s!"{label}: the declared effect is not in the source once"
        match elaboratePipeline pipelineContext (source.replace declared written) agentConfig with
        | .success _ => pure ()
        | .failure envelopes =>
            fail s!"{label}: with `{word}` declared {written}, the program is refused: {envelopes.map encode}"
    | envelopes => fail s!"{label}: expected one {code} diagnostic, got {envelopes.length}"
  let notClosed (label code source : String) : IO Unit := do
    match reportsWithCode (elaboratePipeline pipelineContext source agentConfig) code with
    | [envelope] =>
        let emitted := encode envelope
        if emitted.contains closedText || emitted.contains "declare it `:" then
          fail s!"{label}: the report says the callee takes the whole stack: {emitted}"
    | envelopes => fail s!"{label}: expected one {code} diagnostic, got {envelopes.length}"
  -- Copied verbatim from primes-up-to in
  -- eval/s7/runs/2026-09-29-locals-guide/arm-b/haiku-firth-1/answer-3.md.
  -- `is-prime` is called in a branch of `prime-loop`, whose row is below
  -- it. The report used to be "the false branch takes (empty)", with no
  -- word named.
  closedCase "closed callee in a branch" "firth.type.branch-mismatch"
    ": main\n  (n:Int^many -- primes:Seq Int^many)\n  locals { n } { prim seq-int.empty 2 n prime-loop };\n\n: prime-loop\n  (forall ρ; ρ result:Seq Int^many candidate:Int^many n:Int^many -- ρ res:Seq Int^many)\n  locals { result candidate n } {\n    candidate n prim < prim not\n    [ result ]\n    [\n      candidate locals { num } {\n        num is-prime\n        [ result num prim seq-int.push ]\n        [ result ]\n        if\n      }\n      candidate 1 prim + n prime-loop\n    ]\n    if\n  };\n\n: is-prime\n  (num:Int^many -- result:Bool^many)\n  locals { num } {\n    num 2 prim <\n    [ false ]\n    [ 2 num check-prime ]\n    if\n  };\n\n: check-prime\n  (forall ρ; ρ divisor:Int^many num:Int^many -- ρ result:Bool^many)\n  locals { divisor num } {\n    divisor divisor prim * num prim < prim not\n    [ true ]\n    [\n      num divisor prim mod 0 prim =\n      [ false ]\n      [ divisor 1 prim + num check-prime ]\n      if\n    ]\n    if\n  };\n" "is-prime" "(num:Int^many -- result:Bool^many)"
    ["The false branch of `if` in `prime-loop` cannot run on the stack it is given, because of its call to `is-prime`",
      -- The branch runs on the three locals, with the row below them.
      "so the false branch takes Seq Int Int Int, but below the condition and the two quotations the stack is ρ Seq Int Int Int",
      "declare it `: is-prime (forall ρ; ρ num:Int^many -- ρ result:Bool^many)`"]
  -- A value the body pushed is below the call
  -- (examples/programs/refused/closed-effect-value-below.firth).
  closedCase "closed callee at the call" "firth.type.word-input-mismatch"
    ": add2 ( a:Int^many b:Int^many -- r:Int^many ) prim + ;\n\n: value-below\n  ( x:Int^many n:Int^many -- r:Int^many s:Int^many )\n  locals { x n } { n x 1 add2 };\n"
    "add2" "( a:Int^many b:Int^many -- r:Int^many )"
    ["`add2` takes the whole stack: its effect has no row, but here in `value-below` the stack before it is Int Int Int, more than its inputs.",
      "declare it `: add2 (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)`"]
  -- In a vocabulary, the hint declares the word by its own name, which
  -- is how it is written there (Codex on #228).
  closedCase "closed callee in a vocabulary" "firth.type.word-input-mismatch"
    "vocab v {\n: add2 ( a:Int^many b:Int^many -- r:Int^many ) prim + ;\n\n: value-below\n  ( x:Int^many n:Int^many -- r:Int^many s:Int^many )\n  locals { x n } { n x 1 add2 };\n}\n"
    "v.add2" "( a:Int^many b:Int^many -- r:Int^many )"
    ["declare it `: add2 (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)`"]
  -- An effect that binds a row it does not use: the hint uses that row
  -- rather than binding another (Codex on #228).
  closedCase "closed callee with an unused row binder" "firth.type.word-input-mismatch"
    ": add2 (forall ρ2; a:Int^many b:Int^many -- r:Int^many) prim + ;\n\n: value-below\n  ( x:Int^many n:Int^many -- r:Int^many s:Int^many )\n  locals { x n } { n x 1 add2 };\n"
    "add2" "(forall ρ2; a:Int^many b:Int^many -- r:Int^many)"
    ["declare it `: add2 (forall ρ2; ρ2 a:Int^many b:Int^many -- ρ2 r:Int^many)`: ρ2 stands for the values below its inputs"]
  -- `outer` calls `inner`, which has no row either: with only `outer`'s
  -- effect given a row, `outer`'s own body is refused, and the hint says
  -- so (the pipeline checks the source with that effect).
  let nested := ": inner ( a:Int^many -- r:Int^many ) 1 prim + ;\n: outer ( a:Int^many -- r:Int^many ) inner ;\n: w ( x:Int^many n:Int^many -- r:Int^many s:Int^many ) locals { x n } { n x outer } ;\n"
  match reportsWithCode (elaboratePipeline pipelineContext nested agentConfig) "firth.type.word-input-mismatch" with
  | [envelope] =>
      let emitted := encode envelope
      for needle in [closedText, "declare it `: outer (forall ρ; ρ a:Int^many -- ρ r:Int^many)`",
          "With only that change, `outer`'s own body is refused, so its body has to change as well."] do
        unless emitted.contains needle do
          fail s!"closed callee calling a closed word: the report does not say {needle}: {emitted}"
      let edited := nested.replace "outer ( a:Int^many -- r:Int^many )" "outer (forall ρ; ρ a:Int^many -- ρ r:Int^many)"
      match reportsIn (elaboratePipeline pipelineContext edited agentConfig) "outer" with
      | [] => fail "closed callee calling a closed word: with the row, `outer` is not refused"
      | _ => pure ()
  | envelopes => fail s!"closed callee calling a closed word: expected one report, got {envelopes.length}"
  -- A closed word that calls itself with a value below: with a row it
  -- would leave that value behind, so its body is refused too, though this
  -- report is already in it (Codex on #228).
  let recursive := ": outer ( a:Int^many -- r:Int^many ) 1 swap outer ;\n"
  match reportsWithCode (elaboratePipeline pipelineContext recursive agentConfig) "firth.type.word-input-mismatch" with
  | [envelope] =>
      let emitted := encode envelope
      for needle in [closedText, "With only that change, `outer`'s own body is refused"] do
        unless emitted.contains needle do
          fail s!"closed word calling itself: the report does not say {needle}: {emitted}"
  | envelopes => fail s!"closed word calling itself: expected one report, got {envelopes.length}"
  -- The same calls with a row, given values of the wrong types.
  notClosed "a callee with a row" "firth.type.word-input-mismatch"
    ": add2 (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many) prim + ;\n: w (forall ρ; ρ x:Int^many -- ρ r:Int^many) locals { x } { true x add2 } ;\n"
  -- No row, but the values on top are of the wrong types: a row would not
  -- help.
  notClosed "a closed callee given the wrong types" "firth.type.word-input-mismatch"
    ": add2 ( a:Int^many b:Int^many -- r:Int^many ) prim + ;\n: w (forall ρ; ρ x:Int^many -- ρ r:Int^many) locals { x } { true x add2 } ;\n"
  notClosed "a closed callee in a branch given the wrong types" "firth.type.branch-mismatch"
    ": add2 ( a:Int^many b:Int^many -- r:Int^many ) prim + ;\n: w (forall ρ; ρ x:Int^many -- ρ r:Int^many) locals { x } { true x x 0 prim < [ add2 ] [ swap drop ] if } ;\n"

/-- `shortEdit` with a literal written after the call: moved only for an
input of its type, and as it is written. -/
private def runMovedLiteralTests : IO Unit := do
  let pipelineContext := contextWithSource "pipeline-literal" "main.fth"
  let agentConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }
  let callReport (label code source : String) (needles : List String) (absent : List String) : IO Unit := do
    match reportsWithCode (elaboratePipeline pipelineContext source agentConfig) code with
    | [envelope] =>
        let emitted := encode envelope
        for needle in needles do
          unless emitted.contains needle do fail s!"{label}: the report does not say {needle}: {emitted}"
        for needle in absent do
          if emitted.contains needle then fail s!"{label}: the report says {needle}: {emitted}"
    | envelopes => fail s!"{label}: expected one {code} diagnostic, got {envelopes.map encode}"
  -- A sequence literal has a type, so it is moved for an input of that type
  -- and not for another.
  for (type, literal) in [("Int", "{ 1 2 }"), ("Bool", "{ true }")] do
    callReport s!"a Seq {type} literal after the call" "firth.type.stack-underflow"
      (s!": g (forall ρ; ρ n:Int xs:Seq {type} -- ρ n:Int) drop ;\n: f (forall ρ; ρ -- ρ n:Int) 3 g {literal} ;\n")
      [s!"and `{literal}` is written after it. Write `{literal} g` in place of `g {literal}` on line 2."] []
  -- An edit never changes a value: the spaces, the quote and the comment
  -- marks in a literal are kept, whatever stands before it.
  for literal in ["\"a  b\"", "\"a \\\"  b\"", "\"(*  \\\\  *)\""] do
    callReport s!"the literal {literal} after the call" "firth.type.stack-underflow"
      (s!": g (forall ρ; ρ n:Int t:Text -- ρ n:Int) drop ;\n: f (forall ρ; ρ -- ρ n:Int) (* \"  *) 3   g   {literal} ;\n")
      [(Lean.Json.compress (.str s!"and `{literal}` is written after it. Write `{literal} g` in place of `g {literal}` on line 2.")).drop 1 |>.dropEnd 1 |>.toString] []
  callReport "a quote character before a literal with two spaces" "firth.type.stack-underflow"
    ": g (forall ρ; ρ n:Int c:Int t:Text -- ρ n:Int) drop drop ;\n: f (forall ρ; ρ -- ρ n:Int) 3 g '\"' \"a  b\" ;\n"
    ["a  b"] ["`'\\\"' \\\"a b"]
  -- A reordering keeps them too, and no edit is offered past a comment.
  let write := ": g (forall ρ; ρ n:Int t:Text -- ρ t:Text) swap drop ;\n: f (w:World^linear -- w:World^linear) "
  callReport "a literal with two spaces, reordered" "firth.type.word-input-mismatch"
    (write ++ "\"a  b\"   1 g swap prim io.write-out ;")
    ["write `1 \\\"a  b\\\"` in place of `\\\"a  b\\\" 1` on line 2"] ["a b"]
  callReport "a comment between the values reordered" "firth.type.word-input-mismatch"
    (write ++ "\"a  b\" \\ one\n 1 g swap prim io.write-out ;") ["`g` in `f` takes n:Int, t:Text"] ["in place of"]
  callReport "a comment in a value reordered" "firth.type.word-input-mismatch"
    (write.replace "n:Int" "n:Seq Int" ++ "\"a\" { 1 \\ one\n 2 } g swap prim io.write-out ;")
    ["`g` in `f` takes n:Seq Int, t:Text"] ["in place of"]
  -- A `\` comment between the values moved would swallow what the edit
  -- writes after it on that line.
  callReport "a line comment between the values after the call" "firth.type.stack-underflow"
    ": g (forall ρ; ρ n:Int c:Int d:Int -- ρ n:Int m:Int) drop ;\n: f (forall ρ; ρ -- ρ n:Int m:Int) 3 g 1 \\ one\n  2\n;\n"
    ["`g` in `f` takes 3 values"] ["in place of"]
  callReport "a Seq Bool literal for a Seq Int" "firth.type.stack-underflow"
    ": g (forall ρ; ρ n:Int xs:Seq Int -- ρ n:Int) drop ;\n: f (forall ρ; ρ -- ρ n:Int) 3 g { true } ;\n"
    ["`g` in `f` takes 2 values"] ["in place of"]

/-- Reports of a word or primitive handed values it does not take. -/
private def runCallAccountTests : IO Unit := do
  let pipelineContext := contextWithSource "pipeline-call" "main.fth"
  let agentConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }
  let hintOf (envelope : Envelope) : String :=
    match Lean.Json.parse (encode envelope) with
    | .ok json => (((json.getObjValD "body").getObjValD "message_params").getObjValD "hint").getStr?.toOption.getD ""
    | .error _ => ""
  let upTo (text marker : String) : String := (text.splitOn marker).headD ""
  -- A word or primitive handed values it does not take: the report names
  -- each value by its source (`Account.ofCall`). Where the values were
  -- pushed one after another and their names and types say where each
  -- goes, it gives the edit that pushes them in order, checked by the
  -- pipeline. The test applies the edit as the hint writes it and runs the
  -- result on the reference interpreter, against values worked out by hand.
  let runValues (program : CheckedProgram) (word : String) (inputs : List Firth.Interpreter.Literal) :
      Option (List Firth.Interpreter.Literal) :=
    let toProgram (kernel : KernelProgram) : Firth.Interpreter.Program :=
      kernel.foldr (fun located rest => .cons located.atom rest) .empty
    let dictionary : Firth.Interpreter.Dictionary := fun name =>
      (program.words.find? (·.name == name)).map fun checked =>
        { type := Firth.ReferenceRun.adapterWordType, body := toProgram checked.program }
    let rec steps : Nat → Firth.Interpreter.Config → Option Firth.Interpreter.Stack
      | 0, _ => none
      | fuel + 1, config =>
          match Firth.Interpreter.step (Firth.Interpreter.standardGamma []) dictionary Firth.Interpreter.defaultCosts config with
          | .terminal final => some final.stack
          | .stuck _ => none
          | .stepped next _ => steps fuel next
    let start := (inputs.map Firth.Interpreter.Value.literal).reverse
    (steps 100000 { stack := start, program := .cons (.word word) .empty }).bind fun stack =>
      stack.reverse.mapM fun
        | .literal value => some value
        | _ => none
  -- The edit the hint states, applied where the source has it: just
  -- before the operation reported, which must happen once. The hint writes
  -- the source with its whitespace collapsed, so the source is too.
  let applyCallHint (written hint operation : String) : Option String :=
    let source := " ".intercalate (((written.map fun c => if c.isWhitespace then ' ' else c).splitOn " ").filter (!·.isEmpty))
    match (hint.splitOn "write `")[1]? with
    | none => none
    | some rest =>
        let replacement := upTo rest "`"
        match (rest.splitOn "` in place of `")[1]? with
        | none => none
        | some after =>
            let written := upTo after "`" ++ " " ++ operation
            if (source.splitOn written).length != 2 then none
            else some (source.replace written (replacement ++ " " ++ operation))
  let fieldOf (envelope : Envelope) (field : String) : String :=
    match Lean.Json.parse (encode envelope) with
    | .ok json => (((json.getObjValD "body").getObjValD "message_params").getObjValD field).getStr?.toOption.getD ""
    | .error _ => ""
  let callReport (label code source : String) (needles : List String) (absent : List String := []) :
      IO (String × String) := do
    -- The answers copied here may have errors in other words too; the
    -- report under test is the one with this code.
    match reportsWithCode (elaboratePipeline pipelineContext source agentConfig) code with
    | [envelope] =>
        let emitted := encode envelope
        expectValidCode label code emitted
        for needle in needles do
          unless emitted.contains needle do
            fail s!"{label}: the report does not say {needle}: {emitted}"
        for needle in absent do
          if emitted.contains needle then
            fail s!"{label}: the report says {needle}: {emitted}"
        pure (hintOf envelope, fieldOf envelope "at")
    | envelopes => fail s!"{label}: expected one {code} diagnostic, got {envelopes.length}"
  let expectRuns (label source word : String) (inputs expected : List Firth.Interpreter.Literal) : IO Unit := do
    match elaboratePipeline pipelineContext source agentConfig with
    | .success program =>
        match runValues program word inputs with
        | some result =>
            unless result == expected do
              fail s!"{label}: after the edit `{word}` leaves {repr result}, not {repr expected}"
        | none => fail s!"{label}: after the edit `{word}` does not run"
    | .failure envelopes => fail s!"{label}: after the edit the program is refused: {envelopes.map encode}"
  let callCase (label code source : String) (needles absent : List String) (word : String)
      (inputs expected : List Firth.Interpreter.Literal) : IO Unit := do
    let (hint, operation) ← callReport label code source needles absent
    match applyCallHint source hint operation with
    | some edited => expectRuns label edited word inputs expected
    | none => fail s!"{label}: the hint's edit does not apply: {hint}"
  -- The text replaced is found twice on its line, the first time handed
  -- to `f` in the order `f` takes: the hint names the column of the second.
  -- Planted: without the column the hint would name either. `f` gives `i`,
  -- 1, and the value at 1 is 6.
  callCase "the text replaced found twice on its line" "firth.type.primitive-input-mismatch"
      ": f (forall ρ; ρ i:Int^many xs:Seq Int^many -- ρ r:Int^many) drop ;\n: w (forall ρ; ρ xs:Seq Int^many i:Int^many -- ρ r:Int^many) locals { xs i } { i xs f i xs prim seq-int.at prim + } ;"
      ["write `xs i` in place of `i xs` on line 2, column 87. With that edit `w` checks."] []
      "w" [.intSeq [5, 6, 7], .int 1] [.int 7]
  -- With the edit this word is typed, but is refused as its values are not
  -- confirmed to lie where the source means them: the hint does not say that it checks.
  let placed (word : String) :=
    ": ap (forall ρ ρ2; ρ f:[ ρ -- ρ2 ] -- ρ2) call ; : tee (forall ρ ρ2; ρ f:[ ρ -- ρ2 ] -- ρ2 g:[ ρ -- ρ2 ]) locals { f } { f ap f } ;\n: g (forall ρ; ρ n:Int^many b:Bool^many -- ρ r:Int^many) drop ;\n" ++
    word.replace "HERE" "3 [ 1 prim + ] [ call [ ] tee ap ] call prim +"
  let at_ (call : String) := placed s!": w (forall ρ; ρ xs:Seq Int^many i:Int^many -- ρ r:Int^many) locals \{ xs i } \{ {call} prim seq-int.at HERE } ;"
  let _ ← callReport "an edit after which the values are not confirmed" "firth.type.primitive-input-mismatch" (at_ "i xs")
    ["write `xs i` in place of `i xs` on line 3. With that edit, the next error in `w` is at line 3, column 131."]
    ["With that edit `w` checks.", "which has an error of its own"]
  let _ ← callReport "the word as that edit leaves it" "firth.elaboration.misplaced-value" (at_ "xs i") []
  -- An edit that is chosen among several is still named: that the values
  -- are not confirmed says nothing of what the author meant.
  let _ ← callReport "a removal after which the values are not confirmed" "firth.type.primitive-input-mismatch" (at_ "xs i i")
    ["One value too many is pushed before it.", "Remove the `i` written at line 3, column 85. With that edit, the next error in `w` is at line 3, column 132."]
    ["With that edit `w` checks."]
  let _ ← callReport "a local moved after which the values are not confirmed" "firth.type.stack-underflow"
    (placed ": w (forall ρ; ρ n:Int^many -- ρ r:Int^many) locals { n } { true g n HERE } ;")
    ["by moving the local of that name, `n`, written after `g`, into its place before it: write `n true g` in place of `true g n` on line 3. With that edit, the next error in `w` is at line 3, column 100."]
    ["With that edit `w` checks."]
  -- Haiku's seq-sum at 470c6d0 (haiku-firth-1, answer 2), verbatim: `main`
  -- pushes the sequence last. `xs` is named like the input it is for, so
  -- it goes first; the two `0`s are the same. 4 + 5 + 6.
  callCase "sequence pushed last" "firth.type.word-input-mismatch"
      ": sum-loop\n  (forall ρ; ρ xs:Seq Int^many acc:Int^many i:Int^many -- ρ result:Int^many)\n  locals { xs acc i } {\n    i xs prim seq-int.len prim <\n    [\n      xs i prim seq-int.at acc prim +\n      xs swap\n      i 1 prim +\n      sum-loop\n    ]\n    [ acc ]\n    if\n  };\n\n: main\n  (forall ρ; ρ xs:Seq Int^many -- ρ result:Int^many)\n  locals { xs } {\n    0 0 xs sum-loop\n  };"
      ["`sum-loop` in `main` takes xs:Seq Int, acc:Int, i:Int, bottom to top, but here it gets, bottom to top, `0` (Int), `0` (Int) and `xs` (Seq Int).",
       "To push them in its order, write `xs 0 0` in place of `0 0 xs` on line 18. With that edit `main` checks."]
      [] "main" [.intSeq [4, 5, 6]] [.int 15]
  -- keep-positive at 470c6d0 (haiku-firth-1, answer 2), verbatim: `result`
  -- and `xs` are both Seq Int, and the order they were pushed in would put
  -- the empty sequence in `xs`. `xs` is named, so the empty one is
  -- `result`. The loop keeps the values that are not negative.
  callCase "names before types" "firth.type.word-input-mismatch"
      ": filter-loop\n  (forall ρ; ρ xs:Seq Int^many result:Seq Int^many i:Int^many -- ρ result-final:Seq Int^many)\n  locals { xs result i } {\n    i xs prim seq-int.len prim <\n    [\n      xs i prim seq-int.at 0 prim <\n      [\n        result\n      ]\n      [\n        result xs i prim seq-int.at prim seq-int.push\n      ]\n      if\n      xs swap\n      i 1 prim +\n      filter-loop\n    ]\n    [ result ]\n    if\n  };\n\n: main\n  (forall ρ; ρ xs:Seq Int^many -- ρ result:Seq Int^many)\n  locals { xs } {\n    prim seq-int.empty 0 xs filter-loop\n  };"
      ["write `xs prim seq-int.empty 0` in place of `prim seq-int.empty 0 xs`"]
      ["write `prim seq-int.empty xs 0`"] "main" [.intSeq [3, -1, 4]] [.intSeq [3, 4]]
  -- seq-sum at c6a964a (haiku-firth-2, answer 1), verbatim: `idx xs` is
  -- reversed inside a branch. The checker infers the branch's input from
  -- its body and so only fails at the second `prim +`, with inferred
  -- types; the report is at `prim seq-int.at`, where the mistake is.
  callCase "operands reversed in a branch" "firth.type.primitive-input-mismatch"
      ": main\n  (forall ρ; ρ xs:Seq Int^many -- ρ total:Int^many)\n  0 swap 0 sum-loop;\n\n: sum-loop\n  (forall ρ; ρ acc:Int^many xs:Seq Int^many idx:Int^many -- ρ total:Int^many)\n  locals { acc xs idx } {\n    idx xs prim seq-int.len prim < [\n      acc idx xs prim seq-int.at prim + xs idx 1 prim + sum-loop\n    ] [ acc ] if\n  };"
      ["`prim seq-int.at` in `sum-loop` takes the sequence (Seq Int) and the index (Int), bottom to top, but here it gets, bottom to top, `idx` (Int) and `xs` (Seq Int).",
       "write `xs idx` in place of `idx xs` on line 9. With that edit `sum-loop` checks."]
      ["`prim +` in `sum-loop`", "?t", " _"] "main" [.intSeq [4, 5, 6]] [.int 15]
  -- count-distinct at cec3707 (haiku-firth-2, answer 1), the helper
  -- verbatim: the push in a branch was reported as a `compose` the author
  -- never wrote. Adding 3 to [1, 2]; 2 is there already.
  callCase "push reversed in a branch" "firth.type.primitive-input-mismatch"
      ": count-distinct-search\n  (forall ρ; ρ elem:Int^many j:Int^many seen:Seq Int^many -- ρ updated:Seq Int^many)\n  locals { elem j seen } {\n    j seen prim seq-int.len prim =\n    [ elem seen prim seq-int.push ]\n    [\n      seen j prim seq-int.at elem prim =\n      [ seen ]\n      [ elem j 1 prim + seen count-distinct-search ] if\n    ]\n    if\n  };"
      ["`prim seq-int.push` in `count-distinct-search` takes the sequence (Seq Int) and the value pushed (Int), bottom to top, but here it gets, bottom to top, `elem` (Int) and `seen` (Seq Int).",
       "write `seen elem` in place of `elem seen` on line 5. With that edit `count-distinct-search` checks."]
      ["compose"] "count-distinct-search" [.int 3, .int 0, .intSeq [1, 2]] [.intSeq [1, 2, 3]]
  -- A `swap` between the values is part of what the edit replaces.
  callCase "values exchanged by swap" "firth.type.primitive-input-mismatch"
      ": at\n  (forall ρ; ρ xs:Seq Int^many n:Int^many -- ρ r:Int^many)\n  locals { xs n } { xs n swap prim seq-int.at };"
      ["write `xs n` in place of `xs n swap` on line 3. With that edit `at` checks."]
      [] "at" [.intSeq [5, 6, 7], .int 1] [.int 6]
  -- A refused `if` whose branch mends with an edit the pipeline checked
  -- (`staleEdit`, `missingEdit`): the test applies the edit as the hint
  -- writes it, on the source with its whitespace collapsed, where the text
  -- it replaces must occur once, and runs the result on the reference
  -- interpreter against values worked out by hand. Each answer is from run
  -- 10 (eval/s7/runs/2026-09-29-control), verbatim.
  let collapse (text : String) : String :=
    " ".intercalate (((text.map fun c => if c.isWhitespace then ' ' else c).splitOn " ").filter (!·.isEmpty))
  -- The line and column in "on line L, column C", when the hint gives one.
  let placeOf (text : String) : Option (Nat × Nat) := do
    let rest ← (text.splitOn "` on line ")[1]?
    let line ← (upTo rest ",").toNat?
    let column ← (upTo ((rest.splitOn ", column ")[1]?.getD "") ".").toNat?
    pure (line, column)
  let applyBranchHint (source hint : String) : Option String :=
    let original := source
    let source := collapse source
    match (hint.splitOn "write `")[1]? with
    | none => none
    | some rest =>
        let replacement := upTo rest "`"
        match (rest.splitOn "` in place of `")[1]? with
        | none => none
        | some after =>
            let written := upTo after "`"
            -- "on line L, column C" says where, when the text is found
            -- more than once; the edit then goes there and nowhere else.
            match placeOf after with
            | some (line, column) =>
                let lines := original.splitOn "\n"
                let before := "\n".intercalate (lines.take (line - 1))
                let prefix_ := (if line > 1 then before ++ "\n" else "") ++ (((lines[line - 1]?).getD "").take (column - 1)).toString
                let rest := collapse (original.drop prefix_.length).toString
                if rest.startsWith written then some (prefix_ ++ replacement ++ (rest.drop written.length).toString) else none
            | none =>
                if (source.splitOn written).length != 2 then none
                else some (source.replace written replacement)
  let branchCase (label source : String) (needles : List String) (word : String)
      (inputs expected : List Firth.Interpreter.Literal) : IO Unit := do
    let (hint, _) ← callReport label "firth.type.branch-mismatch" source needles
    match applyBranchHint source hint with
    | some edited => expectRuns label edited word inputs expected
    | none => fail s!"{label}: the hint's edit does not apply: {hint}"
  -- prefix-sums (4c379e0, haiku-firth-10, answer 3): the pushed sequence
  -- is left below the call, which gets `result` as it was. [1, 2, 3] has
  -- prefix sums [1, 3, 6].
  branchCase "a local's old value passed on" ": main\n  (forall ρ; ρ xs:Seq Int^many -- ρ sums:Seq Int^many)\n  locals { xs } {\n    0 0 prim seq-int.empty xs prefix-sums-helper\n  };\n\n: prefix-sums-helper\n  (forall ρ; ρ i:Int^many sum:Int^many result:Seq Int^many xs:Seq Int^many -- ρ result:Seq Int^many)\n  locals { i sum result xs } {\n    i xs prim seq-int.len prim = [ result ] [\n      xs i prim seq-int.at sum prim + locals { newsum } {\n        result newsum prim seq-int.push\n        i 1 prim + newsum result xs prefix-sums-helper\n      }\n    ] if\n  };\n"
    ["The result of `prim seq-int.push` is a new value of `result`, but `prefix-sums-helper` is then handed `result` as it was before, so the new value is left below.",
     "write `prim seq-int.push locals { result } { i 1 prim + newsum result xs prefix-sums-helper }` in place of `prim seq-int.push i 1 prim + newsum result xs prefix-sums-helper` on line 12. With that edit `prefix-sums-helper` checks."]
    "main" [.intSeq [1, 2, 3]] [.intSeq [1, 3, 6]]
  -- count-below (locals-guide arm b, haiku-firth-17, answer 3): the
  -- result of the inner `if` is a new `count` on both paths, and the call
  -- is handed the old one. [1, 5, 2, 8] has two values below 4.
  branchCase "an `if` result passed on as its local's old value" ": main\n  (forall ρ; ρ xs:Seq Int^many k:Int^many -- ρ count:Int^many)\n  locals { xs k } { 0 xs 0 k count-below-helper };\n\n: count-below-helper\n  (forall ρ; ρ count:Int^many xs:Seq Int^many i:Int^many k:Int^many -- ρ result:Int^many)\n  locals { count xs i k } {\n    i xs prim seq-int.len prim <\n    [ xs i prim seq-int.at k prim < [ count 1 prim + ] [ count ] if count xs i 1 prim + k count-below-helper ]\n    [ count ]\n    if\n  };\n"
    ["The result of an `if` is a new value of `count`, but `count-below-helper` is then handed `count` as it was before, so the new value is left below.",
     "write `if locals { count } { count xs i 1 prim + k count-below-helper }` in place of `if count xs i 1 prim + k count-below-helper` on line 9. With that edit `count-below-helper` checks."]
    "main" [.intSeq [1, 5, 2, 8], .int 4] [.int 2]
  -- Constructed: two new values left behind, both handed again as they
  -- were. The even numbers below 5 and the odd ones up to 5.
  branchCase "two new values passed on as the old ones" ": fill\n  (forall ρ; ρ evens:Seq Int^many odds:Seq Int^many i:Int^many n:Int^many -- ρ e:Seq Int^many o:Seq Int^many)\n  locals { evens odds i n } {\n    i n prim <\n    [ evens i prim seq-int.push odds i 1 prim + prim seq-int.push evens odds i 2 prim + n fill ]\n    [ evens odds ]\n    if\n  };\n"
    ["The result of `prim seq-int.push` and the result of `prim seq-int.push` are new values of `evens` and `odds`, but `fill` is then handed `evens` and `odds` as they were before, so the new values are left below.",
     "write `prim seq-int.push locals { evens odds } { evens odds i 2 prim + n fill }` in place of `prim seq-int.push evens odds i 2 prim + n fill` on line 5. With that edit `fill` checks."]
    "fill" [.intSeq [], .intSeq [], .int 0, .int 5] [.intSeq [0, 2, 4], .intSeq [1, 3, 5]]
  -- Planted: allocate-batch (locals-guide arm a, haiku-firth-17, answer 1),
  -- verbatim. `stock item-idx prim seq-int.at` is the stock held, an
  -- element, not a new `item-idx`, though it is the one Int local it was
  -- handed. Binding it to `item-idx` for `prim seq-int.set` checks and
  -- would set the wrong entry; #185 offered that edit. No edit now.
  let _ ← callReport "an element read is not a new index" "firth.type.branch-mismatch" ": allocate-item\n  (forall ρ; ρ item-idx:Int^many qty:Int^many whole:Bool^many stock:Seq Int^many -- ρ allocated:Int^many reason:Int^many stock:Seq Int^many)\n  locals { item-idx qty whole stock } {\n    stock item-idx prim seq-int.at\n    qty prim <\n    [ qty prim < ]\n    [ qty prim = ]\n    [ 0 prim < ]\n    if\n    [ qty 0 stock item-idx qty prim - prim seq-int.set ]\n    [\n      stock item-idx prim seq-int.at 0 prim =\n      [ 0 2 stock ]\n      [\n        whole\n        [ 0 3 stock ]\n        [ stock item-idx prim seq-int.at stock item-idx 0 prim seq-int.set 1 stock ]\n        if\n      ]\n      if\n    ]\n    if\n  };\n\n: loop\n  (forall ρ; ρ i:Int^many items:Seq Int^many qtys:Seq Int^many whole:Seq Bool^many stock:Seq Int^many allocated:Seq Int^many reasons:Seq Int^many -- ρ allocated:Seq Int^many reasons:Seq Int^many stock:Seq Int^many)\n  locals { i items qtys whole stock allocated reasons } {\n    i items prim seq-int.len prim <\n    [\n      items i prim seq-int.at\n      qtys i prim seq-int.at\n      whole i prim seq-bool.at\n      stock\n      allocate-item\n      i 1 prim +\n      items\n      qtys\n      whole\n      loop\n    ]\n    [ allocated reasons stock ]\n    if\n  };\n\n: main\n  (forall ρ; ρ stock:Seq Int^many items:Seq Int^many qtys:Seq Int^many whole:Seq Bool^many -- ρ stock-left:Seq Int^many allocated:Seq Int^many reasons:Seq Int^many)\n  locals { stock items qtys whole } {\n    0\n    items\n    qtys\n    whole\n    stock\n    prim seq-int.empty\n    prim seq-int.empty\n    loop\n  };\n"
    ["the result of `prim seq-int.at` is left below the result of `prim seq-int.set`, `1` and `stock`."] ["bind it to the name", "in place of"]
  -- Planted (the reviewer on #189): `n 10 prim mod` is a digit of `n`, not
  -- a new `n`, though `n` is the one Int local it was handed. Bound to `n`
  -- for the call, the word checks and never stops; #185 offered that edit.
  -- Only a sequence changed, a number stepped by `prim +` or `prim -`, or a
  -- truth value accumulated by `prim and` or `prim or` is a new value of
  -- its local. No edit.
  let _ ← callReport "a digit is not a new number" "firth.type.branch-mismatch" ": digits-loop\n  (forall ρ; ρ result:Seq Int^many n:Int^many -- ρ r:Seq Int^many)\n  locals { result n } { n 0 prim = [ result ] [ n 10 prim mod result n digits-loop ] if };\n"
    ["the result of `prim mod` is left below the result of `digits-loop`."] ["bind it to the name", "in place of"]
  -- count-distinct (4c379e0, haiku-firth-4, answer 2), verbatim: the element
  -- read at `i` stood for `i`, so the pushed values seemed meant for other
  -- inputs and no edit was offered. It is `val`, and the search starts at 0.
  let _ ← callReport "an element read placed as the value it is" "firth.type.branch-mismatch" ": is-in-result\n  (forall ρ; ρ result:Seq Int^many val:Int^many i:Int^many -- ρ found:Bool^many)\n  locals { result val i } {\n    [ i result prim seq-int.len prim < ]\n    [\n      i result prim seq-int.at\n      val prim =\n      [ true ]\n      [ result val i 1 prim + is-in-result ]\n      if\n    ]\n    [\n      false\n    ] if\n  };\n\n: count-distinct-helper\n  (forall ρ; ρ xs:Seq Int^many result:Seq Int^many i:Int^many -- ρ result:Seq Int^many)\n  locals { xs result i } {\n    [ i xs prim seq-int.len prim < ]\n    [\n      i xs prim seq-int.at\n      0 is-in-result\n      [ xs result i 1 prim + count-distinct-helper ]\n      [ i xs prim seq-int.at result prim seq-int.push xs swap i 1 prim + count-distinct-helper ]\n      if\n    ]\n    [\n      result\n    ] if\n  };\n\n: main\n  (forall ρ; ρ xs:Seq Int^many -- ρ count:Int^many)\n  prim seq-int.empty 0 count-distinct-helper prim seq-int.len;\n"
    ["write `result i xs prim seq-int.at 0 is-in-result` in place of `i xs prim seq-int.at 0 is-in-result` on line 22."]
  -- Planted: histogram (locals-guide arm b, haiku-firth-17, answer 3),
  -- verbatim. `histogram-count-loop` is handed `i` among its inputs, but
  -- the call after it is handed `i 1 prim +`, not `i`: the count is not a
  -- new `i`, and binding it so would check. No edit.
  let _ ← callReport "a local handed on changed is not handed again" "firth.type.branch-mismatch" ": main\n  (forall ρ; ρ xs:Seq Int^many k:Int^many -- ρ counts:Seq Int^many)\n  locals { xs k } { prim seq-int.empty xs 0 k histogram-loop };\n\n: histogram-loop\n  (forall ρ; ρ result:Seq Int^many xs:Seq Int^many i:Int^many k:Int^many -- ρ counts:Seq Int^many)\n  locals { result xs i k } {\n    i k prim <\n    [ xs 0 i histogram-count-loop result i 1 prim + xs k histogram-loop ]\n    [ result ]\n    if\n  };\n\n: histogram-count-loop\n  (forall ρ; ρ val:Int^many count:Int^many xs:Seq Int^many -- ρ res-count:Int^many)\n  locals { val count xs } {\n    xs prim seq-int.len 0 prim =\n    [ count ]\n    [ xs 0 prim seq-int.at val prim = [ count 1 prim + xs 1 drop val histogram-count-loop ] [ count xs 1 drop val histogram-count-loop ] if ]\n    if\n  };\n"
    ["the result of `histogram-count-loop` is left below the result of `histogram-loop`."] ["bind it to the name", "in place of"]
  -- seq-sum (8ea4a1d, haiku-firth-12, answer 3): the new `acc` and the new
  -- `index` are pushed in the other order, and `xs` not at all. By types
  -- the two Int values could go either way; by the locals they are
  -- computed from, only one. 4 + 5 + 6.
  branchCase "inputs by the locals they stand for" ": seq-sum-loop\n  (forall ρ; ρ xs:Seq Int^many index:Int^many acc:Int^many -- ρ result:Int^many)\n  locals { xs index acc } {\n    index xs prim seq-int.len prim < [\n      xs index prim seq-int.at acc prim +\n      index 1 prim +\n      seq-sum-loop\n    ] [\n      acc\n    ] if\n  };\n\n: main\n  (forall ρ; ρ xs:Seq Int^many -- ρ result:Int^many)\n  locals { xs } {\n    xs 0 0 seq-sum-loop\n  };\n"
    ["the result of `prim +` (from `acc`) and the result of `prim +` (from `index`), which by their names are for inputs in another order.",
     "write `xs index 1 prim + xs index prim seq-int.at acc prim + seq-sum-loop` in place of `xs index prim seq-int.at acc prim + index 1 prim + seq-sum-loop` on line 5. With that edit `seq-sum-loop` checks."]
    "main" [.intSeq [4, 5, 6]] [.int 15]
  -- primes-up-to (4c379e0, haiku-firth-3, answer 3): the text the edit
  -- replaces is in both branches on line 9, and only the second is the
  -- branch refused. Planted: without the column the hint would name either,
  -- and the first leaves the `if` refused. The primes below 4; the answer's
  -- own `check-divisor` tests `d d prim * n prim <`, so it takes 4 and 9
  -- for primes, a mistake of its own the edit leaves alone.
  branchCase "the text replaced found twice on its line" ": main\n  (forall ρ; ρ n:Int^many -- ρ primes:Seq Int^many)\n  locals { n } { prim seq-int.empty 2 n collect-primes };\n\n: collect-primes\n  (forall ρ; ρ result:Seq Int^many candidate:Int^many n:Int^many -- ρ primes:Seq Int^many)\n  locals { result candidate n } {\n    candidate n prim <\n    [ candidate is-prime-simple [ result candidate prim seq-int.push candidate 1 prim + n collect-primes ] [ candidate 1 prim + n collect-primes ] if ]\n    [ result ]\n    if\n  };\n\n: is-prime-simple\n  (forall ρ; ρ n:Int^many -- ρ result:Bool^many)\n  locals { n } {\n    n 2 prim <\n    [ false ]\n    [ n 2 prim = [ true ] [ n 2 check-divisor ] if ]\n    if\n  };\n\n: check-divisor\n  (forall ρ; ρ n:Int^many d:Int^many -- ρ result:Bool^many)\n  locals { n d } {\n    d d prim * n prim <\n    [ n d prim mod 0 prim = [ false ] [ n d 1 prim + check-divisor ] if ]\n    [ true ]\n    if\n  };\n"
    ["write `result candidate 1 prim + n collect-primes` in place of `candidate 1 prim + n collect-primes` on line 9, column 110. With that edit `collect-primes` checks."]
    "main" [.int 4] [.intSeq [2, 3]]
  -- all-true (4c379e0, haiku-firth-1, answer 2): the recursive call inside
  -- an inner `if` is given only the changed index.
  branchCase "an input named like a local" ": all-loop\n  (forall ρ; ρ flags:Seq Bool^many idx:Int^many -- ρ all:Bool^many)\n  locals { flags idx } {\n    idx flags prim seq-bool.len prim <\n    [ \n      flags idx prim seq-bool.at\n      [ idx 1 prim + all-loop ]\n      [ false ]\n      if\n    ]\n    [ true ]\n    if\n  };\n\n: main\n  (forall ρ; ρ flags:Seq Bool^many -- ρ all:Bool^many)\n  0 all-loop;\n"
    ["Push the first one (flags:Seq Bool) before it by writing the local of that name, `flags`: write `flags idx 1 prim + all-loop` in place of `idx 1 prim + all-loop` on line 7. With that edit `all-loop` checks."]
    "main" [.boolSeq [true, false, true]] [.bool false]
  branchCase "an input named like a local, all true" ": all-loop\n  (forall ρ; ρ flags:Seq Bool^many idx:Int^many -- ρ all:Bool^many)\n  locals { flags idx } {\n    idx flags prim seq-bool.len prim <\n    [ \n      flags idx prim seq-bool.at\n      [ idx 1 prim + all-loop ]\n      [ false ]\n      if\n    ]\n    [ true ]\n    if\n  };\n\n: main\n  (forall ρ; ρ flags:Seq Bool^many -- ρ all:Bool^many)\n  0 all-loop;\n" []
    "main" [.boolSeq [true, true]] [.bool true]
  -- Planted: the edit that binds the pushed sequence for the call would
  -- make the branches leave Int and Seq Int, so the refusal stays at the
  -- `if` and no edit is offered.
  let _ ← callReport "an edit that does not get past the `if`" "firth.type.branch-mismatch" ": count\n  (forall ρ; ρ xs:Seq Int^many -- ρ c:Int^many)\n  prim seq-int.len;\n\n: f\n  (forall ρ; ρ xs:Seq Int^many n:Int^many -- ρ r:Seq Int^many)\n  locals { xs n } { n 0 prim < [ xs ] [ xs n prim seq-int.push xs count ] if };"
    ["the result of `prim seq-int.push` is left below the result of `count`"] ["bind it to the name", "in place of"]
  -- Planted: by types alone the sequence computed from `ys` would go to
  -- `xs`, the first Seq Int input, and `k` after the empty one. The empty
  -- sequence stands for no local, so the names cannot say where each goes,
  -- and the one that does stand for a local says the types chose wrong: no
  -- edit.
  let _ ← callReport "types that would misplace a value" "firth.type.branch-mismatch"
    ": w\n  (forall ρ; ρ xs:Seq Int^many ys:Seq Int^many k:Int^many -- ρ r:Seq Int^many)\n  locals { xs ys k } { k 0 prim < [ ys ] [ ys 1 prim seq-int.push prim seq-int.empty w ] if };"
    ["`w` needs 3 values (xs:Seq Int, ys:Seq Int, k:Int)"] ["in place of"]
  -- Planted: by types the new `result` would go to `xs`, and the local
  -- `result` would be written for the input left: no edit.
  let _ ← callReport "a new value for another input" "firth.type.branch-mismatch" ": g\n  (forall ρ; ρ xs:Seq Int^many k:Int^many result:Seq Int^many -- ρ r:Seq Int^many)\n  locals { xs k result } { k 0 prim < [ result ] [ result k prim seq-int.push 5 g ] if };"
    ["`g` needs 3 values (xs:Seq Int, k:Int, result:Seq Int)"] ["in place of"]
  -- Planted: an effect naming two inputs alike. The one pushed value,
  -- from `x`, would fill both by name, and the edit would compute it twice:
  -- no edit.
  let _ ← callReport "two inputs of one name" "firth.type.branch-mismatch"
    ": h (forall ρ; ρ x:Int^many x:Int^many -- ρ r:Int^many) prim + ;\n: g\n  (forall ρ; ρ x:Int^many n:Int^many -- ρ r:Int^many)\n  locals { x n } { n 0 prim < [ x ] [ x 1 prim + h ] if };"
    ["exactly the values it takes, in this order: x:Int, x:Int"] ["in place of"]
  -- Planted: the recheck of a branch edit stops at the first erasure
  -- error, and here one follows the `if` (`locals { a b c }` handed one
  -- value), so typing never runs on the edited word. An edit that writes a
  -- local of the wrong type would pass the recheck: the edit compares the
  -- types itself. `result` is an Int here and `g` takes a Seq Int, so no
  -- edit; with a Seq Int `result` the edit is offered.
  let _ ← callReport "a local of another type, with a later erasure error" "firth.type.branch-mismatch"
    ": f\n  (forall ρ; ρ result:Int^many candidate:Int^many n:Int^many -- ρ r:Seq Int^many)\n  locals { result candidate n } {\n    candidate n prim <\n    [ candidate 1 prim + n g ]\n    [ prim seq-int.empty ]\n    if locals { a b c } { a }\n  };\n\n: g\n  (forall ρ; ρ result:Seq Int^many candidate:Int^many n:Int^many -- ρ r:Seq Int^many)\n  locals { result candidate n } { result };"
    ["`g` needs 3 values (result:Seq Int, candidate:Int, n:Int)"] ["in place of"]
  let _ ← callReport "a local of the input's type, with a later erasure error" "firth.type.branch-mismatch"
    ": f\n  (forall ρ; ρ result:Seq Int^many candidate:Int^many n:Int^many -- ρ r:Seq Int^many)\n  locals { result candidate n } {\n    candidate n prim <\n    [ candidate 1 prim + n g ]\n    [ prim seq-int.empty ]\n    if locals { a b c } { a }\n  };\n\n: g\n  (forall ρ; ρ result:Seq Int^many candidate:Int^many n:Int^many -- ρ r:Seq Int^many)\n  locals { result candidate n } { result };"
    ["write `result candidate 1 prim + n g` in place of `candidate 1 prim + n g` on line 5. With that edit, the next error in `f` is at line 7, column 17."] []
  -- Planted: likewise for a value the branch pushed, placed by the local
  -- it stands for. `result 1 prim +` stands for `result`, so by names it
  -- would go to `g`'s input `result`, but it is an Int where `g` takes a
  -- Seq Int: no edit. (Only an edit that reorders relies on this check: one
  -- that keeps the order is shown only where the types fit, first or last.)
  -- With a Seq Int `result`, `result 5 prim seq-int.push` fills it and the
  -- edit is offered.
  let _ ← callReport "a pushed value of another type, with a later erasure error" "firth.type.branch-mismatch"
    ": f\n  (forall ρ; ρ result:Int^many candidate:Int^many n:Int^many -- ρ r:Seq Int^many)\n  locals { result candidate n } {\n    candidate n prim <\n    [ result 1 prim + n g ]\n    [ prim seq-int.empty ]\n    if locals { a b c } { a }\n  };\n\n: g\n  (forall ρ; ρ n:Int^many result:Seq Int^many candidate:Int^many -- ρ r:Seq Int^many)\n  locals { n result candidate } { result };"
    ["`g` needs 3 values (n:Int, result:Seq Int, candidate:Int)"] ["in place of"]
  let _ ← callReport "a pushed value of the input's type, with a later erasure error" "firth.type.branch-mismatch"
    ": f\n  (forall ρ; ρ result:Seq Int^many candidate:Int^many n:Int^many -- ρ r:Seq Int^many)\n  locals { result candidate n } {\n    candidate n prim <\n    [ result 5 prim seq-int.push n g ]\n    [ prim seq-int.empty ]\n    if locals { a b c } { a }\n  };\n\n: g\n  (forall ρ; ρ n:Int^many result:Seq Int^many candidate:Int^many -- ρ r:Seq Int^many)\n  locals { n result candidate } { result };"
    ["write `n result 5 prim seq-int.push candidate g` in place of `result 5 prim seq-int.push n g` on line 5. With that edit, the next error in `f` is at line 7, column 17."] []
  -- Planted: likewise for a new value left behind. `xs 1 prim +` is handed
  -- no Int local, so its result is a new value of none: no edit binding it
  -- to `xs`. With `n 1 prim +` it is a new `n`, and the edit is offered.
  let _ ← callReport "a result of another type, with a later erasure error" "firth.type.branch-mismatch"
    ": g\n  (forall ρ; ρ xs:Seq Int^many -- ρ r:Seq Int^many)\n  ;\n\n: f\n  (forall ρ; ρ xs:Seq Int^many n:Int^many -- ρ r:Seq Int^many)\n  locals { xs n } { n 0 prim < [ xs ] [ xs 1 prim + xs g ] if locals { a b c } { a } };"
    ["the result of `prim +` is left below the result of `g`"] ["bind it to the name", "in place of"]
  let _ ← callReport "a new value of a local, with a later erasure error" "firth.type.branch-mismatch"
    ": g\n  (forall ρ; ρ n:Int^many -- ρ r:Seq Int^many)\n  drop prim seq-int.empty;\n\n: f\n  (forall ρ; ρ xs:Seq Int^many n:Int^many -- ρ r:Seq Int^many)\n  locals { xs n } { n 0 prim < [ xs ] [ n 1 prim + n g ] if locals { a b c } { a } };"
    ["write `prim + locals { n } { n g }` in place of `prim + n g` on line 7. With that edit, the next error in `f` is at line 7, column 87."] []
  -- Planted: two results of an `if` merged by an outer `if`, one standing
  -- for `a` and one for `b`. The merged value stands for neither, so its
  -- place is told by types alone, not "by their names" as if from `a`.
  let _ ← callReport "an `if` whose paths stand for different locals" "firth.type.branch-mismatch"
    ": h (forall ρ; ρ a:Int^many s:Seq Int^many b:Int^many -- ρ r:Int^many) drop drop ;\n: g\n  (forall ρ; ρ a:Int^many b:Int^many s:Seq Int^many c:Int^many -- ρ r:Int^many)\n  locals { a b s c } {\n    c 0 prim = [ 0 ] [\n      s c 1 prim < [ c 2 prim < [ a 1 prim + ] [ a 1 prim - ] if ] [ c 3 prim < [ b 1 prim + ] [ b 1 prim - ] if ] if h\n    ] if\n  };\n"
    ["in the place of the last 2 (s:Seq Int, b:Int)"] ["(from `a`)", "by their names"]
  -- count-below (8ea4a1d, haiku-firth-11, answer 1), verbatim: the inner
  -- `if`'s condition is written after its two quotations. Moving it first
  -- makes the word check; [1, 5, 2, 8] has two values below 4.
  let (hint, _) ← callReport "a condition after its quotations" "firth.type.expected-bool" ": main\n  (forall ρ; ρ xs:Seq Int^many k:Int^many -- ρ count:Int^many)\n  locals { xs k } {\n    xs k 0 0 count-loop\n  };\n\n: count-loop\n  (forall ρ; ρ xs:Seq Int^many k:Int^many i:Int^many count:Int^many -- ρ result:Int^many)\n  locals { xs k i count } {\n    i xs prim seq-int.len prim <\n    [\n      xs\n      k\n      i 1 prim +\n      [ count 1 prim + ]\n      [ count ]\n      xs i prim seq-int.at k prim <\n      if\n      count-loop\n    ]\n    [ count ]\n    if\n  };\n"
    ["`if` finds the condition on top of its two quotations, not under them.",
     "Write the condition before the first `[`: write `xs i prim seq-int.at k prim < [ count 1 prim + ] [ count ] if` in place of `[ count 1 prim + ] [ count ] xs i prim seq-int.at k prim < if` on line 15. With that edit `count-loop` checks."]
  match applyBranchHint ": main\n  (forall ρ; ρ xs:Seq Int^many k:Int^many -- ρ count:Int^many)\n  locals { xs k } {\n    xs k 0 0 count-loop\n  };\n\n: count-loop\n  (forall ρ; ρ xs:Seq Int^many k:Int^many i:Int^many count:Int^many -- ρ result:Int^many)\n  locals { xs k i count } {\n    i xs prim seq-int.len prim <\n    [\n      xs\n      k\n      i 1 prim +\n      [ count 1 prim + ]\n      [ count ]\n      xs i prim seq-int.at k prim <\n      if\n      count-loop\n    ]\n    [ count ]\n    if\n  };\n" hint with
  | some edited => expectRuns "a condition after its quotations" edited "main" [.intSeq [1, 5, 2, 8], .int 4] [.int 2]
  | none => fail s!"a condition after its quotations: the hint's edit does not apply: {hint}"
  -- Planted: primes-up-to (8ea4a1d, haiku-firth-11, answer 1), verbatim.
  -- Moving `is-prime` before the quotations leaves the `if` refused (its
  -- branches leave different numbers of values): no edit.
  let _ ← callReport "a condition moved that does not get past the `if`" "firth.type.word-input-mismatch" ": main\n  (forall ρ; ρ n:Int^many -- ρ primes:Seq Int^many)\n  locals { n } {\n    prim seq-int.empty 2 primes-loop\n  };\n\n: primes-loop\n  (forall ρ; ρ result:Seq Int^many candidate:Int^many -- ρ out:Seq Int^many)\n  locals { result candidate } {\n    [ candidate 10 prim < ]\n    [ [ result candidate prim seq-int.push candidate 1 prim + ] [ candidate 1 prim + ] is-prime if primes-loop ]\n    [ 0 prim not prim not ]\n    candidate 10 prim <\n    if\n  };\n\n: is-prime\n  (forall ρ; ρ candidate:Int^many -- ρ prime:Bool^many)\n  locals { candidate } {\n    [ prim not prim not ]\n    [ candidate 2 2 is-prime-check ]\n    candidate 2 prim <\n    if\n  };\n\n: is-prime-check\n  (forall ρ; ρ candidate:Int^many divisor:Int^many limit:Int^many -- ρ prime:Bool^many)\n  locals { candidate divisor limit } {\n    [ candidate divisor prim mod 0 prim = prim not ]\n    [ [ prim not prim not ] [ divisor 1 prim + limit is-prime-check ] divisor limit prim < if ]\n    [ 0 prim not prim not ]\n    divisor divisor prim * candidate prim <\n    if\n  };\n"
    ["`is-prime` in `primes-loop`"] ["before the first `[`"]
  -- Planted: a condition that, as written, acts on the quotations under it.
  -- The checker accepts `swap` on top of them and refuses only the `if`;
  -- moved first, `swap` would exchange `a` and `b` and the word would check
  -- with another meaning, so no edit is offered (the reviewer on #187).
  let _ ← callReport "a condition that acts on its quotations" "firth.type.expected-bool"
    ": pick2\n  (forall ρ; ρ a:Int^many b:Int^many c:Int^many -- ρ r:Int^many)\n  locals { a b c } {\n    a b [ prim + ] [ prim - ] swap c 0 prim < if\n  };"
    [] ["before the first `[`"]
  -- Refused inside the condition, the condition was never accepted on the
  -- quotations, so moving it has one reading: `dup` then copies `n`.
  let dupFirst := ": g\n  (forall ρ; ρ n:Int^many -- ρ n2:Int^many r:Int^many)\n  [ 1 ] [ 2 ] dup 0 prim < if\n  ;"
  let (hint, _) ← callReport "a condition refused on its quotations" "firth.type.primitive-input-mismatch" dupFirst
    ["Write the condition before the first `[`: write `dup 0 prim < [ 1 ] [ 2 ] if` in place of `[ 1 ] [ 2 ] dup 0 prim < if` on line 3. With that edit `g` checks."]
  match applyBranchHint dupFirst hint with
  | some edited => expectRuns "a condition refused on its quotations" edited "g" [.int 5] [.int 5, .int 2]
  | none => fail s!"a condition refused on its quotations: the hint's edit does not apply: {hint}"
  -- An edit is said to get past the refused `if` only when its next error
  -- shows the check went beyond it. Planted: an error at the `if`, or one
  -- before it found by erasure, or found by typing when typing refused the
  -- `if`, may have stopped the check short of it.
  let pastCases : List (String × Bool × Bool × Nat × Bool) :=
    [ ("after, by erasure", true, false, 20, true)
    , ("after, by typing", false, true, 20, true)
    , ("a type error before an `if` erasure refused", true, true, 5, true)
    , ("at the `if`", true, true, 10, false)
    , ("before, by erasure", true, false, 5, false)
    , ("before, by typing, when typing refused it", false, true, 5, false) ]
  for (name, byErasure, typing, offset, expected) in pastCases do
    if editGetsPast byErasure typing 10 offset != expected then
      throw <| IO.userError s!"edit gets past its `if`: {name}: expected {expected}"
  -- An edit that gets past this operation but not the next mistake says
  -- where that is: digits at cec3707 (haiku-firth-1, answer 1), the helper
  -- verbatim, where a `swap` also puts the sequence on top for the call.
  -- The second report's edit drops that `swap`; with both, 123 gives its
  -- digits from the last.
  let digits := ": extract-digits\n  (forall ρ; ρ result:Seq Int^many n:Int^many -- ρ final:Seq Int^many)\n  locals { result n } {\n    n 0 prim =\n    [ result ]\n    [\n      n 10 prim mod result prim seq-int.push\n      n 10 prim div swap extract-digits\n    ]\n    if\n  };"
  -- The same with the values on two lines: the edit joins them, so the
  -- next error is on the line after the edit, one earlier than in the
  -- source as written. The edited source is written out here by hand, and
  -- the checker must report its error where the hint says.
  let digitsTwoLines := digits.replace "n 10 prim mod result prim seq-int.push" "n 10 prim mod\n      result prim seq-int.push"
  let digitsJoined := digits.replace "n 10 prim mod result prim seq-int.push" "result n 10 prim mod prim seq-int.push"
  let _ ← callReport "digits, the values on two lines" "firth.type.primitive-input-mismatch" digitsTwoLines
    ["write `result n 10 prim mod` in place of `n 10 prim mod result` on line 7. With that edit, the next error in `extract-digits` is at line 8, column 26."]
  match elaboratePipeline pipelineContext digitsJoined agentConfig with
  | .failure [envelope] =>
      unless (encode envelope).contains "\"start\":{\"line\":8,\"column\":26}" do
        fail s!"digits, the values on two lines: the edited source is refused elsewhere: {encode envelope}"
  | _ => fail "digits, the values on two lines: expected one report for the edited source"
  let (hint, operation) ← callReport "digits" "firth.type.primitive-input-mismatch" digits
    ["write `result n 10 prim mod` in place of `n 10 prim mod result` on line 7. With that edit, the next error in `extract-digits` is at line 8, column 26."]
  match applyCallHint digits hint operation with
  | none => fail s!"digits: the hint's edit does not apply: {hint}"
  | some once =>
      callCase "digits, then the call" "firth.type.word-input-mismatch" once
        ["write `result n 10 prim mod prim seq-int.push n 10 prim div` in place of `result n 10 prim mod prim seq-int.push n 10 prim div swap` on line 1. With that edit `extract-digits` checks."]
        [] "extract-digits" [.intSeq [], .int 123] [.intSeq [3, 2, 1]]
  -- The next error's place is where the author will see it once the edit
  -- is made: the line break before the call stays as written. ledger at
  -- 8ea4a1d (haiku-firth-2, answer 2), verbatim; the checker then reports the
  -- call on line 10, not the start of its values on line 9 (the reviewer on
  -- #187).
  let ledger := ": ledger-loop\n  (forall ρ; ρ txs:Seq Int^many i:Int^many bal:Int^many rej:Int^many -- ρ result1:Int^many result2:Int^many)\n  locals { txs i bal rej } {\n    txs prim seq-int.len i prim < [\n      bal txs i prim seq-int.at prim + dup 0 prim < [\n        drop bal rej 1 prim + txs swap i swap\n        ledger-loop\n      ] [\n        i 1 prim + txs swap rej swap\n        ledger-loop\n      ] if\n    ] [\n      bal rej\n    ] if\n  };\n\n: main\n  (forall ρ; ρ start:Int^many txs:Seq Int^many -- ρ balance:Int^many rejected:Int^many)\n  locals { start txs } {\n    txs 0 start 0 ledger-loop\n  };\n"
  let (hint, _) ← callReport "the next error after an edit before a line break" "firth.type.word-input-mismatch" ledger
    ["write `txs i bal rej 1 prim +` in place of `bal rej 1 prim + txs swap i swap` on line 6. With that edit, the next error in `ledger-loop` is at line 11, column 9."]
  -- Applied on line 6, where the text replaced is found once, with the
  -- source's line breaks kept as the author's would be.
  let written := "bal rej 1 prim + txs swap i swap"
  unless hint.contains s!"in place of `{written}` on line 6." &&
      (ledger.splitOn written).length == 2 && (((ledger.splitOn "\n")[5]?).getD "").contains written do
    fail s!"ledger: the hint's edit is not the one on line 6: {hint}"
  let edited := ledger.replace written "txs i bal rej 1 prim +"
  match reportsWithCode (elaboratePipeline pipelineContext edited agentConfig) "firth.type.branch-mismatch" with
  | [envelope] =>
      -- At the `if` that ends on line 11, since the call on line 10 takes a
      -- value from below it.
      for needle in ["\"start\":{\"line\":11,\"column\":9}",
          "It gets, bottom to top, the result of `prim +` from below the `if`, `txs`, `rej` and the result of `prim +`."] do
        unless (encode envelope).contains needle do
          fail s!"ledger: the edited source is not refused at line 11, column 9 with {needle}: {encode envelope}"
  | _ => fail "ledger: expected one report for the edited source"
  -- Where values of one type could go either way, the report says which
  -- values are certain and leaves the rest to the author, with no edit:
  -- seq-sum at 470c6d0 (haiku-firth-1, answer 1), where pushing the Int
  -- values in the order written happens to be right, and longest-run in the
  -- same answer, where it would put the new maximum in `prev`.
  let _ ← callReport "same types either way" "firth.type.word-input-mismatch"
    ": sum-loop\n  (forall ρ; ρ xs:Seq Int^many acc:Int^many i:Int^many -- ρ result:Int^many)\n  locals { xs acc i } {\n    i xs prim seq-int.len prim <\n    [\n      xs i prim seq-int.at acc prim +\n      xs\n      i 1 prim +\n      sum-loop\n    ]\n    [ acc ]\n    if\n  };"
    ["By their names and types, `xs` is for `xs`. Of the values of one type, `xs i prim seq-int.at acc prim +` and `i 1 prim +` are for `acc` and `i`, in the order you mean: only you can tell which is which."]
    ["in place of"]
  -- A sequence primitive's inputs have no names, only types, so the report
  -- tells them by what they are for rather than quoting a type as if it
  -- named one (`counts` is for `Seq Int`, before): increment-count at
  -- 4c379e0 (haiku-firth-3, answer 2), verbatim.
  let _ ← callReport "roles of a sequence primitive" "firth.type.primitive-input-mismatch"
    ": increment-count\n  (forall ρ; ρ counts:Seq Int^many idx:Int^many -- ρ result:Seq Int^many)\n  locals { counts idx }\n  { counts idx prim seq-int.at 1 prim + counts idx swap prim seq-int.set };\n"
    ["`prim seq-int.set` in `increment-count` takes the sequence (Seq Int), the index (Int) and the new value (Int), bottom to top",
     "By their names and types, `counts` is for the sequence. Of the values of one type, `counts idx prim seq-int.at 1 prim +` and `idx` are for the index and the new value, in the order you mean: only you can tell which is which."]
    ["in place of", "`Seq Int`", "`Int`"]
  -- A value the source pushed with `dup` is not a piece of source of its
  -- own, so no edit is stated; the report still names it (prefix-sums at
  -- c6a964a, haiku-firth-2, answer 3, with its first mistake fixed).
  let _ ← callReport "no edit through dup" "firth.type.primitive-input-mismatch"
    ": prefix-loop\n  (forall ρ; ρ result:Seq Int^many sum:Int^many xs:Seq Int^many idx:Int^many -- ρ sums:Seq Int^many)\n  locals { result sum xs idx } {\n    idx xs prim seq-int.len prim < [\n      sum xs idx prim seq-int.at prim + \n      dup result prim seq-int.push\n      xs idx 1 prim + prefix-loop\n    ] [ result ] if\n  };"
    ["`prim seq-int.push` in `prefix-loop` takes the sequence (Seq Int) and the value pushed (Int), bottom to top, but here it gets, bottom to top, the result of `prim +` (Int) and `result` (Seq Int).",
     "The top value, `result` (Seq Int), is not what `prim seq-int.push` takes there (Int)."]
    ["in place of"]
  -- A word the environment defines outside the file (`nth`, Seq Int Int --
  -- Int) has no input names in the account, so the report takes its input
  -- types from the checker's scheme, not only a count (Codex on #171).
  let nthScheme : Firth.Elaborator.StackEffect.Scheme :=
    { rowVariables := ["ρ"]
      input := .snoc (.snoc (.row (.rigid "ρ")) (.con "Seq" [.con "Int" [] .many] .many)) (.con "Int" [] .many)
      output := .snoc (.row (.rigid "ρ")) (.con "Int" [] .many) }
  let externalConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := { Elaborate.gammaErasure with
        word := fun name => if name == "nth" then some { input := [.many, .many], output := [.many] } else none }
      typingEnv := { Elaborate.gammaTyping with
        word := fun name => if name == "nth" then some nthScheme else none } }
  match elaboratePipeline pipelineContext ": first\n  (forall ρ; ρ xs:Seq Int^many -- ρ r:Int^many)\n  locals { xs } { 0 xs nth };" externalConfig with
  | .failure [envelope] =>
      let emitted := encode envelope
      for needle in ["`nth` in `first` takes Seq Int, Int, bottom to top, but here it gets, bottom to top, `0` (Int) and `xs` (Seq Int).",
                     "write `xs 0` in place of `0 xs` on line 3. With that edit `first` checks."] do
        unless emitted.contains needle do
          fail s!"external word: the report does not say {needle}: {emitted}"
  | _ => fail "external word: expected one diagnostic"
  -- Planted: a local whose type is not known is not passed over. `seven`
  -- is defined outside the file, so the local `m` it is bound to has no
  -- type in the account. By types alone `5` would go to `m` and the local
  -- `n` be written for `n`, but `m` may be the value meant for `g`'s `m`,
  -- so no edit is stated.
  let sevenConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := { Elaborate.gammaErasure with
        word := fun name => if name == "seven" then some { input := [], output := [.many] } else none }
      typingEnv := { Elaborate.gammaTyping with
        word := fun name => if name == "seven" then
          some { rowVariables := ["ρ"], input := .row (.rigid "ρ"), output := .snoc (.row (.rigid "ρ")) (.con "Int" [] .many) }
          else none } }
  match elaboratePipeline pipelineContext ": g (forall ρ; ρ n:Int^many m:Int^many -- ρ r:Int^many) prim - ;\n: f (forall ρ; ρ n:Int^many -- ρ r:Int^many) locals { n } { seven locals { m } { 5 g } } ;\n" sevenConfig with
  | .failure [envelope] =>
      let emitted := encode envelope
      unless emitted.contains "firth.type.stack-underflow" && emitted.contains "`g` in `f` takes 2 values" do
        fail s!"a local of unknown type: expected the stack-underflow at `g`: {emitted}"
      if emitted.contains "in place of" then
        fail s!"a local of unknown type: the report states an edit: {emitted}"
  | _ => fail "a local of unknown type: expected one diagnostic"
  -- `prim <=`, `prim >` and `prim >=` are primitives. Answers from earlier
  -- runs that wrote them, which were refused when they were not, now check
  -- as written and give the values worked out by hand; each case includes
  -- equal values, where `<` and `<=` part.
  -- keep-positive (4c379e0, haiku-firth-10, answer 2), verbatim. 0 is not
  -- positive, so it is left out.
  expectRuns "`prim >` written for greater than" ": main\n  (forall ρ; ρ xs:Seq Int^many -- ρ positives:Seq Int^many)\n  locals { xs } {\n    0 prim seq-int.empty xs keep-positive-helper\n  };\n\n: keep-positive-helper\n  (forall ρ; ρ i:Int^many result:Seq Int^many xs:Seq Int^many -- ρ result:Seq Int^many)\n  locals { i result xs } {\n    i xs prim seq-int.len prim = [ result ] [\n      xs i prim seq-int.at locals { val } {\n        val 0 prim > [ result val prim seq-int.push ] [ result ] if\n        i 1 prim + swap xs keep-positive-helper\n      }\n    ] if\n  };\n"
    "main" [.intSeq [3, -1, 0, 2]] [.intSeq [3, 2]]
  -- is-sorted (4c379e0, haiku-firth-10, answer 3, a final answer),
  -- verbatim. The answer compares from index 1, a mistake of its own;
  -- 3 then 3 is in order.
  expectRuns "`prim <=` written for at most" ": main\n  (forall ρ; ρ xs:Seq Int^many -- ρ sorted:Bool^many)\n  locals { xs } {\n    xs prim seq-int.len 0 prim = [ true ] [\n      xs prim seq-int.len 1 prim = [ true ] [\n        1 xs is-sorted-helper\n      ] if\n    ] if\n  };\n\n: is-sorted-helper\n  (forall ρ; ρ i:Int^many xs:Seq Int^many -- ρ result:Bool^many)\n  locals { i xs } {\n    i 1 prim + xs prim seq-int.len prim = [ true ] [\n      xs i prim seq-int.at xs i 1 prim + prim seq-int.at prim <= [\n        i 1 prim + xs is-sorted-helper\n      ] [\n        false\n      ] if\n    ] if\n  };\n"
    "main" [.intSeq [1, 3, 3]] [.bool true]
  expectRuns "`prim <=` written for at most, out of order" ": main\n  (forall ρ; ρ xs:Seq Int^many -- ρ sorted:Bool^many)\n  locals { xs } {\n    xs prim seq-int.len 0 prim = [ true ] [\n      xs prim seq-int.len 1 prim = [ true ] [\n        1 xs is-sorted-helper\n      ] if\n    ] if\n  };\n\n: is-sorted-helper\n  (forall ρ; ρ i:Int^many xs:Seq Int^many -- ρ result:Bool^many)\n  locals { i xs } {\n    i 1 prim + xs prim seq-int.len prim = [ true ] [\n      xs i prim seq-int.at xs i 1 prim + prim seq-int.at prim <= [\n        i 1 prim + xs is-sorted-helper\n      ] [\n        false\n      ] if\n    ] if\n  };\n"
    "main" [.intSeq [1, 4, 3]] [.bool false]
  -- Constructed: two comparisons in one word. The
  -- values from 2 to 4 in [1, 2, 3, 4, 5] are 2, 3 and 4.
  expectRuns "`prim >=` and `prim <=` in one word" ": count-in-range\n  (forall ρ; ρ xs:Seq Int^many i:Int^many lo:Int^many hi:Int^many n:Int^many -- ρ r:Int^many)\n  locals { xs i lo hi n } {\n    i xs prim seq-int.len prim = [ n ] [\n      xs i prim seq-int.at locals { x } {\n        x lo prim >=\n        x hi prim <= prim and\n        [ n 1 prim + ] [ n ] if locals { m } { xs i 1 prim + lo hi m count-in-range }\n      }\n    ] if\n  };\n"
    "count-in-range" [.intSeq [1, 2, 3, 4, 5], .int 0, .int 2, .int 4, .int 0] [.int 3]
  -- A word or primitive handed fewer values than it takes, as the body is
  -- written: reported there with the values it gets, not at a `dip` or
  -- `compose` erasure wrote. Where the values written just after it are
  -- for its last inputs by name (a local) or type (a literal), the hint
  -- moves them before it; the test applies that edit and runs the result.
  -- Applies the edit a hint states, `Write `R` in place of `W` on line L`,
  -- and any others it lists after "too: ".
  let replaceOn (source : String) (line : Nat) (written replacement : String) : Option String :=
    let lines := source.splitOn "\n"
    match lines[line - 1]? with
    | none => none
    | some text =>
        let tokens := text.splitOn " "
        let wanted := written.splitOn " "
        let at? := (List.range tokens.length).find? fun k => (tokens.drop k).take wanted.length == wanted
        match at? with
        | none => none
        | some k =>
            let edited := " ".intercalate (tokens.take k ++ [replacement] ++ tokens.drop (k + wanted.length))
            some ("\n".intercalate (lines.set (line - 1) edited))
  let applyEditHint (source hint : String) : Option String := do
    let first ← (hint.splitOn "Write `")[1]?
    let replacement := upTo first "`"
    let after ← (first.splitOn "` in place of `")[1]?
    let written := upTo after "`"
    let line ← (upTo ((after.splitOn "` on line ")[1]?.getD "") "," |>.splitOn "." |>.headD "").toNat?
    let others := ((hint.splitOn "too: ")[1]?.map (upTo · ". With")).getD ""
    let rest := if others.isEmpty then [] else others.splitOn ", "
    let mut edited ← replaceOn source line written replacement
    for other in rest do
      let piece := (other.splitOn "and ").getLast!
      let otherWritten := upTo (piece.drop 1).toString "`"
      let otherLine ← (upTo ((piece.splitOn "` on line ")[1]?.getD "") " ").toNat?
      let otherReplacement := upTo ((piece.splitOn " as `")[1]?.getD "") "`"
      edited ← replaceOn edited otherLine otherWritten otherReplacement
    pure edited
  let shortCase (label source : String) (needles absent : List String) (word : String)
      (inputs expected : List Firth.Interpreter.Literal) : IO Unit := do
    let (hint, _) ← callReport label "firth.type.stack-underflow" source needles absent
    match applyEditHint source hint with
    | some edited => expectRuns label edited word inputs expected
    | none => fail s!"{label}: the hint's edit does not apply: {hint}"
  -- seq-sum (locals-guide arm a, haiku-firth-5, answer 1), verbatim: the
  -- call is written before its values. 4 + 5 + 6.
  shortCase "a call written before its values" ": main\n  (forall ρ; ρ xs:Seq Int^many -- ρ total:Int^many)\n  locals { xs } { sum-loop xs 0 0 };\n\n: sum-loop\n  (forall ρ; ρ xs:Seq Int^many i:Int^many sum:Int^many -- ρ total:Int^many)\n  locals { xs i sum } {\n    i xs prim seq-int.len prim < [\n      xs\n      i 1 prim +\n      xs i prim seq-int.at sum prim +\n      sum-loop\n    ] [\n      sum\n    ] if\n  };\n"
    ["`sum-loop` in `main` takes 3 values (xs:Seq Int, i:Int, sum:Int), bottom to top, but nothing is on the stack before it.",
     "The values `sum-loop` takes are pushed before it, and `xs`, `0` and `0` are written after it. Write `xs 0 0 sum-loop` in place of `sum-loop xs 0 0` on line 3. With that edit `main` checks."] []
    "main" [.intSeq [4, 5, 6]] [.int 15]
  -- Constructed: in a `locals` block the checker refused the `dip`
  -- erasure wrote to reach `xs`, which the author never wrote. 1 + 2 + 5.
  -- Planted: the moved value must fill the input of its name, `g`'s last.
  shortCase "a value written after the call in a `locals` block" ": g (forall ρ; ρ a:Int^many b:Int^many xs:Int^many -- ρ r:Int^many) prim + prim + ;\n: f (forall ρ; ρ xs:Int^many -- ρ r:Int^many) locals { xs } { 1 2 g xs };\n"
    ["`g` in `f` takes 3 values (a:Int, b:Int, xs:Int), bottom to top, but only 2 values are on the stack before it, bottom to top: `1` (Int) and `2` (Int).",
     "Write `xs g` in place of `g xs` on line 2. With that edit `f` checks."] ["dip"]
    "f" [.int 5] [.int 8]
  -- A local not pushed at all: where each input missing is named like a
  -- local of its type and the values present fill the others in one way
  -- alone, the edit writes those locals in their places. The test applies
  -- the edit and runs the result.
  let unpushedCase (label source : String) (needles absent : List String) (word : String)
      (inputs expected : List Firth.Interpreter.Literal) : IO Unit := do
    let (hint, _) ← callReport label "firth.type.stack-underflow" source needles absent
    match applyEditHint source (hint.replace ": write `" ": Write `") with
    | some edited => expectRuns label edited word inputs expected
    | none => fail s!"{label}: the hint's edit does not apply: {hint}"
  -- seq-max (locals-guide arm b, haiku-firth-6, answer 2), verbatim: `xs`,
  -- `loop-max`'s last input, is not pushed. The largest of [3, 9, 2] is 9.
  unpushedCase "a local not pushed" ": main\n  (forall ρ; ρ xs:Seq Int^many -- ρ largest:Int^many)\n  locals { xs } { xs 0 prim seq-int.at locals { first } { first 1 xs prim seq-int.len loop-max } };\n\n: loop-max\n  (forall ρ; ρ max:Int^many i:Int^many len:Int^many xs:Seq Int^many -- ρ result:Int^many)\n  locals { max i len xs } { i len prim < [ xs i prim seq-int.at locals { val } { val max prim < [ max ] [ val ] if locals { new-max } { new-max i 1 prim + len xs loop-max } } ] [ max ] if };\n"
    ["`loop-max` in `main` takes 4 values (max:Int, i:Int, len:Int, xs:Seq Int), bottom to top, but only 3 values are on the stack before it, bottom to top: `first` (Int), `1` (Int) and the result of `prim seq-int.len` (Int).",
     "Push the missing value (xs:Seq Int) by writing the local of that name, `xs`: write `first 1 xs prim seq-int.len xs loop-max` in place of `first 1 xs prim seq-int.len loop-max` on line 3. With that edit `main` checks."]
    ["The local here"]
    "main" [.intSeq [3, 9, 2]] [.int 9]
  -- count-below (locals-guide arm b, haiku-firth-17, answer 2), verbatim:
  -- `k` goes last, after `0 xs 0` fill the first three inputs. The helper
  -- has a mistake of its own, which the next error is.
  let _ ← callReport "a local not pushed, last" "firth.type.stack-underflow" ": main\n  (forall ρ; ρ xs:Seq Int^many k:Int^many -- ρ count:Int^many)\n  locals { xs k } { 0 xs 0 count-below-helper };\n\n: count-below-helper\n  (forall ρ; ρ count:Int^many xs:Seq Int^many i:Int^many k:Int^many -- ρ result:Int^many)\n  locals { count xs i k } {\n    i xs prim seq-int.len prim <\n    [ xs i prim seq-int.at k prim < [ count 1 prim + ] [ count ] if i 1 prim + xs k count-below-helper ]\n    [ count ]\n    if\n  };\n"
    ["`count-below-helper` in `main` takes 4 values (count:Int, xs:Seq Int, i:Int, k:Int), bottom to top, but only 3 values are on the stack before it, bottom to top: `0` (Int), `xs` (Seq Int) and `0` (Int).",
     "Push the missing value (k:Int) by writing the local of that name, `k`: write `0 xs 0 k count-below-helper` in place of `0 xs 0 count-below-helper` on line 3."]
    ["dip"]
  -- Constructed, after dot (locals-guide arm b, haiku-firth-22, answer 1):
  -- the two sequences go first. [1, 2] and [3, 4] give 3 + 8.
  unpushedCase "two locals not pushed, first" ": dot-helper\n  (forall ρ; ρ xs:Seq Int^many ys:Seq Int^many i:Int^many sum:Int^many -- ρ result:Int^many)\n  locals { xs ys i sum } {\n    i xs prim seq-int.len prim <\n    [ xs ys i 1 prim + xs i prim seq-int.at ys i prim seq-int.at prim * sum prim + dot-helper ]\n    [ sum ]\n    if\n  };\n\n: main\n  (forall ρ; ρ xs:Seq Int^many ys:Seq Int^many -- ρ result:Int^many)\n  locals { xs ys } { 0 0 dot-helper };\n"
    ["Push the 2 missing values (xs:Seq Int, ys:Seq Int) by writing the locals of those names, `xs` and `ys`: write `xs ys 0 0 dot-helper` in place of `0 0 dot-helper` on line 12. With that edit `main` checks."] []
    "main" [.intSeq [1, 2], .intSeq [3, 4]] [.int 11]
  -- A value that stands for a local goes to the input of that name, not
  -- to another: `b` fills `b`, and `a` is written before it. 7 - 2.
  unpushedCase "a value present named like an input" ": g (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many) prim - ;\n: f (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many) locals { a b } { b g } ;\n"
    ["write `a b g` in place of `b g` on line 2. With that edit `f` checks."] []
    "f" [.int 7, .int 2] [.int 5]
  -- Planted: one Int present and three Int inputs, each a local: it could
  -- fill any of them, so no edit.
  let _ ← callReport "a place the types leave open" "firth.type.stack-underflow"
    ": g (forall ρ; ρ a:Int^many b:Int^many c:Int^many -- ρ r:Int^many) prim + prim + ;\n: f (forall ρ; ρ a:Int^many b:Int^many c:Int^many -- ρ r:Int^many) locals { a b c } { 1 g } ;\n"
    ["`g` in `f` takes 3 values"] ["in place of"]
  -- Types decide the place too. Both of `g`'s inputs are locals, but `m`
  -- is a Bool, so the Int `5` fills `m` and `n` is written. 7 - 5.
  unpushedCase "a local's type decides" ": g (forall ρ; ρ n:Int^many m:Int^many -- ρ r:Int^many) prim - ;\n: f (forall ρ; ρ n:Int^many m:Bool^many -- ρ r:Int^many) locals { n m } { 5 g } ;\n"
    ["write `n 5 g` in place of `5 g` on line 2. With that edit `f` checks."] []
    "f" [.int 7, .bool true] [.int 2]
  -- Likewise a value's: `true` can only be `flag`, so `n` is written.
  unpushedCase "a value's type decides" ": g (forall ρ; ρ n:Int^many flag:Bool^many -- ρ r:Int^many) drop ;\n: f (forall ρ; ρ n:Int^many flag:Bool^many -- ρ r:Int^many) locals { n flag } { true g } ;\n"
    ["write `n true g` in place of `true g` on line 2. With that edit `f` checks."] []
    "f" [.int 4, .bool false] [.int 4]
  -- Planted: 30 Int inputs, each a local, and 15 Int values present. The
  -- values could fill any 15 of the inputs, C(30, 15) ways; listing each
  -- (as the first version did) does not finish. Counting up to two ways
  -- does, and says the place is open: no edit.
  let many := (List.range 30).map (s!"v{·}")
  let manyEffect := " ".intercalate (many.map (s!"{·}:Int^many"))
  let manyValues := " ".intercalate ((List.range 15).map toString)
  let _ ← callReport "a place open in very many ways" "firth.type.stack-underflow"
    s!": g (forall ρ; ρ {manyEffect} -- ρ r:Int^many) {" ".intercalate (List.replicate 29 "prim +")} ;\n: f (forall ρ; ρ {manyEffect} -- ρ r:Int^many) locals \{ {" ".intercalate many} } \{ {manyValues} g } ;\n"
    ["`g` in `f` takes 30 values"] ["in place of"]
  -- A local written just after the call, named like the input missing,
  -- is moved into place: written again, it would be left over. 4.
  unpushedCase "a local written after the call" ": g (forall ρ; ρ n:Int^many b:Bool^many -- ρ r:Int^many) drop ;\n: f (forall ρ; ρ n:Int^many b:Bool^many -- ρ r:Int^many) locals { n b } { true g n } ;\n"
    ["by moving the local of that name, `n`, written after `g`, into its place before it: write `n true g` in place of `true g n` on line 2. With that edit `f` checks."] []
    "f" [.int 4, .bool false] [.int 4]
  -- Planted: here the `n` after `g` is for `prim +`. Moved, `prim +` would
  -- be short of a value; written again, the word checks: 3 + 3.
  unpushedCase "a local after the call meant for what follows" ": g (forall ρ; ρ n:Int^many b:Bool^many -- ρ r:Int^many) drop ;\n: f (forall ρ; ρ n:Int^many b:Bool^many -- ρ r:Int^many) locals { n b } { true g n prim + } ;\n"
    ["by writing the local of that name, `n`: write `n true g` in place of `true g` on line 2. With that edit `f` checks."] ["by moving"]
    "f" [.int 3, .bool true] [.int 6]
  -- Planted: here the `n` after `g` may be for the last `prim +`, and the
  -- `prim +` of a Bool between is the author's own mistake. Moved or written
  -- again, checking stops at that mistake, so nothing tells the two edits
  -- apart and neither is stated (Codex on #208).
  let _ ← callReport "a local after the call, the two edits stopped alike" "firth.type.stack-underflow"
    ": g (forall ρ; ρ n:Int^many b:Bool^many -- ρ r:Int^many) drop ;\n: f (forall ρ; ρ n:Int^many b:Bool^many -- ρ r:Int^many) locals { n b } { true g n b 1 prim + drop prim + } ;\n"
    ["`g` in `f` takes 2 values"]
    ["by moving", "in place of"]
  -- Moved, checking stops further on than with `n` written again: there
  -- the `n` left over is the condition of the `if`, which takes a Bool.
  let _ ← callReport "a local after the call, moved further" "firth.type.stack-underflow"
    ": g (forall ρ; ρ n:Int^many b:Bool^many -- ρ r:Bool^many) drop drop true ;\n: f (forall ρ; ρ n:Int^many b:Bool^many -- ρ r:Int^many) locals { n b } { true g n [ 1 ] [ 2 ] if true prim + } ;\n"
    ["by moving the local of that name, `n`, written after `g`, into its place before it: write `n true g` in place of `true g n` on line 2. With that edit, the next error in `f` is at line 2"]
    []
  -- Planted: written again, checking stops further on than with `n` moved,
  -- where the first `prim +` is short of a value.
  let _ ← callReport "a local after the call, written again further" "firth.type.stack-underflow"
    ": g (forall ρ; ρ n:Int^many b:Bool^many -- ρ r:Int^many) drop ;\n: f (forall ρ; ρ n:Int^many b:Bool^many -- ρ r:Int^many) locals { n b } { true g n prim + b 1 prim + drop } ;\n"
    ["by writing the local of that name, `n`: write `n true g` in place of `true g` on line 2. With that edit, the next error in `f` is at line 2"]
    ["by moving"]
  -- Each local after the call is moved or written again on its own. Here
  -- `a` is for the `prim not` after the call and `b` for `g`: moving both
  -- gets further than writing both, to the second `prim not`, but the edit
  -- that moves `b` alone checks (Codex on #208). not true is false.
  unpushedCase "locals after the call, one moved and one written" ": g (forall ρ; ρ a:Bool^many p:Int^many b:Int^many -- ρ r:Bool^many) drop drop ;\n: f (forall ρ; ρ a:Bool^many b:Int^many -- ρ r:Bool^many) locals { a b } { 5 g a b prim not drop prim not } ;\n"
    ["by writing the local `a` and moving the local `b`, written after `g`, into its place before it: write `a 5 b g a` in place of `5 g a b` on line 2. With that edit `f` checks."]
    ["by moving the locals"]
    "f" [.bool true, .int 3] [.bool false]
  -- Planted: past four locals after the call, the choices are not all
  -- checked, so no edit is stated, though moving all five would check.
  -- They go below the value present, so they are not the values the call
  -- is short of at its top, which `shortEdit` moves.
  let _ ← callReport "five locals after the call" "firth.type.stack-underflow"
    ": g (forall ρ; ρ a:Int^many b:Int^many c:Int^many d:Int^many e:Int^many p:Bool^many -- ρ r:Int^many) drop prim + prim + prim + prim + ;\n: f (forall ρ; ρ a:Int^many b:Int^many c:Int^many d:Int^many e:Int^many -- ρ r:Int^many) locals { a b c d e } { true g a b c d e } ;\n"
    ["`g` in `f` takes 6 values"]
    ["in place of"]
  -- Planted: a comment between the call and the local is not moved over,
  -- so it is not lost; the local is written again (cubic on #208).
  let _ ← callReport "a local after the call, past a comment" "firth.type.stack-underflow"
    ": g (forall ρ; ρ n:Int^many b:Bool^many -- ρ r:Int^many) drop ;\n: f (forall ρ; ρ n:Int^many b:Bool^many -- ρ r:Int^many) locals { n b } { true g (* kept *) n } ;\n"
    ["`g` in `f` takes 2 values"]
    ["by moving", "in place of `true g (* kept *) n`"]
  -- Planted: only a local of the missing input's name is moved. `k` after
  -- `g` is another local; moving it in place of `n` would get as far, to
  -- the `prim +` of a Bool, but drop `k`.
  let _ ← callReport "another local after the call" "firth.type.stack-underflow"
    ": g (forall ρ; ρ n:Int^many b:Bool^many -- ρ r:Int^many) drop ;\n: f (forall ρ; ρ n:Int^many b:Bool^many k:Int^many -- ρ r:Int^many) locals { n b k } { true g k drop true prim + } ;\n"
    ["by writing the local of that name, `n`: write `n true g` in place of `true g` on line 2."]
    ["by moving", "in place of `true g k`"]
  -- Planted: a local of another type is not written for an input. `xs`
  -- here is an Int and `g` takes a Seq Int: no edit.
  let _ ← callReport "a local of another type" "firth.type.stack-underflow"
    ": g (forall ρ; ρ xs:Seq Int^many n:Int^many -- ρ r:Int^many) drop prim seq-int.len ;\n: f (forall ρ; ρ xs:Int^many n:Int^many -- ρ r:Int^many) locals { xs n } { n g } ;\n"
    ["`g` in `f` takes 2 values"] ["in place of"]
  -- Planted: seq-max (8ea4a1d, haiku-firth-14, answer 2),
  -- verbatim. The `1` after `prim seq-int.at` would check as its index,
  -- but a primitive's inputs have no names to say it is the one missing
  -- (the author's first value is read at 0). No edit.
  let _ ← callReport "a primitive's missing value" "firth.type.stack-underflow" ": main\n  (forall ρ; ρ xs:Seq Int^many -- ρ largest:Int^many)\n  locals { xs } {\n    xs prim seq-int.at 1 0 xs prim seq-int.len max-helper\n  };\n\n: max-helper\n  (forall ρ; ρ xs:Seq Int^many i:Int^many max:Int^many -- ρ result:Int^many)\n  locals { xs i max } {\n    [ i xs prim seq-int.len prim = ] [ max ] [\n      xs i prim seq-int.at max [ prim < ] [ max ] [ xs i prim seq-int.at ] if\n      i 1 prim + xs max-helper\n    ] if\n  };\n"
    ["`prim seq-int.at` in `main` takes 2 values (the sequence (Seq Int) and the index (Int)), bottom to top, but only 1 value is on the stack before it: `xs` (Seq Int)."]
    ["in place of"]
  -- Constructed: the values written after the call include one of another
  -- type than the input it would fill: no edit. Here `true` would be
  -- refused at `g` once moved, but a later `locals` block needs more values
  -- than there are, so erasure stops the recheck before typing; only the
  -- literal's own type check refuses the edit.
  let _ ← callReport "a literal of another type, with a later erasure error" "firth.type.stack-underflow" ": g (forall ρ; ρ a:Int^many b:Int^many n:Int^many -- ρ r:Int^many) prim + prim + ;\n: f (forall ρ; ρ n:Int^many -- ρ r:Int^many) locals { n } { g 1 2 true locals { a b c } { a } } ;\n"
    ["`g` in `f` takes 3 values"]
    ["in place of"]
  -- The same value, moved, is refused at `g` itself.
  let _ ← callReport "a literal of another type" "firth.type.stack-underflow" ": g (forall ρ; ρ a:Int^many b:Int^many n:Int^many -- ρ r:Int^many) prim + prim + ;\n: f (forall ρ; ρ n:Int^many -- ρ r:Int^many) locals { n } { 1 2 g true } ;\n"
    ["`g` in `f` takes 3 values"]
    ["in place of"]
  -- The same with an Int, which the edit moves. 1 + 2 + 3.
  shortCase "a literal of the input's type" ": g (forall ρ; ρ a:Int^many b:Int^many n:Int^many -- ρ r:Int^many) prim + prim + ;\n: f (forall ρ; ρ n:Int^many -- ρ r:Int^many) locals { n } { 1 2 g 3 } ;\n"
    ["Write `3 g` in place of `g 3` on line 2. With that edit `f` checks."] []
    "f" [.int 9] [.int 6]
  -- Planted: sort (8ea4a1d, haiku-firth-14, answer 3), verbatim. `value`,
  -- written after `insert-sorted`, is not its last input, `pos`, so the
  -- values after the call are not moved before it as they stand. `value`
  -- is moved into its own input's place instead, between the new `result`
  -- and the new `pos`. Written there again, the `value` after the call
  -- would be left over, and the `if` refused for it; moved, the `if` is
  -- refused only for its condition, written as a quotation.
  let insertSorted := ": main\n  (forall ρ; ρ xs:Seq Int^many -- ρ sorted:Seq Int^many)\n  locals { xs } { prim seq-int.empty 0 xs sort-insert-all };\n\n: sort-insert-all\n  (forall ρ; ρ result:Seq Int^many i:Int^many xs:Seq Int^many -- ρ result:Seq Int^many)\n  locals { result i xs } {\n    [ i xs prim seq-int.len prim = ] [ result ] [\n      xs i prim seq-int.at result 0 insert-sorted\n      result i 1 prim + xs sort-insert-all\n    ] if\n  };\n\n: insert-sorted\n  (forall ρ; ρ result:Seq Int^many value:Int^many pos:Int^many -- ρ result:Seq Int^many)\n  locals { result value pos } {\n    [ pos result prim seq-int.len prim = ] [ result value prim seq-int.push ] [\n      value result pos prim seq-int.at prim <\n      [ result pos value prim seq-int.set ] [ result ] if\n      pos 1 prim + insert-sorted value\n    ] if\n  };\n"
  let _ ← callReport "a value for another input" "firth.type.stack-underflow" insertSorted
    ["`insert-sorted` in `insert-sorted` takes 3 values (result:Seq Int, value:Int, pos:Int), bottom to top, but only 2 values are on the stack before it",
     "Push the missing value (value:Int) by moving the local of that name, `value`, written after `insert-sorted`, into its place before it: write `value result pos prim seq-int.at prim < [ result pos value prim seq-int.set ] [ result ] if value pos 1 prim + insert-sorted` in place of `value result pos prim seq-int.at prim < [ result pos value prim seq-int.set ] [ result ] if pos 1 prim + insert-sorted value` on line 18. With that edit, the next error in `insert-sorted` is at line 19, column 7."]
    ["`value insert-sorted` in place of", "`value` is written after it"]
  -- A word over an unknown type elsewhere does not change the report: it is
  -- left out of the recheck that finds the next error, as it is out of the
  -- word's own typing. Counted in, its refusal read as the edited word
  -- passing.
  let _ ← callReport "a value for another input, beside an unknown type" "firth.type.stack-underflow"
    (insertSorted ++ "\n: odd ( x:Foo -- x:Foo ) ;\n")
    ["With that edit, the next error in `insert-sorted` is at line 19, column 7."]
  -- With the move made, the word's next error is the condition written as
  -- a quotation, not a value left over.
  let insertMoved := (s!"{insertSorted}").replace "pos 1 prim + insert-sorted value" "value pos 1 prim + insert-sorted"
  let _ ← callReport "insert-sorted with the move made" "firth.type.expected-bool" insertMoved
    ["`if` in `insert-sorted` needs a Bool condition"]
  -- One value too many (sonnet-firth-6's sokoban in the scored run of
  -- 2026-10-11, reduced): `m` is written twice before `undo4`. Removing
  -- either of the two leaves one text, and nothing else removed lets
  -- `undo3` check, so the report names that one removal and says it is one
  -- value too many. [5, 6, 7] with `e` = 1: `dlt` reads m[0] = 5, written
  -- at 1.
  let extra := ": dlt (forall ρ; ρ m:Seq Int^many x:Int^many -- ρ r:Int^many) prim seq-int.at ;\n: undo4 (forall ρ; ρ m:Seq Int^many e:Int^many d:Int^many -- ρ r:Seq Int^many) prim seq-int.set ;\n: undo3 (forall ρ; ρ m:Seq Int^many e:Int^many -- ρ r:Seq Int^many)\n  locals { m e } { m e m m e 16 prim div dlt undo4 } ;"
  callCase "one value too many" "firth.type.word-input-mismatch" extra
      ["`undo4` in `undo3` takes m:Seq Int, e:Int, d:Int, bottom to top, but here it gets, bottom to top, `e` (Int), `m` (Seq Int) and the result of `dlt` (Int). One value too many is pushed before it.",
       "Remove the `m` written at line 4, column 26: write `e 16 prim div dlt` in place of `m e 16 prim div dlt` on line 4. With that edit `undo3` checks."]
      [] "undo3" [.intSeq [5, 6, 7], .int 1] [.intSeq [5, 5, 7]]
  -- Planted: the report main gave (at 35c73c1) names no removal, so it
  -- fails the case.
  let oldExtra := "The second value from the top, `m` (Seq Int), is not what `undo4` takes there (Int). Check that it gets the values it should, in its order (`swap` exchanges the top two values), or the operation."
  if (oldExtra.splitOn "Remove the `m` written at line 4, column 26").length > 1 then
    fail "one value too many: the old report passes the check"
  -- Three removals let `ac` check (sonnet-firth-9's checkers, reduced: the
  -- author meant `40 cnt 1 prim - prim +`, an operation missing): `40`,
  -- `cnt` or `1`. None is named, and the report does not say the count is
  -- off.
  let _ ← callReport "several values whose removal checks" "firth.type.word-input-mismatch"
    ": gt (forall ρ; ρ m:Seq Int^many i:Int^many -- ρ v:Int^many) prim seq-int.at ;\n: ac (forall ρ; ρ m:Seq Int^many cnt:Int^many -- ρ r:Int^many)\n  locals { m cnt } { m 40 cnt 1 prim - gt } ;"
    ["is not what `gt` takes there (Seq Int)"] ["Remove the", "One value too many", "in place of"]
  -- The extra value just before the operation: removing the last `i`
  -- leaves a space more than removing the first, but the same items, so
  -- it is one removal. Nothing is written in its place.
  let _ ← callReport "the extra value just before the operation" "firth.type.word-input-mismatch"
    ": gt (forall ρ; ρ m:Seq Int^many i:Int^many -- ρ v:Int^many) prim seq-int.at ;\n: f (forall ρ; ρ m:Seq Int^many i:Int^many -- ρ r:Int^many)\n  locals { m i } { m i i gt } ;"
    ["One value too many is pushed before it.", "Remove the `i` written at line 3, column 24. With that edit `f` checks."] ["in place of"]
  -- One removal gets past the first `gt`, the extra `i`, but `f` still
  -- does not check: the second `gt` gets two Ints. A removal is named only
  -- when the word then checks, so none is here.
  let _ ← callReport "a removal that leaves a later error" "firth.type.word-input-mismatch"
    ": gt (forall ρ; ρ m:Seq Int^many i:Int^many -- ρ v:Int^many) prim seq-int.at ;\n: f (forall ρ; ρ m:Seq Int^many i:Int^many -- ρ r:Int^many)\n  locals { m i } { m i i gt 1 gt } ;"
    ["is not what `gt` takes there"] ["Remove the", "One value too many"]

/-- Where removing one value before an operation would not be shown to be
the fix, no removal is named (`extraValueEdit`). -/
private def runExtraValueTests : IO Unit := do
  let pipelineContext := contextWithSource "pipeline-call" "main.fth"
  let agentConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }
  let extraReport (label code source : String) (needles absent : List String) : IO Unit := do
    match reportsWithCode (elaboratePipeline pipelineContext source agentConfig) code with
    | [envelope] =>
        let emitted := encode envelope
        expectValidCode label code emitted
        for needle in needles do
          unless emitted.contains needle do
            fail s!"{label}: the report does not say {needle}: {emitted}"
        for needle in absent do
          if emitted.contains needle then
            fail s!"{label}: the report says {needle}: {emitted}"
    | envelopes => fail s!"{label}: expected one {code} diagnostic, got {envelopes.length}"
  -- Every removal before the operation is counted, of any kind and at any
  -- depth: in each of these, removing an `e` lets `u` check, and so does
  -- removing something else, so no removal is named.
  let undo4 := ": undo4 (forall ρ; ρ m:Seq Int^many e:Int^many d:Int^many -- ρ r:Seq Int^many) prim seq-int.set ;\n: zero (forall ρ; ρ -- ρ v:Int^many) 0 ;\n: mk (forall ρ; ρ -- ρ s:Seq Int^many) prim seq-int.empty ;\n: u (forall ρ; ρ m:Seq Int^many e:Int^many -- ρ r:Seq Int^many)\n  locals { m e } "
  for (name, body) in [("an atom", "{ m e dup e undo4 } ;"), ("a word", "{ m zero e e undo4 } ;"),
      ("an atom just before the operation", "{ m e e dup undo4 } ;"),
      ("a value with a bracket between", "{ m e [ e ] drop e e undo4 } ;")] do
    extraReport s!"another removal checks: {name}" "firth.type.word-input-mismatch" (undo4 ++ body)
      ["`undo4` in `u` takes m:Seq Int, e:Int, d:Int"] ["Remove the", "One value too many"]
  -- The only removal that checks is of `mk`, a word and not a value written
  -- as a local or a literal, so none is named.
  extraReport "the removal of a word" "firth.type.word-input-mismatch" (undo4 ++ "{ m e e mk undo4 } ;")
    ["`undo4` in `u` takes m:Seq Int, e:Int, d:Int"] ["Remove the", "One value too many"]
  -- The only removal that checks is of an `i` before `[ ]` (either `i`,
  -- leaving one program), not in the same run of items as `gt`, so none is
  -- named; nor where the bracket is written against the items beside it.
  for body in ["{ m i i [ ] call gt } ;", "{ m i i [] call gt } ;",
      -- A `locals` block between: removing `i` lets `f` check, and nothing
      -- else does, but the block is not in the same run.
      "{ m i m locals { s } { s prim seq-int.len } gt } ;"] do
    extraReport s!"a bracket between: {body}" "firth.type.word-input-mismatch"
      (": gt (forall ρ; ρ m:Seq Int^many i:Int^many -- ρ v:Int^many) prim seq-int.at ;\n: f (forall ρ; ρ m:Seq Int^many i:Int^many -- ρ r:Int^many)\n  locals { m i } " ++ body)
      ["`gt` in `f` takes m:Seq Int, i:Int"] ["Remove the", "One value too many"]
  -- The order is open: `count-loop` takes `xs k i cnt`, and `main` pushes
  -- `xs k xs k 0`. Removing the second `xs` lets `main` check, but gives `k`
  -- for the start index `i` (the author meant `xs k 0 0`), so it is not
  -- named (haiku-firth-7, check-tool run of 2026-09-30, with `count-loop`'s
  -- body cut to `cnt`).
  extraReport "the order is open" "firth.type.word-input-mismatch"
    ": count-loop (forall ρ; ρ xs:Seq Int^many k:Int^many i:Int^many cnt:Int^many -- ρ count:Int^many)\n  locals { xs k i cnt } { cnt } ;\n: main (forall ρ; ρ xs:Seq Int^many k:Int^many -- ρ count:Int^many)\n  locals { xs k } { xs k xs k 0 count-loop } ;"
    ["`count-loop` in `main`"] ["Remove the", "One value too many"]
  -- A sequence literal between the value and the operation is no bracket:
  -- removing the second `m` is the one removal that checks, and it is named.
  extraReport "a sequence literal between" "firth.type.word-input-mismatch" (undo4 ++ "{ m e m e { 1 } drop undo4 } ;")
    ["One value too many is pushed before it.", "Remove the `m` written at line 5, column 24: write `e { 1 } drop` in place of `m e { 1 } drop` on line 5. With that edit `u` checks."] []
  -- Both texts of the rewrite are as written, so wider space inside a
  -- literal or between the items leaves the value alone.
  extraReport "wider space inside a literal between" "firth.type.word-input-mismatch" (undo4 ++ "{ m e m e { 1  2 } drop undo4 } ;")
    ["Remove the `m` written at line 5, column 24. With that edit `u` checks."] ["in place of"]
  extraReport "wider space between the items" "firth.type.word-input-mismatch" (undo4 ++ "{ m e m  e undo4 } ;")
    ["Remove the `m` written at line 5, column 24. With that edit `u` checks."] ["in place of"]
  -- A comment between two `i`s: removing either leaves the same program,
  -- so it is one removal, and it is named.
  extraReport "a comment between the same values" "firth.type.word-input-mismatch"
    ": gt (forall ρ; ρ m:Seq Int^many i:Int^many -- ρ v:Int^many) prim seq-int.at ;\n: f (forall ρ; ρ m:Seq Int^many i:Int^many -- ρ r:Int^many)\n  locals { m i } { m i (* note *) i gt } ;"
    ["One value too many is pushed before it.", "Remove the `i` written at line 3, column 35"] []
  -- A comment just before the operation is not part of the text written
  -- in place; a comment among the items to rewrite leaves the value alone.
  extraReport "a comment before the operation" "firth.type.word-input-mismatch" (undo4 ++ "{ m e m e (* the index *) undo4 } ;")
    ["Remove the `m` written at line 5, column 24: write `e` in place of `m e` on line 5, column 24. With that edit `u` checks."] []
  extraReport "a comment among the items" "firth.type.word-input-mismatch" (undo4 ++ "{ m e m (* the index *) e undo4 } ;")
    ["Remove the `m` written at line 5, column 24. With that edit `u` checks."] ["in place of"]
  -- Past `extraValueBudget` items before the operation, no removal is
  -- searched for or named; just under it, the same removal is named.
  let filler (pairs : Nat) := " ".intercalate (List.replicate pairs "[ ] call")
  let budgetWord (pairs : Nat) :=
    s!": gt (forall ρ; ρ m:Seq Int^many i:Int^many -- ρ v:Int^many) prim seq-int.at ;\n: f (forall ρ; ρ m:Seq Int^many i:Int^many -- ρ r:Int^many)\n  locals \{ m i } \{ m {filler pairs} i i gt } ;"
  extraReport "past the search budget" "firth.type.word-input-mismatch"
    (budgetWord (Firth.Elaborator.extraValueBudget / 2)) ["`gt` in `f` takes m:Seq Int, i:Int"] ["Remove the", "One value too many"]
  extraReport "within the search budget" "firth.type.word-input-mismatch"
    (budgetWord (Firth.Elaborator.extraValueBudget / 2 - 2)) ["One value too many is pushed before it.", "Remove the `i`"] []
  -- A long file: the same word, after a long comment, costs more than
  -- `extraValueCost` to search, so no removal is named.
  let comment := "(* " ++ String.mk (List.replicate 12000 'x') ++ " *)\n"
  extraReport "past the search cost" "firth.type.word-input-mismatch"
    (comment ++ budgetWord 100) ["`gt` in `f` takes m:Seq Int, i:Int"] ["Remove the", "One value too many"]
  extraReport "within the search cost" "firth.type.word-input-mismatch"
    (budgetWord 100) ["One value too many is pushed before it.", "Remove the `i`"] []
  -- A value is named as written: a sequence literal over two lines is not
  -- named, and one with more space inside keeps it.
  let seqWord (literal : String) :=
    s!": gt (forall ρ; ρ m:Seq Int^many i:Int^many -- ρ v:Int^many) prim seq-int.at ;\n: f (forall ρ; ρ m:Seq Int^many i:Int^many -- ρ r:Int^many)\n  locals \{ m i } \{ m i {literal} gt } ;"
  extraReport "a value over two lines" "firth.type.word-input-mismatch" (seqWord "{ 1\n 2 }")
    ["`gt` in `f` takes m:Seq Int, i:Int"] ["Remove the", "One value too many"]
  extraReport "a value with more space inside" "firth.type.word-input-mismatch" (seqWord "{ 1  2 }")
    ["Remove the `{ 1  2 }` written at line 3, column 24. With that edit `f` checks."] []
  -- The text from the value to the operation crosses a line, so it is not
  -- written out in place: the hint names the value alone.
  extraReport "a removal across lines" "firth.type.word-input-mismatch" (undo4 ++ "{ m e m\n  e undo4 } ;")
    ["One value too many is pushed before it.", "Remove the `m` written at line 5, column 24. With that edit `u` checks."] ["in place of"]

private def stackTypes : Firth.Elaborator.StackEffect.AStack → List Firth.Elaborator.StackEffect.AType
  | .snoc rest type => stackTypes rest ++ [type]
  | _ => []

/-- Every primitive whose inputs repeat a type beside another type, where a
report can only tell the author which value goes where by what each input
is for, has one role per input in `primitiveRoles`; and no listed primitive
has a role count that differs from its inputs. A primitive added to the
language without its roles fails here. -/
private def runPrimitiveRolesTests : IO Unit := do
  for surface in languagePrimitives do
    let some scheme := Elaborate.gammaTyping.primitive surface
      | fail s!"primitive roles: `{surface}` has no scheme"
    let inputs := stackTypes scheme.input
    let repeats := inputs.any fun type => (inputs.filter (· == type)).length > 1
    let mixed := match inputs with
      | first :: rest => rest.any (· != first)
      | [] => false
    match primitiveRoles surface with
    | some roles =>
        unless roles.length == inputs.length do
          fail s!"primitive roles: `{surface}` takes {inputs.length} values but has {roles.length} roles"
    | none =>
        if repeats && mixed then
          fail s!"primitive roles: `{surface}` repeats an input type beside another but has no roles"

mutual
  /-- The constructors of a type, `Seq` and `Int` for `Seq Int`: found here,
  not by the elaborator, so that the comparison with `sourceTypes` does not
  rest on the code it checks. -/
  private partial def typeBaseNames : Firth.Elaborator.StackEffect.AType → List String
    | .con name args _ => name :: args.flatMap typeBaseNames
    | .quotation input output _ => stackBaseNamesDeep input ++ stackBaseNamesDeep output
    | .mvar _ _ | .var _ => []
  private partial def stackBaseNamesDeep : Firth.Elaborator.StackEffect.AStack → List String
    | .snoc rest type => stackBaseNamesDeep rest ++ typeBaseNames type
    | _ => []
end

/-- The base types a program can make a value of: those in the scheme of
every primitive it can write and of every literal kind it can write. -/
private def writableTypes : List String :=
  let fromPrimitives := languagePrimitives.flatMap fun surface =>
    match Elaborate.gammaTyping.primitive surface with
    | some scheme => stackBaseNamesDeep scheme.input ++ stackBaseNamesDeep scheme.output
    | none => []
  let fromLiterals := [Firth.Interpreter.Literal.int 0, .bool true, .unit, .intSeq [], .boolSeq []].flatMap
    fun literal => (Elaborate.gammaTyping.literal literal).toList.flatMap typeBaseNames
  (fromPrimitives ++ fromLiterals).eraseDups

/-- What `types` leaves out of `writableTypes`, then what it has that no
program can make. -/
private def typeListGaps (types : List String) : List String × List String :=
  (writableTypes.filter (!types.contains ·), types.filter (!writableTypes.contains ·))

/-- Types made of `sourceTypes`. -/
private def acceptedTypes : List String :=
  ["Int", "Bool", "Unit", "Text", "Seq Int", "Seq Bool", "Seq Unit", "Seq Text", "Seq (Seq Int)", "Seq (Seq (Seq Bool))",
    "Seq (Seq Unit)", "World"]

/-- A stack effect may declare exactly the types a program can make a value
of (`dec.source-type-names`), and the three reports S7 authors got wrong
(the harder tier's scored run, 11 October 2026) now say what the text is and
where. -/
private def runSourceTypeTests : IO Unit := do
  let gaps := typeListGaps sourceTypes
  unless gaps.1.isEmpty && gaps.2.isEmpty do
    fail s!"source types: the checker's list leaves out {gaps.1} and has {gaps.2}, which no program can make"
  -- The default pipeline's list, written out in the elaborator, is the
  -- same; a planted list one short of `World` is not.
  let sameTypes (types : List String) : Bool :=
    types.all sourceTypes.contains && sourceTypes.all types.contains
  unless sameTypes Firth.Elaborator.StackEffect.sourceTypeNames do
    fail s!"source types: the default pipeline's {Firth.Elaborator.StackEffect.sourceTypeNames} differs from {sourceTypes}"
  if sameTypes (Firth.Elaborator.StackEffect.sourceTypeNames.erase "World") then
    fail "source types: a default list without `World` was not caught"
  -- Planted lists: one short of `World`, one short of `Unit`, which is on the
  -- list since `unit` can be written (`dec.unit-in-source`), and one with
  -- `Bytes`, which the language had and no program can make now.
  unless (typeListGaps (sourceTypes.erase "World")).1 == ["World"] do
    fail "source types: a list without `World` was not caught"
  unless (typeListGaps (sourceTypes.erase "Unit")).1 == ["Unit"] do
    fail "source types: a list without `Unit` was not caught"
  unless (typeListGaps (sourceTypes ++ ["Bytes"])).2 == ["Bytes"] do
    fail "source types: a list with `Bytes` was not caught"
  let pipelineContext := contextWithSource "pipeline-types" "main.fth"
  let agentConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }
  let report (source : String) : String × String × String × Nat × Nat :=
    match elaboratePipeline pipelineContext source agentConfig with
    | .failure (envelope :: _) =>
        match Lean.Json.parse (encode envelope) with
        | .ok json =>
            let body := json.getObjValD "body"
            let params := body.getObjValD "message_params"
            let start := ((body.getObjValD "location").getObjValD "range").getObjValD "start"
            ((body.getObjValD "code").getStr?.toOption.getD "",
              (params.getObjValD "message").getStr?.toOption.getD "",
              (params.getObjValD "hint").getStr?.toOption.getD "",
              (start.getObjValD "line").getNat?.toOption.getD 0,
              (start.getObjValD "column").getNat?.toOption.getD 0)
        | .error _ => ("", "", "", 0, 0)
    | _ => ("accepted", "", "", 0, 0)
  -- What is wrong with a report, if anything, against the one expected.
  let mismatch (got : String × String × String × Nat × Nat)
      (code message hint : String) (line column : Nat) : Option String :=
    let (gotCode, gotMessage, gotHint, gotLine, gotColumn) := got
    if gotCode != code then some s!"code {gotCode}, not {code}"
    else if gotMessage != message then some s!"message {gotMessage}"
    else if !(hint.isEmpty || (gotHint.splitOn hint).length > 1) then
      some s!"the hint does not contain {hint}: {gotHint}"
    else if (gotLine, gotColumn) != (line, column) then
      some s!"place {gotLine}:{gotColumn}, not {line}:{column}"
    else none
  let expectReport (name source code message hint : String) (line column : Nat) : IO Unit :=
    match mismatch (report source) code message hint line column with
    | some problem => fail s!"{name}: {problem}"
    | none => pure ()
  -- Planted: the reports main gave for the three todos' programs (at
  -- 627a0eb) each fail the check their case below makes.
  let planted : List (String × (String × String × String × Nat × Nat) × String × String × Nat × Nat) := [
    ("unnamed output at the end of the file",
      ("firth.syntax.unexpected-eof", "The input ends here, expected `:`.",
        "A definition looks like `: name (forall ρ; ρ n:Int^many -- ρ r:Int^many) body;`.", 4, 1),
      "firth.syntax.unnamed-stack-item",
      "`Int` here is a type with no name: every item in a stack effect is written `name:Type`.", 2, 16),
    ("underscore as an unexpected token",
      ("firth.syntax.unexpected-token", "Unexpected `_`, expected `:`.",
        "A definition looks like `: name (forall ρ; ρ n:Int^many -- ρ r:Int^many) body;`.", 1, 17),
      "firth.syntax.underscore-in-name", "`b_c` is not a name: a name cannot contain `_`.", 1, 16),
    ("a made-up type accepted", ("accepted", "", "", 0, 0),
      "firth.type.unknown-type", "`Foo` in the stack effect of `main` is not a type.", 2, 18)]
  for (name, old, code, message, line, column) in planted do
    if (mismatch old code message "" line column).isNone then
      fail s!"source types: the old report passes the check for {name}"
  -- `todo.unnamed-output-diagnostic`'s program: refused at `Bool` in `g`,
  -- not at line 4, column 1, after the last line, as before.
  let unnamed := ": f ( a:Int -- b:Int ) drop 0 ;\n: g ( a:Int -- Int ) drop 0 ;\n: h ( a:Int -- b:Int ) drop 1 ;\n"
  expectReport "unnamed output" unnamed "firth.syntax.unnamed-stack-item"
    "`Int` here is a type with no name: every item in a stack effect is written `name:Type`."
    "Give it a name, as in `name:Int`." 2 16
  expectReport "unnamed text output"
    ": f ( -- Text ) \"a\" ;" "firth.syntax.unnamed-stack-item"
    "`Text` here is a type with no name: every item in a stack effect is written `name:Type`."
    "Give it a name, as in `name:Text`." 1 10
  expectReport "unnamed sequence input"
    ": f ( Seq Int -- n:Int ) drop 0 ;" "firth.syntax.unnamed-stack-item"
    "`Seq Int` here is a type with no name: every item in a stack effect is written `name:Type`."
    "Any name will do" 1 7
  -- A name with no type is still the missing `:`, at the `)` where it is
  -- missing, not at the end of the input.
  expectReport "a name with no type" ": f ( a:Int -- b ) drop 0 ;\n: g ( -- ) ;\n"
    "firth.syntax.unexpected-token" "Unexpected `)`, expected `:`." "" 1 18
  -- A word of the language given as a name. Where `unit` was a name before it
  -- was a literal, the report says what it is now, and the rename, applied,
  -- checks.
  let unitName := ": f ( unit:Int -- n:Int ) locals { unit } { unit 1 prim + } ;"
  expectReport "a stack item called unit" unitName "firth.syntax.invalid-stack-name"
    "`unit` is a word of the language, so nothing else can have that name."
    "It is the one value of `Unit`. Rename it everywhere it appears, to a name the file does not already use. If its type was meant, as in `Seq Unit`, write `Unit`." 1 7
  expectReport "a local called unit" ": f ( n:Int -- n:Int ) locals { unit } { unit } ;" "firth.syntax.invalid-name"
    "`unit` is a word of the language, so nothing else can have that name." "It is the one value of `Unit`." 1 33
  expectReport "a word called unit" ": unit ( -- n:Int ) 1 ;" "firth.syntax.invalid-name"
    "`unit` is a word of the language, so nothing else can have that name." "It is the one value of `Unit`." 1 3
  expectReport "a word called true" ": true ( -- n:Int ) 1 ;" "firth.syntax.invalid-name"
    "`true` is a word of the language, so nothing else can have that name." "It is a value of `Bool`." 1 3
  expectReport "a word called if" ": if ( -- n:Int ) 1 ;" "firth.syntax.invalid-name"
    "`if` is a word of the language, so nothing else can have that name." "Rename it everywhere it appears" 1 3
  expectReport "a vocabulary called unit" "vocab unit { : f ( -- n:Int ) 1 ; }" "firth.syntax.invalid-name"
    "`unit` is a word of the language, so nothing else can have that name." "It is the one value of `Unit`." 1 7
  -- The value written where its type belongs.
  let notHere := "`unit` is the one value of `Unit`, and it cannot stand here."
  expectReport "unit as the type of an input" ": f ( u:unit -- ) drop ;" "firth.syntax.invalid-name"
    notHere "Where a type belongs, write `Unit`." 1 9
  expectReport "unit as the type of a field" "record Pt { u:unit }\n: f ( -- ) ;" "firth.syntax.invalid-name"
    notHere "Where a type belongs, write `Unit`." 1 15
  expectReport "unit as a type argument" ": f ( a:Seq unit -- ) drop ;" "firth.syntax.invalid-stack-name"
    "`unit` is a word of the language, so nothing else can have that name."
    "If its type was meant, as in `Seq Unit`, write `Unit`." 1 13
  expectReport "unit as a type argument in a field" "record Pt { a:Seq unit }\n: f ( -- ) ;"
    "firth.syntax.field-without-type" "The field `unit` has no type."
    "If the type was meant, write `Unit`, as in `a:Seq Unit`." 1 19
  expectReport "unit as a type argument in a case" "variant Vt { b a:Seq unit }\n: f ( -- ) ;"
    "firth.type.unknown-type" "`Seq` is not a type." "" 1 18
  expectReport "a case called unit" "variant Vt { unit b }\n: f ( -- ) ;" "firth.type.reserved-field-name"
    "`unit` cannot be the name of a case: it is a word of the language."
    "Rename the case, for example to `unit-case`. If a type was meant, as in `a:Seq Unit`, write `Unit`." 1 14
  -- Planted: the report the first of these had.
  if (mismatch ("firth.syntax.invalid-name", "Unexpected `unit`, expected `qualified name`.",
      "A definition looks like `: name (forall ρ; ρ n:Int^many -- ρ r:Int^many) body;`.", 1, 9)
      "firth.syntax.invalid-name" notHere "Where a type belongs, write `Unit`." 1 9).isNone then
    fail "source types: the old report of `unit` as a type passes the check"
  expectReport "an input `Unit` with no name" ": f ( Unit -- ) drop ;" "firth.syntax.unnamed-stack-item"
    "`Unit` here is a type with no name: every item in a stack effect is written `name:Type`."
    "Give it a name, as in `name:Unit`." 1 7
  expectReport "a sequence with two element types" ": f ( x:Seq Unit Unit -- ) drop ;" "firth.type.unknown-type"
    "`Seq Unit Unit` in the stack effect of `f` is not a type: `Seq` takes one argument."
    "Write the one type of its elements, as in `Seq Int`." 1 9
  expectReport "a sequence of a unit and a Bool" ": f ( -- x:Seq Unit ) { unit true } ;" "firth.syntax.mixed-sequence"
    "This element is of type `Bool`, and the ones before it are of type `Unit`."
    "All elements of a sequence have one type." 1 30
  let (renamedCode, renamedMessage, _, _, _) := report (unitName.replace "unit" "price")
  unless renamedCode == "accepted" do
    fail s!"a stack item called unit: renamed, the program is refused: {renamedCode} {renamedMessage}"
  -- Planted: the report a reserved name had before says neither.
  if (mismatch ("firth.syntax.invalid-stack-name", "Unexpected `unit`, expected `stack item`.",
      "A definition looks like `: name (forall ρ; ρ n:Int^many -- ρ r:Int^many) body;`.", 1, 7)
      "firth.syntax.invalid-stack-name" "`unit` is a word of the language, so nothing else can have that name."
      "It is the one value of `Unit`." 1 7).isNone then
    fail "source types: the old report of a reserved name passes the check"
  expectReport "a unit where a word takes an Int" ": f ( -- n:Int ) unit 1 prim + ;"
    "firth.type.primitive-input-mismatch" "`prim +` in `f` takes Int, Int, bottom to top, but here it gets, bottom to top, `unit` (Unit) and `1` (Int)." "" 1 25
  -- `todo.underscore-name-diagnostic`'s program, then a body name.
  let underscoreHint (renamed : String) :=
    s!"Rename it everywhere it appears, for example as `{renamed}`."
  expectReport "underscore in an output name" ": f ( a:Int -- b_c:Int ) drop 0 ;"
    "firth.syntax.underscore-in-name" "`b_c` is not a name: a name cannot contain `_`."
    (underscoreHint "b-c") 1 16
  let whiteTook := ": white_took ( -- n:Int ) 0 ;\n: main ( -- n:Int ) white_took ;"
  expectReport "underscore in a word name" whiteTook
    "firth.syntax.underscore-in-name" "`white_took` is not a name: a name cannot contain `_`."
    (underscoreHint "white-took") 1 3
  -- The example rename, applied everywhere, checks; it is only an example,
  -- as `whiteTook` checks too, so the hint does not call it the fix.
  for renamed in ["white-took", "whiteTook"] do
    let (code, message, _, _, _) := report (whiteTook.replace "white_took" renamed)
    unless code == "accepted" do
      fail s!"underscore in a word name: renamed to `{renamed}`, the program is refused: {code} {message}"
  -- A leading `_` is part of the name too (Codex on #250); the example
  -- drops it, since a name cannot start with `-`, and applied it checks.
  let leading := ": _helper ( -- n:Int ) 0 ;\n: main ( -- n:Int ) _helper ;"
  expectReport "a name that starts with `_`" leading
    "firth.syntax.underscore-in-name" "`_helper` is not a name: a name cannot contain `_`."
    (underscoreHint "helper") 1 3
  let (leadingCode, leadingMessage, _, _, _) := report (leading.replace "_helper" "helper")
  unless leadingCode == "accepted" do
    fail s!"a name that starts with `_`: renamed, the program is refused: {leadingCode} {leadingMessage}"
  expectReport "a local that starts with `_`"
    ": f ( a:Int -- b:Int ) locals { _value } { _value } ;"
    "firth.syntax.underscore-in-name" "`_value` is not a name: a name cannot contain `_`."
    (underscoreHint "value") 1 33
  -- When the file already uses the example name, the hint offers none:
  -- `white-took` here would define a word twice.
  let taken := ": white-took ( -- n:Int ) 1 ;\n: white_took ( -- n:Int ) 0 ;"
  expectReport "underscore in a name whose rename is taken" taken
    "firth.syntax.underscore-in-name" "`white_took` is not a name: a name cannot contain `_`."
    "Rename it everywhere it appears, to a name the file does not already use." 2 3
  let (_, _, takenHint, _, _) := report taken
  if (takenHint.splitOn "white-took").length > 1 then
    fail s!"underscore in a name whose rename is taken: the hint offers the taken name: {takenHint}"
  -- When the example would be a reserved name, the hint offers none
  -- either: `if` and `dup` are atoms, so `_if` renamed to `if` everywhere
  -- is refused, and so is `_dup` renamed to `dup` (reviewer on #250).
  let noRenameHint := "Rename it everywhere it appears, to a name the file does not already use."
  for atom in ["if", "dup"] do
    let reservedRename := s!": _{atom} ( -- n:Int ) 0 ;\n: main ( -- n:Int ) _{atom} ;"
    expectReport s!"underscore in a name whose rename is `{atom}`" reservedRename
      "firth.syntax.underscore-in-name" s!"`_{atom}` is not a name: a name cannot contain `_`."
      noRenameHint 1 3
    let (reservedCode, _, _, _, _) := report (reservedRename.replace s!"_{atom}" atom)
    if reservedCode == "accepted" then
      fail s!"underscore in a name whose rename is `{atom}`: `{atom}` in place of `_{atom}` checks, so the case does not test the reserved-name guard"
  -- Planted: the report without the reserved-name guard offers `if`; it
  -- fails the check.
  if (mismatch ("firth.syntax.underscore-in-name", "`_if` is not a name: a name cannot contain `_`.",
      underscoreHint "if", 1, 3)
      "firth.syntax.underscore-in-name" "`_if` is not a name: a name cannot contain `_`." noRenameHint 1 3).isNone then
    fail "source types: the `_if` hint offering `if` passes the check"
  -- Planted: the hint this PR first gave states a rule (`-` joins parts)
  -- that is not one; it fails the check.
  if (mismatch ("firth.syntax.underscore-in-name", "`b_c` is not a name: a name cannot contain `_`.",
      "Names join their parts with `-`. Write `b-c` in place of `b_c`, and the same everywhere else it appears.", 1, 16)
      "firth.syntax.underscore-in-name" "`b_c` is not a name: a name cannot contain `_`." (underscoreHint "b-c") 1 16).isNone then
    fail "source types: the old `_` hint passes the check"
  -- The reviewer's probe on #250: the next error after `at`'s edit is
  -- `at`'s own, not `Foo` in `other` (line 4, column 13), which `other`'s
  -- own report gives.
  let atProbe := ": at\n  (forall ρ; ρ xs:Seq Int^many n:Int^many -- ρ r:Int^many)\n  locals { xs n } { xs n swap prim seq-int.at };\n: other ( a:Foo -- a:Foo ) ;"
  let (atCode, _, atHint, _, _) := report atProbe
  unless (atHint.splitOn "With that edit `at` checks.").length > 1 do
    fail s!"the probe beside an unknown type: the {atCode} hint for `at` does not say it checks: {atHint}"

  -- A bare `Seq` with no name: `name:Seq` would be refused in turn, so the
  -- hint gives both sequence types, and each, applied, checks.
  let bareSeq := ": f ( Seq -- n:Int ) drop 0 ;"
  expectReport "an unnamed bare Seq" bareSeq "firth.syntax.unnamed-stack-item"
    "`Seq` here is a type with no name: every item in a stack effect is written `name:Type`."
    "Give it a name, as in `name:Seq Int` or `name:Seq Bool`." 1 7
  for typed in ["name:Seq Int", "name:Seq Bool"] do
    let (code, message, _, _, _) := report (bareSeq.replace "( Seq --" s!"( {typed} --")
    unless code == "accepted" do
      fail s!"an unnamed bare Seq: written `{typed}`, the program is refused: {code} {message}"
  -- `Seq Foo` with no name: `name:Seq Foo` would be refused too (Codex on
  -- #250), so the same two are given.
  expectReport "an unnamed Seq of a made-up type" ": f ( Seq Foo -- n:Int ) drop 0 ;"
    "firth.syntax.unnamed-stack-item"
    "`Seq Foo` here is a type with no name: every item in a stack effect is written `name:Type`."
    "Give it a name, as in `name:Seq Int` or `name:Seq Bool`." 1 7
  -- An unknown type is reported before a refinement on it, before the
  -- body's `locals`, and before a name in the body that does not resolve
  -- (Codex on #250).
  expectReport "an unknown type before an unresolved name"
    ": f ( x:Foo -- y:Foo ) missing ;"
    "firth.type.unknown-type" "`Foo` in the stack effect of `f` is not a type." "The types a stack effect can declare are" 1 9
  -- Planted: the report a288045 gave, at `missing`, fails the check.
  if (mismatch (report ": f ( x:Int -- y:Int ) missing ;")
      "firth.type.unknown-type" "`Foo` in the stack effect of `f` is not a type." "The types a stack effect can declare are" 1 9).isNone then
    fail "source types: the unresolved-name report ahead of `Foo` passes the check"
  expectReport "an unknown type with a refinement" ": keep ( x:Foo{true} -- x:Foo ) ;"
    "firth.type.unknown-type" "`Foo` in the stack effect of `keep` is not a type." "The types a stack effect can declare are" 1 12
  expectReport "an unknown type with misordered locals"
    ": f ( a:Foo b:Int -- r:Int ) locals { b a } { b } ;"
    "firth.type.unknown-type" "`Foo` in the stack effect of `f` is not a type." "The types a stack effect can declare are" 1 9
  if (mismatch ("firth.syntax.unnamed-stack-item",
      "`Seq` here is a type with no name: every item in a stack effect is written `name:Type`.",
      "Give it a name, as in `name:Seq`. Any name will do: stack-effect names only document the stack.", 1, 7)
      "firth.syntax.unnamed-stack-item"
      "`Seq` here is a type with no name: every item in a stack effect is written `name:Type`."
      "Give it a name, as in `name:Seq Int` or `name:Seq Bool`." 1 7).isNone then
    fail "source types: the old bare `Seq` hint passes the check"
  -- The first error in the source is reported, whether the `_` comes
  -- after it (deepseek-firth-9's sokoban: an unnamed output on line 1, then
  -- `new_cell` on line 58) or before it, ahead of a later lexical error.
  expectReport "an unnamed output before a `_`"
    ": f ( a:Int -- Bool ) drop true ;\n: g ( new_cell:Int -- n:Int ) ;" "firth.syntax.unnamed-stack-item"
    "`Bool` here is a type with no name: every item in a stack effect is written `name:Type`." "" 1 16
  expectReport "a `_` before an unnamed output"
    ": g ( new_cell:Int -- n:Int ) ;\n: f ( a:Int -- Bool ) drop true ;" "firth.syntax.underscore-in-name"
    "`new_cell` is not a name: a name cannot contain `_`." "" 1 7
  expectReport "a `_` before a lexical error"
    ": g ( a:Int -- n:Int ) a_b ;\n: f ( -- c:Int ) 'ab' ;" "firth.syntax.underscore-in-name"
    "`a_b` is not a name: a name cannot contain `_`." "" 1 24
  expectReport "a `_` in a program that otherwise parses"
    ": g ( a:Int -- n:Int ) a_b ;" "firth.syntax.underscore-in-name"
    "`a_b` is not a name: a name cannot contain `_`." "" 1 24
  -- `todo.unknown-base-type`'s program and its three planted types, and
  -- the target spelling `SeqInt`.
  let typeHint := "The types a stack effect can declare are `Int`, `Bool`, `Unit`, `Text`, a sequence of any type of data, as `Seq Int`, `Seq Text` or `Seq (Seq Int)`, and `World`, written `World^linear`, for input and output. The type of a quotation is what it takes and leaves, with a name for each value: `f:[ x:Int -- y:Int ]`."
  expectReport "a made-up type" ": main\n  (forall ρ; ρ s:Foo^many -- ρ n:Int^many)\n  drop 0 ;"
    "firth.type.unknown-type" "`Foo` in the stack effect of `main` is not a type." typeHint 2 18
  expectReport "Seq alone" ": main\n  (forall ρ; ρ cells:Seq^many -- ρ n:Int^many)\n  drop 0 ;"
    "firth.type.unknown-type" "`Seq` in the stack effect of `main` needs its element type."
    s!"Write the type of its elements after it, as in `Seq Int`. {typeHint}" 2 22
  expectReport "a sequence of a made-up type" ": main ( s:Seq Foo -- n:Int ) drop 0 ;"
    "firth.type.unknown-type"
    "`Foo` in the stack effect of `main` is not a type." typeHint 1 16
  expectReport "the target spelling" ": main ( s:SeqInt -- n:Int ) drop 0 ;"
    "firth.type.unknown-type" "`SeqInt` in the stack effect of `main` is not a type." typeHint 1 12
  -- Every type in the list is accepted, `Seq` of any data.
  for type in acceptedTypes do
    let source := s!": keep ( x:{type}^linear -- x:{type}^linear ) ;"
    let (code, message, _, _, _) := report source
    unless code == "accepted" do
      fail s!"source types: `{type}` was refused: {code} {message}"
  -- Types as trees (`todo.type-expression-trees`): a type application is
  -- read whole, so a sequence of what is no data and a made-up type applied
  -- to a known one reach the type check and get its report, at the type.
  expectReport "a sequence of worlds" ": main ( s:Seq (Seq World) -- n:Int ) drop 0 ;"
    "firth.type.unknown-type"
    "`Seq World` in the stack effect of `main` is not a type: a sequence holds data, and the world and quotations are not."
    "Pass them on the stack beside the sequence." 1 17
  expectReport "a made-up type applied to a known one" ": main ( s:Option Int -- n:Int ) drop 0 ;"
    "firth.type.unknown-type" "`Option Int` in the stack effect of `main` is not a type." typeHint 1 12
  expectReport "a sequence with two element types" ": main ( s:Seq Int Bool -- n:Int ) drop 0 ;"
    "firth.type.unknown-type"
    "`Seq Int Bool` in the stack effect of `main` is not a type: `Seq` takes one argument."
    "Write the one type of its elements, as in `Seq Int`." 1 12
  -- Planted: a report at the inner `(` fails the check.
  if (mismatch ("firth.syntax.expected-name", "Unexpected `(`, expected `name`.",
      "A definition looks like `: name (forall ρ; ρ n:Int^many -- ρ r:Int^many) body;`.", 1, 16)
      "firth.type.unknown-type"
      "`Seq World` in the stack effect of `main` is not a type: a sequence holds data, and the world and quotations are not."
      "Pass them on the stack beside the sequence." 1 17).isNone then
    fail "source types: a report at the `(` passes the check"
  -- A grouped element is the element: `Seq (Int)` is `Seq Int`.
  for (grouped, plain) in [("Seq (Int)", "Seq Int"), ("Seq ( Bool )", "Seq Bool")] do
    let (code, message, _, _, _) := report s!": main ( s:{grouped} -- t:{plain} ) ;"
    unless code == "accepted" do
      fail s!"source types: `{grouped}` was refused: {code} {message}"
  -- A usage inside a type argument is refused where it is written, and the
  -- hint's form, applied, checks.
  let inner := ": main ( s:Seq (Int^linear) -- s:Seq Int^linear ) ;"
  expectReport "a usage inside a type argument" inner
    "firth.syntax.usage-in-type-argument"
    "`^linear` is written inside a type argument, but a usage belongs to a whole stack item."
    "Write the usage once, after the item's whole type, as in `xs:Seq Int^linear`" 1 20
  let (movedCode, movedMessage, _, _, _) := report (inner.replace "(Int^linear)" "Int^linear")
  unless movedCode == "accepted" do
    fail s!"a usage inside a type argument: moved after the type, the program is refused: {movedCode} {movedMessage}"
  -- An unclosed group is refused at the token where its `)` is missing.
  expectReport "an unclosed group" ": main ( s:Seq (Seq Int -- n:Int ) drop 0 ;"
    "firth.syntax.unexpected-token" "Unexpected `--`, expected `)`." "" 1 25
  -- The type table and the agent's `sourceTypes` agree: the default
  -- pipeline accepts each listed type and refuses each candidate outside
  -- the list. Planted tables, one with `Bytes`, one without `Unit`, one
  -- without `World` and one whose `Seq` holds anything, are each caught.
  let refusedCandidates := ["Foo", "Seq", "Seq World", "Seq [ -- ]",
    "Handle", "Bytes", "Seq Bytes", "Seq (Seq World)", "Option Int", "Seq Int Bool", "SeqInt"]
  let acceptedUnder (table : String → Option Firth.Elaborator.StackEffect.TypeInfo) (type : String) : Bool :=
    let config : Firth.Elaborator.PipelineConfig :=
      { erasureEnv := Elaborate.gammaErasure,
        typingEnv := { Elaborate.gammaTyping with typeInfo := some table } }
    match elaboratePipeline pipelineContext s!": keep ( x:{type}^linear -- x:{type}^linear ) ;" config with
    | .failure _ => false
    | _ => true
  -- What a table gets wrong: listed types it refuses, then candidates it
  -- accepts.
  let tableGaps (table : String → Option Firth.Elaborator.StackEffect.TypeInfo) : List String × List String :=
    (acceptedTypes.filter (!acceptedUnder table ·), refusedCandidates.filter (acceptedUnder table ·))
  let tableGapsFound := tableGaps Firth.Elaborator.StackEffect.sourceTypeTable
  unless tableGapsFound.1.isEmpty && tableGapsFound.2.isEmpty do
    fail s!"source types: the type table refuses {tableGapsFound.1} and accepts {tableGapsFound.2}"
  let withBytes : String → Option Firth.Elaborator.StackEffect.TypeInfo := fun name =>
    if name == "Bytes" then some { arity := 0 } else Firth.Elaborator.StackEffect.sourceTypeTable name
  unless (tableGaps withBytes).2 == ["Bytes", "Seq Bytes"] do
    fail "source types: a table with `Bytes` was not caught"
  let withoutUnit : String → Option Firth.Elaborator.StackEffect.TypeInfo := fun name =>
    if name == "Unit" then none else Firth.Elaborator.StackEffect.sourceTypeTable name
  unless (tableGaps withoutUnit).1 == ["Unit", "Seq Unit", "Seq (Seq Unit)"] do
    fail "source types: a table without `Unit` was not caught"
  let withoutWorld : String → Option Firth.Elaborator.StackEffect.TypeInfo := fun name =>
    if name == "World" then none else Firth.Elaborator.StackEffect.sourceTypeTable name
  unless (tableGaps withoutWorld).1 == ["World"] do
    fail "source types: a table without `World` was not caught"
  let anySeq : String → Option Firth.Elaborator.StackEffect.TypeInfo := fun name =>
    if name == "Seq" then some { arity := 1 } else Firth.Elaborator.StackEffect.sourceTypeTable name
  unless (tableGaps anySeq).2 == ["Seq World", "Seq [ -- ]", "Seq (Seq World)"] do
    fail s!"source types: a table whose `Seq` holds anything was not caught: {(tableGaps anySeq).2}"

/-- `locals` blocks bound out of order: what the report says, and the edits
its hint gives, applied and run. -/
private def runLocalsOrderTests : IO Unit := do
  let pipelineContext := contextWithSource "pipeline-1" "main.fth"
  let agentConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }
  -- `locals` blocks that bind the inputs top first, the mode that failed
  -- every task of one authoring-eval sample. Copied verbatim from count-below
  -- in eval/s7/runs/2026-09-28-haiku-c6a964a/haiku-firth-1/answer-2.md. The
  -- report names what every misordered block binds, in every word at once,
  -- and the blocks it says to write make the program check.
  let reversedLocals := ": main\n  (forall ρ; ρ xs:Seq Int^many k:Int^many -- ρ count:Int^many)\n  locals { k xs } {\n    0 0 xs k helper-count\n  };\n\n: helper-count\n  (forall ρ; ρ acc:Int^many idx:Int^many xs:Seq Int^many k:Int^many -- ρ result:Int^many)\n  locals { k xs idx acc } {\n    idx xs prim seq-int.len prim <\n    [\n      xs idx prim seq-int.at locals { v } {\n        v k prim <\n        [ acc 1 prim + idx 1 prim + xs k helper-count ]\n        [ acc idx 1 prim + xs k helper-count ]\n        if\n      }\n    ]\n    [ acc ]\n    if\n  };\n"
  -- Each word's block is its own error, in source order.
  let mainNeedles := [
    "`locals { k xs }` in `main` gives `k` the value the stack effect calls `xs` (Seq Int), `xs` the value the stack effect calls `k` (Int)",
    "Write `locals { xs k }` in `main`, and keep the body as it is",
    "Swapping values with `swap` would not help"]
  let helperNeedles := [
    "`locals { k xs idx acc }` in `helper-count` gives `k` the value the stack effect calls `acc` (Int)",
    "Write `locals { acc idx xs k }` in `helper-count`, and keep the body as it is",
    "Swapping values with `swap` would not help"]
  let localsNeedles := mainNeedles ++ helperNeedles
  match elaboratePipeline pipelineContext reversedLocals agentConfig with
  | .failure [first, second] =>
      for (envelope, needles, word) in [(first, mainNeedles, "main"), (second, helperNeedles, "helper-count")] do
        let emitted := encode envelope
        expectValidCode "reversed locals" "firth.name.locals-order" emitted
        unless emitted.contains s!"\"word\":\"{word}\"" do
          fail s!"reversed locals: the report does not name `{word}`: {emitted}"
        for needle in needles do
          unless emitted.contains needle do
            fail s!"reversed locals: the report does not say {needle}: {emitted}"
  | _ => fail "reversed locals: expected one diagnostic for each word"
  let suggested := (reversedLocals.replace "locals { k xs }" "locals { xs k }").replace
    "locals { k xs idx acc }" "locals { acc idx xs k }"
  match elaboratePipeline pipelineContext suggested agentConfig with
  | .success _ => pure ()
  | .failure _ => fail "reversed locals: the blocks the report suggests do not check"
  -- What the author saw before: a type error at the call, pointing to `swap`.
  let beforeLocals := "code: firth.type.word-input-mismatch\nmessage: `helper-count` in `main` needs Int Int Seq Int Int on top of the stack, but the stack before it is ρ Int Int Int Seq Int.\nhint: The top value is Seq Int but `helper-count` expects Int. Check the argument order (`swap` exchanges the top two values) or the operation."
  if localsNeedles.all (beforeLocals.contains ·) then
    fail "reversed locals: the report from before this change passes the checks"
  -- Same-typed inputs bound in reverse check and compute the wrong value,
  -- so the refusal is the only report such a program gets.
  match elaboratePipeline pipelineContext ": difference\n  (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)\n  locals { b a } { a b prim - };" agentConfig with
  | .failure [envelope] =>
      unless (encode envelope).contains "Write `locals { a b }` in `difference`" do
        fail s!"reversed same-typed locals: {encode envelope}"
  | _ => fail "reversed same-typed locals were accepted"
  -- The hint is applied as written: the test reads the block, the names to
  -- write for others and the names to start the body with out of the hint
  -- text, edits the source with them, and requires the result to check and
  -- to compute, on sample inputs, the value worked out by hand from what
  -- each declared name means. A plain reordering takes no body edits.
  let hintOf (envelope : Envelope) : String :=
    match Lean.Json.parse (encode envelope) with
    | .ok json => (((json.getObjValD "body").getObjValD "message_params").getObjValD "hint").getStr?.toOption.getD ""
    | .error _ => ""
  let upTo (text marker : String) : String := (text.splitOn marker).headD ""
  let applyLocalsHint (source hint : String) : Option String :=
    match (hint.splitOn "Write `locals { ")[1]? with
    | none => none
    | some afterWrite =>
      let block := upTo afterWrite " }`"
      let renames := ((hint.splitOn "write `").drop 1).filterMap fun piece =>
        match piece.splitOn "` for `" with
        | input :: rest :: _ => some (upTo rest "`", input)
        | _ => none
      let prelude := match (hint.splitOn "start the body with `")[1]? with
        | some rest => (upTo rest "`").splitOn " "
        | none => []
      match source.splitOn "locals { " with
      | [head, tail] =>
          match tail.splitOn " } { " with
          | [_, rest] =>
              match rest.splitOn " }" with
              | body :: after =>
                  let tokens := ((body.splitOn " ").filter (· != "")).map fun token =>
                    (renames.lookup token).getD token
                  some (head ++ "locals { " ++ block ++ " } { " ++ " ".intercalate (prelude ++ tokens) ++ " }" ++
                    " }".intercalate after)
              | [] => none
          | _ => none
      | _ => none
  -- Runs `word` of a checked program on the reference interpreter, with
  -- `inputs` given bottom to top, and returns the Int stack it leaves.
  let runWord (program : CheckedProgram) (word : String) (inputs : List Int) : Option (List Int) :=
    let toProgram (kernel : KernelProgram) : Firth.Interpreter.Program :=
      kernel.foldr (fun located rest => .cons located.atom rest) .empty
    let dictionary : Firth.Interpreter.Dictionary := fun name =>
      (program.words.find? (·.name == name)).map fun checked =>
        { type := Firth.ReferenceRun.adapterWordType, body := toProgram checked.program }
    let rec go : Nat → Firth.Interpreter.Config → Option Firth.Interpreter.Stack
      | 0, _ => none
      | fuel + 1, config =>
          match Firth.Interpreter.step (Firth.Interpreter.standardGamma []) dictionary Firth.Interpreter.defaultCosts config with
          | .terminal final => some final.stack
          | .stuck _ => none
          | .stepped next _ => go fuel next
    let start := (inputs.map fun value => Firth.Interpreter.Value.literal (.int value)).reverse
    (go 10000 { stack := start, program := .cons (.word word) .empty }).bind fun stack =>
      (stack.reverse.mapM fun
        | .literal (.int value) => some value
        | _ => none)
  let localsCases : List (String × String × String × List String × List Int × List Int) := [
    -- `b` then `a`: the reordered block alone, `a - b`.
    ("reordered names", "sub",
      ": sub\n  (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)\n  locals { b a } { a b prim - };",
      ["Write `locals { a b }` in `sub`, and keep the body as it is"], [10, 3], [7]),
    -- `a` claims the input `a`, so `x` stands for `b`: `b - a`.
    ("fresh name beside a declared one", "sub",
      ": sub\n  (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)\n  locals { x a } { x a prim - };",
      ["Write `locals { a b }` in `sub`", "In its body, write `b` for `x`"], [10, 3], [-7]),
    -- `a` names the deeper input, and the body drops the value it expects
    -- on the stack, `b`: the result is `a`.
    ("declared name for a deeper input", "sub",
      ": sub\n  (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)\n  locals { a } { drop a };",
      ["Write `locals { a b }` in `sub`", "Then start the body with `b`"], [10, 3], [10]),
    -- Inputs `n n n2`: `n` claims the first, `n2` the last, and the body
    -- adds the one left on the stack, the second `n`: 10 + (100 - 1).
    ("repeated label", "rep",
      ": rep\n  (forall ρ; ρ n:Int^many n:Int^many n2:Int^many -- ρ r:Int^many)\n  locals { n2 n } { n2 n prim - prim + };",
      ["Write `locals { n n3 n2 }` in `rep`", "Then start the body with `n3`"], [1, 10, 100], [109]),
    -- The body calls a word `b`, so the input `b` is bound as `b2`, and
    -- `x` stands for it: (3 + 10) + 1.
    ("input label that names a word the body calls", "sub",
      ": b\n  (forall ρ; ρ v:Int^many -- ρ r:Int^many)\n  1 prim + ;\n\n: sub\n  (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)\n  locals { x a } { x a prim + b };",
      ["Write `locals { a b2 }` in `sub`", "In its body, write `b2` for `x`"], [10, 3], [14]),
    -- An input labelled like the word `inc` the body calls, below the one
    -- the block names: the prelude pushes it as `inc2`, and `a` is 5 + 1.
    ("input label that names a word, in the prelude", "sub",
      ": inc\n  (forall ρ; ρ v:Int^many -- ρ r:Int^many)\n  1 prim + ;\n\n: sub\n  (forall ρ; ρ a:Int^many inc:Int^many b:Int^many -- ρ r:Int^many)\n  locals { a } { drop drop a inc };",
      ["Write `locals { a inc2 b }` in `sub`", "Then start the body with `inc2 b`"], [5, 7, 9], [6]),
    -- Another word has a type error of its own; the edit for `sub` is
    -- still checked and stated.
    ("edit beside another word's error", "sub",
      ": bad\n  (forall ρ; ρ v:Int^many -- ρ r:Bool^many)\n  1 prim + ;\n\n: sub\n  (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)\n  locals { x a } { x a prim - };",
      ["Write `locals { a b }` in `sub`", "In its body, write `b` for `x`"], [10, 3], [-7]),
    -- The same inside a vocabulary: the body calls `b` as written, which
    -- resolves to `v.b`, and the input `b` is still bound as `b2`.
    ("input label that names a word, in a vocabulary", "v.sub",
      "vocab v {\n: b\n  (forall ρ; ρ x:Int^many -- ρ r:Int^many)\n  1 prim + ;\n\n: sub\n  (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)\n  locals { x a } { x a prim + b };\n}",
      ["Write `locals { a b2 }` in `v.sub`", "In its body, write `b2` for `x`"], [10, 3], [14]),
    -- A repeated input label is numbered, and the number avoids a name the
    -- old block binds to another input (CodeRabbit on #167): `b2` holds
    -- the second input there, so the third is bound as `b3`.
    ("numbered binder beside an old name", "f",
      ": f\n  (forall ρ; ρ a:Int^many b:Int^many b:Int^many -- ρ r:Int^many)\n  locals { b b2 a } { b2 };",
      ["Write `locals { a b b3 }` in `f`", "In its body, write `b3` for `b2`"], [1, 2, 3], [3])]
  let wordOf (envelope : Envelope) : String :=
    match Lean.Json.parse (encode envelope) with
    | .ok json => (((json.getObjValD "body").getObjValD "message_params").getObjValD "word").getStr?.toOption.getD ""
    | .error _ => ""
  for (label, word, source, needles, inputs, expected) in localsCases do
    -- One report for the word, beside any other word's own.
    let reports := match elaboratePipeline pipelineContext source agentConfig with
      | .failure diagnostics => diagnostics.filter (wordOf · == word)
      | .success _ => []
    match reports with
    | [envelope] =>
        let emitted := encode envelope
        expectValidCode label "firth.name.locals-order" emitted
        for needle in needles do
          unless emitted.contains needle do
            fail s!"{label}: the report does not say {needle}: {emitted}"
        match applyLocalsHint source (hintOf envelope) with
        | none => fail s!"{label}: the hint could not be applied: {emitted}"
        | some edited =>
            match elaboratePipeline pipelineContext edited agentConfig with
            | .success program =>
                let result := runWord program word inputs
                unless result == some expected do
                  fail s!"{label}: the edited program computes {result} instead of {expected}: {edited}"
            | .failure diagnostics =>
                -- A refusal charged only to another word leaves this one's
                -- edit standing; its value cannot then be run.
                unless diagnostics.all (fun envelope => let owner := wordOf envelope; owner != "" && owner != word) do
                  fail s!"{label}: the edit the hint gives does not check: {edited}: {diagnostics.map encode}"
    | _ => fail s!"{label}: expected one diagnostic for `{word}`"
  -- Blocks whose edit, applied to the word, is refused: the old body only
  -- fits the values the names hold now. The report states no edit, and no
  -- hint edit can be read out of it.
  let uncheckedCases : List (String × String × String) := [
    -- The name `xs` holds `n`, and the body relies on it.
    ("body fits the old binding (types)", "get",
      ": get\n  (forall ρ; ρ xs:Seq Int^many n:Int^many -- ρ r:Int^many)\n  locals { xs } { xs prim seq-int.at };"),
    -- The prelude would push linear `b` where the body drops a `^many` value.
    ("body fits the old binding (linearity)", "sum",
      ": sum\n  (forall ρ; ρ a:Int^many b:Int^linear c:Int^linear -- ρ r:Int^many)\n  locals { c a } { drop a c prim + };"),
    -- The same as the first, with a later mistake of its own (`true prim +`):
    -- the edit brings the refusal earlier, to `prim seq-int.at`.
    ("body fits the old binding, before a later mistake", "get",
      ": get\n  (forall ρ; ρ xs:Seq Int^many n:Int^many -- ρ r:Int^many)\n  locals { xs } { xs prim seq-int.at true prim + };"),
    -- An inner block binds `x` again, so "write `b` for `x`" would be read
    -- for both.
    ("name to rename bound again inside", "sub",
      ": sub\n  (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)\n  locals { x a } { x 1 prim + locals { x } { x } a prim - };"),
    -- Planted: `x` holds the Int `a` and would be renamed to `b`, a Bool.
    -- `locals { p q r }` is handed one value, an erasure error, so typing
    -- never runs on the edited word and could not show `b 1 prim +` wrong:
    -- the rename's type is compared instead.
    ("a renamed name of another type, before a later erasure error", "f",
      ": f\n  (forall ρ; ρ a:Int^many b:Bool^many -- ρ r:Int^many)\n  locals { x a } { x 1 prim + locals { p q r } { p } };")]
  -- The same with `b` an Int: renaming `x` to `b` keeps its type, and the
  -- edit is stated although typing does not run.
  match elaboratePipeline pipelineContext ": f\n  (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)\n  locals { x a } { x 1 prim + locals { p q r } { p } };" agentConfig with
  | .failure [envelope] =>
      let emitted := encode envelope
      for needle in ["Write `locals { a b }` in `f`", "write `b` for `x`"] do
        unless emitted.contains needle do
          fail s!"a renamed name of its own type: the report does not say {needle}: {emitted}"
  | _ => fail "a renamed name of its own type: expected one diagnostic"
  -- A rename that changes the type, where typing does run: `x` is used as
  -- a Bool and the edit gives it `b`, a Bool. The edited word is refused
  -- only later, at `true prim +`, so the edit is stated.
  match elaboratePipeline pipelineContext ": f\n  (forall ρ; ρ a:Int^many b:Bool^many -- ρ r:Int^many)\n  locals { x a } { x prim not drop a true prim + };" agentConfig with
  | .failure [envelope] =>
      let emitted := encode envelope
      for needle in ["Write `locals { a b }` in `f`", "write `b` for `x`"] do
        unless emitted.contains needle do
          fail s!"a renamed name typing checks: the report does not say {needle}: {emitted}"
  | _ => fail "a renamed name typing checks: expected one diagnostic"
  -- A block that repeats a name is refused for that, not for its order.
  match elaboratePipeline pipelineContext ": sum\n  (forall ρ; ρ a:Int^many b:Int^many c:Int^many -- ρ r:Int^many)\n  locals { x a x } { x a x prim + prim + };" agentConfig with
  | .failure (envelope :: _) =>
      expectValidCode "repeated name in a misordered block" "firth.name.duplicate-local" (encode envelope)
  | _ => fail "repeated name in a misordered block: expected a refusal"
  for (label, word, source) in uncheckedCases do
    match elaboratePipeline pipelineContext source agentConfig with
    | .failure [envelope] =>
        let emitted := encode envelope
        expectValidCode label "firth.name.locals-order" emitted
        unless emitted.contains s!"In `{word}` the body was written for the values the names hold now, so changing the block alone does not fix it" do
          fail s!"{label}: the report does not fall back: {emitted}"
        if (applyLocalsHint source (hintOf envelope)).isSome then
          fail s!"{label}: the report still states an edit: {emitted}"
    | _ => fail s!"{label}: expected one diagnostic"
  -- A later word whose declared effect is no type scheme, after a bad `use`
  -- or not, says nothing about whether the edit fits `get` (Codex on #176):
  -- the hint still falls back.
  let get := ": get\n  (forall ρ; ρ xs:Seq Int^many n:Int^many -- ρ r:Int^many)\n  locals { xs } { xs prim seq-int.at };\n"
  let bad := ": bad (forall ρ; a:Int ρ -- ρ r:Int ) 1 ;\n"
  for (label, source) in [("before a word with no scheme", get ++ bad),
      ("before a bad `use` and a word with no scheme", get ++ "use nope;\n" ++ bad)] do
    match elaboratePipeline pipelineContext source agentConfig with
    | .failure (envelope :: _) =>
        let emitted := encode envelope
        expectValidCode label "firth.name.locals-order" emitted
        unless emitted.contains "In `get` the body was written for the values the names hold now, so changing the block alone does not fix it" do
          fail s!"{label}: the report does not fall back: {emitted}"
    | _ => fail s!"{label}: expected a refusal"

/-- Reports about an `if` whose branches are erased in place: a missing
condition, an inner `if`, two orders, and one wrong arm in a long chain. -/
private def runIfInPlaceTests : IO Unit := do
  let pipelineContext := contextWithSource "pipeline-if-in-place" "main.fth"
  let agentConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }
  -- An `if` in a block, with nothing but the block's unused locals below its
  -- quotations: the report is of the condition, not of the moves that would
  -- have brought it up. The mistake is common.
  for (block, names) in [("locals { c } { [ c 1 prim + ] [ 0 ] if }", "`c` is a name and is not on the stack"),
      ("locals { c d } { [ c 1 prim + ] [ d ] if }", "`c` and `d` are names and are not on the stack")] do
    let inputs := if block.contains " d " then "c:Int d:Int" else "c:Int"
    match reportsWithCode (elaboratePipeline pipelineContext s!": g (forall ρ; ρ {inputs} -- ρ r:Int) {block} ;" agentConfig) "firth.type.stack-underflow" with
    | [envelope] =>
        for needle in ["`if` in `g` has no condition: there is no value below its two quotations.", names] do
          unless (encode envelope).contains needle do fail s!"an `if` with no condition: {encode envelope}"
    | envelopes => fail s!"an `if` with no condition: expected one report, got {envelopes.length}"
  -- The branches of an inner `if` leave different types: reported there, and
  -- not at the outer `if` as a value the branch around it would take.
  for (source, column, needle) in [
      (": g (forall ρ; ρ h:Int a:Int -- ρ o:Int) locals { h a } { h a prim < [ h ] [ a 0 prim = [ h ] [ \"z\" ] if ] if } ;", 103,
        "the top value is Int after the true branch and Text after the false branch"),
      (": g (forall ρ; ρ h:Int a:Int -- ρ o:Int) locals { h a } { h a prim < [ a 0 prim = [ true ] [ h ] if ] [ a ] if } ;", 98,
        "the top value is Bool after the true branch and Int after the false branch")] do
    match reportsWithCode (elaboratePipeline pipelineContext source agentConfig) "firth.type.branch-mismatch" with
    | [envelope] =>
        for needle in [needle, s!"\"start\":\{\"line\":1,\"column\":{column}}"] do
          unless (encode envelope).contains needle do fail s!"an inner `if` that leaves two types: {encode envelope}"
    | envelopes => fail s!"an inner `if` that leaves two types: expected one report, got {envelopes.length}"
  -- Two `^linear` quotations left in two orders: each is used once on every
  -- path, so the report does not ask for that.
  let quotations := "f:[ x:Int -- y:Int ]^linear h:[ x:Int -- y:Int ]^linear c:Bool"
  for body in ["locals { f h c } { c [ f h ] [ h f ] if locals { p q } { 1 p call q call } }",
      "[ ] [ swap ] if locals { p q } { 1 p call q call }"] do
    match reportsWithCode (elaboratePipeline pipelineContext s!": g (forall ρ; ρ {quotations} -- ρ r:Int) {body} ;" agentConfig) "firth.linearity.usage-mismatch" with
    | [envelope] =>
        let emitted := encode envelope
        unless emitted.contains "leave two `^linear` quotations in different orders" &&
            emitted.contains "Leave them in the same order in both branches." && !emitted.contains "copies or drops" do
          fail s!"two `^linear` quotations in two orders: {emitted}"
    | envelopes => fail s!"two `^linear` quotations in two orders: expected one report, got {envelopes.length}"
  match reportsWithCode (elaboratePipeline pipelineContext "variant Vt { a b }\n: g (forall ρ; ρ f:[ x:Int -- y:Int ]^linear h:[ x:Int -- y:Int ]^linear v:Vt -- ρ r:Int) Vt match { a [ ] b [ swap ] } locals { p q } { 1 p call q call } ;" agentConfig) "firth.linearity.match-arm-usage" with
  | [envelope] => unless (encode envelope).contains "leave two `^linear` quotations in different orders: the arm `b` in one, and the arm `a` in the other." do
      fail s!"two `^linear` quotations in two orders, from a match: {encode envelope}"
  | envelopes => fail s!"two `^linear` quotations in two orders, from a match: expected one report, got {envelopes.length}"
  -- The same for two that are not written alike, on the stack, in locals and
  -- in a match.
  let unlike := "f:[ x:Int -- y:Int ]^linear k:[ x:Text -- y:Int ]^linear"
  let both := "locals { p q } { 1 p call \"a\" q call prim + }"
  for (source, code, needle) in [
      (s!": g (forall ρ; ρ {unlike} c:Bool -- ρ r:Int) [ ] [ swap ] if {both} ;", "firth.linearity.usage-mismatch",
        "leave two `^linear` quotations in different orders"),
      (s!": g (forall ρ; ρ {unlike} c:Bool -- ρ r:Int) locals \{ f k c } \{ c [ f k ] [ k f ] if {both} } ;", "firth.linearity.usage-mismatch",
        "leave two `^linear` quotations in different orders"),
      (s!": g (forall ρ; ρ {unlike} c:Bool -- ρ r:Int) locals \{ f k c } \{ c [ 1 f call k ] [ \"a\" k call f ] if locals \{ x q } \{ 1 q call x prim + } } ;",
        "firth.linearity.usage-mismatch", "do not leave the same `^linear` quotation"),
      (s!"variant Vt \{ a b }\n: g (forall ρ; ρ {unlike} v:Vt -- ρ r:Int) Vt match \{ a [ ] b [ swap ] } {both} ;",
        "firth.linearity.match-arm-usage", "leave two `^linear` quotations in different orders: the arm `b` in one"),
      (s!"variant Vt \{ a b }\n: g (forall ρ; ρ {unlike} v:Vt -- ρ r:Int) locals \{ f k v } \{ v Vt match \{ a [ 1 f call k ] b [ \"a\" k call f ] } locals \{ x q } \{ 1 q call x prim + } } ;",
        "firth.linearity.match-arm-usage", "do not leave the same `^linear` quotation: the arm `b` on one side")] do
    match reportsWithCode (elaboratePipeline pipelineContext source agentConfig) code with
    | [envelope] => unless (encode envelope).contains needle && !(encode envelope).contains "copies or drops" do
        fail s!"two `^linear` quotations of two types: {encode envelope}"
    | envelopes => fail s!"two `^linear` quotations of two types: expected one report, got {envelopes.length}: {source}"
  -- Each branch calls one of the two and leaves the other: the places differ,
  -- but not in their order. The third body leaves one and the same besides.
  for (parameters, body) in [("", "locals { f h c } { c [ 1 f call h ] [ 1 h call f ] if locals { x q } { x q call } }"),
      ("", "locals { f h c } { 1 c [ f call h ] [ h call f ] if call }"),
      ("k:[ x:Int -- y:Int ]^linear ", "locals { k f h c } { 1 c [ f call k h ] [ h call k f ] if locals { p q } { p call q call } }")] do
    match reportsWithCode (elaboratePipeline pipelineContext s!": g (forall ρ; ρ {parameters}{quotations} -- ρ r:Int) {body} ;" agentConfig) "firth.linearity.usage-mismatch" with
    | [envelope] =>
        let emitted := encode envelope
        unless emitted.contains "do not leave the same `^linear` quotation" && !emitted.contains "order" &&
            !emitted.contains "copies or drops" do
          fail s!"different `^linear` quotations left by two branches: {emitted}"
    | envelopes => fail s!"different `^linear` quotations left by two branches: expected one report, got {envelopes.length}"
  match reportsWithCode (elaboratePipeline pipelineContext "variant Vt { a b }\n: g (forall ρ; ρ f:[ x:Int -- y:Int ]^linear h:[ x:Int -- y:Int ]^linear v:Vt -- ρ r:Int) locals { f h v } { 1 v Vt match { a [ f call h ] b [ h call f ] } call } ;" agentConfig) "firth.linearity.match-arm-usage" with
  | [envelope] => unless (encode envelope).contains "do not leave the same `^linear` quotation: the arm `b` on one side, and the arm `a` on the other," do
      fail s!"different `^linear` quotations left by a match: {encode envelope}"
  | envelopes => fail s!"different `^linear` quotations left by a match: expected one report, got {envelopes.length}"
  -- A branch hands a quotation that uses the linear `h` to a word that may run
  -- it any number of times: reported at that word, and not at the `if` as an `h`
  -- that one branch does not use. Columns counted by hand.
  let up := ": up (forall ρ; ρ i:Int f:[ x:Int -- y:Int ] -- ρ r:Int) call ;\n"
  for (source, line, column) in [
      (": g (forall ρ; ρ i:Int c:Bool h:[ x:Int -- y:Int ]^linear -- ρ r:Int)\nlocals { i c h } { i c [ [ 1 h call prim + ] up ] [ [ h call ] up ] if } ;", 3, 46),
      (": g (forall ρ; ρ i:Int c:Bool h:[ x:Int -- y:Int ]^linear -- ρ r:Int)\nlocals { i c h } { i c [ h call ] [ [ h call ] up ] if } ;", 3, 48),
      (": g (forall ρ; ρ i:Int h:[ x:Int -- y:Int ]^linear c:Bool -- ρ r:Int)\n[ up ] [ up ] if ;", 3, 3),
      ("variant Vt { a b }\n: g (forall ρ; ρ i:Int v:Vt h:[ x:Int -- y:Int ]^linear -- ρ r:Int)\nlocals { i v h } { i v Vt match { a [ h call ] b [ [ h call ] up ] } } ;", 4, 63),
      ("variant Vt { a b }\n: g (forall ρ; ρ i:Int h:[ x:Int -- y:Int ]^linear v:Vt -- ρ r:Int)\nVt match { a [ up ] b [ up ] } ;", 4, 16)] do
    match reportsWithCode (elaboratePipeline pipelineContext (up ++ source) agentConfig) "firth.linearity.callback-captures-linear" with
    | [envelope] =>
        for needle in ["`up` in `g` is given a quotation for `f` that must be used exactly once", s!"\"start\":\{\"line\":{line},\"column\":{column}}"] do
          unless (encode envelope).contains needle do fail s!"a linear quotation handed on in a branch: {encode envelope}"
    | envelopes => fail s!"a linear quotation handed on in a branch: expected one report, got {envelopes.length}: {source}"
  -- What is wrong about the `if` itself is still reported there: `h` used in
  -- one branch only, though that branch hands it on as well, the same in a
  -- match, and two linear quotations taken for the branches.
  for (source, code, needle) in [
      (up ++ ": g (forall ρ; ρ i:Int c:Bool h:[ x:Int -- y:Int ]^linear -- ρ r:Int)\nlocals { i c h } { i c [ [ h call ] up ] [ 1 prim + ] if } ;",
        "firth.linearity.branch-usage", "`h`"),
      (up ++ "variant Vt { a b }\n: g (forall ρ; ρ i:Int v:Vt h:[ x:Int -- y:Int ]^linear -- ρ r:Int)\nlocals { i v h } { i v Vt match { a [ h call ] b [ 1 prim + ] } } ;",
        "firth.linearity.match-arm-usage", "do not all use the linear local `h`"),
      (": g (forall ρ; ρ i:Int c:Bool p:[ x:Int -- y:Int ]^linear q:[ x:Int -- y:Int ]^linear -- ρ r:Int) if ;",
        "firth.linearity.usage-mismatch", "`if` in `g` copies or drops a value that must be used exactly once.")] do
    match reportsWithCode (elaboratePipeline pipelineContext source agentConfig) code with
    | [envelope] => unless (encode envelope).contains needle do fail s!"a mismatch of the `if` itself: {encode envelope}"
    | envelopes => fail s!"a mismatch of the `if` itself: expected one {code}, got {envelopes.length}: {source}"
  -- How often a quotation made by `compose` may be used, settled where its
  -- parts are (`todo.linear-meet-unsolved`): in a call and at the end of the
  -- word, reported at its stack effect. Columns counted by hand.
  let taker := "g:[ ρ c:[ ρ -- ρ ]^linear -- ρ ]"
  for (source, line, column, message) in [
      (s!": k (forall ρ; ρ a:[ ρ -- ρ ] b:[ ρ -- ρ ] {taker} -- ρ)\n[ compose ] swap compose call ;", 2, 26, "At `call` in `k` it"),
      -- A call of `k` may choose `many` for `b`.
      (s!": k (forall ρ; ρ a:[ ρ -- ρ ] b:[ ρ -- ρ ]^linear {taker} -- ρ)\n[ compose ] swap compose call ;", 2, 26, "The parameter `b` does not make it"),
      (s!": k (forall ρ; ρ {taker} -- ρ h:[ ρ a:[ ρ -- ρ ] b:[ ρ -- ρ ] -- ρ ])\n[ compose ] swap compose ;", 1, 5, "By what `k` leaves, it is")] do
    match reportsWithCode (elaboratePipeline pipelineContext source agentConfig) "firth.linearity.usage-mismatch" with
    | [envelope] =>
        let place := s!"\"start\":\{\"line\":{line},\"column\":{column}}"
        for needle in [place, message, " it is settled how often each of the two quotations that a `compose` joins may be used"] do
          unless (encode envelope).contains needle do fail s!"quotations joined by `compose`: {needle}: {encode envelope}"
    | envelopes => fail s!"quotations joined by `compose`: expected one report, got {envelopes.length}: {source}"
  -- An inner `if` whose branches leave Int and Bool is reported there also when
  -- the quotation around it carries only the spans of its operations.
  let keeps := Firth.Interpreter.Program.empty
  let replaces := Firth.Interpreter.Program.cons .drop (.cons (.lit (.bool false)) .empty)
  let inner := Firth.Interpreter.Program.cons (.lit (.bool true)) (.cons (.quotation keeps) (.cons (.quotation replaces) (.cons .ifThenElse .empty)))
  match Firth.Elaborator.StackEffect.infer { literal := Firth.Elaborator.StackEffect.defaultLiteralType } [{ span := span 1 1 2, atom := .lit (.int 1) },
      { span := span 1 2 3, atom := .lit (.bool true) },
      { span := span 1 3 30, atom := .quotation inner, childSpans := [span 1 5 9, span 1 10 12, span 1 13 25, span 1 26 28] },
      { span := span 1 31 34, atom := .quotation keeps },
      { span := span 1 35 37, atom := .ifThenElse }] with
  | .ok _ => fail "an inner if whose branches leave Int and Bool was accepted"
  | .error diagnostic => unless diagnostic.primary == span 1 26 28 && diagnostic.branchOutputs.isSome do
      fail s!"an inner `if` in a quotation with spans alone: {repr diagnostic.primary}"
  -- One wrong arm in a long chain of `if`s: the report is of that arm. The
  -- work this takes is held to a bound in FirthErasureTest; if it doubled at
  -- each level, this test would not end.
  for levels in [25, 50] do
    for wrong in [0, levels / 2, levels] do
      for (mistake, code, needle) in [
          ("1 2", "firth.type.branch-mismatch", "leave different numbers of values"),
          ("prim +", "firth.type.branch-mismatch", "`prim +` needs 2 values (Int, Int)"),
          ("\"z\"", "firth.type.branch-mismatch", "Text"),
          ("x true prim +", "firth.type.primitive-input-mismatch", "`prim +` in `g` needs Int Int")] do
        let arm (index : Nat) := if index == wrong then mistake else toString index
        let lines := (List.range levels).map fun index => s!"x {index} prim = [ {arm index} ] ["
        let source := ": g (forall ρ; ρ x:Int -- ρ r:Int) locals { x } {\n" ++ "\n".intercalate lines ++
          s!"\n{arm levels}\n" ++ "\n".intercalate ((List.range levels).map fun _ => "] if") ++ " } ;"
        match reportsWithCode (elaboratePipeline pipelineContext source agentConfig) code with
        | [envelope] =>
            -- A disagreement is reported at the `if` of the wrong arm, which
            -- ends on the line that closes its false branch.
            let line := if code == "firth.type.branch-mismatch" then
                levels + 3 + (levels - 1 - min wrong (levels - 1)) else wrong + 2
            for needle in [needle, s!"\"start\":\{\"line\":{line},"] do
              unless (encode envelope).contains needle do
                fail s!"arm {wrong} of {levels} is `{mistake}`: the report does not say {needle}: {encode envelope}"
        | envelopes => fail s!"arm {wrong} of {levels} is `{mistake}`: expected one report, got {envelopes.length}"

/-- A refused `if` whose branch takes a value from below because an
operation in a quotation inside it, such as a branch of an inner `if`, is
short of one: the report names that operation and the quotation it is in. -/
private def runInnerReachTests : IO Unit := do
  let pipelineContext := contextWithSource "pipeline-inner-reach" "main.fth"
  let agentConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }
  let branchReport (label source : String) (needles : List String) : IO Unit := do
    match reportsWithCode (elaboratePipeline pipelineContext source agentConfig) "firth.type.branch-mismatch" with
    | envelope :: _ =>
        let emitted := encode envelope
        expectValidCode label "firth.type.branch-mismatch" emitted
        for needle in needles do
          unless emitted.contains needle do
            fail s!"{label}: the report does not say {needle}: {emitted}"
    | [] => fail s!"{label}: expected a branch-mismatch diagnostic"
  let needlesMissing (report : String) (needles : List String) : Bool :=
    needles.any (!report.contains ·)
  -- fillb (eval/s7/harder/runs/2026-10-11-scored/sonnet-firth-3,
  -- solutions-1.json, task `warehouse`, the words up to `fillb` as written):
  -- `addto` in the true branch of the inner `if` on line 72 is handed the
  -- index and the amount but not the sequence it updates. The checker gives
  -- that `if` the sequence from below, so the outer branch takes a value
  -- from below the refused `if`; the report names `addto` and the inner
  -- `if`, not only the outer branch's count (todo.branch-report-inner-operation).
  let fillb := ": rd (forall ρ; ρ m:Seq Int i:Int -- ρ v:Int) prim seq-int.at ;\n: wr (forall ρ; ρ m:Seq Int i:Int v:Int -- ρ r:Seq Int) prim seq-int.set ;\n: addto (forall ρ; ρ m:Seq Int i:Int d:Int -- ρ r:Seq Int)\n  locals { m i d } { m i m i rd d prim + wr } ;\n: inc (forall ρ; ρ m:Seq Int i:Int -- ρ r:Seq Int) 1 addto ;\n: pad (forall ρ; ρ m:Seq Int n:Int -- ρ r:Seq Int)\n  locals { m n } { m prim seq-int.len n prim >= [ m ] [ m 0 prim seq-int.push n pad ] if } ;\n: col (forall ρ; ρ m:Seq Int b:Int k:Int n:Int acc:Seq Int -- ρ r:Seq Int)\n  locals { m b k n acc } {\n    k n prim >= [ acc ]\n    [ m b k 1 prim + n acc m b k prim + rd prim seq-int.push col ] if } ;\n: cpyin (forall ρ; ρ m:Seq Int s:Seq Int dst:Int k:Int -- ρ r:Seq Int)\n  locals { m s dst k } {\n    k s prim seq-int.len prim >= [ m ]\n    [ m dst k prim + s k prim seq-int.at wr s dst k 1 prim + cpyin ] if } ;\n\n: qi (forall ρ; ρ p:Int k:Int -- ρ i:Int) swap 120 prim * prim + 600 prim + ;\n: xi (forall ρ; ρ p:Int k:Int -- ρ i:Int) qi 600 prim + ;\n: bqi (forall ρ; ρ p:Int k:Int -- ρ i:Int) swap 84 prim * prim + 1800 prim + ;\n\n: shl (forall ρ; ρ m:Seq Int p:Int k:Int -- ρ r:Seq Int)\n  locals { m p k } {\n    k m 10 p prim + rd prim >=\n    [ m 10 p prim + m 10 p prim + rd 1 prim - wr ]\n    [ m p k 1 prim - qi m p k qi rd wr\n      p k 1 prim - xi m p k xi rd wr\n      p k 1 prim + shl ] if } ;\n: shu (forall ρ; ρ m:Seq Int p:Int k:Int pos:Int -- ρ r:Seq Int)\n  locals { m p k pos } {\n    k pos prim <= [ m ]\n    [ m p k qi m p k 1 prim - qi rd wr\n      p k xi m p k 1 prim - xi rd wr\n      p k 1 prim - pos shu ] if } ;\n: fpos (forall ρ; ρ m:Seq Int p:Int e:Int k:Int -- ρ r:Int)\n  locals { m p e k } {\n    k m 10 p prim + rd prim >=\n    [ k ]\n    [ m p k xi rd e prim > [ k ] [ m p e k 1 prim + fpos ] if ] if } ;\n: insert (forall ρ; ρ m:Seq Int p:Int q:Int e:Int -- ρ r:Seq Int)\n  locals { m p q e } {\n    m p e 0 fpos\n    locals { pos } {\n      m p m 10 p prim + rd pos shu\n      p pos qi q wr\n      p pos xi e wr\n      10 p prim + 1 addto } } ;\n: takeq (forall ρ; ρ m:Seq Int p:Int q:Int -- ρ r:Seq Int)\n  locals { m p q } {\n    q 0 prim <= m 10 p prim + rd 0 prim = prim or\n    [ m ]\n    [ m p 0 qi rd\n      locals { f } {\n        f q prim < [ f ] [ q ] if\n        locals { t } {\n          m p 0 qi f t prim - wr\n          20 p prim + 0 t prim - addto\n          521 t addto\n          520 t m 60 p prim + rd prim * addto\n          526 t addto\n          f t prim = [ p 1 shl ] [ ] if\n          p q t prim - takeq } } ] if } ;\n: fillb (forall ρ; ρ m:Seq Int p:Int -- ρ r:Seq Int)\n  locals { m p } {\n    m 30 p prim + rd m 40 p prim + rd prim <\n    m 20 p prim + rd 0 prim > prim and\n    [ m 526 0 wr p m p m 30 p prim + rd bqi rd takeq\n      locals { m2 } {\n        m2 p m2 30 p prim + rd bqi\n        m2 p m2 30 p prim + rd bqi rd m2 526 rd prim - wr\n        locals { m3 } {\n          m3 p m3 30 p prim + rd bqi rd 0 prim =\n          [ 30 p prim + 1 addto ] [ ] if\n          p fillb } } ]\n    [ m ] if } ;\n"
  let fillbNeedles :=
    ["In the true branch `[ m 526 0 wr p m p ...` of the `if` in `fillb`, `addto` (in the true branch of the `if` at line 72, column 39, inside that branch) needs 3 values (m:Seq Int, i:Int, d:Int), but the branch has pushed only 2 values before it (the result of `prim +` and `1`)."]
  branchReport "fillb" fillb fillbNeedles
  -- Planted in each case below: main's report at 2acf715 fails the same
  -- check. For fillb it says only that the true branch takes a value from
  -- below the `if`.
  unless needlesMissing "The two branches of `if` in `fillb` leave different numbers of values: the true branch takes 1 value from the stack below the `if` and leaves 1 value, and the false branch pushes 1 value. The true branch takes 1 value from below the `if` that this code does not have: everything it was given is bound to locals or already used, so that value belongs to the caller." fillbNeedles do
    fail "fillb: main's report passes the check"
  -- The same mistake on the false path of the inner `if`: the walk goes on
  -- along whichever path takes a value that is not there. Main blamed the
  -- local `x`, which the branch does not use.
  let falsePath := ": g (forall ρ; ρ x:Int^many -- ρ r:Int^many) locals { x } { true [ true [ ] [ 1 prim + ] if ] [ 0 ] if } ;"
  let falsePathNeedles :=
    ["`prim +` (in the false branch of the `if` at line 1, column 90, inside that branch) needs 2 values (Int, Int), but the branch has pushed only 1 value before it (`1`)."]
  branchReport "inner if, false path short" falsePath falsePathNeedles
  unless needlesMissing "The two branches of `if` in `g` leave different numbers of values: the true branch takes 1 value from the stack below the `if` and leaves 1 value, and the false branch pushes 1 value. The condition and the values the branches take from below the `if` are looked for where the local `x` would be, but a local is not a value on the stack." falsePathNeedles do
    fail "inner if, false path short: main's report passes the check"
  -- A quotation run by `call` or `dip` in the branch is named by the atom
  -- that runs it.
  let called := ": g (forall ρ; ρ x:Int^many -- ρ r:Int^many) locals { x } { true [ [ 1 prim + ] call ] [ 0 ] if } ;"
  let calledNeedles := ["`prim +` (in the quotation run by `call` at line 1, column 81, inside that branch) needs 2 values (Int, Int)"]
  branchReport "short inside call" called calledNeedles
  unless needlesMissing "In the true branch `[ [ 1 prim + ] call ]` of the `if` in `g`, `prim +` (inside a quotation in that branch) needs 2 values (Int, Int), but the branch has pushed only 1 value before it (`1`)." calledNeedles do
    fail "short inside call: main's report passes the check"
  -- Quotations run inside one another: after the inner `[ 2 ] call` the
  -- walk is back in the outer quotation, run by the `call` on line 4, and
  -- the report names that one, not the `call` on line 3.
  let nestedCalls := ": g (forall ρ; ρ x:Int^many -- ρ r:Int^many) locals { x } {\n  true [\n    [ [ 2 ] call drop\n      1 prim + ] call ] [ 0 ] if } ;"
  branchReport "short after an inner call" nestedCalls
    ["`prim +` (in the quotation run by `call` at line 4, column 18, inside that branch) needs 2 values (Int, Int)"]
  -- The inner `if` shares line 1 with the refused one, so the place is
  -- given by its column too: with only the line, the two `if`s read alike.
  unless needlesMissing "`prim +` (in the false branch of the `if` on line 1, inside that branch) needs 2 values (Int, Int), but the branch has pushed only 1 value before it (`1`)." falsePathNeedles do
    fail "inner if, false path short: a place by line alone passes the check"
  let dipped := ": g (forall ρ; ρ x:Int^many -- ρ r:Int^many) locals { x } { true [ 2 [ 1 prim + ] dip drop ] [ 0 ] if } ;"
  let dippedNeedles := ["`prim +` (in the quotation run by `dip` at line 1, column 83, inside that branch) needs 2 values (Int, Int)"]
  branchReport "short inside dip" dipped dippedNeedles
  unless needlesMissing "In the true branch `[ 2 [ 1 prim + ] dip drop ]` of the `if` in `g`, `prim +` (inside a quotation in that branch) needs 2 values (Int, Int), but the branch has pushed only 1 value before it (`1`)." dippedNeedles do
    fail "short inside dip: main's report passes the check"
  -- run-loop (eval/s7/runs/2026-09-29-haiku-8ea4a1d/haiku-firth-1,
  -- solutions-2.json): the false path of the `if` on lines 5 to 9 swaps with
  -- a value that is not there, before the refused `if` on line 14. Followed
  -- along that path, the refused `if`'s branches would take `1` and "the
  -- result of `prim seq-int.at`", values of that path alone (and the second
  -- not even of it), so the report keeps the checker's account.
  let runLoop := ": run-loop\n  (forall ρ; ρ xs:Seq Int^many maxrun:Int^many current:Int^many lastval:Int^many i:Int^many -- ρ length:Int^many)\n  locals { xs maxrun current lastval i } {\n    i xs prim seq-int.len prim < [\n      xs i prim seq-int.at dup lastval prim = [\n        drop current 1 prim +\n      ] [\n        swap drop 1\n      ] if\n      dup maxrun prim < [\n        drop maxrun\n      ] [\n        swap drop\n      ] if\n      xs i prim seq-int.at\n      i 1 prim +\n      run-loop\n    ] [\n      maxrun\n    ] if\n  };\n\n: main\n  (forall ρ; ρ xs:Seq Int^many -- ρ length:Int^many)\n  locals { xs } {\n    xs prim seq-int.len 0 prim = [\n      0\n    ] [\n      xs 1 1 xs 0 prim seq-int.at 1 run-loop\n    ] if\n  };\n"
  let pathValues := "takes `1` and the result of `prim seq-int.at` from below the `if`"
  branchReport "short path before the refused if" runLoop
    ["the true branch takes 1 value from the stack below the `if` and leaves 1 value, and the false branch takes 2 values from the stack below the `if` and leaves 1 value"]
  match reportsWithCode (elaboratePipeline pipelineContext runLoop agentConfig) "firth.type.branch-mismatch" with
  | envelope :: _ =>
      if (encode envelope).contains pathValues then
        fail s!"short path before the refused if: the report names one path's values: {encode envelope}"
  | [] => fail "short path before the refused if: expected a branch-mismatch diagnostic"
  -- Planted: the report the walk gave when it followed the short path
  -- before the refused `if` too.
  unless "The two branches of the `if` in `run-loop` whose true branch is `[ drop maxrun ]` leave different numbers of values. The true branch takes `1` from below the `if` and leaves `maxrun`; the false branch takes `1` and the result of `prim seq-int.at` from below the `if` and leaves `1`.".contains pathValues do
    fail "short path before the refused if: the planted report does not name the path's values"

/-- The I/O primitives, from their signatures to what the checker says about
the likeliest mistakes with them. -/
private def runWorldPrimitiveTests : IO Unit := do
  let pipelineContext := contextWithSource "pipeline-world" "main.fth"
  let agentConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }
  -- The I/O primitives' signatures, written out here. Their values differ in
  -- usage, so these also pin the order: a scheme is bottom to top, and the
  -- erasure's usages are top first, as `Erasure` reads them. With the usages
  -- bottom first, no program could call one (`mixed usages` below).
  let row : Firth.Elaborator.StackEffect.AStack := .row (.rigid "ρ")
  let over (types : List Firth.Elaborator.StackEffect.AType) : Firth.Elaborator.StackEffect.AStack :=
    types.foldl .snoc (.snoc row (.con "World" [] .linear))
  for (name, input, output) in ([
      ("io.read-line", [], [.text, .bool]), ("io.read-all", [], [.text]),
      ("io.write-out", [.text], []), ("io.write-err", [.text], []),
      ("io.arg-count", [], [.int]), ("io.arg", [.int], [.text, .bool]),
      ("io.read-file", [.text], [.text, .bool]), ("io.write-file", [.text, .text], [.bool])] :
      List (String × List Firth.Elaborator.StackEffect.AType × List Firth.Elaborator.StackEffect.AType)) do
    expectEqual s!"{name} typing" (Elaborate.gammaTyping.primitive name)
      (some { rowVariables := ["ρ"], input := over input, output := over output })
    let usages (types : List Firth.Elaborator.StackEffect.AType) : List Firth.Elaborator.Usage :=
      List.replicate types.length .many ++ [.linear]
    expectEqual s!"{name} erasure" (Elaborate.gammaErasure.primitive name)
      (some { input := usages input, output := usages output })
  let mixedUsages := ": greet ( forall ρ; ρ w:World^linear name:Text -- ρ w:World^linear ok:Bool )\n  locals { w name } { w \"hi\" prim io.write-out name \"x\" prim io.write-file } ;"
  match elaboratePipeline pipelineContext mixedUsages agentConfig with
  | .success _ => pure ()
  | .failure envelopes => fail s!"mixed usages: refused: {envelopes.map encode}"
  let reversed (name : String) :=
    (Elaborate.gammaErasure.primitive name).map fun signature =>
      { signature with input := signature.input.reverse, output := signature.output.reverse }
  let bottomFirst : Firth.Elaborator.EffectEnv := { primitive := reversed }
  match elaboratePipeline pipelineContext mixedUsages { agentConfig with erasureEnv := bottomFirst } with
  | .success _ => fail "mixed usages: the planted signatures, bottom first, were not caught"
  | .failure _ => pure ()
  -- What the checker says about the likeliest mistakes: a branch that leaves
  -- the text of an unfinished read, and operands above the `World` in the
  -- wrong place. Every output of `prim io.read-line` is told apart by type.
  for (body, message) in [
      ("prim io.read-line [ prim io.write-out ] [ ] if",
        "The true branch takes the Text output of `prim io.read-line` and the World^linear output of `prim io.read-line` from below the `if` and leaves the result of `prim io.write-out`; the false branch leaves nothing."),
      ("\"x\" swap prim io.write-out",
        "`io.write-out` in `g` is given a linear value for an input that it may copy or drop.")] do
    match elaboratePipeline pipelineContext s!": g ( w:World^linear -- w:World^linear ) {body} ;" agentConfig with
    | .success _ => fail s!"{body}: accepted"
    | .failure envelopes =>
        unless envelopes.any (fun envelope => ((encode envelope).splitOn message).length > 1) do
          fail s!"{body}: expected {message}, got {envelopes.map encode}"
  -- A text in the World's place is reported at the call that gets it, not at
  -- a later right one, with both stacks. Columns counted by hand.
  let plainWorld := "Write `World^linear` in the word's stack effect where it has a `World` without `^linear`, as in `w:World^linear`, before and after the `--`. A type with no usage is"
  match elaboratePipeline pipelineContext ": g ( w:World^linear -- w:World^linear ) ;" agentConfig with
  | .success _ => pure ()
  | .failure envelopes => fail s!"the World hint, followed: {envelopes.map encode}"
  let twoTexts := "`prim io.write-out` in `g` takes World^linear, Text, bottom to top, but here it gets"
  for (source, column, message) in [
      (": g ( w:World^linear -- w:World^linear ) prim io.read-all dup prim io.write-out prim io.write-out ;", 63, twoTexts),
      (": g ( w:World^linear -- w:World^linear ) \"a\" \"b\" prim io.write-out prim io.write-out ;", 50, twoTexts),
      (": f ( forall ρ; ρ w:World^linear t:Text -- ρ w:World^linear ) prim io.write-out ; : g ( w:World^linear -- w:World^linear ) \"a\" dup f f ;", 132, "`f` in `g` takes "),
      -- Nothing earlier is wrong, so the call erasure refuses is the one.
      (": g ( w:World^linear -- w:World^linear ) \"a\" swap prim io.write-out ;", 51, "an `io` primitive takes the `World` from below its other inputs"),
      -- Inside a branch, where the read's text is still below.
      (": g ( w:World^linear -- w:World^linear ) prim io.read-line [ \"x\" prim io.write-out prim io.write-out ] [ drop ] if ;", 66, twoTexts),
      -- The `World`s match, and the mismatch is another value's
      -- (CodeRabbit on #283, and one with a linear quotation).
      (": g ( spare:World w:World^linear n:Int -- spare:World w:World^linear n:Int^linear ) ;", 5, "leaves World World^linear Int, and one of these must be used exactly once"),
      (": g ( spare:World w:World^linear f:[ x:Int -- x:Int ] -- spare:World w:World^linear f:[ x:Int -- x:Int ]^linear ) ;", 5, "leaves World World^linear [ Int -- Int ], and one of these must be used exactly once"),
      -- Only the declaration is at fault, in either direction.
      (": g ( w:World -- w:World^linear ) ;", 5, "`g` declares that it leaves World^linear but its body leaves World, and one of these must be used exactly once where the other may be copied and dropped."),
      (": g ( w:World -- w:World^linear ) ;", 5, plainWorld),
      (": g ( w:World^linear -- w:World ) ;", 5, "`g` declares that it leaves World but its body leaves World^linear, and one of these must be used exactly once where the other may be copied and dropped."),
      (": g ( w:World^linear -- w:World ) ;", 5, plainWorld),
      -- `World` alone is `^many`.
      (": g ( w:World -- w:World ) \"a\" prim io.write-out ;", 32, "Write `World^linear` in the word's stack effect")] do
    match elaboratePipeline pipelineContext source agentConfig with
    | .success _ => fail s!"{source}: accepted"
    | .failure envelopes =>
        let place := "\"range\":{\"start\":{\"line\":1,\"column\":" ++ toString column ++ "}"
        unless envelopes.any (fun envelope => ((encode envelope).splitOn message).length > 1 &&
            ((encode envelope).splitOn place).length > 1) do
          fail s!"{source}: expected {message} at column {column}, got {envelopes.map encode}"

private def runMessageTests : IO Unit := do
  runSyntaxMessageTests
  runQuotationMessageTests
  runUndecidedEditTests
  runGenericMessageTests
  runGenericExpectedTest
  runHiddenWordTest

def runElaboratorDiagnosticTests : IO Unit := do
  let parseError : ParseError := {
    code := "firth.syntax.unterminated-string"
    primary := span 2 3 7
    expected := some "closing quote"
    actual := some "end of input"
    cause := .delimiter }
  let parserJson := encodeParseError (context "parser-1") parseError
  expectValidCode "parser adapter" "firth.syntax.unterminated-string" parserJson
  if parserJson.contains "\"cause\":{\"kind\":\"delimiter\"" &&
      parserJson.contains "\"proposed_fixes\":[{\"fix_id\":\"fix-1\"" &&
      parserJson.contains "\"related\":[{\"relation\":\"origin\"" then pure ()
  else fail "parser adapter omitted cause, fix, or related information"

  let erasureJson := encodeErasureError (context "erasure-1")
    (.linearUnused "handle" (span 3 1 7))
  expectValidCode "erasure adapter" "firth.linearity.unconsumed-resource" erasureJson
  if erasureJson.contains "\"message_params\":{\"hint\":" && erasureJson.contains "\"name\":\"handle\"" then pure ()
  else fail "erasure adapter omitted the local name"

  let warningJson := encodeErasureWarning (context "warning-1") {
    code := "LOCAL_DEPTH", span := span 3 2 4 }
  expectValidCode "erasure warning adapter" "firth.elaboration.local-depth" warningJson
  if warningJson.contains "\"severity\":\"warning\"" then pure ()
  else fail "erasure warning adapter did not preserve warning severity"

  let intStack : Firth.Elaborator.StackEffect.AStack :=
    .snoc .empty (.con "Int" [] .many)
  let stackDiagnostic : Firth.Elaborator.StackEffect.Diagnostic := {
    code := "firth.type.stack-mismatch"
    primary := span 4 2 5
    state := intStack
    expected := some (.snoc .empty (.con "Bool" [] .many))
    actual := some (.snoc .empty (.con "Int" [] .many)) }
  let stackJson := encodeStackEffectDiagnostic (context "stack-1") stackDiagnostic
  expectValidCode "stack-effect adapter" "firth.type.stack-mismatch" stackJson
  expectCauseState "stack-effect adapter pre-atom state" stackJson intStack
  if stackJson.contains "\"expected_stack\":{\"encoding\":\"opaque\",\"value\":" &&
      stackJson.contains "\"actual_stack\":{\"encoding\":\"opaque\",\"value\":" then pure ()
  else fail "stack-effect adapter omitted expected or actual state"

  let hole : Firth.Elaborator.StackEffect.TypedHole := {
    span := span 5 6 7
    state := .snoc (.row (.rigid "rho")) (.con "Int" [] .many) }
  let holeJson := encodeTypedHole (context "hole-1") "h-1" hole
  match validate holeJson with
  | .ok envelope => expectEqual "typed-hole adapter kind" envelope.payloadKind "typed_hole"
  | .error error => fail s!"typed-hole adapter invalid: {error.code}"

  let inferredHoleInput : Firth.Elaborator.StackEffect.AStack :=
    .row (.rigid "rho")
  let inferredHoleProgram : Firth.Elaborator.KernelProgram := [{
    span := span 5 1 2
    atom := .lit (.int 7) }]
  match Firth.Elaborator.StackEffect.typedHole
      { literal := Firth.Elaborator.StackEffect.defaultLiteralType }
      inferredHoleInput inferredHoleProgram (span 5 3 3) with
  | .ok inferredHole =>
      let inferredHoleJson := encodeTypedHole (context "inferred-hole-1")
        "h-inferred" inferredHole
      match validate inferredHoleJson with
      | .ok envelope =>
          expectEqual "inferred typed-hole adapter kind" envelope.payloadKind "typed_hole"
      | .error error => fail s!"inferred typed-hole adapter invalid: {error.code}"
  | .error error => fail s!"typed-hole inference failed: {repr error}"

  expectSortedFirst "diagnostic source sorting" "source-a"
    (parserEnvelope (contextWithSource "source-z" "z.fth") parseError)
    (parserEnvelope (contextWithSource "source-a" "a.fth") parseError)
  expectSortedFirst "diagnostic start sorting" "start-a"
    (parserEnvelope (context "start-z") { parseError with primary := span 9 1 2 })
    (parserEnvelope (context "start-a") { parseError with primary := span 1 1 2 })
  expectSortedFirst "diagnostic end sorting" "end-a"
    (parserEnvelope (context "end-z") { parseError with primary := span 1 1 4 })
    (parserEnvelope (context "end-a") { parseError with primary := span 1 1 2 })
  expectSortedFirst "diagnostic code sorting" "code-a"
    (parserEnvelope (context "code-z") { parseError with code := "firth.syntax.z" })
    (parserEnvelope (context "code-a") { parseError with code := "firth.syntax.a" })
  expectSortedFirst "diagnostic payload sorting" "payload-a"
    (parserEnvelope (context "payload-z") parseError)
    (parserEnvelope (context "payload-a") parseError)

  match parse "\"unterminated" with
  | .success _ => fail "parser integration fixture unexpectedly succeeded"
  | .failure (error :: _) =>
      expectValidCode "parser path emission" error.code
        (encodeParseError (context "parser-path") error)
  | .failure [] => fail "parser integration fixture produced no diagnostic"

  match parse ": unbound ( a:Int^many -- ) locals { a } { missing } ;" with
  | .success { declarations := [.word word], .. } =>
      match erase {} word.effect word.body with
      | .ok _ => fail "erasure integration fixture unexpectedly succeeded"
      | .error error =>
          let emitted := encodeErasureError (context "erasure-path") error
          match validate emitted with
          | .ok _ => pure ()
          | .error validation => fail s!"erasure path emitted invalid JSON: {validation.code}"
  | .success _ => fail "erasure integration fixture parsed the wrong declaration shape"
  | .failure errors => fail s!"erasure integration fixture did not parse: {repr errors}"

  match parse ": deep ( a:Int^many b:Int^many c:Int^many d:Int^many e:Int^many -- ) locals { a b c d e } { } ;" with
  | .success { declarations := [.word word], .. } =>
      match erase {} word.effect word.body with
      | .error error => fail s!"erasure warning fixture failed: {repr error}"
      | .ok result =>
          match warningByCode "LOCAL_DEPTH" result.warnings with
          | none => fail "erasure warning path produced no LOCAL_DEPTH warning"
          | some warning =>
              expectValidCode "erasure warning path emission" "firth.elaboration.local-depth"
                (encodeErasureWarning (context "erasure-warning-path") warning)
  | .success _ => fail "erasure warning fixture parsed the wrong declaration shape"
  | .failure errors => fail s!"erasure warning fixture did not parse: {repr errors}"

  let seed : Firth.Elaborator.LocatedKernel := {
    span := span 6 1 5
    atom := .prim (.named "seed") }
  let missing : Firth.Elaborator.LocatedKernel := {
    span := span 6 6 13
    atom := .word "missing" }
  let seedScheme : Firth.Elaborator.StackEffect.Scheme := {
    rowVariables := []
    input := .empty
    output := intStack }
  let stackEnv : Firth.Elaborator.StackEffect.Env := {
    primitive := fun name => if name == "seed" then some seedScheme else none }
  match Firth.Elaborator.StackEffect.infer stackEnv [seed, missing] with
  | .ok _ => fail "stack-effect integration fixture unexpectedly succeeded"
  | .error diagnostic =>
      let emitted := encodeStackEffectDiagnostic (context "stack-path") diagnostic
      expectValidCode "stack-effect path emission" diagnostic.code emitted
      expectCauseState "stack-effect path pre-atom state" emitted intStack

  let pipelineContext := contextWithSource "pipeline-1" "main.fth"
  match elaboratePipeline pipelineContext ": id ( -- ) ;" with
  | .success program =>
      match program.words with
      | [word] => expectEqual "pipeline success word" word.name "id"
      | _ => fail "pipeline success returned the wrong word count"
  | .failure _ => fail "pipeline success returned diagnostics"

  match elaboratePipeline pipelineContext ":" with
  | .failure [envelope] =>
      expectValidCode "pipeline parser path" "firth.syntax.unexpected-eof" (encode envelope)
      match envelope.body with
      | .diagnostic diagnostic =>
          expectEqual "pipeline parser source" diagnostic.location.source (.path "main.fth")
          expectEqual "pipeline parser line" diagnostic.location.range.start.line 1
      | _ => fail "pipeline parser result was not a diagnostic payload"
  | _ => fail "pipeline parser result was not singular"

  -- An unknown word reference carries the normative resolver code; only a
  -- primitive the environment does not declare is an unresolved effect.
  match elaboratePipeline pipelineContext ": bad ( -- ) missing ;" with
  | .failure [envelope] =>
      expectValidCode "pipeline name-resolution path" "firth.name.unresolved" (encode envelope)
  | _ => fail "pipeline name-resolution result was not singular"

  match elaboratePipeline pipelineContext ": bad ( -- ) prim nope ;" with
  | .failure [envelope] =>
      expectValidCode "pipeline erasure path" "firth.name.unresolved-effect" (encode envelope)
  | _ => fail "pipeline erasure result was not singular"

  match elaboratePipeline pipelineContext ": bad ( -- ) 1 ;" with
  | .failure [envelope] =>
      expectValidCode "pipeline stack-effect path"
        "firth.type.declared-effect-mismatch" (encode envelope)
      -- The message names the word and both whole stacks, and the hint says
      -- how many values are left over, so an author can repair it unaided.
      let emitted := encode envelope
      if emitted.contains "declares that it leaves (empty) but its body leaves Int" &&
          emitted.contains "1 extra value on top (Int)" &&
          emitted.contains "\"word\":\"bad\"" then pure ()
      else fail s!"pipeline stack-effect message was not explanatory: {emitted}"
  | _ => fail "pipeline stack-effect result was not singular"

  -- A linear local used in an inner block and again after it: the report
  -- says it is used twice and where first (todo.linear-local-reused-across-blocks).
  match elaboratePipeline pipelineContext ": f (forall ρ; ρ w:World^linear -- ρ w:World^linear w2:World^linear)\n  locals { w } { 1 locals { k } { w } w } ;" with
  | .failure [envelope] =>
      let emitted := encode envelope
      unless (emitted.splitOn "firth.linearity.copy").length > 1 &&
          (emitted.splitOn "The linear local `w` is used more than once: first at line 2, column 35, and again here.").length > 1 do
        fail s!"linear local across blocks: expected a copy report naming the first use: {emitted}"
  | _ => fail "linear local across blocks: expected one diagnostic"

  -- Where the extra values are when a body leaves more than it declares
  -- (todo.declared-effect-extra-position). The hint says "on top" only when
  -- the declared values are the bottom of what is left and not also the
  -- top; "under" only the other way round; and no place when the types
  -- allow either. A run of one type can lend its extra value from anywhere
  -- in the run, so the second pool's elevator `main` (`tm` pushed twice,
  -- the first case) has its extra `Seq Int` under the declared values.
  let extraCases : List (String × String × String) := [
    ("extra under the declared values",
      ": main\n  (forall ρ; ρ a:Seq Int^many -- ρ r:Seq Int^many n:Int^many m:Int^many)\n  locals { a } { a a 1 2 };",
      "The top 2 values match the top of the declared output, and under them the body leaves 1 extra value: 1 of the 2 Seq Int values, values 3 to 4 from the top. Where more values of one type are in a row than declared, the types do not tell which of them is extra. Find the value the word should not leave and consume it before the end of the word, or declare it in the signature's output."),
    ("extra Int among two on top",
      ": main ( -- b:Bool n:Int ) true 1 2 ;",
      "The body leaves 1 extra value: 1 of the 2 Int values, values 1 to 2 from the top. Where more values of one type are in a row than declared, the types do not tell which of them is extra."),
    ("extra Int among two under the top",
      ": main ( -- n:Int b:Bool ) 1 2 true ;",
      "The top value matches the top of the declared output, and under it the body leaves 1 extra value: 1 of the 2 Int values, values 2 to 3 from the top. Where more values of one type are in a row than declared, the types do not tell which of them is extra."),
    ("extra under the declared value",
      ": main ( -- n:Int ) true 1 ;",
      "The top value matches the declared output, and under it the body leaves 1 extra value (Bool), the second value from the top. Push it only where needed, or consume it before the values the word leaves are pushed, or declare it in the signature's output, under the others."),
    ("extra runs both whole and partial",
      ": main ( -- n:Int ) true 1 2 ;",
      "The body leaves 2 extra values: 1 of the 2 Int values, values 1 to 2 from the top and the third value from the top (Bool). Where more values of one type are in a row than declared, the types do not tell which of them is extra."),
    ("extra on top",
      ": main ( -- b:Bool n:Int ) true 1 false ;",
      "The body leaves 1 extra value on top (Bool). Consume or `drop` it before the end of the word, or declare it in the signature's output."),
    ("two extra on top",
      ": main ( -- n:Int b:Bool ) 1 true 2 3 ;",
      "The body leaves 2 extra values on top (Int Int)."),
    ("extra of the declared type",
      ": main ( -- n:Int m:Int ) 1 2 3 ;",
      "The body leaves 1 value more than declared (Int), and the types do not tell which one is extra. Find the value the word should not leave and consume it before the end of the word, or declare it in the signature's output."),
    ("extra fitting more than one way",
      ": main ( -- b:Bool n:Int ) true 1 true 1 ;",
      "The body leaves 2 values more than declared, and the types do not tell which ones are extra."),
    ("extra between the declared values",
      ": main ( -- n:Int b:Bool m:Int ) 1 true false 2 ;",
      "The body leaves 1 extra value: 1 of the 2 Bool values, values 2 to 3 from the top. Where more values of one type are in a row than declared, the types do not tell which of them is extra."),
    ("extra runs next to each other",
      ": main ( -- b:Bool ) 1 [ ] true 2 3 ;",
      "The body leaves 4 extra values among the values the signature declares: values 1 to 2 from the top (Int Int) and values 4 to 5 from the top (Int [ .. -- .. ])."),
    ("extra values whose types also differ",
      ": main ( -- b:Bool n:Int ) 1 2 3 ;",
      "The body leaves 1 value more than declared, and the declared values are not among them in order, so some types differ too.")]
  -- Every case is run before failing, so a wrong hint names each case it breaks.
  let mut extraFailures : List String := []
  for (label, source, hint) in extraCases do
    match elaboratePipeline pipelineContext source with
    | .failure [envelope] =>
        let emitted := encode envelope
        unless (emitted.splitOn "firth.type.declared-effect-mismatch").length > 1 && (emitted.splitOn hint).length > 1 do
          extraFailures := extraFailures ++ [s!"{label}: expected the hint {hint}: {emitted}"]
        -- No hint but the on-top one says "on top".
        if !hint.startsWith "The body leaves 1 extra value on top" && !hint.startsWith "The body leaves 2 extra values on top" &&
            (emitted.splitOn "on top").length > 1 then
          extraFailures := extraFailures ++ [s!"{label}: the hint claims the extra values are on top: {emitted}"]
    | _ => extraFailures := extraFailures ++ [s!"{label}: expected one diagnostic"]
  unless extraFailures.isEmpty do
    fail ("\n".intercalate extraFailures)

  match elaboratePipeline pipelineContext ": bad ( -- ) missing ;" with
  | .failure [envelope] =>
      if (encode envelope).contains "`missing` is not a defined word" then pure ()
      else fail "pipeline name-resolution message did not name the word"
  | _ => fail "pipeline name-resolution result was not singular"

  -- A stack-effect name used as a variable, the mistake that stopped every
  -- attempt of a weaker model in the authoring eval: the hint says effect
  -- names are not variables and shows the `locals` block that binds the
  -- inputs, in declared order.
  let effectSource := ": second (forall ρ; ρ xs:Seq Int^many n:Int^many -- ρ r:Int^many)\n  xs 1 prim seq-int.at n prim + ;"
  match elaboratePipeline pipelineContext effectSource with
  | .failure [envelope] =>
      let emitted := encode envelope
      expectValidCode "effect-name path" "firth.name.unresolved" emitted
      if emitted.contains "`xs` is a name in the word's stack effect" &&
          emitted.contains "they are not variables" &&
          emitted.contains "`locals { xs n } { ... }`" &&
          emitted.contains "the last name from the top" then pure ()
      else fail s!"an effect input used as a variable did not point to locals: {emitted}"
  | _ => fail "effect-name result was not singular"

  match elaboratePipeline pipelineContext ": double (forall ρ; ρ n:Int^many -- ρ r:Int^many) 2 prim * r ;" with
  | .failure [envelope] =>
      let emitted := encode envelope
      if emitted.contains "`r` names an output in the word's stack effect" &&
          emitted.contains "leave the result on the stack" &&
          emitted.contains "`locals { n } { ... }`" then pure ()
      else fail s!"an effect output used as a variable was not explained: {emitted}"
  | _ => fail "effect-output result was not singular"

  -- A stack effect may repeat a label, but `locals` refuses a repeated name,
  -- so the hint numbers the repeats. The suggested block is checked by the
  -- real checker, which refused the unnumbered `locals { n n }` it used to
  -- suggest with `firth.name.duplicate-local`.
  let agentConfig : Firth.Elaborator.PipelineConfig :=
    { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }
  let repeated := "(forall ρ; ρ n:Int^many n:Int^many -- ρ r:Int^many)"
  match elaboratePipeline pipelineContext s!": pair {repeated} n n prim + ;" agentConfig with
  | .failure [envelope] =>
      let emitted := encode envelope
      if emitted.contains "`locals { n n2 } { ... }`" &&
          emitted.contains "the repeats are numbered" then pure ()
      else fail s!"a repeated effect name got a duplicate-binder hint: {emitted}"
  | _ => fail "repeated-effect-name result was not singular"

  runLocalsOrderTests
  runInnerReachTests
  runIfInPlaceTests
  match elaboratePipeline pipelineContext
      s!": pair {repeated} locals \{ n n2 } \{ n n2 prim + } ;" agentConfig with
  | .success _ => pure ()
  | .failure diagnostics =>
      fail s!"the suggested locals block does not check: {diagnostics.map encode}"
  match elaboratePipeline pipelineContext
      s!": pair {repeated} locals \{ n n } \{ n n prim + } ;" agentConfig with
  | .failure [envelope] => expectValidCode "duplicate local" "firth.name.duplicate-local" (encode envelope)
  | _ => fail "a repeated local name was accepted"
  expectEqual "binders keep distinct names" (Firth.Elaborator.localBinders ["xs", "n"]) ["xs", "n"]
  expectEqual "binders skip a name an input uses" (Firth.Elaborator.localBinders ["n", "n", "n2"]) ["n", "n3", "n2"]
  expectEqual "binders number every repeat" (Firth.Elaborator.localBinders ["a", "a", "a"]) ["a", "a2", "a3"]

  -- An `if` inside `locals` whose branches change the stack depth by
  -- different amounts, with a local used after it. Erasure loses track of
  -- the stack at the `if` and used to report the later use of `x` as an
  -- untracked local, with a hint saying such quotations are fine. The real
  -- error is the branch mismatch, reported at the `if` with both branches.
  let branchSource := ": keep-positive (forall ρ; ρ x:Int^many -- ρ r:Int^many)\n  locals { x } { 0 x prim < [ x ] [ ] if x prim + } ;"
  match elaboratePipeline pipelineContext branchSource agentConfig with
  | .failure [envelope] =>
      let emitted := encode envelope
      expectValidCode "branch shape" "firth.type.branch-mismatch" emitted
      if emitted.contains "The two branches of the `if` in `keep-positive` whose true branch is `[ x ]` leave different numbers of values. The true branch leaves `x`; the false branch leaves nothing." &&
          emitted.contains "`x` is left by the true branch alone. If nothing is meant to use it, the mistake is where it is pushed" &&
          emitted.contains "\"start\":{\"line\":2,\"column\":39}" &&
          !emitted.contains "untracked" && !emitted.contains "are fine" then pure ()
      else fail s!"an if with branches of different depths was not reported at the if: {emitted}"
  | _ => fail "branch-shape result was not singular"
  -- The same mistake inside a quotation that is then called: the quotation's
  -- effect is unknown because of the inner `if`, and the report still points
  -- at that `if`, not at the `call` that runs it.
  let nestedSource := ": keep-positive (forall ρ; ρ x:Int^many -- ρ r:Int^many)\n  locals { x } { [ true [ 1 ] [ ] if ] call x prim + } ;"
  match elaboratePipeline pipelineContext nestedSource agentConfig with
  | .failure [envelope] =>
      let emitted := encode envelope
      expectValidCode "nested branch shape" "firth.type.branch-mismatch" emitted
      if emitted.contains "\"start\":{\"line\":2,\"column\":35}" && !emitted.contains "untracked" then pure ()
      else fail s!"an if with branches of different depths inside a called quotation was not reported at the if: {emitted}"
  | _ => fail "nested branch-shape result was not singular"
  -- The mismatched `if` two and three levels down, inside a branch of an
  -- outer `if` whose own branches have unknown effects because of it. The
  -- report is at the innermost mismatched `if`, whatever the nesting.
  let expectInnerIf (label source : String) (line column : Nat) : IO Unit := do
    match elaboratePipeline pipelineContext source agentConfig with
    | .failure [envelope] =>
        let emitted := encode envelope
        expectValidCode label "firth.type.branch-mismatch" emitted
        unless emitted.contains s!"\"start\":\{\"line\":{line},\"column\":{column}}" &&
            !emitted.contains "untracked" do
          fail s!"{label}: not reported at the innermost if: {emitted}"
    | _ => fail s!"{label}: result was not singular"
  expectInnerIf "two levels"
    ": g (forall ρ; ρ x:Int^many -- ρ r:Int^many)\n  locals { x } {\n    0 x prim <\n    [ 1 x prim < [ x ] [ ] if ]\n    [ 0 ]\n    if\n    x prim + } ;"
    4 28
  -- Bound to a local first, then called: the mismatch is still found at the
  -- inner `if`, since erasure refuses the `if` itself, wherever it sits.
  expectInnerIf "bound to a local"
    ": g (forall ρ; ρ x:Int^many -- ρ r:Int^many)\n  locals { x } {\n    [ true [ 1 ] [ ] if ] locals { q } { q call } x } ;"
    3 22
  -- Outside `locals` too, with the same message. The type checker reported
  -- this one too, but inside a quotation its report was an occurs check.
  expectInnerIf "outside locals"
    ": g (forall ρ; ρ -- ρ r:Int^many)\n  0 1 prim < [ 1 ] [ ] if ;"
    2 24
  expectInnerIf "outside locals, in a quotation"
    ": g (forall ρ; ρ -- ρ r:Int^many)\n  [ 0 1 prim < [ 1 ] [ ] if ] call ;"
    2 26
  -- Branches bound to locals keep their exact effects, so the `if` is
  -- refused before the later use of `x` could report an untracked local.
  expectInnerIf "branches from locals"
    ": g (forall ρ; ρ -- ρ r:Int^many)\n  [ 1 ] [ ] 5 locals { t f x } { true t f if x prim + } ;"
    2 43
  expectInnerIf "three levels"
    ": g (forall ρ; ρ x:Int^many -- ρ r:Int^many)\n  locals { x } {\n    0 x prim <\n    [ 1 x prim < [ 2 x prim < [ x ] [ ] if ] [ 0 ] if ]\n    [ 0 ]\n    if\n    x prim + } ;"
    4 41

  -- Branch mismatches as the authoring eval met them. Each report must name
  -- the operation or the values responsible, from the source as written,
  -- and say which `if` it means. `branchReport` holds those checks, and the
  -- reports the eval recorded before this change must fail them.
  let branchReport (label source : String) (needles : List String) : IO Unit := do
    -- The answers copied here may have errors in other words too; the
    -- first in the source is the one under test.
    match reportsWithCode (elaboratePipeline pipelineContext source agentConfig) "firth.type.branch-mismatch" with
    | envelope :: _ =>
        let emitted := encode envelope
        expectValidCode label "firth.type.branch-mismatch" emitted
        for needle in needles do
          unless emitted.contains needle do
            fail s!"{label}: the report does not say {needle}: {emitted}"
    | [] => fail s!"{label}: expected a branch-mismatch diagnostic"
  let needlesMissing (report : String) (needles : List String) : Bool :=
    needles.any (!report.contains ·)
  -- longest-run (eval/s7/runs/2026-09-28-haiku-cec3707/haiku-firth-2,
  -- answer 1): the loop is called with one argument too few, so the false
  -- branch takes a value from below the `if`. The report names the call and
  -- the inputs it takes, and what the branch pushed for it.
  let longestRun := [
    "In the false branch of the `if` in `main` whose true branch is `[ 0 ]`, `longest-run-loop` needs 5 values (prev:Int, curr-run:Int, max-run:Int, idx:Int, xs:Seq Int), but the branch has pushed only 4 values before it (the result of `prim seq-int.at`, `1`, `1` and `xs`)",
    "where there is none: everything the word was given is bound to locals or already used",
    "Make the branch push, just before `longest-run-loop`, exactly the values it takes, in this order: prev:Int, curr-run:Int, max-run:Int, idx:Int, xs:Seq Int. The branch already pushes the result of `prim seq-int.at`, `1`, `1` and `xs`: keep each in its place where it is one of these and replace it where it is not, and push the other one in its place"]
  branchReport "longest-run" ": main\n  (forall ρ; ρ xs:Seq Int^many -- ρ length:Int^many)\n  locals { xs } {\n    xs prim seq-int.len 0 prim =\n    [ 0 ]\n    [ xs 0 prim seq-int.at 1 1 xs longest-run-loop ] if\n  };\n\n: longest-run-loop\n  (forall ρ; ρ prev:Int^many curr-run:Int^many max-run:Int^many idx:Int^many xs:Seq Int^many -- ρ result:Int^many)\n  locals { prev curr-run max-run idx xs } {\n    idx xs prim seq-int.len prim =\n    [ max-run curr-run prim < [ curr-run ] [ max-run ] if ]\n    [\n      xs idx prim seq-int.at dup prev prim =\n      [ curr-run 1 prim + ] [ 1 swap ] if\n      idx 1 prim +\n      xs\n      longest-run-loop\n    ]\n    if\n  };" longestRun
  -- keep-positive (the same run, answer 1): the false branch pushes the
  -- sequence on top of the element it means to append, so it takes a Seq Int
  -- where there is an Int. Both answers are copied verbatim. The report says
  -- what `prim seq-int.push` takes and what it gets, in order.
  let keepPositive := [
    "In the false branch of the `if` in `keep-positive-loop` whose true branch is `[ drop result ]`, `prim seq-int.push` takes 2 values (Seq Int, Int, bottom to top). It gets, bottom to top, the result of `prim seq-int.at` from below the `if` and `result`.",
    "Check that it gets the values it should, in its order"]
  branchReport "keep-positive" ": main\n  (forall ρ; ρ xs:Seq Int^many -- ρ positives:Seq Int^many)\n  locals { xs } { prim seq-int.empty 0 xs keep-positive-loop };\n\n: keep-positive-loop\n  (forall ρ; ρ result:Seq Int^many idx:Int^many xs:Seq Int^many -- ρ final:Seq Int^many)\n  locals { result idx xs } {\n    idx xs prim seq-int.len prim =\n    [ result ]\n    [\n      xs idx prim seq-int.at dup 0 prim <\n      [ drop result ]\n      [ result prim seq-int.push ] if\n      idx 1 prim +\n      xs\n      keep-positive-loop\n    ]\n    if\n  };" keepPositive
  -- The same depth, different types.
  let differentTypes := [
    "the true branch leaves ρ Int and the false branch leaves ρ Bool",
    "the top value is Int after the true branch and Bool after the false branch"]
  branchReport "different types" ": g (forall ρ; ρ -- ρ r:Int^many)\n  0 1 prim < [ 1 ] [ true ] if ;" differentTypes
  -- The two quotations on top read the same (`[ .. Int -- .. Int ]`) and
  -- differ only in the row the checker has yet to solve, so the report is
  -- about the value under them. Compared as they are (`==`, the planted
  -- bug), it would say that the top value is that type after one branch and
  -- the same type after the other.
  branchReport "same quotation, different value" ": g (forall ρ; ρ -- ρ)\n  0 1 prim < [ 1 [ 5 prim + ] ] [ true [ 5 prim + ] ] if drop drop ;" [
    "Both leave 2 values, but the second value from the top is Int after the true branch and Bool after the false branch."]
  -- Two values too many: the report names both, and where they are left.
  let twoExtra := ["The true branch leaves 3 values, bottom to top: `1`, `2` and `3`; the false branch leaves `4`.",
    "The true branch leaves 2 values more than the false branch: `1` and `2` are left below `3`."]
  branchReport "two extra" ": g (forall ρ; ρ -- ρ r:Int^many)\n  0 1 prim < [ 1 2 3 ] [ 4 ] if ;" twoExtra
  -- A branch, or the `if` itself, reaching for a local as if it were on the
  -- stack, or below everything the word was given: the commonest mistake in
  -- the authoring eval. Evening out the branches with a `drop` or a push only
  -- moves it, so the report must not suggest either, and the edit it does
  -- suggest must make the program check. Each case also carries the edit the
  -- earlier report suggested, which must still be refused: that is the
  -- planted wrong suggestion. The answers are copied verbatim from
  -- eval/s7/runs (and `p q` from 2026-09-27-plus-only/haiku-firth,
  -- solutions-1.json, task `and`).
  let noEvening (label : String) (source : String) : IO Unit := do
    -- No report, in any word, suggests it.
    match elaboratePipeline pipelineContext source agentConfig with
    | .failure envelopes =>
        for envelope in envelopes do
          let emitted := encode envelope
          if emitted.contains "either add `drop" || emitted.contains "push 1 value more" then
            fail s!"{label}: the report still suggests evening out the branches: {emitted}"
    | .success _ => fail s!"{label}: the program was accepted"
  let checks (label source : String) (expected : Bool) : IO Unit :=
    match elaboratePipeline pipelineContext source agentConfig with
    | .success _ => unless expected do fail s!"{label}: the program was accepted"
    | .failure _ => if expected then fail s!"{label}: the program was refused" else pure ()
  let fixtures : List (String × String × List String × String × String) := [
    ("p q", ": main\n  (forall ρ; ρ p:Bool^many q:Bool^many -- ρ r:Bool^many)\n  locals { p q } { [ q ] [ drop false ] if };",
      ["looked for where the local `p` would be, but a local is not a value on the stack",
        "Write the condition just before the two quotations"],
      -- The suggested edit: the condition written before the quotations, and
      -- the local used by name instead of taken with `drop`.
      ": main\n  (forall ρ; ρ p:Bool^many q:Bool^many -- ρ r:Bool^many)\n  locals { p q } { p [ q ] [ false ] if };",
      -- The earlier suggestion: a `drop` to even out the branches.
      ": main\n  (forall ρ; ρ p:Bool^many q:Bool^many -- ρ r:Bool^many)\n  locals { p q } { [ q drop ] [ drop false ] if };"),
    ("lcm (2026-09-27-hard/haiku-firth-2, answer 1)", ": lcm\n  (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)\n  locals { a b } {\n    a b gcd\n    a b prim *\n    swap\n    prim -\n    0 prim =\n    [\n      a b prim *\n    ]\n    [\n      a b prim * swap prim -\n    ]\n    if\n  };\n\n: gcd\n  (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)\n  locals { a b } {\n    b 0 prim =\n    [ a ]\n    [\n      a b prim =\n      [ b ]\n      [\n        b a b prim - gcd\n      ]\n      if\n    ]\n    if\n  };",
      ["In the false branch of the `if` in `lcm` whose true branch is `[ a b prim * ]`, `swap` needs 2 values, but the branch has pushed only 1 value before it (the result of `prim *`).",
        "Remove it, or push the values it should work on first."],
      -- The value the false branch reaches for, computed inside it.
      ": lcm\n  (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)\n  locals { a b } {\n    a b gcd\n    a b prim *\n    swap\n    prim -\n    0 prim =\n    [\n      a b prim *\n    ]\n    [\n      a b prim * a b gcd prim -\n    ]\n    if\n  };\n\n: gcd\n  (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)\n  locals { a b } {\n    b 0 prim =\n    [ a ]\n    [\n      a b prim =\n      [ b ]\n      [\n        b a b prim - gcd\n      ]\n      if\n    ]\n    if\n  };",
      ": lcm\n  (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)\n  locals { a b } {\n    a b gcd\n    a b prim *\n    swap\n    prim -\n    0 prim =\n    [\n      a b prim * drop\n    ]\n    [\n      a b prim * swap prim -\n    ]\n    if\n  };\n\n: gcd\n  (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)\n  locals { a b } {\n    b 0 prim =\n    [ a ]\n    [\n      a b prim =\n      [ b ]\n      [\n        b a b prim - gcd\n      ]\n      if\n    ]\n    if\n  };"),
    ("digit-sum (2026-09-27-hard/haiku-firth-2, answer 2)", ": digit-sum-loop\n  (forall ρ; ρ s:Int^many n:Int^many -- ρ r:Int^many)\n  locals { s n } {\n    n 0 prim =\n    [\n      s\n    ]\n    [\n      n 10 prim -\n      0 prim =\n      [\n        s n prim +\n      ]\n      [\n        s n prim - prim +\n        n 10 prim -\n        digit-sum-loop\n      ]\n      if\n    ]\n    if\n  };\n\n: main\n  (forall ρ; ρ n:Int^many -- ρ r:Int^many)\n  locals { n } {\n    0 n digit-sum-loop\n  };",
      ["In the false branch of the `if` in `digit-sum-loop` whose true branch is `[ s n prim + ]`, `prim +` needs 2 values (Int, Int), but the branch has pushed only 1 value before it (the result of `prim -`).",
        "If `prim +` should not be in this branch, remove it."],
      -- The operation that takes it, removed.
      ": digit-sum-loop\n  (forall ρ; ρ s:Int^many n:Int^many -- ρ r:Int^many)\n  locals { s n } {\n    n 0 prim =\n    [\n      s\n    ]\n    [\n      n 10 prim -\n      0 prim =\n      [\n        s n prim +\n      ]\n      [\n        s n prim -\n        n 10 prim -\n        digit-sum-loop\n      ]\n      if\n    ]\n    if\n  };\n\n: main\n  (forall ρ; ρ n:Int^many -- ρ r:Int^many)\n  locals { n } {\n    0 n digit-sum-loop\n  };",
      ": digit-sum-loop\n  (forall ρ; ρ s:Int^many n:Int^many -- ρ r:Int^many)\n  locals { s n } {\n    n 0 prim =\n    [\n      s\n    ]\n    [\n      n 10 prim -\n      0 prim =\n      [\n        s n prim + drop\n      ]\n      [\n        s n prim - prim +\n        n 10 prim -\n        digit-sum-loop\n      ]\n      if\n    ]\n    if\n  };\n\n: main\n  (forall ρ; ρ n:Int^many -- ρ r:Int^many)\n  locals { n } {\n    0 n digit-sum-loop\n  };")]
  for (label, source, needles, fixed, earlier) in fixtures do
    branchReport label source needles
    noEvening label source
    checks s!"{label}, with the suggested edit" fixed true
    checks s!"{label}, with the earlier suggested edit" earlier false
  noEvening "longest-run" ": main\n  (forall ρ; ρ xs:Seq Int^many -- ρ length:Int^many)\n  locals { xs } {\n    xs prim seq-int.len 0 prim =\n    [ 0 ]\n    [ xs 0 prim seq-int.at 1 1 xs longest-run-loop ] if\n  };\n\n: longest-run-loop\n  (forall ρ; ρ prev:Int^many curr-run:Int^many max-run:Int^many idx:Int^many xs:Seq Int^many -- ρ result:Int^many)\n  locals { prev curr-run max-run idx xs } {\n    idx xs prim seq-int.len prim =\n    [ max-run curr-run prim < [ curr-run ] [ max-run ] if ]\n    [\n      xs idx prim seq-int.at dup prev prim =\n      [ curr-run 1 prim + ] [ 1 swap ] if\n      idx 1 prim +\n      xs\n      longest-run-loop\n    ]\n    if\n  };"
  -- Run 7 (eval/s7/runs/2026-09-28-haiku-c6a964a/haiku-firth-2): answers
  -- copied verbatim, each with the edit its new report suggests and the
  -- report the eval recorded for it, taken from the results file. The edit
  -- must remove the mistake at this `if`: the program either checks or is
  -- refused for something else, elsewhere. Most of these answers have more
  -- than one mistake, so the next report is expected. The recorded report
  -- must fail the needles, which is the planted old message.
  -- Every report, as its code and range; `none` when the program checks.
  let reportsOf (source : String) : Option (List (String × String)) :=
    match elaboratePipeline pipelineContext source agentConfig with
    | .success _ => none
    | .failure envelopes => some <| envelopes.map fun envelope =>
        match Lean.Json.parse (encode envelope) with
        | .ok json =>
            let body := json.getObjValD "body"
            ((body.getObjValD "code").compress,
              ((body.getObjValD "location").getObjValD "range").compress)
        | .error _ => ("unparsed", "")
  -- Where the first branch mismatch is reported: the one under test.
  let branchAt (source : String) : Option String :=
    ((reportsOf source).getD []).find? (·.1 == "\"firth.type.branch-mismatch\"") |>.map (·.2)
  let runSeven : List (String × String × List String × String × String) := [
    ("has-pair-sum (answer 1)",
      ": main\n  (forall ρ; ρ xs:Seq Int^many target:Int^many -- ρ found:Bool^many)\n  swap 0 false swap find-pair;\n\n: find-pair\n  (forall ρ; ρ xs:Seq Int^many idx:Int^many found:Bool^many target:Int^many -- ρ found:Bool^many)\n  locals { xs idx found target } {\n    found [\n      true\n    ] [\n      idx xs prim seq-int.len prim < [\n        idx 1 prim + check-pair\n      ] [ false ] if\n    ] if\n  };\n\n: check-pair\n  (forall ρ; ρ xs:Seq Int^many i:Int^many j:Int^many target:Int^many -- ρ found:Bool^many)\n  locals { xs i j target } {\n    j xs prim seq-int.len prim < [\n      i xs prim seq-int.at j xs prim seq-int.at prim + target prim = [\n        true\n      ] [\n        xs i j 1 prim + target check-pair\n      ] if\n    ] [\n      xs i 1 prim + find-pair\n    ] if\n  };\n",
      ["In the true branch `[ idx 1 prim + check-pair ]` of the `if` in `find-pair`, `check-pair` needs 4 values (xs:Seq Int, i:Int, j:Int, target:Int), but the branch has pushed only 1 value before it (the result of `prim +`).",
        "Make the branch push, just before `check-pair`, exactly the values it takes, in this order: xs:Seq Int, i:Int, j:Int, target:Int. The branch already pushes"],
      -- Every input of `check-pair` pushed in the branch, in its order.
      ": main\n  (forall ρ; ρ xs:Seq Int^many target:Int^many -- ρ found:Bool^many)\n  swap 0 false swap find-pair;\n\n: find-pair\n  (forall ρ; ρ xs:Seq Int^many idx:Int^many found:Bool^many target:Int^many -- ρ found:Bool^many)\n  locals { xs idx found target } {\n    found [\n      true\n    ] [\n      idx xs prim seq-int.len prim < [\n        xs idx idx 1 prim + target check-pair\n      ] [ false ] if\n    ] if\n  };\n\n: check-pair\n  (forall ρ; ρ xs:Seq Int^many i:Int^many j:Int^many target:Int^many -- ρ found:Bool^many)\n  locals { xs i j target } {\n    j xs prim seq-int.len prim < [\n      i xs prim seq-int.at j xs prim seq-int.at prim + target prim = [\n        true\n      ] [\n        xs i j 1 prim + target check-pair\n      ] if\n    ] [\n      xs i 1 prim + find-pair\n    ] if\n  };\n",
      "code: firth.type.branch-mismatch\nmessage: The two branches of `if` in `find-pair` leave different numbers of values: the true branch takes 3 values from the stack below the `if` and leaves 1 value, and the false branch pushes 1 value. The true branch takes 3 values from below the `if` that this code does not have: everything it was given is bound to locals or already used, so those values belong to the caller.\nhint: Push what the branch needs inside the branch, by writing a local's name or computing the value there, or remove the operation that takes it if it should not be there. If the branch means to use a value computed before the `if`, keep a copy of it before the condition (for example with `dup`). Adding a `drop` or pushing values to even out the branches would only move the mistake."),
    ("sort (answer 1)",
      ": main\n  (forall ρ; ρ xs:Seq Int^many -- ρ sorted:Seq Int^many)\n  dup prim seq-int.len 0 insertion-sort;\n\n: insertion-sort\n  (forall ρ; ρ xs:Seq Int^many len:Int^many idx:Int^many -- ρ sorted:Seq Int^many)\n  locals { xs len idx } {\n    idx len prim < [\n      idx xs insert-at xs len idx 1 prim + insertion-sort\n    ] [ xs ] if\n  };\n\n: insert-at\n  (forall ρ; ρ xs:Seq Int^many idx:Int^many -- ρ sorted:Seq Int^many)\n  locals { xs idx } {\n    idx 0 prim = [\n      xs\n    ] [\n      idx 1 prim - xs prim seq-int.at idx xs prim seq-int.at prim < [\n        idx 1 prim - idx xs prim seq-int.at xs prim seq-int.set\n        idx 1 prim - xs prim seq-int.at xs idx 1 prim - prim seq-int.set\n        idx 1 prim - xs insert-at\n      ] [ xs ] if\n    ] if\n  };\n",
      ["The true branch leaves 2 values, bottom to top: the result of `insert-at` and the result of `insertion-sort`; the false branch leaves `xs`.",
        "The result of `insert-at` is a new value of `xs`, but `insertion-sort` is then handed `xs` as it was before, so the new value is left below.",
        "write `insert-at locals { xs } { xs len idx 1 prim + insertion-sort }` in place of `insert-at xs len idx 1 prim + insertion-sort` on line 9. With that edit, the next error in `insertion-sort` is at line 9, column 14."],
      -- The result of `insert-at` passed to `insertion-sort` as its sequence.
      -- The edit also puts `insert-at`'s arguments in its order (`xs idx`),
      -- a second mistake the report does not name.
      ": main\n  (forall ρ; ρ xs:Seq Int^many -- ρ sorted:Seq Int^many)\n  dup prim seq-int.len 0 insertion-sort;\n\n: insertion-sort\n  (forall ρ; ρ xs:Seq Int^many len:Int^many idx:Int^many -- ρ sorted:Seq Int^many)\n  locals { xs len idx } {\n    idx len prim < [\n      xs idx insert-at len idx 1 prim + insertion-sort\n    ] [ xs ] if\n  };\n\n: insert-at\n  (forall ρ; ρ xs:Seq Int^many idx:Int^many -- ρ sorted:Seq Int^many)\n  locals { xs idx } {\n    idx 0 prim = [\n      xs\n    ] [\n      idx 1 prim - xs prim seq-int.at idx xs prim seq-int.at prim < [\n        idx 1 prim - idx xs prim seq-int.at xs prim seq-int.set\n        idx 1 prim - xs prim seq-int.at xs idx 1 prim - prim seq-int.set\n        idx 1 prim - xs insert-at\n      ] [ xs ] if\n    ] if\n  };\n",
      "code: firth.type.branch-mismatch\nmessage: The two branches of `if` in `insertion-sort` leave different numbers of values: the true branch pushes 2 values, and the false branch pushes 1 value. So the true branch leaves 1 value more than the false branch.\nhint: If the values below those already agree, either add `drop` at the end of the true branch, or make the false branch push 1 value more, of the same type the true branch leaves on top. If they do not, the branches also leave different types, and each must be changed until both leave the same values. Both branches run on the same stack and must leave the same number and types of values, so that the code after the `if` finds one stack."),
    ("all-true (answer 2)",
      ": main\n  (forall ρ; ρ flags:Seq Bool^many -- ρ all:Bool^many)\n  dup prim seq-bool.len 0 prim = [\n    drop true\n  ] [\n    swap 0 true all-loop\n  ] if;\n\n: all-loop\n  (forall ρ; ρ flags:Seq Bool^many idx:Int^many result:Bool^many -- ρ all:Bool^many)\n  locals { flags idx result } {\n    result [\n      idx flags prim seq-bool.len prim < [\n        idx flags prim seq-bool.at [\n          flags idx 1 prim + true all-loop\n        ] [\n          false flags idx 1 prim + all-loop\n        ] if\n      ] [ true ] if\n    ] [ false ] if\n  };\n",
      ["In the false branch of the `if` in `main` whose true branch is `[ drop true ]`, `swap` needs 2 values, but the branch has pushed nothing before it. It would take the input `flags` from below the `if`, and 1 value more that is not there",
        "Check whether `swap` belongs in this branch"],
      -- The `swap` removed.
      ": main\n  (forall ρ; ρ flags:Seq Bool^many -- ρ all:Bool^many)\n  dup prim seq-bool.len 0 prim = [\n    drop true\n  ] [\n    0 true all-loop\n  ] if;\n\n: all-loop\n  (forall ρ; ρ flags:Seq Bool^many idx:Int^many result:Bool^many -- ρ all:Bool^many)\n  locals { flags idx result } {\n    result [\n      idx flags prim seq-bool.len prim < [\n        idx flags prim seq-bool.at [\n          flags idx 1 prim + true all-loop\n        ] [\n          false flags idx 1 prim + all-loop\n        ] if\n      ] [ true ] if\n    ] [ false ] if\n  };\n",
      "code: firth.type.branch-mismatch\nmessage: The false branch of `if` in `main` cannot run on the stack it is given. Below the condition and the two quotations the stack is ρ Seq Bool, but the false branch takes .. Seq Bool _.\nexpected: .. Seq Bool _\nactual: ρ Seq Bool\nhint: The top value there is Seq Bool, but the false branch expects _. Check the order of the values the branch uses (`swap` exchanges the top two), or what was pushed before the condition. Both branches run on the stack that is left once `if` has taken the condition and the two quotations, so each branch must start from that stack."),
    ("ledger (answer 3)",
      ": main\n  (forall ρ; ρ start:Int^many txs:Seq Int^many -- ρ balance:Int^many rejected:Int^many)\n  0 swap 0 process-txns;\n\n: process-txns\n  (forall ρ; ρ balance:Int^many rejected:Int^many txs:Seq Int^many idx:Int^many -- ρ final-bal:Int^many final-rej:Int^many)\n  locals { balance rejected txs idx } {\n    idx txs prim seq-int.len prim < [\n      balance idx txs prim seq-int.at prim + dup 0 prim < [\n        drop balance rejected 1 prim + txs idx 1 prim + process-txns\n      ] [\n        balance rejected txs idx 1 prim + process-txns\n      ] if\n    ] [ balance rejected ] if\n  };\n",
      ["The true branch takes the result of `prim +` from below the `if` and leaves 2 values, bottom to top: the output `final-bal` of `process-txns` and the output `final-rej` of `process-txns`",
        "The true branch takes the result of `prim +` from below the `if`, and the false branch leaves it in place, so after the false branch it is still on the stack. If the false branch should use it too, use it there"],
      -- The false branch uses the new balance instead of the old one.
      ": main\n  (forall ρ; ρ start:Int^many txs:Seq Int^many -- ρ balance:Int^many rejected:Int^many)\n  0 swap 0 process-txns;\n\n: process-txns\n  (forall ρ; ρ balance:Int^many rejected:Int^many txs:Seq Int^many idx:Int^many -- ρ final-bal:Int^many final-rej:Int^many)\n  locals { balance rejected txs idx } {\n    idx txs prim seq-int.len prim < [\n      balance idx txs prim seq-int.at prim + dup 0 prim < [\n        drop balance rejected 1 prim + txs idx 1 prim + process-txns\n      ] [\n        rejected txs idx 1 prim + process-txns\n      ] if\n    ] [ balance rejected ] if\n  };\n",
      "code: firth.type.branch-mismatch\nmessage: The two branches of `if` in `process-txns` leave different numbers of values: the true branch takes 1 value from the stack below the `if` and leaves 2 values, and the false branch pushes 2 values. So the false branch leaves 1 value more than the true branch.\nhint: If the values below those already agree, either add `drop` at the end of the false branch, or make the true branch push 1 value more, of the same type the false branch leaves on top. If they do not, the branches also leave different types, and each must be changed until both leave the same values. Both branches run on the same stack and must leave the same number and types of values, so that the code after the `if` finds one stack."),
    ("reverse (answer 2)",
      ": main\n  (forall ρ; ρ xs:Seq Int^many -- ρ reversed:Seq Int^many)\n  dup prim seq-int.len prim seq-int.empty swap 0 reverse-loop;\n\n: reverse-loop\n  (forall ρ; ρ result:Seq Int^many xs:Seq Int^many len:Int^many idx:Int^many -- ρ reversed:Seq Int^many)\n  locals { result xs len idx } {\n    idx len prim < [\n      len idx 1 prim - prim - xs prim seq-int.at result prim seq-int.push\n      result xs len idx 1 prim + reverse-loop\n    ] [ result ] if\n  };\n",
      ["The true branch leaves 2 values, bottom to top: the result of `prim seq-int.push` and the result of `reverse-loop`; the false branch leaves `result`.",
        "The result of `prim seq-int.push` is a new value of `result`, but `reverse-loop` is then handed `result` as it was before, so the new value is left below.",
        "write `prim seq-int.push locals { result } { result xs len idx 1 prim + reverse-loop }` in place of `prim seq-int.push result xs len idx 1 prim + reverse-loop` on line 9. With that edit, the next error in `reverse-loop` is at line 9, column 34."],
      -- The pushed sequence passed on instead of the old `result`.
      ": main\n  (forall ρ; ρ xs:Seq Int^many -- ρ reversed:Seq Int^many)\n  dup prim seq-int.len prim seq-int.empty swap 0 reverse-loop;\n\n: reverse-loop\n  (forall ρ; ρ result:Seq Int^many xs:Seq Int^many len:Int^many idx:Int^many -- ρ reversed:Seq Int^many)\n  locals { result xs len idx } {\n    idx len prim < [\n      len idx 1 prim - prim - xs prim seq-int.at result prim seq-int.push\n      xs len idx 1 prim + reverse-loop\n    ] [ result ] if\n  };\n",
      "code: firth.type.branch-mismatch\nmessage: The two branches of `if` in `reverse-loop` leave different numbers of values: the true branch pushes 2 values, and the false branch pushes 1 value. So the true branch leaves 1 value more than the false branch.\nhint: If the values below those already agree, either add `drop` at the end of the true branch, or make the false branch push 1 value more, of the same type the true branch leaves on top. If they do not, the branches also leave different types, and each must be changed until both leave the same values. Both branches run on the same stack and must leave the same number and types of values, so that the code after the `if` finds one stack.")]
  for (label, source, needles, fixed, recorded) in runSeven do
    branchReport label source needles
    noEvening label source
    match branchAt source, reportsOf fixed with
    | some at_, some reports =>
        if let some (code, _) := reports.find? (·.2 == at_) then
          fail s!"{label}: the suggested edit leaves a report ({code}) at the same `if`"
    | none, _ => fail s!"{label}: the answer has no branch mismatch"
    | some _, none => pure ()
    unless needlesMissing recorded needles do
      fail s!"{label}: the report the eval recorded already says what the new one does"
  -- The planted wrong edit: pushing only some of the values `check-pair`
  -- takes leaves the report at the same `if`, which the check above refuses.
  match runSeven.head? with
  | some (_, source, _, _, _) =>
      let short := source.replace "idx 1 prim + check-pair" "idx 1 prim + target check-pair"
      if short == source then fail "has-pair-sum: the planted edit did not apply"
      match branchAt source, reportsOf short with
      | some at_, some reports =>
          unless reports.any (·.2 == at_) do fail "has-pair-sum: the planted edit moved the report"
      | _, _ => fail "has-pair-sum: the planted edit was accepted"
  | none => fail "run 7: no fixtures"
  -- all-true, answer 1: the true branch drops twice, and only the second
  -- `drop` finds nothing. The report names that `drop` and the input the
  -- first one took; removing it leaves the false branch's `swap`, which the
  -- report then names at the same `if`.
  let allTrueFirst := ": main\n  (forall ρ; ρ flags:Seq Bool^many -- ρ all:Bool^many)\n  dup prim seq-bool.len 0 prim = [\n    drop drop true\n  ] [\n    swap 0 true all-loop\n  ] if;\n\n: all-loop\n  (forall ρ; ρ flags:Seq Bool^many idx:Int^many result:Bool^many -- ρ all:Bool^many)\n  locals { flags idx result } {\n    result [\n      idx flags prim seq-bool.len prim < [\n        idx flags prim seq-bool.at [\n          flags idx 1 prim + true all-loop\n        ] [\n          false flags idx 1 prim + all-loop\n        ] if\n      ] [ true ] if\n    ] [ false ] if\n  };\n"
  let allTrueNeedles := ["In the true branch `[ drop drop true ]` of the `if` in `main`, `drop` needs 1 value, but the branch has pushed nothing before it. Earlier in the branch, the input `flags` was already taken from below the `if`. The remaining 1 value would come from below the `if`, where there is none"]
  branchReport "all-true (answer 1)" allTrueFirst allTrueNeedles
  branchReport "all-true (answer 1, one `drop` removed)"
    (allTrueFirst.replace "drop drop true" "drop true")
    ["In the false branch of the `if` in `main` whose true branch is `[ drop true ]`, `swap` needs 2 values"]
  unless needlesMissing "code: firth.type.branch-mismatch\nmessage: The two branches of `if` in `main` leave different numbers of values: the true branch takes 2 values from the stack below the `if` and leaves 1 value, and the false branch takes 2 values from the stack below the `if` and leaves 2 values. The `if` takes 1 value from below the `if` that this code does not have: everything it was given is bound to locals or already used, so that value belongs to the caller.\nhint: Push what the branch needs inside the branch, by writing a local's name or computing the value there, or remove the operation that takes it if it should not be there. If the branch means to use a value computed before the `if`, keep a copy of it before the condition (for example with `dup`). Adding a `drop` or pushing values to even out the branches would only move the mistake." allTrueNeedles do
    fail "all-true (answer 1): the report the eval recorded already says what the new one does"
  -- A word whose effect has no row constrains the whole stack, not only
  -- its inputs, which the account does not model: the report says so
  -- instead of naming what `h` gets.
  match elaboratePipeline pipelineContext ": h ( x:Int^many -- y:Int^many ) ;\n\n: g (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many) true [ h ] [ ] if prim + ;" agentConfig with
  | .failure [envelope] =>
      let emitted := encode envelope
      expectValidCode "closed word" "firth.type.branch-mismatch" emitted
      unless emitted.contains "The true branch of `if` in `g` cannot run on the stack it is given, because of its call to `h`. `h` takes the whole stack: its effect has no row" do
        fail s!"closed word: the report does not say that `h` takes the whole stack: {emitted}"
      if emitted.contains "`h` in `g` takes" || emitted.contains "`h` in `g` needs" then
        fail s!"closed word: the report accounts for `h` as if it kept the stack below: {emitted}"
  | _ => fail "closed word: expected one diagnostic"
  -- A branch that reaches below the `if` with `dup`, which takes a value of
  -- any type, and then fails on the type `prim +` needs: `dup` is not to
  -- blame, so the report keeps the checker's typed account.
  match elaboratePipeline pipelineContext ": g (forall ρ; ρ b:Bool^many -- ρ r:Int^many) true [ dup prim + ] [ drop 0 ] if ;" agentConfig with
  | .failure [envelope] =>
      let emitted := encode envelope
      expectValidCode "dup before prim +" "firth.type.branch-mismatch" emitted
      if emitted.contains "`dup` takes" then
        fail s!"dup before prim +: the report blames `dup`: {emitted}"
      unless emitted.contains "cannot run on the stack it is given" do
        fail s!"dup before prim +: the report does not keep the checker's account: {emitted}"
  | _ => fail "dup before prim +: expected one diagnostic"
  -- The first `prim +` takes `b`, an Int as it needs; the second takes `a`,
  -- a Bool. The first is not to blame, so the report keeps the checker's
  -- typed account rather than saying what the first `prim +` gets.
  match elaboratePipeline pipelineContext ": g (forall ρ; ρ a:Bool^many b:Int^many -- ρ r:Int^many) true [ 1 prim + prim + ] [ drop drop 0 ] if ;" agentConfig with
  | .failure [envelope] =>
      let emitted := encode envelope
      expectValidCode "second prim +" "firth.type.branch-mismatch" emitted
      if emitted.contains "`prim +` takes" then
        fail s!"second prim +: the report blames the first `prim +`: {emitted}"
  | _ => fail "second prim +: expected one diagnostic"
  -- max, copied verbatim from eval/s7/runs/2026-09-27-plus-only/haiku-firth,
  -- solutions-1.json: the `swap` before the `if` decides which input each
  -- branch takes, so the report names them only if the walk exchanges them.
  branchReport "max (swap before the if)" ": main\n  (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)\n  swap dup [ drop drop ] [ drop ] if;\n"
    ["The true branch takes the input `a` and the input `b` from below the `if` and leaves nothing; the false branch takes the input `a` from below the `if` and leaves nothing."]
  -- A `swap` inside the branch: after it `a` is on top, so the `drop`
  -- uses up `a` and the branch leaves `b`, the value it took and put back.
  branchReport "swap in a branch" ": g (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many) true [ swap drop ] [ ] if ;"
    ["The true branch takes the input `b` and the input `a` from below the `if` and leaves the input `b`; the false branch leaves nothing.",
      "The true branch takes the input `a` from below the `if`, and the false branch leaves it in place"]
  -- A nested `if` whose true path leaves `a` in place and whose false path
  -- takes it and pushes `0`: what the outer true branch takes depends on
  -- which runs, so the walk stops there and the report keeps the checker's
  -- account rather than following the true path alone.
  match elaboratePipeline pipelineContext ": g (forall ρ; ρ a:Int^many -- ρ r:Int^many) true [ true [ ] [ drop 0 ] if ] [ drop ] if ;" agentConfig with
  | .failure [envelope] =>
      let emitted := encode envelope
      expectValidCode "nested paths differ" "firth.type.branch-mismatch" emitted
      unless emitted.contains "The two branches of `if` in `g` leave different numbers of values" do
        fail s!"nested paths differ: the report does not keep the checker's account: {emitted}"
      if emitted.contains "the input `a` from below the `if`" || emitted.contains "leaves it in place" then
        fail s!"nested paths differ: the report follows one path of the nested `if`: {emitted}"
  | _ => fail "nested paths differ: expected one diagnostic"
  -- Nested paths whose histories differ, each where following the true
  -- path alone misreports: `a` stays in place on one path and is taken on
  -- the other; one path misses one value and the other two; the paths
  -- first reach below with different operations, or with the same one
  -- after pushing different numbers of values, or taking different values
  -- from below and missing different numbers. Each report keeps the
  -- checker's account.
  let differentNumbers := "The two branches of `if` in `g` leave different numbers of values"
  let threeInputs := ": h (forall ρ; ρ x:Int^many y:Int^many z:Int^many -- ρ r:Int^many) prim + prim + ;\n\n"
  for (label, source) in [
      ("nested paths leave different values in place",
        ": g (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many) true [ true [ drop 0 ] [ drop drop 0 0 ] if ] [ drop ] if ;"),
      ("nested paths miss different numbers",
        ": g (forall ρ; ρ a:Int^many -- ρ r:Int^many) true [ true [ drop drop 0 0 ] [ drop drop drop 0 0 0 ] if prim + ] [ ] if ;"),
      ("nested paths reach with different operations",
        ": g (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many) true [ true [ swap drop ] [ prim + ] if ] [ ] if ;"),
      ("nested paths reach after pushing different numbers of values",
        threeInputs ++ ": g (forall ρ; ρ a:Int^many -- ρ r:Int^many) true [ true [ 1 h ] [ dup h ] if ] [ ] if ;"),
      ("nested paths reach taking different values below",
        ": g (forall ρ; ρ a:Int^many -- ρ r:Int^many) true [ true [ prim + drop drop ] [ drop prim + drop ] if ] [ ] if ;")] do
    match elaboratePipeline pipelineContext source agentConfig with
    | .failure [envelope] =>
        let emitted := encode envelope
        expectValidCode label "firth.type.branch-mismatch" emitted
        unless emitted.contains differentNumbers do
          fail s!"{label}: the report does not keep the checker's account: {emitted}"
    | _ => fail s!"{label}: expected one diagnostic"
  -- An `if` before the refused one whose paths first reach below with
  -- different operations (`prim +` and `prim -`, each short of a value)
  -- but leave the same stack, as in `find-longest` (470c6d0 longest-run
  -- answer 2) before its `swap` is followed: the reaches are dropped
  -- when the refused `if`'s branches start, so only the stacks must agree
  -- and the account is kept.
  branchReport "paths reach differently before the refused if"
    ": g (forall ρ; ρ x:Int^many -- ρ r:Int^many) locals { x } { true [ x prim + ] [ x prim - ] if true [ 1 ] [ ] if } ;"
    ["The true branch leaves `1`; the false branch leaves nothing."]
  -- Two quotations whose labels agree, since a label shows only a long
  -- quotation's start, but whose bodies differ: an earlier `if` pushes one
  -- or the other, so a later `call` runs neither body, and the report keeps
  -- the checker's account instead of naming the true path's `prim +`.
  match elaboratePipeline pipelineContext ": g (forall ρ; ρ -- ρ r:Int^many) true [ [ 1 1 1 1 1 1 1 1 drop drop drop drop drop drop drop prim + ] ] [ [ 1 1 1 1 1 1 1 1 drop drop drop drop drop drop drop prim - ] ] if true [ call ] [ ] if ;" agentConfig with
  | .failure [envelope] =>
      let emitted := encode envelope
      expectValidCode "quotations with one label" "firth.type.branch-mismatch" emitted
      if emitted.contains "`prim +`" then
        fail s!"quotations with one label: the report runs the true path's quotation: {emitted}"
  | _ => fail "quotations with one label: expected one diagnostic"
  -- The same operation reached after as many values on both paths, which
  -- differ: the report names both. The paths are in different branches of
  -- the inner `if`, so the report does not name one of them as the place.
  branchReport "nested paths push different values"
    ": g (forall ρ; ρ -- ρ r:Int^many) true [ true [ 0 prim + ] [ 1 prim + ] if ] [ ] if ;"
    ["`prim +` (inside a quotation in that branch) needs 2 values (Int, Int), but the branch has pushed only 1 value before it (`0` or `1`)."]
  -- A branch that pushes one of the two values `prim +` takes: the hint
  -- keeps `1` and asks for the other, instead of asking for both, which
  -- would leave `1` over.
  let pushedOne := ": g (forall ρ; ρ a:Int^many -- ρ r:Int^many) drop true [ 1 prim + ] [ 0 ] if ;"
  branchReport "branch pushed one operand" pushedOne
    ["`prim +` needs 2 values (Int, Int), but the branch has pushed only 1 value before it (`1`).",
      "Make the branch push, just before `prim +`, exactly the values it takes, in this order: Int, Int. The branch already pushes `1`: keep it in its place where it is one of these and replace it where it is not, and push the other one in its place"]
  match elaboratePipeline pipelineContext pushedOne agentConfig with
  | .failure [envelope] =>
      if (encode envelope).contains "Push every value" then
        fail s!"branch pushed one operand: the hint asks for every value again: {encode envelope}"
  | _ => pure ()
  -- `1` has the type of either input of `prim +`, so the hint does not
  -- say on which side the missing one goes. A pushed value of the wrong
  -- type matches neither side; the hint says to replace it.
  branchReport "branch pushed a Bool operand" ": g (forall ρ; ρ a:Int^many -- ρ r:Int^many) drop true [ true prim + ] [ 0 ] if ;"
    ["The branch already pushes `true`: keep it in its place where it is one of these and replace it where it is not, and push the other one in its place"]
  -- The pushed value has the type of the operation's last input only, so
  -- the missing first one goes before it: for `prim seq-int.push` after
  -- `1`, the sequence.
  branchReport "branch pushed the top operand" ": g (forall ρ; ρ a:Int^many -- ρ r:Seq Int^many) drop true [ 1 prim seq-int.push ] [ prim seq-int.empty ] if ;"
    ["The branch already pushes `1`, in the place of the last one (Int): keep it where it has that type and replace it where it does not. Then push the first one (Seq Int) before it"]
  match elaboratePipeline pipelineContext ": g (forall ρ; ρ a:Int^many -- ρ r:Seq Int^many) drop true [ prim seq-int.empty 1 prim seq-int.push ] [ prim seq-int.empty ] if ;" agentConfig with
  | .success _ => pure ()
  | .failure _ => fail "branch pushed the top operand: the program following the hint is refused"
  -- The pushed values fit the inputs in one way only, as the first ones,
  -- so the missing last one goes after them.
  let takesThree := ": f (forall ρ; ρ xs:Seq Int^many n:Int^many b:Bool^many -- ρ r:Int^many) locals { xs n b } { n } ;\n\n"
  let pushedFirst := takesThree ++ ": g (forall ρ; ρ xs:Seq Int^many b:Bool^many -- ρ r:Int^many) locals { xs b } { true [ xs 1 f ] [ 0 ] if } ;"
  branchReport "branch pushed the first operands" pushedFirst
    ["The branch already pushes `xs` and `1`, in the place of the first 2 (xs:Seq Int, n:Int). Push the last one (b:Bool) after them by writing the local of that name, `b`: write `xs 1 b f` in place of `xs 1 f` on line 3. With that edit `g` checks."]
  -- Following the hint as written: the name before the colon of the input
  -- it asks for, written after the values the branch pushes.
  match elaboratePipeline pipelineContext pushedFirst agentConfig with
  | .failure [envelope] =>
      let emitted := encode envelope
      match (emitted.splitOn "Push the last one (").drop 1 with
      | rest :: _ =>
          let name := ((rest.splitOn ":").headD "").trimAscii.toString
          let followed := pushedFirst.replace "[ xs 1 f ]" s!"[ xs 1 {name} f ]"
          match elaboratePipeline pipelineContext followed agentConfig with
          | .success _ => pure ()
          | .failure _ => fail s!"branch pushed the first operands: the program following the hint (`{name}` after `1`) is refused"
      | [] => fail s!"branch pushed the first operands: the hint names no last input: {emitted}"
  | _ => fail "branch pushed the first operands: expected one diagnostic"
  -- Types are compared with their usage: `w` is the linear World `p` takes
  -- first, so the missing Text goes after it (Codex on #166).
  branchReport "a word short of its Text" ": p ( forall ρ; ρ w:World^linear t:Text^linear -- ρ w:World^linear ) p ;\n: g ( forall ρ; ρ w:World^linear b:Bool^many -- ρ w:World^linear ) locals { w b } { b [ w p ] [ w ] if } ;"
    ["The branch already pushes `w`, in the place of the first one (w:World^linear): keep it where it has that type and replace it where it does not. Then push the last one (t:Text^linear) after it"]
  -- Where the missing value is `^many`, the linear `w` would be in its place,
  -- which erasure refuses first. The report is of the value missing.
  match reportsWithCode (elaboratePipeline pipelineContext ": g ( forall ρ; ρ w:World^linear b:Bool^many -- ρ w:World^linear ) locals { w b } { b [ w prim io.write-out ] [ 0 ] if } ;" agentConfig) "firth.type.stack-underflow" with
  | [envelope] => unless (encode envelope).contains "takes 2 values (World^linear, Text), bottom to top, but only 1 value is on the stack before it: `w` (World^linear)." do
      fail s!"io.write-out short of its Text: {encode envelope}"
  | envelopes => fail s!"io.write-out short of its Text: expected one report, got {envelopes.length}"
  -- A linear local used by one branch only, reported at the other, on the
  -- line and column each is at.
  for (branches, needle) in [
      ("[ w ] [ 0 ]", "The true branch of this `if` uses the linear local `w` at line 2, column 5, and the false branch does not use it."),
      ("[ 0 ] [ w ]", "The false branch of this `if` uses the linear local `w` at line 2, column 11, and the true branch does not use it.")] do
    match reportsWithCode (elaboratePipeline pipelineContext s!": g ( forall ρ; ρ w:World^linear b:Bool^many -- ρ w:World^linear ) locals \{ w b } \{ b\n  {branches} if } ;" agentConfig) "firth.linearity.branch-usage" with
    | [envelope] => unless (encode envelope).contains needle do
        fail s!"a linear local in one branch: {encode envelope}"
    | envelopes => fail s!"a linear local in one branch: expected one report, got {envelopes.length}"
  -- Declared `^many`, it is not what `prim io.write-out` takes, so the hint
  -- names no side: an edit that keeps it is refused for linearity (review of
  -- #166).
  branchReport "io.write-out given a many-use World" ": g ( forall ρ; ρ w:World^many b:Bool^many -- ρ w:World^linear ) locals { w b } { b [ w prim io.write-out ] [ 0 ] if } ;"
    ["The branch already pushes `w`: keep it in its place where it is one of these"]
  -- The checker's types below the `if` keep their usage too:
  -- `prim io.write-out`, or a word that takes the same values, gets the
  -- World and Text it declares, so it is not blamed for the later `prim not` on the Int
  -- (Codex on #166); given the World and Text swapped, it is.
  let putWord := ": put ( forall ρ; ρ w:World^linear x:Text -- ρ w:World^linear ) prim io.write-out ;\n\n"
  for (label, source, operation) in [
      ("io.write-out then not", ": g ( forall ρ; ρ n:Int^many w:World^linear x:Text b:Bool^many -- ρ n:Int^many w:World^linear ) [ prim io.write-out swap prim not swap ] [ prim io.write-out ] if ;", "`prim io.write-out` takes"),
      ("word taking linear values, then not", putWord ++ ": g ( forall ρ; ρ n:Int^many w:World^linear x:Text b:Bool^many -- ρ n:Int^many w:World^linear ) [ put swap prim not swap ] [ put ] if ;", "`put` takes")] do
    match elaboratePipeline pipelineContext source agentConfig with
    | .failure [envelope] =>
        let emitted := encode envelope
        if (emitted.splitOn operation).length > 1 then
          fail s!"{label}: the report blames an operation given the values it declares: {emitted}"
        if (emitted.splitOn "cannot run on the stack it is given").length == 1 then
          fail s!"{label}: expected the checker's account: {emitted}"
    | _ => fail s!"{label}: expected one diagnostic"
  -- The branch is erased where it runs, so the World in the Text's place is
  -- refused there as it is outside an `if`.
  match reportsWithCode (elaboratePipeline pipelineContext ": g ( forall ρ; ρ x:Text w:World^linear b:Bool^many -- ρ w:World^linear ) [ prim io.write-out ] [ swap prim io.write-out ] if ;" agentConfig) "firth.linearity.usage-mismatch" with
  | [envelope] =>
      for needle in ["\"start\":{\"line\":1,\"column\":77}", "an `io` primitive takes the `World` from below its other inputs"] do
        unless (encode envelope).contains needle do
          fail s!"io.write-out given swapped operands: no {needle}: {encode envelope}"
  | envelopes => fail s!"io.write-out given swapped operands: expected one report, got {envelopes.length}"
  -- Where the pushed values fit the inputs in more than one way, the hint
  -- names no side: Haiku's histogram answer at c6a964a (haiku-firth-2,
  -- solutions-1) pushes `0 xs idx` for `count-value (cnt xs idx v)`, which
  -- fits as the first three or with `idx` as `v`, and longest-run above
  -- pushes four values for five inputs, where the missing `idx` goes in the
  -- middle (review of #166), which the right edit shows.
  branchReport "histogram at c6a964a" ": main\n  (forall ρ; ρ xs:Seq Int^many k:Int^many -- ρ counts:Seq Int^many)\n  swap prim seq-int.empty 0 0 build-histogram swap drop;\n\n: build-histogram\n  (forall ρ; ρ xs:Seq Int^many result:Seq Int^many k:Int^many v:Int^many idx:Int^many -- ρ counts:Seq Int^many)\n  locals { xs result k v idx } {\n    v k prim < [\n      0 xs idx count-value result prim seq-int.push xs k v 1 prim + build-histogram\n    ] [ result ] if\n  };\n\n: count-value\n  (forall ρ; ρ cnt:Int^many xs:Seq Int^many idx:Int^many v:Int^many -- ρ count:Int^many)\n  locals { cnt xs idx v } {\n    idx xs prim seq-int.len prim < [\n      idx xs prim seq-int.at v prim = [\n        cnt 1 prim +\n      ] [ cnt ] if\n      xs idx 1 prim + v count-value\n    ] [ cnt ] if\n  };"
    ["The branch already pushes `0`, `xs` and `idx`: keep each in its place where it is one of these and replace it where it is not, and push the other one in its place"]
  match elaboratePipeline pipelineContext ": main\n  (forall ρ; ρ xs:Seq Int^many -- ρ length:Int^many)\n  locals { xs } {\n    xs prim seq-int.len 0 prim =\n    [ 0 ]\n    [ xs 0 prim seq-int.at 1 1 0 xs longest-run-loop ] if\n  };\n\n: longest-run-loop\n  (forall ρ; ρ prev:Int^many curr-run:Int^many max-run:Int^many idx:Int^many xs:Seq Int^many -- ρ result:Int^many)\n  locals { prev curr-run max-run idx xs } { max-run } ;" agentConfig with
  | .success _ => pure ()
  | .failure _ => fail "longest-run: the edit that puts `idx` in the middle is refused"
  -- Where an operation is handed values of types no order of its inputs
  -- fits, the walk has handed out values meant for another operation, and
  -- nothing after it is blamed: Haiku's histogram answer at c6a964a
  -- (haiku-firth-2, solutions-3) leaves out `v` in `result 0 xs 0
  -- count-value`, so the walk gives `result` to `count-value` as `cnt`.
  -- Blaming `prim seq-int.push` and asking for `result` before
  -- `count-value`'s result sends the author to an edit that is refused
  -- (review of #166); the checker's account is kept, and the right edit,
  -- the missing `v`, makes `build-histogram` check.
  let histogramMissingV := ": main\n  (forall ρ; ρ xs:Seq Int^many k:Int^many -- ρ counts:Seq Int^many)\n  swap prim seq-int.empty swap 0 0 build-histogram;\n\n: build-histogram\n  (forall ρ; ρ xs:Seq Int^many result:Seq Int^many k:Int^many v:Int^many -- ρ counts:Seq Int^many)\n  locals { xs result k v } {\n    v k prim < [\n      result 0 xs 0 count-value prim seq-int.push xs k v 1 prim + build-histogram\n    ] [ result ] if\n  };\n\n: count-value\n  (forall ρ; ρ cnt:Int^many xs:Seq Int^many idx:Int^many v:Int^many -- ρ count:Int^many)\n  locals { cnt xs idx v } {\n    idx xs prim seq-int.len prim < [\n      idx xs prim seq-int.at v prim = [\n        cnt 1 prim +\n      ] [ cnt ] if\n      xs idx 1 prim + v count-value\n    ] [ cnt ] if\n  };"
  -- `main` has an error of its own.
  match reportsIn (elaboratePipeline pipelineContext histogramMissingV agentConfig) "build-histogram" with
  | [envelope] =>
      let emitted := encode envelope
      if (emitted.splitOn "seq-int.push").length > 1 || (emitted.splitOn "push `result`").length > 1 then
        fail s!"histogram missing `v`: the account blames the push: {emitted}"
      if (emitted.splitOn "belongs to the caller").length == 1 then
        fail s!"histogram missing `v`: expected the checker's account: {emitted}"
  | _ => fail "histogram missing `v`: expected one diagnostic"
  -- With `v`, `build-histogram` checks; what is left are separate
  -- mistakes in `main`, which leaves an extra value, and in `count-value`,
  -- which the first-error checker hid: it passes `idx xs` to
  -- `prim seq-int.at` in the wrong order.
  let withV := elaboratePipeline pipelineContext (histogramMissingV.replace "result 0 xs 0 count-value" "result 0 xs 0 v count-value") agentConfig
  unless (reportsIn withV "build-histogram").isEmpty && (reportsIn withV "count-value").length == 1 do
    fail "histogram missing `v`: with `v`, expected no report in `build-histogram` and one in `count-value`"
  match reportsIn withV "main" with
  | [envelope] =>
      let emitted := encode envelope
      if (emitted.splitOn "declared-effect-mismatch").length == 1 || (emitted.splitOn "`main` declares").length == 1 then
        fail s!"histogram missing `v`: with `v`, expected only `main`'s extra value: {emitted}"
  | _ => fail "histogram missing `v`: with `v`, expected one diagnostic about `main`"
  -- The same mistake where `count-value` also takes a value from below the
  -- `if`, `result`: it is misfed too, and the later `prim seq-int.push`,
  -- which reaches past the bottom, replaces it as the reach. The report must
  -- not tell the author to push a Seq Int before `count-value`'s result
  -- (`xs 0 xs 0 count-value` is refused); the fix is the missing `v`
  -- (review of #166).
  let misfedFromBelow := ": w\n  (forall ρ; ρ result:Seq Int^many xs:Seq Int^many v:Int^many c:Bool^many -- ρ r:Seq Int^many)\n  locals { xs v c } { c [ 0 xs 0 count-value prim seq-int.push ] [ ] if };\n\n: count-value\n  (forall ρ; ρ cnt:Int^many xs:Seq Int^many idx:Int^many v:Int^many -- ρ count:Int^many)\n  locals { cnt xs idx v } {\n    idx xs prim seq-int.len prim < [\n      xs idx prim seq-int.at v prim = [\n        cnt 1 prim +\n      ] [ cnt ] if\n      xs idx 1 prim + v count-value\n    ] [ cnt ] if\n  };"
  match elaboratePipeline pipelineContext misfedFromBelow agentConfig with
  | .failure [envelope] =>
      let emitted := encode envelope
      if (emitted.splitOn "prim seq-int.push` needs").length > 1 || (emitted.splitOn "Then push the first").length > 1 then
        fail s!"misfed from below: the report blames the push: {emitted}"
  | _ => fail "misfed from below: expected one diagnostic"
  match elaboratePipeline pipelineContext (misfedFromBelow.replace "0 xs 0 count-value" "0 xs 0 v count-value") agentConfig with
  | .success _ => pure ()
  | .failure _ => fail "misfed from below: the program with `v` is refused"
  -- A reach recorded before the misfed operation is still reported: up to
  -- it, the walk hands out the values the program does.
  branchReport "reach before a misfed operation" ": w\n  (forall ρ; ρ result:Seq Int^many a:Int^many xs:Seq Int^many c:Bool^many -- ρ r:Int^many)\n  locals { xs c } { c [ 1 prim + drop 0 xs 0 count-value drop ] [ drop ] if };\n\n: count-value\n  (forall ρ; ρ cnt:Int^many xs:Seq Int^many idx:Int^many v:Int^many -- ρ count:Int^many)\n  locals { cnt xs idx v } {\n    idx xs prim seq-int.len prim < [\n      xs idx prim seq-int.at v prim = [\n        cnt 1 prim +\n      ] [ cnt ] if\n      xs idx 1 prim + v count-value\n    ] [ cnt ] if\n  };"
    ["The true branch takes the input `a` and the input `result` from below the `if` and leaves nothing; the false branch takes the input `a` from below the `if` and leaves nothing."]
  -- A quotation's locals are those where it was written: `[ a ]` pushes the
  -- outer `a:Int`, though it runs where `a` is the Seq Int. So `a` stands
  -- for the last input of `prim seq-int.push`, and the Seq Int goes before
  -- it (review of #166).
  let captured := ": w (forall ρ; ρ a:Int^many b:Seq Int^many c:Bool^many -- ρ r:Seq Int^many) locals { a b c } { c [ [ a ] b locals { a } { call prim seq-int.push } ] [ b ] if } ;"
  branchReport "captured local" captured
    ["The branch already pushes `a`, in the place of the last one (Int): keep it where it has that type and replace it where it does not. Then push the first one (Seq Int) before it"]
  match elaboratePipeline pipelineContext (captured.replace "{ call prim" "{ a swap call prim") agentConfig with
  | .success _ => pure ()
  | .failure _ => fail "captured local: the program following the hint is refused"
  -- Following the hint, with `2` as the other value, makes the program check.
  match elaboratePipeline pipelineContext ": g (forall ρ; ρ a:Int^many -- ρ r:Int^many) drop true [ 2 1 prim + ] [ 0 ] if ;" agentConfig with
  | .success _ => pure ()
  | .failure _ => fail "branch pushed one operand: the program following the hint is refused"
  -- The same two cases with a word instead of `prim +`: `add` declares
  -- `x:Int y:Int`. Where it gets a Bool from below the `if` it is to blame
  -- and the report says what it gets; where it gets the Int it declares, a
  -- later `prim not` is, and the checker's account is kept.
  let addWord := ": add (forall ρ; ρ x:Int^many y:Int^many -- ρ r:Int^many) prim + ;\n\n"
  branchReport "word given a Bool" (addWord ++ ": g (forall ρ; ρ a:Bool^many -- ρ r:Int^many) true [ 1 add ] [ drop 0 ] if ;")
    ["In the true branch `[ 1 add ]` of the `if` in `g`, `add` takes 2 values (x:Int, y:Int, bottom to top). It gets, bottom to top, the input `a` from below the `if` and `1`."]
  match elaboratePipeline pipelineContext (addWord ++ ": g (forall ρ; ρ a:Bool^many b:Int^many -- ρ r:Int^many) true [ 1 add drop 1 prim + ] [ drop drop 0 ] if ;") agentConfig with
  | .failure [envelope] =>
      let emitted := encode envelope
      expectValidCode "word given its Int" "firth.type.branch-mismatch" emitted
      if emitted.contains "`add` takes" then
        fail s!"word given its Int: the report blames `add`: {emitted}"
  | _ => fail "word given its Int: expected one diagnostic"
  -- Values from below the `if` are named bottom to top, as the word's
  -- inputs were given.
  branchReport "two inputs from below"
    ": h (forall ρ; ρ x:Int^many y:Int^many z:Int^many -- ρ r:Int^many) prim + prim + ;\n\n: g (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many) true [ h ] [ prim + ] if ;"
    ["In the true branch `[ h ]` of the `if` in `g`, `h` needs 3 values (x:Int, y:Int, z:Int), but the branch has pushed nothing before it. It would take the input `a` and the input `b` from below the `if`, and 1 value more that is not there"]
  -- A branch that cannot run on the stack it is given keeps the compared
  -- stacks in the envelope and in the `expected` and `actual` params, which
  -- the authoring harness prints as its expected: and actual: lines.
  -- filter-helper, copied verbatim from the keep-positive answer in
  -- eval/s7/runs/2026-09-28-haiku-470c6d0/haiku-firth-2/answer-2.md.
  match elaboratePipeline pipelineContext ": filter-helper\n  (forall ρ; ρ i:Int^many result:Seq Int^many xs:Seq Int^many -- ρ filtered:Seq Int^many)\n  locals { i result xs } {\n    i xs prim seq-int.len prim <\n    [ \n      xs i prim seq-int.at\n      dup 0 prim <\n      [ drop result ]\n      [ result prim seq-int.push ]\n      if\n      i 1 prim + swap xs filter-helper\n    ]\n    [ result ]\n    if\n  };\n\n: main\n  (forall ρ; ρ xs:Seq Int^many -- ρ result:Seq Int^many)\n  locals { xs } { 0 prim seq-int.empty xs filter-helper };" agentConfig with
  | .failure [envelope] =>
      let emitted := encode envelope
      expectValidCode "filter-helper" "firth.type.branch-mismatch" emitted
      -- The stacks have the locals, which the branches find there: `i result
      -- xs` and the element, where the branch takes the element for the
      -- sequence and `result` for the Int pushed on it.
      for needle in ["In the false branch of the `if` in `filter-helper` whose true branch is `[ drop result ]`, `prim seq-int.push` takes 2 values (Seq Int, Int, bottom to top). It gets, bottom to top, the result of `prim seq-int.at` from below the `if` and `result`.",
          "\"expected\":\".. Int _ Seq Int\"", "\"actual\":\".. Int _ Seq Int Int\""] do
        unless emitted.contains needle do
          fail s!"filter-helper: the report does not say {needle}: {emitted}"
      unless emitted.contains (structuredStack "expected_stack" ".. Int _ Seq Int") &&
          emitted.contains (structuredStack "actual_stack" ".. Int _ Seq Int Int") do
        fail s!"filter-helper: the envelope's stacks are not the branch's input and the stack below the condition: {emitted}"
  | _ => fail "filter-helper: expected one diagnostic"
  -- Counts and types both differ: the report names the values each branch
  -- leaves and offers no `drop`, which would still leave Int against Bool.
  branchReport "counts and types" ": g (forall ρ; ρ -- ρ r:Int^many)\n  0 1 prim < [ 1 true ] [ false ] if ;"
    ["The true branch leaves 2 values, bottom to top: `1` and `true`; the false branch leaves `false`.",
      "`1` is left below `true`"]
  -- The reports these programs got before this change: the two the eval
  -- recorded at cec3707, verbatim, and the locals-pass report that main gave
  -- longest-run from #145 on. Each must fail the checks above, or the checks
  -- prove nothing.
  let recordedBefore := [
    ("longest-run at cec3707", "code: firth.type.branch-mismatch\nmessage: The two branches of `if` in `main` leave different stacks.\nexpected: ρ\nactual: .. Int\nhint: Both branches must leave the same number and types of values. Expected ρ, found .. Int.", longestRun),
    ("keep-positive at cec3707", "code: firth.type.branch-mismatch\nmessage: The two branches of `if` in `keep-positive-loop` leave different stacks.\nexpected: Int\nactual: Seq Int\nhint: Both branches must leave the same number and types of values. Expected Int, found Seq Int.", keepPositive),
    ("longest-run at c6a964a", "The two branches of `if` in `main` leave different numbers of values: the true branch pushes 1 value, and the false branch takes 1 value from the stack below the `if` and leaves 1 value. The false branch takes 1 value from below the `if` that this code does not have: everything it was given is bound to locals or already used, so that value belongs to the caller. Push what the branch needs inside the branch, by writing a local's name or computing the value there, or remove the operation that takes it if it should not be there.", longestRun),
    ("keep-positive at c6a964a", "The false branch of `if` in `keep-positive-loop` cannot run on the stack it is given. Below the condition and the two quotations the stack is .. Seq Int Int Int, but the false branch takes .. Seq Int. The top value there is Int, but the false branch expects Seq Int. Check the order of the values the branch uses (`swap` exchanges the top two), or what was pushed before the condition.", keepPositive),
    ("longest-run on main", "The two branches of `if` leave different numbers of values: the true branch leaves 1 more value than it takes, and the false branch leaves as many values as it takes. Both branches run on the same stack and must leave the same number and types of values, so that the code after the `if` finds the stack it expects. Change one branch, for example by pushing or dropping a value, until both leave the same stack.", longestRun)]
  for (label, report, needles) in recordedBefore do
    unless needlesMissing report needles do
      fail s!"{label}: the recorded report from before this change passes the branch checks"
  -- The type checker's own report of a depth mismatch, which erasure does
  -- not see when the program has no `locals` and no word: both branch stacks,
  -- with their types, and the value to drop or push.
  let lit (column : Nat) (literal : Firth.Interpreter.Literal) : Firth.Elaborator.LocatedKernel :=
    { span := span 1 column (column + 1), atom := .lit literal }
  let twoInts := Firth.Interpreter.Program.cons (.lit (.int 1)) (.cons (.lit (.int 2)) .empty)
  let oneInt := Firth.Interpreter.Program.cons (.lit (.int 3)) .empty
  match Firth.Elaborator.StackEffect.infer { literal := Firth.Elaborator.StackEffect.defaultLiteralType } [lit 1 (.bool true),
      { span := span 1 3 4, atom := .quotation twoInts },
      { span := span 1 5 6, atom := .quotation oneInt },
      { span := span 1 7 9, atom := .ifThenElse }] with
  | .ok _ => fail "an if whose branches leave 2 and 1 values was accepted"
  | .error diagnostic =>
      let emitted := encodeStackEffectDiagnostic (context "branch-depth") diagnostic
      expectValidCode "branch depth" "firth.type.branch-mismatch" emitted
      for needle in ["the true branch leaves .. Int Int and the false branch leaves .. Int",
          "The true branch leaves 1 more value than the false branch (Int on top)",
          "Either add `drop` at the end of the true branch, or push a value of the same type at the end of the false branch (for example `0`)"] do
        unless emitted.contains needle do
          fail s!"branch depth: the report does not say {needle}: {emitted}"
      -- The compared stacks stay in the structured fields: the true branch's
      -- output as expected, the false branch's as actual.
      unless emitted.contains "\"expected\":\".. Int Int\"" && emitted.contains "\"actual\":\".. Int\"" &&
          emitted.contains (structuredStack "expected_stack" ".. Int Int") &&
          emitted.contains (structuredStack "actual_stack" ".. Int") do
        fail s!"branch depth: expected is not the true branch's output or actual is not the false branch's: {emitted}"
  -- The same in the type checker, which does know the types: when the values
  -- both branches leave differ, it offers no drop or push, and says where
  -- they differ.
  let intBool := Firth.Interpreter.Program.cons (.lit (.int 1)) (.cons (.lit (.bool true)) .empty)
  let bool := Firth.Interpreter.Program.cons (.lit (.bool false)) .empty
  match Firth.Elaborator.StackEffect.infer { literal := Firth.Elaborator.StackEffect.defaultLiteralType } [lit 1 (.bool true),
      { span := span 1 3 4, atom := .quotation intBool },
      { span := span 1 5 6, atom := .quotation bool },
      { span := span 1 7 9, atom := .ifThenElse }] with
  | .ok _ => fail "an if whose branches leave Int Bool and Bool was accepted"
  | .error diagnostic =>
      let emitted := encodeStackEffectDiagnostic (context "branch-depth-types") diagnostic
      expectValidCode "branch depth and types" "firth.type.branch-mismatch" emitted
      unless emitted.contains "the top value of the values both leave is Int after the true branch and Bool after the false branch" &&
          !emitted.contains "add `drop`" do
        fail s!"branch depth and types: the report offers a drop or does not say where the values differ: {emitted}"

  -- A quotation of unknown effect still gives untracked-local, now naming
  -- the atom that lost track and its line.
  let unknownSource := ": call-unknown-effect\n  (forall ρ; ρ z:Int^many a:Int^many b:Int^many -- ρ z:Int^many r:Int^many)\n  locals { a b } { a [ 1 prim + ] [ call ] call b prim - };"
  match elaboratePipeline pipelineContext unknownSource agentConfig with
  | .failure [envelope] =>
      let emitted := encode envelope
      expectValidCode "unknown effect" "firth.elaboration.untracked-local" emitted
      if emitted.contains "used after `call` on line 3 ran a quotation" then pure ()
      else fail s!"an untracked local did not name the atom that lost track: {emitted}"
  | _ => fail "unknown-effect result was not singular"

  -- A quotation that loses track inside its own body, run later: the
  -- message names the inner `call` (line 3), not the outer one (line 4).
  let innerSource := ": g (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)\n  locals { a b } {\n    a [ [ 1 prim + ] [ call ] call ]\n    call b prim - } ;"
  match elaboratePipeline pipelineContext innerSource agentConfig with
  | .failure [envelope] =>
      let emitted := encode envelope
      expectValidCode "inner unknown effect" "firth.elaboration.untracked-local" emitted
      unless emitted.contains "used after `call` on line 3 ran a quotation" do
        fail s!"an untracked local did not name the inner call: {emitted}"
  | _ => fail "inner-unknown-effect result was not singular"

  -- The same quotation bound to a local and run from it, once and through a
  -- copy made for a second use: the local keeps where its body lost track,
  -- so the message still names the inner `call` on line 3, not the `call`
  -- that runs the local on line 5.
  for (label, use) in [("bound", "q call"), ("copied", "q q drop call")] do
    let source := s!": g (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)\n  locals \{ a b } \{\n    a [ [ 1 prim + ] [ call ] call ]\n    locals \{ q } \{\n      {use} b prim - } } ;"
    match elaboratePipeline pipelineContext source agentConfig with
    | .failure [envelope] =>
        let emitted := encode envelope
        expectValidCode s!"{label} unknown effect" "firth.elaboration.untracked-local" emitted
        unless emitted.contains "used after `call` on line 3 ran a quotation" do
          fail s!"{label}: an untracked local did not name the inner call: {emitted}"
    | _ => fail s!"{label}: unknown-effect result was not singular"

  -- A word typed `ρ -- ρ2` may leave a stack of any depth, so a branch
  -- running it has no exact effect and erasure does not refuse the `if`;
  -- the type checker accepts this program, as it did before the refusal.
  let rowSource := ": w (forall ρ ρ2; ρ -- ρ2) w ;\n: main (forall ρ; ρ -- ρ r:Int^many) true [ w ] [ 1 ] if ;"
  match elaboratePipeline pipelineContext rowSource agentConfig with
  | .success _ => pure ()
  | .failure envelopes =>
      fail s!"a branch running a row-changing word was refused: {envelopes.map encode}"
  -- The same through a quotation that calls one, and through `compose`:
  -- both are accepted outright, as on main.
  for (label, body) in [("nested", "true [ [ w ] call ] [ 1 ] if"),
      ("composed", "true [ w ] [ ] compose [ 1 ] if")] do
    let source := s!": w (forall ρ ρ2; ρ -- ρ2) w ;\n: main (forall ρ; ρ -- ρ r:Int^many) {body} ;"
    match elaboratePipeline pipelineContext source agentConfig with
    | .success _ => pure ()
    | .failure envelopes =>
        fail s!"{label}: a branch running a row-changing word was refused: {envelopes.map encode}"

  -- A name that is not in the stack effect keeps the general hint, which
  -- now also mentions `locals`.
  match elaboratePipeline pipelineContext ": double (forall ρ; ρ n:Int^many -- ρ r:Int^many) 2 prim * dobule ;" with
  | .failure [envelope] =>
      let emitted := encode envelope
      if !emitted.contains "stack effect" && emitted.contains "bind it as a local with `locals" then pure ()
      else fail s!"a misspelt word got the stack-effect hint: {emitted}"
  | _ => fail "misspelt-word result was not singular"

  -- Every hint that lists primitives lists all of them. The expected names
  -- are written out here, not read from `languagePrimitives`, so a hint
  -- that falls behind the language fails.
  let everyPrimitive := ["+", "-", "*", "<", "=", "<=", ">", ">=", "div", "mod", "and", "or", "not",
    "seq-int.empty", "seq-int.len", "seq-int.at", "seq-int.push", "seq-int.set",
    "seq-bool.empty", "seq-bool.len", "seq-bool.at", "seq-bool.push", "seq-bool.set",
    "seq.empty", "seq.len", "seq.at", "seq.push", "seq.set", "seq.slice", "seq.concat",
    "text.len", "text.at", "text.slice", "text.concat", "text.eq", "text.lt", "text.to-bytes",
    "text.from-bytes", "io.read-line", "io.read-all", "io.write-out", "io.write-err",
    "io.arg-count", "io.arg", "io.read-file", "io.write-file"]
  -- The list is the checker's: each name has a signature in the agent Gamma,
  -- which refuses a name that is not a primitive.
  for name in everyPrimitive do
    if (Elaborate.gammaTyping.primitive name).isNone || (Elaborate.gammaErasure.primitive name).isNone then
      fail s!"`prim {name}` is listed but the agent Gamma has no signature for it"
  if (Elaborate.gammaTyping.primitive "nope").isSome then
    fail "the agent Gamma gave `prim nope` a signature"
  if (Elaborate.gammaErasure.primitive "nope").isSome then
    fail "the agent erasure Gamma gave `prim nope` a signature"
  let listsEvery (label emitted : String) : IO Unit := do
    for name in everyPrimitive do
      unless emitted.contains s!"`prim {name}`" do
        fail s!"the {label} hint leaves out `prim {name}`: {emitted}"
  match elaboratePipeline pipelineContext ": bad ( -- ) prim nope ;" with
  | .failure [envelope] => listsEvery "unresolved-effect" (encode envelope)
  | _ => fail "unresolved-effect result was not singular"
  match elaboratePipeline pipelineContext ": bad ( -- ) missing ;" with
  | .failure [envelope] => listsEvery "unresolved-name" (encode envelope)
  | _ => fail "unresolved-name result was not singular"
  -- The checker's own unknown-word and unknown-primitive hints, for a
  -- diagnostic the type checker reports itself rather than the resolver.
  let unknownWord : Firth.Elaborator.StackEffect.Diagnostic := {
    code := "firth.name.unknown-word", primary := span 1 14 21, state := .empty
    subject := some "missing", word := some "bad" }
  listsEvery "unknown-word" (encodeStackEffectDiagnostic (context "unknown-word") unknownWord)
  let unknownPrimitive : Firth.Elaborator.StackEffect.Diagnostic := {
    code := "firth.name.unknown-primitive", primary := span 1 14 23, state := .empty
    subject := some "prim nope", word := some "bad" }
  listsEvery "unknown-primitive"
    (encodeStackEffectDiagnostic (context "unknown-primitive") unknownPrimitive)
  if languagePrimitives.length != everyPrimitive.length then
    fail s!"the language has {languagePrimitives.length} primitives but this test lists {everyPrimitive.length}; add the new ones above"
  runClosedCalleeTests
  runDeclaredInputsTests
  runCallAccountTests
  runMovedLiteralTests
  runExtraValueTests
  runPrimitiveRolesTests
  runSourceTypeTests
  runWorldPrimitiveTests
  runEveryErrorTests
  runMessageTests
  runAssumesTests

end Firth.Agent.Test
