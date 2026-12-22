import Firth.Data
import Firth.World
import compiler.Firth.Digest

/-!
The v0.1 target algebra and its canonical wire encoding.

Both are frozen by `src/runtime/vm/target-spec.md`: §2 fixes the value and
instruction sets, §7 fixes the byte encoding (unsigned LEB128, zig-zag signed
`i64`, length-prefixed strings and vectors, opcodes and tags numbered in
declaration order from zero) and defines `body_digest` as SHA-256 over a word
body's canonical encoding.

This file is the compiler's half of a two-implementation agreement: the Rust
VM recomputes every `body_digest` when it decodes an image, so a divergence
between this encoder and `src/runtime/vm/src/encoding.rs` is refused at load
time rather than executed.
-/

namespace Firth.Compiler.Target

/-!
The target value and instruction algebras of §2. They are mutually recursive
because a quotation is a value carrying code, and `PUSH_QUOTE` carries a
quotation. `World` never appears in a compiled program: a run is given one on
its starting stack. It is present so the encoding is total over the frozen algebra.
-/
mutual
  inductive Value where
    /-- A signed 64-bit integer. The constructor is total over `Int` because
    the algebra is frozen, but the wire domain is `i64`: callers must respect
    `isInt64`, since the encoder below is also total and the VM refuses the
    ten-byte LEB128 form of anything outside that range. -/
    | int (value : Int)
    | bool (value : Bool)
    | bytes (value : ByteArray)
    /-- `consumed` carries one flag per capture slot. The two lists must have
    equal length; `wellFormedQuotation` checks that, matching the VM's
    `InvalidCaptureBitmap` refusal. -/
    | quotation (code : List Instruction) (captures : List Value) (consumed : List Bool)
    | primitiveValue (tag : Nat) (value : ByteArray)
    /-- The one `World` of a run. Its state exists in this model only: in the
    VM the value is a marker and the state is the host's, so the encoding
    below writes the tag alone (§2). -/
    | world (state : Firth.World.State)
    /-- A data value that is not an `Int` or a `Bool`: a unit, a text or a
    sequence, whole. `isBoxed` says which literals it may hold. -/
    | data (literal : Firth.Interpreter.Literal)

  inductive Instruction where
    | pushLiteral (value : Value)
    | pushQuote (code : List Instruction) (captures : List Value) (consumed : List Bool)
    | pushCapture (index : Nat)
    | dup
    | drop
    | swap
    | call
    | dip
    | compose
    | quote
    | ifThenElse
    | callWord (name : String)
    /-- A registry primitive, by key. On the wire it is the key's spelling. -/
    | prim (key : Firth.Interpreter.PrimKey)
    | pick (depth : Nat)
    | roll (depth : Nat)
end

instance : Inhabited Value := ⟨.int 0⟩
instance : Inhabited Instruction := ⟨.dup⟩

/-- The signed 64-bit range of a target integer (§2). -/
def isInt64 (value : Int) : Bool :=
  -(2 ^ 63 : Int) ≤ value && value < (2 ^ 63 : Int)

/-- Whether a data value is a `data` value in the target. The integers and
booleans have constructors of their own, so each value has one form. -/
def isBoxed : Firth.Interpreter.Literal → Bool
  | .int _ | .bool _ => false
  | _ => true

/-!
Admission bounds the VM enforces on every image, from
`src/runtime/vm/src/lib.rs` (`MAX_INSTRUCTIONS`, `MAX_NESTING`) and
`target-spec.md` ("Direct runtime ingress bounds"). A code or capture vector
holds at most 4096 elements at every level, and quotation nesting is counted
from zero at a word body: depth 32 is admitted and depth 33 refused.
-/

/-- The largest code or capture vector the VM decodes. -/
def maxInstructions : Nat := 4096

/-- The deepest quotation nesting the VM decodes. -/
def maxNesting : Nat := 32

/-- The deepest nesting of a data value the VM decodes (`MAX_VALUE_NESTING`). -/
def maxValueNesting : Nat := 256

mutual

/-- How deep a data value nests, as the VM counts it: a sequence is one level
and a value of a declared type two, as in the JSON of a value. -/
def literalNesting : Firth.Interpreter.Literal → Nat
  | .int _ | .bool _ | .unit | .text _ => 0
  | .seq _ items => 1 + itemsNesting items
  | .node _ _ fields => 2 + itemsNesting fields

def itemsNesting : List Firth.Interpreter.Literal → Nat
  | [] => 0
  | item :: items => max (literalNesting item) (itemsNesting items)

end

mutual

/-- Every quotation at every depth pairs each capture with exactly one
consumed flag, which is what the VM's structural validation requires. -/
def wellFormedCode : List Instruction → Bool
  | [] => true
  | .pushLiteral value :: rest => wellFormedValue value && wellFormedCode rest
  | .pushQuote code captures consumed :: rest =>
      wellFormedQuotation code captures consumed && wellFormedCode rest
  | _ :: rest => wellFormedCode rest
termination_by code => 2 * sizeOf code

def wellFormedValue : Value → Bool
  | .quotation code captures consumed => wellFormedQuotation code captures consumed
  | _ => true
termination_by value => 2 * sizeOf value

def wellFormedQuotation (code : List Instruction) (captures : List Value)
    (consumed : List Bool) : Bool :=
  captures.length == consumed.length && wellFormedCode code && wellFormedValues captures
termination_by 2 * (sizeOf code + sizeOf captures) + 1

def wellFormedValues : List Value → Bool
  | [] => true
  | value :: rest => wellFormedValue value && wellFormedValues rest
termination_by values => 2 * sizeOf values

end

mutual

/-- The first admission bound the code of a quotation body breaks: `code` is
at nesting level `depth`, and every `PUSH_QUOTE` body and captured quotation
is one level deeper. -/
def instructionViolation (code : List Instruction) (depth : Nat) : Option String :=
  match code with
  | [] => none
  | .pushLiteral value :: rest =>
      match valueViolation value depth with
      | some detail => some detail
      | none => instructionViolation rest depth
  | .pushQuote body captures _ :: rest =>
      match quotationViolation body captures (depth + 1) with
      | some detail => some detail
      | none => instructionViolation rest depth
  | _ :: rest => instructionViolation rest depth
termination_by 2 * sizeOf code

def valueViolation (value : Value) (depth : Nat) : Option String :=
  match value with
  | .quotation body captures _ => quotationViolation body captures (depth + 1)
  | .data literal =>
      if literalNesting literal > maxValueNesting then
        some s!"a literal nests {literalNesting literal} levels deep, past the target bound of {maxValueNesting}"
      else none
  | _ => none
termination_by 2 * sizeOf value

/-- A quotation at level `depth`: its captures, then its body as
`boundViolation body depth` checks it, then each captured value. -/
def quotationViolation (body : List Instruction) (captures : List Value) (depth : Nat) :
    Option String :=
  if captures.length > maxInstructions then
    some s!"capture count {captures.length} exceeds the target bound of {maxInstructions}"
  else if depth > maxNesting then
    some s!"quotation nesting depth {depth} exceeds the target bound of {maxNesting}"
  else if body.length > maxInstructions then
    some s!"instruction count {body.length} exceeds the target bound of {maxInstructions}"
  else
    match instructionViolation body depth with
    | some detail => some detail
    | none => capturesViolation captures depth
termination_by 2 * (sizeOf body + sizeOf captures) + 1

def capturesViolation (captures : List Value) (depth : Nat) : Option String :=
  match captures with
  | [] => none
  | value :: rest =>
      match valueViolation value depth with
      | some detail => some detail
      | none => capturesViolation rest depth
termination_by 2 * sizeOf captures

end

/-- The first admission bound a code vector breaks, or `none`. The walk mirrors
`resource_bounds.rs`: `depth` is the nesting level of `code` itself, every
`PUSH_QUOTE` body and captured quotation is one level deeper, and both code and
capture vectors are bounded at every level. -/
def boundViolation (code : List Instruction) (depth : Nat := 0) : Option String :=
  if depth > maxNesting then
    some s!"quotation nesting depth {depth} exceeds the target bound of {maxNesting}"
  else if code.length > maxInstructions then
    some s!"instruction count {code.length} exceeds the target bound of {maxInstructions}"
  else instructionViolation code depth

/-- One published word, in the shape §6 gives a `WordEntry`. -/
structure WordEntry where
  name : String
  erasedWordType : String
  code : List Instruction
  kernelEvidenceDigest : ByteArray
  refinementEvidenceDigest : ByteArray
  generation : Nat

/-- Unsigned LEB128, the canonical form: the shortest encoding of `value`. -/
partial def putUnsigned (value : Nat) : ByteArray :=
  let rec go (remaining : Nat) (out : ByteArray) : ByteArray :=
    let byte := remaining % 128
    let rest := remaining / 128
    if rest == 0 then out.push (UInt8.ofNat byte)
    else go rest (out.push (UInt8.ofNat (byte + 128)))
  go value ByteArray.empty

/-- Zig-zag mapping of a signed `i64` onto the unsigned LEB128 domain. -/
def zigzag (value : Int) : Nat :=
  if value ≥ 0 then 2 * value.toNat else 2 * (-value).toNat - 1

/-- A length-prefixed byte string. -/
def putBytes (value : ByteArray) : ByteArray :=
  putUnsigned value.size ++ value

/-- A length-prefixed UTF-8 string. The prefix counts bytes, not characters. -/
def putString (value : String) : ByteArray :=
  putBytes value.toUTF8

/-- The code of a data type. -/
def putType (out : ByteArray) : Firth.Interpreter.DataType → ByteArray
  | .int => out.push 0
  | .bool => out.push 1
  | .unit => out.push 2
  | .text => out.push 3
  | .seq element => putType (out.push 4) element
  | .named name => out.push 5 ++ putString name

mutual
  /-- A data value whose type the reader knows. A sequence is its length and
  its items, each written the same way at the element type, so an encoding
  cannot say that an item has another type. A value of a declared type is the
  index of its case and the case's fields: the reader has the declarations,
  and so their number and their types. -/
  def putData (out : ByteArray) : Firth.Interpreter.Literal → ByteArray
    | .int value => out ++ putUnsigned (zigzag value)
    | .bool value => out.push (if value then 1 else 0)
    | .unit => out.push 0
    | .text bytes => out ++ putBytes ⟨bytes.toArray⟩
    | .seq _ items => putItems (out ++ putUnsigned items.length) items
    | .node _ case fields => putItems (out ++ putUnsigned case) fields

  def putItems (out : ByteArray) : List Firth.Interpreter.Literal → ByteArray
    | [] => out
    | item :: items => putItems (putData out item) items
end

/-- The consumed-capture bitmap: one bit per slot, least significant bit
first, padded to whole bytes. -/
def captureBitmap (consumed : List Bool) (count : Nat) : ByteArray := Id.run do
  let width := (count + 7) / 8
  let mut bitmap : Array UInt8 := Array.replicate width 0
  let mut index := 0
  for flag in consumed do
    if flag && index < count then
      let slot := index / 8
      bitmap := bitmap.set! slot (bitmap[slot]! ||| (1 <<< UInt8.ofNat (index % 8)))
    index := index + 1
  return bitmap.foldl (fun out byte => out.push byte) ByteArray.empty

mutual

/-- The canonical encoding of an instruction vector: a length prefix followed
by each instruction's opcode and operands. -/
partial def canonicalCode (code : List Instruction) : ByteArray :=
  canonicalInstructions code (putUnsigned code.length)

private partial def canonicalInstructions (code : List Instruction) (out : ByteArray) :
    ByteArray :=
  match code with
  | [] => out
  | instruction :: rest => canonicalInstructions rest (out ++ canonicalInstruction instruction)

/-- Opcodes are numbered in the declaration order of §2, starting at zero. -/
private partial def canonicalInstruction : Instruction → ByteArray
  | .pushLiteral value => (ByteArray.empty.push 0) ++ canonicalValue value
  | .pushQuote code captures consumed =>
      (ByteArray.empty.push 1) ++ canonicalQuotation code captures consumed
  | .pushCapture index => (ByteArray.empty.push 2) ++ putUnsigned index
  | .dup => ByteArray.empty.push 3
  | .drop => ByteArray.empty.push 4
  | .swap => ByteArray.empty.push 5
  | .call => ByteArray.empty.push 6
  | .dip => ByteArray.empty.push 7
  | .compose => ByteArray.empty.push 8
  | .quote => ByteArray.empty.push 9
  | .ifThenElse => ByteArray.empty.push 10
  | .callWord name => (ByteArray.empty.push 11) ++ putString name
  | .prim key => (ByteArray.empty.push 12) ++ putString key.render
  | .pick depth => (ByteArray.empty.push 13) ++ putUnsigned depth
  | .roll depth => (ByteArray.empty.push 14) ++ putUnsigned depth

/-- Quotation code, then the capture count, then the consumed bitmap, then
each capture value. -/
private partial def canonicalQuotation (code : List Instruction) (captures : List Value)
    (consumed : List Bool) : ByteArray :=
  canonicalCaptures captures
    (canonicalCode code ++ putUnsigned captures.length
      ++ captureBitmap consumed captures.length)

private partial def canonicalCaptures (captures : List Value) (out : ByteArray) : ByteArray :=
  match captures with
  | [] => out
  | value :: rest => canonicalCaptures rest (out ++ canonicalValue value)

/-- Value tags follow the declaration order of §2, starting at zero. -/
partial def canonicalValue : Value → ByteArray
  | .int value => (ByteArray.empty.push 0) ++ putUnsigned (zigzag value)
  | .bool value => (ByteArray.empty.push 1).push (if value then 1 else 0)
  | .bytes value => (ByteArray.empty.push 2) ++ putBytes value
  | .quotation code captures consumed =>
      (ByteArray.empty.push 3) ++ canonicalQuotation code captures consumed
  | .primitiveValue tag value =>
      ((ByteArray.empty.push 4) ++ putUnsigned tag) ++ putBytes value
  | .world _ => ByteArray.empty.push 5
  | .data literal => putData (putType (ByteArray.empty.push 6) literal.dataType) literal

end

/-- SHA-256 over a word body's canonical encoding, which is exactly how §7
defines `body_digest`. -/
def bodyDigest (code : List Instruction) : ByteArray :=
  Digest.sha256 (canonicalCode code)

/-- The canonical encoding of a sorted word vector, as §7 defines the input to
`dictionary_digest`. -/
def canonicalDictionary (words : List WordEntry) : ByteArray := Id.run do
  let mut out := putUnsigned words.length
  for word in words do
    out := out ++ putString word.name
    out := out ++ putString word.erasedWordType
    out := out ++ canonicalCode word.code
    out := out ++ bodyDigest word.code
    out := out ++ word.kernelEvidenceDigest
    out := out ++ word.refinementEvidenceDigest
    out := out ++ putUnsigned word.generation
  return out

/-- The version of the image format, of an image as the compiler emits it, and
of the target primitive registry (`GAMMA_VERSION` in the VM). -/
def formatVersion : Nat := 1
def imageVersion : Nat := 1
def registryVersion : Nat := 15

/-- The declarations of an image (§7), sorted by name: how many, then each type's
name and cases, each case's name and fields, and each field's name and type.
Every count comes before what it counts. -/
def canonicalTypes (decls : Firth.Interpreter.Decls) : ByteArray := Id.run do
  let mut out := putUnsigned decls.length
  for decl in decls.sorted do
    out := out ++ putString decl.name ++ putUnsigned decl.cases.length
    for case in decl.cases do
      out := out ++ putString case.name ++ putUnsigned case.fields.length
      for (name, type) in case.fields do
        out := putType (out ++ putString name) type
  return out

/-- An image file, as `encode_image` in the VM writes it (§7): the versions,
the declared types, the words sorted by name with their count, and the digests of the dictionary
and of the image, which covers the types too. The VM's decoder checks every part of it. -/
def encodeImage (words : List WordEntry) (decls : Firth.Interpreter.Decls := []) : ByteArray :=
  let head := putUnsigned formatVersion ++ putUnsigned imageVersion ++ putUnsigned registryVersion ++
    canonicalTypes decls
  -- Target names are ASCII (`Lowering.mangle`), so this is the order of their bytes.
  let dictionary := canonicalDictionary (words.mergeSort fun left right => left.name ≤ right.name)
  let dictionaryDigest := Digest.sha256 dictionary
  head ++ dictionary ++ dictionaryDigest ++ Digest.sha256 (head ++ dictionaryDigest)

/-- The largest image the VM loads, in bytes (`MAX_BYTES`). -/
def maxImageBytes : Nat := 1024 * 1024

/-- The first bound a whole image breaks, or `none`: the VM loads at most
`maxInstructions` words, and at most `maxImageBytes` bytes. The bounds of each
word's own code are `boundViolation`'s. A program that uses its generic words
at many types can pass either. -/
def imageViolation (words : List WordEntry) (decls : Firth.Interpreter.Decls := []) : Option String :=
  if words.length > maxInstructions then
    some s!"the program has {words.length} words once compiled, and an image holds at most {maxInstructions}"
  else
    let size := (encodeImage words decls).size
    if size > maxImageBytes then
      some s!"the program's image is {size} bytes, and the VM loads at most {maxImageBytes}"
    else none

end Firth.Compiler.Target
