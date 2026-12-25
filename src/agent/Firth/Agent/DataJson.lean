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

/-- Reads a value of `type` in the form of `dataJson`. An error is given as the
parts of the path to it and what is wrong there, to be joined once: a value can
nest to any depth, and the path at each level would take memory quadratic in
it. -/
private partial def decodeDataAt (decls : Decls) : DataType → Json → Except (List String) Literal
  | .int, json => match json.getInt? with
      | .ok value => .ok (.int value)
      | .error _ => .error [": expected an integer"]
  | .bool, .bool value => .ok (.bool value)
  | .bool, _ => .error [": expected a boolean"]
  | .unit, .null => .ok .unit
  | .unit, _ => .error [": expected null, the one value of Unit"]
  | .text, json => .text <$> (decodeTextJson "" json).mapError ([·])
  | .seq element, .arr items => do
      -- One item at a time into an array, so a long sequence takes no stack.
      let mut values : Array Literal := #[]
      for item in items do
        values := values.push (← under ["[]"] (decodeDataAt decls element item))
      .ok (.seq element values.toList)
  | .seq element, _ => .error [": expected an array of ", element.render]
  | .named name, json => do
      let some decl := decls.find name | .error [": unknown type ", name]
      match decl.cases with
      | [case] => fields name 0 case json
      | cases =>
          let names := ", ".intercalate (cases.map (·.name))
          let .obj members := json
            | .error [s!": expected an object with one case of {name}: {names}"]
          let [(given, value)] := members.toList
            | .error [s!": expected an object with one case of {name}: {names}"]
          let some index := cases.findIdx? (·.name == given)
            | .error [s!": {name} has no case {given}; its cases are {names}"]
          let some case := cases[index]? | .error [s!": {name} has no case {given}"]
          under [".", given] (fields name index case value)
where
  /-- Puts parts of a path before that of an error. -/
  under (parts : List String) (read : Except (List String) Literal) : Except (List String) Literal :=
    match read with
    | .ok value => .ok value
    | .error path => .error (parts ++ path)
  /-- The fields of a case from an object with exactly those members. -/
  fields (type : String) (index : Nat) (case : CaseDecl) (json : Json) :
      Except (List String) Literal := do
    let .obj members := json | .error [s!": expected an object of the fields of {type}"]
    for (given, _) in members.toList do
      unless case.fields.any (·.1 == given) do
        .error [s!": {type} has no field {given} here"]
    let values ← case.fields.mapM fun (name, type) => do
      let some value := members.get? name | .error [s!": missing field {name}"]
      under [".", name] (decodeDataAt decls type value)
    .ok (.node type index values)

/-- Reads a value of `type` in the form of `dataJson`. -/
def decodeData (decls : Decls) (context : String) (type : DataType) (json : Json) :
    Except String Literal :=
  (decodeDataAt decls type json).mapError fun path => String.join (context :: path)

/-- Why a host refuses a value from outside, if it nests too deep. Every host
gives this message. A value that a run made is read back at any depth. -/
def tooDeep? (context : String) (literal : Literal) : Option String :=
  if maxValueNesting < literal.nesting then
    some s!"{context}: a value nests deeper than {maxValueNesting} levels"
  else none

/-! ## The size of an answer

A value a program made can hold one part so many times that writing it out would
take more than any memory, and a trace has the stack of every step. So a runner
counts what it is about to write before it builds any of it. -/

/-- The most bytes an answer of a runner has, the VM's `MAX_RESPONSE_BYTES`,
unless its caller gives another limit. -/
def maxResponseBytes : Nat := 64 * 1024 * 1024

private def outputTooLargePrefix : String := "the response is larger than "

/-- Why a runner does not answer. Its error has the code `output-too-large`. -/
def outputTooLarge (limit : Nat) : String := s!"{outputTooLargePrefix}{limit} bytes"

/-- `left` less `bytes`, if there are as many. -/
def takeBytes (bytes left : Nat) : Option Nat :=
  if bytes ≤ left then some (left - bytes) else none

/-- The bytes of a JSON string that `Json.compress` writes, with its quotes and
escapes. -/
def stringBytes (text : String) : Nat :=
  text.foldl (init := 2) fun bytes c => bytes +
    if c == '"' || c == '\\' || c == '\n' || c == '\r' then 2
    else if c.val < 0x20 then 6
    else c.utf8Size

/-- The bytes of `textJson`: those of a string, or `{"bytes":[1,2]}`. -/
def textBytes (bytes : List UInt8) : Nat :=
  match String.fromUTF8? ⟨bytes.toArray⟩ with
  | some text => stringBytes text
  | none => bytes.foldl (init := 11) fun total byte =>
      total + if byte < 10 then 2 else if byte < 100 then 3 else 4

mutual
  /-- What is left of `left` bytes after a value in the form of `dataJson`, or
  `none` if it takes more. It counts every byte that is written
  (`FirthCliTest`), so what fits is known before any of it is built. -/
  def takeData (decls : Decls) (left : Nat) : Literal → Option Nat
    | .int value => takeBytes (toString value).length left
    | .bool value => takeBytes (if value then 4 else 5) left
    | .unit => takeBytes 4 left
    | .text bytes => if left < bytes.length then none else takeBytes (textBytes bytes) left
    | .seq _ items =>
        match takeBytes (if items.isEmpty then 2 else 1) left with
        | none => none
        | some left => takeItems decls left items
    | .node type case fields =>
        match decls.find type with
        | none => takeBytes 4 left
        | some decl =>
            match decl.cases[case]? with
            | none => takeBytes 4 left
            | some declared =>
                -- `{"case":` and `}`, then `{`, and each field's name and colon.
                let own := if decl.cases.length == 1 then 0 else stringBytes declared.name + 3
                let names := declared.fields.foldl (init := 0) fun total field => total + stringBytes field.1 + 1
                match takeBytes (own + names + if fields.isEmpty then 2 else 1) left with
                | none => none
                | some left => takeItems decls left fields

  /-- The same for the values inside one, with a comma or a bracket after each. -/
  def takeItems (decls : Decls) (left : Nat) : List Literal → Option Nat
    | [] => some left
    | item :: items =>
        match takeData decls left item with
        | none => none
        | some left =>
            match takeBytes 1 left with
            | none => none
            | some left => takeItems decls left items
end

/-- The same for the form of `literalJson`, again to the byte. -/
def takeLiteral (decls : Decls) (literal : Literal) (left : Nat) : Option Nat :=
  -- `{"type":"int","value":` and `}`; `,"element":` and `,"name":` with a name.
  let around := match literal with
    | .int _ => 23
    | .bool _ | .text _ => 24
    | .unit => 15
    | .seq .int _ => 27
    | .seq .bool _ => 28
    | .seq element _ => 34 + stringBytes element.render
    | .node name _ _ => 32 + stringBytes name
  match literal with
  | .unit => takeBytes around left
  | _ => (takeBytes around left).bind (takeData decls · literal)

/-- The same for a value of a stack, `{"kind":"literal","literal":...}`. -/
def takeStackLiteral (decls : Decls) (literal : Literal) (left : Nat) : Option Nat :=
  (takeBytes 29 left).bind (takeLiteral decls literal)

/-- The answer `text` gives, unless it has more than `limit` bytes. `size` counts what the
values in it take, at most what they are written with. -/
def boundedResponse (limit : Nat) (size : Nat → Option Nat) (text : Unit → String) :
    Except String String :=
  if (size limit).isNone then .error (outputTooLarge limit)
  else
    let text := text ()
    if limit < text.utf8ByteSize then .error (outputTooLarge limit) else .ok text

/-- The members of a runner's error. -/
def errorMembers (message : String) : List (String × Json) :=
  [("status", Json.str "error"), ("error", Json.str message)] ++
    if message.startsWith outputTooLargePrefix then [("code", Json.str "output-too-large")] else []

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
      let some element := DataType.parse element
        | .error s!"{context}.element: not the spelling of a type"
      -- An item would show that the type is unknown; an empty sequence has none.
      unless element.declared decls do
        .error s!"{context}.element: {element.render} has a type that is not declared"
      if element == .int || element == .bool then
        .error s!"{context}: a sequence of {element.render} is written seq-{element.render.toLower}"
      read (.seq element)
  | "node" =>
      let some name := members.get? "name" | .error s!"{context}: missing name"
      let .str name := name | .error s!"{context}.name: expected string"
      read (.named name)
  | kind => .error s!"{context}: unsupported literal type {kind}"

/-! ## The form of an answer

A value that a program made can nest to any depth. So the check of its form goes over
the JSON with a list of what is still to be looked at, and takes no native stack for
the depth and makes no second copy of the value. -/

/-- The way to a part of a value, for a message. Sequences directly inside each other
are counted, since a value nested deep may have some millions of them. -/
private inductive Path where
  | value
  | item (count : Nat) (up : Path)
  /-- A field, or the one member of a value whose type has several cases. -/
  | field (name : String) (up : Path)

private def Path.inside : Path → Path
  | .item count up => .item (count + 1) up
  | path => .item 1 path

/-- The parts of a path as text, the outermost first, before `rest`. -/
private def Path.parts : Path → List String → List String
  | .value, rest => rest
  | .item count up, rest => up.parts (List.replicate count "[]" ++ rest)
  | .field name up, rest => up.parts (("." ++ name) :: rest)

/-- The path without its `count` innermost parts. -/
private def Path.up : Path → Nat → Path
  | path, 0 => path
  | .value, _ => .value
  | .item own path, count => if count < own then .item (own - count) path else path.up (count - own)
  | .field _ path, count + 1 => path.up count

/-- The `count` innermost parts of a path. -/
private def Path.last : Path → Nat → Path
  | _, 0 => .value
  | .value, _ => .value
  | .item own path, count => if count ≤ own then .item count .value else .item own (path.last (count - own))
  | .field name path, count + 1 => .field name (path.last count)

private def Path.length (path : Path) : Nat := go path 0
where
  go : Path → Nat → Nat
    | .value, sum => sum
    | .item count path, sum => go path (sum + count)
    | .field _ path, sum => go path (sum + 1)

/-- The parts of a path and then `rest`, as a message has them: of more than 40, the first
and the last 20, since a value can have some millions of levels. -/
private def Path.shown (path : Path) (rest : List String) : List String :=
  let count := path.length + rest.length
  if count ≤ 40 then path.parts rest
  else (path.up (path.length - 20)).parts (" ... " :: (path.last (20 - rest.length)).parts rest)

/-- The part of a value that is still to be checked, innermost first, with the path to it. -/
private inductive Rest where
  /-- The items of a sequence from the index `next`. -/
  | items (type : DataType) (all : Array Json) (next : Nat) (path : Path)
  /-- The fields of a case that are left. -/
  | fields (left : List (String × DataType)) (members : Std.TreeMap.Raw String Json) (path : Path)

/-- What a value of the right form can still be. -/
private structure Found where
  /-- A text of valid UTF-8 is given as its bytes, so equal values can differ. -/
  otherForm := false
  /-- An integer is outside the signed 64-bit range. -/
  outOfRange := false

/-- Looks at one value, without what is inside it, which is given back as a `Rest`. The
errors are those of `decodeDataAt`. -/
private def lookAt (decls : Decls) (type : DataType) (json : Json) (path : Path) (found : Found) :
    Except (List String) (Found × Option Rest) :=
  let wrong (parts : List String) : Except (List String) (Found × Option Rest) := .error (path.shown parts)
  match type, json with
  | .int, .num { mantissa, exponent := 0 } =>
      .ok (if InInt64 mantissa then found else { found with outOfRange := true }, none)
  | .int, _ => wrong [": expected an integer"]
  | .bool, .bool _ => .ok (found, none)
  | .bool, _ => wrong [": expected a boolean"]
  | .unit, .null => .ok (found, none)
  | .unit, _ => wrong [": expected null, the one value of Unit"]
  | .text, json => match checkTextJson "" json with
      | .error error => wrong [error]
      | .ok ownForm => .ok (if ownForm then found else { found with otherForm := true }, none)
  | .seq element, .arr items => .ok (found, some (.items element items 0 path))
  | .seq element, _ => wrong [": expected an array of ", element.render]
  | .named name, json =>
      match decls.find name with
      | none => wrong [": unknown type ", name]
      | some decl =>
          let fields (case : CaseDecl) (json : Json) (path : Path) :=
            match json with
            | .obj members =>
                match members.toList.find? fun (given, _) => !case.fields.any (·.1 == given) with
                | some (given, _) => .error (path.shown [s!": {name} has no field {given} here"])
                | none => .ok (found, some (.fields case.fields members path))
            | _ => .error (path.shown [s!": expected an object of the fields of {name}"])
          match decl.cases with
          | [case] => fields case json path
          | cases =>
              let names := ", ".intercalate (cases.map (·.name))
              match json with
              | .obj members =>
                  match members.toList with
                  | [(given, value)] =>
                      match cases.find? (·.name == given) with
                      | some case => fields case value (.field given path)
                      | none => wrong [s!": {name} has no case {given}; its cases are {names}"]
                  | _ => wrong [s!": expected an object with one case of {name}: {names}"]
              | _ => wrong [s!": expected an object with one case of {name}: {names}"]

/-- A loop over what is left to check: it calls itself last. -/
private partial def lookInside (decls : Decls) (found : Found) : List Rest → Except (List String) Found
  | [] => .ok found
  | .items type all next path :: rest =>
      if h : next < all.size then
        match lookAt decls type all[next] path.inside found with
        | .error error => .error error
        | .ok (found, inside) =>
            -- What is done is not left behind, so the list takes no room for a level that
            -- holds nothing more.
            let rest := if next + 1 < all.size then .items type all (next + 1) path :: rest else rest
            lookInside decls found (inside.toList ++ rest)
      else lookInside decls found rest
  | .fields [] _ _ :: rest => lookInside decls found rest
  | .fields ((name, type) :: left) members path :: rest =>
      match members.get? name with
      | none => .error (path.shown [s!": missing field {name}"])
      | some value =>
          match lookAt decls type value (.field name path) found with
          | .error error => .error error
          | .ok (found, inside) =>
              let rest := if left.isEmpty then rest else .fields left members path :: rest
              lookInside decls found (inside.toList ++ rest)

/-- Checks a value of a sequence, a declared type or `Unit` that a run left, in the form of
`literalJson`: that `decodeLiteral` reads it, that `literalJson` gives it back as it is,
and, with `ranges`, that its integers have 64 bits. It is the same check, but takes
no native stack for the depth of the value. -/
def checkLiteral (decls : Decls) (context : String) (ranges : Bool) (json : Json) : Except String Unit := do
  let malformed (error : String) := s!"{context}: malformed result literal ({error})"
  let otherForm := s!"{context}: a result literal is not in its one portable form"
  let .obj members := json | .error (malformed s!"{context}: expected object")
  let some value := members.get? "value" | (discard <| decodeLiteral decls context json).mapError malformed
  let type ← match members.get? "type", members.get? "name" with
    | some (.str "node"), some (.str name) =>
        if members.size != 3 then .error (malformed s!"{context}: unknown field")
        pure (.named name)
    | some (.str "seq"), _ =>
        -- All but the items, as those of an empty sequence.
        let empty := json.setObjVal! "value" (.arr #[])
        match decodeLiteral decls context empty with
        | .ok (.seq element []) =>
            if literalJson decls (.seq element []) != empty then .error otherForm
            pure (.seq element)
        | .ok _ => .error (malformed s!"{context}: not a sequence")
        | .error error => .error (malformed error)
    | _, _ => return ← (discard <| decodeLiteral decls context json).mapError malformed
  let read : Except (List String) Found := do
    let (found, inside) ← lookAt decls type value .value {}
    lookInside decls found inside.toList
  match read with
  | .error parts =>
      .error (malformed (String.join (s!"{context}.value" :: parts)))
  | .ok found =>
      if found.otherForm then .error otherForm
      if ranges && found.outOfRange then
        .error s!"{context}: a result literal holds an integer outside the signed 64-bit range"

/-! ## Declarations

The types a program declares travel with it as one array (`dec.declared-data`
section 1), which every host copies without change:

```json
[{"name": "Row", "cases": [
   {"name": "pack", "fields": [{"name": "cells", "type": "Seq(Int)"}]}]}]
```
-/

/-- The declarations as the array `types`. -/
def typesJson (decls : Decls) : Json :=
  let named (name : String) (more : String × Json) := Json.mkObj [("name", .str name), more]
  .arr (decls.map fun decl => named decl.name ("cases", .arr (decl.cases.map fun case =>
    named case.name ("fields", .arr (case.fields.map fun (name, type) =>
      named name ("type", .str type.render)).toArray)).toArray)).toArray

/-- The member `types` of a request or an answer: none for a program that
declares nothing. -/
def typesMember (decls : Decls) : List (String × Json) :=
  if decls.isEmpty then [] else [("types", typesJson decls)]

/-- Reads the array `types`. Declarations that are not well formed
(`Decls.fault?`) are refused, and so is an empty array: a program that declares
nothing has no member `types`. -/
def decodeTypes (context : String) (json : Json) : Except String Decls := do
  let items (context : String) : Json → Except String (List Json)
    | .arr items => .ok items.toList
    | _ => .error s!"{context}: expected array"
  -- The name and the other member of an object with exactly these two.
  let named (context other : String) (json : Json) : Except String (String × Json) := do
    let .obj members := json | .error s!"{context}: expected object"
    if members.toList.any fun (name, _) => name != "name" && name != other then
      .error s!"{context}: unknown member"
    let some (.str name) := members.get? "name" | .error s!"{context}.name: expected string"
    let some value := members.get? other | .error s!"{context}: missing {other}"
    .ok (name, value)
  let decls : Decls ← (← items context json).mapM fun json => do
    let (name, cases) ← named context "cases" json
    let cases ← (← items s!"{context}.cases" cases).mapM fun json => do
      let (name, fields) ← named s!"{context}.cases" "fields" json
      let fields ← (← items s!"{context}.fields" fields).mapM fun json => do
        let (name, type) ← named s!"{context}.fields" "type" json
        let .str type := type | .error s!"{context}.fields.type: expected string"
        let some type := DataType.parse type
          | .error s!"{context}.fields.type: {type} is not the spelling of a type"
        .ok (name, type)
      .ok { name, fields : CaseDecl }
    .ok { name, cases : TypeDecl }
  if decls.isEmpty then .error s!"{context}: empty array"
  if let some fault := decls.fault? then .error s!"{context}: {fault}"
  .ok decls

/-- The declarations an object states by its member `types`. -/
def decodeTypesOf (context : String) (types : Option Json) : Except String Decls :=
  match types with
  | none => .ok []
  | some types => decodeTypes s!"{context}.types" types

/-! ## Values a person writes

A case file and `--stack` give plain JSON with no type beside it. A value has
the type its position declares; where nothing does, the type is read off the
value itself. -/

/-- A type as a stack effect writes it: `Seq Int`, `Seq (Seq Text)`. A declared
type has its canonical name. -/
def sourceDataName : DataType → String
  | .int => "Int"
  | .bool => "Bool"
  | .unit => "Unit"
  | .text => "Text"
  | .seq (.seq element) => "Seq (" ++ sourceDataName (.seq element) ++ ")"
  | .seq element => "Seq " ++ sourceDataName element
  | .named name => name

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
array with no item to say it holds integers. A value of a declared type has no
form of its own, so where one is declared the value must be one. An array of values of two types,
a number that is no 64-bit integer and a type nested too deep for a program to
hold are refused. -/
def readPlainData (decls : Decls) (context : String) (json : Json) (declared : Option DataType := none) :
    Except String Literal := do
  let accept (type : DataType) : Except String Literal := do
    if maxTypeNesting + 1 < type.nesting then
      .error s!"{context}: arrays nest deeper than {maxTypeNesting + 1}"
    let value ← decodeData decls context type json
    if let some error := tooDeep? context value then .error error
    if value.inRange then pure value
    else .error s!"{context}: an integer is outside the signed 64-bit range"
  match declared, declared.map accept with
  | _, some (.ok value) => pure value
  | some type, some (.error error) => if type.namesType then .error error else own accept
  | _, _ => own accept
where
  own (accept : DataType → Except String Literal) : Except String Literal := do
      let some type := openTypeOf json | .error s!"{context}: no value has this form"
      accept (closeType type)

end Firth.Agent
