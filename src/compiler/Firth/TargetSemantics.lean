import compiler.Firth.Target

/-!
The execution semantics of the v0.1 target machine, as a Lean function.

`src/runtime/vm/target-spec.md` §4 and §5 define how an admitted image runs:
administrative frames with continuations, tail transfers, the hosted depth
bound, fuel, the cost table and the trap classes. The Rust VM implements that
text and is trusted but not proved. This file states the same machine as a
deterministic small-step function, so that a theorem can be proved about it
(the compiler simulation in `todo.compiler-vm-agreement-proof`) and the VM can
be tested against it (`lake exe firthTargetRun`).

The machine follows the VM's observable behaviour, including the order in
which it charges, validates and traps:

* An instruction first checks fuel (`fuel-exhausted`, nothing charged), then is
  charged one unit (its registry cost for `PRIM`), then validated. A
  validation failure undoes the charge, as §5 says; a failure after
  validation, such as a primitive fault or the depth bound, keeps it.
* `CALL_WORD` charges one more unit for the word entry, with kernel cost 0, and
  so does nothing else. A nested entry past the depth bound is not charged.
  `PUSH_CAPTURE` and word entries have kernel cost 0, every other charge has
  kernel cost equal to its cost.
* A `CALL`, `IF` or `CALL_WORD` that is the last instruction of a frame which
  owns no linear capture replaces that frame instead of nesting one, keeping
  its continuation (§4 "Tail transfers"). A quotation owning a linear capture
  is never a tail target.
* Entering a frame when 256 frames are live is `resource-fault` with subcode
  `call-depth-exceeded`; a tail transfer enters none.
* A frame entered by `CALL` or `DIP` must have consumed its linear captures
  when it ends; `DIP` then restores the value it protected.
* At the end, a `World` may be left on the stack, which is how a program hands
  it back; any other linear value left is a `resource-fault`.

A `World` here carries the state of the outside (`Firth.World.State`), as in
the reference interpreter, and the I/O primitives apply the same functions of
`Firth/World.lean` to it. In the VM the value is a marker and the state is the
host's. The two forms of the state differ in where it lives, not in what a
program can see, as long as a run has one `World`: nothing here makes one, and
`DUP`, `DROP` and `PICK` refuse to copy or discard one, whatever the program's
type. The reference's `drop` does not refuse, so that a run keeps its `World`
there is a fact about well-typed programs only (`dec.world-primitives`).

Two things the VM does are outside this file, and an image or run that
reaches them is refused or reported as `unsupported` rather than given a
meaning here:

* image admission (decoding, digests, structural bounds). The semantics starts
  from an admitted image, as `execute_report_entry` does after `validate_image`;
* `PUSH_QUOTE` of a quotation owning a linear capture, whose second execution
  the VM refuses by remembering its origin. The compiler never emits one: every
  quotation it lowers has no captures.

A host that fails has no counterpart here: these runs are over a stated
world. Allocation failure, traces, residual frame rendering and image
replacement are host concerns of the VM and are not modelled.

Stacks are top-first, as in the reference interpreter.
-/

namespace Firth.Compiler.TargetSemantics

open Firth.Compiler.Target

/-! ## Ownership -/

mutual
/-- Whether a value is linear: `World`, a primitive value the registry does
not declare `many`, or a quotation owning a linear capture (§2). -/
def linearValue : Value → Bool
  | .quotation _ captures _ => linearValues captures
  | .primitiveValue tag _ => !(tag == seqIntTag || tag == seqBoolTag || tag == textTag)
  | .world _ => true
  | .int _ | .bool _ | .bytes _ => false

def linearValues : List Value → Bool
  | [] => false
  | value :: rest => linearValue value || linearValues rest
end

/-- A capture still owed: linear and not yet moved out by `PUSH_CAPTURE`. -/
def owesCapture : List Value → List Bool → Bool
  | value :: values, consumed :: flags => (linearValue value && !consumed) || owesCapture values flags
  | _, _ => false

/-! ## Sequences

A `Seq Int` is eight little-endian two's-complement bytes per element and a
`Seq Bool` one byte, 0 or 1, per element (§3). The primitives below read the
elements, act on the list and write it back with `seqIntBytes` and
`seqBoolBytes`. On canonical bytes, which are the only ones an admitted image
or a primitive produces, that is the VM's in-place byte arithmetic. -/

/-- The signed value of eight little-endian bytes. -/
def int64OfBytes (bytes : List UInt8) : Int :=
  let word : Nat := bytes.foldr (fun byte acc => byte.toNat + 256 * acc) 0
  if word < 2 ^ 63 then (word : Int) else (word : Int) - 2 ^ 64

/-- The elements of a `Seq Int`, eight bytes at a time. -/
def seqIntElements : List UInt8 → List Int
  | b0 :: b1 :: b2 :: b3 :: b4 :: b5 :: b6 :: b7 :: rest =>
      int64OfBytes [b0, b1, b2, b3, b4, b5, b6, b7] :: seqIntElements rest
  | _ => []

def decodeSeqInt (bytes : ByteArray) : List Int := seqIntElements bytes.data.toList

def decodeSeqBool (bytes : ByteArray) : List Bool := bytes.data.toList.map (· == 1)

/-- The bytes of a `Text`. -/
def decodeText (bytes : ByteArray) : List UInt8 := bytes.data.toList

/-- Canonical sequence and text bytes, as the VM's `canonical_primitive_bytes`.
Any bytes are a canonical text. -/
def canonicalSeq (tag : Nat) (bytes : ByteArray) : Bool :=
  if tag == seqIntTag then bytes.size % 8 == 0
  else if tag == seqBoolTag then bytes.data.toList.all (fun byte => byte == 0 || byte == 1)
  else tag == textTag

/-- A value `PUSH_LITERAL` may carry: a scalar, a canonical sequence or a
text. -/
def isLiteral : Value → Bool
  | .int value => isInt64 value
  | .bool _ | .bytes _ => true
  | .primitiveValue tag bytes => canonicalSeq tag bytes
  | _ => false

/-! ## Primitives

The registry the compiler can target: target Gamma version 12, its pure primitives
and the eight I/O primitives. Each entry lists its operand kinds bottom-first
and acts on the top-first stack. Every primitive costs one unit, the text and
I/O primitives included, whatever number of bytes they move. -/

inductive Kind where
  | int
  | bool
  | intSeq
  | boolSeq
  | text
  | world
  deriving BEq, DecidableEq, Repr

def hasKind : Kind → Value → Bool
  | .int, .int _ => true
  | .bool, .bool _ => true
  | .intSeq, .primitiveValue tag _ => tag == seqIntTag
  | .boolSeq, .primitiveValue tag _ => tag == seqBoolTag
  | .text, .primitiveValue tag _ => tag == textTag
  | .world, .world _ => true
  | _, _ => false

/-- An `i64` result, or a primitive fault. -/
def int64Result (value : Int) (rest : List Value) : Option (List Value) :=
  if isInt64 value then some (.int value :: rest) else none

def intSeqValue (values : List Int) : Value := .primitiveValue seqIntTag (seqIntBytes values)
def boolSeqValue (values : List Bool) : Value := .primitiveValue seqBoolTag (seqBoolBytes values)
def textValue (bytes : List UInt8) : Value := .primitiveValue textTag (textBytes bytes)

/-- The bytes from `start` up to but not including `stop`, or nothing unless
`0 ≤ start ≤ stop ≤ length`. -/
def sliceRange {α : Type} (values : List α) (start stop : Int) : Option (List α) :=
  if start < 0 || stop < start || (values.length : Int) < stop then none
  else some ((values.drop start.toNat).take (stop.toNat - start.toNat))

/-- Bytewise lexicographic order, as the VM's comparison of byte slices: the
first differing byte decides, and a proper prefix comes first. -/
def bytesLess : List UInt8 → List UInt8 → Bool
  | [], [] => false
  | [], _ :: _ => true
  | _ :: _, [] => false
  | left :: lefts, right :: rights =>
      if left.toNat < right.toNat then true
      else if right.toNat < left.toNat then false
      else bytesLess lefts rights

/-- Each integer as a byte, or nothing if one is outside 0 to 255. -/
def bytesOfIntegers : List Int → Option (List UInt8)
  | [] => some []
  | value :: values =>
      if 0 ≤ value && value < 256 then
        (bytesOfIntegers values).map fun bytes => UInt8.ofNat value.toNat :: bytes
      else none

/-- The element at a signed index, or nothing for a negative index or one at
or past the end. -/
def elementAt {α : Type} (values : List α) (index : Int) : Option α :=
  if index < 0 then none else values[index.toNat]?

/-- The list with the element at a signed index replaced, or nothing where
`elementAt` has nothing. -/
def replaceAt {α : Type} (values : List α) (index : Int) (value : α) : Option (List α) :=
  if index < 0 || values.length ≤ index.toNat then none else some (values.set index.toNat value)

/-! Each primitive reads its operands, top first, with one of these shapes;
anything else is a primitive fault. -/

def intOp (f : Int → Int → List Value → Option (List Value)) : List Value → Option (List Value)
  | .int right :: .int left :: rest => f left right rest
  | _ => none

def boolOp (f : Bool → Bool → List Value → Option (List Value)) : List Value → Option (List Value)
  | .bool right :: .bool left :: rest => f left right rest
  | _ => none

def boolOp1 (f : Bool → List Value → Option (List Value)) : List Value → Option (List Value)
  | .bool value :: rest => f value rest
  | _ => none

def seqOp (f : ByteArray → List Value → Option (List Value)) : List Value → Option (List Value)
  | .primitiveValue _ bytes :: rest => f bytes rest
  | _ => none

def seqIntOp (f : ByteArray → Int → List Value → Option (List Value)) :
    List Value → Option (List Value)
  | .int value :: .primitiveValue _ bytes :: rest => f bytes value rest
  | _ => none

def seqBoolOp (f : ByteArray → Bool → List Value → Option (List Value)) :
    List Value → Option (List Value)
  | .bool value :: .primitiveValue _ bytes :: rest => f bytes value rest
  | _ => none

def seqSetIntOp (f : ByteArray → Int → Int → List Value → Option (List Value)) :
    List Value → Option (List Value)
  | .int value :: .int index :: .primitiveValue _ bytes :: rest => f bytes index value rest
  | _ => none

def seqSetBoolOp (f : ByteArray → Int → Bool → List Value → Option (List Value)) :
    List Value → Option (List Value)
  | .bool value :: .int index :: .primitiveValue _ bytes :: rest => f bytes index value rest
  | _ => none

def seqRangeOp (f : ByteArray → Int → Int → List Value → Option (List Value)) :
    List Value → Option (List Value)
  | .int stop :: .int start :: .primitiveValue _ bytes :: rest => f bytes start stop rest
  | _ => none

def seqPairOp (f : ByteArray → ByteArray → List Value → Option (List Value)) :
    List Value → Option (List Value)
  | .primitiveValue _ right :: .primitiveValue _ left :: rest => f left right rest
  | _ => none

/-! The `World` lies under an I/O primitive's arguments. -/

def worldOp (f : Firth.World.State → List Value → Option (List Value)) :
    List Value → Option (List Value)
  | .world world :: rest => f world rest
  | _ => none

def worldIntOp (f : Firth.World.State → Int → List Value → Option (List Value)) :
    List Value → Option (List Value)
  | .int value :: .world world :: rest => f world value rest
  | _ => none

def worldTextOp (f : Firth.World.State → ByteArray → List Value → Option (List Value)) :
    List Value → Option (List Value)
  | .primitiveValue _ bytes :: .world world :: rest => f world bytes rest
  | _ => none

def worldTextPairOp
    (f : Firth.World.State → ByteArray → ByteArray → List Value → Option (List Value)) :
    List Value → Option (List Value)
  | .primitiveValue _ upper :: .primitiveValue _ lower :: .world world :: rest =>
      f world lower upper rest
  | _ => none

/-- One primitive's transition on an already validated stack, or `none` for a
primitive fault. -/
def primitiveDelta : String → List Value → Option (List Value)
  | "addInt" => intOp fun left right rest => int64Result (left + right) rest
  | "subInt" => intOp fun left right rest => int64Result (left - right) rest
  | "mulInt" => intOp fun left right rest => int64Result (left * right) rest
  | "divInt" => intOp fun left right rest =>
      if right = 0 then none else int64Result (left / right) rest
  | "modInt" => intOp fun left right rest =>
      if right = 0 then none else int64Result (left % right) rest
  | "ltInt" => intOp fun left right rest => some (.bool (decide (left < right)) :: rest)
  | "eqInt" => intOp fun left right rest => some (.bool (decide (left = right)) :: rest)
  | "leInt" => intOp fun left right rest => some (.bool (decide (left ≤ right)) :: rest)
  | "gtInt" => intOp fun left right rest => some (.bool (decide (right < left)) :: rest)
  | "geInt" => intOp fun left right rest => some (.bool (decide (right ≤ left)) :: rest)
  | "andBool" => boolOp fun left right rest => some (.bool (left && right) :: rest)
  | "orBool" => boolOp fun left right rest => some (.bool (left || right) :: rest)
  | "notBool" => boolOp1 fun value rest => some (.bool (!value) :: rest)
  | "intSeqEmpty" => fun rest => some (intSeqValue [] :: rest)
  | "intSeqLen" => seqOp fun bytes rest => int64Result (decodeSeqInt bytes).length rest
  | "intSeqAt" => seqIntOp fun bytes index rest =>
      (elementAt (decodeSeqInt bytes) index).map fun value => .int value :: rest
  | "intSeqPush" => seqIntOp fun bytes value rest =>
      some (intSeqValue (decodeSeqInt bytes ++ [value]) :: rest)
  | "intSeqSet" => seqSetIntOp fun bytes index value rest =>
      (replaceAt (decodeSeqInt bytes) index value).map fun values => intSeqValue values :: rest
  | "boolSeqEmpty" => fun rest => some (boolSeqValue [] :: rest)
  | "boolSeqLen" => seqOp fun bytes rest => int64Result (decodeSeqBool bytes).length rest
  | "boolSeqAt" => seqIntOp fun bytes index rest =>
      (elementAt (decodeSeqBool bytes) index).map fun value => .bool value :: rest
  | "boolSeqPush" => seqBoolOp fun bytes value rest =>
      some (boolSeqValue (decodeSeqBool bytes ++ [value]) :: rest)
  | "boolSeqSet" => seqSetBoolOp fun bytes index value rest =>
      (replaceAt (decodeSeqBool bytes) index value).map fun values => boolSeqValue values :: rest
  | "textLen" => seqOp fun bytes rest => int64Result (decodeText bytes).length rest
  | "textAt" => seqIntOp fun bytes index rest =>
      (elementAt (decodeText bytes) index).map fun byte => .int byte.toNat :: rest
  | "textSlice" => seqRangeOp fun bytes start stop rest =>
      (sliceRange (decodeText bytes) start stop).map fun bytes => textValue bytes :: rest
  | "textConcat" => seqPairOp fun left right rest =>
      some (textValue (decodeText left ++ decodeText right) :: rest)
  | "textEq" => seqPairOp fun left right rest =>
      some (.bool (decide (decodeText left = decodeText right)) :: rest)
  | "textLt" => seqPairOp fun left right rest =>
      some (.bool (bytesLess (decodeText left) (decodeText right)) :: rest)
  | "textToBytes" => seqOp fun bytes rest =>
      some (intSeqValue ((decodeText bytes).map fun byte => (byte.toNat : Int)) :: rest)
  | "textFromBytes" => seqOp fun bytes rest =>
      (bytesOfIntegers (decodeSeqInt bytes)).map fun bytes => textValue bytes :: rest
  | "ioReadLine" => worldOp fun world rest =>
      let (world, line, ok) := world.readLine
      some (.bool ok :: textValue line :: .world world :: rest)
  | "ioReadAll" => worldOp fun world rest =>
      let (world, text) := world.readAll
      some (textValue text :: .world world :: rest)
  | "ioWriteOut" => worldTextOp fun world text rest =>
      some (.world (world.writeOut (decodeText text)) :: rest)
  | "ioWriteErr" => worldTextOp fun world text rest =>
      some (.world (world.writeErr (decodeText text)) :: rest)
  | "ioArgCount" => worldOp fun world rest =>
      world.argCount.map fun count => .int count :: .world world :: rest
  | "ioArg" => worldIntOp fun world index rest =>
      let (argument, ok) := world.arg index
      some (.bool ok :: textValue argument :: .world world :: rest)
  | "ioReadFile" => worldTextOp fun world name rest =>
      let (contents, ok) := world.readFile (decodeText name)
      some (.bool ok :: textValue contents :: .world world :: rest)
  | "ioWriteFile" => worldTextPairOp fun world name contents rest =>
      let (world, ok) := world.writeFile (decodeText name) (decodeText contents)
      some (.bool ok :: .world world :: rest)
  | _ => fun _ => none

/-- The operand kinds of each registry primitive, bottom-first. -/
def primitiveInputs : String → Option (List Kind)
  | "addInt" | "subInt" | "mulInt" | "divInt" | "modInt"
  | "ltInt" | "eqInt" | "leInt" | "gtInt" | "geInt" => some [.int, .int]
  | "andBool" | "orBool" => some [.bool, .bool]
  | "notBool" => some [.bool]
  | "intSeqEmpty" | "boolSeqEmpty" => some []
  | "intSeqLen" => some [.intSeq]
  | "intSeqAt" | "intSeqPush" => some [.intSeq, .int]
  | "intSeqSet" => some [.intSeq, .int, .int]
  | "boolSeqLen" => some [.boolSeq]
  | "boolSeqAt" => some [.boolSeq, .int]
  | "boolSeqPush" => some [.boolSeq, .bool]
  | "boolSeqSet" => some [.boolSeq, .int, .bool]
  | "textLen" | "textToBytes" => some [.text]
  | "textAt" => some [.text, .int]
  | "textSlice" => some [.text, .int, .int]
  | "textConcat" | "textEq" | "textLt" => some [.text, .text]
  | "textFromBytes" => some [.intSeq]
  | "ioReadLine" | "ioReadAll" | "ioArgCount" => some [.world]
  | "ioWriteOut" | "ioWriteErr" | "ioReadFile" => some [.world, .text]
  | "ioArg" => some [.world, .int]
  | "ioWriteFile" => some [.world, .text, .text]
  | _ => none

/-- The registry cost of a primitive (`kappa_vm`, §5). -/
def primitiveCost (_name : String) : Nat := 1

/-! ## Machine state -/

/-- What happens when a frame's code ends. `halt` ends the run; `plain`
returns; `checked` first requires the frame's linear captures to have been
consumed (a `CALL`); `dip` does the same and then restores the protected
value. A tail transfer keeps the finished frame's exit. -/
inductive Exit where
  | halt
  | plain
  | checked
  | dip (saved : Value)

/-- An administrative frame: the code still to run, the capture slots it owns,
and whether a transfer from its last instruction may replace it. -/
structure Frame where
  word : String
  code : List Instruction
  captures : List Value
  consumed : List Bool
  exit : Exit
  allowTail : Bool

/-- The cost report of §5: the total, the part the kernel accounts for, and
the counts by kind. -/
structure Cost where
  total : Nat := 0
  kernel : Nat := 0
  instructions : Nat := 0
  wordEntries : Nat := 0
  primitives : Nat := 0
  deriving BEq, DecidableEq, Repr

/-- The machine of §4: the value stack (top first), the live frames
(innermost first), the remaining fuel and the cost so far. -/
structure Machine where
  stack : List Value
  frames : List Frame
  fuel : Nat
  cost : Cost

/-- The trap classes of §4, with `call-depth-exceeded` kept apart from other
resource faults, and `unsupported` for what this file does not model. -/
inductive Trap where
  | malformed
  | unknownWord
  | unknownPrimitive
  | stackFault
  | typeFault
  | resourceFault
  | callDepthExceeded
  | primitiveFault
  | fuelExhausted
  | unsupported
  deriving BEq, DecidableEq, Repr

/-- The stable trap code the VM reports. -/
def Trap.code : Trap → String
  | .malformed => "malformed-instruction"
  | .unknownWord => "unknown-word"
  | .unknownPrimitive => "unknown-primitive"
  | .stackFault => "stack-fault"
  | .typeFault => "type-fault"
  | .resourceFault | .callDepthExceeded => "resource-fault"
  | .primitiveFault => "primitive-fault"
  | .fuelExhausted => "fuel-exhausted"
  | .unsupported => "unsupported"

/-- The VM's stable subcode, empty except for the depth bound. -/
def Trap.subcode : Trap → String
  | .callDepthExceeded => "call-depth-exceeded"
  | _ => ""

/-- The hosted depth bound (`MAX_CALL_DEPTH`). -/
def maxCallDepth : Nat := 256

/-- The result of one step. -/
inductive Step where
  | next (machine : Machine)
  | halted (stack : List Value) (machine : Machine)
  | trapped (trap : Trap) (machine : Machine)

/-! ## One step -/

def isQuotation : Value → Bool
  | .quotation .. => true
  | _ => false

/-- The checks the VM makes before an instruction runs (`validate_before_charge`).
A failure here is not charged. -/
def validate (instruction : Instruction) (stack : List Value) (captures : List Value)
    (consumed : List Bool) : Option Trap :=
  match instruction with
  | .pushLiteral value => if isLiteral value then none else some .malformed
  | .pushQuote _ captured _ => if linearValues captured then some .unsupported else none
  | .pushCapture index =>
      if captures.length ≤ index || consumed.length ≤ index then some .malformed
      else if consumed[index]?.getD false then some .resourceFault else none
  | .dup | .drop =>
      match stack with
      | [] => some .stackFault
      | value :: _ => if linearValue value then some .resourceFault else none
  | .swap => if stack.length < 2 then some .stackFault else none
  | .pick depth =>
      match stack[depth]? with
      | none => some .stackFault
      | some value => if linearValue value then some .resourceFault else none
  | .roll depth => if stack.length ≤ depth then some .stackFault else none
  | .call =>
      match stack with
      | [] => some .stackFault
      | .quotation .. :: _ => none
      | .world _ :: _ => some .resourceFault
      | _ :: _ => some .typeFault
  | .dip =>
      match stack with
      | top :: _ :: _ =>
          match top with
          | .quotation .. => none
          | .world _ => some .resourceFault
          | _ => some .typeFault
      | _ => some .stackFault
  | .compose =>
      match stack with
      | right :: left :: _ => if isQuotation right && isQuotation left then none else some .typeFault
      | _ => some .stackFault
  | .quote => if stack.isEmpty then some .stackFault else none
  | .ifThenElse =>
      match stack with
      | falseBranch :: trueBranch :: condition :: _ =>
          match condition with
          | .bool _ =>
              if isQuotation trueBranch && isQuotation falseBranch then none else some .typeFault
          | _ => some .typeFault
      | _ => some .stackFault
  | .callWord _ => none
  | .prim name =>
      match primitiveInputs name with
      | none => some .unknownPrimitive
      | some kinds =>
          if stack.length < kinds.length then some .stackFault
          else if (List.zipWith hasKind kinds (stack.take kinds.length).reverse).all id then none
          else some .typeFault

/-- The cost of one instruction, charged before it runs. -/
def charge (cost : Cost) (instruction : Instruction) : Cost :=
  match instruction with
  | .prim name =>
      { cost with total := cost.total + primitiveCost name
                  kernel := cost.kernel + primitiveCost name
                  instructions := cost.instructions + 1
                  primitives := cost.primitives + 1 }
  | .pushCapture _ =>
      { cost with total := cost.total + 1, instructions := cost.instructions + 1 }
  | _ =>
      { cost with total := cost.total + 1, kernel := cost.kernel + 1
                  instructions := cost.instructions + 1 }

/-- A word entry: one unit, none of it kernel cost. -/
def chargeEntry (cost : Cost) : Cost :=
  { cost with total := cost.total + 1, wordEntries := cost.wordEntries + 1 }

/-- `PUSH_CAPTURE` rebased by `offset`, for the right half of a composition.
Only the top-level code is rebased: a nested quotation owns its own slots. -/
def rebase (offset : Nat) : List Instruction → List Instruction
  | [] => []
  | .pushCapture index :: rest => .pushCapture (index + offset) :: rebase offset rest
  | instruction :: rest => instruction :: rebase offset rest

/-- The value `depth` places below the top and the stack without it. -/
def rollOut : List Value → Nat → Option (Value × List Value)
  | value :: rest, 0 => some (value, rest)
  | value :: rest, depth + 1 => (rollOut rest depth).map fun (moved, others) => (moved, value :: others)
  | [], _ => none

/-- Ends finished frames, innermost first, until one has code left or none
remain. Fails if a frame entered by `CALL` or `DIP` still owes a capture. -/
def unwind : List Value → List Frame → Except (List Value × List Frame) (List Value × List Frame)
  | stack, [] => .ok (stack, [])
  | stack, frame :: callers =>
      if !frame.code.isEmpty then .ok (stack, frame :: callers)
      else
        match frame.exit with
        | .halt | .plain => unwind stack callers
        | .checked =>
            if owesCapture frame.captures frame.consumed then .error (stack, frame :: callers)
            else unwind stack callers
        | .dip saved =>
            if owesCapture frame.captures frame.consumed then .error (stack, frame :: callers)
            else unwind (saved :: stack) callers

/-- The reported final stack: a `World` stays, and nothing else linear may be
left (§4). -/
def terminalStack : List Value → Option (List Value)
  | [] => some []
  | .world state :: rest => (terminalStack rest).map (.world state :: ·)
  | value :: rest => if linearValue value then none else (terminalStack rest).map (value :: ·)

/-- A frame running a quotation or a word body. -/
def enter (word : String) (code : List Instruction) (captures : List Value)
    (consumed : List Bool) (exit : Exit) : Frame :=
  { word, code, captures, consumed, exit, allowTail := !linearValues captures }

/-- What an instruction did once charged: the next stack, frames and cost, or
a trap with the state it left. An instruction that took operands off the stack
for a frame it is then refused leaves that frame among the trap's frames, so
that a `World` it was to own or restore is not lost (`machineWorlds`). The
frame never ran, and no report shows a trap's frames. -/
inductive Effect where
  | ok (stack : List Value) (frames : List Frame) (cost : Cost)
  | fault (trap : Trap) (stack : List Value) (frames : List Frame) (cost : Cost)

/-- One validated, charged instruction of `frame`, whose remaining code after
it is `rest`. `image` is the admitted dictionary. -/
def exec (image : List WordEntry) (frame : Frame) (callers : List Frame)
    (instruction : Instruction) (rest : List Instruction) (stack : List Value)
    (cost : Cost) : Effect :=
  let here := { frame with code := rest }
  let tail := frame.allowTail && rest.isEmpty
  -- A nested frame, refused past the depth bound. The trap keeps it.
  let nest (stack : List Value) (callee : Frame) (cost : Cost) : Effect :=
    if maxCallDepth ≤ (here :: callers).length then
      .fault .callDepthExceeded stack (callee :: here :: callers) cost
    else .ok stack (callee :: here :: callers) cost
  -- A tail transfer: the callee takes the finished frame's place and exit.
  let replace (stack : List Value) (callee : Frame) (cost : Cost) : Effect :=
    .ok stack ({ callee with exit := frame.exit, allowTail := true } :: callers) cost
  match instruction with
  | .pushLiteral value => .ok (value :: stack) (here :: callers) cost
  | .pushQuote code captured flags =>
      .ok (.quotation code captured flags :: stack) (here :: callers) cost
  | .pushCapture index =>
      let value := frame.captures[index]?.getD (.bytes ByteArray.empty)
      if linearValue value then
        let moved := { here with captures := frame.captures.set index (.bytes ByteArray.empty)
                                 consumed := frame.consumed.set index true }
        .ok (value :: stack) (moved :: callers) cost
      else .ok (value :: stack) (here :: callers) cost
  | .dup =>
      match stack with
      | value :: _ => .ok (value :: stack) (here :: callers) cost
      | [] => .fault .stackFault stack (here :: callers) cost
  | .drop => .ok stack.tail (here :: callers) cost
  | .swap =>
      match stack with
      | top :: second :: others => .ok (second :: top :: others) (here :: callers) cost
      | _ => .fault .stackFault stack (here :: callers) cost
  | .pick depth =>
      match stack[depth]? with
      | some value => .ok (value :: stack) (here :: callers) cost
      | none => .fault .stackFault stack (here :: callers) cost
  | .roll depth =>
      match rollOut stack depth with
      | some (value, others) => .ok (value :: others) (here :: callers) cost
      | none => .fault .stackFault stack (here :: callers) cost
  | .call =>
      match stack with
      | .quotation code captured flags :: others =>
          if tail && !linearValues captured then
            replace others (enter frame.word code captured flags .plain) cost
          else nest others (enter frame.word code captured flags .checked) cost
      | _ => .fault .typeFault stack (here :: callers) cost
  | .dip =>
      match stack with
      | .quotation code captured flags :: saved :: others =>
          nest others (enter frame.word code captured flags (.dip saved)) cost
      | _ => .fault .typeFault stack (here :: callers) cost
  | .compose =>
      match stack with
      | .quotation rightCode rightCaptures rightFlags
          :: .quotation leftCode leftCaptures leftFlags :: others =>
          let composed := Value.quotation
            (leftCode ++ rebase leftCaptures.length rightCode)
            (leftCaptures ++ rightCaptures) (leftFlags ++ rightFlags)
          .ok (composed :: others) (here :: callers) cost
      | _ => .fault .typeFault stack (here :: callers) cost
  | .quote =>
      match stack with
      | value :: others =>
          .ok (.quotation [.pushCapture 0] [value] [false] :: others) (here :: callers) cost
      | [] => .fault .stackFault stack (here :: callers) cost
  | .ifThenElse =>
      match stack with
      | .quotation falseCode falseCaptures falseFlags
          :: .quotation trueCode trueCaptures trueFlags :: .bool condition :: others =>
          if linearValues trueCaptures || linearValues falseCaptures then
            .fault .resourceFault others
              (enter frame.word falseCode falseCaptures falseFlags .plain ::
                enter frame.word trueCode trueCaptures trueFlags .plain :: here :: callers) cost
          else
            let callee := if condition
              then enter frame.word trueCode trueCaptures trueFlags .plain
              else enter frame.word falseCode falseCaptures falseFlags .plain
            if tail then replace others callee cost else nest others callee cost
      | _ => .fault .typeFault stack (here :: callers) cost
  | .callWord name =>
      match image.find? (·.name == name) with
      | none => .fault .unknownWord stack (here :: callers) cost
      | some entry =>
          let callee := enter entry.name entry.code [] [] .plain
          if tail then replace stack callee (chargeEntry cost)
          else if maxCallDepth ≤ (here :: callers).length then
            .fault .callDepthExceeded stack (here :: callers) cost
          else .ok stack (callee :: here :: callers) (chargeEntry cost)
  | .prim name =>
      match primitiveDelta name stack with
      | some result => .ok result (here :: callers) cost
      | none => .fault .primitiveFault stack (here :: callers) cost

/-- One step: end finished frames, then halt, or fetch, check fuel, validate,
charge and run the innermost frame's next instruction. -/
def step (image : List WordEntry) (machine : Machine) : Step :=
  match unwind machine.stack machine.frames with
  | .error (stack, frames) => .trapped .resourceFault { machine with stack, frames }
  | .ok (stack, []) =>
      match terminalStack stack with
      | some final => .halted final { machine with stack, frames := [] }
      | none => .trapped .resourceFault { machine with stack, frames := [] }
  | .ok (stack, frame :: callers) =>
      let state : Machine := { machine with stack, frames := frame :: callers }
      match frame.code with
      | [] => .trapped .unsupported state
      | instruction :: rest =>
          if machine.fuel = 0 then .trapped .fuelExhausted state
          else
            match validate instruction stack frame.captures frame.consumed with
            | some trap => .trapped trap state
            | none =>
                match exec image frame callers instruction rest stack
                    (charge machine.cost instruction) with
                | .ok stack frames cost => .next { stack, frames, fuel := machine.fuel - 1, cost }
                | .fault trap stack frames cost =>
                    .trapped trap { stack, frames, fuel := machine.fuel - 1, cost }

/-! ## Runs -/

/-- How a run ended. `outOfBound` is unreachable from `execute` (see
`execute_within_bound`); it exists only because `run` recurses on a bound. -/
inductive Outcome where
  | halted (stack : List Value) (machine : Machine)
  | trapped (trap : Trap) (machine : Machine)
  | outOfBound (machine : Machine)

/-- At most `bound` steps. -/
def run (image : List WordEntry) : Nat → Machine → Outcome
  | bound, machine =>
      match step image machine with
      | .halted stack final => .halted stack final
      | .trapped trap final => .trapped trap final
      | .next following =>
          match bound with
          | 0 => .outOfBound following
          | bound + 1 => run image bound following

/-- The machine that runs `entry` on `stack` (top first): one root frame with
the `halt` continuation and no entry charge, as `execute_report_entry`. -/
def start (entry : WordEntry) (stack : List Value) (fuel : Nat) : Machine :=
  { stack, frames := [enter entry.name entry.code [] [] .halt], fuel, cost := {} }

/-- Runs the word named `entry` of an admitted image with `fuel` units of
instruction budget. -/
def execute (image : List WordEntry) (entry : String) (stack : List Value) (fuel : Nat) : Outcome :=
  match image.find? (·.name == entry) with
  | none => .trapped .unknownWord { stack, frames := [], fuel, cost := {} }
  | some word => run image fuel (start word stack fuel)

/-! ## The worlds a run left -/

mutual
/-- The state of every `World` a value holds, itself or in a capture. -/
def valueWorlds : Value → List Firth.World.State
  | .world state => [state]
  | .quotation _ captures _ => stackWorlds captures
  | .int _ | .bool _ | .bytes _ | .primitiveValue .. => []

def stackWorlds : List Value → List Firth.World.State
  | [] => []
  | value :: rest => valueWorlds value ++ stackWorlds rest
end

/-- The state of every `World` a frame holds, in a capture or saved by a
`DIP`. -/
def frameWorlds (frame : Frame) : List Firth.World.State :=
  stackWorlds frame.captures ++ match frame.exit with
    | .dip saved => valueWorlds saved
    | .halt | .plain | .checked => []

/-- The state of every `World` a machine still holds: on its stack, in a
frame's captures, or saved by a `DIP`. A run that starts with one `World` and
stops on a trap may hold it in any of the three. A frame the trap refused
counts too (`Effect`). -/
def machineWorlds (machine : Machine) : List Firth.World.State :=
  stackWorlds machine.stack ++ machine.frames.flatMap frameWorlds

/-! ### A trap loses no world -/

mutual
theorem valueWorlds_of_many : ∀ {value : Value}, linearValue value = false → valueWorlds value = []
  | .int _, _ | .bool _, _ | .bytes _, _ | .primitiveValue .., _ => by simp [valueWorlds]
  | .world _, h => by simp [linearValue] at h
  | .quotation _ captures _, h => by
      simp only [linearValue] at h
      simp only [valueWorlds]
      exact stackWorlds_of_many h

theorem stackWorlds_of_many : ∀ {values : List Value}, linearValues values = false →
    stackWorlds values = []
  | [], _ => by simp [stackWorlds]
  | value :: rest, h => by
      simp only [linearValues, Bool.or_eq_false_iff] at h
      simp [stackWorlds, valueWorlds_of_many h.1, stackWorlds_of_many h.2]
end

/-- A frame that ends without a trap has no `World` left in its captures. It
holds of the frames `exec` makes from the images the runner decodes: a frame
with a linear capture has a `checked` or `dip` exit, which traps while the
capture is owed, and `PUSH_CAPTURE` clears the slot it moves. That is an
argument and not a theorem, so it is a premise of `step_trapped_worlds`. -/
def FrameKeeps (frame : Frame) : Prop :=
  frame.code = [] →
    (match frame.exit with
      | .halt | .plain => True
      | .checked | .dip _ => owesCapture frame.captures frame.consumed = false) →
    stackWorlds frame.captures = []

/-- Every `World` of a stack and the frames under it is in another such pair. -/
def KeepsWorlds (stack : List Value) (frames : List Frame) (stack' : List Value)
    (frames' : List Frame) : Prop :=
  ∀ state, state ∈ stackWorlds stack ++ frames.flatMap frameWorlds →
    state ∈ stackWorlds stack' ++ frames'.flatMap frameWorlds

theorem unwind_worlds : ∀ {frames : List Frame} {stack : List Value},
    (∀ frame ∈ frames, FrameKeeps frame) →
      match unwind stack frames with
      | .ok (stack', frames') | .error (stack', frames') => KeepsWorlds stack frames stack' frames'
  | [], stack, _ => by simp [unwind, KeepsWorlds]
  | frame :: callers, stack, keeps => by
      have rest := fun frame h => keeps frame (List.mem_cons_of_mem _ h)
      unfold unwind
      by_cases hcode : frame.code = []
      · have here := keeps frame List.mem_cons_self hcode
        simp only [hcode, List.isEmpty_nil, Bool.not_true, Bool.false_eq_true, if_false]
        cases hexit : frame.exit with
        | halt | plain =>
            have none := here (by simp [hexit])
            have := unwind_worlds (stack := stack) rest
            simpa [KeepsWorlds, frameWorlds, none, hexit] using this
        | checked =>
            cases howes : owesCapture frame.captures frame.consumed with
            | true => simp [KeepsWorlds]
            | false =>
                have none := here (by simp [hexit, howes])
                have := unwind_worlds (stack := stack) rest
                simpa [KeepsWorlds, frameWorlds, none, hexit] using this
        | dip saved =>
            cases howes : owesCapture frame.captures frame.consumed with
            | true => simp [KeepsWorlds]
            | false =>
                have none := here (by simp [hexit, howes])
                have := unwind_worlds (stack := saved :: stack) rest
                simp only [Bool.false_eq_true, if_false]
                split at this <;> intro state h <;>
                  refine this state ?_ <;>
                  simp only [frameWorlds, none, hexit, stackWorlds, List.flatMap_cons,
                    List.nil_append, List.mem_append] at h ⊢ <;> grind
      · have : frame.code.isEmpty = false := by simpa using hcode
        simp [this, KeepsWorlds]

theorem exec_fault_worlds {image : List WordEntry} {frame : Frame} {callers frames : List Frame}
    {instruction : Instruction} {rest : List Instruction} {stack stack' : List Value}
    {cost cost' : Cost} {trap : Trap}
    (h : exec image frame callers instruction rest stack cost = .fault trap stack' frames cost') :
    KeepsWorlds stack (frame :: callers) stack' frames := by
  intro state hstate
  unfold exec at h
  cases instruction <;> simp only at h <;> repeat' split at h
  all_goals first
    | cases h
      done
    | (cases h
       simp only [frameWorlds, enter, stackWorlds, valueWorlds, List.flatMap_cons,
         List.mem_append] at hstate ⊢
       grind [stackWorlds_of_many])

/-- Every `World` the machine held before a step that traps is in the trapped
machine, for a machine whose frames keep theirs (`FrameKeeps`). -/
theorem step_trapped_worlds {image : List WordEntry} {machine trapped : Machine} {trap : Trap}
    (keeps : ∀ frame ∈ machine.frames, FrameKeeps frame)
    (h : step image machine = .trapped trap trapped) :
    ∀ state ∈ machineWorlds machine, state ∈ machineWorlds trapped := by
  have unwound := unwind_worlds (stack := machine.stack) keeps
  unfold step at h
  unfold machineWorlds
  split at h <;> rename_i heq <;> rw [heq] at unwound <;> simp only at unwound
  · cases h
    exact unwound
  · split at h <;> cases h
    exact unwound
  · split at h
    · cases h
      exact unwound
    · split at h
      · cases h
        exact unwound
      · split at h
        · cases h
          exact unwound
        · split at h
          · cases h
          · rename_i hfault
            cases h
            exact fun state hstate => exec_fault_worlds hfault state (unwound state hstate)

/-! ## Fuel bounds every run -/

theorem step_next_fuel {image : List WordEntry} {machine following : Machine}
    (h : step image machine = .next following) : following.fuel + 1 = machine.fuel := by
  unfold step at h
  split at h
  · cases h
  · split at h <;> cases h
  · split at h
    · cases h
    · split at h
      · cases h
      · rename_i hfuel
        split at h
        · cases h
        · split at h
          · cases h
            simp only
            omega
          · cases h

/-- A run given as many steps as it has fuel never stops on the bound: each
step that continues spends one unit of fuel, and a step with no fuel left
halts or traps. -/
theorem run_within_bound {image : List WordEntry} :
    ∀ (bound : Nat) (machine : Machine), machine.fuel ≤ bound →
      ∀ last, run image bound machine ≠ .outOfBound last
  | bound, machine, hfuel, last => by
      unfold run
      split
      · simp
      · simp
      · rename_i following hstep
        have := step_next_fuel hstep
        cases bound with
        | zero => omega
        | succ bound => exact run_within_bound bound following (by omega) last

theorem execute_within_bound {image : List WordEntry} {entry : String} {stack : List Value}
    {fuel : Nat} (last : Machine) : execute image entry stack fuel ≠ .outOfBound last := by
  unfold execute
  split
  · simp
  · exact run_within_bound fuel _ (by simp [start]) last

end Firth.Compiler.TargetSemantics
