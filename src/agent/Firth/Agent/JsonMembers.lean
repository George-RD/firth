import Lean.Data.Json

namespace Firth.Agent

open Lean

inductive MemberScanError where
  | malformed
  | duplicate
  deriving Repr, BEq

/- The scan reads the UTF-8 bytes of the source by position, not a list of its
characters, which would need about forty bytes for every byte of an answer.
Every character it looks for is ASCII, and no byte of a longer character is an
ASCII one. A position is that of the next byte to read. -/

private def whitespace (byte : UInt8) : Bool :=
  byte == ' '.toUInt8 || byte == '\n'.toUInt8 || byte == '\r'.toUInt8 || byte == '\t'.toUInt8

private def byteIs (input : ByteArray) (pos : Nat) (character : Char) : Bool :=
  pos < input.size && input.get! pos == character.toUInt8

private partial def skipSpace (input : ByteArray) (pos : Nat) : Nat :=
  if pos < input.size && whitespace (input.get! pos) then skipSpace input (pos + 1) else pos

/-- The value of the four hexadecimal digits at a position, if they are four. -/
private def hexQuad (input : ByteArray) (pos : Nat) : Option Nat :=
  if pos + 4 > input.size then none
  else [0, 1, 2, 3].foldl (fun acc offset => acc.bind fun value =>
    let digit := Char.ofNat (input.get! (pos + offset)).toNat
    if '0' ≤ digit && digit ≤ '9' then some (16 * value + (digit.toNat - '0'.toNat))
    else if 'a' ≤ digit && digit ≤ 'f' then some (16 * value + (digit.toNat - 'a'.toNat + 10))
    else if 'A' ≤ digit && digit ≤ 'F' then some (16 * value + (digit.toNat - 'A'.toNat + 10))
    else none) (some 0)

/-- Scans a string body, giving the position after its closing quote. A `\u`
escape of a UTF-16 surrogate must be a high surrogate followed at once by an
escaped low one: a lone surrogate names no Unicode scalar value, so no text has
it, and it is refused here rather than replaced (Lean's own decoder would read
it as U+FFFD). -/
private partial def scanStringBody (input : ByteArray) (pos : Nat) : Except MemberScanError Nat :=
  if pos ≥ input.size then .error .malformed
  else if byteIs input pos '"' then .ok (pos + 1)
  else if !byteIs input pos '\\' then scanStringBody input (pos + 1)
  else if pos + 1 ≥ input.size then .error .malformed
  else if !byteIs input (pos + 1) 'u' then scanStringBody input (pos + 2)
  else match hexQuad input (pos + 2) with
    | none => .error .malformed
    | some code =>
        if 0xDC00 ≤ code && code < 0xE000 then .error .malformed
        else if 0xD800 ≤ code && code < 0xDC00 then
          if byteIs input (pos + 6) '\\' && byteIs input (pos + 7) 'u' then
            match hexQuad input (pos + 8) with
            | some low =>
                if 0xDC00 ≤ low && low < 0xE000 then scanStringBody input (pos + 12)
                else .error .malformed
            | none => .error .malformed
          else .error .malformed
        else scanStringBody input (pos + 6)

private def scanString (input : ByteArray) (pos : Nat) : Except MemberScanError Nat :=
  if byteIs input pos '"' then scanStringBody input (pos + 1) else .error .malformed

private def decodeKey (raw : ByteArray) : Except MemberScanError String :=
  match String.fromUTF8? raw with
  | none => .error .malformed
  | some raw => match Json.parse raw with
    | .ok (.str key) => .ok key
    | _ => .error .malformed

private def scalarDelimiter (byte : UInt8) : Bool :=
  whitespace byte || byte == ','.toUInt8 || byte == ']'.toUInt8 || byte == '}'.toUInt8

private def digit (byte : UInt8) : Bool := '0'.toUInt8 ≤ byte && byte ≤ '9'.toUInt8

/-- A number token is an integer with one spelling, as the Rust host reads it
(`parse_number` in `json.rs`): an optional `-`, then digits with no leading
zero, and no fraction or exponent. Lean's own decoder reads `1e0` and `1E0`
as 1, so without this a Lean adapter would accept a value the VM refuses. -/
private def plainInteger (token : List UInt8) : Bool :=
  let digits := match token with
    | first :: rest => if first == '-'.toUInt8 then rest else token
    | [] => token
  !digits.isEmpty && digits.all digit && (digits.head? != some '0'.toUInt8 || digits.length == 1)

private partial def scalarEnd (input : ByteArray) (pos : Nat) : Nat :=
  if pos < input.size && !scalarDelimiter (input.get! pos) then scalarEnd input (pos + 1) else pos

private def scanScalar (input : ByteArray) (pos : Nat) : Except MemberScanError Nat :=
  let stop := scalarEnd input pos
  if stop == pos then .error .malformed
  else
    let first := input.get! pos
    if (first == '-'.toUInt8 || digit first) && !plainInteger (input.extract pos stop).toList then
      .error .malformed
    else .ok stop

mutual
  private partial def scanValue (input : ByteArray) (pos : Nat) : Except MemberScanError Nat :=
    let pos := skipSpace input pos
    if byteIs input pos '{' then scanObject input (pos + 1) []
    else if byteIs input pos '[' then scanArray input (pos + 1)
    else if byteIs input pos '"' then scanString input pos
    else scanScalar input pos

  private partial def scanObject (input : ByteArray) (pos : Nat) (seen : List String) :
      Except MemberScanError Nat := do
    let start := skipSpace input pos
    if byteIs input start '}' then return start + 1
    let afterKey ← scanString input start
    let key ← decodeKey (input.extract start afterKey)
    if seen.contains key then throw .duplicate
    let colon := skipSpace input afterKey
    if !byteIs input colon ':' then throw .malformed
    let afterValue := skipSpace input (← scanValue input (colon + 1))
    if byteIs input afterValue ',' then scanObject input (afterValue + 1) (key :: seen)
    else if byteIs input afterValue '}' then return afterValue + 1
    else throw .malformed

  private partial def scanArray (input : ByteArray) (pos : Nat) : Except MemberScanError Nat := do
    let start := skipSpace input pos
    if byteIs input start ']' then return start + 1
    let afterValue := skipSpace input (← scanValue input start)
    if byteIs input afterValue ',' then scanArray input (afterValue + 1)
    else if byteIs input afterValue ']' then return afterValue + 1
    else throw .malformed
end

def rejectDuplicateMembers (source : String) : Except MemberScanError Unit := do
  let input := source.toUTF8
  let stop ← scanValue input 0
  if skipSpace input stop == input.size then pure () else throw .malformed

/-- The number of each byte, made once: a long text that is not UTF-8 then takes
one reference for a byte, and not a number of its own. -/
private def byteNumbers : Array Json := (Array.range 256).map fun (byte : Nat) => (byte : Json)

/-- The same document, with the numbers of a text's bytes shared. -/
partial def shareBytes : Json → Json
  | .arr items => .arr (items.map shareBytes)
  | .obj members => .obj (members.foldl (init := members) fun out name value =>
      out.insert name (shareBytes value))
  | .num { mantissa := .ofNat value, exponent := 0 } =>
      byteNumbers[value]?.getD (.num value)
  | json => json

/-- The JSON form of a text value, which every host shares: a JSON string when
the bytes are valid UTF-8, and otherwise `{"bytes": [b0, b1, ...]}` with each
byte as an integer from 0 to 255. Each text has exactly one form here, and
each form reads back as the bytes it was made from (`decodeTextJson`). -/
def textJson (bytes : List UInt8) : Json :=
  match String.fromUTF8? ⟨bytes.toArray⟩ with
  | some text => .str text
  | none => Json.mkObj [("bytes", Json.arr (bytes.foldl (init := #[]) fun out byte =>
      out.push (byteNumbers[byte.toNat]?.getD (.num byte.toNat))))]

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
