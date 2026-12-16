import Lean.Data.Json

namespace Firth.Agent

open Lean

inductive MemberScanError where
  | malformed
  | duplicate
  deriving Repr, BEq

private def whitespace (character : Char) : Bool :=
  character == ' ' || character == '\n' || character == '\r' || character == '\t'

private def trimLeft : List Char → List Char
  | character :: rest => if whitespace character then trimLeft rest else character :: rest
  | [] => []

/-- The value of four hexadecimal digits, if they are four. -/
private def hexQuad (digits : List Char) : Option Nat :=
  digits.foldl (fun acc digit => acc.bind fun value =>
    if '0' ≤ digit && digit ≤ '9' then some (16 * value + (digit.toNat - '0'.toNat))
    else if 'a' ≤ digit && digit ≤ 'f' then some (16 * value + (digit.toNat - 'a'.toNat + 10))
    else if 'A' ≤ digit && digit ≤ 'F' then some (16 * value + (digit.toNat - 'A'.toNat + 10))
    else none) (some 0)

/-- Scans a string body. A `\u` escape of a UTF-16 surrogate must be a high
surrogate followed at once by an escaped low one: a lone surrogate names no
Unicode scalar value, so no text has it, and it is refused here rather than
replaced (Lean's own decoder would read it as U+FFFD). -/
private partial def scanStringBody (input reversed : List Char) :
    Except MemberScanError (String × List Char) :=
  match input with
  | [] => .error .malformed
  | '"' :: rest => .ok (String.ofList ('"' :: reversed).reverse, rest)
  | '\\' :: 'u' :: a :: b :: c :: d :: rest =>
      match hexQuad [a, b, c, d] with
      | none => .error .malformed
      | some code =>
          if 0xDC00 ≤ code && code < 0xE000 then .error .malformed
          else if 0xD800 ≤ code && code < 0xDC00 then
            match rest with
            | '\\' :: 'u' :: e :: f :: g :: h :: after =>
                match hexQuad [e, f, g, h] with
                | some low =>
                    if 0xDC00 ≤ low && low < 0xE000 then
                      scanStringBody after
                        (h :: g :: f :: e :: 'u' :: '\\' :: d :: c :: b :: a :: 'u' :: '\\' :: reversed)
                    else .error .malformed
                | none => .error .malformed
            | _ => .error .malformed
          else scanStringBody rest (d :: c :: b :: a :: 'u' :: '\\' :: reversed)
  | '\\' :: escaped :: rest => scanStringBody rest (escaped :: '\\' :: reversed)
  | character :: rest => scanStringBody rest (character :: reversed)

private def scanString : List Char → Except MemberScanError (String × List Char)
  | '"' :: rest => scanStringBody rest ['"']
  | _ => .error .malformed

private def decodeKey (raw : String) : Except MemberScanError String :=
  match Json.parse raw with
  | .ok (.str key) => .ok key
  | _ => .error .malformed

private def scalarDelimiter (character : Char) : Bool :=
  whitespace character || character == ',' || character == ']' || character == '}'

/-- A number token is an integer with one spelling, as the Rust host reads it
(`parse_number` in `json.rs`): an optional `-`, then digits with no leading
zero, and no fraction or exponent. Lean's own decoder reads `1e0` and `1E0`
as 1, so without this a Lean adapter would accept a value the VM refuses. -/
private def plainInteger (token : List Char) : Bool :=
  let digits := match token with
    | '-' :: rest => rest
    | _ => token
  !digits.isEmpty && digits.all Char.isDigit && (digits.head? != some '0' || digits.length == 1)

private def scanScalar (input : List Char) : Except MemberScanError (List Char) :=
  let (token, rest) := input.span fun character => !scalarDelimiter character
  if token.isEmpty then .error .malformed
  else match token.head? with
    | some first =>
        if (first == '-' || first.isDigit) && !plainInteger token then .error .malformed
        else .ok rest
    | none => .error .malformed

mutual
  private partial def scanValue (input : List Char) : Except MemberScanError (List Char) :=
    let input := trimLeft input
    match input with
    | [] => .error .malformed
    | '{' :: rest => scanObject rest []
    | '[' :: rest => scanArray rest
    | '"' :: _ => scanString input |>.map (·.2)
    | scalar => scanScalar scalar

  private partial def scanObject (input : List Char) (seen : List String) :
      Except MemberScanError (List Char) := do
    let input := trimLeft input
    match input with
    | '}' :: rest => pure rest
    | '"' :: _ =>
        let (rawKey, afterKey) ← scanString input
        let key ← decodeKey rawKey
        if seen.contains key then throw .duplicate
        let afterColon := trimLeft afterKey
        let valueInput ← match afterColon with
          | ':' :: rest => pure rest
          | _ => throw .malformed
        let afterValue ← scanValue valueInput
        match trimLeft afterValue with
        | ',' :: rest => scanObject rest (key :: seen)
        | '}' :: rest => pure rest
        | _ => throw .malformed
    | _ => throw .malformed

  private partial def scanArray (input : List Char) : Except MemberScanError (List Char) := do
    match trimLeft input with
    | ']' :: rest => pure rest
    | valueInput =>
        let afterValue ← scanValue valueInput
        match trimLeft afterValue with
        | ',' :: rest => scanArray rest
        | ']' :: rest => pure rest
        | _ => throw .malformed
end

def rejectDuplicateMembers (source : String) : Except MemberScanError Unit := do
  let rest ← scanValue source.toList
  if (trimLeft rest).isEmpty then pure () else throw .malformed

/-- The JSON form of a text value, which every host shares: a JSON string when
the bytes are valid UTF-8, and otherwise `{"bytes": [b0, b1, ...]}` with each
byte as an integer from 0 to 255. Each text has exactly one form here, and
each form reads back as the bytes it was made from (`decodeTextJson`). -/
def textJson (bytes : List UInt8) : Json :=
  match String.fromUTF8? ⟨bytes.toArray⟩ with
  | some text => .str text
  | none => Json.mkObj [("bytes", Json.arr (bytes.map fun byte => Json.num byte.toNat).toArray)]

/-- Reads either form of `textJson`: a JSON string is its UTF-8 bytes, and
`{"bytes": [...]}` is those bytes, each an integer from 0 to 255. The second
form is accepted for any bytes, including valid UTF-8, and means the same
text as the string would. -/
def decodeTextJson (context : String) : Json → Except String (List UInt8)
  | .str text => .ok text.toUTF8.data.toList
  | .obj members =>
      match members.toList with
      | [("bytes", .arr items)] =>
          items.toList.mapM fun item =>
            match item.getNat? with
            | .ok value =>
                if value < 256 then .ok (UInt8.ofNat value)
                else .error s!"{context}: a text byte must be from 0 to 255"
            | .error _ => .error s!"{context}: a text byte must be an integer from 0 to 255"
      | _ => .error s!"{context}: expected a string or an object with exactly the member bytes"
  | _ => .error s!"{context}: expected a string or an object with exactly the member bytes"

end Firth.Agent
