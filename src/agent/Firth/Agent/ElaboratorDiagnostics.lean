import agent.Firth.Agent.DataDiagnostics
import agent.Firth.Agent.DiagnosticEnvelope
import elaborator.Firth.Parser
import elaborator.Firth.Erasure
import elaborator.Firth.StackEffect
import elaborator.Firth.KernelTypes
import elaborator.Firth.Pipeline
import elaborator.Firth.Monomorphise

namespace Firth.Agent

open Lean

structure EmissionContext where
  payloadId : String
  requestId : String
  source : LocationSource
  obligations : List Obligation := []
  proposedFixes : List ProposedFix := []
  related : List Related := []
  groupId : Option String := none

private def locationFromSpan (source : LocationSource)
    (span : Firth.Elaborator.Span) : Location := {
  source
  range := {
    start := { line := span.start.line, column := span.start.column }
    stop := { line := span.stop.line, column := span.stop.column } } }

private def lastSegment (code : String) : String :=
  code.splitOn "." |>.reverse |>.head?.getD "unknown"

private def messageKey (code : String) : String :=
  "diagnostic." ++ (lastSegment code).replace "-" "_"

private def namedParams (name : String) : Json :=
  .mkObj [("name", .str name)]

private def stackValue (stack : Firth.Elaborator.StackEffect.AStack) : Opaque := {
  encoding := "opaque"
  value := .mkObj [
    ("lean_repr", .str s!"{repr stack}"),
    ("firth", .str (Firth.Elaborator.StackEffect.renderStack stack))]
  displayHint := some "firth" }

private def opaqueJson (value : Opaque) : Json :=
  let fields := [("encoding", Json.str value.encoding), ("value", value.value)]
  let fields := match value.displayHint with
    | none => fields
    | some hint => fields ++ [("display_hint", .str hint)]
  .mkObj fields

private def envelope (context : EmissionContext) (body : Diagnostic) : Envelope :=
  .diagnostic context.payloadId context.requestId {
    body with
    obligations := context.obligations
    proposedFixes := context.proposedFixes
    related := context.related
    groupId := context.groupId }

private def parseCause : Firth.Elaborator.ParseCause → String
  | .lexical => "lexical"
  | .grammar => "grammar"
  | .delimiter => "delimiter"
  | .validation => "validation"

private def parseCauseData (error : Firth.Elaborator.ParseError) : Json :=
  let fields := match error.expected with
    | none => []
    | some expected => [("expected", Json.str expected)]
  let fields := match error.actual with
    | none => fields
    | some actual => fields ++ [("actual", Json.str actual)]
  .mkObj fields

private def definitionShape : String :=
  "A definition looks like `: name (forall ρ; ρ n:Int^many -- ρ r:Int^many) body;`."

/-- The language's own types, by constructor: those a literal or a pure
primitive gives (`Int`, `Bool`, `Unit`, `Text`, and `Seq` of a type of data),
and `World`, which the I/O primitives take and give back
(`dec.source-type-names`, `dec.unit-in-source`). -/
def sourceTypes : List String := ["Int", "Bool", "Unit", "Text", "Seq", "World"]

/-- Every primitive a program can write: the kernel's `surfacePrimitives`,
the one table the elaborator, the reference and the compiler share, and the
families' names (`genericPrimitives`). Hints list these, so they cannot fall
behind the language. -/
def languagePrimitives : List String :=
  Firth.Interpreter.surfacePrimitives.map (·.1) ++
    (Firth.Elaborator.genericPrimitives.map (·.1)).filter
      fun name => !(Firth.Interpreter.surfacePrimitives.map (·.1)).contains name

/-- `languagePrimitives` as a program writes them. -/
def primitiveList : String :=
  ", ".intercalate (languagePrimitives.map fun surface => s!"`prim {surface}`")

private def availablePrimitives : String :=
  s!"The primitives are {primitiveList}."

/-- The hint for a stack-effect name used as a variable. Stack-effect names
document the stack; only `locals` binds names, taking one value from the
stack for each, the last name from the top. -/
private def effectNameHint (name : String) (inputs : List String) : String :=
  let names := Firth.Elaborator.localBinders inputs
  let binders := " ".intercalate names
  let renamed := if names == inputs then "" else
    " The stack effect repeats a name and `locals` needs distinct names, so the repeats are numbered here."
  let shape := if inputs.isEmpty then "" else
    s!" To use the inputs by name, bind them first: `locals \{ {binders} } \{ ... }` takes one value from the stack for each name, the last name from the top, and they are in scope inside the second braces." ++ renamed
  if inputs.contains name then
    s!"`{name}` is a name in the word's stack effect. Stack-effect names only document the stack; they are not variables in the body." ++ shape
  else
    s!"`{name}` names an output in the word's stack effect. Stack-effect names only document the stack; leave the result on the stack instead of naming it." ++ shape

/-- What the standard library holds, for a wrong name of a file of it. `files`
is empty when the request does not say. -/
private def libraryHint (files : List String) : String :=
  if files.isEmpty then "Check the name against the files of the standard library, which come with the toolchain."
  else s!"Its files are {", ".intercalate (files.map (s!"`{·}`"))}."

private def placeOf (at_ : Firth.Elaborator.Position) : String := s!"line {at_.line}, column {at_.column}"

private def openBracket (one : Firth.Elaborator.Brackets.Open) : String := match one.role with
  | .quotation => "the `[`"
  | .localsBody => "the `{` of a `locals` body"
  | .match => "the `{` of a `match`"
  | .names => "the `{` of a list of names"
  | .sequence => "the `{` of a sequence"

/-- What a report says of brackets that do not close: where the parser met it,
which is certain, and in the hint the likely mistake, which is not. `none`
where the parser stopped at something that is no bracket and no end. -/
private def bracketParams (error : Firth.Elaborator.ParseError) (report : Firth.Elaborator.Brackets.Report) :
    Option (String × String) :=
  let word := report.word
  let found := error.actual.getD ""
  let around := match report.open.length with
    | 0 | 1 => ""
    | 2 => ", and so is one bracket around it"
    | n => s!", and so are {n - 1} brackets around it"
  let message : Option String := match report.open with
    | [] =>
        if found == "}" || found == "]" then
          some s!"`{found}` closes nothing: every bracket that `{word}` opened is closed before it."
        else if found == ":" then
          some s!"`:` starts the next definition here, but no `;` has ended `{word}`."
        else if error.actual.isNone then some s!"The source ends here, but no `;` has ended `{word}`."
        else none
    | one :: _ =>
        let still := s!"{openBracket one} at {placeOf one.span.start} is still open{around}."
        if found == "}" || found == "]" then
          some s!"`{found}` cannot close {openBracket one} at {placeOf one.span.start}, which is still open."
        else if found == ";" then some s!"`;` ends the definition here, but {still}"
        else if found == ":" then
          some s!"`:` starts the next definition here, but no `;` has ended `{word}`, and {still}"
        else if error.actual.isNone then
          some s!"The source ends here, but no `;` has ended `{word}`, and {still}"
        else none
  let likely (repair : Firth.Elaborator.Brackets.Repair) : String :=
    let place := placeOf repair.start
    -- As it is written: `} };`.
    let run := (" ".intercalate repair.run).replace " ;" ";"
    let such := s!"among the closing brackets that start at {place}"
    -- A very long run is no help to copy.
    let write := if repair.run.length > 40 then "." else s!": write them as `{run}`."
    match repair.change with
    | .missing closer =>
        if repair.written then s!"Likely one `{closer}` is missing {such}{write}"
        else s!"Likely one `{closer}` is missing after {quoted repair.after}, at {place}: write `{run}` there."
    | .surplus closer =>
        if repair.run.all (· == ";") then s!"Likely the `{closer}` at {place} is one too many: remove it."
        else s!"Likely there is one `{closer}` too many {such}{write}"
    | .instead written meant => s!"Likely a `{written}` stands where a `{meant}` belongs {such}{write}"
    | .swapped first second => s!"Likely `{first}` and `{second}` are in the wrong order {such}{write}"
  let ends := if found == ";" then "A `;` in a word's body always ends the word. " else ""
  -- When the brackets after a `;` already close what it left open.
  let early := error.closedBy.map fun (closer, span, fix) =>
    let closes := s!"The brackets after this `;` {if fix == .delete then "already " else ""}close everything still open, up to the `{closer}` on line {span.start.line}"
    match fix with
    | .delete => s!"{closes}, so delete this `;` and keep the `;` that ends the word after that `{closer}`."
    | .move => s!"{closes}, but no `;` ends the word after it, so move this `;` to just after that `{closer}`."
    | .endAfterBody => s!"{closes}, and the body goes on after it with no `;` to end the word, so delete this `;` and end the word with `;` after its last item."
  let openOnes :=
    let shown := (report.open.take 6).map fun one => s!"{openBracket one} at {placeOf one.span.start}"
    let more := if report.open.length > 6 then s!"; and {report.open.length - 6} more" else ""
    s!"Close each open bracket first, innermost first. Open here: {"; ".intercalate shown}{more}."
  let where_ := match report.open with
    | [] => "Remove a closing bracket that is not meant, or open the one it was to close."
    | one :: _ =>
        let closer := if one.role == .quotation then "]" else "}"
        s!"{openOnes} If it is the `{closer}` of the innermost that is missing, it belongs between there and here."
  message.map fun message => (message, ends ++ if let some early := early then early else match report.outcome with
    | .unended after place checked => s!"End the word with `;` after {quoted after}, at {placeOf place}." ++
        if checked then s!" With that, `{word}` type-checks." else ""
    | .likely repair alone => likely repair ++ s!" With that, `{word}` type-checks." ++
        if alone then "" else " It does with other single changes too; this one fits the indentation of the lines best."
    | .several => s!"More than one single change of a closing bracket would make `{word}` type-check, so none is suggested. {where_}"
    | .noneFits => s!"No single change of a closing bracket that was tried makes `{word}` type-check: there may be another mistake in it. {where_}"
    | .untried => where_)
where
  quoted (item : String) : String := if item == "a literal" then item else s!"`{item}`"

/-- A plain-language sentence and a repair hint for a syntax or name error. -/
private def parseParams (error : Firth.Elaborator.ParseError) : Json :=
  let actual := error.actual.map (s!"`{·}`") |>.getD "the end of the input"
  let fallback : String × String :=
    let expected := match error.expected with
      | some expected => s!", expected `{expected}`"
      | none => ""
    -- Only a report at the end of the input has no text of its own.
    let message := match error.actual with
      | some _ => s!"Unexpected {actual}{expected}."
      | none =>
          if error.code == "firth.syntax.unexpected-eof" then s!"The input ends here{expected}."
          else s!"This is not valid here ({(lastSegment error.code).replace "-" " "}){expected}."
    (message, definitionShape)
  let written := error.actual.getD "name"
  let generatedNote := if (written.splitOn ".").any (·.front.isUpper) then
      "A record `R` declares `R` and the words `R.pack`, `R.unpack`, and `R.f`, `R.set-f` and `R.update-f` for each field `f`; a variant `V` declares `V`, and `V.c` and `V.is-c` for each case `c`. " else ""
  let undefined (actual : String) : String × String :=
    (s!"{actual} is not a defined word, primitive or local.",
      "Define it (definitions may appear in any order), fix the spelling, or bind it as a local with `locals { name } { ... }`. Primitives are written with `prim`: " ++
        primitiveList ++ ". " ++ definitionShape)
  let known := (error.brackets.bind (bracketParams error)).orElse fun _ => declarationExplanation error
  let (message, hint) : String × String := if let some explanation := known then explanation else
    match error.code with
    | "firth.syntax.invalid-escape" =>
        ("This escape is not one that can be written here.",
          "A string takes the escapes `\\\\`, `\\\"`, `\\n`, `\\r` and `\\t`. A character literal takes none, since it is the `Int` of its code point: write the number, `10` for a newline, `9` for a tab and `13` for a carriage return.")
    | "firth.name.unresolved" =>
        match error.actual, error.effectInputs ++ error.effectOutputs with
        -- A case or a field by its name alone.
        | some _, [] => if error.listed.isEmpty then undefined actual else
            (s!"{actual} is not a defined word, primitive or local.",
              s!"The operation of a declared type is written with the type's name: {" or ".intercalate (error.listed.map (s!"`{·}`"))}.")
        | some name, _ :: _ =>
            (s!"{actual} is not a defined word, primitive or local.",
              effectNameHint name error.effectInputs)
        | none, _ => undefined actual
    | "firth.name.locals-order" =>
        let names (list : List String) : String := s!"`locals \{ {" ".intercalate list} }`"
        let received (pairs : List (String × String × Firth.Elaborator.StackEffect.AType)) : String :=
          ", ".intercalate (pairs.map fun (name, input, type) =>
            if name == input then s!"`{name}` the value named `{input}` ({Firth.Elaborator.StackEffect.renderType type})"
            else s!"`{name}` the value the stack effect calls `{input}` ({Firth.Elaborator.StackEffect.renderType type})")
        let described := error.localsBlocks.map fun block =>
          s!"{names (block.pairs.map (·.1))} in `{block.word}` gives {received block.pairs}"
        -- Every edit stated here was applied to the word and checked by
        -- the pipeline; a block whose edit was not accepted gets no edit.
        let (checked, unchecked) := error.localsBlocks.partition (·.checked)
        -- A reordering of the same names needs no change to the body.
        let (plain, reaching) := checked.partition fun block =>
          block.renames.isEmpty && block.prelude.isEmpty
        let plainFix := if plain.isEmpty then "" else
          s!" Write {", and ".intercalate (plain.map fun block => s!"{names block.block} in `{block.word}`")}, and keep {if plain.length == 1 then "the body" else "the bodies"} as {if plain.length == 1 then "it is" else "they are"}: each name then holds the value the stack effect gives it."
        let reachingFix := reaching.map fun block =>
          let renamed := if block.renames.isEmpty then "" else
            s!" In its body, write {", ".intercalate (block.renames.map fun (name, input) => s!"`{input}` for `{name}`")}, since the new block binds {if block.renames.length == 1 then "that input" else "those inputs"} under the stack effect's {if block.renames.length == 1 then "name" else "names"}."
          let prelude := if block.prelude.isEmpty then "" else
            let count := block.prelude.length
            s!" Then start the body with `{" ".intercalate block.prelude}`: the old block left {if count == 1 then "1 value" else s!"{count} values"} on the stack for the body, and the new block binds every input, so the body pushes {if count == 1 then "the input" else "the inputs"} none of the old names stood for."
          s!" Write {names block.block} in `{block.word}`: the block takes the inputs from the top of the stack, so for each name the stack effect declares to hold the value it gives that name, the block must bind every input from the deepest such name up to the top.{renamed}{prelude}"
        let uncheckedFix := unchecked.map fun block =>
          if block.undecided then
            s!" In `{block.word}` the block that binds the inputs by their own names is {names block.block}. Whether the body can stay as it is with that block was not found out, as the check stopped at its limit." else
          s!" In `{block.word}` the body was written for the values the names hold now, so changing the block alone does not fix it: bind the inputs by their own names, as in {names block.block}, and rewrite the body so that each name is used for the value it holds."
        (s!"A `locals` block binds the word's inputs in a different order from its stack effect: " ++
            "; ".intercalate described ++ ".",
          s!"A `locals` block takes one value off the stack for each name, the last name from the top, so the names must follow the stack effect's inputs from left to right.{plainFix}{String.join reachingFix}{String.join uncheckedFix} Swapping values with `swap` would not help, because the names are what is wrong.")
    | "firth.name.not-exported" =>
        let file := error.files.head?.getD "the imported file"
        let key := error.expected.getD written
        -- A type another file declares, which `file` brings and does not export.
        let source := error.files[1]?
        -- What to do about a file that the author cannot change.
        let ofLibrary (make : String) (use : String := "Use one it exports") : String :=
          s!"`{file}` comes with the toolchain, and a file offers only what its `export` declarations list to the files that import it. " ++
            if error.exports.isEmpty then s!"It exports none: {make}."
            else s!"{use} ({", ".intercalate (error.exports.map (s!"`{·}`"))}), or {make}."
        if error.listed == ["vocabulary"] then
          (s!"The vocabulary {actual} is declared in `{source.getD file}`, and `{file}` exports nothing of it.",
            if Firth.Elaborator.inLibrary file then ofLibrary "define what you need in your own file" else
            s!"Export what this file uses of it, as in `export {key};` in `{file}`. A `use` then finds the vocabulary.") else
        if let some source := source then
          (s!"The type {actual} is declared in `{source}`. This file has it from `{file}`, which does not export it.",
            if Firth.Elaborator.inLibrary file then ofLibrary "declare the type you need in your own file" s!"Import `{source}` here, if it exports the type, or use one `{file}` exports" else
            s!"Import `{source}` here, or write `export {key};` in `{file}`. Either way `{source}` has to export it too.") else
        if ((written.splitOn ".").getLastD "").front.isUpper then
          (s!"The type {actual} is declared in `{file}`, which does not export it.",
            if Firth.Elaborator.inLibrary file then ofLibrary "declare the type you need in your own file" else
            s!"A file that imports `{file}` can name only the types it exports. Write `export {error.expected.getD written};` there, which exports the type's operations too.") else
        (s!"{actual} is defined in `{file}`, which does not export it.",
          if Firth.Elaborator.inLibrary file then ofLibrary "define the word you need in your own file" else
          s!"A file offers only the words its `export` declarations list to the files that import it. Add the word to one in `{file}`, as in `export {error.expected.getD (error.actual.getD "name")};`, or use a word it exports.")
    | "firth.name.import-not-found" =>
        let target := error.files.head?.getD (error.actual.getD "")
        if Firth.Elaborator.inLibrary target then
          (s!"The standard library has no file `{target}`.",
            libraryHint (error.files.drop 1) ++
              if (error.actual.map Firth.Elaborator.inLibrary).getD false then ""
              else " A relative path in a library file names another file of the library.")
        else
        let resolved := error.files.head?.map (s!" It names `{·}` from the source root, and") |>.getD ""
        (s!"No file of the program is at the import path {actual}.{resolved} no such file was found.",
          "An import path is relative to the directory of the file that imports it, with `/` between directories and `..` for the directory above. Check the path and the file's name.")
    | "firth.name.import-library" =>
        let path := error.files.head?.getD "std:<path>.firth"
        (if (error.actual.map Firth.Elaborator.inLibrary).getD false then
            s!"{actual} is a second name, through a link inside the standard library, of its file `{path}`."
          else s!"{actual} is a file of the standard library, which a program imports by its `std:` name.",
          s!"Write `import \"{path}\";`. The same file under two names would be two files, each defining its words.")
    | "firth.name.import-path" =>
        let written := error.actual.getD ""
        if Firth.Elaborator.inLibrary written then
          (s!"{actual} is not the name of a standard library file.",
            "After `std:` comes the file's path from the library's own directory, as in `import \"std:core.firth\";`: no `/` at the start, and no `..` that leaves the library." ++
              (if error.files.isEmpty then "" else " " ++ libraryHint error.files))
        else if written.contains ':' then
          (s!"{actual} is not an import path: the only prefix is `std:`, in lower case.",
            "Write `import \"std:core.firth\";` for a file of the standard library, and a path relative to the importing file's directory, as in `import \"lib/core.firth\";`, for one of your own.")
        else
        (s!"{actual} is not an import path.",
          "An import path is relative to the directory of the file that imports it, as in `import \"lib/core.firth\";`. It separates directories with `/`, uses only letters, digits, `.`, `_` and `-` in each part, ends in a `.firth` file name, and stays inside the source root: `..` cannot climb above it. If the file is above the root, which is the directory of the file checked unless it is given, name a directory that holds both with `--root DIR`. A file of the standard library is imported by its name there, as in `import \"std:core.firth\";`, and imports only files of the library.")
    | "firth.name.duplicate-import" =>
        let target := (error.files.head?.map (s!"`{·}`")).getD actual
        (s!"This file imports {target} more than once, here as {actual}.", "Delete all but one of the imports of that file.")
    | "firth.name.import-cycle" =>
        let around := " imports ".intercalate (error.files.map (s!"`{·}`"))
        (s!"This import closes a cycle: {around}.",
          "Files cannot import each other in a cycle. Move the words both files need into a third file, and import it from both.")
    | "firth.name.import-failed" =>
        let file := error.files.head?.getD "the imported file"
        (s!"`{file}` has errors of its own, reported with its path, so this file was not checked.",
          s!"Fix the errors in `{file}` first. This file is then checked against the words it exports.")
    | "firth.name.duplicate-export" =>
        (s!"{actual} is exported twice.", "List each word in one `export` declaration only; delete the repeat.")
    | "firth.name.duplicate-canonical" =>
        match error.files with
        | [] =>
            (s!"{actual} is defined more than once in this file. A program has one word, and one vocabulary, of each name.",
              generatedNote ++ "Rename one of the definitions, or delete the one you do not want. Words of the same name in different vocabularies are allowed, since each gets its vocabulary's prefix.")
        | [other] =>
            (s!"{actual} is also defined in `{other}`, a file of this program that exports it. An exported name has one meaning in every file that can see it.",
              s!"Rename one of the two, or put one file's words in a vocabulary (`vocab name \{ ... }`), which gives them the keys `name.{error.actual.getD "word"}`.")
        | files =>
            (s!"Two files of this program both export {actual}: {" and ".intercalate (files.map (s!"`{·}`"))}. A program has one exported word or type of each name.",
              s!"Rename it in one of the files, put one file's words in a vocabulary (`vocab name \{ ... }`), which gives them the keys `name.{error.actual.getD "word"}`, or take it out of an `export` if no other file needs it: a name that a file does not export clashes with no other file's.")
    | "firth.internal.private-name" =>
        (s!"The elaborator joined this file to {", ".intercalate (error.files.map (s!"`{·}`"))} and left {actual} with two meanings, or reachable from outside its file.",
          "This is a defect of the elaborator, not of the program. Renaming the word may avoid it.")
    | "firth.refinement.unsupported-source" =>
        (s!"The stack effect of {actual} has a refinement `\{ ... }` here, and the checker does not check refinements written in source yet, so the word is refused rather than accepted unchecked.",
          "Delete the `{ ... }` after the type, as in `n:Int^many` for `n:Int^many{n > 0}`. A property of the word's results can be stated and proved in Lean instead (see `src/proofs/README.md`).")
    | "firth.syntax.misplaced-import" =>
        ("`import` is only allowed at the start of a file, before any other declaration.",
          "Move every `import \"path\";` to the top of the file, outside any vocabulary.")
    | "firth.syntax.misplaced-export" =>
        ("`export` is only allowed at the top level of a file, not inside a vocabulary.",
          "Move it after the vocabulary's closing `}` and name each word by its full key, as in `export core.identity;`.")
    | "firth.syntax.parenthesis-in-body" =>
        (s!"{actual} is not allowed in a word's body: parentheses only enclose the stack effect after the word's name.",
          "Pass values to an operation by pushing them in the order it takes them, with no grouping: write `n 1 prim +`, not `(n 1 prim +)`, and `xs i 1 prim + f`, not `xs (i 1 prim +) f`. To keep code to run later, quote it with `[ ... ]`. A comment is written `(* ... *)`, or `\\` to the end of the line.")
    -- Any other is about the brackets still open (`bracketParams`).
    | "firth.syntax.definition-ended-early" =>
        ("`;` ends the definition here, but a bracket is still open.",
          "A `;` in a word's body always ends the word. Close each open bracket first, innermost first.")
    | "firth.syntax.invalid-item" =>
        (s!"{error.actual.map (s!"`{·}`") |>.getD "This"} cannot start an item in a word's body.", definitionShape)
    | "firth.syntax.overlong-character" =>
        ("A character literal holds exactly one character between its quotes, as in `'a'`.",
          "Write exactly one character between the quotes, and close the literal with `'`.")
    -- A name being given, not one being used (`qualified name`).
    | "firth.syntax.invalid-name" | "firth.syntax.invalid-stack-name" =>
        if written == "unit" && error.expected == some "qualified name" then
          ("`unit` is the one value of `Unit`, and it cannot stand here.", "Where a type belongs, write `Unit`.")
        else if Firth.Elaborator.reservedWord written &&
            ["word name", "stack item"].contains (error.expected.getD "") then
          (s!"{actual} is a word of the language, so nothing else can have that name.",
            (if ["true", "false"].contains written then s!"It is a value of `Bool`. "
              else if written == "unit" then "It is the one value of `Unit`. " else "") ++
              "Rename it everywhere it appears, to a name the file does not already use." ++
              (if written == "unit" && error.expected == some "stack item" then
                " If its type was meant, as in `Seq Unit`, write `Unit`." else ""))
        else fallback
    | "firth.syntax.underscore-in-name" =>
        let written := error.actual.getD "This name"
        -- No rename is the fix (`whiteTook` checks as well as `white-took`),
        -- so `-` for `_` is only an example, and none is given when the file
        -- already uses that name.
        (s!"`{written}` is not a name: a name cannot contain `_`.",
          match error.expected with
          | some renamed => s!"Rename it everywhere it appears, for example as `{renamed}`."
          | none => "Rename it everywhere it appears, to a name the file does not already use.")
    | "firth.syntax.unnamed-stack-item" =>
        let type := error.actual.getD "Int"
        -- `Seq` alone, or over anything but `Int` or `Bool`, is no type
        -- either, so the example gives the two that are.
        let notSequence := error.unnamedType.any fun tree => tree.head? == some "Seq" &&
          (Firth.Elaborator.StackEffect.unknownPart
            Firth.Elaborator.StackEffect.sourceTypeTable tree).isSome
        let shown := if notSequence then "`name:Seq Int` or `name:Seq Bool`"
          else s!"`{error.expected.getD s!"name:{type}"}`"
        (s!"`{type}` here is a type with no name: every item in a stack effect is written `name:Type`.",
          s!"Give it a name, as in {shown}. Any name will do: stack-effect names only document the stack.")
    | "firth.syntax.unterminated-quotation-type" =>
        let next := match error.expected with
          | some "--" => "its `--` and the values it leaves"
          | _ => "its closing `]`"
        (s!"The type of a quotation that starts here is missing {next}.",
          "Write what the quotation takes, `--` and what it leaves between brackets, as in `f:[ x:Int -- y:Int ]`; `f:[ x:Int -- ]` leaves nothing.")
    | "firth.syntax.invalid-type-binder" =>
        (s!"{actual} cannot be bound by `forall`: it is neither a row nor a type variable.",
          "A type variable is one capital letter, then digits if there are any, as in `forall ρ T U1;`. A row is `ρ`, then letters, digits or `-` if there are any.")
    | "firth.syntax.duplicate-type-variable" =>
        (s!"{actual} is bound twice by this `forall`.", "Bind each type variable once.")
    | "firth.syntax.usage-on-type-variable" =>
        (s!"A usage cannot be written on the type variable {actual}.",
          s!"Write {actual} alone. The type a call puts in its place has its own usage, and whether the word copies or drops such values is read from its body.")
    | "firth.syntax.ambiguous-quotation-row" =>
        (s!"{error.expected.map (s!"`{·}`") |>.getD "This quotation type"} does not say which row the quotation runs on, and this word has more than one ({error.actual.getD "ρ"}).",
          "Write the row first on both sides of the quotation's type, as in `f:[ ρ x:Int -- ρ ]`: the word's own row for a quotation that runs on the caller's stack.")
    | "firth.syntax.one-sided-quotation-row" =>
        (s!"This quotation type names the row {actual} on one side of its `--` only.",
          s!"Write a row on both sides, as in `[ ρ x:Int -- ρ ]`, or on neither.")
    | "firth.syntax.misplaced-quotation-row" =>
        (s!"The row {actual} is not the first item on its side of this quotation type.",
          "A row stands for the rest of the stack, so it comes before every value, as in `[ ρ x:Int -- ρ y:Int ]`.")
    | "firth.syntax.refinement-in-quotation-type" =>
        ("A refinement is written inside a quotation's type, where none is allowed.", "Remove it.")
    | "firth.syntax.unbound-row" =>
        (s!"The row {actual} is not bound in this stack effect.",
          s!"Name it after `forall`, as in `(forall {error.actual.getD "ρ"}; ...)`, or use a row that is bound there.")
    | "firth.syntax.quote-in-name" =>
        (s!"{error.actual.map (s!"`{·}`") |>.getD "This name"} is not a name: a name cannot contain `'`.",
          "Rename it without the `'`, for example `q'` as `q2`, and use the new name everywhere the old one appears.")
    | "firth.syntax.usage-in-type-argument" =>
        (s!"{error.actual.map (s!"`{·}`") |>.getD "A usage"} is written inside a type argument, but a usage belongs to a whole stack item.",
          "Write the usage once, after the item's whole type, as in `xs:Seq Int^linear`, or leave it out for `^many`.")
    | _ => fallback
  let message := message ++ match error.more with
    | 0 => ""
    | 1 => " One more declaration of this file has a syntax error, not listed here."
    | more => s!" {more} more declarations of this file have syntax errors, not listed here."
  let hint := if error.unchecked.isEmpty then hint else
    let names := (error.unchecked.take 8).map (s!"`{·}`")
    let rest := if error.unchecked.length > 8 then s!" and {error.unchecked.length - 8} more" else ""
    (if hint.isEmpty then "" else hint ++ " ") ++
      s!"Not checked until this is read, because they call this word: {", ".intercalate names}{rest}."
  .mkObj ([("message", .str message), ("hint", .str hint)] ++ (error.word.map fun word => ("word", Json.str word)).toList)

def parserEnvelope (context : EmissionContext)
    (error : Firth.Elaborator.ParseError) : Envelope :=
  envelope context {
    code := error.code
    severity := "error"
    messageKey := messageKey error.code
    messageParams := parseParams error
    location := locationFromSpan context.source error.primary
    cause := { kind := parseCause error.cause, data := parseCauseData error }
    expectedStack := none
    actualStack := none }

def encodeParseError (context : EmissionContext)
    (error : Firth.Elaborator.ParseError) : String :=
  encode (parserEnvelope context error)

private structure ErasureDiagnostic where
  code : String
  cause : String
  params : Json
  span : Firth.Elaborator.Span

/-- Labels joined as a reader would list them: `a`, `a and b`, `a, b and c`. -/
private def listing (labels : List String) : String :=
  match labels.reverse with
  | [] => "nothing"
  | [one] => one
  | last :: rest => s!"{", ".intercalate rest.reverse} and {last}"

private def valueCount (count : Nat) : String :=
  if count == 1 then "1 value" else s!"{count} values"

/-- Where a checked edit is, as "on line L", or "on line L, column C" when
the text it replaces is found more than once there. -/
private def editPlace (line : Nat) : Option Nat → String
  | some column => s!"on line {line}, column {column}"
  | none => s!"on line {line}"

/-- What a checked edit leads to, as the sentence ending a hint: the word
then checks, where its next error is, or that this is not known. -/
private def editOutcome (word : String) (after : Firth.Elaborator.AfterEdit) : String :=
  if word.isEmpty then "" else match after with
  | .checks => s!" With that edit `{word}` checks."
  | .nextError line column => s!" With that edit, the next error in `{word}` is at line {line}, column {column}."
  | .undecided => s!" With that edit, `{word}` was not checked to the end: the check stopped at its limit."

/-- The message and hint for a refused `if` from the account of what each
branch does, value by value (`Account`). A branch that takes a value that is
not there is explained by the operation that takes it; branches that leave
different numbers of values, by what each leaves. `none` when the account
adds nothing, as when the branches differ only in types. -/
private def accountExplanation (word : String) (account : Firth.Elaborator.IfAccount)
    (cannotRun : Option (Bool × List Firth.Elaborator.StackEffect.AType) := none) : Option (String × String) :=
  let inWord := if word.isEmpty then "" else s!" in `{word}`"
  let which := s!"the `if`{inWord} whose true branch is `{account.trueSource}`"
  let noEvening := "Adding a `drop` or pushing values to even out the branches would only move the mistake."
  let short (name : String) (branch : Firth.Elaborator.BranchAccount) :=
    (branch.reach.filter (·.missing > 0)).map (name, ·)
  let place (name : String) := if name == "true" then s!"In the true branch `{account.trueSource}` of the `if`{inWord}"
    else s!"In the false branch of {which}"
  -- A branch the checker says cannot run on the stack below the `if`, whose
  -- first operation that reaches below it finds every value it takes: the
  -- values are there but not the ones it takes, so say what it gets. Only
  -- when that operation declares the types it takes, and the ones it
  -- declares for the values from below are not what the stack below the
  -- `if` holds there. A `dup` or `swap` takes values of any type, and an
  -- operation whose types are met is not the one the branch fails on, so a
  -- later operation is to blame and the checker's own account is kept.
  -- (The checker's inferred input for the branch adds nothing here: every
  -- declared word and primitive type is monomorphic, so at those positions
  -- it is exactly the types the operation declares.)
  let wrongValues : Option (String × Firth.Elaborator.BranchReach) := cannotRun.bind fun (onTrueBranch, below) =>
    let name := if onTrueBranch then "true" else "false"
    let branch := if onTrueBranch then account.onTrue else account.onFalse
    let blamed (reach : Firth.Elaborator.BranchReach) : Bool :=
      let count := reach.below.length
      reach.missing == 0 && reach.inputs.length == reach.count && count > 0 &&
        count ≤ below.length &&
        ((reach.inputs.take count).zip (below.drop (below.length - count))).any fun (input, there) =>
          !input.type.sameShown there
    (branch.reach.filter blamed).map (name, ·)
  match wrongValues with
  | some (name, reach) =>
      let takes := if reach.inputs.isEmpty then s!"takes {valueCount reach.count}"
        else s!"takes {valueCount reach.count} ({", ".intercalate (reach.inputs.map (·.render))}, bottom to top)"
      let gets := (reach.below.map (s!"{·} from below the `if`")) ++ reach.own
      some (s!"{place name}, {reach.operation} {takes}. It gets, bottom to top, {listing gets}.",
        s!"Both branches start from the stack below the `if`, so a value {reach.operation} takes from there must be the one it expects at that position. Check that it gets the values it should, in its order, and push the ones it should use inside the branch, for example by writing the locals that hold them.")
  | none =>
  match short "true" account.onTrue <|> short "false" account.onFalse with
  | some (name, reach) =>
      let needs := if reach.inputs.isEmpty then s!"needs {valueCount reach.count}"
        else s!"needs {valueCount reach.count} ({", ".intercalate (reach.inputs.map (·.render))})"
      let own := if reach.own.isEmpty then "has pushed nothing before it"
        else s!"has pushed only {valueCount reach.own.length} before it ({listing reach.own})"
      let why := if reach.inLocals then "everything the word was given is bound to locals or already used"
        else "the word's inputs are used up, and what lies below them belongs to the caller"
      let notThere := if reach.missing == 1 then "is not there" else "are not there"
      -- Once a value is missing, nothing is left below the `if`, so every
      -- value the branch took from there was taken by this operation or an
      -- earlier one.
      let branch := if name == "true" then account.onTrue else account.onFalse
      let earlier := branch.took.take (branch.took.length - reach.below.length)
      let already := if earlier.isEmpty then ""
        else s!"Earlier in the branch, {listing earlier} {if earlier.length == 1 then "was" else "were"} already taken from below the `if`. "
      let below := if reach.below.isEmpty then
          s!"{already}The remaining {valueCount reach.missing} would come from below the `if`, where there {if reach.missing == 1 then "is none" else "are none"}: {why}."
        else
          s!"{already}It would take {listing reach.below} from below the `if`, and {valueCount reach.missing} more that {notThere}: {why}."
      let hint := if reach.inputs.isEmpty then
          s!"Check whether {reach.operation} belongs in this branch: the values it would work on are not there. Remove it, or push the values it should work on first. {noEvening}"
        else if reach.own.isEmpty then
          s!"Push every value {reach.operation} takes inside the branch, just before it and in this order: {", ".intercalate (reach.inputs.map (·.render))}, for example by writing the locals that hold them. If {reach.operation} should not be in this branch, remove it. {noEvening}"
        else
          -- The branch's own values are the top of what the operation
          -- takes, but which inputs the author left out is told by their
          -- types: `1` before `prim seq-int.push` stands for the last
          -- input, `xs 1` before a word taking `xs:Seq Int n:Int b:Bool` for
          -- the first two. The hint says where the missing inputs go only
          -- when the pushed values, in their order, fit the inputs in one
          -- way alone, and that way is the first or the last inputs;
          -- otherwise it does not choose.
          let pushed := reach.own.length
          let lacking := reach.count - pushed
          let one := pushed == 1
          -- The ways to fit `own` in order among `inputs`, counted up to 2.
          let rec fits : List (Option Firth.Elaborator.StackEffect.AType) →
              List Firth.Elaborator.StackEffect.AType → Nat
            | [], _ => 1
            | _ :: _, [] => 0
            | own@(value :: rest), input :: inputs =>
                let here := if value == some input then fits rest inputs else 0
                if here ≥ 2 then 2 else min 2 (here + fits own inputs)
          let inputTypes := reach.inputs.map (·.type)
          let unique := inputTypes.length == reach.count && fits reach.ownTypes inputTypes == 1
          let asLast := unique && reach.ownTypes == (inputTypes.drop lacking).map some
          let asFirst := unique && reach.ownTypes == (inputTypes.take pushed).map some
          let order := s!"Make the branch push, just before {reach.operation}, exactly the values it takes, in this order: {", ".intercalate (reach.inputs.map (·.render))}. The branch already pushes {listing reach.own}"
          let keep := s!"keep {if one then "it" else "each"} where it has that type and replace it where it does not"
          let them := if one then "it" else "them"
          -- Checked by the pipeline (`missingEdit`): the inputs lacking
          -- are named like locals in scope of their types.
          let named (first : Bool) := match account.edit with
            | some { fix := .missing names false, written, replacement, after, line, column, .. } =>
                let place := if first then asLast else asFirst
                if !place then none else
                some s!"by writing the {if names.length == 1 then "local" else "locals"} of {if names.length == 1 then "that name" else "those names"}, {listing (names.map (s!"`{·}`"))}: write `{replacement}` in place of `{written}` {editPlace line column}.{editOutcome word after}"
            | _ => none
          let locals := s!"for example by writing the locals that hold {if lacking == 1 then "it" else "them"}"
          let count (n : Nat) := if n == 1 then "one" else toString n
          let tail := s!"If {reach.operation} should not be in this branch, remove it. {noEvening}"
          match account.edit with
          | some { fix := .missing names true, written, replacement, after, line, column, .. } =>
              -- Checked by the pipeline (`missingEdit`): each value the
              -- branch pushed stands for a local named like an input.
              let described := (reach.own.zip reach.ownSources).map fun (label, source) =>
                match source with
                | some name => if label == s!"`{name}`" then label else s!"{label} (from `{name}`)"
                | none => label
              let lacks := if names.isEmpty then "" else
                s!", and write the {if names.length == 1 then "local" else "locals"} {listing (names.map (s!"`{·}`"))} for the {if names.length == 1 then "input" else "inputs"} it does not push"
              s!"Make the branch push, just before {reach.operation}, exactly the values it takes, in this order: {", ".intercalate (reach.inputs.map (·.render))}. The branch already pushes, bottom to top, {listing described}, which by their names are for inputs in another order. Push each in its input's place{lacks}: write `{replacement}` in place of `{written}` {editPlace line column}.{editOutcome word after} {tail}"
          | _ =>
          if asLast then
            match named true with
            | some named => s!"{order}, in the place of the last {count pushed} ({", ".intercalate ((reach.inputs.drop lacking).map (·.render))}). Push the first {count lacking} ({", ".intercalate ((reach.inputs.take lacking).map (·.render))}) before {them} {named} {tail}"
            | none => s!"{order}, in the place of the last {count pushed} ({", ".intercalate ((reach.inputs.drop lacking).map (·.render))}): {keep}. Then push the first {count lacking} ({", ".intercalate ((reach.inputs.take lacking).map (·.render))}) before {them}, {locals}. {tail}"
          else if asFirst then
            match named false with
            | some named => s!"{order}, in the place of the first {count pushed} ({", ".intercalate ((reach.inputs.take pushed).map (·.render))}). Push the last {count lacking} ({", ".intercalate ((reach.inputs.drop pushed).map (·.render))}) after {them} {named} {tail}"
            | none => s!"{order}, in the place of the first {count pushed} ({", ".intercalate ((reach.inputs.take pushed).map (·.render))}): {keep}. Then push the last {count lacking} ({", ".intercalate ((reach.inputs.drop pushed).map (·.render))}) after {them}, {locals}. {tail}"
          else
            s!"{order}: keep {if one then "it" else "each"} in its place where it is one of these and replace it where it is not, and push the other {count lacking} in {if lacking == 1 then "its place" else "their places"}, {locals}. {tail}"
      let inside := match reach.within, reach.nested with
        | some within, true => s!" (in {within}, inside that branch)"
        | _, true => " (inside a quotation in that branch)"
        | _, false => ""
      some (s!"{place name}, {reach.operation}{inside} {needs}, but the branch {own}. {below}", hint)
  | none =>
      let taken (branch : Firth.Elaborator.BranchAccount) := branch.took.length + branch.missing
      let net (branch : Firth.Elaborator.BranchAccount) : Int := (branch.leaves.length : Int) - (taken branch : Int)
      if net account.onTrue == net account.onFalse then none else
      let describe (branch : Firth.Elaborator.BranchAccount) :=
        let took := if branch.took.isEmpty then "" else s!"takes {listing branch.took} from below the `if` and "
        let leaves := if branch.leaves.isEmpty then "nothing"
          else if branch.leaves.length == 1 then listing branch.leaves
          else s!"{valueCount branch.leaves.length}, bottom to top: {listing branch.leaves}"
        s!"{took}leaves {leaves}"
      let (longer, shorter, branch) :=
        if net account.onTrue > net account.onFalse then ("true", "false", account.onTrue)
        else ("false", "true", account.onFalse)
      let extra := (net account.onTrue - net account.onFalse).natAbs
      let rule := "Both branches run on the same stack and must leave the same values."
      let (shorterBranch, longerBranch) := if longer == "true" then (account.onFalse, account.onTrue) else (account.onTrue, account.onFalse)
      -- The shorter branch may be shorter because it takes values from
      -- below the `if` that the longer branch leaves in place.
      -- A value the branch takes and puts back, as `swap` does, is not
      -- one it uses up.
      let usedUp (branch : Firth.Elaborator.BranchAccount) :=
        branch.leaves.foldl List.erase branch.took
      let kept := (usedUp shorterBranch).drop (usedUp longerBranch).length
      let hint :=
        match account.edit with
        | some { fix := .stale names values call, written, replacement, after, line, column, .. } =>
            -- Checked by the pipeline (`staleEdit`): each value left behind
            -- is a new value of a local the rest of the branch was handed
            -- again.
            let named := listing (names.map (s!"`{·}`"))
            let (isNew, itWas, newValues, them, theName) := if names.length == 1
              then ("is a new value of", "it was", "the new value is", "it", "the name")
              else ("are new values of", "they were", "the new values are", "them", "the names")
            s!"{(listing values).capitalize} {isNew} {named}, but {call} is then handed {named} as {itWas} before, so {newValues} left below. If {call} should get {if names.length == 1 then "the new value" else "the new values"}, bind {them} to {theName} {named} for the call: write `{replacement}` in place of `{written}` {editPlace line column}.{editOutcome word after} {rule}"
        | _ =>
        if kept.length ≥ extra && extra > 0 then
          let strays := kept.take extra
          let (it, is) := if extra == 1 then ("it", "is") else ("them", "are")
          s!"The {shorter} branch takes {listing strays} from below the `if`, and the {longer} branch leaves {it} in place, so after the {longer} branch {it} {is} still on the stack. If the {longer} branch should use {it} too, use {it} there, for example as an input of the operation that needs {it}, or drop {it}. If not, the {shorter} branch should not take {it}. {rule}"
        else if extra > branch.leaves.length then
          s!"The {longer} branch leaves {valueCount extra} more than the {shorter} branch. Make both branches take and leave the same values. {rule}"
        else
          let (strays, rest) := (branch.leaves.take extra, branch.leaves.drop extra)
          let (it, is) := if extra == 1 then ("it", "is") else ("them", "are")
          let place := if rest.isEmpty then s!"{listing strays} {is} left by the {longer} branch alone"
            else s!"{listing strays} {is} left below {listing rest}"
          s!"The {longer} branch leaves {valueCount extra} more than the {shorter} branch: {place}. If nothing is meant to use {it}, the mistake is where {if extra == 1 then "it is" else "they are"} pushed: pass {it} to the operation that should take {it}, or remove {it}. If the {shorter} branch should leave {it} too, change that branch instead. {rule}"
      some (s!"The two branches of {which} leave different numbers of values. The true branch {describe account.onTrue}; the false branch {describe account.onFalse}.", hint)

/-- What a branch does to the stack depth, in words: how many values it
takes from the stack below the `if` and how many it leaves in their place. -/
private def depthChange (effect : Nat × Nat) : String :=
  let (consumed, produced) := effect
  let values (count : Nat) := if count == 1 then "1 value" else s!"{count} values"
  if consumed == 0 then
    if produced == 0 then "leaves the stack as it is" else s!"pushes {values produced}"
  else s!"takes {values consumed} from the stack below the `if` and leaves {if produced == 0 then "nothing" else values produced}"

/-- The message and hint for an `if` in `word` whose branches change the
stack depth by different amounts: what each branch does, how many more values
one leaves than the other, and the edits that make them agree. Erasure knows
only the depths here, not the types; the type checker's report of the same
mistake, when it gets there, names the types too. -/
private def branchShapeExplanation (word : String) (onTrue onFalse : Nat × Nat)
    (locals : Firth.Elaborator.BranchLocals := {}) : String × String :=
  let inWord := if word.isEmpty then "" else s!" in `{word}`"
  let net (effect : Nat × Nat) : Int := (effect.2 : Int) - (effect.1 : Int)
  let values (count : Nat) := if count == 1 then "1 value" else s!"{count} values"
  let (longer, shorter, extra) :=
    if net onTrue > net onFalse then ("true", "false", (net onTrue - net onFalse).toNat)
    else ("false", "true", (net onFalse - net onTrue).toNat)
  let drops := " ".intercalate (List.replicate extra "drop")
  let reached := locals.reached.eraseDups
  let summary := s!"The two branches of `if`{inWord} leave different numbers of values: the true branch {depthChange onTrue}, and the false branch {depthChange onFalse}."
  -- A drop or a push would only move these mistakes, so neither is offered.
  let noEvening := "Adding a `drop` or pushing values to even out the branches would only move the mistake."
  if !reached.isEmpty then
    -- The `if` or a branch reaches for a local as if it were a value on the
    -- stack: the fix is to use the local by name and leave it in place.
    let quoted := reached.map (s!"`{·}`")
    let names := match quoted.reverse with
      | [] => ""
      | [one] => s!"the local {one}"
      | last :: rest => s!"the locals {", ".intercalate rest.reverse} and {last}"
    (s!"{summary} The condition and the values the branches take from below the `if` are looked for where {names} would be, but a local is not a value on the stack.",
      s!"Inside `locals`, a local is used by writing its name, which pushes a copy and leaves the local in place. Write the condition just before the two quotations (for example a local's name or a comparison), and in each branch use locals by name instead of taking them from the stack with `drop`, `swap` or an operator that is short of an operand. {noEvening}")
  else if locals.missing > 0 then
    -- The `if` or a branch takes values below everything this code pushed or
    -- was given: they belong to the caller.
    let count := locals.missing
    let taker := if onTrue.1 == onFalse.1 then "The `if`" else if onTrue.1 > onFalse.1 then "The true branch" else "The false branch"
    (s!"{summary} {taker} takes {values count} from below the `if` that this code does not have: everything it was given is bound to locals or already used, so {if count == 1 then "that value belongs" else "those values belong"} to the caller.",
      s!"Push what the branch needs inside the branch, by writing a local's name or computing the value there, or remove the operation that takes it if it should not be there. If the branch means to use a value computed before the `if`, keep a copy of it before the condition (for example with `dup`). {noEvening}")
  else
  (s!"The two branches of `if`{inWord} leave different numbers of values: the true branch {depthChange onTrue}, and the false branch {depthChange onFalse}. So the {longer} branch leaves {values extra} more than the {shorter} branch.",
    s!"If the values below those already agree, either add `{drops}` at the end of the {longer} branch, or make the {shorter} branch push {values extra} more, of the same {if extra == 1 then "type" else "types"} the {longer} branch leaves on top. If they do not, the branches also leave different types, and each must be changed until both leave the same values. Both branches run on the same stack and must leave the same number and types of values, so that the code after the `if` finds one stack.")

/-- What each input of a primitive is for, bottom to top, by its surface
name, for the primitives whose inputs repeat a type beside another type:
there the types alone cannot tell an author which value goes where, and a
primitive's inputs have no names. `xs i v seq-int.set` is `xs` with element
`i` replaced by `v`. Only for telling the author; it never decides the
order. The diagnostic tests check that every such primitive is listed. -/
def primitiveRoles : String → Option (List String)
  | "seq.set" | "seq-int.set" | "seq-bool.set" => some ["the sequence", "the index", "the new value"]
  | "seq.at" | "seq-int.at" | "seq-bool.at" => some ["the sequence", "the index"]
  | "seq.push" | "seq-int.push" | "seq-bool.push" => some ["the sequence", "the value pushed"]
  | "seq.slice" => some ["the sequence", "the start", "the end"]
  | "text.slice" => some ["the text", "the start", "the end"]
  | "io.write-file" => some ["the World", "the path", "the contents"]
  | _ => none

/-- `primitiveRoles` for an operation as a report writes it, `` `prim seq-int.set` ``. -/
private def operationRoles (operation : String) : Option (List String) :=
  if operation.startsWith "`prim " && operation.endsWith "`" then
    primitiveRoles ((operation.drop 6).dropEnd 1).toString
  else none

/-- "`w` declares no inputs, but its body takes 2". -/
private def declaredInputsText (word : String) (inputs : Firth.Elaborator.DeclaredInputs) : String :=
  let count (n : Nat) := if n == 1 then "1 input" else s!"{n} inputs"
  let declared := if inputs.declared == 0 then "no inputs" else count inputs.declared
  s!"`{word}` declares {declared}, but its body takes {if inputs.exact then "" else "at least "}{count inputs.takes}"

open Firth.Elaborator.StackEffect in
/-- The message and hint for a word or primitive handed fewer values than it
takes, as the body is written (`CallAccount.missing`): what it takes, the
values it gets by source, and, when the pipeline found and checked one, the
edit that moves the values written just after it to before it, or that
writes the locals named like the inputs missing. -/
private def shortExplanation (inWord : String) (word : Option String)
    (account : Firth.Elaborator.CallAccount) : String × String :=
  let takesAll := account.inputs.map (·.render)
  let count := account.present.length + account.missing
  let takes := match operationRoles account.operation with
    | some roles =>
        if roles.length == account.inputs.length then
          listing ((roles.zip account.inputs).map fun ((role, input) : String × DeclaredValue) => s!"{role} ({input.render})")
        else ", ".intercalate takesAll
    | none => ", ".intercalate takesAll
  let typed := (account.present.zip (account.types ++ List.replicate account.present.length none)).map
    fun ((label, type) : String × Option Firth.Elaborator.StackEffect.AType) =>
      match type.filter (·.isKnown) with
      | some type => s!"{label} ({Firth.Elaborator.StackEffect.renderType type})"
      | none => label
  let gets := match account.present.length with
    | 0 => "but nothing is on the stack before it"
    | 1 => s!"but only 1 value is on the stack before it: {listing typed}"
    | n => s!"but only {n} values are on the stack before it, bottom to top: {listing typed}"
  let declared := match word, account.declaredInputs with
    | some word, some inputs => s!" {declaredInputsText word inputs}."
    | _, _ => ""
  let message := s!"{account.operation}{inWord} takes {valueCount count} ({takes}), bottom to top, {gets}.{declared}"
  let them := if account.missing == 1 then "the missing value" else s!"the {account.missing} missing values"
  let hint := match account.edit with
    | some edit =>
        let outcome := editOutcome (word.getD "") edit.after
        if !edit.pushedLocals.isEmpty then
          -- Checked by the pipeline (`unpushedEdit`): each input missing
          -- is named like a local of its type, and the values present fill
          -- the others in one way alone.
          let missing := (account.inputs.filter fun input =>
            input.name.any edit.pushedLocals.contains).map (·.render)
          let one := edit.pushedLocals.length == 1
          let named := listing (edit.pushedLocals.map (s!"`{·}`"))
          if edit.movedLocals == edit.pushedLocals then
            s!"Push {them} ({", ".intercalate missing}) by moving the {if one then "local" else "locals"} of {if one then "that name" else "those names"}, {named}, written after {account.operation}, into {if one then "its place" else "their places"} before it: write `{edit.replacement}` in place of `{edit.written}` {editPlace edit.line edit.column}.{outcome}"
          else if !edit.movedLocals.isEmpty then
            let written := edit.pushedLocals.filter (!edit.movedLocals.contains ·)
            let oneMoved := edit.movedLocals.length == 1
            s!"Push {them} ({", ".intercalate missing}) by writing the {if written.length == 1 then "local" else "locals"} {listing (written.map (s!"`{·}`"))} and moving the {if oneMoved then "local" else "locals"} {listing (edit.movedLocals.map (s!"`{·}`"))}, written after {account.operation}, into {if oneMoved then "its place" else "their places"} before it: write `{edit.replacement}` in place of `{edit.written}` {editPlace edit.line edit.column}.{outcome}"
          else
          s!"Push {them} ({", ".intercalate missing}) by writing the {if one then "local" else "locals"} of {if one then "that name" else "those names"}, {named}: write `{edit.replacement}` in place of `{edit.written}` {editPlace edit.line edit.column}.{outcome}"
        else
        s!"The values {account.operation} takes are pushed before it, and {listing (edit.movedValues.map (s!"`{·}`"))} {if account.missing == 1 then "is" else "are"} written after it. Write `{edit.replacement}` in place of `{edit.written}` {editPlace edit.line edit.column}.{outcome}"
    | none =>
        if account.locals.isEmpty then
          s!"Push {them} before {account.operation}, or take {if account.missing == 1 then "it" else "them"} as {if account.missing == 1 then "an input" else "inputs"} in the signature."
        else
          let names := account.locals.eraseDups
          let theLocals := if names.length == 1 then s!"The local here, `{names.headD ""}`, is not a value" else s!"The locals here, {listing (names.map (s!"`{·}`"))}, are not values"
          s!"Push {them} before {account.operation}. {theLocals} on the stack: writing a local's name pushes its value."
  (message, hint)

/-- A `locals` block in `word` that names more values than are on the stack,
or an operation handed fewer values than it takes, where they can only have
been meant to come from the word's caller (`DeclaredInputs`). Declaring more
inputs is one way to fix it, so the hint gives both. -/
private def declaredInputsExplanation (word : String) (short : Firth.Elaborator.Shortfall)
    (inputs : Firth.Elaborator.DeclaredInputs) : String × String :=
  let (subject, wants) := if short.operation.isEmpty then
      (s!"`locals \{ {" ".intercalate short.names} }`", s!"names {valueCount short.names.length}")
    else (s!"`{short.operation}`", s!"needs {valueCount short.needed}")
  let present := match short.present with
    | 0 => "no value is on the stack before it"
    | 1 => "only 1 value is on the stack before it"
    | n => s!"only {n} values are on the stack before it"
  let more := inputs.takes - inputs.declared
  let them := if more == 1 then "1 more input" else s!"{more} more inputs"
  let message := s!"{subject} in `{word}` {wants}, but {present}. {declaredInputsText word inputs}."
  -- `call`, `dip` and `if` take their quotations, and the value `dip` keeps
  -- or the condition `if` tests, from the top, so the values missing go
  -- before those, not just before the atom.
  let push := match short.operation, short.present with
    | "call", _ => "push them before the quotation `call` runs"
    | "dip", 1 => "push them before the quotation `dip` runs"
    | "dip", _ => "push them before the value `dip` keeps"
    | "if", 2 => "push them before the quotations `if` chooses between"
    | "if", _ => "push them before the condition `if` tests"
    | _, _ => s!"push them before {subject}"
  -- With only its quotations on the stack, `if` is missing its condition
  -- too, which goes on top of the other values missing: `true 1 2` would
  -- have it test `2`. With no input declared, a new last input is on top.
  let condition := if short.operation != "if" || short.present != 2 then ""
    else if short.needed - short.present == 1 then " The value missing is the `Bool` that `if` tests."
    else if inputs.declared == 0 then " Either way, the `Bool` that `if` tests goes last, on top of the others."
    else " If you push them, the `Bool` that `if` tests goes last, on top of the others."
  let hint := s!"A word's body starts with only the inputs its stack effect declares. If these values are to come from the caller of `{word}`, declare {them} in its stack effect{if inputs.exact then "" else ", or more"}. Otherwise {push}.{condition}"
  (message, hint)

/-- `params`, marked when the value is a `^linear` quotation parameter. -/
private def withQuotation (quotation : Bool) (params : Json) : Json :=
  if quotation then params.mergeObj (.mkObj [("quotation_parameter", .bool true)]) else params

private def erasureDiagnostic (word : String) : Firth.Elaborator.ErasureError → ErasureDiagnostic
  | .duplicateLocal name span =>
      { code := "firth.name.duplicate-local", cause := "name-resolution", params := namedParams name, span }
  | .unboundLocal name span =>
      { code := "firth.name.unbound-local", cause := "name-resolution", params := namedParams name, span }
  | .unsupportedCapture name span =>
      { code := "firth.elaboration.unsupported-capture", cause := "elaboration", params := namedParams name, span }
  | .missingStackValue span short =>
      let params := match short, short.bind (·.inputs) with
        | some short, some inputs =>
            if word.isEmpty then .mkObj [] else
            let (message, hint) := declaredInputsExplanation word short inputs
            .mkObj [("word", .str word), ("message", .str message), ("hint", .str hint)]
        | _, _ => .mkObj []
      { code := "firth.type.stack-underflow", cause := "type-checking", params, span }
  | .linearCopy name span first quotation =>
      let params := withQuotation quotation <| match first with
        | some first => .mkObj [("name", .str name), ("first_line", .num first.start.line),
            ("first_column", .num first.start.column)]
        | none => namedParams name
      { code := "firth.linearity.copy", cause := "linearity", params, span }
  | .linearUnused name span quotation dropped =>
      { code := "firth.linearity.unconsumed-resource", cause := "linearity"
        params := (withQuotation quotation (namedParams name)).mergeObj
          (if dropped then .mkObj [("dropped", .bool true)] else .mkObj []), span }
  | .unresolvedEffect name span =>
      { code := "firth.name.unresolved-effect", cause := "name-resolution", params := namedParams name, span }
  | .effectUnderflow name span account short =>
      let params := match account.filter (·.missing > 0), short.bind (·.inputs) with
        | some account, _ =>
            let (message, hint) := shortExplanation (if word.isEmpty then "" else s!" in `{word}`")
              (if word.isEmpty then none else some word) account
            (namedParams name).mergeObj (.mkObj ((if word.isEmpty then [] else [("word", .str word)]) ++
              [("message", .str message), ("hint", .str hint)]))
        | none, some inputs => match short with
          | some short =>
              if word.isEmpty then namedParams name else
              let (message, hint) := declaredInputsExplanation word short inputs
              (namedParams name).mergeObj (.mkObj
                [("word", .str word), ("message", .str message), ("hint", .str hint)])
          | none => namedParams name
        | none, none => namedParams name
      { code := "firth.type.stack-underflow", cause := "type-checking", params, span }
  | .usageMismatch name span =>
      let params := if word.isEmpty then namedParams name else
        (namedParams name).mergeObj (.mkObj [("word", .str word)])
      { code := "firth.linearity.usage-mismatch", cause := "linearity", params, span }
  | .unsupportedLiteral span =>
      { code := "firth.elaboration.unsupported-literal", cause := "elaboration", params := .mkObj [], span }
  | .unsupportedAtom name span =>
      { code := "firth.elaboration.unsupported-atom", cause := "elaboration", params := namedParams name, span }
  | .branchShape span onTrue onFalse locals account =>
      let (message, hint) := (account.bind (accountExplanation word)).getD
        (branchShapeExplanation word onTrue onFalse locals)
      { code := "firth.type.branch-mismatch", cause := "type-checking"
        params := .mkObj ([("at", .str "if")] ++ (if word.isEmpty then [] else [("word", .str word)]) ++
          [("message", .str message), ("hint", .str hint)])
        span }
  | .untrackedStack name span lost =>
      let params := match lost with
        | some lost => .mkObj [("name", .str name), ("at", .str lost.atom),
            ("at_line", .num lost.span.start.line)]
        | none => namedParams name
      { code := "firth.elaboration.untracked-local", cause := "elaboration", params, span }
  | .hiddenLocal name span =>
      { code := "firth.elaboration.hidden-local", cause := "elaboration", params := namedParams name, span }
  | .linearBranch name span onTrue used quotation =>
      { code := "firth.linearity.branch-usage", cause := "linearity"
        params := withQuotation quotation (.mkObj [("name", .str name),
          ("unused_in", .str (if onTrue then "true" else "false")),
          ("used_line", .num used.start.line), ("used_column", .num used.start.column)]), span }
  | .missingCondition span locals =>
      let one := locals.length == 1
      { code := "firth.type.stack-underflow", cause := "type-checking"
        params := .mkObj ([("name", .str "if")] ++ (if word.isEmpty then [] else [("word", .str word)]) ++
          [("message", .str s!"`if`{if word.isEmpty then "" else s!" in `{word}`"} has no condition: there is no value below its two quotations."),
            ("hint", .str s!"`if` takes a Bool from below the two quotations. Push it before the first one, as in `x 0 prim = [ a ] [ b ] if`. {listing (locals.map (s!"`{·}`"))} {if one then "is a name and is" else "are names and are"} not on the stack until written.")])
        span }

/-- What a report about a `^linear` quotation parameter ends with. -/
private def linearQuotationsHint (names : List String) : String :=
  let one := names.length == 1
  s!"{listing (names.map (s!"`{·}`"))} {if one then "is a `^linear` quotation parameter" else "are `^linear` quotation parameters"}: use {if one then "it" else "each"} exactly once on every path, by `call`, `dip` or `compose` or by passing it to a word. When a branch of an `if` uses it, the other branch has to use it once too."

private def erasureExplanation (code name : String) (params : Json) : String × String :=
  let onceHint := "A linear value must be used exactly once." ++
    if (params.getObjValAs? Bool "quotation_parameter").toOption == some true then
      " " ++ linearQuotationsHint [name] else ""
  match code with
  | "firth.name.duplicate-local" =>
      (s!"The local `{name}` is bound twice in one `locals` block.", "Give each local a different name.")
  | "firth.name.unbound-local" =>
      (s!"`{name}` is not a local in scope here.", "Bind it with `locals { name } { ... }`, which takes values from the top of the stack, or fix the spelling.")
  | "firth.elaboration.unsupported-capture" =>
      (s!"The nested `locals` block uses the outer local `{name}`.", "Pass the value in on the stack instead, or bind it in the inner block.")
  | "firth.type.stack-underflow" =>
      -- An operation handed fewer values than it takes, with the values it
      -- gets, has its own explanation already.
      if (params.getObjValAs? String "hint").isOk then ("", "") else
      match name with
      | "" => ("A `locals` block or an operation here needs more values than the stack holds.",
          "`locals { x y z }` takes one value from the top of the stack for each name. Words can only use their declared inputs, values pushed earlier in the body, and locals.")
      | "quotation" => ("The checker could not work out how many values a quotation here uses.",
          "Check that every word inside the quotation has its inputs available. If the program is correct, this is a checker limit: move the quotation's body into a named word.")
      | "erasure-depth" => ("This definition is nested too deeply for the checker.",
          "Split the definition into smaller named words.")
      | _ => (s!"`{name}` needs more values than the stack holds here.",
          s!"Words can only use their declared inputs, values pushed earlier in the body, and locals. Check how many values are on the stack before `{name}` and in what order.")
  | "firth.elaboration.hidden-local" =>
      (s!"The checker could not move the local `{name}` out of the way of the operation here.",
        "This is a checker limit, not an error in the program: name the values the operation takes in a `locals` block, or move the code into a named word.")
  | "firth.elaboration.untracked-local" =>
      let lostBy := match (params.getObjValAs? String "at").toOption,
          (params.getObjValAs? Nat "at_line").toOption with
        | some at_, some line => s!"`{at_}` on line {line}"
        | _, _ => "`call`, `dip` or `if`"
      (s!"The local `{name}` is used after {lostBy} ran a quotation whose stack effect is not known here, so its position on the stack can't be determined.",
        "If the quotation is one of this word's inputs, or a word returns it, declare its type in the stack effect, for example `f:[ x:Int -- y:Int ]`. Otherwise use the local before running that quotation, or pass the value through the stack explicitly. Quotations written inline with a fixed effect, like `[ 1 prim + ] call`, are fine.")
  | "firth.name.unresolved-effect" =>
      (s!"`prim {name}` is not a primitive.", availablePrimitives)
  | "firth.linearity.copy" =>
      let first := match (params.getObjValAs? Nat "first_line").toOption,
          (params.getObjValAs? Nat "first_column").toOption with
        | some line, some column => s!": first at line {line}, column {column}, and again here"
        | _, _ => ""
      -- With no first use the erasure refused the atom itself: `dup` or
      -- `drop` applied to a linear value, which is not a local.
      match first, name with
      | "", "dup" =>
          ("`dup` would copy the value on top of the stack, which is linear.",
            "A linear value must be used exactly once, so it cannot be copied. Pass it to the one operation that uses it, and keep a copy only of a value whose type is `^many`.")
      | "", "drop" =>
          ("`drop` would discard the value on top of the stack, which is linear.",
            "A linear value must be used exactly once, so it cannot be dropped. Pass it to the operation that uses it up.")
      | "", _ => (s!"`dup` would copy `{name}`, which is linear.", onceHint)
      | _, _ => (s!"The linear local `{name}` is used more than once{first}.", onceHint)
  | "firth.linearity.unconsumed-resource" =>
      if (params.getObjValAs? Bool "dropped").toOption == some true then
        (s!"`drop` would discard `{name}`, which is linear.", onceHint) else
      (s!"The linear local `{name}` is never used.", onceHint)
  | "firth.linearity.branch-usage" =>
      let unused := (params.getObjValAs? String "unused_in").toOption.getD "other"
      let using_ := if unused == "true" then "false" else "true"
      let place := match (params.getObjValAs? Nat "used_line").toOption,
          (params.getObjValAs? Nat "used_column").toOption with
        | some line, some column => s!" at line {line}, column {column}"
        | _, _ => ""
      (s!"The {using_} branch of this `if` uses the linear local `{name}`{place}, and the {unused} branch does not use it.",
        s!"A linear value must be used exactly once on every path. Use `{name}` once in the {unused} branch too, or use it after the `if` and in neither branch.")
  | "firth.linearity.usage-mismatch" =>
      let inWord := match (params.getObjValAs? String "word").toOption with
        | some word => s!" in `{word}`"
        | none => ""
      (s!"`{name}`{inWord} is given a linear value for an input that it may copy or drop.",
        if name.startsWith "io." then
          "The value is one that must be used exactly once, usually the `World`, in the place of another. Check the order of the values before it: an `io` primitive takes the `World` from below its other inputs."
        else s!"A linear value must be used exactly once. Pass it to an operation that declares that input `^linear`, and give `{name}` a value it can copy.")
  | _ => ("", "")

def erasureEnvelope (context : EmissionContext)
    (error : Firth.Elaborator.ErasureError) (word : String := "") : Envelope :=
  let diagnostic := erasureDiagnostic word error
  envelope context {
    code := diagnostic.code
    severity := "error"
    messageKey := messageKey diagnostic.code
    messageParams :=
      let name := (diagnostic.params.getObjValAs? String "name").toOption.getD ""
      match erasureExplanation diagnostic.code name diagnostic.params with
      | ("", _) => diagnostic.params
      | (message, hint) => diagnostic.params.mergeObj
          (.mkObj [("message", .str message), ("hint", .str hint)])
    location := locationFromSpan context.source diagnostic.span
    cause := { kind := diagnostic.cause }
    expectedStack := none
    actualStack := none }

def encodeErasureError (context : EmissionContext)
    (error : Firth.Elaborator.ErasureError) : String :=
  encode (erasureEnvelope context error)

private def stableWarningCode (code : String) : String :=
  match code with
  | "LOCAL_DEPTH" => "firth.elaboration.local-depth"
  | "STACK_JUGGLE" => "firth.elaboration.stack-juggle"
  | "LOCAL_HIDES_WORD" => "firth.elaboration.local-hides-word"
  | _ => "firth.elaboration.warning"

/-- The diagnostic code of a lint warning the erasure reports as `code`. -/
def warningDiagnosticCode (code : String) : String := stableWarningCode code

/-- A plain-language sentence and a hint for a lint warning the erasure
reports as `code` in `word`. A warning never refuses a program. -/
def warningExplanation (code word : String) (hides : Option Firth.Elaborator.HiddenWord := none) : String × String :=
  match code with
  | "LOCAL_HIDES_WORD" =>
      let (bound, hidden, place) := match hides with
        | some hides => (s!"local `{hides.localName}`", s!"the word `{hides.word}`",
            match hides.source with
            | some path => s!" (`{path}`, line {hides.line})"
            | none => s!" (line {hides.line})")
        | none => ("local", "a word", "")
      (s!"The {bound} in `{word}` hides {hidden}{place}: in its block, the name is the local's value and does not call the word.",
       "If the body means to call the word, or to keep a reader from thinking it does, give the local another name.")
  | "LOCAL_DEPTH" =>
      (s!"This `locals` block in `{word}` binds more than four names.",
       "A word that needs this many named values is often clearer when split into smaller words.")
  | "STACK_JUGGLE" =>
      (s!"The body of `{word}` has more than four stack operations (`dup`, `drop`, `swap`, `dip`) in a row.",
       "Naming the values with `locals`, or moving part of the body into its own word, usually reads better.")
  | other => (s!"The checker reported lint `{other}` in `{word}`.", "")

def erasureWarningEnvelope (context : EmissionContext)
    (warning : Firth.Elaborator.LintWarning) : Envelope :=
  let code := stableWarningCode warning.code
  envelope context {
    code
    severity := "warning"
    messageKey := messageKey code
    messageParams := if code == "firth.elaboration.warning" then
      .mkObj [("producer_code", .str warning.code)]
    else .mkObj []
    location := locationFromSpan context.source warning.span
    cause := { kind := "elaboration" }
    expectedStack := none
    actualStack := none }

def encodeErasureWarning (context : EmissionContext)
    (warning : Firth.Elaborator.LintWarning) : String :=
  encode (erasureWarningEnvelope context warning)

private def causeForCode (code : String) : String :=
  match code.splitOn "." with
  | "firth" :: "type" :: _ => "type-checking"
  | "firth" :: "linearity" :: _ => "linearity"
  | "firth" :: "name" :: _ => "name-resolution"
  | _ => "elaboration"

open Firth.Elaborator.StackEffect in
private def plural (count : Nat) (noun : String) : String :=
  if count == 1 then s!"1 {noun}" else s!"{count} {noun}s"

open Firth.Elaborator.StackEffect in
private def renderValues (values : List AType) : String :=
  if values.isEmpty then "nothing" else Firth.Elaborator.StackEffect.renderTypes values

open Firth.Elaborator.StackEffect in
/-- The first position, counted from the top, where two value lists differ. -/
private def firstDifference (expected actual : List AType) : Option (Nat × AType × AType) :=
  let rec go (depth : Nat) : List AType → List AType → Option (Nat × AType × AType)
    | expectedTop :: expectedRest, actualTop :: actualRest =>
        if expectedTop.sameShown actualTop then go (depth + 1) expectedRest actualRest
        else some (depth, expectedTop, actualTop)
    | _, _ => none
  go 0 expected.reverse actual.reverse

open Firth.Elaborator.StackEffect in
/-- What to do where `short` has to be `long` and the two differ in that
`short` runs on the caller's stack, because it runs a quotation the word was
given or was itself run there, and takes fewer values than `long` does: the rest would lie between
its inputs and that stack. `none` for any other two types. -/
private def shortQuotationHint (long short : AType) : Option String :=
  match long, short with
  | .quotation longIn _ _, .quotation shortIn _ _ =>
      let (wanted, _) := stackValues longIn
      let (taken, row) := stackValues shortIn
      match row with
      | some (.rigid name) =>
          if taken.length < wanted.length then
            let count := wanted.length - taken.length
            -- The missing values lie below its own inputs, so all are named.
            let all := if wanted.length ≤ 3 then ["x", "y", "z"].take wanted.length
              else (List.range wanted.length).map fun index => s!"x{index + 1}"
            let names := " ".intercalate all
            some s!"That quotation runs on the stack {name}, because it runs a quotation this word was given, or was itself run there, and it takes {plural count "value"} fewer than it has to: {if count == 1 then "that value" else "those values"} would lie between its inputs and {name}. Let it name everything it has to take and put it back first, as in `[ locals \{ {names} } \{ {names} … } ]`, where `…` is what it does now."
          else none
      | _ => none
  | _, _ => none

private def ordinalFromTop : Nat → String
  | 0 => "the top value"
  | 1 => "the second value from the top"
  | 2 => "the third value from the top"
  | depth => s!"value {depth + 1} from the top"

/-- The values from `first` to `last` counted from the top (`first ≤ last`). -/
private def depthsFromTop (first last : Nat) : String :=
  if first == last then ordinalFromTop first
  else s!"values {first + 1} to {last + 1} from the top"

open Firth.Elaborator.StackEffect in
/-- Types as runs of one type, from the bottom: the type and how many values
in a row have it, types that read the same being one. Values of one type in a
row cannot be told apart by type. -/
private def typeRuns (types : List AType) : List (AType × Nat) :=
  types.foldr (init := []) fun type runs => match runs with
    | (other, count) :: rest => if other.sameShown type then (type, count + 1) :: rest else (type, 1) :: runs
    | [] => [(type, 1)]

/-- How the values a signature declares sit, in order and by type, among
the more values a body leaves, counted per run of one type: `missing` when
they are not there in order, `unique kept` when there is one way (`kept`
gives, per run from the bottom, how many of its values the declared output
takes), and `several` when the types allow more than one. -/
private inductive Placement
  | missing
  | unique (kept : List Nat)
  | several

open Firth.Elaborator.StackEffect in
/-- How many of the declared values from position `j` on have type `type`,
at most `count`. -/
private def declaredFit (declared : Array AType) (type : AType) (count j : Nat) : Nat :=
  ((List.range count).takeWhile fun k => declared[j + k]?.any (·.sameShown type)).length

open Firth.Elaborator.StackEffect in
private def keptPerRun (declared : Array AType) (j : Nat) :
    List (AType × Nat) → List (Array Nat) → List Nat
  | (type, count) :: runs, next :: nexts =>
      let k := ((List.range (declaredFit declared type count j + 1)).find? fun k =>
        next.getD (j + k) 0 > 0).getD 0
      k :: keptPerRun declared (j + k) runs nexts
  | _, _ => []

open Firth.Elaborator.StackEffect in
private def placeDeclared (declared : List AType) (runs : List (AType × Nat)) : Placement :=
  let m := declared.length
  let wanted := declared.toArray
  -- A row per suffix of the runs: at `j`, the ways the declared values from
  -- `j` on sit in those runs, counted up to 2.
  let last : Array Nat := (Array.range (m + 1)).map fun j => if j == m then 1 else 0
  let step (run : AType × Nat) (next : Array Nat) : Array Nat :=
    (Array.range (m + 1)).map fun j =>
      min 2 (((List.range (declaredFit wanted run.1 run.2 j + 1)).map fun k => next.getD (j + k) 0).sum)
  let rows := runs.foldr (init := [last]) fun run rows => match rows with
    | next :: _ => step run next :: rows
    | [] => rows
  match rows with
  | first :: nexts =>
      match first.getD 0 0 with
      | 0 => .missing
      | 1 => .unique (keptPerRun wanted 0 runs nexts)
      | _ => .several
  | [] => .missing

open Firth.Elaborator.StackEffect in
private def isLinear : AType → Bool
  | .con _ _ .linear | .quotation _ _ .linear | .quotation _ _ (.param _) => true
  | _ => false

open Firth.Elaborator.StackEffect in
/-- The hint for a body that leaves more values than its signature declares:
where the extra values are, when the types tell it. -/
private def extraValuesHint (declared left : List AType) : String :=
  -- `drop` is refused for a linear value.
  let consume (extra : List AType) := if extra.any isLinear then "Consume" else "Consume or `drop`"
  let extra := left.length - declared.length
  let them := if extra == 1 then "it" else "them"
  let onTop := s!"The body leaves {plural extra "extra value"} on top ({renderValues (left.drop declared.length)}). {consume (left.drop declared.length)} {them} before the end of the word, or declare {them} in the signature's output."
  let unknown := s!"The body leaves {plural extra "value"} more than declared, and the types do not tell which {if extra == 1 then "one is" else "ones are"} extra. Find the {if extra == 1 then "value" else "values"} the word should not leave and consume {them} before the end of the word, or declare {them} in the signature's output."
  if declared.isEmpty then onTop else
  let runs := typeRuns left
  match placeDeclared declared runs with
  | .missing =>
      s!"The body leaves {plural extra "value"} more than declared, and the declared values are not among them in order, so some types differ too. Compare the declared output with the body's result value by value."
  | .several => unknown
  | .unique kept =>
      -- Each run from the bottom: its type, size, first index and extras.
      let (_, spans) := (runs.zip kept).foldl (init := (0, ([] : List (AType × Nat × Nat × Nat))))
        fun (start, spans) ((type, count), keptHere) =>
          (start + count, spans ++ [(type, count, start, count - keptHere)])
      let extras := spans.filter fun (_, _, _, extraHere) => extraHere > 0
      -- One placement fixes how many values of each run are extra, but in a
      -- run only partly extra the types do not tell which of its values
      -- those are, so no place is named for them.
      let partialRun := extras.any fun (_, count, _, extraHere) => extraHere < count
      let n := left.length
      -- From the top, runs that are wholly extra and next to each other
      -- are one group; a run only partly extra is a group of its own.
      let groups := extras.reverse.foldl (init := ([] : List (Bool × List AType × Nat × Nat × Nat)))
        fun groups (type, count, start, extraHere) =>
          let whole := extraHere == count
          match groups with
          | (true, types, low, high, size) :: rest =>
              if whole && low == start + count then (true, List.replicate count type ++ types, start, high, size + count) :: rest
              else (whole, List.replicate count type, start, start + count - 1, extraHere) :: groups
          | _ => (whole, List.replicate count type, start, start + count - 1, extraHere) :: groups
      let described := groups.reverse.map fun (whole, types, low, high, size) =>
        let place := depthsFromTop (n - 1 - high) (n - 1 - low)
        if whole then s!"{place} ({renderValues types})"
        else s!"{size} of the {types.length} {(types.head?.map renderType).getD "?"} values, {place}"
      if partialRun then
        -- All the values are of one type: naming the run adds nothing.
        if runs.length == 1 then
          let extraTypes := extras.flatMap fun (type, _, _, extraHere) => List.replicate extraHere type
          s!"The body leaves {plural extra "value"} more than declared ({renderValues extraTypes}), and the types do not tell which {if extra == 1 then "one is" else "ones are"} extra. Find the {if extra == 1 then "value" else "values"} the word should not leave and consume {them} before the end of the word, or declare {them} in the signature's output."
        else
          -- When every run with no extra value in it is above every run
          -- with one, the values above those runs are declared ones and
          -- the extra values are under them, wherever they are in their runs.
          let extrasTop := (extras.getLast?.map fun (_, count, start, _) => start + count).getD n
          let clearAbove := spans.all fun (_, _, start, extraHere) => extraHere > 0 || start >= extrasTop
          let above := n - extrasTop
          let intro :=
            if clearAbove && above > 0 then
              let top := if above == 1 then "The top value matches the top of the declared output, and under it"
                else s!"The top {above} values match the top of the declared output, and under them"
              s!"{top} the body leaves"
            else "The body leaves"
          s!"{intro} {plural extra "extra value"}: {listing described}. Where more values of one type are in a row than declared, the types do not tell which of them is extra. Find the {if extra == 1 then "value" else "values"} the word should not leave and consume {them} before the end of the word, or declare {them} in the signature's output."
      else
        -- Every run with extra values is wholly extra, so the types fix
        -- where each extra value is.
        let extraAt := extras.flatMap fun (_, count, start, _) => (List.range count).map (start + ·)
        let keptAt := spans.flatMap fun (_, count, start, extraHere) =>
          if extraHere == 0 then (List.range count).map (start + ·) else []
        if extraAt.all fun i => keptAt.all (· < i) then onTop
        else if extraAt.all fun i => keptAt.all (i < ·) then
          let depth := if extra == 1 then ordinalFromTop declared.length
            else depthsFromTop declared.length (left.length - 1)
          let top := if declared.length == 1 then "The top value matches the declared output, and under it"
            else s!"The top {declared.length} values match the declared output, and under them"
          s!"{top} the body leaves {plural extra "extra value"} ({renderValues (left.take extra)}), {depth}. Push {them} only where needed, or consume {them} before the values the word leaves are pushed, or declare {them} in the signature's output, under the others."
        else
          s!"The body leaves {plural extra "extra value"} among the values the signature declares: {listing described}. Push {them} only where needed, or consume {them} before the end of the word, or declare {them} in the signature's output at that place."

private def capitalize (text : String) : String :=
  match text.toList with
  | first :: rest => String.ofList (first.toUpper :: rest)
  | [] => text

private def operandsNeeded : String → Option Nat
  | "dup" | "drop" | "call" | "quote" => some 1
  | "swap" | "dip" | "compose" => some 2
  | "if" => some 3
  | _ => none

open Firth.Elaborator.StackEffect in
/-- A value an author can push to stand for one of type `type`, if there is
an obvious one. -/
private def exampleValue (type : AType) : Option String :=
  match type with
  | .con _ _ .linear => none
  | .con "Int" [] _ => some "0"
  | .con "Bool" [] _ => some "false"
  | .con "Unit" [] _ => some "unit"
  | _ => none

open Firth.Elaborator.StackEffect in
/-- An `if` whose branches leave different stacks: what each branch leaves,
by how much they differ, and an edit that makes them agree. -/
private def branchExplanation (inWord : String) (below onTrue onFalse : AStack) :
    String × String :=
  let (trueValues, trueRow) := stackValues onTrue
  let (falseValues, falseRow) := stackValues onFalse
  let base := s!"The two branches of `if`{inWord} leave different stacks. Below the condition and the two quotations the stack is {renderStack below}; the true branch leaves {renderStack onTrue} and the false branch leaves {renderStack onFalse}."
  let rule := "Both branches run on the same stack and must leave the same number and types of values, so that the code after the `if` finds one stack."
  let longer (name other : String) (extra : List AType) : String :=
    let count := extra.length
    let shorten := if extra.any isLinear then s!"use {if count == 1 then "it" else "them"} up in the {name} branch" else
      let drops := if count == 1 then "`drop`" else s!"`drop` {count} times"
      s!"add {drops} at the end of the {name} branch"
    let pushes := match extra.mapM exampleValue with
      | some values => s!"push {if count == 1 then "a value" else s!"{count} values"} of the same type at the end of the {other} branch (for example `{" ".intercalate values}`)"
      | none => s!"push {renderValues extra} at the end of the {other} branch"
    s!"The {name} branch leaves {plural count "more value"} than the {other} branch ({renderValues extra} on top). Either {shorten}, or {pushes}. {rule}"
  -- The values both branches leave, from the bottom: a drop or a push fixes
  -- the count only when these agree.
  let sharedDifference (longerValues shorterValues : List AType) :=
    firstDifference (longerValues.take shorterValues.length) shorterValues
  let alsoDiffers (name other : String) (extra : List AType) (depth : Nat) (onName onOther : AType) :=
    s!"The {name} branch leaves {plural extra.length "more value"} than the {other} branch ({renderValues extra} on top), and below those the two differ too: {ordinalFromTop depth} of the values both leave is {renderType onName} after the {name} branch and {renderType onOther} after the {other} branch. Change the branches until both leave the same values. {rule}"
  if trueRow != falseRow then
    (base, s!"The two branches leave different parts of the caller's stack (ρ): one of them consumes values it should keep, or keeps values it should consume. {rule}")
  else if trueValues.length > falseValues.length then
    let extra := trueValues.drop falseValues.length
    match sharedDifference trueValues falseValues with
    | some (depth, onTrueType, onFalseType) => (base, alsoDiffers "true" "false" extra depth onTrueType onFalseType)
    | none => (base, longer "true" "false" extra)
  else if falseValues.length > trueValues.length then
    let extra := falseValues.drop trueValues.length
    match sharedDifference falseValues trueValues with
    | some (depth, onFalseType, onTrueType) => (base, alsoDiffers "false" "true" extra depth onFalseType onTrueType)
    | none => (base, longer "false" "true" extra)
  else match firstDifference trueValues falseValues with
    | some (depth, onTrueType, onFalseType) =>
        let short := (shortQuotationHint onFalseType onTrueType).orElse fun _ => shortQuotationHint onTrueType onFalseType
        if let some hint := short then
          (base, s!"{capitalize (ordinalFromTop depth)} is {renderType onTrueType} after the true branch and {renderType onFalseType} after the false branch. {hint}") else
        (base, s!"Both leave {plural trueValues.length "value"}, but {ordinalFromTop depth} is {renderType onTrueType} after the true branch and {renderType onFalseType} after the false branch. Make both branches leave the same type there. {rule}")
    | none => (base, rule)

open Firth.Elaborator.StackEffect in
/-- An `if` with a branch that cannot run on the stack below the condition:
what that stack is, what the branch takes, and where they first differ. -/
private def branchInputExplanation (inWord : String) (below : AStack) (onTrueBranch : Bool)
    (takes : AStack) : String × String :=
  let name := if onTrueBranch then "true" else "false"
  let (belowValues, _) := stackValues below
  let (takesValues, _) := stackValues takes
  let base := s!"The {name} branch of `if`{inWord} cannot run on the stack it is given. Below the condition and the two quotations the stack is {renderStack below}, but the {name} branch takes {renderStack takes}."
  let rule := "Both branches run on the stack that is left once `if` has taken the condition and the two quotations, so each branch must start from that stack."
  match firstDifference takesValues belowValues with
  | some (depth, want, got) =>
      (base, s!"{capitalize (ordinalFromTop depth)} there is {renderType got}, but the {name} branch expects {renderType want}. Check the order of the values the branch uses (`swap` exchanges the top two), or what was pushed before the condition. {rule}")
  | none =>
      if takesValues.length > belowValues.length then
        (base, s!"The {name} branch takes more values than are there. Push them before the condition, or take them as parameters in the signature. {rule}")
      else (base, rule)

open Firth.Elaborator.StackEffect in
/-- The message and hint for a word or primitive handed values it does not
take, from the account of where each value came from (`Account.ofCall`):
what it takes, what it gets by source, and, when the pipeline found and
checked one, the edit that pushes them in its order. `none` when there is no
account, or its types disagree with the checker's. -/
private def callExplanation (inWord : String) (word : Option String) (wanted present : List AType)
    (account : Option Firth.Elaborator.CallAccount) : Option (String × String) := do
  let account ← account
  let count := wanted.length
  if account.values.length != count || present.length < count then none else
  let got := present.drop (present.length - count)
  -- The walk and the checker must agree on every type both know.
  if (got.zip account.types).any (fun (checked, walked) =>
      walked.any fun walked => checked.isConcrete && walked.isConcrete && !checked.sameShown walked) then none else
  let typed := (account.values.zip (got.zip account.types)).map fun (label, checked, walked) =>
    match (if checked.isKnown then some checked else walked.filter (·.isKnown)) with
    | some type => s!"{label} ({renderType type})"
    | none => label
  -- A word the environment defines outside the file has no names for its
  -- inputs in the account; its types are the checker's.
  let takes ← if !account.inputs.isEmpty then
      match operationRoles account.operation with
      | some roles =>
          if roles.length == account.inputs.length then
            some s!"takes {listing ((roles.zip account.inputs).map fun (role, input) => s!"{role} ({input.render})")}"
          else some s!"takes {", ".intercalate (account.inputs.map (·.render))}"
      | none => some s!"takes {", ".intercalate (account.inputs.map (·.render))}"
    else if wanted.all (·.isConcrete) then some s!"takes {", ".intercalate (wanted.map renderType)}"
    else none
  let message := s!"{account.operation}{inWord} {takes}, bottom to top, but here it gets, bottom to top, {listing typed}."
  match account.edit with
  | some edit =>
      let outcome := editOutcome (word.getD "") edit.after
      match edit.removed with
      | some (removed, line, column) =>
          -- Found by removing each item written before the operation in
          -- turn: this one alone lets the word check. Written out in place
          -- only when the text replaced is on one line.
          let rewrite := if edit.replacement.isEmpty then ""
            else s!": write `{edit.replacement}` in place of `{edit.written}` {editPlace edit.line edit.column}"
          pure (s!"{message} One value too many is pushed before it.",
            s!"Remove the `{removed}` written at line {line}, column {column}{rewrite}.{outcome}")
      | none =>
      pure (message, s!"These are the values {account.operation} takes, in another order. To push them in its order, write `{edit.replacement}` in place of `{edit.written}` {editPlace edit.line edit.column}.{outcome}")
  | none =>
      if !account.assignment.isEmpty then
        -- A primitive's inputs are told by what they are for, where the
        -- types alone repeat.
        let roles := operationRoles account.operation
        let roleOf (i : Nat) (input : Firth.Elaborator.StackEffect.DeclaredValue) : String :=
          match roles.bind (·[i]?) with
          | some role => role
          | none => s!"`{input.name.getD input.render}`"
        let quoted (texts : List String) := listing (texts.map (s!"`{·}`"))
        -- Inputs that could take the same values are one group, told where
        -- the first of them is.
        let parts := account.assignment.foldl (init := (([], []) : List String × List (List String)))
          fun (parts, seen) ((_, choices) : Firth.Elaborator.StackEffect.DeclaredValue × List String) =>
            if choices.length ≤ 1 then
              (parts, seen)
            else if seen.contains choices then (parts, seen)
            else
              let inputs := ((account.assignment.zipIdx.filter fun ((_, other), _) => other == choices)).map fun ((input, _), i) => roleOf i input
              (parts ++ [s!"{quoted choices} are for {listing inputs}, in the order you mean"], seen ++ [choices])
        let certain := account.assignment.zipIdx.filterMap fun ((input, choices), i) =>
          match choices with
          | [text] => some s!"`{text}` is for {roleOf i input}"
          | _ => none
        let certainText := if certain.isEmpty then "" else s!"By their names and types, {listing certain}. "
        pure (message, s!"These are the values {account.operation} takes, in another order. {certainText}Of the values of one type, {"; ".intercalate parts.1}: only you can tell which is which. Push them in the order of its inputs.")
      else
      match firstDifference wanted (present.drop (present.length - count)) with
      | some (depth, want, _) =>
          let index := count - 1 - depth
          let value := (typed[index]?).getD "the value there"
          pure (message, s!"{capitalize (ordinalFromTop depth)}, {value}, is not what {account.operation} takes there ({renderType want}). Check that it gets the values it should, in its order (`swap` exchanges the top two values), or the operation.")
      | none => none

open Firth.Elaborator.StackEffect in
/-- A call refused because the word's effect has no row, at the call or at an
`if` whose branch makes it (`closedCall`). Typing found that giving that word
a row removes the refusal. Moving the call to where nothing is below its
inputs, or giving the calling word no row either, can too, so the hint names
both ways. -/
private def closedCallExplanation (inWord : String) (diagnostic : Firth.Elaborator.StackEffect.Diagnostic)
    (closed : ClosedCall) : String × String :=
  let word := closed.word
  let because := s!"`{word}` takes the whole stack: its effect has no row"
  let message := match diagnostic.branchInput with
    | some (onTrueBranch, takes) =>
        let name := if onTrueBranch then "true" else "false"
        let runsOn := if takes == .empty then "can run only on an empty stack"
          else s!"takes {renderStack takes}"
        s!"The {name} branch of `if`{inWord} cannot run on the stack it is given, because of its call to `{word}`. {capitalize because}, so the {name} branch {runsOn}, but below the condition and the two quotations the stack is {renderStack diagnostic.state}."
    | none =>
        s!"{capitalize because}, but here{inWord} the stack before it is {renderStack diagnostic.state}, more than its inputs."
  -- A word in a vocabulary is declared by its own name, not the one that
  -- qualifies it.
  let declared := (word.splitOn ".").getLastD word
  let declare := match closed.withRow with
    | some effect => s!"declare it `: {declared} {effect}`: {closed.rowName} stands for the values below its inputs, which it leaves untouched"
    | none => "give its effect a row: a row variable bound with `forall`, below its inputs and below its outputs, stands for the values below its inputs, which it leaves untouched"
  let body := if closed.rowRefusesBody then
      s!" With only that change, `{word}`'s own body is refused, so its body has to change as well."
    else ""
  (message, s!"A word whose effect has no row can be called only where its inputs are all that is on the stack. To call `{word}` with other values below its inputs, {declare}.{body} Otherwise, call it only where nothing is below its inputs.")

open Firth.Elaborator.StackEffect in
/-- Whether `expected` has a `World` of usage `want` where `actual` has one of
usage `got`, comparing the two stacks position by position from the top. -/
private def worldUsages (want got : AUsage) (expected actual : List AType) : Bool :=
  let isWorld (usage : AUsage) (type : AType) : Bool :=
    type matches .con "World" [] _ && type.usage == usage
  (expected.reverse.zip actual.reverse).any fun (wanted, given) =>
    isWorld want wanted && isWorld got given

open Firth.Elaborator.StackEffect in
/-- The message and hint for a quotation given to a word that declares
another type for it. -/
private def callbackExplanation (inWord at_ : String) (fault : CallbackFault) : String × String :=
  let name := match fault.parameter with
    | some name => s!"`{name}`"
    | none => s!"{ordinalFromTop fault.position}"
  -- A value of a type not known yet reads `any`.
  let values (types : List AType) := if types.isEmpty then "nothing" else
    " ".intercalate (types.map fun
      | .mvar _ _ => "any"
      | type => renderType type)
  let effect (sides : List AType × List AType) :=
    s!"takes {values sides.1} and leaves {values sides.2}"
  let base := s!"`{at_}`{inWord} declares {name} as a quotation that {effect fault.declared}, but the one it is given {effect fault.given}."
  let shape := s!"a quotation that {effect fault.declared}"
  match fault.reason with
  | .arity => (base, s!"Write {shape}. A value it needs from around it can be a local, which it captures.")
  | .types =>
      let side (what : String) (declared given : List AType) : Option String :=
        -- A type not known yet differs from nothing.
        let given := if declared.length != given.length then given else
          (declared.zip given).map fun (want, got) => match got with
            | .mvar _ _ => want
            | got => got
        (firstDifference declared given).map fun (depth, want, got) =>
          if let some hint := shortQuotationHint want got then hint else
          s!"{capitalize (ordinalFromTop depth)} it {what} is {renderType got}, not {renderType want}."
      let differs := (side "takes" fault.declared.1 fault.given.1).orElse fun _ =>
        side "leaves" fault.declared.2 fault.given.2
      (base, s!"{(differs.map (· ++ " ")).getD ""}Write {shape}.")
  | .below =>
      (base ++ s!" So it changes the stack below the values `{at_}` gives it.",
        s!"`{at_}` leaves the stack below those values to its caller, so a quotation can read and replace values there only when it leaves the same types in the same places. Write {shape}, or give `{at_}` the value as an input if it declares one for it.")
  | .reads =>
      let below := fault.given.1.take (fault.given.1.length - fault.declared.1.length)
      (base ++ s!" So it needs {values below} on the stack below the values `{at_}` gives it, and that is not what lies there.",
        s!"Write {shape}, or put what it needs next below the inputs of `{at_}`. A value it needs from around it can also be a local, which it captures.")
  | .captures =>
      (s!"`{at_}`{inWord} is given a quotation for {name} that must be used exactly once, because it is declared `^linear` or captured a linear value, but `{at_}` may run {name} any number of times, or never.",
        s!"Pass the linear value on the stack to a quotation that takes it and leaves it, or use a word that declares its quotation `^linear`.")
  | .elsewhere =>
      (s!"`{at_}`{inWord} runs {name} on another stack than the one that the quotation it is given runs on.",
        s!"A quotation has one stack below what it takes, the same wherever it is used. Write it again where it is given, or make this code a word that takes the quotation as an input and runs it as often as it needs.")

open Firth.Elaborator.StackEffect in
/-- The message and hint for a call of a generic word at a type it cannot be
used at. Everything is said of the word as the source writes it; the names of
its instances are the compiler's. -/
private def typeArgumentExplanation (inWord : String) (fault : TypeArgumentFault) : String × String :=
  let callee := s!"`{fault.callee}`"
  let name := s!"`{fault.typeVariable}`"
  let type := (fault.type.map fun type => s!"`{renderType type}`").getD "?"
  let path := match fault.via with
    | [] => ""
    | via => s!" The call{inWord} of {", which calls ".intercalate (via.map (s!"`{·}`"))} leads there."
  let inWord := if fault.via.isEmpty then inWord else ""
  match fault.reason with
  | .undetermined =>
      let segments := fault.callee.splitOn "."
      let owner := ".".intercalate segments.dropLast
      -- What a match tests (`caseWord`), never shown to an author.
      if let [type, "case"] := fault.callee.splitOn "#" then
        (s!"Nothing here says which type the {name} of `{type}` in `{type} match`{inWord} is.",
          s!"It is read from the value the match is on. Put the match in a word whose stack effect declares that value, as in `(forall ρ; ρ x:{type} ... -- ...)`, with each argument written out.") else
      -- Of the primitives only `seq.empty` takes no value that would say.
      if fault.callee == "prim seq.empty" then
        (s!"Nothing here says which type the {name} of {callee}{inWord} is.",
          s!"It is read from the values around the call. Make the sequence in a word whose stack effect declares its type, as in `: empty-texts (forall ρ; ρ -- ρ xs:Seq Text) prim seq.empty;`, or give it to a word that declares the type.") else
      if fault.callee.startsWith "prim " then
        (s!"Nothing here says which type the {name} of {callee}{inWord} is.",
          s!"It is read from the values {callee} is given. Put it in a word whose stack effect declares them, as in `: same (forall ρ; ρ a:Int b:Int -- ρ c:Bool) prim = ;`, or run the quotation it is in on values of a known type.") else
      -- An operation of a declared type, as `Option.none`.
      if !owner.isEmpty && ((owner.splitOn ".").getLastD "").front.isUpper then
        (s!"Nothing here says which type the {name} of {callee}{inWord} is.",
          s!"It is read from the values around the call. Make the value in a word whose stack effect declares its type, as in `(forall ρ; ρ -- ρ x:{owner} ...)`, with each argument written out.") else
      (s!"{callee}{inWord} is generic, and nothing here says which type its {name} is.",
        s!"The types of a generic word are read from the values it is given. Here {name} is only in the type of a quotation that takes or leaves any type, as `[ drop ]` does. Put the code in a word that declares the type, as in `: ignore (forall ρ; ρ x:Int -- ρ) drop;`, and pass `[ ignore ]`.")
  | .conflicting first second other =>
      let label (text : String) := if text.isEmpty then "an input" else s!"`{text}`"
      (s!"{callee}{inWord} needs one type for its {name}, but {label first} makes it {type} and {label second} makes it `{renderType other}`.",
        s!"Every {name} in the stack effect of {callee} stands for the same type at one call. Give it values that agree, or check their order.")
  | .copied word file place =>
      (s!"{callee}{inWord} is used with {type} for its {name}, but `{word}` copies or drops a value of that type ({file}:{place.start.line}:{place.start.column}), and a {type} value must be used exactly once.",
        s!"Use a word that passes the value on exactly once on every path, or keep the {type} value on the stack and let a quotation work on it there.")
  | .held word file place holder =>
      if holder matches .con _ [] _ | .var _ then
        (s!"{callee}{inWord} is used with {type} for its {name}, but `{word}` gives a value of that type to a primitive that takes only data ({file}:{place.start.line}:{place.start.column}), and a {type} value must be used exactly once.",
          s!"Keep the {type} value on the stack below the ones the word takes.") else
      (s!"{callee}{inWord} is used with {type} for its {name}, but `{word}` makes or uses `{renderType holder}` ({file}:{place.start.line}:{place.start.column}), and what a type holds is data: a {type} value must be used exactly once, so none can be held.",
        s!"Use a word that passes the value on without putting it in a sequence, a record or a variant, or keep the {type} value on the stack beside them.")
  | .quotation =>
      (s!"{callee}{inWord} would have the quotation type {type} for its {name}.{path}",
        if fault.callee.startsWith "prim " then "This primitive takes only data: `Int`, `Bool`, `Unit`, `Text`, a sequence, a record or a variant. Run the quotation with `call` and give it the results." else
        s!"A type variable stands for a type of data or for `World`, not for a quotation's type. Declare the input as a quotation, as in `f:[ x:Int -- y:Int ]`, in a word of its own.")
  | .usage =>
      let own := match fault.type with
        | some (.con head args _) => s!"`{renderType (.con head args (ownUsage head))}`"
        | _ => type
      (s!"{callee}{inWord} would have {type} for its {name}, and a type variable stands for a type with its own usage: {own}.{path}",
        s!"Declare the value {own} if it is one. If it has to be {type}, use a word that declares that type.")
  | .notData used =>
      if fault.type == some used then
        (s!"{callee}{inWord} would have {type} for its {name}.{path}",
          if fault.callee.startsWith "prim " then "This primitive takes only data: `Int`, `Bool`, `Unit`, `Text`, a sequence, a record or a variant. Keep the value on the stack below the ones it takes." else
          "A type variable stands for a type of data or for `World`. Write a word that declares this type instead.")
      else
        (s!"{callee}{inWord} would have {type} for its {name}, which makes `{renderType used}`, and that is not a type.{path}",
          "The argument of a type is data: `Int`, `Bool`, `Unit`, `Text`, a sequence, a record or a variant.")
  | .growing =>
      (s!"{callee}{inWord} is called with {type} for its {name}, on a path that leads back to the same word, so each turn would need the word at a larger type, without end.",
        s!"When a generic word calls itself, directly or through others, each type it passes on must be one of its own type variables alone or a type without any.")

open Firth.Elaborator.StackEffect in
/-- The row a quotation runs on, where its declared type was given a row
because it names none, and it does not run on every stack. -/
private def unwrittenRow (implicitRows : List String) : AType → AType → Option String
  | .quotation declared _ _, .quotation input _ _ =>
      match (stackValues declared).2, (stackValues input).2 with
      | some (.rigid declared), some (.rigid row) =>
          if implicitRows.contains declared && row != declared then some row else none
      | _, _ => none
  | _, _ => none

open Firth.Elaborator.StackEffect in
/-- A plain-language sentence and a repair hint for a checker diagnostic,
written for an author who sees only this message and the source. -/
private def explain (diagnostic : Firth.Elaborator.StackEffect.Diagnostic) : String × String :=
  let at_ := diagnostic.subject.getD "this operation"
  let inWord := match diagnostic.word with
    | some word => s!" in `{word}`"
    | none => ""
  let before := renderStack diagnostic.state
  let composed :=
    let place := if diagnostic.subject.isSome then s!"At `{at_}`{inWord}" else s!"By what `{diagnostic.word.getD "this word"}` leaves,"
    (s!"{place} it is settled how often each of the two quotations that a `compose` joins may be used, and the quotation made of them is used in another way.",
      "A quotation made by `compose` may be copied or dropped when both of its parts may, and must be used exactly once, as a `^linear` one must, when one of them must. Where a `^linear` quotation is taken, give `compose` a `^linear` part, or declare the one that is taken without `^linear`." ++
        (if diagnostic.linearQuotations.isEmpty then "" else
          let names := ", ".intercalate (diagnostic.linearQuotations.map fun name => s!"`{name}`")
          s!" The parameter {names} does not make it `^linear` for certain: a call may give one that may be copied."))
  let expected := diagnostic.expected.map stackValues
  let actual := diagnostic.actual.map stackValues
  let rowNote := " Here ρ stands for the caller's values that this word must leave untouched."
  if let some closed := diagnostic.closedCall.filter (·.reported == diagnostic.primary) then
    closedCallExplanation inWord diagnostic closed else
  if let some fault := diagnostic.callback then callbackExplanation inWord at_ fault else
  if let some fault := diagnostic.typeArgument then typeArgumentExplanation inWord fault else
  if let some (instance_, reason) := diagnostic.instanceFailure then
    let accepted := if instance_ == at_ then "was accepted, but the checker refused it once the generic words it uses had their types"
      else s!"was accepted for every type, but the checker refused it as `{instance_}`"
    (s!"`{at_}`{inWord} {accepted} ({reason}).",
      "This is a defect of Firth's elaborator, not of the program. Please report it with the source.") else
  match diagnostic.code, expected, actual with
  | "firth.type.declared-effect-mismatch", some (declared, _), some (left, _) =>
      let word := diagnostic.word.getD "this word"
      let base := s!"`{word}` declares that it leaves {(diagnostic.expected.map renderStack).getD "?"} but its body leaves {(diagnostic.actual.map renderStack).getD "?"}."
      if left.length > declared.length then
        (base, extraValuesHint declared left ++ rowNote)
      else if left.length < declared.length then
        let missing := declared.length - left.length
        (base, s!"The body leaves {plural missing "value"} fewer than declared. Something consumes a value it should keep: copy it first with `dup`, or fix the signature." ++ rowNote)
      else match firstDifference declared left with
        | some (depth, want, got) =>
            match unwrittenRow diagnostic.implicitRows want got with
            | some row =>
                (base, s!"{capitalize (ordinalFromTop depth)} is a quotation that runs only on the stack {row}, because it runs a quotation this word was given, or was itself run there, but its declared type names no row, so it says that the quotation runs on any stack. Write the row first on both sides of that type, as in `[ {row} x:Int -- {row} y:Int ]`.")
            | none =>
            (base, s!"{capitalize (ordinalFromTop depth)} is {renderType got} but the signature says {renderType want}. Convert it or change the declared output type.")
        | none => (base, "The stack shapes differ; compare the declared output with the body's result value by value.")
  | "firth.type.primitive-input-mismatch", some (wanted, _), some (present, row)
  | "firth.type.word-input-mismatch", some (wanted, _), some (present, row) =>
      let base := s!"`{at_}`{inWord} needs {renderValues wanted} on top of the stack, but the stack before it is {before}."
      match callExplanation inWord diagnostic.word wanted present diagnostic.callAccount with
      | some explanation => explanation
      | none =>
      if present.length < wanted.length && row.isSome then
        (base, s!"`{at_}` takes {plural wanted.length "value"} but only {plural present.length "value"} {if present.length == 1 then "is" else "are"} available. Push or keep the missing input before it (for example `dup` to copy, or `over` if defined), or take it as a parameter in the signature." ++ rowNote)
      else match firstDifference wanted present with
        | some (depth, want, got) =>
            (base, s!"{capitalize (ordinalFromTop depth)} is {renderType got} but `{at_}` expects {renderType want}. Check the argument order (`swap` exchanges the top two values) or the operation.")
        | none => (base, s!"The inputs to `{at_}` do not match its signature {renderValues wanted}.")
  | "firth.type.stack-underflow", _, _ =>
      match diagnostic.callAccount.filter (·.missing > 0) with
      | some account => shortExplanation inWord diagnostic.word account
      | none =>
      let count := match operandsNeeded at_ with
        | some count => s!" needs {plural count "value"} and"
        | none => ""
      (s!"`{at_}`{inWord}{count} ran out of values: the stack before it is {before}.",
        "A word can only use values declared as inputs in its signature or pushed earlier in its body. Add the missing input to the signature or push it first." ++ rowNote)
  | "firth.type.expected-bool", _, _ =>
      (s!"`if`{inWord} needs a Bool condition under its two quotations, but the stack before it is {before}.",
        "Write `condition [ then-branch ] [ else-branch ] if`, where the condition is Bool, for example from `prim <` or `prim =`.")
  | "firth.type.unknown-type", _, _ =>
      let types := s!"The types a stack effect can declare are `Int`, `Bool`, `Unit`, `Text`, a sequence of any type of data, as `Seq Int`, `Seq Text` or `Seq (Seq Int)`, and `World`, written `World^linear`, for input and output. The type of a quotation is what it takes and leaves, with a name for each value: `f:[ x:Int -- y:Int ]`. A word for any type binds a type variable, one capital letter with digits after it if any, as in `(forall ρ T; ρ x:T -- ρ y:T)`. A `record` or `variant` that this file declares, or that a file it imports exports, is a type by its name."
      let place := match diagnostic.word with
        | some word => s!" in the stack effect of `{word}`"
        | none => ""
      match diagnostic.unknownReason with
      | some .bareSeq =>
          (s!"`{at_}`{place} needs its element type.", s!"Write the type of its elements after it, as in `Seq Int`. {types}")
      -- `Seq` is the one constructor that takes an argument.
      | some reason@(.notAdmitted) | some reason@(.wrongArity _) =>
          if !at_.startsWith "Seq" then
            if let .wrongArity arity := reason then
              (s!"`{at_}`{place} is not a type: `{(at_.splitOn " ").headD at_}` takes {if arity == 0 then "no arguments" else if arity == 1 then "1 argument" else s!"{arity} arguments"}.",
                "Write one type for each parameter its declaration has, with spaces between them. An argument that has arguments goes in parentheses, as in `Option (Seq Int)`.")
            else (s!"`{at_}`{place} is not a type: its argument is not data.",
              "The world and quotations cannot be held in a record or variant, or be the argument of one. Pass them on the stack beside it.")
          else
          let argument := (at_.drop 4).toString
          if reason matches .wrongArity _ then
            (s!"`{at_}`{place} is not a type: `Seq` takes one argument.",
              if ["Int", "Bool", "Unit", "Text"].contains ((argument.splitOn " ").headD "") then "Write the one type of its elements, as in `Seq Int`."
              else s!"An argument that has arguments goes in parentheses: write `Seq ({argument})` if that is the element type.")
          else
          (s!"`{at_}`{place} is not a type: a sequence holds data, and the world and quotations are not.",
            "Pass them on the stack beside the sequence.")
      | some .unknownName | none => (s!"`{at_}`{place} is not a type.", types)
  | "firth.type.unbound-type-variable", _, _ =>
      (s!"`{at_}` in the stack effect{(diagnostic.word.map (s!" of `{·}`")).getD ""} is a type variable that its `forall` does not bind.",
        s!"Bind it after the row, as in `(forall ρ {at_}; ρ x:{at_} -- ρ y:{at_})`. A name of one capital letter, or one with digits after it, is always a type variable.")
  | "firth.type.undetermined-type-variable", _, _ =>
      (s!"The type variable `{at_}`{(diagnostic.word.map (s!" of `{·}`")).getD ""} is in none of the word's inputs, so no call could say which type it is.",
        s!"Give the word an input whose type mentions `{at_}`, a quotation's included, or remove `{at_}` from the `forall`.")
  | "firth.type.instance-limit", _, _ =>
      (s!"The program needs more than {Firth.Elaborator.maxInstances} instances of its generic words, and the call of `{at_}`{inWord} asks for one too many.",
        "Each choice of types, and of a `^linear` quotation or not, is an instance. Use fewer different types, or fewer `^linear` parameters in one word.")
  | "firth.type.type-size", _, _ =>
      let limits := s!"the most is {maxTypeSize} names, counting each argument every time it is held and a name of more than 60 bytes once for each 60, and arguments {maxTypeNesting} deep" ++
        if [diagnostic.subject, diagnostic.typePlace, diagnostic.typeMaker.map (·.1), diagnostic.typeMaker.map (·.2)].any
            (·.any Firth.Elaborator.isPrivateName) then
          ". The name of a word or type that its file does not export counts with the file's path, so a file with a shorter path, or an `export` of the name, makes it smaller"
        else ""
      let at_ := (at_.splitOn "#").headD at_
      ((match diagnostic.typePlace with
        | some "" => s!"A type in the stack effect{(diagnostic.word.map (s!" of `{·}`")).getD ""} is too large: {limits}."
        | some place => if diagnostic.subject.isNone then
            s!"The type of `{place}` in the stack effect{(diagnostic.word.map (s!" of `{·}`")).getD ""} is too large: {limits}." else
            s!"What `{place}` of `{at_}` holds{inWord} has a type that is too large: {limits}."
        | none => match diagnostic.typeMaker with
        | some (word, call) => s!"The call of `{at_}`{inWord} leads to `{(call.splitOn "#").headD call}` in `{word}`, which makes or uses a type that is too large at these types: {limits}."
        | none => s!"`{at_}`{inWord} makes or uses a type that is too large: {limits}."),
        "Declare a record or variant for an inner part of the type, which counts as one name.")
  | "firth.type.expected-quotation", _, _ =>
      (s!"`{at_}`{inWord} needs a quotation, but the stack before it is {before}.",
        "Put a `[ ... ]` quotation where the operation expects one.")
  | "firth.type.branch-mismatch", _, _ =>
      match diagnostic.ifAccount.bind fun account =>
          accountExplanation (diagnostic.word.getD "") account
            (diagnostic.branchInput.map fun (onTrueBranch, _) =>
              (onTrueBranch, (stackValues diagnostic.state).1)) with
      | some explanation => explanation
      | none =>
      match diagnostic.branchOutputs, diagnostic.branchInput with
      | some (onTrue, onFalse), _ => branchExplanation inWord diagnostic.state onTrue onFalse
      | none, some (onTrueBranch, takes) => branchInputExplanation inWord diagnostic.state onTrueBranch takes
      | none, none =>
      (s!"The two branches of `if`{inWord} leave different stacks.",
        s!"Both branches must leave the same number and types of values. Expected {(diagnostic.expected.map renderStack).getD "?"}, found {(diagnostic.actual.map renderStack).getD "?"}.")
  | "firth.type.quotation-input-mismatch", _, _ =>
      (s!"The quotation run by `{at_}`{inWord} does not accept the stack below it ({before}).",
        "Check what the quotation body consumes against the values available under it.")
  | "firth.type.occurs-check", _, _ =>
      (s!"The type of a value given to `{at_}`{inWord} would have to contain itself; the stack before it is {before}." ++
          (match diagnostic.expected, diagnostic.actual with
            | some wanted, some found => s!" Expected {renderStack wanted}, found {renderStack found}."
            | _, _ => ""),
        -- No primitive runs a quotation it is given.
        if !diagnostic.quotationLoop || at_.startsWith "prim " then
          "No type contains itself, so a value cannot have the type of what holds it, as when a sequence is pushed onto itself. Check which value is given to which input."
        else
        "The type of a quotation says what lies below the values it takes, so one quotation cannot run on two different stacks, nor on one that holds a copy of itself. Make a quotation for each use, or give it to a word that takes it as an input and may run it as often as it needs, as in `: twice (forall ρ; ρ x:Int q:[ x:Int -- y:Int ] -- ρ y:Int) ...;`.")
  | "firth.name.unknown-word", _, _ =>
      (s!"`{at_}`{inWord} is not a defined word.",
        s!"Define it with `: {at_} (forall ρ; ρ in:Int^many -- ρ out:Int^many) ...;` or fix the spelling. Primitives are written with `prim`: {primitiveList}.")
  | "firth.name.unknown-primitive", _, _ =>
      (s!"`{at_}`{inWord} is not a primitive.", availablePrimitives)
  | "firth.linearity.usage-mismatch", some want, some got =>
      if diagnostic.ofComposed then composed else
      if diagnostic.subject.isSome && worldUsages .linear .many want.1 got.1 then
        (s!"`{at_}`{inWord} takes a `World^linear`, but it gets a `World` declared without `^linear`.",
          "Write `World^linear` in the word's stack effect, as in `w:World^linear`. A type with no usage is `^many`, a value that may be copied and dropped, and the `World` may not.")
      else if diagnostic.subject.isSome then
        (s!"`{at_}`{inWord} copies or drops a value that must be used exactly once.",
          "Linear values cannot be duplicated or dropped; pass them on instead.")
      else
        (s!"`{diagnostic.word.getD "this word"}` declares that it leaves {(diagnostic.expected.map renderStack).getD "?"} but its body leaves {(diagnostic.actual.map renderStack).getD "?"}, and one of these must be used exactly once where the other may be copied and dropped.",
          -- A `World` that may be copied is of no use, so the declaration that
          -- lacks `^linear` is the wrong one, on whichever side it is.
          if worldUsages .linear .many want.1 got.1 || worldUsages .many .linear want.1 got.1 then
            "Write `World^linear` in the word's stack effect where it has a `World` without `^linear`, as in `w:World^linear`, before and after the `--`. A type with no usage is `^many`, a value that may be copied and dropped, and the `World` may not."
          else if diagnostic.linearQuotations.isEmpty then "Declare the output with the usage of the value the body leaves: `^linear` for one that must be used exactly once."
          else "A `^linear` quotation parameter, or a quotation made from one, cannot be an output: each call chooses the parameter's usage, and an output has one usage. Run it here instead.")
  | "firth.type.quotation-compose-mismatch", some first, some second =>
      -- Where the values alone do not show the difference, the rows do.
      let whole := first.1.isEmpty || second.1.isEmpty || (firstDifference first.1 second.1).isNone
      let side (values : List AType) (stack : Option AStack) :=
        if whole then (stack.map renderStack).getD "?" else renderValues values
      (s!"`{at_}`{inWord} joins two quotations that do not fit: the first leaves {side first.1 diagnostic.expected} where the second takes {side second.1 diagnostic.actual}.",
        "`f g compose` runs `f` and then `g`, so what `f` leaves has to be what `g` takes.")
  | "firth.linearity.usage-mismatch", _, _ =>
      if diagnostic.ofComposed then composed else
      if diagnostic.linearLeft == some .others then
        (s!"The two branches of `if`{inWord} do not leave the same `^linear` quotation: they leave different ones in the same place.",
          "Leave the same ones after both branches, and call the others inside the branches. Two `^linear` quotation parameters never have the same type, even when they are written alike: each call chooses a usage for each of them.") else
      if diagnostic.linearLeft.isSome then
        (s!"The two branches of `if`{inWord} leave two `^linear` quotations in different orders.",
          "Leave them in the same order in both branches. Two `^linear` quotation parameters never have the same type, even when they are written alike: each call chooses a usage for each of them.") else
      (s!"`{at_}`{inWord} copies or drops a value that must be used exactly once.",
        "Linear values cannot be duplicated or dropped; pass them on instead.")
  | code, _, _ =>
      if let some fault := diagnostic.twoStacks then
        let start := fault.other.start
        let other := s!"line {start.line}" ++
          (if start.line == diagnostic.primary.start.line then s!", column {start.column}" else "")
        (s!"The quotation in the local `{fault.held}`{inWord} would need two stacks: " ++
          s!"its use here needs another than its use at {other}. A quotation has one stack below what it takes, the same wherever it is used.",
          s!"Make a quotation for each of the two uses: write the `[ ... ]` again in place of one `{fault.held}`, or run again there the word or the `if` that left it.") else
      let detail := match diagnostic.expected, diagnostic.actual with
        | some wanted, some found => s!" Expected {renderStack wanted}, found {renderStack found}."
        | _, _ => ""
      (s!"`{at_}`{inWord} failed the check {code}; the stack before it is {before}.{detail}", "")

open Firth.Elaborator.StackEffect in
private def stackEffectParams (diagnostic : Firth.Elaborator.StackEffect.Diagnostic) : Json :=
  let (message, hint) := explain diagnostic
  -- Checked by the pipeline (`conditionEdit`): the error is in the
  -- condition of an `if` written after its quotations, or at that `if`.
  let hint := match diagnostic.conditionEdit with
    | some edit =>
        let atIf := if diagnostic.code == "firth.type.expected-bool" then
            "`if` finds the condition on top of its two quotations, not under them"
          else "this is in the condition of an `if`, written after its two quotations, so they are on the stack under it"
        s!"{capitalize atIf}. `if` takes the condition first, then the two quotations, and runs the first quotation when the condition is true. Write the condition before the first `[`: write `{edit.replacement}` in place of `{edit.written}` {editPlace edit.line edit.column}.{editOutcome (diagnostic.word.getD "") edit.after}"
    | none => hint
  -- A value whose type is one of the word's own variables, where a type is
  -- needed.
  let rigid := match diagnostic.expected, diagnostic.actual with
    | some wanted, some found =>
        match firstDifference (stackValues wanted).1 (stackValues found).1 with
        | some (_, _, .var name) =>
            -- Not where values are only in the wrong order.
            if diagnostic.typeArgument.isNone && (diagnostic.callAccount.bind (·.edit)).isNone then some name else none
        | _ => none
    | _, _ => none
  let hint := match rigid with
    | some name => hint ++ s!" `{name}` stands for whatever type a caller chooses, so this word can only move, copy or drop such a value, or pass it to a word or quotation that takes any type or that type."
    | none => hint
  let hint := if diagnostic.linearQuotations.isEmpty || diagnostic.linearLeft.isSome || diagnostic.ofComposed then hint
    else " ".intercalate ([hint].filter (!·.isEmpty) ++ [linearQuotationsHint diagnostic.linearQuotations])
  let hint := if !diagnostic.searchStopped then hint else
    " ".intercalate ([hint].filter (!·.isEmpty) ++ [searchStoppedHint])
  let hint := let note := undecidedNote message
    if hint.isEmpty then note.trimAscii.toString else hint ++ note
  let fields := [("message", Json.str message), ("state", .str (renderStack diagnostic.state))]
  let fields := match diagnostic.word with
    | some word => ("word", .str word) :: fields
    | none => fields
  let fields := match diagnostic.subject with
    | some subject => fields ++ [("at", .str subject)]
    | none => fields
  let fields := match diagnostic.expected with
    | some stack => fields ++ [("expected", .str (renderStack stack))]
    | none => fields
  let fields := match diagnostic.actual with
    | some stack => fields ++ [("actual", .str (renderStack stack))]
    | none => fields
  let fields := match diagnostic.branchOutputs with
    | some (onTrue, onFalse) =>
        fields ++ [("true_branch", .str (renderStack onTrue)), ("false_branch", .str (renderStack onFalse))]
    | none => fields
  let fields := match diagnostic.branchInput with
    | some (onTrueBranch, takes) =>
        fields ++ [("branch", .str (if onTrueBranch then "true" else "false")), ("branch_takes", .str (renderStack takes))]
    | none => fields
  let fields := if hint.isEmpty then fields else fields ++ [("hint", .str hint)]
  .mkObj fields

def stackEffectEnvelope (context : EmissionContext)
    (diagnostic : Firth.Elaborator.StackEffect.Diagnostic) : Envelope :=
  let state := stackValue diagnostic.state
  envelope context {
    code := diagnostic.code
    severity := "error"
    messageKey := messageKey diagnostic.code
    messageParams := stackEffectParams diagnostic
    location := locationFromSpan context.source diagnostic.primary
    cause := {
      kind := causeForCode diagnostic.code
      data := .mkObj [("state", opaqueJson state)] }
    expectedStack := diagnostic.expected.map stackValue
    actualStack := diagnostic.actual.map stackValue }

def encodeStackEffectDiagnostic (context : EmissionContext)
    (diagnostic : Firth.Elaborator.StackEffect.Diagnostic) : String :=
  encode (stackEffectEnvelope context diagnostic)

def typedHoleEnvelope (context : EmissionContext) (holeId : String)
    (hole : Firth.Elaborator.StackEffect.TypedHole) : Envelope :=
  .typedHole context.payloadId context.requestId {
    holeId
    location := locationFromSpan context.source hole.span
    inferredStackState := stackValue hole.state
    obligations := context.obligations }

def encodeTypedHole (context : EmissionContext) (holeId : String)
    (hole : Firth.Elaborator.StackEffect.TypedHole) : String :=
  encode (typedHoleEnvelope context holeId hole)

private def sourceKey : LocationSource → String
  | .uri uri | .uriAndPath uri _ => uri
  | .path path => path

private def positionBefore (left right : Position) : Bool :=
  left.line < right.line || (left.line == right.line && left.column < right.column)

private def rangeBefore (left right : SourceRange) : Bool :=
  if left.start == right.start then
    if left.stop == right.stop then false else positionBefore left.stop right.stop
  else positionBefore left.start right.start

private def diagnosticBefore (left right : Envelope) : Bool :=
  match left.body, right.body with
  | .diagnostic leftBody, .diagnostic rightBody =>
      let leftSource := sourceKey leftBody.location.source
      let rightSource := sourceKey rightBody.location.source
      if leftSource != rightSource then leftSource < rightSource
      else if leftBody.location.range != rightBody.location.range then
        rangeBefore leftBody.location.range rightBody.location.range
      else if leftBody.code != rightBody.code then leftBody.code < rightBody.code
      else left.payloadId < right.payloadId
  | .diagnostic _, _ => true
  | _, .diagnostic _ => false
  | _, _ => left.payloadId < right.payloadId

def sortDiagnosticEnvelopes (envelopes : List Envelope) : List Envelope :=
  envelopes.mergeSort diagnosticBefore

inductive StructuredElaborationResult where
  | success (program : Firth.Elaborator.CheckedProgram)
  | failure (diagnostics : List Envelope)

private def sourcePath : LocationSource → String
  | .uri uri => uri
  | .path path => path
  | .uriAndPath uri path => if path.isEmpty then uri else path

/-- A word not type-checked because a word it calls has no valid signature:
said as an error, so that its silence is never read as a pass. -/
private def uncheckedEnvelope (context : EmissionContext) (word callee : String)
    (span : Firth.Elaborator.Span) : Envelope :=
  envelope context {
    code := "firth.type.unchecked-word"
    severity := "error"
    messageKey := messageKey "firth.type.unchecked-word"
    messageParams := .mkObj [
      ("message", .str s!"`{word}` was not checked, because it calls `{callee}`, whose stack effect is not a valid signature."),
      ("hint", .str s!"Fix the stack effect of `{callee}` first; `{word}` is then checked against it, and may have errors of its own."),
      ("word", .str word)]
    location := locationFromSpan context.source span
    cause := { kind := "type-checking" }
    expectedStack := none
    actualStack := none }

/-- A word that was erased and typed, and of which it is not clear that its
values lie where the source means them. The author has nothing to correct. -/
private def misplacedEnvelope (context : EmissionContext) (word : String)
    (refusal : Firth.Elaborator.PlacementCheck.Refusal) : Envelope :=
  let subject := match refusal.name with
    | some name => s!"the local `{name}`"
    | none => "every value"
  envelope context {
    code := "firth.elaboration.misplaced-value"
    severity := "error"
    messageKey := messageKey "firth.elaboration.misplaced-value"
    messageParams := .mkObj ([("word", .str word)] ++
      (refusal.name.map fun name => ("name", .str name)).toList ++
      [("message", .str s!"The compiler could not confirm that `{word}`, as compiled, keeps {subject} in its place on the stack here, so it refuses `{word}` rather than risk a wrong result."),
        ("hint", .str "This is a limit of the compiler, not a mistake in the word. Most often a quotation runs that fits only the stack it was made on, and a `locals` block has since named a value of that stack: run that quotation before the `locals` block, or give its body where it runs. Where an `if` chooses between quotations, write their code there in place of a word that returns one. In a quotation that runs both one it is given and one that a word returned, name the given one in `locals` and run it with a word that does `call`. In a quotation, leave out code after a call that never returns, and drop a local that is not used before that call. Split a word whose types are very large."),
        ("reason", .str refusal.reason)])
    location := locationFromSpan context.source refusal.span
    cause := { kind := "elaboration" }
    expectedStack := none
    actualStack := none }

/-- `callees` as prose: "`f`", "`f` and `g`", "`f`, `g` and `h`". -/
private def wordList (callees : List String) : String :=
  match callees.map (s!"`{·}`") |>.reverse with
  | [] => ""
  | [one] => one
  | last :: rest => s!"{", ".intercalate rest.reverse} and {last}"

/-- The sentence saying that `word`'s error was found against the declared
effects of `callees`, which have errors of their own: fixing one of their
effects rather than its body can change this report, or remove it. -/
def assumesClause (word : String) (callees : List String) : String :=
  match callees with
  | [callee] =>
      s!"`{word}` calls `{callee}`, which has an error of its own; this report assumes `{callee}` keeps its stack effect."
  | _ =>
      s!"`{word}` calls {wordList callees}, which have errors of their own; this report assumes they keep their stack effects."

/-- The sentence saying that the edit a hint offers was checked against the
declared effects of `callees`, which have errors of their own, though the
report itself does not depend on them. -/
def editAssumesClause (callees : List String) : String :=
  match callees with
  | [callee] => s!"That edit was checked assuming `{callee}`, which has an error of its own, keeps its stack effect."
  | _ => s!"That edit was checked assuming {wordList callees}, which have errors of their own, keep their stack effects."

/-- The clause joins the message, where a reader of the report sees it, and
the callees are also given as `message_params.assumes`. Callees only the
hint's checked edit depends on join the hint instead, as
`message_params.edit_assumes`. -/
private def withAssumes (word : String) (callees edits : List String) (envelope : Envelope) :
    Envelope :=
  match envelope.body with
  | .diagnostic diagnostic =>
      match diagnostic.messageParams with
      | .obj fields =>
          let append (fields : Std.TreeMap.Raw String Lean.Json compare) (key clause : String) :=
            match fields.get? key with
            | some (.str text) => fields.insert key (.str s!"{text} {clause}")
            | _ => fields.insert key (.str clause)
          let names (list : List String) : Lean.Json := .arr (list.map Lean.Json.str).toArray
          let fields := if callees.isEmpty then fields else
            (append fields "message" (assumesClause word callees)).insert "assumes" (names callees)
          let fields := if edits.isEmpty then fields else
            (append fields "hint" (editAssumesClause edits)).insert "edit_assumes" (names edits)
          { envelope with body := .diagnostic { diagnostic with messageParams := .obj fields } }
      | _ => envelope
  | _ => envelope

/-- A match the type checker refused, said of its arms. -/
private def matchEnvelope (context : EmissionContext) (word : String)
    (fault : Firth.Elaborator.MatchFault) : Envelope :=
  let (message, hint) := matchExplanation word fault
  envelope context {
    code := fault.code
    severity := "error"
    messageKey := messageKey fault.code
    messageParams := .mkObj ([("type", .str fault.type)] ++
      (fault.arm.map fun arm => ("name", .str arm)).toList ++
      (if word.isEmpty then [] else [("word", .str word)]) ++
      [("message", .str message), ("hint", .str hint)])
    location := locationFromSpan context.source fault.primary
    cause := { kind := "type-checking" }
    expectedStack := none
    actualStack := none }

private def pipelineDiagnosticEnvelope (context : EmissionContext) :
    Firth.Elaborator.PipelineDiagnostic → Envelope
  | .parse error => parserEnvelope context error
  | .erasure word error => erasureEnvelope context error word
  | .stackEffect diagnostic => stackEffectEnvelope context diagnostic
  | .matched word fault => matchEnvelope context word fault
  | .misplaced word refusal => misplacedEnvelope context word refusal
  | .unchecked word callee span => uncheckedEnvelope context word callee span
  | .assumes word callees edits inner => withAssumes word callees edits (pipelineDiagnosticEnvelope context inner)

private def positionWithin (span : Firth.Elaborator.Span) (position : Position) : Bool :=
  let start : Position := { line := span.start.line, column := span.start.column }
  let stop : Position := { line := span.stop.line, column := span.stop.column }
  !positionBefore position start && !positionBefore stop position

/-- The word a diagnostic is in, as `message_params.word`, unless it names one
already: with an error reported for each word, a reader needs to know which
word each is in. -/
private def withWord (words : List (String × Firth.Elaborator.Span)) (envelope : Envelope) :
    Envelope :=
  match envelope.body with
  | .diagnostic diagnostic =>
      match diagnostic.messageParams, words.find? (positionWithin ·.2 diagnostic.location.range.start) with
      | .obj fields, some (word, _) =>
          if fields.contains "word" then envelope else
          { envelope with body := .diagnostic { diagnostic with
              messageParams := .obj (fields.insert "word" (.str word)) } }
      | _, _ => envelope
  | _ => envelope

/-- Payload ids made unique within one response, which the protocol requires
(`validateBatch`): the first keeps its id, a later one with the same id gets
`.2`, `.3`, ... by its place in the list. -/
private def uniquePayloadIds (envelopes : List Envelope) : List Envelope :=
  let (_, out) := envelopes.foldl (init := (([] : List String), ([] : List Envelope)))
    fun (seen, out) envelope =>
      let id := if seen.contains envelope.payloadId
        then s!"{envelope.payloadId}.{out.length + 1}" else envelope.payloadId
      (id :: envelope.payloadId :: seen, out ++ [{ envelope with payloadId := id }])
  out

/-- `text` with the checker's inferred variables numbered in the order they
first appear, one numbering for each kind: rows, types and usages. Two reports that differ only in how many
variables the checker made before them then read the same. -/
private def renumberVariables (text : String) : String :=
  let kinds := [["Row.mvar "], ["AType.mvar "], ["AUsage.mvar "]]
  kinds.foldl (init := text) fun text prefixes =>
    (prefixes.foldl (init := (text, ([] : List String))) fun (text, seen) pre =>
      match text.splitOn pre with
      | [] => (text, seen)
      | first :: parts =>
          let (pieces, seen) := parts.foldl (init := ([first], seen)) fun (pieces, seen) part =>
            let digits := String.ofList (part.toList.takeWhile Char.isDigit)
            if digits.isEmpty then (pieces ++ [part], seen) else
            let seen := if seen.contains digits then seen else seen ++ [digits]
            (pieces ++ [s!"{seen.idxOf digits}" ++ String.ofList (part.toList.drop digits.length)], seen)
          (pre.intercalate pieces, seen)).1

/-- The bytes of `source` from `start` to `stop`. -/
private def sourceBytes (source : String) (start stop : Nat) : String :=
  (String.fromUTF8? (source.toUTF8.extract start stop)).getD ""

/-- A report of a call to a word whose effect has no row, with that word's
effect written with a row, when the word is declared in the source, and
whether the source with only that effect changed is refused in the word's own
body (a word it calls with no row, say) where `reports`, the source's own
reports other than this one, have nothing there. -/
private partial def withClosedEffect (context : EmissionContext)
    (config : Firth.Elaborator.PipelineConfig) (source : String)
    (declared : List Firth.Elaborator.WordDefinition) (reports : List Firth.Elaborator.PipelineDiagnostic) :
    Firth.Elaborator.PipelineDiagnostic → Firth.Elaborator.PipelineDiagnostic
  | .stackEffect diagnostic => .stackEffect { diagnostic with
      closedCall := diagnostic.closedCall.map fun closed =>
        if closed.withRow.isSome then closed else
        match declared.find? (·.name == closed.word) with
        | none => closed
        | some word =>
        match Firth.Elaborator.StackEffect.withRowText word.effect with
        | none => closed
        | some (withRow, rowName) =>
        let span := word.effect.span
        let edited := sourceBytes source 0 span.start.offset ++ withRow ++
          sourceBytes source span.stop.offset source.utf8ByteSize
        let editedWord := (Firth.Elaborator.parseEach edited).file.bind fun file =>
          (Firth.Elaborator.collectWords file.declarations).find? (fun (found : Firth.Elaborator.WordDefinition) => found.name == closed.word)
        let within (span : Firth.Elaborator.Span) (found : List Firth.Elaborator.PipelineDiagnostic) :=
          found.any fun report =>
            match (pipelineDiagnosticEnvelope context report).body with
            | .diagnostic body => positionWithin span body.location.range.start
            | _ => false
        -- This report itself does not count: the callee may be the word it
        -- is in, calling itself.
        let refusedBefore := within word.span
          (reports.filter (· != Firth.Elaborator.PipelineDiagnostic.stackEffect diagnostic))
        let rowRefusesBody := !refusedBefore &&
          match Firth.Elaborator.elaborateWith config edited, editedWord with
          | .success _, _ => false
          | .failure _, none => true
          | .failure again, some editedWord => within editedWord.span again
        { closed with withRow, rowName, rowRefusesBody } }
  | .assumes word callees edits inner =>
      .assumes word callees edits (withClosedEffect context config source declared reports inner)
  | other => other

/-- `source` with `count` more inputs, `taken1` to `takenN` of type `Int`,
declared at the bottom of `word`'s stack effect, or at the top when `atTop`,
when the effect has no row and those names are free. Only how many values
the body takes is checked with it, not their types. A `locals` block that
opens the body and names the declared inputs, and then more, reads the
inputs added at the top as the ones it names (`checkInputLocals`). -/
private def withMoreInputs (source : String) (word : Firth.Elaborator.WordDefinition)
    (count : Nat) (atTop : Bool) : Option String := do
  let effect := word.effect
  if (effect.input ++ effect.output).any (· matches .row ..) then none
  let names := (effect.input ++ effect.output).filterMap fun item => match item with
    | .value name _ _ => some name
    | .row .. => none
  let added := (List.range count).map (s!"taken{· + 1}")
  if added.any names.contains then none
  let text := String.join (added.map (s!" {·}:Int^many")) ++ " "
  let at_ ← match (if atTop then effect.input.getLast? else effect.input.head?) with
    | some (.value _ _ span) => some (if atTop then span.stop.offset else span.start.offset)
    | _ =>
        let effectText := sourceBytes source effect.span.start.offset effect.span.stop.offset
        match effectText.splitOn "--" with
        | before :: _ :: _ => some (effect.span.start.offset + before.utf8ByteSize)
        | _ => none
  some (sourceBytes source 0 at_ ++ text ++ sourceBytes source at_ source.utf8ByteSize)

/-- The erasure report of the word `name` itself, if `report` is one. -/
private def erasureReportOf (name : String) :
    Firth.Elaborator.PipelineDiagnostic → Option Firth.Elaborator.ErasureError
  | .erasure word error => if word == name then some error else none
  | .assumes _ _ _ inner => erasureReportOf name inner
  | _ => none

/-- How many more values than its stack effect declares an underflow shows
the body of a word takes, where it can only have been meant to take them from
its caller: a `locals` block with no unused local on the stack, or an
operation outside every `locals` block, or with no local in scope and no edit
that pushes its values in order where the pipeline has an account of them. -/
private def shortOfInputs : Firth.Elaborator.ErasureError → Option Nat
  | .missingStackValue _ (some short) =>
      if short.hidden == 0 && short.tracked && short.present < short.needed then
        some (short.needed - short.present) else none
  | .effectUnderflow _ _ (some account) _ =>
      if account.missing > 0 && account.locals.isEmpty && account.edit.isNone then
        some account.missing else none
  | .effectUnderflow _ _ none (some short) =>
      if short.tracked && !short.inBlock && short.present < short.needed then
        some (short.needed - short.present) else none
  | _ => none

/-- Whether `report` compares the body's result with the declared effect,
which is made at the signature but after the body is checked. -/
private def comparesDeclared : Firth.Elaborator.PipelineDiagnostic → Bool
  | .stackEffect diagnostic => diagnostic.code == "firth.type.declared-effect-mismatch"
  | .assumes _ _ _ inner => comparesDeclared inner
  | _ => false

/-- How many inputs `word`'s stack effect declares, and how many its body
takes (`DeclaredInputs`): the source is checked again with `extra` more
inputs declared, and each time the body still runs short of values from its
caller, with as many more again. None when, with them declared, the word is
refused before `reported`, the byte where the underflow was: the inputs added
broke what the body does before it, as a call to a word whose effect has no
row, which takes the whole stack, so declaring them is not the fix. -/
private def inputsTaken (config : Firth.Elaborator.PipelineConfig) (source : String)
    (word : Firth.Elaborator.WordDefinition) (reported declared extra : Nat) :
    (fuel : Nat) → Option Firth.Elaborator.DeclaredInputs
  | 0 => some { declared, takes := declared + extra, exact := false }
  | fuel + 1 =>
      let atLeast : Firth.Elaborator.DeclaredInputs := { declared, takes := declared + extra, exact := false }
      -- The reports of the source with the inputs added, at the bottom or
      -- else at the top, the first that gets the word past name resolution
      -- and `checkInputLocals` to erasure, with how far the word's body
      -- moved. Another word's reports from before erasure do not stop this one.
      let attempt (atTop : Bool) : Option (List Firth.Elaborator.PipelineDiagnostic × Nat) := do
        let edited ← withMoreInputs source word extra atTop
        let shift := edited.utf8ByteSize - source.utf8ByteSize
        match Firth.Elaborator.elaborateWith { config with checkEdits := false } edited with
        | .success _ => some ([], shift)
        | .failure reports =>
            -- The word, where it is in the edited source.
            let stop := word.span.stop.offset + shift
            let inWord := reports.any fun report => match report with
              | .parse error => word.span.start.offset ≤ error.primary.start.offset &&
                  error.primary.start.offset ≤ stop
              | _ => false
            if inWord then none else some (reports, shift)
      match (attempt false).orElse fun _ => attempt true with
      | none => some atLeast
      | some (reports, shift) =>
          let early := reports.any fun report => !comparesDeclared report && match report.span? with
            | some span => word.span.start.offset ≤ span.start.offset &&
                span.start.offset < reported + shift
            | none => false
          if early then none else
          match reports.findSome? (erasureReportOf word.name) with
          | none => some { atLeast with exact := true }
          | some error => match shortOfInputs error with
            | some more => inputsTaken config source word reported declared (extra + more) fuel
            | none => some atLeast

/-- An underflow in a word whose stack effect has no row, where the values
missing can only have been meant to come from the word's caller
(`shortOfInputs`), with how many inputs the effect declares and how many the
body takes. -/
private partial def withDeclaredInputs (config : Firth.Elaborator.PipelineConfig) (source : String)
    (declared : List Firth.Elaborator.WordDefinition) :
    Firth.Elaborator.PipelineDiagnostic → Firth.Elaborator.PipelineDiagnostic
  | .erasure name error =>
      match declared.find? (·.name == name), shortOfInputs error with
      | some word, some missing =>
          if (word.effect.input ++ word.effect.output).any (· matches .row ..) then .erasure name error else
          let count := (word.effect.input.filter (· matches .value ..)).length
          let inputs := inputsTaken config source word (Firth.Elaborator.erasureSpan error).start.offset count missing 8
          match error with
          | .missingStackValue span (some short) => .erasure name (.missingStackValue span (some { short with inputs }))
          | .effectUnderflow operation span (some account) short =>
              .erasure name (.effectUnderflow operation span (some { account with declaredInputs := inputs }) short)
          | .effectUnderflow operation span none (some short) =>
              -- Erasure has a word call's canonical name, `v.g`; the report
              -- names it as the source writes it, `g` or `alias.g`.
              let written := if ["swap", "dup", "drop", "quote", "call", "dip", "if"].contains short.operation ||
                  short.operation.startsWith "prim " then short.operation
                else sourceBytes source span.start.offset span.stop.offset
              .erasure name (.effectUnderflow operation span none (some { short with inputs, operation := written }))
          | other => .erasure name other
      | _, _ => .erasure name error
  | .assumes word callees edits inner =>
      .assumes word callees edits (withDeclaredInputs config source declared inner)
  | other => other

def elaboratePipeline (context : EmissionContext) (source : String)
    (config : Firth.Elaborator.PipelineConfig := {}) : StructuredElaborationResult :=
  let config := { config with
    requestId := context.requestId
    sourcePath := sourcePath context.source
    sameReport := fun one other =>
      renumberVariables (encode (pipelineDiagnosticEnvelope context one)) ==
        renumberVariables (encode (pipelineDiagnosticEnvelope context other)) }
  match Firth.Elaborator.elaborateWith config source with
  | .success program => .success program
  | .failure diagnostics =>
      let declared := ((Firth.Elaborator.parseEach source).file.map fun file =>
        Firth.Elaborator.collectWords file.declarations).getD []
      let words := declared.map fun word => (word.name, word.span)
      .failure (uniquePayloadIds (sortDiagnosticEnvelopes
        (diagnostics.map (withWord words ∘ pipelineDiagnosticEnvelope context ∘
          withDeclaredInputs config source declared ∘
          withClosedEffect context config source declared diagnostics))))

/-- `envelope`, about a file `here` of a program of `files`, with the private
names in it as a person reads them (`showNames`). -/
private def showPrivateNames (here : String) (files : List String) (envelope : Envelope) : Envelope :=
  let rec inJson (fuel : Nat) (json : Json) : Json := match fuel, json with
    | 0, json => json
    | _, .str text => .str (Firth.Elaborator.showNames here files text)
    | fuel + 1, .arr items => .arr (items.map (inJson fuel))
    | fuel + 1, .obj members => Json.mkObj (members.toList.map fun (key, value) => (key, inJson fuel value))
    | _, json => json
  let shown := inJson 64
  match envelope.body with
  | .diagnostic body => { envelope with body := .diagnostic { body with
      messageParams := shown body.messageParams
      cause := { body.cause with data := shown body.cause.data }
      expectedStack := body.expectedStack.map fun stack => { stack with value := shown stack.value }
      actualStack := body.actualStack.map fun stack => { stack with value := shown stack.value } } }
  | _ => envelope

/-- A program of several files (`dec.multi-file-imports`): `root` and the
files it imports, transitively, from `files`. Each file is checked by
`elaboratePipeline` against the words its direct imports export, and its
diagnostics carry its own path. On success, every file's checked words in
load order, the root last, with the instances of its generic words in their
place (`monomorphise`), and those `instances` asks for besides, whose names are
as the root writes them (`wantedInstance`). `library` is what the loader says of the standard library for the import errors. -/
def elaborateSources (context : EmissionContext) (root : Firth.Elaborator.Source)
    (files : List Firth.Elaborator.Source) (config : Firth.Elaborator.PipelineConfig := {})
    (instances : List (String × List Firth.Elaborator.StackEffect.AType × List Firth.Elaborator.StackEffect.AUsage) := [])
    (library : Firth.Elaborator.Library := {}) :
    Except (List Envelope) (List (Firth.Elaborator.Source × Firth.Elaborator.CheckedProgram)) :=
  let contextFor (source : Firth.Elaborator.Source) : EmissionContext :=
    if source.path == root.path then context else { context with source := .path source.path }
  let shown (source : Firth.Elaborator.Source) := showPrivateNames source.path (root.path :: files.map (·.path))
  let check (source : Firth.Elaborator.Source) (imported : Firth.Elaborator.ImportedNames) :
      Except (List Envelope) Firth.Elaborator.CheckedProgram :=
    match elaboratePipeline (contextFor source) source.text { config with imported } with
    | .success program => .ok program
    | .failure diagnostics =>
        -- A syntax error is about the text of the file, which has no marked
        -- names, but may look as if it had.
        .error (diagnostics.map fun envelope => match envelope.body with
          | .diagnostic body => if body.code.startsWith "firth.syntax." then envelope else shown source envelope
          | _ => envelope)
  match Firth.Elaborator.elaborateProgram check (fun source error => parserEnvelope (contextFor source) error)
      root files library with
  | .ok programs =>
      match Firth.Elaborator.monomorphise config.typingEnv programs
          (instances.filterMap fun (word, types, usages) =>
            Firth.Elaborator.wantedInstance (programs.map (·.2.names)) word types usages) with
      | .ok programs => .ok programs
      | .error reports => .error (uniquePayloadIds (sortDiagnosticEnvelopes
          (reports.map fun (source, report) => shown source (pipelineDiagnosticEnvelope (contextFor source) report))))
  | .error envelopes => .error (uniquePayloadIds (sortDiagnosticEnvelopes envelopes))

end Firth.Agent
