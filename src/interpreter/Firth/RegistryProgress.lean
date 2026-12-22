import Firth.Progress
import Firth.ProgramLogic

/-!
Progress and preservation for the reference runner's registries.

`defaultGamma_primitivesWellFormed` covers the kernel's own primitive table.
Surface names resolve through `adapterGamma`, and the reference runner and
every proof record's contract use `int64Gamma`, which checks `+`, `-`, `*`,
`div`, `text.len`, `seq-int.len` and `seq-bool.len` for a result outside i64
(`dec.int64-arithmetic`). This file proves both premises of `progress` for
those two registries, so the kernel's progress and preservation theorems apply
to the registry the runner and the recorded contracts use.

The argument is the kernel table's own. `adapterGamma` resolves every name to
a `defaultGamma` specification (`adapterGamma_spec`). `int64Gamma` resolves it
to the same specification's signature, but for its checked primitives with a
delta and `faults` flag of its own. Both share `defaultGamma`'s signatures and
literal types, and the proofs in `Progress.lean`
(`defaultGamma_specification_preserves`, `defaultGamma_specification_total`)
are stated for any registry with those literal types. So they apply to a
typing under these registries directly, at any instance of a primitive's
signature, including one whose row holds a quotation. For `int64Gamma`'s
checked deltas the bridge is `int64Delta_some`: a checked delta either
refuses or returns what the unchecked one returns. The checked primitives are
declared `faults := true`, so totality does not cover them.
-/

namespace Firth.Logic
open Firth.Interpreter Firth.ReferenceRun

theorem adapterGamma_spec {name : Prim} {specification : PrimitiveSpec}
    (h : adapterGamma.primitive name = some specification) :
    ∃ kernel, defaultGamma.primitive kernel = some specification := by
  simp only [adapterGamma] at h
  split at h
  · exact ⟨_, h⟩
  · cases h

/-- The reference runner's registry satisfies both premises of progress and
preservation. -/
theorem adapterGamma_primitivesWellFormed (dictionary : Dictionary) :
    PrimitivesWellFormed adapterGamma dictionary := by
  constructor
  · intro name specification σ stack result hName hTyped hDelta
    obtain ⟨kernel, hKernel⟩ := adapterGamma_spec hName
    exact defaultGamma_specification_preserves (gamma := adapterGamma) rfl hKernel σ hTyped hDelta
  · intro name specification σ stack hName hFaults hTyped
    obtain ⟨kernel, hKernel⟩ := adapterGamma_spec hName
    exact defaultGamma_specification_total (gamma := adapterGamma) rfl hKernel σ hFaults hTyped

/-- A checked delta returns only what the unchecked one returns. -/
theorem int64Delta_some {primitive : Prim} {specification : PrimitiveSpec}
    (hSpec : adapterGamma.primitive primitive = some specification)
    {stack result : Stack} (h : int64Delta primitive specification.delta stack = some result) :
    specification.delta stack = some result := by
  unfold int64Delta at h
  by_cases hAdd : primitive = "+"
  · subst hAdd
    rw [show adapterGamma.primitive "+" = defaultGamma.primitive "addInt" from rfl] at hSpec
    simp only [defaultGamma, Option.some.injEq] at hSpec; subst hSpec
    rw [if_pos rfl] at h
    simp only [checkedIntDelta] at h
    split at h
    · split at h
      · exact h
      · cases h
    · cases h
  by_cases hSub : primitive = "-"
  · subst hSub
    rw [show adapterGamma.primitive "-" = defaultGamma.primitive "subInt" from rfl] at hSpec
    simp only [defaultGamma, Option.some.injEq] at hSpec; subst hSpec
    rw [if_neg (by decide), if_pos rfl] at h
    simp only [checkedIntDelta] at h
    split at h
    · split at h
      · exact h
      · cases h
    · cases h
  by_cases hMul : primitive = "*"
  · subst hMul
    rw [show adapterGamma.primitive "*" = defaultGamma.primitive "mulInt" from rfl] at hSpec
    simp only [defaultGamma, Option.some.injEq] at hSpec; subst hSpec
    rw [if_neg (by decide), if_neg (by decide), if_pos rfl] at h
    simp only [checkedIntDelta] at h
    split at h
    · split at h
      · exact h
      · cases h
    · cases h
  by_cases hDiv : primitive = "div"
  · subst hDiv
    rw [show adapterGamma.primitive "div" = defaultGamma.primitive "divInt" from rfl] at hSpec
    simp only [defaultGamma, Option.some.injEq] at hSpec; subst hSpec
    rw [if_neg (by decide), if_neg (by decide), if_neg (by decide), if_pos rfl] at h
    simp only [checkedDivDelta] at h
    split at h
    · rename_i right left rest
      simp only [divIntDelta]
      split at h
      · cases h
      · split at h
        · simp_all
        · cases h
    · cases h
  by_cases hLen : primitive = "text.len"
  · subst hLen
    rw [show adapterGamma.primitive "text.len" = defaultGamma.primitive "textLen" from rfl] at hSpec
    simp only [defaultGamma, Option.some.injEq] at hSpec; subst hSpec
    rw [if_neg (by decide), if_neg (by decide), if_neg (by decide), if_neg (by decide),
      if_pos rfl] at h
    simp only [checkedTextLenDelta] at h
    split at h
    · simp only [textLenDelta]
      split at h
      · exact h
      · cases h
    · cases h
  by_cases hIntLen : primitive = "seq-int.len"
  · subst hIntLen
    rw [show adapterGamma.primitive "seq-int.len" = defaultGamma.primitive "intSeqLen" from rfl]
      at hSpec
    simp only [defaultGamma, Option.some.injEq] at hSpec; subst hSpec
    rw [if_neg (by decide), if_neg (by decide), if_neg (by decide), if_neg (by decide),
      if_neg (by decide), if_pos rfl] at h
    simp only [checkedIntSeqLenDelta] at h
    split at h
    · simp only [intSeqLenDelta]
      split at h
      · exact h
      · cases h
    · cases h
  by_cases hBoolLen : primitive = "seq-bool.len"
  · subst hBoolLen
    rw [show adapterGamma.primitive "seq-bool.len" = defaultGamma.primitive "boolSeqLen" from rfl]
      at hSpec
    simp only [defaultGamma, Option.some.injEq] at hSpec; subst hSpec
    rw [if_neg (by decide), if_neg (by decide), if_neg (by decide), if_neg (by decide),
      if_neg (by decide), if_neg (by decide), if_pos rfl] at h
    simp only [checkedBoolSeqLenDelta] at h
    split at h
    · simp only [boolSeqLenDelta]
      split at h
      · exact h
      · cases h
    · cases h
  simpa [hAdd, hSub, hMul, hDiv, hLen, hIntLen, hBoolLen] using h

/-- The registry the reference runner executes under, and every proof
record's contract is stated under, satisfies both premises of progress and
preservation. Its checked primitives are
declared `faults := true`, so an overflow is a primitive fault, the one way
`progress` lets a well-typed configuration stop. -/
theorem int64Gamma_primitivesWellFormed (dictionary : Dictionary) :
    PrimitivesWellFormed int64Gamma dictionary := by
  constructor
  · intro name specification σ stack result hName hTyped hDelta
    simp only [int64Gamma, Option.map_eq_some_iff] at hName
    obtain ⟨base, hBase, rfl⟩ := hName
    obtain ⟨kernel, hKernel⟩ := adapterGamma_spec hBase
    exact defaultGamma_specification_preserves (gamma := int64Gamma) rfl hKernel σ hTyped
      (int64Delta_some hBase hDelta)
  · intro name specification σ stack hName hFaults hTyped
    simp only [int64Gamma, Option.map_eq_some_iff] at hName
    obtain ⟨base, hBase, rfl⟩ := hName
    simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not] at hFaults
    obtain ⟨hUnchecked, hBaseFaults⟩ := hFaults
    obtain ⟨kernel, hKernel⟩ := adapterGamma_spec hBase
    simp only [Int64Checked, not_or] at hUnchecked
    obtain ⟨hAdd, hSub, hMul, hDiv, hLen, hIntLen, hBoolLen⟩ := hUnchecked
    simp only [int64Delta, hAdd, hSub, hMul, hDiv, hLen, hIntLen, hBoolLen, if_false]
    exact defaultGamma_specification_total (gamma := int64Gamma) rfl hKernel σ hBaseFaults
      hTyped

/-- A mutant of `int64Gamma` whose checked primitives keep the reference's
`faults` flag. It is not well formed: `+` is declared total but refuses
`9223372036854775807 1`. So the `faults := true` declaration is what
`int64Gamma_primitivesWellFormed` rests on, not a detail the proof ignores. -/
def int64GammaUnflagged : Gamma :=
  { int64Gamma with
    primitive := fun primitive => (adapterGamma.primitive primitive).map fun specification =>
      { specification with delta := int64Delta primitive specification.delta } }

theorem int64GammaUnflagged_not_total :
    ¬ PrimitivesTotal int64GammaUnflagged emptyDictionary := by
  intro hTotal
  obtain ⟨result, hResult⟩ := hTotal "+" _ StackType.row
    [.literal (.int 1), .literal (.int 9223372036854775807)] rfl rfl
    (.cons (.literal rfl) (.cons (.literal rfl) .empty))
  have hRefused : checkedIntDelta (· + ·)
      [.literal (.int 1), .literal (.int 9223372036854775807)] = none := by
    simp only [checkedIntDelta]; decide
  simp only [int64Delta, if_pos] at hResult
  rw [hRefused] at hResult
  cases hResult

/-- A mutant of `int64Gamma` that checks the sequence lengths but keeps their
reference `faults := false`, as `int64Gamma` would if only the arithmetic flags
were set. It is not well formed: `seq-int.len` is declared total but refuses a
sequence of 2^63 elements, whose length is not an i64. So dropping the new
length flags is caught as well as dropping the arithmetic ones. -/
def int64GammaLenUnflagged : Gamma :=
  { int64Gamma with
    primitive := fun primitive => (adapterGamma.primitive primitive).map fun specification =>
      { specification with
        delta := int64Delta primitive specification.delta
        faults := decide (primitive = "+" ∨ primitive = "-" ∨ primitive = "*" ∨
          primitive = "div" ∨ primitive = "text.len") || specification.faults } }

theorem int64GammaLenUnflagged_not_total :
    ¬ PrimitivesTotal int64GammaLenUnflagged emptyDictionary := by
  intro hTotal
  obtain ⟨result, hResult⟩ := hTotal "seq-int.len" _ StackType.row
    [.literal (.intSeq (List.replicate 9223372036854775808 0))] rfl rfl
    (.cons (.literal rfl) .empty)
  have hLong : ¬ InInt64 ((List.replicate 9223372036854775808 (0 : Int)).length : Int) := by
    rw [List.length_replicate]; unfold InInt64; omega
  have hRefused : checkedIntSeqLenDelta
      [.literal (.intSeq (List.replicate 9223372036854775808 0))] = none := by
    simp only [checkedIntSeqLenDelta, if_neg hLong]
  have hDelta : ∀ delta, int64Delta "seq-int.len" delta = checkedIntSeqLenDelta := by
    intro delta
    unfold int64Delta
    rw [if_neg (by decide), if_neg (by decide), if_neg (by decide), if_neg (by decide),
      if_neg (by decide), if_pos rfl]
  simp only [hDelta] at hResult
  rw [hRefused] at hResult
  cases hResult

theorem int64Gamma_literalTypingSound : LiteralTypingSound int64Gamma :=
  defaultGamma_literalTypingSound

/-- The faulting primitives of `int64Gamma` are those of `adapterGamma` plus
the checked `+`, `-`, `*`, `div`, `text.len`, `seq-int.len` and
`seq-bool.len` (`Int64Checked`), and nothing else. -/
theorem int64Gamma_faults_iff {name : Prim} {specification : PrimitiveSpec}
    (h : int64Gamma.primitive name = some specification) :
    specification.faults = true ↔
      Int64Checked name ∨ ∃ base, adapterGamma.primitive name = some base ∧ base.faults = true := by
  simp only [int64Gamma, Option.map_eq_some_iff] at h
  obtain ⟨base, hBase, rfl⟩ := h
  simp only [Bool.or_eq_true, decide_eq_true_eq]
  constructor
  · rintro (hChecked | hFaults)
    · exact .inl hChecked
    · exact .inr ⟨base, hBase, hFaults⟩
  · rintro (hChecked | ⟨other, hOther, hFaults⟩)
    · exact .inl hChecked
    · rw [hBase, Option.some.injEq] at hOther; subst hOther; exact .inr hFaults

/-- Progress for `int64Gamma`, the reference runner's registry: a well-typed
configuration with program left either steps or stops at a primitive fault. By
`int64Gamma_faults_iff`, the faulting primitives are `adapterGamma`'s (a zero
divisor, an index or slice out of range, a byte outside 0..255) and the
checked `+`, `-`, `*`, `div`, `text.len`, `seq-int.len` and `seq-bool.len`,
which fault on a result outside i64. -/
theorem int64Gamma_progress (dictionary : Dictionary) (costs : CostTable)
    (dictionaryWellTyped : DictionaryWellTyped int64Gamma dictionary) {config : Config}
    (typed : TypedConfig int64Gamma dictionary config) (nonempty : config.program ≠ .empty) :
    (∃ next, HasSuccessor int64Gamma dictionary costs config next) ∨
      PrimitiveFault int64Gamma dictionary costs config :=
  progress int64Gamma dictionary costs int64Gamma_literalTypingSound dictionaryWellTyped
    (int64Gamma_primitivesWellFormed dictionary) typed nonempty

end Firth.Logic
