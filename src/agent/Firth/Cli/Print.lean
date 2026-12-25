import Lean.Data.Json

/-!
How the `firth` command prints values. An answer of the VM can be as large as the memory
allows, so what is printed of one is made and written in pieces, and no whole copy of it
is ever held. Under a `ulimit` a text that grows by doubling can also cost far more
address space than its size (`Pipeline.spacePerRunAnswerByte`).
-/

namespace Firth.Cli

open Lean

/-- Text as printed on one line of output, with the characters that some
readers take as a line break or that do not show (U+007F to U+009F, U+2028
and U+2029) written as `\uXXXX`. Lean's JSON printer escapes only those
below U+0020, so a Text value could otherwise break a result line or forge
one. Inside a JSON string the escape means the same character. -/
def printable (text : String) : String :=
  text.foldl (fun out c =>
    let n := c.toNat
    if (0x7F ≤ n && n ≤ 0x9F) || n == 0x2028 || n == 0x2029 then
      let hex := (Nat.toDigits 16 n).asString
      out ++ "\\u" ++ String.ofList (List.replicate (4 - hex.length) '0') ++ hex
    else out.push c) ""

/-- What is not printed yet of an array, from the index `next`, or of an object, and how
many are open when it goes on. -/
private inductive Unprinted where
  | items (depth : Nat) (all : Array Json) (next : Nat)
  | members (depth : Nat) (left : List (String × Json))

/-- What comes next: a value, the rest of a text from a position in bytes, or what follows a value. -/
private inductive Next where
  | value (json : Json)
  | text (all : String) (start : Nat)
  | after

/-- A value that is partly printed. `ends` holds the brackets to close, the innermost
last. What has nothing left but its bracket is not in `left`, so a level that holds one
value takes one item of `ends`. -/
structure Printing where
  private mk ::
  private ends : Array Char := #[]
  private left : List Unprinted := []
  private next : Next

/-- A value of which nothing is printed yet. -/
def Printing.start (json : Json) : Printing := { next := .value json }

/-- The first position from `pos` on at which a character begins. -/
private partial def characterStart (text : String) (pos : Nat) : Nat :=
  if h : pos < text.utf8ByteSize then
    if (text.getUTF8Byte ⟨pos⟩ h) &&& 0xC0 == 0x80 then characterStart text (pos + 1) else pos
  else text.utf8ByteSize

/-- Prints on after `out` until that has `most` bytes, or some more, and gives it with what
is left, or with `none` after the end. The text of all pieces is `printable` of
`Json.compress`. It calls itself last, so no depth of nesting takes native stack. -/
partial def Printing.piece (out : String) (state : Printing) (most : Nat := 65536) : String × Option Printing :=
  let { ends, left, next } := state
  if out.utf8ByteSize ≥ most then (out, some { ends, left, next }) else
  match next with
  | .value (.arr all) =>
      if h : 0 < all.size then
        let left := if 1 < all.size then .items (ends.size + 1) all 1 :: left else left
        piece (out.push '[') { ends := ends.push ']', left, next := .value all[0] } most
      else piece (out ++ "[]") { ends, left, next := .after } most
  | .value (.obj members) =>
      match members.toList with
      | [] => piece (out ++ "{}") { ends, left, next := .after } most
      | (key, value) :: rest =>
          let left := if rest.isEmpty then left else .members (ends.size + 1) rest :: left
          piece (out.push '{' ++ printable (Json.renderString key) ++ ":")
            { ends := ends.push '}', left, next := .value value } most
  | .value (.str text) => piece (out.push '"') { ends, left, next := .text text 0 } most
  | .value scalar => piece (out ++ scalar.compress) { ends, left, next := .after } most
  | .text all start =>
      if start ≥ all.utf8ByteSize then piece (out.push '"') { ends, left, next := .after } most else
      let stop := characterStart all (min (start + most) all.utf8ByteSize)
      let part := String.Pos.Raw.extract all ⟨start⟩ ⟨stop⟩
      piece (out ++ printable (Json.escape part)) { ends, left, next := .text all stop } most
  | .after =>
      let close (_ : Unit) : String × Option Printing := match ends.back? with
        | none => (out, none)
        | some last => piece (out.push last) { ends := ends.pop, left, next := .after } most
      match left with
      | .items depth all next :: rest =>
          if depth != ends.size then close () else
          if h : next < all.size then
            let left := if next + 1 < all.size then .items depth all (next + 1) :: rest else rest
            piece (out.push ',') { ends, left, next := .value all[next] } most
          else piece out { ends, left := rest, next := .after } most
      | .members depth ((key, value) :: more) :: rest =>
          if depth != ends.size then close () else
          let left := if more.isEmpty then rest else .members depth more :: rest
          piece (out.push ',' ++ printable (Json.renderString key) ++ ":") { ends, left, next := .value value } most
      | .members _ [] :: rest => piece out { ends, left := rest, next := .after } most
      | [] => close ()

/-- Writes `out` and then a value, in pieces, and gives the last piece, which is not written. -/
partial def writeJson {m : Type → Type} [Monad m] (write : String → m Unit) (out : String) (json : Json) : m String :=
  go out (.start json)
where
  go (out : String) (state : Printing) : m String := do
    match state.piece out with
    | (out, none) => pure out
    | (out, some state) =>
        write out
        go "" state

/-- The start of a value as a message shows it: all of it if it has at most `most` characters. -/
def startOf (json : Json) (most : Nat := 240) : String :=
  -- A character takes at most four bytes.
  let (text, rest) := (Printing.start json).piece "" (4 * most + 1)
  if rest.isNone && text.length ≤ most then text else (text.take most).toString ++ "..."

end Firth.Cli
