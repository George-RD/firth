import Firth.Interpreter

/-!
The two surface registries: `adapterGamma`, which resolves a surface name to
its `defaultGamma` entry and computes on Lean's unbounded `Int`, and
`int64Gamma`, the same registry with every primitive whose result can leave
the signed 64-bit range checked, as the VM's are (`dec.int64-arithmetic`).

The reference runner (`FirthReferenceRun.lean`) executes under `int64Gamma`,
so it faults wherever the VM traps on an integer result outside i64: `+`, `-`,
`*` and `div` (only `-2^63 div -1` there), and the lengths `text.len`,
`seq-int.len` and `seq-bool.len`. `adapterGamma` is the unbounded registry
`int64Gamma` restricts. Every step `int64Gamma` takes, `adapterGamma` takes
identically (`step_of_int64` in `ProgramLogic.lean`), and progress and
preservation hold for both (`RegistryProgress.lean`).

They live here, below the runner, so that the runner and the program logic
use one definition.
-/

namespace Firth.ReferenceRun
open Firth.Interpreter

/-- The unbounded surface registry: kernel programs name primitives by their
surface names (`+`, `seq-int.at`), and this resolves each through
`surfacePrimitives` to its `defaultGamma` entry. `int64Gamma`, the registry the
reference runner executes under, is this one with the i64 checks. -/
def adapterGamma : Gamma :=
  { defaultGamma with
    primitive := fun primitive =>
      match kernelPrimitive primitive with
      | some kernel => defaultGamma.primitive kernel
      | none => none }

end Firth.ReferenceRun

namespace Firth.Logic
open Firth.Interpreter Firth.ReferenceRun

/-- The VM's signed 64-bit range. -/
def InInt64 (value : Int) : Prop := -9223372036854775808 ≤ value ∧ value ≤ 9223372036854775807

instance (value : Int) : Decidable (InInt64 value) := by
  unfold InInt64; exact inferInstance

/-- A binary integer primitive that faults when its result leaves i64. -/
def checkedIntDelta (operation : Int → Int → Int) : Stack → Option Stack
  | .literal (.int right) :: .literal (.int left) :: rest =>
      if InInt64 (operation left right) then
        some (.literal (.int (operation left right)) :: rest)
      else none
  | _ => none

/-- Euclidean division that faults on a zero divisor, as the reference's does,
and also when the quotient leaves i64. The only such quotient is
`-2^63 div -1`. -/
def checkedDivDelta : Stack → Option Stack
  | .literal (.int right) :: .literal (.int left) :: rest =>
      if right = 0 then none
      else if InInt64 (left / right) then some (.literal (.int (left / right)) :: rest)
      else none
  | _ => none

/-- The length of a text, faulting when it leaves i64, as the VM's does. No
text the VM can hold is that long, so this is a fault in principle only. -/
def checkedTextLenDelta : Stack → Option Stack
  | .literal (.text bytes) :: rest =>
      if InInt64 bytes.length then some (.literal (.int bytes.length) :: rest) else none
  | _ => none

/-- The length of an integer sequence, faulting on a sequence of 2^63 or more
elements, whose length is not an i64, as the VM's does. -/
def checkedIntSeqLenDelta : Stack → Option Stack
  | .literal (.intSeq values) :: rest =>
      if InInt64 values.length then some (.literal (.int values.length) :: rest) else none
  | _ => none

/-- The length of a Boolean sequence, faulting on a sequence of 2^63 or more
elements, as the VM's does. -/
def checkedBoolSeqLenDelta : Stack → Option Stack
  | .literal (.boolSeq values) :: rest =>
      if InInt64 values.length then some (.literal (.int values.length) :: rest) else none
  | _ => none

/-- The delta `int64Gamma` gives a surface primitive whose unbounded delta is
`delta`. -/
def int64Delta (primitive : Prim) (delta : Stack → Option Stack) : Stack → Option Stack :=
  if primitive = "+" then checkedIntDelta (· + ·)
  else if primitive = "-" then checkedIntDelta (· - ·)
  else if primitive = "*" then checkedIntDelta (· * ·)
  else if primitive = "div" then checkedDivDelta
  else if primitive = "text.len" then checkedTextLenDelta
  else if primitive = "seq-int.len" then checkedIntSeqLenDelta
  else if primitive = "seq-bool.len" then checkedBoolSeqLenDelta
  else delta

/-- Whether `int64Gamma` checks a surface primitive for a result outside i64.
`mod` is not checked: its result lies between 0 and its divisor. No other
primitive returns a computed `Int`. -/
def Int64Checked (primitive : Prim) : Prop :=
  primitive = "+" ∨ primitive = "-" ∨ primitive = "*" ∨ primitive = "div" ∨
    primitive = "text.len" ∨ primitive = "seq-int.len" ∨ primitive = "seq-bool.len"

instance (primitive : Prim) : Decidable (Int64Checked primitive) := by
  unfold Int64Checked; exact inferInstance

/-- The registry the reference runner executes under: `adapterGamma` with `+`,
`-`, `*`, `div`, `text.len`, `seq-int.len` and `seq-bool.len` checked for a
result outside i64. The checked primitives are declared `faults := true`,
since such a result is a primitive fault on a well-typed stack, as the VM's
trap is. Progress and preservation hold for this registry
(`int64Gamma_primitivesWellFormed` and `int64Gamma_progress` in
`Firth/RegistryProgress.lean`). -/
def int64Gamma : Gamma :=
  { adapterGamma with
    primitive := fun primitive => (adapterGamma.primitive primitive).map fun specification =>
      { specification with
        delta := int64Delta primitive specification.delta
        faults := decide (Int64Checked primitive) || specification.faults } }

end Firth.Logic
