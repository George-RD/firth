/-!
A helper of `Helper.lean`, in a module of its own that imports nothing: Lean prints
panics when a module that has `Std`'s compiled code in scope declares this name.
-/

/-- The arguments the third contract of `Helper.lean` claims `abs` for: the range of
`InInt64 (0 - x)`, and what the planted edit narrows. -/
def Std.DTreeMap.instRepr._boxed (x : Int) : Prop :=
  (-9223372036854775808 ≤ 0 - x ∧ 0 - x ≤ 9223372036854775807) ∧ 1 = 1
