import Firth.Primitives
import Firth.Progress

/-!
Progress and preservation for `standardGamma`, the registry the reference
runner executes under and every recorded contract is stated under.

What the theorems need of a primitive is a fact about its function on data
(`DataPrim.Sound`, `IoPrim.Sound`), proved by cases on the operation. The
bridge from there to stacks is proved once for each shape, so a new primitive
adds one case here and nothing else.
-/

namespace Firth.Interpreter

/-! ## Facts about data -/

/-- What a data primitive must satisfy: it computes only on arguments of its
input types, its results have its output types and are in range if the
arguments are, and it is total unless it says it faults. -/
structure DataPrim.Sound (primitive : DataPrim) : Prop where
  inputs : ∀ {arguments results}, primitive.eval arguments = some results →
    arguments.map Literal.dataType = primitive.inputs
  outputs : ∀ {arguments results}, primitive.eval arguments = some results →
    results.map Literal.dataType = primitive.outputs
  total : primitive.faults = false → ∀ {arguments},
    arguments.map Literal.dataType = primitive.inputs →
    ∃ results, primitive.eval arguments = some results
  inRange : ∀ {arguments results}, primitive.eval arguments = some results →
    (∀ argument ∈ arguments, argument.InRange) → ∀ result ∈ results, result.InRange

/-- The same for an I/O primitive. -/
structure IoPrim.Sound (primitive : IoPrim) : Prop where
  inputs : ∀ {world arguments result}, primitive.eval world arguments = some result →
    arguments.map Literal.dataType = primitive.inputs
  outputs : ∀ {world arguments result}, primitive.eval world arguments = some result →
    result.2.map Literal.dataType = primitive.outputs
  total : primitive.faults = false → ∀ {world arguments},
    arguments.map Literal.dataType = primitive.inputs →
    ∃ result, primitive.eval world arguments = some result
  inRange : ∀ {world arguments result}, primitive.eval world arguments = some result →
    ∀ value ∈ result.2, value.InRange

theorem Literal.dataType_eq_int {literal : Literal} :
    literal.dataType = .int ↔ ∃ value, literal = .int value := by
  cases literal <;> simp [Literal.dataType]

theorem Literal.dataType_eq_bool {literal : Literal} :
    literal.dataType = .bool ↔ ∃ value, literal = .bool value := by
  cases literal <;> simp [Literal.dataType]

theorem Literal.dataType_eq_text {literal : Literal} :
    literal.dataType = .text ↔ ∃ bytes, literal = .text bytes := by
  cases literal <;> simp [Literal.dataType]

theorem Literal.dataType_eq_intSeq {literal : Literal} :
    literal.dataType = .seq .int ↔ ∃ values, literal = .intSeq values := by
  cases literal <;> simp [Literal.dataType]

theorem Literal.dataType_eq_boolSeq {literal : Literal} :
    literal.dataType = .seq .bool ↔ ∃ values, literal = .boolSeq values := by
  cases literal <;> simp [Literal.dataType]

theorem checkedInt_eq_some {value result : Int} :
    checkedInt value = some result ↔ InInt64 value ∧ value = result := by
  unfold checkedInt; split <;> simp_all

theorem elementAt?_mem {α : Type} {values : List α} {index : Int} {value : α}
    (h : elementAt? values index = some value) : value ∈ values := by
  cases index with
  | ofNat index => exact List.mem_of_getElem? h
  | negSucc _ => cases h

theorem replaceAt?_mem {α : Type} {values result : List α} {index : Int} {value : α}
    (h : replaceAt? values index value = some result) {element : α} (member : element ∈ result) :
    element ∈ values ∨ element = value := by
  cases index with
  | ofNat index =>
      simp only [replaceAt?] at h
      split at h
      · cases h; exact List.mem_or_eq_of_mem_set member
      · cases h
  | negSucc _ => cases h

theorem byte_inRange (byte : UInt8) : InInt64 byte.toNat := by
  have := byte.toNat_lt; unfold InInt64; omega

theorem mod_inRange {left right : Int} (h : InInt64 right) (nonzero : right ≠ 0) :
    InInt64 (left % right) := by
  have := Int.emod_nonneg left nonzero
  have := Int.emod_lt left nonzero
  unfold InInt64 at *; omega

theorem IntOp.eval_inRange {op : IntOp} {left right result : Int}
    (h : op.eval left right = some result) (range : InInt64 right) : InInt64 result := by
  cases op <;> simp only [IntOp.eval] at h
  case add | sub | mul => exact (checkedInt_eq_some.mp h).2 ▸ (checkedInt_eq_some.mp h).1
  case div =>
    split at h
    · cases h
    · exact (checkedInt_eq_some.mp h).2 ▸ (checkedInt_eq_some.mp h).1
  case mod =>
    split at h
    · cases h
    · rename_i nonzero; cases h; exact mod_inRange range nonzero

/- The macros below name the hypothesis `h` in the goal they are used on. -/

set_option hygiene false in
/-- Splits `eval arguments = some results` into the shapes of arguments the
primitive computes on, with the results it gives each. -/
local macro "invert_eval " h:ident : tactic =>
  `(tactic| (split at $h:ident <;>
      simp only [lengthOf, Option.map_eq_some_iff, Option.some.injEq, reduceCtorEq] at $h:ident <;>
      (first | subst $h | (obtain ⟨_, _, $h:ident⟩ := $h; subst $h))))

set_option hygiene false in
/-- Reads the literals off a list of arguments with known types. -/
local macro "invert_types " h:ident : tactic =>
  `(tactic| (simp only [List.map_eq_cons_iff, List.map_eq_nil_iff, Literal.dataType_eq_int,
        Literal.dataType_eq_bool, Literal.dataType_eq_text, Literal.dataType_eq_intSeq,
        Literal.dataType_eq_boolSeq] at $h:ident <;>
     repeat' (first
       | subst $h
       | (obtain ⟨_, _, rfl, ⟨_, rfl⟩, $h:ident⟩ := $h))))

set_option hygiene false in
/-- All but the range of the results, which each family shows for itself. -/
local macro "data_sound" : tactic =>
  `(tactic| refine ⟨by intro _ _ h; dsimp only at h; invert_eval h <;> rfl,
      by intro _ _ h; dsimp only at h; invert_eval h <;> rfl,
      by first
        | (intro faults; cases faults; done)
        | (intro _ _ h; dsimp only at h ⊢; invert_types h; exact ⟨_, rfl⟩), ?_⟩)

theorem intPrim_sound (op : IntOp) : (intPrim op).Sound := by
  unfold intPrim; data_sound
  intro _ _ h range; dsimp only at h; invert_eval h
  rename_i computed
  have right := range (.int _) (.head _)
  simp only [List.mem_singleton, forall_eq]
  exact IntOp.eval_inRange computed right

theorem cmpPrim_sound (op : CmpOp) : (cmpPrim op).Sound := by
  unfold cmpPrim; data_sound
  intro _ _ h range; dsimp only at h; invert_eval h
  simp [Literal.InRange]

theorem boolPrim_sound (op : BoolOp) : (boolPrim op).Sound := by
  cases op <;> unfold boolPrim <;> dsimp only <;> data_sound <;>
  (intro _ _ h range; dsimp only at h; invert_eval h; simp [Literal.InRange])

theorem lengthOf_inRange {α : Type} {values : List α} {length : Int}
    (h : checkedInt values.length = some length) : (Literal.int length).InRange :=
  (checkedInt_eq_some.mp h).2 ▸ (checkedInt_eq_some.mp h).1

set_option hygiene false in
/-- Leaves the range of each result to show, given that of the arguments. -/
local macro "data_range" : tactic =>
  `(tactic| (intro _ _ h range; dsimp only at h; invert_eval h <;>
      simp only [List.mem_singleton, forall_eq]))

theorem intSeqPrim_sound {op : SeqOp} {primitive : DataPrim}
    (h : intSeqPrim op = some primitive) : primitive.Sound := by
  cases op <;> simp only [intSeqPrim, Option.some.injEq, reduceCtorEq] at h <;> subst h <;>
    data_sound
  case empty => data_range; simp [Literal.InRange]
  case len => data_range; exact lengthOf_inRange (by assumption)
  case «at» =>
    data_range
    rename_i found
    exact range (.intSeq _) (by simp) _ (elementAt?_mem found)
  case set =>
    data_range
    rename_i found
    intro element member
    rcases replaceAt?_mem found member with member | rfl
    · exact range (.intSeq _) (by simp) _ member
    · exact range (.int _) (.head _)
  case push =>
    data_range
    intro element member
    rcases List.mem_append.mp member with member | member
    · exact range (.intSeq _) (by simp) _ member
    · rw [List.mem_singleton] at member; subst member
      exact range (.int _) (.head _)

theorem boolSeqPrim_sound {op : SeqOp} {primitive : DataPrim}
    (h : boolSeqPrim op = some primitive) : primitive.Sound := by
  cases op <;> simp only [boolSeqPrim, Option.some.injEq, reduceCtorEq] at h <;> subst h <;>
    data_sound
  case len => data_range; exact lengthOf_inRange (by assumption)
  all_goals data_range; trivial

theorem textPrim_sound (op : TextOp) : (textPrim op).Sound := by
  cases op <;> unfold textPrim <;> dsimp only <;> data_sound
  case len => data_range; exact lengthOf_inRange (by assumption)
  case «at» => data_range; exact byte_inRange _
  case toBytes =>
    data_range
    intro value member
    obtain ⟨byte, -, rfl⟩ := List.mem_map.mp member
    exact byte_inRange byte
  all_goals data_range; trivial

theorem eqPrim_sound {type : DataType} {primitive : DataPrim}
    (h : eqPrim type = some primitive) : primitive.Sound := by
  cases type <;> simp only [eqPrim, Option.some.injEq, reduceCtorEq] at h <;> subst h <;>
    data_sound <;> intro _ _ h range <;> dsimp only at h <;> invert_eval h <;>
    simp [Literal.InRange]

theorem dataPrim_sound {key : PrimKey} {primitive : DataPrim}
    (h : dataPrim key = some primitive) : primitive.Sound := by
  unfold dataPrim at h
  split at h
  · cases h; exact intPrim_sound _
  · cases h; exact cmpPrim_sound _
  · cases h; exact boolPrim_sound _
  · exact eqPrim_sound h
  · exact intSeqPrim_sound h
  · exact boolSeqPrim_sound h
  · cases h; exact textPrim_sound _
  · cases h

theorem ioPrim_sound (op : IoOp) : (ioPrim op).Sound := by
  cases op <;> unfold ioPrim <;> dsimp only <;> refine ⟨?_, ?_, ?_, ?_⟩
  all_goals first
    | (intro _ _ _ h; dsimp only at h; invert_eval h <;> rfl)
    | (intro faults; cases faults; done)
    | (intro _ _ _ h; dsimp only at h ⊢; invert_types h; exact ⟨_, rfl⟩)
    | (intro _ _ _ h; dsimp only at h; invert_eval h <;> simp [Literal.InRange]; done)
    | skip
  case argCount.refine_4 =>
    intro world _ _ h; dsimp only at h; invert_eval h
    rename_i counted
    simp only [List.mem_singleton, forall_eq, Literal.InRange]
    unfold Firth.World.State.argCount at counted
    split at counted
    · cases counted; unfold InInt64; omega
    · cases counted

/-! ## From data to stacks -/

section

variable {gamma : Gamma} {dictionary : Dictionary}
  (literalTypes : ∀ literal, gamma.literalType literal = some (.data literal.dataType))
include literalTypes

theorem literal_typing (literal : Literal) :
    ValueTyping gamma dictionary (.literal literal) literal.dataType.value :=
  .literal (literalTypes literal)

theorem valueTyping_data {value : Value} {type : DataType}
    (typing : ValueTyping gamma dictionary value type.value) :
    ∃ literal, value = .literal literal ∧ literal.dataType = type := by
  cases typing with
  | literal h =>
      rw [literalTypes, Option.some.injEq, BaseType.data.injEq] at h
      exact ⟨_, rfl, h⟩

theorem valuesTyping_literals (literals : List Literal) :
    ValuesTyping gamma dictionary (literals.map .literal)
      (literals.map fun literal => literal.dataType.value) := by
  induction literals with
  | nil => exact .nil
  | cons literal _ ih => exact .cons (literal_typing literalTypes literal) ih

theorem valuesTyping_append_world (literals : List Literal) (state : Firth.World.State) :
    ValuesTyping gamma dictionary (literals.map .literal ++ [.world state])
      (literals.map (fun literal => literal.dataType.value) ++ [.base .world .linear]) := by
  induction literals with
  | nil => exact .cons .world .nil
  | cons literal _ ih => exact .cons (literal_typing literalTypes literal) ih

theorem literals?_of_typing : ∀ {types : List DataType} {arguments : List Value},
    ValuesTyping gamma dictionary arguments (types.map DataType.value) →
    ∃ literals, literals? arguments = some literals ∧ literals.map Literal.dataType = types
  | [], _, .nil => ⟨[], rfl, rfl⟩
  | _ :: _, _, .cons head tail => by
      obtain ⟨literal, rfl, rfl⟩ := valueTyping_data literalTypes head
      obtain ⟨literals, read, rfl⟩ := literals?_of_typing tail
      exact ⟨literal :: literals, by simp [literals?, read], rfl⟩

theorem literalsOnWorld?_of_typing : ∀ {types : List DataType} {arguments : List Value},
    ValuesTyping gamma dictionary arguments
      (types.map DataType.value ++ [.base .world .linear]) →
    ∃ literals state, literalsOnWorld? arguments = some (literals, state) ∧
      literals.map Literal.dataType = types
  | [], _, .cons head .nil => by cases head; exact ⟨[], _, rfl, rfl⟩
  | _ :: _, _, .cons head tail => by
      obtain ⟨literal, rfl, rfl⟩ := valueTyping_data literalTypes head
      obtain ⟨literals, state, read, rfl⟩ := literalsOnWorld?_of_typing tail
      exact ⟨literal :: literals, state, by simp [literalsOnWorld?, read], rfl⟩

theorem DataPrim.Sound.toSpec {primitive : DataPrim} (sound : primitive.Sound) :
    primitive.toSpec.Sound gamma dictionary := by
  intro σ arguments typing
  have closed (types : List DataType) :
      (types.map DataType.value).map (·.subst σ) = types.map DataType.value := by
    simp [Function.comp_def, DataType.value, ValueType.subst]
  simp only [DataPrim.toSpec, closed] at typing ⊢
  obtain ⟨literals, read, types⟩ := literals?_of_typing literalTypes typing
  simp only [read, Option.map_eq_some_iff]
  constructor
  · rintro _ ⟨results, computed, rfl⟩
    rw [← sound.outputs computed, List.map_map]
    exact valuesTyping_literals literalTypes results
  · intro faults
    obtain ⟨results, computed⟩ := sound.total faults types
    exact ⟨_, results, computed, rfl⟩

theorem IoPrim.Sound.toSpec {primitive : IoPrim} (sound : primitive.Sound) :
    primitive.toSpec.Sound gamma dictionary := by
  intro σ arguments typing
  have closed (types : List DataType) :
      (types.map DataType.value ++ [ValueType.base .world .linear]).map (·.subst σ) =
        types.map DataType.value ++ [ValueType.base .world .linear] := by
    simp [Function.comp_def, DataType.value, ValueType.subst]
  simp only [IoPrim.toSpec, closed] at typing ⊢
  obtain ⟨literals, state, read, types⟩ := literalsOnWorld?_of_typing literalTypes typing
  simp only [read, Option.map_eq_some_iff]
  constructor
  · rintro _ ⟨⟨next, results⟩, computed, rfl⟩
    rw [← sound.outputs computed, List.map_map]
    exact valuesTyping_append_world literalTypes results next
  · intro faults
    obtain ⟨result, computed⟩ := sound.total faults types
    exact ⟨_, result, computed, rfl⟩

/-- Every primitive of `standardGamma` is sound, at a registry with the same
literal types: a typing may be one under another registry. -/
theorem standardPrimitive_sound {key : PrimKey} {specification : PrimitiveSpec}
    (h : standardPrimitive key = some specification) : specification.Sound gamma dictionary := by
  unfold standardPrimitive at h
  split at h
  · cases h; exact (ioPrim_sound _).toSpec literalTypes
  · obtain ⟨primitive, found, rfl⟩ := Option.map_eq_some_iff.mp h
    exact (dataPrim_sound found).toSpec literalTypes

end

/-! ## Running a primitive -/

theorem standardPrimitive_of_data {key : PrimKey} {primitive : DataPrim}
    (h : dataPrim key = some primitive) : standardPrimitive key = some primitive.toSpec := by
  unfold standardPrimitive
  split
  · cases h
  · rw [h]; rfl

theorem splitTop_of_append (top rest : Stack) : splitTop top.length (top ++ rest) = some (top, rest) := by
  induction top with
  | nil => rfl
  | cons value _ ih => simp only [List.length_cons, List.cons_append, splitTop, ih]

theorem literals?_literals (literals : List Literal) :
    literals? (literals.map .literal) = some literals := by
  induction literals with
  | nil => rfl
  | cons literal _ ih => simp only [List.map_cons, literals?, ih]

theorem literalsOnWorld?_literals (literals : List Literal) (state : Firth.World.State) :
    literalsOnWorld? (literals.map .literal ++ [.world state]) = some (literals, state) := by
  induction literals with
  | nil => rfl
  | cons literal _ ih => simp only [List.map_cons, List.cons_append, literalsOnWorld?, ih]

theorem DataPrim.toSpec_delta {primitive : DataPrim} (sound : primitive.Sound)
    {arguments results : List Literal} (computed : primitive.eval arguments = some results)
    (rest : Stack) :
    primitive.toSpec.delta (arguments.map .literal ++ rest) =
      some (results.map .literal ++ rest) := by
  have length : primitive.toSpec.inputs.length = (arguments.map Value.literal).length := by
    simp [DataPrim.toSpec, ← sound.inputs computed]
  simp only [PrimitiveSpec.delta, length, splitTop_of_append]
  simp only [DataPrim.toSpec, literals?_literals, computed, Option.map_some]

theorem IoPrim.toSpec_delta {primitive : IoPrim} (sound : primitive.Sound)
    {world after : Firth.World.State} {arguments results : List Literal}
    (computed : primitive.eval world arguments = some (after, results)) (rest : Stack) :
    primitive.toSpec.delta (arguments.map .literal ++ .world world :: rest) =
      some (results.map .literal ++ .world after :: rest) := by
  have length : primitive.toSpec.inputs.length =
      (arguments.map Value.literal ++ [Value.world world]).length := by
    simp [IoPrim.toSpec, ← sound.inputs computed]
  rw [List.append_cons]
  simp only [PrimitiveSpec.delta, length, splitTop_of_append]
  simp only [IoPrim.toSpec, literalsOnWorld?_literals, computed, Option.map_some,
    List.append_assoc, List.singleton_append]

/-! ## Type safety -/

theorem standardGamma_literalTypingSound : LiteralTypingSound standardGamma := by
  intro literal h
  simpa [standardGamma, Literal.dataType_eq_bool] using h

/-- `standardGamma` satisfies both premises of progress and preservation:
every primitive preserves every instance of its declared stack, and every
primitive not declared `faults := true` is total on it. -/
theorem standardGamma_primitivesWellFormed (dictionary : Dictionary) :
    PrimitivesWellFormed standardGamma dictionary :=
  primitivesWellFormed_of_sound fun _ _ found =>
    standardPrimitive_sound (fun _ => rfl) found

/-- Progress for `standardGamma`: a well-typed configuration with program left
either steps or stops at a primitive fault. `standardGamma_faults_iff` lists
the primitives that may fault. -/
theorem standardGamma_progress (dictionary : Dictionary) (costs : CostTable)
    (dictionaryWellTyped : DictionaryWellTyped standardGamma dictionary) {config : Config}
    (typed : TypedConfig standardGamma dictionary config) (nonempty : config.program ≠ .empty) :
    (∃ next, HasSuccessor standardGamma dictionary costs config next) ∨
      PrimitiveFault standardGamma dictionary costs config :=
  progress standardGamma dictionary costs standardGamma_literalTypingSound dictionaryWellTyped
    (standardGamma_primitivesWellFormed dictionary) typed nonempty

/-- Type safety: a well-typed configuration under a well-typed dictionary
either has finished, steps to a configuration that is again well typed, or
stops at a primitive fault. No premise about primitives remains. -/
theorem standardGamma_typeSafety (dictionary : Dictionary) (costs : CostTable)
    (dictionaryWellTyped : DictionaryWellTyped standardGamma dictionary) {config : Config}
    (typed : TypedConfig standardGamma dictionary config) (nonempty : config.program ≠ .empty) :
    (∃ next, HasSuccessor standardGamma dictionary costs config next ∧
      TypedConfig standardGamma dictionary next) ∨
      PrimitiveFault standardGamma dictionary costs config := by
  rcases standardGamma_progress dictionary costs dictionaryWellTyped typed nonempty with
    ⟨next, successor⟩ | fault
  · exact .inl ⟨next, successor, preservation standardGamma dictionary costs dictionaryWellTyped
      (standardGamma_primitivesWellFormed dictionary).1 typed successor⟩
  · exact .inr fault

/-- The primitives that may fault: integer arithmetic (a result outside `i64`
or a zero divisor); a length of 2^63 or more; an index, a text slice or a byte
out of range; and 2^63 or more arguments. No other I/O primitive faults: a
file that cannot be read or written and the end of input are results. -/
theorem standardGamma_faults_iff {key : Prim} {specification : PrimitiveSpec}
    (h : standardGamma.primitive key = some specification) :
    specification.faults = true ↔
      (∃ op, key = .int op) ∨ (∃ type, key = .seq .len type ∨ key = .seq .at type ∨
        key = .seq .set type) ∨ key = .text .len ∨ key = .text .at ∨ key = .text .slice ∨
        key = .text .fromBytes ∨ key = .io .argCount := by
  simp only [standardGamma, standardPrimitive] at h
  split at h
  · rename_i op; cases h; cases op <;> simp [ioPrim, IoPrim.toSpec]
  · obtain ⟨primitive, found, rfl⟩ := Option.map_eq_some_iff.mp h
    unfold dataPrim at found
    split at found
    · cases found; simp [DataPrim.toSpec, intPrim]
    · cases found; simp [DataPrim.toSpec, cmpPrim]
    · rename_i op _; cases found; cases op <;> simp [DataPrim.toSpec, boolPrim]
    · unfold eqPrim at found; split at found <;> cases found <;> simp [DataPrim.toSpec]
    · unfold intSeqPrim at found; split at found <;> cases found <;> simp [DataPrim.toSpec]
    · unfold boolSeqPrim at found; split at found <;> cases found <;> simp [DataPrim.toSpec]
    · rename_i op _; cases found; cases op <;> simp [DataPrim.toSpec, textPrim]
    · cases found

/-! ## The fault flags are needed

Mutants of `standardGamma` that drop a `faults` flag are not well formed. -/

/-- `standardGamma` with `key` declared total. -/
def unflagged (key : PrimKey) : Gamma :=
  { standardGamma with
    primitive := fun other => (standardGamma.primitive other).map fun specification =>
      if other = key then { specification with faults := false } else specification }

/-- `int.add` refuses `9223372036854775807 1`. -/
theorem unflagged_add_not_total : ¬ PrimitivesTotal (unflagged (.int .add)) emptyDictionary := by
  intro total
  obtain ⟨result, computed⟩ := total (.int .add) _ StackType.row
    [.literal (.int 1), .literal (.int 9223372036854775807)] rfl rfl
    (.cons (.literal rfl) (.cons (.literal rfl) .empty))
  revert computed
  simp only [if_pos]
  intro computed
  cases computed

/-- `seq.len[Int]` refuses a sequence of 2^63 elements. -/
theorem unflagged_len_not_total :
    ¬ PrimitivesTotal (unflagged (.seq .len .int)) emptyDictionary := by
  intro total
  obtain ⟨result, computed⟩ := total (.seq .len .int) _ StackType.row
    [.literal (.intSeq (List.replicate 9223372036854775808 0))] rfl rfl
    (.cons (.literal rfl) .empty)
  have long : lengthOf (List.replicate 9223372036854775808 (0 : Int)) = none := by
    have : ¬ InInt64 ((List.replicate 9223372036854775808 (0 : Int)).length : Int) := by
      rw [List.length_replicate]; unfold InInt64; omega
    simp only [lengthOf, checkedInt, if_neg this, Option.map_none]
  simp only [if_pos, PrimitiveSpec.delta, DataPrim.toSpec, List.map_cons, List.map_nil,
    List.length_cons, List.length_nil, splitTop, literals?, long, Option.map_none,
    reduceCtorEq] at computed

end Firth.Interpreter
