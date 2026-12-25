import Lean.Data.Json
import compiler.Firth.WordType

/-!
Reading the declared types of words, the member `erased_word_types` of an
elaborator's answer: for the compile adapter and for the reference runner, which
both type the words at them.
-/

namespace Firth.Compiler.WordTypeJson
open Lean

def err (message : String) : Except String α := .error message

def fields (context : String) : Json → Except String (List (String × Json))
  | .obj values => pure values.toList
  | _ => err s!"{context}: expected object"

def field (name : String) : List (String × Json) → Option Json
  | [] => none
  | (key, value) :: rest => if key == name then some value else field name rest

def object (context : String) (value : Json) (allowed : List String)
    (optional : List String := []) :
    Except String (List (String × Json)) := do
  let values ← fields context value
  if values.any (fun (key, _) => !(allowed ++ optional).any (· == key)) then
    err s!"{context}: unknown member"
  else if allowed.any (fun key => (field key values).isNone) then
    err s!"{context}: missing member"
  else pure values

def required (context name : String) (values : List (String × Json)) :
    Except String Json :=
  match field name values with
  | some value => pure value
  | none => err s!"{context}: missing {name}"

def str (context : String) : Json → Except String String
  | .str value => pure value
  | _ => err s!"{context}: expected string"

def array (context : String) : Json → Except String (List Json)
  | .arr values => pure values.toList
  | _ => err s!"{context}: expected array"

def reqStr (context name : String) (values : List (String × Json)) :
    Except String String := do
  str s!"{context}.{name}" (← required context name values)

def nonempty (context value : String) : Except String String :=
  if value.isEmpty then err s!"{context}: empty string" else pure value

def usage (context : String) : Json → Except String WordType.Usage
  | .str "many" => pure .many
  | .str "linear" => pure .linear
  | _ => err s!"{context}: expected \"many\" or \"linear\""

mutual

  private partial def decodeValueType (value : Json) : Except String WordType.ValueType := do
    let values ← fields "value_type" value
    match ← str "value_type.kind" (← required "value_type" "kind" values) with
    | "base" =>
        let values ← object "value_type" value ["kind", "name", "usage"]
        pure (.base (← nonempty "value_type.name" =<< reqStr "value_type" "name" values)
          (← usage "value_type.usage" (← required "value_type" "usage" values)))
    | "quotation" =>
        let values ← object "value_type" value ["kind", "input", "output", "usage"]
        pure (.quotation
          (← decodeStackType (← required "value_type" "input" values))
          (← decodeStackType (← required "value_type" "output" values))
          (← usage "value_type.usage" (← required "value_type" "usage" values)))
    | kind => err s!"value_type: unknown kind {kind}"

  private partial def decodeItems : List Json → Except String (List WordType.ValueType)
    | [] => pure []
    | item :: rest => do pure ((← decodeValueType item) :: (← decodeItems rest))

  /-- A stack shape: an optional row variable at the bottom, then the value
  items in bottom-to-top order, which is the order the canonical target string
  writes them in. -/
  private partial def decodeStackType (value : Json) : Except String WordType.StackType := do
    let values ← object "stack_type" value ["row", "items"]
    let row ←
      match ← required "stack_type" "row" values with
      | .null => pure none
      | .str name => pure (some (← nonempty "stack_type.row" name))
      | _ => err "stack_type.row: expected string or null"
    pure (.mk row (← decodeItems (← array "stack_type.items" (← required "stack_type" "items" values))))

end

/-- A word's declared type. -/
def decodeScheme (value : Json) : Except String WordType.Scheme := do
  let values ← object "scheme" value ["row_variables", "input", "output"]
  let rows ← array "scheme.row_variables" (← required "scheme" "row_variables" values)
  let rec names : List Json → Except String (List String)
    | [] => pure []
    | item :: rest => do
        pure ((← nonempty "scheme.row_variables" =<< str "scheme.row_variables" item) :: (← names rest))
  pure { rowVariables := ← names rows
         input := ← decodeStackType (← required "scheme" "input" values)
         output := ← decodeStackType (← required "scheme" "output" values) }

/-- One item of `erased_word_types`: a word's name and its declared type. -/
def decodeErasedType (value : Json) : Except String (String × WordType.Scheme) := do
  let values ← object "erased_word_type" value ["word", "type"]
  pure (← nonempty "erased_word_type.word" =<< reqStr "erased_word_type" "word" values,
        ← decodeScheme (← required "erased_word_type" "type" values))

end Firth.Compiler.WordTypeJson
