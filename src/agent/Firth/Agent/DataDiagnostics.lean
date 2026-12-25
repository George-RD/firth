import elaborator.Firth.Declarations
import elaborator.Firth.Pipeline

/-!
What an author reads about `record`, `variant` and `match`
(`dec.typed-records-and-variants`): for each report, a message that says what
is wrong and a hint that says what to write instead. Several of them are for
a form another language uses, such as `match x { ... }`.
-/

namespace Firth.Agent

open Firth.Elaborator (ParseError MatchFault)
open Firth.Elaborator.StackEffect (AType AStack renderType renderTypes renderStack stackValues)

/-- Names in backticks, as a reader would list them. -/
private def names (list : List String) : String :=
  match (list.map (s!"`{·}`")).reverse with
  | [] => "nothing"
  | [one] => one
  | last :: rest => s!"{", ".intercalate rest.reverse} and {last}"

private def matchShape : String :=
  "A match is written after the value it is on: the variant's name, `match`, and an arm for each case, as in `shape Shape match { circle [ area ] empty [ 0 ] }`. Each arm is a case's name and its body in brackets, and a case's payload is on top of the stack when its body starts."

private def recordShape : String :=
  "A record is written `record Item { id:Int name:Text }`: a name that starts with a capital letter, then each field's name and type, with spaces between them."

private def variantShape : String :=
  "A variant is written `variant Shape { circle:Int empty }`: a name that starts with a capital letter, then each case, with `:` and a type after it when it holds a value, and with spaces between them."

/-- How a type's arguments are written. -/
private def typeArguments : String :=
  "A type's arguments come after its name with spaces and no brackets or commas, as in `o:Option Int` or `p:Pair Int (Seq Int)`."

private def shapeOf (keyword : String) : String :=
  if keyword == "variant" then variantShape else recordShape

/-- What a field may hold, for a type that is none. -/
private def fieldTypes : String :=
  "A field or payload is `Int`, `Bool`, `Unit`, `Text`, `Seq T`, a declared type with its arguments, as in `Option Int`, or a type parameter of the declaration."

/-- The type Firth has for one that other languages call `name`. -/
private def usualName (name : String) : Option String :=
  let lower := name.toLower
  if ["int", "integer", "i64", "i32", "u64", "u32", "usize", "nat", "long", "number"].contains lower then some "Int"
  else if ["bool", "boolean"].contains lower then some "Bool"
  else if ["unit", "void", "null", "nil"].contains lower then some "Unit"
  else if ["string", "str", "text", "char"].contains lower then some "Text"
  else if ["seq", "vec", "list", "array"].contains lower then some "Seq"
  else none

/-- Whether an arm's name is one other languages give the arm for every
other case. -/
private def catchAll (name : String) : Bool := ["else", "default", "otherwise", "other"].contains name

/-- The message and hint of a report about a declaration or a match that
parsing, name resolution or the check of declarations made. -/
def declarationExplanation (error : ParseError) : Option (String × String) :=
  let written := error.actual.getD "This"
  let actual := s!"`{written}`"
  let wanted := error.expected.getD ""
  let some_ (message hint : String) := some (message, hint)
  let oneCase := match error.onlyCase with
    | some operation => s!" To ask only whether the value is of that one case, write `{operation}` in place of the match: it takes the value and leaves a `Bool`."
    | none => ""
  let everyCase := "Every case needs an arm of its own, so that a case added later is an error at each match that does not handle it."
  match error.code with
  | "firth.syntax.definition-not-ended" =>
      let (keyword, type) := match error.listed with
        | [keyword, type] => (keyword, type)
        | _ => ("record", "")
      some_ s!"The word before `{keyword} {type}` does not end: there is no `{wanted}` after {actual}."
        s!"Write `{wanted}` after {actual}. A word's definition runs until its `;`, and a type is declared outside of words."
  | "firth.syntax.type-not-closed" =>
      some_ s!"The declaration of the {wanted} {actual} does not end: its `\{` is not closed before the next declaration."
        s!"Write `}` after its last {if wanted == "record" then "field" else "case"}. {shapeOf wanted}"
  | "firth.syntax.invalid-declaration" => error.actual.map fun written =>
      if written == ";" then
        ("A `;` cannot stand here.", "Leave it out: a `record`, a `variant` and a `vocab` end at their `}`. Only words and `use`, `import` and `export` end in `;`.")
      else if ["fn", "def", "let"].contains written then
        (s!"`{written}` does not start a declaration.",
          "A word is defined with `:`, its name, its stack effect and its body, as in `: twice (forall ρ; ρ n:Int -- ρ m:Int) 2 prim * ;`.")
      else (s!"`{written}` does not start a declaration.",
        s!"A type with fields is declared with `record`, and one with cases with `variant`. {recordShape} {variantShape}")
  | "firth.syntax.match-without-type" =>
      if let some type := error.actual then
        some_ s!"`match` is a word of its own, not an operation of `{type}`." s!"Write `{type} match \{ ... }`, with a space. {matchShape}" else
      some_ "This `match` does not say which variant it is on." s!"Write the variant's name before `match`. {matchShape}"
  | "firth.syntax.expected-name" =>
      if written == "<" then
        some_ "`<` does not start the arguments of a type here." typeArguments
      else if written == "[" && wanted == "type argument" then
        some_ "`[` does not start the arguments of a type here: brackets in a type hold a quotation's, which has a `--`." typeArguments
      else if written == "," then
        some_ "A `,` cannot stand here." s!"Leave it out: the values of a stack effect, and the arguments of a type, are separated by spaces. {typeArguments}"
      else none
  | "firth.syntax.bracketed-type" =>
      some_ s!"The type of {actual} is written in brackets."
        (s!"Write one type without them, as in `{written}:Int` or `{written}:Seq Int`. " ++ (if wanted == "variant" then
          "A case holds one value at most: for more, declare a record and make it the payload." else
          "Only a type's argument that has arguments of its own is in parentheses, as in `Option (Seq Int)`."))
  | "firth.syntax.match-before-value" =>
      some_ "`match` comes after the value here, not before it." matchShape
  | "firth.syntax.record-literal" =>
      let type := written
      some_ s!"`{type} \{ ... }` is not how a value of a type is made."
        s!"Push the fields in the order the record declares them and call `{type}.pack`, as in `1 \"nut\" {type}.pack`. To take a variant's value apart, write `{type} match \{ ... }`."
  | "firth.syntax.literal-arm" =>
      some_ s!"An arm starts with the name of a case, and {actual} is a literal."
        (if ["true", "false"].contains written then
          "A match is on a declared variant. For a `Bool`, write `condition [ when-true ] [ when-false ] if`."
        else if written == "unit" then
          "A match is on a declared variant. A `Unit` has one value, so there is nothing to choose between: `drop` it."
        else "A match is on a declared variant. For an `Int`, compare with `prim =` or `prim <` and write `condition [ then ] [ else ] if`.")
  | "firth.syntax.wildcard-arm" =>
      some_ s!"A match has no `_` arm." s!"Write an arm for each case of `{written}` that is left. {everyCase}{oneCase}"
  | "firth.syntax.arm-separator" =>
      some_ s!"{actual} is not written between the arms of a match." s!"Leave it out: each arm ends at the `]` of its body. {matchShape}"
  | "firth.syntax.qualified-case" =>
      some_ s!"An arm names its case alone, not {actual}." s!"Write `{wanted} [ ... ]`: the type is already named before `match`."
  | "firth.syntax.arm-binding" =>
      some_ s!"The arm {actual} cannot bind its payload to a name here."
        s!"Write a name for the payload in braces before the body, as in `{written} \{ {error.listed.head?.getD "x"} } [ ... ]`, or leave it out: the payload is on top of the stack when the body starts. An arm that does nothing still has a body: `{written} [ ]`."
  | "firth.syntax.empty-sequence" =>
      some_ "Nothing says what `{ }` would hold."
        "Write `prim seq.empty`, whose type comes from its use, as in `prim seq.empty 1 prim seq.push`. Inside another literal an element beside it says it, as in `{ { 1 } { } }`."
  | "firth.syntax.mixed-sequence" =>
      some_ s!"This element is of type {actual}, and the ones before it are of type `{wanted}`."
        "All elements of a sequence have one type. For values of different types, declare a record or a variant."
  | "firth.syntax.invalid-sequence-element" =>
      some_ s!"{actual} cannot be an element of a sequence literal."
        "It holds only literals: numbers, characters, `true` and `false`, `unit`, strings and sequences of them. Put any other value in with `prim seq.push`, as in `prim seq.empty x prim seq.push`."
  | "firth.syntax.sequence-nesting" =>
      some_ s!"This sequence literal nests more than {(error.actual.getD "32")} deep." "Declare a record for an inner part."
  | "firth.syntax.empty-arm-binder" =>
      some_ s!"The braces of the arm {actual} are empty."
        s!"They hold a name for the payload, as in `{written} \{ x } [ ... ]`. To give it none, leave them out. The body of an arm is in brackets: `{written} [ ... ]`."
  | "firth.syntax.arm-binder-names" =>
      if let [token] := error.listed then
        some_ s!"`{token}` in the braces of the arm {actual} is not a name for its payload."
          s!"Write any name that is no literal and no word of the language, as in `{written} \{ x } [ ... ]`: one that the body does not use is dropped at its end." else
      some_ s!"The braces of the arm {actual} hold more than one name."
        s!"A case holds one value at most, so write one name and no type, as in `{written} \{ x } [ ... ]`. For the fields of a record `R` that a case holds, unpack it in the body: `{written} [ R.unpack locals \{ a b } \{ ... } ]`."
  | "firth.type.match-no-payload" =>
      some_ s!"The case {actual} holds no value, so its arm has nothing to name."
        s!"Leave out the braces: `{written} [ ... ]`."
  | "firth.syntax.arm-body" =>
      let arm := error.listed.head?.getD "case"
      some_ s!"{actual} does not start the body of the arm `{arm}`." s!"Write the body in brackets after the case's name, as in `{arm} [ ... ]`, or `{arm} \{ x } [ ... ]` to name the payload."
  | "firth.syntax.malformed-match" =>
      some_ s!"{actual} cannot start an arm of a match." matchShape
  | "firth.syntax.invalid-type-parameter" =>
      some_ s!"{actual} cannot be a type parameter of `{wanted}`."
        s!"A type parameter is one capital letter, with digits after it if any, and comes between the type's name and its `\{`, as in `{wanted} T \{`."
  | "firth.type.duplicate-type-parameter" =>
      some_ s!"`{wanted}` has the type parameter {actual} twice." "Write each type parameter once."
  | "firth.syntax.malformed-type-declaration" =>
      if wanted == "{" then
        some_ s!"{actual} cannot come between a type's name and its `\{`."
          "Only type parameters do, written with spaces, as in `variant Pair A B { ... }`: there are no angle brackets, `=` or `:=`."
      else if written == "<" then some_ s!"{actual} does not start the arguments of a type here." typeArguments
      else some_ s!"{actual} is not {wanted}." s!"{recordShape} {variantShape}"
  | "firth.syntax.member-separator" =>
      let one := if wanted == "record" then "fields" else "cases"
      some_ s!"The {one} of a {wanted} are separated by spaces, not by {actual}." s!"Leave out each {actual}. {shapeOf wanted}"
  | "firth.syntax.field-without-type" =>
      some_ s!"The field {actual} has no type." <| if written == "unit" then
        s!"If the type was meant, write `Unit`, as in `a:Seq Unit`. No field can be called `unit`, which is a word of the language. {recordShape}"
      else s!"Write `:` and its type straight after its name, as in `{written}:Int`. {recordShape}"
  | "firth.syntax.malformed-payload" =>
      if let [case_, type] := error.listed then
        some_ s!"The case `{case_}` already holds `{type}`, and {actual} is a second value for it."
          s!"A case holds one value at most. For more, declare a record with a field for each and make it the payload, as a list does: `record Cell T \{ head:T tail:List T }` and `variant List T \{ nil cons:Cell T }`."
      else
      let shown := s!"`{error.expected.getD s!"circle:{written}"}`"
      some_ s!"{actual} here is not a case, or a case with its payload."
        s!"Write the payload's type after a `:`, as in {shown}. A case holds one value at most: for more, declare a record and make it the payload."
  | "firth.syntax.type-without-field" =>
      some_ s!"{actual} is a type, and a field starts with its name." s!"Write the name first, then `:` and the type, as in `{wanted}`. {recordShape}"
  | "firth.type.type-name-case" =>
      some_ s!"The type name {actual} does not start with a capital letter." s!"Name it `{wanted}`, here and wherever it is used."
  | "firth.type.reserved-type-name" =>
      if Firth.Elaborator.isTypeVariable written then
        some_ s!"{actual} cannot be the name of a {wanted}: one capital letter, alone or with digits after it, is a type variable."
          "Give the type a longer name."
      else some_ s!"{actual} is a type of the language, so no {wanted} can have that name." "Give the type another name."
  | "firth.type.empty-record" =>
      some_ s!"The record {actual} has no fields." s!"A record has at least one. {recordShape}"
  | "firth.type.too-few-cases" =>
      match error.expected with
      | some only =>
          some_ s!"The variant {actual} has only the case `{only}`, and a variant has at least two."
            "Add the other cases. For a value that has one form, declare a `record`."
      | none => some_ s!"The variant {actual} has no cases, and a variant has at least two." variantShape
  | "firth.type.duplicate-field" =>
      some_ s!"`{wanted}` has the field {actual} twice." "Give each field a name of its own."
  | "firth.type.duplicate-case" =>
      some_ s!"`{wanted}` has the case {actual} twice." "Give each case a name of its own."
  | "firth.type.reserved-field-name" =>
      let one := if wanted == "record" then "field" else "case"
      let why := if Firth.Elaborator.reservedWord written then "it is a word of the language"
        else if written.startsWith "set-" then s!"each field `f` already gives the type an operation `set-f`"
        else "the types' own operations use that name"
      -- A name that works: none of the words refused here ends in these.
      let name := match written with
        | "true" => "yes"
        | "false" => "no"
        | _ => s!"{if written.startsWith "set-" then (written.drop 4).toString else written}-{one}"
      let rename := if error.listed.contains name then s!"Rename the {one}." else s!"Rename the {one}, for example to `{name}`."
      some_ s!"{actual} cannot be the name of a {one}: {why}."
        (if ["true", "false"].contains written && wanted == "variant" then
          s!"{rename} A case that holds either is written with a payload, `bool:Bool`."
        else if written == "unit" then s!"{rename} If a type was meant, as in `a:Seq Unit`, write `Unit`."
        else rename)
  | "firth.type.operation-clash" =>
      let other := error.listed.head?.getD "?"
      let (one, does, makes) := if error.listed.contains "record" then ("field", if written.startsWith "update-" then "changes" else "replaces", "reads") else ("case", "asks for", "makes a value of")
      some_ s!"The {one}s `{other}` and {actual} of `{wanted}` would both give it an operation `{wanted}.{written}`: the one that {does} `{other}` and the one that {makes} {actual}."
        s!"Rename one of the two {one}s."
  | "firth.syntax.refinement-in-type" =>
      some_ s!"A refinement `\{ ... }` cannot be written on {actual} here."
        "Leave it out. The fields of a declared type and values of one have no refinements; a property can be stated and proved in Lean instead (see `src/proofs/README.md`)."
  | "firth.type.linear-field" =>
      let field := (error.listed.head?.map (s!"`{·}`")).getD "This field"
      some_ s!"{field} is declared {actual} with `^linear`, and a {wanted} holds only values that may be copied and dropped."
        "Leave out the `^linear`. A value that must be used exactly once stays on the stack beside the record or variant."
  | "firth.type.type-size" =>
      let field := (error.listed.head?.map (s!"`{·}`")).getD "This field"
      some_ s!"The type of {field} is too large: the most is {Firth.Elaborator.StackEffect.maxTypeSize} names, one of more than 60 bytes counting once for each 60, with arguments {Firth.Elaborator.StackEffect.maxTypeNesting} deep."
        "Declare a record or variant for an inner part of it, which counts as one name."
  | "firth.type.name-too-long" =>
      some_ s!"The name here is too long, in the {wanted} `{written.take 40}`: a type, field or case has a name of at most {Firth.Elaborator.StackEffect.maxMemberName} bytes." "Give it a shorter name."
  | "firth.type.recursion-limit" =>
      some_ s!"It takes too many steps to tell whether {actual} and the types declared with it have values."
        "This comes from types with many parameters that hold themselves with the parameters in another order. Give them fewer parameters."
  | "firth.type.non-data-field" =>
      some_ s!"{actual} cannot be held in a {wanted}: it is not data."
        s!"{fieldTypes} Pass the world or a quotation on the stack, beside the {wanted}."
  | "firth.type.non-data-type-argument" =>
      some_ s!"{actual} cannot be the argument of a type: it is not data." fieldTypes
  | "firth.type.unknown-type-parameter" =>
      some_ s!"{actual} is a type variable that `{wanted}` does not have as a parameter."
        (if error.listed.isEmpty then s!"Write it after the type's name, as in `{wanted} {written} \{ ... }`, or write the type itself."
          else s!"The parameters of `{wanted}` are {names error.listed}. Use one of them, or add {actual} after the type's name.")
  | "firth.type.wrong-type-arity" =>
      let head := (written.splitOn " ").headD written
      let count := match error.expected with
        | some "0" => "takes no arguments"
        | some "1" => "takes 1 argument"
        | some count => s!"takes {count} arguments"
        | none => "takes another number of arguments"
      let shown := match error.expected with
        | some "0" => s!"Write `{head}` alone."
        | some "1" => s!"Write one, as in `{head} Int`."
        | _ => s!"Write one for each, as in `{head} {" ".intercalate (List.replicate ((error.expected.bind (·.toNat?)).getD 1) "Int")}`."
      -- `{ some:Tree None }`: a capitalised name after a type is its argument.
      let trap := if written == head then "" else
        " A name that starts with a capital letter straight after a type is read as its argument, so begin the name of a field or case with a small one. An argument that has arguments goes in parentheses, as in `Option (Seq Int)`."
      some_ s!"{actual} is not a type: `{head}` {count}." (shown ++ trap)
  | "firth.type.unknown-type" =>
      let head := (written.splitOn " ").headD written
      match usualName head with
      | some usual =>
          if usual == head then some_ s!"{actual} is not a type." s!"A `{head}` does not take that argument. {fieldTypes}"
          else some_ s!"{actual} is not a type." s!"Its name here is `{usual}`. {fieldTypes}"
      | none =>
          some_ s!"{actual} is not a type." s!"Declare it with `record` or `variant` in this file, or import a file that exports it. {fieldTypes}"
  | "firth.type.non-regular-recursive-type" =>
      some_ s!"`{wanted}` holds itself at {actual}, a type larger than its own, which would hold a larger one again, without end."
        s!"Inside its own declaration, directly or through other types, give `{wanted}` arguments that are each a type parameter alone or a type without one."
  | "firth.type.uninhabited-type" =>
      if wanted == "record" then
        some_ s!"No value of {actual} can be made: each would have to hold another one first."
          "Hold the inner one in a `Seq`, which may be empty, or make the type a variant with a case that holds none."
      else
        some_ s!"No value of {actual} can be made: each of its cases ({names error.listed}) would have to hold another one first."
          "Add a case that holds none, or hold the inner one in a `Seq`, which may be empty."
  | "firth.type.composite-usage" =>
      if let [field] := error.listed then
        some_ s!"The type of `{field}`, {actual}, is written with a usage." s!"Leave it out: what a {wanted} holds may always be copied and dropped." else
      some_ s!"A usage cannot be written on {actual}." "Leave it out: records, variants and sequences of them may always be copied and dropped."
  | "firth.name.unknown-field" =>
      some_ s!"The record `{wanted}` has no field {actual}."
        s!"Its fields are {names error.listed}. `{wanted}.f` reads the field `f`, `{wanted}.set-f` replaces it, `{wanted}.update-f` changes it with a quotation, `{wanted}.pack` makes a record and `{wanted}.unpack` leaves every field on the stack."
  | "firth.name.unknown-case" =>
      some_ s!"The variant `{wanted}` has no case {actual}."
        s!"Its cases are {names error.listed}. `{wanted}.c` makes a value of the case `c`, `{wanted}.is-c` takes a value and tells whether it is of that case, and `{wanted} match \{ ... }` takes one apart."
  | "firth.name.field-of-local" =>
      let local_ := (written.splitOn ".").headD written
      let shown := match error.listed with
        | [] => s!"`{local_} Item.{wanted}` for a record `Item`"
        | types => " or ".intercalate (types.map fun type => s!"`{local_} {type}.{wanted}`")
      some_ s!"{actual} is not how a field is read." s!"Push the record and call the field's operation, which is named by the type: {shown}."
  | "firth.name.ambiguous-use" =>
      let others := error.listed.filter (· != written)
      let short := if error.listed.contains written then
          s!" The other one, {actual}, has no longer name: to use it here, rename one of them." else ""
      some_ s!"{actual} can mean {names error.listed} here." s!"Write the full name of the one you mean: {" or ".intercalate (others.map (s!"`{·}`"))}.{short}"
  | "firth.name.type-as-word" =>
      if wanted == "use" then
        some_ s!"{actual} is a type, and `use` takes a vocabulary."
          s!"Leave the `use` out: the type and its operations have their names already. They are {names error.listed}." else
      if wanted == "match" then
        some_ s!"This is not how a match on {actual} is written." s!"Write the variant's name alone, without its arguments, then `match` and the arms in braces: `{written} match \{ ... }`. {matchShape}" else
      some_ s!"{actual} is a type, not a word." s!"Its operations are {names error.listed}."
  | "firth.name.duplicate-alias" =>
      some_ s!"{actual} cannot be the alias of a vocabulary here: another alias, a vocabulary, a word or a type already has that name."
        "Write another name after `as`. The start of a name such as `a.b` is looked up as an alias first, so it must have one meaning."
  | "firth.name.export-operation" =>
      some_ s!"{actual} is an operation of the type `{wanted}`, and is exported with it." s!"Write `export {wanted};`."
  | "firth.type.match-not-type" =>
      if error.expected == some "record" then
        some_ s!"{actual} is a record, and a match is on a variant."
          s!"A record has one form, so there is nothing to choose: `{written}.unpack` leaves its fields on the stack, and `{written}.f` reads one. Its operations are {names error.listed}."
      else
        let which := match error.listed with
          | [] => "Declare the variant, or import a file that exports it."
          | [one] => s!"A variant with these cases is `{one}`."
          | several => s!"The variants with these cases are {names several}."
        if error.expected == some "value" then
          some_ s!"{actual} before `match` is a value, not the name of a variant." s!"Write the variant's name between them, as in `{written} Shape match \{ ... }`. {which}"
        else some_ s!"{actual} before `match` is not the name of a variant." s!"{which} {matchShape}"
  | "firth.type.match-unknown-case" =>
      if catchAll written then
        some_ s!"A match has no arm for every other case, and {actual} is not a case." s!"Write an arm for each. The cases are {names error.listed}. {everyCase}{oneCase}"
      else
        let meant := match error.expected with
          | some only => s!" The one with no arm here is `{only}`."
          | none => ""
        some_ s!"The variant has no case {actual}." s!"Its cases are {names error.listed}.{meant}"
  | "firth.type.match-duplicate-case" =>
      some_ s!"The match has a second arm for {actual}." "Keep one arm for each case."
  | "firth.type.match-non-exhaustive" =>
      let one := error.listed.length == 1
      some_ s!"This match on {actual} has no arm for {names error.listed}."
        s!"Add {if one then "one" else "an arm for each"}: {" ".intercalate (error.listed.map (s!"`{·} [ ... ]`"))}. {everyCase}{oneCase}"
  | _ => none

/-- `arms`, as what the sentence is about, with whether they are several. -/
private def armList (arms : List String) : String :=
  (if arms.length == 1 then "the arm " else "the arms ") ++ names arms

/-- What `_` means in a stack that `text` shows, if it shows one there. -/
def undecidedNote (text : String) : String :=
  let shown := (text.splitOn " _").drop 1 ++ (text.splitOn "(_").drop 1
  if shown.any fun rest => rest.isEmpty || " .,)`^;:".contains rest.front then
    " A `_` is a type that nothing in the program decides." else ""

private def stackText (stack : AStack) : String := s!"`{renderStack stack}`"

/-- What to do about a word whose search stopped, and what that means. -/
def searchStoppedHint : String :=
  "This word may be right all the same, or have another fault: the search for how to run each quotation in a local, or for the two uses that are at odds, stopped at its limit. Split the word into shorter words, with fewer quotations or fewer values on the stack in each."

/-- The message and hint of a match the type checker refused. -/
def matchExplanation (word : String) (fault : MatchFault) : String × String :=
  let inWord := if word.isEmpty then "" else s!" in `{word}`"
  let type := fault.type
  let arm := fault.arm.getD "?"
  let same := "Every arm must leave the same number of values, of the same types, whatever the case."
  let leaves (arms : List String) : String := if arms.length == 1 then "leaves" else "leave"
  match fault.reason with
  | .notVariant actual =>
      let hint := s!"`{type} match` takes a value of the variant `{type}` from the top of the stack. Push the value just before it."
      match actual with
      | none => (s!"There is no value for `{type} match`{inWord}: the stack is empty here.", hint)
      | some actual =>
          if actual.isKnown then
            (s!"`{type} match`{inWord} is on a value of type `{renderType actual}`, not `{type}`.",
              s!"{hint} If the value is of another variant, name that one.")
          else (s!"`{type} match`{inWord} is not on a value of `{type}`.", hint)
  | .leaves others this that =>
      (s!"The arms of `{type} match`{inWord} leave different stacks: {armList [arm]} leaves {stackText this}, and {armList others} {leaves others} {stackText that}.", same ++ undecidedNote (stackText this ++ stackText that))
  | .depth others this that =>
      let change (count : Int) : String :=
        let values (count : Nat) := if count == 1 then "1 value" else s!"{count} values"
        if count == 0 then "as many values as it started with"
        else if count > 0 then s!"{values count.toNat} more than it started with"
        else s!"{values (-count).toNat} fewer than it started with"
      (s!"The arms of `{type} match`{inWord} leave different numbers of values: {armList [arm]} ends with {change this}, and {armList others} with {change that}.",
        s!"{same} The count starts when the matched value has been taken off the stack, before the payload is put on it, so an arm that does not use its payload must `drop` it, unless it names it in braces: an unused name is dropped at the end of the body.")
  | .takes others this that =>
      let top (stack : AStack) : Option AType := (stackValues stack).1.getLast?
      let below (stack : AStack) : List AType := (stackValues stack).1.dropLast
      let text (values : List AType) := if values.isEmpty then "nothing" else s!"`{renderTypes values}`"
      let verb (one several : String) := if others.length == 1 then one else several
      match top this, top that with
      | some (.con one takes _), some (.con other has _) =>
          if one == other && takes != has && takes.length == has.length then
            (s!"The arms of `{type} match`{inWord} take different payloads: {armList [arm]} uses the value as `{renderType (.con one takes .many)}`, and {armList others} {verb "uses" "use"} it as `{renderType (.con other has .many)}`.",
              "The payload is on top of the stack when a body starts. Every arm has to use the value at one type.")
          else beneath others (text (below this)) (text (below that)) (verb "takes" "take")
      | _, _ => beneath others (text (below this)) (text (below that)) (verb "takes" "take")
  | .short operation =>
      (s!"`{operation}` in {armList [arm]} of `{type} match`{inWord} has no value to take: the stack is empty there.",
        s!"The match has already taken its value off the stack, so an arm does not `drop` it. An arm starts with the stack that was below the value, and with the payload on top when its case holds one.")
  | .unlike =>
      (s!"The arms of `{type} match`{inWord} do not all take the same values from the stack and leave the same ones.", same)
  | .searchStopped =>
      (s!"It is not known whether the arms of `{type} match`{inWord} are right and fit each other.", searchStoppedHint)
  | .notCompared =>
      (s!"The arms of `{type} match`{inWord} do not agree, or one of them is wrong. Comparing them one by one takes too much work in a word of this size, so this does not say which.",
        s!"{same} Move the bodies of the arms, or the code around the match, to words of their own: each is then checked by itself.")
  | .onLinear =>
      (s!"`{type} match`{inWord} is not on a value of `{type}`: the value on top of the stack is one that must be used exactly once, such as the world.",
        s!"`{type} match` takes a value of the variant `{type}` from the top of the stack. Put that value above the other one, for example with `swap`. Every arm then starts with the other one on the stack.")
  | .nesting =>
      (s!"`{type} match`{inWord} has quotations nested more than {Firth.Elaborator.maxQuotationNesting} deep around or inside it, which is the most a compiled word can have.",
        "Each `[ ... ]` is one level, `locals` and a match add some, and an arm that itself matches adds its own. Move the body of an arm, or the code around the match, to a word of its own.")
  | .spends others (some (name, here)) =>
      let (using_, without) := if here then (armList others, armList [arm]) else (armList [arm], armList others)
      (s!"The arms of `{type} match`{inWord} do not all use the linear local `{name}`: {using_} uses it, and {without} does not.",
        s!"It must be used exactly once whatever the case. Use `{name}` once in every arm, or after the match and in none.")
  | .leavesLinear others .others =>
      (s!"The arms of `{type} match`{inWord} do not leave the same `^linear` quotation: {armList [arm]} on one side, and {armList others} on the other, leave different ones in the same place.",
        "Leave the same ones after every arm, and call the others inside the arms. Two `^linear` quotation parameters never have the same type, even when they are written alike: each call chooses a usage for each of them.")
  | .leavesLinear others .orders =>
      (s!"The arms of `{type} match`{inWord} leave two `^linear` quotations in different orders: {armList [arm]} in one, and {armList others} in the other.",
        "Leave them in the same order in every arm. Two `^linear` quotation parameters never have the same type, even when they are written alike: each call chooses a usage for each of them.")
  | .spends others none =>
      (s!"The arms of `{type} match`{inWord} do not all use a value on the stack alike: between {armList [arm]} and {armList others}, one side uses it exactly once, as it must be, and the other copies or drops it.",
        "Pass the value on, or to a word that takes it, exactly once in every arm.")
where
  beneath (others : List String) (this that verb : String) : String × String :=
    let inWord := if word.isEmpty then "" else s!" in `{word}`"
    (s!"The arms of `{fault.type} match`{inWord} take different values from below the matched value: {armList [fault.arm.getD "?"]} takes {this}, and {armList others} {verb} {that}.",
      "Every arm starts with the stack that was below the matched value, with the case's payload on top. Check what each body takes against that, and its order.")

end Firth.Agent
