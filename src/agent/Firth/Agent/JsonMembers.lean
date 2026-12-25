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

/-- What is open around the value that is read: the items of an array so far, or
the members of an object so far and the name of the one that is read. -/
private inductive Open where
  | array (items : Array Json)
  | object (members : Std.TreeMap.Raw String Json) (key : String)

/-- The number of a token that `plainInteger` accepts. -/
private def integerOf (input : ByteArray) (first stop : Nat) : Json := Id.run do
  let negative := byteIs input first '-'
  let mut value : Nat := 0
  for pos in [if negative then first + 1 else first : stop] do
    value := 10 * value + (input.get! pos - '0'.toUInt8).toNat
  return if negative then .num { mantissa := -(value : Int), exponent := 0 }
    else byteNumbers[value]?.getD (.num value)

/-- A value with nothing in it, and the position after it. -/
private def readScalar (input : ByteArray) (pos : Nat) : Except MemberScanError (Json × Nat) := do
  let stop ← scanScalar input pos
  let is (word : String) : Bool := stop - pos == word.utf8ByteSize && input.extract pos stop == word.toUTF8
  let first := input.get! pos
  if first == '-'.toUInt8 || digit first then return (integerOf input pos stop, stop)
  if is "true" then return (.bool true, stop)
  if is "false" then return (.bool false, stop)
  if is "null" then return (.null, stop)
  throw .malformed

private def readString (input : ByteArray) (pos : Nat) : Except MemberScanError (String × Nat) := do
  let stop ← scanString input pos
  return (← decodeKey (input.extract pos stop), stop)

/-- The name of a member and the position of its value, from that of the name. -/
private def readKey (input : ByteArray) (pos : Nat) (members : Std.TreeMap.Raw String Json) :
    Except MemberScanError (String × Nat) := do
  let (key, stop) ← readString input (skipSpace input pos)
  if members.contains key then throw .duplicate
  let colon := skipSpace input stop
  if !byteIs input colon ':' then throw .malformed
  return (key, colon + 1)

/-- One function that calls itself last, so it runs as a loop: `outer` holds what is
open, and no depth of nesting takes native stack. With `done` it closes or goes on in
the innermost, and without it reads a value at `pos`. -/
private partial def readJson (input : ByteArray) (pos : Nat) (outer : List Open) (done : Option Json) :
    Except MemberScanError (Json × Nat) :=
  let pos := skipSpace input pos
  match done with
  | none =>
      if byteIs input pos '{' then
        let start := skipSpace input (pos + 1)
        if byteIs input start '}' then readJson input (start + 1) outer (some (.obj ∅))
        else match readKey input start ∅ with
          | .error error => .error error
          | .ok (key, next) => readJson input next (.object ∅ key :: outer) none
      else if byteIs input pos '[' then
        let start := skipSpace input (pos + 1)
        if byteIs input start ']' then readJson input (start + 1) outer (some (.arr #[]))
        else readJson input start (.array #[] :: outer) none
      else if byteIs input pos '"' then
        match readString input pos with
        | .error error => .error error
        | .ok (text, next) => readJson input next outer (some (.str text))
      else match readScalar input pos with
        | .error error => .error error
        | .ok (value, next) => readJson input next outer (some value)
  | some value =>
      match outer with
      | [] => .ok (value, pos)
      | .array items :: outer =>
          -- With room for one: a value nested deep has millions of arrays of one item, and
          -- the first `push` onto an empty array makes room for four.
          let items := (if items.isEmpty then Array.emptyWithCapacity 1 else items).push value
          if byteIs input pos ',' then readJson input (pos + 1) (.array items :: outer) none
          else if byteIs input pos ']' then readJson input (pos + 1) outer (some (.arr items))
          else .error .malformed
      | .object members key :: outer =>
          let members := members.insert key value
          if byteIs input pos ',' then
            match readKey input (pos + 1) members with
            | .error error => .error error
            | .ok (key, next) => readJson input next (.object members key :: outer) none
          else if byteIs input pos '}' then readJson input (pos + 1) outer (some (.obj members))
          else .error .malformed

/-- Reads a document whose numbers are integers with one spelling and whose objects
name no member twice, as `rejectDuplicateMembers` and Lean's `Json.parse` do one after
the other. Those go into a value by native recursion, so one nested some millions deep
would overflow the stack; this does not, however deep it is. The numbers from 0 to 255
are shared, which a text's bytes are. -/
def parseAnswer (source : String) : Except MemberScanError Json := do
  let input := source.toUTF8
  let (value, stop) ← readJson input 0 [] none
  if stop == input.size then pure value else throw .malformed

/-- What is not printed yet of an array, from the index `next`, or of an object, and how
many are open when it goes on. -/
private inductive Unprinted where
  | items (depth : Nat) (all : Array Json) (next : Nat)
  | members (depth : Nat) (left : List (String × Json))

/-- A loop that writes `value` after `out`, or without one goes on after a value. `ends`
holds the brackets to close, the innermost last. What has nothing left but its bracket
is not in `left`, so a level that holds one value takes one item of `ends`. -/
private partial def printJson (out : String) (ends : Array Char) (left : List Unprinted) :
    Option Json → String
  | some (.arr all) =>
      if h : 0 < all.size then
        let left := if 1 < all.size then .items (ends.size + 1) all 1 :: left else left
        printJson (out.push '[') (ends.push ']') left (some all[0])
      else printJson (out ++ "[]") ends left none
  | some (.obj members) =>
      match members.toList with
      | [] => printJson (out ++ "{}") ends left none
      | (key, value) :: rest =>
          let left := if rest.isEmpty then left else .members (ends.size + 1) rest :: left
          printJson ((Json.renderString key (out.push '{')).push ':') (ends.push '}') left (some value)
  | some (.str text) => printJson (Json.renderString text out) ends left none
  | some scalar => printJson (out ++ scalar.compress) ends left none
  | none =>
      let close (_ : Unit) : String := match ends.back? with
        | none => out
        | some last => printJson (out.push last) ends.pop left none
      match left with
      | .items depth all next :: rest =>
          if depth != ends.size then close () else
          if h : next < all.size then
            let left := if next + 1 < all.size then .items depth all (next + 1) :: rest else rest
            printJson (out.push ',') ends left (some all[next])
          else printJson out ends rest none
      | .members depth ((key, value) :: more) :: rest =>
          if depth != ends.size then close () else
          let left := if more.isEmpty then rest else .members depth more :: rest
          printJson ((Json.renderString key (out.push ',')).push ':') ends left (some value)
      | .members _ [] :: rest => printJson out ends rest none
      | [] => close ()

/-- `Json.compress`, which gives the same text. That keeps an array of every item of an
array it prints, up to some hundred megabytes in one piece for an answer that `firth` reads,
and under a `ulimit` such a piece can cost far more address space than its size
(`spacePerRunAnswerByte`). -/
def printAnswer (json : Json) : String := printJson "" #[] [] (some json)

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

/-- Whether a value is the one form of its text, `textJson` of its bytes, or what
`decodeTextJson` finds wrong in it. The bytes are put in an array for this, since the list
of `decodeTextJson` takes many times their size. -/
def checkTextJson (context : String) (json : Json) : Except String Bool := do
  -- A string is the one form of its own bytes.
  if json matches .str _ then return true
  if let .obj members := json then
    if let [("bytes", .arr items)] := members.toList then
      let bytes := items.foldl (init := some (ByteArray.emptyWithCapacity items.size)) fun
        | some out, .num { mantissa := .ofNat value, exponent := 0 } =>
            if value < 256 then some (out.push (UInt8.ofNat value)) else none
        | _, _ => none
      if let some bytes := bytes then return (String.fromUTF8? bytes).isNone
  return textJson (← decodeTextJson context json) == json

end Firth.Agent
