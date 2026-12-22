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
```

`element` is the canonical spelling of the element type, the one a primitive's
key has (`DataType.render`). The items follow that type and do not repeat it:
a number for `Int`, a boolean for `Bool`, `null` for `Unit`, the form of
`textJson` for `Text`, and an array for a sequence. So every item is of the
type the sequence says, and an empty sequence keeps its type.

A sequence of integers or booleans has only its short form: `seq` with the
element type `Int` or `Bool` is refused, so that a value has one spelling.

An integer is read whatever its size; a host that takes only 64-bit integers
checks `Literal.inRange`.
-/

namespace Firth.Agent

open Lean
open Firth.Interpreter

mutual
  /-- A data value where its type is known from the outside. -/
  def dataJson : Literal → Json
    | .int value => Json.num (JsonNumber.fromInt value)
    | .bool value => .bool value
    | .unit => .null
    | .text bytes => textJson bytes
    | .seq _ items => .arr (dataItemsJson items).toArray

  def dataItemsJson : List Literal → List Json
    | [] => []
    | item :: items => dataJson item :: dataItemsJson items
end

/-- A data value with its type. -/
def literalJson (literal : Literal) : Json :=
  let typed (type : String) (more : List (String × Json)) :=
    Json.mkObj (("type", .str type) :: more)
  let value := ("value", dataJson literal)
  match literal with
  | .int _ => typed "int" [value]
  | .bool _ => typed "bool" [value]
  | .unit => typed "unit" []
  | .text _ => typed "text" [value]
  | .seq .int _ => typed "seq-int" [value]
  | .seq .bool _ => typed "seq-bool" [value]
  | .seq element _ => typed "seq" [("element", .str element.render), value]

/-- The type with this canonical spelling. -/
def parseDataType (text : String) : Option DataType :=
  match PrimKey.parse s!"eq[{text}]" with
  | some (.eq type) => some type
  | _ => none

/-- Reads a value of `type` in the form of `dataJson`. -/
def decodeData (context : String) : DataType → Json → Except String Literal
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
        values := values.push (← decodeData s!"{context}[]" element item)
      .ok (.seq element values.toList)
  | .seq element, _ => .error s!"{context}: expected an array of {element.render}"
  | .named name, _ => .error s!"{context}: unknown type {name}"

/-- Reads a data value with its type, in the form of `literalJson`. -/
def decodeLiteral (context : String) (json : Json) : Except String Literal := do
  let .obj members := json | .error s!"{context}: expected object"
  let some type := members.get? "type" | .error s!"{context}: missing type"
  let .str type := type | .error s!"{context}.type: expected string"
  let required : List String := match type with
    | "unit" => ["type"]
    | "seq" => ["type", "element", "value"]
    | _ => ["type", "value"]
  let read (type : DataType) := do
    if members.toList.any fun (name, _) => !required.contains name then
      .error s!"{context}: unknown field"
    let some value := members.get? "value" | .error s!"{context}: missing value"
    decodeData s!"{context}.value" type value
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
      if !element.declared then .error s!"{context}.element: unknown type {element.render}"
      read (.seq element)
  | kind => .error s!"{context}: unsupported literal type {kind}"

end Firth.Agent
