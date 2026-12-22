import Firth.ProgramLogic

/-!
Regression tests for the program-logic tactics. Each `example` runs under a
heartbeat limit well below the default, and each timed out before the fix it
names. The goal `(1 + (1 + (1 + (1 + …` is the shape `runs_chain` leaves for the step
count of a 33-atom body with a word call inside it.
-/

-- The conditions are unused on purpose: their presence is what is tested.
set_option linter.unusedVariables false

namespace Firth.LogicTest
open Firth.Logic

/- `runs_arith` with an `if` condition in context. Before it cleared Boolean
equations (now done by `runs_clear_nonarith`), `omega` ran out of heartbeats
at `whnf` whenever a Boolean equation was in context, even an unrelated
`b = true`. -/
set_option maxHeartbeats 20000 in
example (c : Nat) (b : Bool) (hCondition : b = true) :
    (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + c))))))))))))))))))))))))))))))))) = 33 + c := by
  runs_arith

set_option maxHeartbeats 20000 in
example (x y : Int) (c : Nat) (hCondition : decide (x < y) = false) :
    (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + c))))))))))))))))))))))))))))))))) = 33 + c := by
  runs_arith

/- `runs_arith` with a list lookup in context, as a chain through
`seq-int.at` has. Before `runs_clear_nonarith` cleared every equation that
is not over `Int` or `Nat`, `omega` ran out of heartbeats at `whnf` here too. -/
set_option maxHeartbeats 20000 in
example (qs : List Int) (i q : Int) (c : Nat) (hq : qs[i.toNat]? = some q) :
    (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + c))))))))))))))))))))))))))))))))) = 33 + c := by
  runs_arith

/- `runs_side` on the same goal. Before it matched assumptions up to
reducible unfolding only, `assumption` ran out of heartbeats comparing the
condition with the sum, before `runs_arith` was tried. -/
set_option maxHeartbeats 20000 in
example (c : Nat) (b : Bool) (hCondition : b = true) :
    (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + (1 + c))))))))))))))))))))))))))))))))) = 33 + c := by
  runs_side

/- `runs_side` still closes an i64 range condition from an identical
assumption, and from bounds by linear arithmetic with a condition in
context. -/
example (x : Int) (h : InInt64 (x + 1)) : InInt64 (x + 1) := by
  runs_side

example (p : Int) (b : Bool) (hCondition : b = true) (h0 : 0 ≤ p)
    (h1 : p < 4611686018427387904) : InInt64 (p + 8) := by
  runs_side

/- Clearing is limited to equations over types other than `Int` and `Nat`: an
integer fact stays and `omega` uses it, including an integer equation. -/
example (x : Int) (b : Bool) (hCondition : b = true) (h : x < 3) : x + 1 ≤ 3 := by
  runs_arith

example (x y : Int) (n : Nat) (qs : List Int) (hq : qs[n]? = some x) (h : x = y + 2)
    (hn : n = 4) : x + n = y + 6 := by
  runs_arith

/- `omega` also reads equations and disequations over `Fin n`, so those stay:
the goals below need `h` itself. -/
example (n c : Nat) (i j : Fin n) (h : i = j) : i.val + c = j.val + c := by
  runs_arith

example (n : Nat) (i j : Fin n) (h : i ≠ j) : i.val ≠ j.val := by
  runs_arith

example (i j : Fin 5) (h : i = j) (h2 : j.val = 3) : i.val = 3 := by
  runs_arith

/- The carriers `omegaEqCarrier` refuses are ones `omega` itself cannot use.
If a Lean upgrade teaches `omega` one of these, `fail_if_success` fails
here, and `omegaEqCarrier` must learn it too. -/
example (i j : UInt8) (h : i = j) : i.toNat = j.toNat := by
  fail_if_success omega
  exact congrArg _ h

example (i j : BitVec 8) (h : i = j) : i.toNat = j.toNat := by
  fail_if_success omega
  exact congrArg _ h

example (i j : Int8) (h : i = j) : i.toInt = j.toInt := by
  fail_if_success omega
  exact congrArg _ h

/- `omega` does not unfold an `abbrev` for `Int` to read an equation over it. -/
abbrev LogicTestQty := Int
example (x y : LogicTestQty) (h : x = y) (hy : (y : Int) = 3) : (x : Int) + 1 = 4 := by
  fail_if_success omega
  rw [show (x : Int) = y from h, hy]; rfl

/- `int64Gamma`, the reference runner's registry, refuses `div` where the VM
traps: a zero divisor, and the one quotient past i64, `-2^63 div -1`. The
unbounded `adapterGamma` refuses only the zero divisor; its `-2^63 div -1` is
2^63. -/
section Division
open Firth.Interpreter Firth.ReferenceRun

private def divAt (left right : Int) : Config :=
  { stack := [.literal (.int right), .literal (.int left)], program := .cons (.prim "div") .empty }

example : step int64Gamma (fun _ => none) defaultCosts (divAt (-9223372036854775808) (-1)) =
    .stuck (divAt (-9223372036854775808) (-1)) := by rfl

example : step adapterGamma (fun _ => none) defaultCosts (divAt (-9223372036854775808) (-1)) =
    .stepped { stack := [.literal (.int 9223372036854775808)], program := .empty } 1 := by rfl

example : step int64Gamma (fun _ => none) defaultCosts (divAt 7 0) = .stuck (divAt 7 0) := by
  rfl

example : step int64Gamma (fun _ => none) defaultCosts (divAt (-7) 2) =
    .stepped { stack := [.literal (.int (-4))], program := .empty } 1 := by rfl

end Division

/- `seq-int.set` and `seq-bool.set` replace one element inside the sequence
and fault outside it: at an index past the end, and at a negative index,
on both registries. -/
section SequenceSet
open Firth.Interpreter Firth.ReferenceRun

private def setAt (values : List Int) (index value : Int) : Config :=
  { stack := [.literal (.int value), .literal (.int index), .literal (.intSeq values)]
    program := .cons (.prim "seq-int.set") .empty }

example : step int64Gamma (fun _ => none) defaultCosts (setAt [4, 5, 6] 1 9) =
    .stepped { stack := [.literal (.intSeq [4, 9, 6])], program := .empty } 1 := by rfl

example : step adapterGamma (fun _ => none) defaultCosts (setAt [4, 5, 6] 2 (-1)) =
    .stepped { stack := [.literal (.intSeq [4, 5, -1])], program := .empty } 1 := by rfl

example : step int64Gamma (fun _ => none) defaultCosts (setAt [4, 5, 6] 3 9) =
    .stuck (setAt [4, 5, 6] 3 9) := by rfl

example : step adapterGamma (fun _ => none) defaultCosts (setAt [4, 5, 6] (-1) 9) =
    .stuck (setAt [4, 5, 6] (-1) 9) := by rfl

example : step adapterGamma (fun _ => none) defaultCosts (setAt [] 0 9) =
    .stuck (setAt [] 0 9) := by rfl

example : step int64Gamma (fun _ => none) defaultCosts
    { stack := [.literal (.bool false), .literal (.int 0), .literal (.boolSeq [true, true])]
      program := .cons (.prim "seq-bool.set") .empty } =
    .stepped { stack := [.literal (.boolSeq [false, true])], program := .empty } 1 := by rfl

/- The program-logic rule, for any sequence and in-bounds index, under the
VM-matching registry. -/
example (values : List Int) (index value : Int) (tail : Stack)
    (hIndex : 0 ≤ index) (hBound : index.toNat < values.length) :
    Runs int64Gamma (fun _ => none) defaultCosts
      (.cons (.prim "seq-int.set") .empty)
      (.literal (.int value) :: .literal (.int index) :: .literal (.intSeq values) :: tail)
      (.literal (.intSeq (values.set index.toNat value)) :: tail) 1
      (defaultCosts.primitive "seq-int.set") :=
  runs_intSeq_set tail hIndex hBound

end SequenceSet

/- The text primitives against results written by hand from their meaning.
`héllo` is the six bytes 104 195 169 108 108 111 in UTF-8 (`é` is 195 169).
Each primitive is run under both registries, and each fault is a stuck
configuration at the primitive, never a default value. -/
section Text
open Firth.Interpreter Firth.ReferenceRun

private def hello : List UInt8 := [104, 195, 169, 108, 108, 111]

private def textOp (name : String) (stack : Stack) : Config :=
  { stack := stack, program := .cons (.prim name) .empty }

private def gives (name : String) (stack result : Stack) : Prop :=
  step int64Gamma (fun _ => none) defaultCosts (textOp name stack) =
      .stepped { stack := result, program := .empty } 1 ∧
    step adapterGamma (fun _ => none) defaultCosts (textOp name stack) =
      .stepped { stack := result, program := .empty } 1

private def faults (name : String) (stack : Stack) : Prop :=
  step int64Gamma (fun _ => none) defaultCosts (textOp name stack) = .stuck (textOp name stack) ∧
    step adapterGamma (fun _ => none) defaultCosts (textOp name stack) = .stuck (textOp name stack)

private def t (bytes : List UInt8) : Value := .literal (.text bytes)
private def i (value : Int) : Value := .literal (.int value)
private def b (value : Bool) : Value := .literal (.bool value)

example : gives "text.len" [t hello] [i 6] := ⟨rfl, rfl⟩
example : gives "text.len" [t []] [i 0] := ⟨rfl, rfl⟩

example : gives "text.at" [i 0, t hello] [i 104] := ⟨rfl, rfl⟩
example : gives "text.at" [i 1, t hello] [i 195] := ⟨rfl, rfl⟩
example : gives "text.at" [i 5, t hello] [i 111] := ⟨rfl, rfl⟩
example : faults "text.at" [i 6, t hello] := ⟨rfl, rfl⟩
example : faults "text.at" [i (-1), t hello] := ⟨rfl, rfl⟩
example : faults "text.at" [i 0, t []] := ⟨rfl, rfl⟩

example : gives "text.slice" [i 3, i 1, t hello] [t [195, 169]] := ⟨rfl, rfl⟩
example : gives "text.slice" [i 6, i 0, t hello] [t hello] := ⟨rfl, rfl⟩
example : gives "text.slice" [i 2, i 2, t hello] [t []] := ⟨rfl, rfl⟩
example : gives "text.slice" [i 6, i 6, t hello] [t []] := ⟨rfl, rfl⟩
example : faults "text.slice" [i 1, i 2, t hello] := ⟨rfl, rfl⟩
example : faults "text.slice" [i 7, i 0, t hello] := ⟨rfl, rfl⟩
example : faults "text.slice" [i 2, i (-1), t hello] := ⟨rfl, rfl⟩
example : faults "text.slice" [i 7, i 7, t hello] := ⟨rfl, rfl⟩

example : gives "text.concat" [t [98, 99], t [97]] [t [97, 98, 99]] := ⟨rfl, rfl⟩
example : gives "text.concat" [t [], t [97]] [t [97]] := ⟨rfl, rfl⟩

example : gives "text.eq" [t [97, 98], t [97, 98]] [b true] := ⟨rfl, rfl⟩
example : gives "text.eq" [t [97, 98], t [97]] [b false] := ⟨rfl, rfl⟩
example : gives "text.eq" [t [], t []] [b true] := ⟨rfl, rfl⟩

-- `a b prim text.lt` asks whether `a` comes first: the stack is `b` on top.
example : gives "text.lt" [t [97, 98], t [97]] [b true] := ⟨rfl, rfl⟩
example : gives "text.lt" [t [97], t [97, 98]] [b false] := ⟨rfl, rfl⟩
example : gives "text.lt" [t [97], t [97]] [b false] := ⟨rfl, rfl⟩
example : gives "text.lt" [t [128], t [127]] [b true] := ⟨rfl, rfl⟩
example : gives "text.lt" [t [100], t [200]] [b false] := ⟨rfl, rfl⟩
example : gives "text.lt" [t [97, 255], t [98]] [b false] := ⟨rfl, rfl⟩
example : gives "text.lt" [t [0], t []] [b true] := ⟨rfl, rfl⟩
example : gives "text.lt" [t [], t []] [b false] := ⟨rfl, rfl⟩

example : gives "text.to-bytes" [t [0, 104, 255]] [.literal (.intSeq [0, 104, 255])] :=
  ⟨rfl, rfl⟩
example : gives "text.from-bytes" [.literal (.intSeq [104, 105])] [t [104, 105]] := ⟨rfl, rfl⟩
example : gives "text.from-bytes" [.literal (.intSeq [])] [t []] := ⟨rfl, rfl⟩
example : gives "text.from-bytes" [.literal (.intSeq [0, 255])] [t [0, 255]] := ⟨rfl, rfl⟩
example : faults "text.from-bytes" [.literal (.intSeq [104, 256])] := ⟨rfl, rfl⟩
example : faults "text.from-bytes" [.literal (.intSeq [-1])] := ⟨rfl, rfl⟩

-- A text operand of the wrong kind is refused, not coerced.
example : faults "text.len" [.literal (.intSeq [104])] := ⟨rfl, rfl⟩
example : faults "text.concat" [t [97], i 1] := ⟨rfl, rfl⟩

/- Planted bugs. Each mutant below is a plausible wrong definition, and each
is shown to disagree with an expectation stated above, so those expectations
would reject it: a slice that starts one byte early (bytes 1 to 3 of `héllo`
must be `[195, 169]`, and 0 to 6 must not fault), an order that compares
bytes as signed values (128 must come after 127, which `text.lt [t [128],
t [127]]` above checks), and a conversion that wraps an out-of-range byte
instead of faulting (256 must fault). -/
private def sliceOneEarly : Stack → Option Stack
  | .literal (.int stop) :: .literal (.int start) :: .literal (.text bytes) :: rest =>
      (sliceAt? bytes (start - 1) stop).map fun bytes => .literal (.text bytes) :: rest
  | _ => none

private def signedLt : List UInt8 → List UInt8 → Bool
  | [], [] => false
  | [], _ :: _ => true
  | _ :: _, [] => false
  | left :: lefts, right :: rights =>
      let signed (byte : UInt8) : Int := if byte.toNat < 128 then byte.toNat else byte.toNat - 256
      if signed left < signed right then true
      else if signed right < signed left then false
      else signedLt lefts rights

private def wrappingFromBytes : Stack → Option Stack
  | .literal (.intSeq values) :: rest =>
      some (.literal (.text (values.map fun value => UInt8.ofNat (value % 256).toNat)) :: rest)
  | _ => none

example : sliceOneEarly [i 3, i 1, t hello] = some [t [104, 195, 169]] := rfl
example : [t [104, 195, 169]] ≠ [t [195, 169]] := by simp [t]
example : sliceOneEarly [i 6, i 0, t hello] = none := rfl
example : signedLt [127] [128] = false := rfl
example : wrappingFromBytes [.literal (.intSeq [104, 256])] = some [t [104, 0]] := rfl

/- `runs_atom` steps through a checked `text.len`, leaving its `InInt64`
side goal, that the length is in the i64 range, to `simp`. -/
example : Runs int64Gamma (fun _ => none) defaultCosts
    (.cons (.lit (.text [104, 105])) (.cons (.prim "text.len") .empty)) []
    [.literal (.int (([104, 105] : List UInt8).length : Int))] (1 + (1 + 0))
    (defaultCosts.atom (.lit (.text [104, 105])) + (defaultCosts.primitive "text.len" + 0)) := by
  repeat' runs_atom
  all_goals simp [InInt64]

/- `text.len` is the one text primitive `int64Gamma` checks. -/
example : int64Gamma.primitive "text.len" = some
    { input := .snoc (.row "ρ") (.base .text .many), output := .snoc (.row "ρ") (.base .int .many),
      delta := checkedTextLenDelta, faults := true } := by
  simp [int64Gamma, adapterGamma, kernelPrimitive, surfacePrimitives, defaultGamma, int64Delta,
    Int64Checked]

end Text

/- Overflow and the sequence lengths, against results written by hand from
`dec.int64-arithmetic`: under `int64Gamma`, the reference runner's registry,
`+`, `-` and `*` fault on a result outside i64, and `seq-int.len` and
`seq-bool.len` fault on a sequence of 2^63 elements, whose length is not an
i64, where the VM traps; `adapterGamma` computes on unbounded integers. -/
section Int64
open Firth.Interpreter Firth.ReferenceRun

private def binary (name : String) (left right : Int) : Config :=
  { stack := [.literal (.int right), .literal (.int left)], program := .cons (.prim name) .empty }

example : step int64Gamma (fun _ => none) defaultCosts (binary "+" 9223372036854775807 1) =
    .stuck (binary "+" 9223372036854775807 1) := by rfl
example : step adapterGamma (fun _ => none) defaultCosts (binary "+" 9223372036854775807 1) =
    .stepped { stack := [.literal (.int 9223372036854775808)], program := .empty } 1 := by rfl
example : step int64Gamma (fun _ => none) defaultCosts (binary "+" 9223372036854775806 1) =
    .stepped { stack := [.literal (.int 9223372036854775807)], program := .empty } 1 := by rfl
example : step int64Gamma (fun _ => none) defaultCosts (binary "-" (-9223372036854775808) 1) =
    .stuck (binary "-" (-9223372036854775808) 1) := by rfl
example : step int64Gamma (fun _ => none) defaultCosts (binary "*" 4294967296 2147483648) =
    .stuck (binary "*" 4294967296 2147483648) := by rfl
example : step int64Gamma (fun _ => none) defaultCosts (binary "*" (-4294967296) 2147483648) =
    .stepped { stack := [.literal (.int (-9223372036854775808))], program := .empty } 1 := by rfl

private def lenOf (name : String) (value : Value) : Config :=
  { stack := [value], program := .cons (.prim name) .empty }

example : step int64Gamma (fun _ => none) defaultCosts (lenOf "seq-int.len" (.literal (.intSeq [7, 8, 9]))) =
    .stepped { stack := [.literal (.int 3)], program := .empty } 1 := by rfl
example : step int64Gamma (fun _ => none) defaultCosts
    (lenOf "seq-bool.len" (.literal (.boolSeq [true, false]))) =
    .stepped { stack := [.literal (.int 2)], program := .empty } 1 := by rfl

/-- Both lengths are checked, declared faulting, and nothing else changes. -/
theorem intSeqLen_checked : int64Gamma.primitive "seq-int.len" = some
    { input := .snoc (.row "ρ") (.base .intSeq .many), output := .snoc (.row "ρ") (.base .int .many),
      delta := checkedIntSeqLenDelta, faults := true } := by
  simp [int64Gamma, adapterGamma, kernelPrimitive, surfacePrimitives, defaultGamma, int64Delta,
    Int64Checked]

theorem boolSeqLen_checked : int64Gamma.primitive "seq-bool.len" = some
    { input := .snoc (.row "ρ") (.base .boolSeq .many), output := .snoc (.row "ρ") (.base .int .many),
      delta := checkedBoolSeqLenDelta, faults := true } := by
  simp [int64Gamma, adapterGamma, kernelPrimitive, surfacePrimitives, defaultGamma, int64Delta,
    Int64Checked]

private theorem step_prim_none {gamma : Gamma} {name : Prim} {specification : PrimitiveSpec}
    {stack : Stack} {rest : Program}
    (hName : gamma.primitive name = some specification) (hDelta : specification.delta stack = none) :
    step gamma (fun _ => none) defaultCosts ⟨stack, .cons (.prim name) rest⟩ =
      .stuck ⟨stack, .cons (.prim name) rest⟩ := by
  simp [step, hName, hDelta]

/- A sequence of 2^63 or more elements: `int64Gamma` stops at its length, as
the VM does, and `adapterGamma` returns a length no VM value can hold. The
statements are for every such sequence; none is built. -/
example (values : List Int) (hLong : 9223372036854775808 ≤ values.length) :
    step int64Gamma (fun _ => none) defaultCosts (lenOf "seq-int.len" (.literal (.intSeq values))) =
      .stuck (lenOf "seq-int.len" (.literal (.intSeq values))) :=
  step_prim_none intSeqLen_checked
    (by simp only [checkedIntSeqLenDelta, InInt64]; rw [if_neg (by omega)])

example (values : List Bool) (hLong : 9223372036854775808 ≤ values.length) :
    step int64Gamma (fun _ => none) defaultCosts (lenOf "seq-bool.len" (.literal (.boolSeq values))) =
      .stuck (lenOf "seq-bool.len" (.literal (.boolSeq values))) :=
  step_prim_none boolSeqLen_checked
    (by simp only [checkedBoolSeqLenDelta, InInt64]; rw [if_neg (by omega)])

example (values : List Int) (hLong : 9223372036854775808 ≤ values.length) :
    ∃ length, step adapterGamma (fun _ => none) defaultCosts
        (lenOf "seq-int.len" (.literal (.intSeq values))) =
      .stepped { stack := [.literal (.int length)], program := .empty } 1 ∧ ¬ InInt64 length :=
  ⟨values.length, rfl, by unfold InInt64; omega⟩

/- `runs_atom` steps through a checked `seq-int.len`, leaving its `InInt64`
side goal to `simp`. -/
example : Runs int64Gamma (fun _ => none) defaultCosts
    (.cons (.prim "seq-int.len") .empty) [.literal (.intSeq [4, 5])]
    [.literal (.int (([4, 5] : List Int).length : Int))] (1 + 0)
    (defaultCosts.primitive "seq-int.len" + 0) := by
  repeat' runs_atom
  all_goals simp [InInt64]

end Int64

end Firth.LogicTest
