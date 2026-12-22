import Firth.PrimitiveSafety

/-!
Every data primitive of `standardGamma` against results written by hand from
the specification (`files/firth-kernel-spec-draft.md` §1), not taken from the
code. The I/O primitives have the same in `FirthWorldTest.lean`. Each case
runs the registered delta on a stack that also has a value beneath the
arguments, which must come back untouched.

At the end, planted bugs: a registry with two arguments the wrong way round,
or one primitive under another's key, fails its cases.
-/

namespace Firth.PrimitivesTest

open Firth.Interpreter

private def int (value : Int) : Value := .literal (.int value)
private def bool (value : Bool) : Value := .literal (.bool value)
private def ints (values : List Int) : Value := .literal (.intSeq values)
private def bools (values : List Bool) : Value := .literal (.boolSeq values)
private def text (bytes : List UInt8) : Value := .literal (.text bytes)

private def max64 : Int := 9223372036854775807
private def min64 : Int := -9223372036854775808

/-- A primitive, its arguments in the order a program pushes them, and its
one result, or `none` for a fault. -/
private structure Case where
  key : Prim
  arguments : List Value
  result : Option Value

private def beneath : Value := .quotation .empty .many

private def Case.holds (test : Case) (gamma : Gamma) : Bool :=
  match gamma.primitive test.key with
  | none => false
  | some specification =>
      specification.delta (test.arguments.reverse ++ [beneath]) ==
        test.result.map fun value => [value, beneath]

private def cases : List Case := [
  ⟨.int .add, [int 7, int 2], some (int 9)⟩,
  ⟨.int .add, [int max64, int 0], some (int max64)⟩,
  ⟨.int .add, [int max64, int 1], none⟩,
  ⟨.int .add, [int min64, int (-1)], none⟩,
  ⟨.int .sub, [int 7, int 2], some (int 5)⟩,
  ⟨.int .sub, [int min64, int 1], none⟩,
  ⟨.int .sub, [int 0, int min64], none⟩,
  ⟨.int .mul, [int 7, int (-2)], some (int (-14))⟩,
  ⟨.int .mul, [int 4294967296, int 2147483648], none⟩,
  -- Euclidean division: `a = b * q + r` with `0 ≤ r < |b|`.
  ⟨.int .div, [int 7, int 2], some (int 3)⟩,
  ⟨.int .mod, [int 7, int 2], some (int 1)⟩,
  ⟨.int .div, [int (-7), int 2], some (int (-4))⟩,
  ⟨.int .mod, [int (-7), int 2], some (int 1)⟩,
  ⟨.int .div, [int 7, int (-2)], some (int (-3))⟩,
  ⟨.int .mod, [int 7, int (-2)], some (int 1)⟩,
  ⟨.int .div, [int (-7), int (-2)], some (int 4)⟩,
  ⟨.int .mod, [int (-7), int (-2)], some (int 1)⟩,
  ⟨.int .div, [int 6, int 3], some (int 2)⟩,
  ⟨.int .mod, [int 6, int 3], some (int 0)⟩,
  ⟨.int .div, [int 7, int 0], none⟩,
  ⟨.int .mod, [int 7, int 0], none⟩,
  ⟨.int .div, [int min64, int (-1)], none⟩,
  ⟨.int .mod, [int min64, int (-1)], some (int 0)⟩,
  ⟨.cmp .lt, [int 1, int 2], some (bool true)⟩,
  ⟨.cmp .lt, [int 2, int 2], some (bool false)⟩,
  ⟨.cmp .lt, [int 3, int 2], some (bool false)⟩,
  ⟨.cmp .le, [int 1, int 2], some (bool true)⟩,
  ⟨.cmp .le, [int 2, int 2], some (bool true)⟩,
  ⟨.cmp .le, [int 3, int 2], some (bool false)⟩,
  ⟨.cmp .gt, [int 1, int 2], some (bool false)⟩,
  ⟨.cmp .gt, [int 2, int 2], some (bool false)⟩,
  ⟨.cmp .gt, [int 3, int 2], some (bool true)⟩,
  ⟨.cmp .ge, [int 1, int 2], some (bool false)⟩,
  ⟨.cmp .ge, [int 2, int 2], some (bool true)⟩,
  ⟨.cmp .ge, [int 3, int 2], some (bool true)⟩,
  ⟨.eq .int, [int 2, int 2], some (bool true)⟩,
  ⟨.eq .int, [int 2, int (-2)], some (bool false)⟩,
  ⟨.bool .and, [bool true, bool true], some (bool true)⟩,
  ⟨.bool .and, [bool true, bool false], some (bool false)⟩,
  ⟨.bool .and, [bool false, bool true], some (bool false)⟩,
  ⟨.bool .and, [bool false, bool false], some (bool false)⟩,
  ⟨.bool .or, [bool true, bool true], some (bool true)⟩,
  ⟨.bool .or, [bool true, bool false], some (bool true)⟩,
  ⟨.bool .or, [bool false, bool true], some (bool true)⟩,
  ⟨.bool .or, [bool false, bool false], some (bool false)⟩,
  ⟨.bool .not, [bool true], some (bool false)⟩,
  ⟨.bool .not, [bool false], some (bool true)⟩,
  ⟨.seq .empty .int, [], some (ints [])⟩,
  ⟨.seq .len .int, [ints [4, 5]], some (int 2)⟩,
  ⟨.seq .at .int, [ints [4, 5], int 1], some (int 5)⟩,
  ⟨.seq .at .int, [ints [4, 5], int 2], none⟩,
  ⟨.seq .at .int, [ints [4, 5], int (-1)], none⟩,
  ⟨.seq .push .int, [ints [4, 5], int 6], some (ints [4, 5, 6])⟩,
  ⟨.seq .set .int, [ints [4, 5, 6], int 0, int 9], some (ints [9, 5, 6])⟩,
  ⟨.seq .set .int, [ints [4, 5, 6], int 3, int 9], none⟩,
  ⟨.seq .set .int, [ints [4, 5, 6], int (-1), int 9], none⟩,
  ⟨.seq .set .int, [ints [], int 0, int 9], none⟩,
  ⟨.seq .empty .bool, [], some (bools [])⟩,
  ⟨.seq .len .bool, [bools [true]], some (int 1)⟩,
  ⟨.seq .at .bool, [bools [true, false], int 1], some (bool false)⟩,
  ⟨.seq .at .bool, [bools [true, false], int 2], none⟩,
  ⟨.seq .at .bool, [bools [true, false], int (-1)], none⟩,
  ⟨.seq .push .bool, [bools [true], bool false], some (bools [true, false])⟩,
  ⟨.seq .set .bool, [bools [true, true], int 1, bool false], some (bools [true, false])⟩,
  ⟨.seq .set .bool, [bools [true, true], int 2, bool false], none⟩,
  ⟨.text .len, [text [104, 195, 169]], some (int 3)⟩,
  ⟨.text .at, [text [104, 195, 169], int 1], some (int 195)⟩,
  ⟨.text .at, [text [104, 195, 169], int 3], none⟩,
  ⟨.text .slice, [text [97, 98, 99], int 1, int 3], some (text [98, 99])⟩,
  ⟨.text .slice, [text [97, 98, 99], int 2, int 1], none⟩,
  ⟨.text .concat, [text [97], text [98, 99]], some (text [97, 98, 99])⟩,
  ⟨.eq .text, [text [97], text [97]], some (bool true)⟩,
  ⟨.eq .text, [text [97], text [97, 98]], some (bool false)⟩,
  ⟨.text .lt, [text [97], text [97, 98]], some (bool true)⟩,
  ⟨.text .lt, [text [128], text [127]], some (bool false)⟩,
  ⟨.text .toBytes, [text [0, 255]], some (ints [0, 255])⟩,
  ⟨.text .fromBytes, [ints [0, 255]], some (text [0, 255])⟩,
  ⟨.text .fromBytes, [ints [256]], none⟩]

/-- The keys whose cases do not all hold. -/
private def failing (gamma : Gamma) : List Prim :=
  (surfacePrimitives.map (·.2)).filter fun key =>
    !(cases.filter (·.key == key)).all (·.holds gamma)

#guard failing standardGamma == []

-- Every primitive a program can name has a case, and every case is of one.
-- Those of the I/O primitives are in `FirthWorldTest.lean`.
#guard surfacePrimitives.all fun (_, key) => (key matches .io _) || cases.any (·.key == key)
#guard cases.all fun test => surfacePrimitives.any (·.2 == test.key)

-- Too few arguments, or one of another type, is no input.
#guard surfacePrimitives.all fun (_, key) => (standardGamma.primitive key).any fun specification =>
  specification.inputs.isEmpty || (specification.delta []).isNone
#guard ((standardGamma.primitive (.int .add)).bind (·.delta [int 1, bool true])).isNone
#guard ((standardGamma.primitive (.seq .len .int)).bind (·.delta [bools [true]])).isNone

/- The grammar has more keys than `Γ`: the families `todo.first-class-data`
still has to give a meaning, and names that are no key. -/
#guard [PrimKey.seq .slice .int, .seq .concat .bool, .seq .at .text, .seq .len (.seq .int),
  .eq .bool, .eq .unit, .eq (.seq .int), .node .make "Request" 0, .node (.get 0) "Request" 0,
  .node (.put 0) "Request" 0, .caseOf "Request", .named "+", .named "int.add"].all
    fun key => (standardGamma.primitive key).isNone

/-! ### Planted bugs -/

/-- `standardGamma` with `key` answered by `found`. -/
private def planted (key : Prim) (found : Option PrimitiveSpec) : Gamma :=
  { standardGamma with
    primitive := fun other => if other = key then found else standardGamma.primitive other }

/-- A primitive that takes its two arguments the wrong way round. -/
private def swapped (key : Prim) : Option PrimitiveSpec :=
  (standardGamma.primitive key).map fun specification =>
    { specification with run := fun arguments => specification.run arguments.reverse }

#guard [PrimKey.int .sub, .int .div, .int .mod, .cmp .lt, .cmp .le, .cmp .gt, .cmp .ge,
  .text .concat, .text .lt].all fun key => failing (planted key (swapped key)) == [key]

-- One operation of a family under the key of another.
#guard failing (planted (.int .div) (standardGamma.primitive (.int .mod))) == [.int .div]
#guard failing (planted (.cmp .ge) (standardGamma.primitive (.cmp .gt))) == [.cmp .ge]
#guard failing (planted (.bool .or) (standardGamma.primitive (.bool .and))) == [.bool .or]

/-! ### Runs -/

private def runs (program : Program) : Option Stack :=
  match run standardGamma emptyDictionary defaultCosts 8 { stack := [], program } with
  | .terminal { stack, program := .empty } _ _ => some stack
  | _ => none

#guard runs (.cons (.lit (.int 7)) .empty) == some [int 7]
#guard runs (.cons (.quotation (.cons (.lit (.int 9)) .empty)) (.cons .call .empty)) ==
  some [int 9]
#guard runs (.cons (.prim (.seq .empty .bool)) (.cons (.lit (.bool true))
  (.cons (.prim (.seq .push .bool)) (.cons (.prim (.seq .len .bool)) .empty)))) == some [int 1]

/- A fault is a stuck configuration at the primitive, not fuel running out. -/
#guard match run standardGamma emptyDictionary defaultCosts 8
    { stack := [], program :=
        .cons (.lit (.int 7)) (.cons (.lit (.int 0)) (.cons (.prim (.int .div)) .empty)) } with
  | .stuck { stack := [.literal (.int 0), .literal (.int 7)], program := .cons (.prim (.int .div)) .empty } _ _ => true
  | _ => false

#print axioms standardGamma_typeSafety
#print axioms standardGamma_faults_iff
#print axioms unflagged_add_not_total
#print axioms unflagged_len_not_total
#print axioms PrimKey.render_of_parse

end Firth.PrimitivesTest
