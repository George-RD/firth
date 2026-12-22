import Firth.Interpreter

/-!
The primitives of `Γ`, by key.

`standardGamma` is the one registry: the reference runner executes under it,
every recorded contract is stated under it, the elaborator reads signatures
from it and the Lean target semantics runs the same functions. Its integers
are the VM's (`dec.int64-arithmetic`): a primitive whose result would leave
the signed 64-bit range faults, as the VM traps.

A primitive is one of two shapes. A data primitive (`DataPrim`) is a function
on data values. An I/O primitive (`IoPrim`) is a function on the state of a
`World` and data values; the `World` lies under its arguments and comes back
under its results. Neither shape can touch a quotation or make, copy or
discard a `World`, so what a theorem needs of a primitive is a fact about
data, and the theorems of `Firth/PrimitiveSafety.lean` and
`Firth/Linearity.lean` are proved once for each shape.

A primitive costs one kernel step whatever the size of its operands
(`todo.bulk-primitive-cost`).
-/

namespace Firth.Interpreter

export Firth.World (bytesLt)

/-! ## The two shapes -/

/-- A primitive over data. Types, arguments and results are top first. `eval`
gives nothing where the primitive faults, and also on arguments that are not
of the input types. -/
structure DataPrim where
  inputs : List DataType
  outputs : List DataType
  eval : List Literal → Option (List Literal)
  faults : Bool := false

/-- An I/O primitive. The data arguments and results are top first, above the
`World`, whose state `eval` takes and gives back. -/
structure IoPrim where
  inputs : List DataType
  outputs : List DataType
  eval : Firth.World.State → List Literal → Option (Firth.World.State × List Literal)
  faults : Bool := false

/-- The type of a data value on the stack: data is always `many`. -/
def DataType.value (type : DataType) : ValueType := .base (.data type) .many

/-- The stack values as data, or nothing if one is a quotation or a `World`. -/
def literals? : List Value → Option (List Literal)
  | [] => some []
  | .literal literal :: values =>
      match literals? values with
      | some literals => some (literal :: literals)
      | none => none
  | _ :: _ => none

/-- Data above one `World`, as an I/O primitive takes its arguments. -/
def literalsOnWorld? : List Value → Option (List Literal × Firth.World.State)
  | [.world state] => some ([], state)
  | .literal literal :: values =>
      match literalsOnWorld? values with
      | some (literals, state) => some (literal :: literals, state)
      | none => none
  | _ => none

def DataPrim.toSpec (primitive : DataPrim) : PrimitiveSpec where
  inputs := primitive.inputs.map DataType.value
  outputs := primitive.outputs.map DataType.value
  run arguments :=
    match literals? arguments with
    | some literals => (primitive.eval literals).map (·.map .literal)
    | none => none
  faults := primitive.faults

def IoPrim.toSpec (primitive : IoPrim) : PrimitiveSpec where
  inputs := primitive.inputs.map DataType.value ++ [.base .world .linear]
  outputs := primitive.outputs.map DataType.value ++ [.base .world .linear]
  run arguments :=
    match literalsOnWorld? arguments with
    | some (literals, state) =>
        (primitive.eval state literals).map fun (state, results) =>
          results.map .literal ++ [.world state]
    | none => none
  faults := primitive.faults

/-! ## Integers and booleans -/

/-- An integer result, or a fault when it leaves the signed 64-bit range. -/
def checkedInt (value : Int) : Option Int := if InInt64 value then some value else none

/-- `left right prim op`. Division is Euclidean, Lean's `Int./` and `Int.%`:
`left = right * q + r` with `0 ≤ r < |right|`. A zero divisor faults; neither
returns Lean's default. The only quotient past `i64` is `-2^63 div -1`, and a
remainder never is: it lies between 0 and its divisor. -/
def IntOp.eval : IntOp → Int → Int → Option Int
  | .add, left, right => checkedInt (left + right)
  | .sub, left, right => checkedInt (left - right)
  | .mul, left, right => checkedInt (left * right)
  | .div, left, right => if right = 0 then none else checkedInt (left / right)
  | .mod, left, right => if right = 0 then none else some (left % right)

/-- `left right prim op`: whether `left` is less than `right`, and so on. -/
def CmpOp.eval : CmpOp → Int → Int → Bool
  | .lt, left, right => decide (left < right)
  | .le, left, right => decide (left ≤ right)
  | .gt, left, right => decide (right < left)
  | .ge, left, right => decide (right ≤ left)

def intPrim (op : IntOp) : DataPrim where
  inputs := [.int, .int]
  outputs := [.int]
  eval
    | [.int right, .int left] => (op.eval left right).map fun value => [.int value]
    | _ => none
  faults := true

def cmpPrim (op : CmpOp) : DataPrim where
  inputs := [.int, .int]
  outputs := [.bool]
  eval
    | [.int right, .int left] => some [.bool (op.eval left right)]
    | _ => none

def boolPrim : BoolOp → DataPrim
  | .and =>
      { inputs := [.bool, .bool], outputs := [.bool],
        eval := fun
          | [.bool right, .bool left] => some [.bool (left && right)]
          | _ => none }
  | .or =>
      { inputs := [.bool, .bool], outputs := [.bool],
        eval := fun
          | [.bool right, .bool left] => some [.bool (left || right)]
          | _ => none }
  | .not =>
      { inputs := [.bool], outputs := [.bool],
        eval := fun
          | [.bool value] => some [.bool (!value)]
          | _ => none }

/-! ## Sequences -/

/-- The element at a signed index. A negative index, like one past the end,
has no element. -/
def elementAt? {α : Type} (values : List α) : Int → Option α
  | .ofNat index => values[index]?
  | .negSucc _ => none

/-- The list with the element at a signed index replaced. A negative index,
like one past the end, has no element to replace. -/
def replaceAt? {α : Type} (values : List α) : Int → α → Option (List α)
  | .ofNat index, value => if index < values.length then some (values.set index value) else none
  | .negSucc _, _ => none

/-- The elements from `start` up to but not including `stop`, when
`0 ≤ start ≤ stop ≤ length`; otherwise nothing. -/
def sliceAt? {α : Type} (values : List α) (start stop : Int) : Option (List α) :=
  if 0 ≤ start ∧ start ≤ stop ∧ stop ≤ values.length then
    some ((values.drop start.toNat).take (stop.toNat - start.toNat))
  else none

/-- A length as an `Int`, faulting at 2^63 or more. No value the VM can hold is
that long, so this is a fault in principle only. -/
def lengthOf {α : Type} (values : List α) : Option (List Literal) :=
  (checkedInt values.length).map fun length => [.int length]

/-- The operations on a `Seq Int`. `at` and `set` fault on an index that is
negative or past the end; they never return a default and never grow the
sequence. -/
def intSeqPrim : SeqOp → Option DataPrim
  | .empty => some
      { inputs := [], outputs := [.seq .int],
        eval := fun
          | [] => some [.intSeq []]
          | _ => none }
  | .len => some
      { inputs := [.seq .int], outputs := [.int], faults := true,
        eval := fun
          | [.intSeq values] => lengthOf values
          | _ => none }
  | .at => some
      { inputs := [.int, .seq .int], outputs := [.int], faults := true,
        eval := fun
          | [.int index, .intSeq values] =>
              (elementAt? values index).map fun value => [.int value]
          | _ => none }
  | .push => some
      { inputs := [.int, .seq .int], outputs := [.seq .int],
        eval := fun
          | [.int value, .intSeq values] => some [.intSeq (values ++ [value])]
          | _ => none }
  | .set => some
      { inputs := [.int, .int, .seq .int], outputs := [.seq .int], faults := true,
        eval := fun
          | [.int value, .int index, .intSeq values] =>
              (replaceAt? values index value).map fun values => [.intSeq values]
          | _ => none }
  | .slice | .concat => none

/-- The operations on a `Seq Bool`, as those on a `Seq Int`. -/
def boolSeqPrim : SeqOp → Option DataPrim
  | .empty => some
      { inputs := [], outputs := [.seq .bool],
        eval := fun
          | [] => some [.boolSeq []]
          | _ => none }
  | .len => some
      { inputs := [.seq .bool], outputs := [.int], faults := true,
        eval := fun
          | [.boolSeq values] => lengthOf values
          | _ => none }
  | .at => some
      { inputs := [.int, .seq .bool], outputs := [.bool], faults := true,
        eval := fun
          | [.int index, .boolSeq values] =>
              (elementAt? values index).map fun value => [.bool value]
          | _ => none }
  | .push => some
      { inputs := [.bool, .seq .bool], outputs := [.seq .bool],
        eval := fun
          | [.bool value, .boolSeq values] => some [.boolSeq (values ++ [value])]
          | _ => none }
  | .set => some
      { inputs := [.bool, .int, .seq .bool], outputs := [.seq .bool], faults := true,
        eval := fun
          | [.bool value, .int index, .boolSeq values] =>
              (replaceAt? values index value).map fun values => [.boolSeq values]
          | _ => none }
  | .slice | .concat => none

/-! ## Text

A text is a sequence of bytes. The text primitives work on bytes, never on
characters. -/

/-- The byte an integer names, if it is from 0 to 255. -/
def byteOfInt? (value : Int) : Option UInt8 :=
  if 0 ≤ value ∧ value < 256 then some (UInt8.ofNat value.toNat) else none

/-- Every element as a byte, or nothing if one is outside 0 to 255. -/
def bytesOfInts? : List Int → Option (List UInt8)
  | [] => some []
  | value :: values =>
      match byteOfInt? value, bytesOfInts? values with
      | some byte, some bytes => some (byte :: bytes)
      | _, _ => none

def textPrim : TextOp → DataPrim
  /- `t prim text.len`: the number of bytes in `t`. -/
  | .len =>
      { inputs := [.text], outputs := [.int], faults := true,
        eval := fun
          | [.text bytes] => lengthOf bytes
          | _ => none }
  /- `t i prim text.at`: the byte at index `i`, as an `Int` from 0 to 255. It
  faults on an index that is negative or past the end. -/
  | .at =>
      { inputs := [.int, .text], outputs := [.int], faults := true,
        eval := fun
          | [.int index, .text bytes] =>
              (elementAt? bytes index).map fun byte => [.int byte.toNat]
          | _ => none }
  /- `t start stop prim text.slice`: the bytes of `t` from `start` up to but
  not including `stop`. It faults unless `0 ≤ start ≤ stop ≤ length`. -/
  | .slice =>
      { inputs := [.int, .int, .text], outputs := [.text], faults := true,
        eval := fun
          | [.int stop, .int start, .text bytes] =>
              (sliceAt? bytes start stop).map fun bytes => [.text bytes]
          | _ => none }
  /- `a b prim text.concat`: the bytes of `a` followed by those of `b`. -/
  | .concat =>
      { inputs := [.text, .text], outputs := [.text],
        eval := fun
          | [.text right, .text left] => some [.text (left ++ right)]
          | _ => none }
  /- `a b prim text.lt`: whether `a` comes before `b` in bytewise
  lexicographic order. -/
  | .lt =>
      { inputs := [.text, .text], outputs := [.bool],
        eval := fun
          | [.text right, .text left] => some [.bool (bytesLt left right)]
          | _ => none }
  /- `t prim text.to-bytes`: the bytes of `t` as a `Seq Int`, each from 0 to
  255. -/
  | .toBytes =>
      { inputs := [.text], outputs := [.seq .int],
        eval := fun
          | [.text bytes] => some [.intSeq (bytes.map fun byte => (byte.toNat : Int))]
          | _ => none }
  /- `s prim text.from-bytes`: the text whose bytes are the elements of `s`.
  It faults if an element is outside 0 to 255. -/
  | .fromBytes =>
      { inputs := [.seq .int], outputs := [.text], faults := true,
        eval := fun
          | [.intSeq values] => (bytesOfInts? values).map fun bytes => [.text bytes]
          | _ => none }

/-! ## Equality -/

/-- Equality at the two types whose values `Γ` can compare: integers, and
texts by their bytes. -/
def eqPrim : DataType → Option DataPrim
  | .int => some
      { inputs := [.int, .int], outputs := [.bool],
        eval := fun
          | [.int right, .int left] => some [.bool (decide (left = right))]
          | _ => none }
  | .text => some
      { inputs := [.text, .text], outputs := [.bool],
        eval := fun
          | [.text right, .text left] => some [.bool (decide (left = right))]
          | _ => none }
  | _ => none

/-! ## The outside world

The I/O primitives (`dec.real-software-direction` section 4). Each gives the
state back as `Firth.World` changes it. A result that can fail has a `Bool` on
top that says whether it worked. -/

def ioPrim : IoOp → IoPrim
  /- `w prim io.read-line`: the next line of standard input with its `\n`, and
  whether there was one. At the end of input the line is empty and the flag
  `false`; a last line without a `\n` is still a line. -/
  | .readLine =>
      { inputs := [], outputs := [.bool, .text],
        eval := fun
          | world, [] => some (world.readLine.1, [.bool world.readLine.2.2, .text world.readLine.2.1])
          | _, _ => none }
  /- `w prim io.read-all`: the rest of standard input, empty at its end. -/
  | .readAll =>
      { inputs := [], outputs := [.text],
        eval := fun
          | world, [] => some (world.readAll.1, [.text world.readAll.2])
          | _, _ => none }
  /- `w t prim io.write-out`: write the bytes of `t` to standard output. -/
  | .writeOut =>
      { inputs := [.text], outputs := [],
        eval := fun
          | world, [.text text] => some (world.writeOut text, [])
          | _, _ => none }
  /- `w t prim io.write-err`: write the bytes of `t` to standard error. -/
  | .writeErr =>
      { inputs := [.text], outputs := [],
        eval := fun
          | world, [.text text] => some (world.writeErr text, [])
          | _, _ => none }
  /- `w prim io.arg-count`: the number of arguments. It faults at 2^63 or
  more, which no host can pass. -/
  | .argCount =>
      { inputs := [], outputs := [.int], faults := true,
        eval := fun
          | world, [] => world.argCount.map fun count => (world, [.int count])
          | _, _ => none }
  /- `w i prim io.arg`: the argument at index `i` from 0, and whether there is
  one. -/
  | .arg =>
      { inputs := [.int], outputs := [.bool, .text],
        eval := fun
          | world, [.int index] =>
              some (world, [.bool (world.arg index).2, .text (world.arg index).1])
          | _, _ => none }
  /- `w name prim io.read-file`: the contents of a file, and whether it could
  be read. -/
  | .readFile =>
      { inputs := [.text], outputs := [.bool, .text],
        eval := fun
          | world, [.text name] =>
              some (world, [.bool (world.readFile name).2, .text (world.readFile name).1])
          | _, _ => none }
  /- `w name contents prim io.write-file`: replace the whole contents of a
  file, and whether that worked. A write that failed changed nothing. -/
  | .writeFile =>
      { inputs := [.text, .text], outputs := [.bool],
        eval := fun
          | world, [.text contents, .text name] =>
              some ((world.writeFile name contents).1, [.bool (world.writeFile name contents).2])
          | _, _ => none }

/-! ## The registry -/

/-- The data primitives of `Γ`, by key. -/
def dataPrim : PrimKey → Option DataPrim
  | .int op => some (intPrim op)
  | .cmp op => some (cmpPrim op)
  | .bool op => some (boolPrim op)
  | .eq type => eqPrim type
  | .seq op .int => intSeqPrim op
  | .seq op .bool => boolSeqPrim op
  | .text op => some (textPrim op)
  | _ => none

def standardPrimitive : PrimKey → Option PrimitiveSpec
  | .io op => some (ioPrim op).toSpec
  | key => (dataPrim key).map DataPrim.toSpec

/-- The reference `Γ`. -/
def standardGamma : Gamma where
  literalType literal := some (.data literal.dataType)
  primitive := standardPrimitive

/-! ## Source names -/

/-- The source name of each primitive a program can write. The elaborator,
the compiler and the reference runner all read this one table. The I/O
primitives have no source name yet (`todo.world-io`). -/
def surfacePrimitives : List (String × Prim) :=
  [("+", .int .add), ("-", .int .sub), ("*", .int .mul), ("<", .cmp .lt), ("=", .eq .int),
   ("<=", .cmp .le), (">", .cmp .gt), (">=", .cmp .ge),
   ("div", .int .div), ("mod", .int .mod),
   ("and", .bool .and), ("or", .bool .or), ("not", .bool .not),
   ("seq-int.empty", .seq .empty .int), ("seq-int.len", .seq .len .int),
   ("seq-int.at", .seq .at .int), ("seq-int.push", .seq .push .int),
   ("seq-int.set", .seq .set .int),
   ("seq-bool.empty", .seq .empty .bool), ("seq-bool.len", .seq .len .bool),
   ("seq-bool.at", .seq .at .bool), ("seq-bool.push", .seq .push .bool),
   ("seq-bool.set", .seq .set .bool),
   ("text.len", .text .len), ("text.at", .text .at), ("text.slice", .text .slice),
   ("text.concat", .text .concat), ("text.eq", .eq .text), ("text.lt", .text .lt),
   ("text.to-bytes", .text .toBytes), ("text.from-bytes", .text .fromBytes),
   ("io.read-line", .io .readLine), ("io.read-all", .io .readAll),
   ("io.write-out", .io .writeOut), ("io.write-err", .io .writeErr),
   ("io.arg-count", .io .argCount), ("io.arg", .io .arg),
   ("io.read-file", .io .readFile), ("io.write-file", .io .writeFile)]

/-- The key a source name stands for, or `named` for a name that is not in the
table, which no registry has. -/
def PrimKey.ofSurface (name : String) : PrimKey :=
  match surfacePrimitives.find? (·.1 == name) with
  | some (_, key) => key
  | none => .named name

/-- How source writes a primitive. A key no source name stands for is shown by
its spelling. -/
def PrimKey.surfaceName (key : PrimKey) : String :=
  match surfacePrimitives.find? (·.2 == key) with
  | some (name, _) => name
  | none => key.render

/- Each name and each key is in the table once, and `Γ` has every key. -/
#guard surfacePrimitives.all fun (name, key) =>
  PrimKey.ofSurface name == key && key.surfaceName == name && (standardGamma.primitive key).isSome

end Firth.Interpreter

namespace Firth.Logic

export Firth.Interpreter (InInt64)

/-- The name the recorded contracts give the registry (`src/proofs`). -/
abbrev int64Gamma : Firth.Interpreter.Gamma := Firth.Interpreter.standardGamma

end Firth.Logic
