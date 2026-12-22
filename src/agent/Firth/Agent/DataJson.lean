import Firth.Data
import agent.Firth.Agent.JsonMembers

/-!
The JSON form of a data value, which every host shares:

```json
{"type": "int", "value": 7}
{"type": "bool", "value": true}
{"type": "unit"}
{"type": "text", "value": "héllo"}
{"type": "seq-int", "value": [1, 2]}
{"type": "seq-bool", "value": [true, false]}
{"type": "seq", "element": "Text", "value": ["a", "b"]}
{"type": "seq", "element": "Seq(Int)", "value": [[1], []]}
{"type": "node", "name": "Pair(Int,Text)", "value": {"first": 1, "second": "a"}}
{"type": "node", "name": "Option(Int)", "value": {"some": {"value": 7}}}
```

`element` is the canonical spelling of the element type, the one a primitive's
key has (`DataType.render`). The items follow that type and do not repeat it:
a number for `Int`, a boolean for `Bool`, `null` for `Unit`, the form of
`textJson` for `Text`, and an array for a sequence. So every item is of the
type the sequence says, and an empty sequence keeps its type.

A value of a declared type is an object. If the type has one case it has a
member for each field, by the field's name. If it has more it has one member,
by the name of the case, which is the object of the case's fields: `{"none":
{}}` for a case without any. The names are those the program's declarations
give, so every function here takes the declarations.

A sequence of integers or booleans has only its short form: `seq` with the
element type `Int` or `Bool` is refused, so that a value has one spelling.

An integer is read whatever its size; a host that takes only 64-bit integers
checks `Literal.inRange`.
-/

namespace Firth.Agent

open Lean
open Firth.Interpreter

mutual
  /-- A data value where its type is known from the outside. It is well typed
  under `decls`: a node no declaration covers has no names, and gives `null`. -/
  def dataJson (decls : Decls) : Literal → Json
    | .int value => Json.num (JsonNumber.fromInt value)
    | .bool value => .bool value
    | .unit => .null
    | .text bytes => textJson bytes
    | .seq _ items => .arr (dataItemsJson decls items).toArray
    | .node type case fields =>
        match decls.find type with
        | none => .null
        | some decl =>
            match decl.cases[case]? with
            | none => .null
            | some declared =>
                let object := Json.mkObj
                  ((declared.fields.map (·.1)).zip (dataItemsJson decls fields))
                if decl.cases.length == 1 then object else Json.mkObj [(declared.name, object)]

  def dataItemsJson (decls : Decls) : List Literal → List Json
    | [] => []
    | item :: items => dataJson decls item :: dataItemsJson decls items
end

/-- A data value with its type. -/
def literalJson (decls : Decls) (literal : Literal) : Json :=
  let typed (type : String) (more : List (String × Json)) :=
    Json.mkObj (("type", .str type) :: more)
  let value := ("value", dataJson decls literal)
  match literal with
  | .int _ => typed "int" [value]
  | .bool _ => typed "bool" [value]
  | .unit => typed "unit" []
  | .text _ => typed "text" [value]
  | .seq .int _ => typed "seq-int" [value]
  | .seq .bool _ => typed "seq-bool" [value]
  | .seq element _ => typed "seq" [("element", .str element.render), value]
  | .node type _ _ => typed "node" [("name", .str type), value]

/-- The type with this canonical spelling. -/
def parseDataType (text : String) : Option DataType :=
  match PrimKey.parse s!"eq[{text}]" with
  | some (.eq type) => some type
  | _ => none

/-- Reads a value of `type` in the form of `dataJson`. -/
partial def decodeData (decls : Decls) (context : String) :
    DataType → Json → Except String Literal
  | .int, json => match json.getInt? with
      | .ok value => .ok (.int value)
      | .error _ => .error s!"{context}: expected an integer"
  | .bool, .bool value => .ok (.bool value)
  | .bool, _ => .error s!"{context}: expected a boolean"
  | .unit, .null => .ok .unit
  | .unit, _ => .error s!"{context}: expected null, the one value of Unit"
  | .text, json => .text <$> decodeTextJson context json
  | .seq element, .arr items => do
      -- One item at a time into an array, so a long sequence takes no stack.
      let mut values : Array Literal := #[]
      for item in items do
        values := values.push (← decodeData decls s!"{context}[]" element item)
      .ok (.seq element values.toList)
  | .seq element, _ => .error s!"{context}: expected an array of {element.render}"
  | .named name, json => do
      let some decl := decls.find name | .error s!"{context}: unknown type {name}"
      match decl.cases with
      | [case] => fields name 0 case context json
      | cases =>
          let names := ", ".intercalate (cases.map (·.name))
          let .obj members := json
            | .error s!"{context}: expected an object with one case of {name}: {names}"
          let [(given, value)] := members.toList
            | .error s!"{context}: expected an object with one case of {name}: {names}"
          let some index := cases.findIdx? (·.name == given)
            | .error s!"{context}: {name} has no case {given}; its cases are {names}"
          let some case := cases[index]? | .error s!"{context}: {name} has no case {given}"
          fields name index case s!"{context}.{given}" value
where
  /-- The fields of a case from an object with exactly those members. -/
  fields (type : String) (index : Nat) (case : CaseDecl) (context : String) (json : Json) :
      Except String Literal := do
    let .obj members := json | .error s!"{context}: expected an object of the fields of {type}"
    for (given, _) in members.toList do
      unless case.fields.any (·.1 == given) do
        .error s!"{context}: {type} has no field {given} here"
    let values ← case.fields.mapM fun (name, type) => do
      let some value := members.get? name | .error s!"{context}: missing field {name}"
      decodeData decls s!"{context}.{name}" type value
    .ok (.node type index values)

/-- Reads a data value with its type, in the form of `literalJson`. -/
def decodeLiteral (decls : Decls) (context : String) (json : Json) : Except String Literal := do
  let .obj members := json | .error s!"{context}: expected object"
  let some type := members.get? "type" | .error s!"{context}: missing type"
  let .str type := type | .error s!"{context}.type: expected string"
  let required : List String := match type with
    | "unit" => ["type"]
    | "seq" => ["type", "element", "value"]
    | "node" => ["type", "name", "value"]
    | _ => ["type", "value"]
  let read (type : DataType) := do
    if members.toList.any fun (name, _) => !required.contains name then
      .error s!"{context}: unknown field"
    let some value := members.get? "value" | .error s!"{context}: missing value"
    decodeData decls s!"{context}.value" type value
  match type with
  | "int" => read .int
  | "bool" => read .bool
  | "text" => read .text
  | "seq-int" => read (.seq .int)
  | "seq-bool" => read (.seq .bool)
  | "unit" =>
      if members.toList.length == 1 then .ok .unit else .error s!"{context}: unit has value"
  | "seq" =>
      let some element := members.get? "element" | .error s!"{context}: missing element"
      let .str element := element | .error s!"{context}.element: expected string"
      let some element := parseDataType element
        | .error s!"{context}.element: not the spelling of a type"
      if element == .int || element == .bool then
        .error s!"{context}: a sequence of {element.render} is written seq-{element.render.toLower}"
      read (.seq element)
  | "node" =>
      let some name := members.get? "name" | .error s!"{context}: missing name"
      let .str name := name | .error s!"{context}.name: expected string"
      read (.named name)
  | kind => .error s!"{context}: unsupported literal type {kind}"

/-! ## Values a person writes

A case file and `--stack` give plain JSON with no type beside it. A value has
the type its position declares; where nothing does, the type is read off the
value itself. -/

/-- A type as a stack effect writes it: `Seq Int`, `Seq (Seq Text)`. -/
def sourceDataName : DataType → String
  | .int => "Int"
  | .bool => "Bool"
  | .unit => "Unit"
  | .text => "Text"
  | .seq (.seq element) => "Seq (" ++ sourceDataName (.seq element) ++ ")"
  | .seq element => "Seq " ++ sourceDataName element
  | .named name => name

/-- The data type a stack effect writes so, or nothing for any other text. -/
def parseSourceDataName (text : String) : Option DataType :=
  (go text.length text).filter (sourceDataName · == text)
where
  go : Nat → String → Option DataType
    | _, "Int" => some .int
    | _, "Bool" => some .bool
    | _, "Unit" => some .unit
    | _, "Text" => some .text
    | fuel + 1, text => do
        let element := (← text.dropPrefix? "Seq ").toString
        let inner := match element.dropPrefix? "(" with
          | some rest => (rest.dropEnd 1).toString
          | none => element
        .seq <$> go fuel inner
    | 0, _ => none

/-- The element type of an empty array, which is still to be found. -/
private def openType : DataType := .named ""

/-- The type both are, with an open part of one taken from the other. -/
private def joinTypes : DataType → DataType → Option DataType
  | .named "", other | other, .named "" => some other
  | .seq left, .seq right => .seq <$> joinTypes left right
  | left, right => if left == right then some left else none

/-- An open part becomes `Int`. -/
private def closeType : DataType → DataType
  | .named "" => .int
  | .seq element => .seq (closeType element)
  | type => type

private partial def openTypeOf (json : Json) : Option DataType :=
  match json with
  | .num _ => some .int
  | .bool _ => some .bool
  | .str _ | .obj _ => some .text
  | .arr items => .seq <$> items.foldlM (init := openType) fun type item => do
      joinTypes type (← openTypeOf item)
  | .null => some .unit

/-- Reads a value a person wrote. It is of type `declared` when that is given
and the value has the form of one; otherwise its own form says the type, and an
array with no item to say it holds integers. An array of values of two types,
a number that is no 64-bit integer and a type nested too deep for a program to
hold are refused. -/
def readPlainData (decls : Decls) (context : String) (json : Json) (declared : Option DataType := none) :
    Except String Literal := do
  let accept (type : DataType) : Except String Literal := do
    if maxTypeNesting + 1 < type.nesting then
      .error s!"{context}: arrays nest deeper than {maxTypeNesting + 1}"
    let value ← decodeData decls context type json
    if value.inRange then pure value
    else .error s!"{context}: an integer is outside the signed 64-bit range"
  match declared.map accept with
  | some (.ok value) => pure value
  | _ =>
      let some type := openTypeOf json | .error s!"{context}: no value has this form"
      accept (closeType type)

end Firth.Agent
