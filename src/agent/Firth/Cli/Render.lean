import Lean.Data.Json
import agent.Firth.Agent.ElaboratorDiagnostics
import agent.Firth.Cli.Pipeline

/-!
Readable text for the checker's and the compiler's answers.

A diagnostic is shown as

```
path/to/file.firth:6:12: error: <message>
   6 |   0 prim > prim + ;
     |            ^^^^^^
  word: <word>
  expected: <stack>
  actual: <stack>
  hint: <hint>
  code: <diagnostic code>
```

The first line has the `file:line:column:` form editors recognise. Lines and
columns are the checker's own: both start at 1, and a column counts Unicode
scalar values (characters), not bytes, so the caret sits under the right
character after `ρ` or `é`. A tab before the caret is copied, so the caret
lines up however the terminal shows tabs. Characters that a terminal draws
two cells wide are not measured; the caret is placed by character count.
Control characters, U+2028 and U+2029, which some readers take as a line
break, are written as `\uXXXX` in every line, and the caret allows for it.

Every field comes from the diagnostic envelope (`dec.agent-diagnostic-envelope`)
or, for a lint warning, from `Firth.Agent.warningExplanation`. Nothing is
inferred here: a field the diagnostic does not carry is not shown.
-/

namespace Firth.Cli.Render

open Lean
open Firth.Cli.Compare
open Firth.Cli.Pipeline (printableLine)

/-- Renders a value of `message_params` (or of a nested object) if it is a
string, as the eval harness's `readable` view reads them. -/
private def param (params : Json) (key : String) : Option String :=
  match member params key with
  | some (.str value) => if value.isEmpty then none else some value
  | _ => none

private def position (range : Json) (key : String) : Option (Nat × Nat) := do
  let point ← member range key
  let line ← (member point "line").bind asInt?
  let column ← (member point "column").bind asInt?
  if line < 1 || column < 1 then none else pure (line.toNat, column.toNat)

/-- The excerpt under a diagnostic: the source line and a caret line under
the columns from `start` to `stop` (exclusive), or to the end of the line
when the range runs onto later lines. Empty when the line does not exist. -/
def excerpt (text : String) (start : Nat × Nat) (stop : Option (Nat × Nat)) : List String :=
  let lines := text.splitOn "\n"
  match lines[start.1 - 1]? with
  | none => []
  | some line =>
      let line := if line.endsWith "\r" then (line.dropEnd 1).toString else line
      let chars := line.toList
      let shown (c : Char) : String := if c == '\t' then "\t" else printableLine (String.singleton c)
      let before := chars.take (start.2 - 1)
      let pad := String.join (before.map fun c => if c == '\t' then "\t" else "".pushn ' ' (shown c).length)
      let pad := pad ++ "".pushn ' ' ((start.2 - 1) - before.length)
      let available := chars.length - (start.2 - 1)
      let width := match stop with
        | some (stopLine, stopColumn) =>
            if stopLine == start.1 && stopColumn > start.2 then stopColumn - start.2
            else available
        | none => 1
      -- Each escaped character under the caret is as wide as its escape.
      let width := width + ((chars.drop (start.2 - 1)).take width).foldl
        (fun more c => more + ((shown c).length - 1)) 0
      let width := max 1 width
      let number := toString start.1
      let gutter := "".pushn ' ' number.length
      [s!" {number} | {String.join (chars.map shown)}", s!" {gutter} | {pad}{"".pushn '^' width}"]

/-- One located message: header, excerpt and the labelled fields. -/
def located (shownPath : String) (text : Option String) (severity : String)
    (start : Option (Nat × Nat)) (stop : Option (Nat × Nat)) (message : String)
    (fields : List (String × String)) : String :=
  let place := match start with
    | some (line, column) => s!"{shownPath}:{line}:{column}"
    | none => shownPath
  let header := s!"{place}: {severity}: {printableLine message}"
  let body := match start, text with
    | some start, some text => excerpt text start stop
    | _, _ => []
  "\n".intercalate (header :: body ++ fields.map fun (key, value) => s!"  {key}: {printableLine value}")

/-- Renders one diagnostic envelope. `display` maps the envelope's path to the
path to print, and `text?` finds a file's text by that same path. -/
def diagnostic (display : String → String) (text? : String → Option String)
    (envelope : Json) : String :=
  let body := (member envelope "body").getD .null
  let params := (member body "message_params").getD .null
  let code := ((member body "code").bind asStr?).getD "?"
  let severity := ((member body "severity").bind asStr?).getD "error"
  let location := (member body "location").getD .null
  let path := ((member location "path").bind asStr?) <|> ((member location "uri").bind asStr?)
  let range := (member location "range").getD .null
  let message := (param params "message").getD
    (((member body "message_key").bind asStr?).getD code)
  let fields := [("word", param params "word"), ("expected", param params "expected"),
      ("actual", param params "actual"), ("hint", param params "hint"), ("code", some code)]
    |>.filterMap fun (key, value) => value.map (key, ·)
  located ((path.map display).getD "<unknown file>") (path.bind text?) severity
    (position range "start") (position range "end") message fields

/-- Renders one lint warning of an accepted elaboration (`word`, `code`,
`source_path`, `range`). -/
def warning (display : String → String) (text? : String → Option String) (item : Json) : String :=
  let word := Firth.Elaborator.writtenName (((member item "word").bind asStr?).getD "")
  let raw := ((member item "code").bind asStr?).getD ""
  let path := ((member item "source_path").bind asStr?).getD "<unknown file>"
  let range := (member item "range").getD .null
  let hides : Option Firth.Elaborator.HiddenWord := do
    let hides ← member item "hides"
    let source := (member hides "source_path").bind asStr?
    pure { localName := ← (member hides "local").bind asStr?, word := ← (member hides "word").bind asStr?
           source := if source == some path then none else source.map display
           line := ← ((member hides "line").bind fun line => line.getNat?.toOption) }
  let (message, hint) := Firth.Agent.warningExplanation raw word hides
  let fields := (if hint.isEmpty then [] else [("hint", hint)]) ++
    [("code", Firth.Agent.warningDiagnosticCode raw)]
  located (display path) (text? path) "warning" (position range "start") (position range "end")
    message fields

/-- Renders a compiler refusal (`compile_error`: `code`, `word`, `message`).
The compiler does not report a source position, so only the file that
defines the word is named (`todo.compile-error-location`). `fileOf` takes the
word's name in the dictionary, and `shown` is how a person reads it. It is not
for the file, whose path may look like a name. -/
def compileError (display : String → String) (fileOf : String → Option String)
    (error : Json) (shown : String → String := id) : String :=
  let code := ((member error "code").bind asStr?).getD "?"
  let word := ((member error "word").bind asStr?).getD ""
  let message := shown (((member error "message").bind asStr?).getD "")
  -- An instance of a generic word is said as the source has it.
  let source := Firth.Elaborator.StackEffect.sourceWordOf word
  let named := if source == word then s!"`{shown word}`"
    else s!"`{shown source}`, compiled as `{shown word}`"
  let file := ((fileOf word).map display).getD "<unknown file>"
  located file none "error" none none s!"the compiler refused {named}: {message}"
    [("word", shown source), ("code", code)]

/-- "1 error", "2 warnings". -/
def count (n : Nat) (noun : String) : String :=
  if n == 1 then s!"1 {noun}" else s!"{n} {noun}s"

end Firth.Cli.Render
