import Firth.PrimitiveSafety
import compiler.Firth.LoweringCorrect

/-!
Every primitive of `standardGamma` does on the target what it does in the
reference interpreter.

`prim_agree`: on related stacks, a primitive the interpreter runs to a result
runs on the target to a related result, and one the interpreter faults on
faults on the target (by a failed operand check or a primitive fault), with no
exception.

Both sides apply the same function to data, so what is proved is the rest: the
target reads back from the encodings exactly the data the interpreter's values
hold, its operand checks pass where the interpreter computes, and the results
it writes stand for the interpreter's. That is one argument for the data
primitives and one for the I/O primitives, whatever the primitive. It uses
their soundness (`dataPrim_sound`, `ioPrim_sound`), which says that a result
has a declared type and is in range, so that it has an encoding.

Part of step 3 of `todo.compiler-vm-agreement-proof`.
-/

namespace Firth.Compiler.LoweringCorrect
open Firth.Compiler Firth.Compiler.Lowering Firth.Compiler.TargetSemantics
open Firth.Interpreter (InInt64 Literal PrimKey DataPrim IoPrim dataPrim ioPrim splitTop literals?
  literalsOnWorld? standardGamma)

theorem isInt64_iff (n : Int) : Target.isInt64 n = true ↔ InInt64 n := by
  simp only [Target.isInt64, InInt64, Bool.and_eq_true, decide_eq_true_eq]
  omega

def sprim (key : PrimKey) (s : List SValue) : Option (List SValue) :=
  (standardGamma.primitive key).bind fun spec => spec.delta s

def tprim (key : PrimKey) (s : List TValue) : Option (List TValue) :=
  match validate (.prim key) s [] [] with
  | some _ => none
  | none => primitiveDelta key s

/-- On the related stacks `s` and `s'`, the target primitive `key` gives a
stack that stands for what the reference one gives, and faults where it does. -/
def PrimAgree (W : Bool) (M : List (String × String)) (key : PrimKey) (s : List SValue)
    (s' : List TValue) : Prop :=
  (∀ r, sprim key s = some r → ∃ r', tprim key s' = some r' ∧ ListRel (ValRel W M) r r') ∧
  (sprim key s = none → tprim key s' = none)

/-! ## Data and its encoding -/

/-- A literal and the value that stands for it: the target reads the literal
back, and it is in range. -/
theorem readLiteral_rel {W M literal value} (h : ValRel W M (.literal literal) value) :
    readLiteral value = some literal ∧ literal.InRange := by
  cases h with
  | int range => exact ⟨rfl, (isInt64_iff _).mp range⟩
  | bool => exact ⟨rfl, trivial⟩
  | intSeq range =>
      refine ⟨?_, fun element member => (isInt64_iff _).mp (List.all_eq_true.mp range _ member)⟩
      show some (Literal.intSeq (decodeSeqInt _)) = _
      rw [decodeSeqInt_encode _ range]
  | boolSeq =>
      refine ⟨?_, trivial⟩
      show some (Literal.boolSeq (decodeSeqBool _)) = _
      rw [decodeSeqBool_encode]
  | text => exact ⟨rfl, trivial⟩

/-- A literal in range that is not `unit` has a target value, which stands for
it. -/
theorem writeLiteral_rel {W M} {literal : Literal} (range : literal.InRange)
    (known : literal.dataType ≠ .unit) :
    ∃ value, writeLiteral literal = some value ∧ ValRel W M (.literal literal) value := by
  cases literal with
  | int => exact ⟨_, rfl, .int ((isInt64_iff _).mpr range)⟩
  | bool => exact ⟨_, rfl, .bool⟩
  | unit => exact absurd rfl known
  | intSeq =>
      exact ⟨_, rfl, .intSeq (List.all_eq_true.mpr fun _ member =>
        (isInt64_iff _).mpr (range _ member))⟩
  | boolSeq => exact ⟨_, rfl, .boolSeq⟩
  | text => exact ⟨_, rfl, .text⟩

theorem writeLiterals_rel {W M} : ∀ {literals : List Literal},
    (∀ literal ∈ literals, literal.InRange) → .unit ∉ literals.map Literal.dataType →
    ∃ values, writeLiterals literals = some values ∧
      ListRel (ValRel W M) (literals.map .literal) values
  | [], _, _ => ⟨[], rfl, .nil⟩
  | literal :: literals, range, known => by
      simp only [List.map_cons, List.mem_cons, not_or] at known
      obtain ⟨value, written, related⟩ :=
        writeLiteral_rel (W := W) (M := M) (range literal (.head _)) (Ne.symm known.1)
      obtain ⟨values, writtenAll, relatedAll⟩ := writeLiterals_rel (W := W) (M := M)
        (fun literal member => range literal (.tail _ member)) known.2
      exact ⟨value :: values, by simp [writeLiterals, written, writtenAll],
        .cons related relatedAll⟩

theorem readLiterals_rel {W M a a'} (h : ListRel (ValRel W M) a a') :
    readLiterals a' = literals? a ∧
      ∀ literals, literals? a = some literals → ∀ literal ∈ literals, literal.InRange := by
  induction h with
  | nil => exact ⟨rfl, by rintro _ ⟨⟩ _ ⟨⟩⟩
  | @cons value value' values values' head _ ih =>
      cases value with
      | literal literal =>
          obtain ⟨read, range⟩ := readLiteral_rel head
          simp only [readLiterals, read, ih.1, literals?]
          cases found : literals? values with
          | none => exact ⟨rfl, by rintro _ ⟨⟩⟩
          | some literals =>
              refine ⟨rfl, ?_⟩
              rintro _ ⟨⟩ other member
              rcases List.mem_cons.mp member with rfl | member
              · exact range
              · exact ih.2 _ found _ member
      | quotation => cases head; exact ⟨rfl, by rintro _ ⟨⟩⟩
      | world => cases head; exact ⟨rfl, by rintro _ ⟨⟩⟩

theorem readOnWorld_rel {W M a a'} (h : ListRel (ValRel W M) a a') :
    readOnWorld a' = literalsOnWorld? a ∧
      ∀ literals state, literalsOnWorld? a = some (literals, state) → W = true := by
  induction h with
  | nil => exact ⟨rfl, by rintro _ _ ⟨⟩⟩
  | @cons value value' values values' head tail ih =>
      cases value with
      | literal literal =>
          have step : readOnWorld (value' :: values') =
              match readLiteral value', readOnWorld values' with
              | some literal, some (literals, state) => some (literal :: literals, state)
              | _, _ => none := by cases head <;> rfl
          rw [step, (readLiteral_rel head).1, ih.1]
          simp only [literalsOnWorld?]
          cases found : literalsOnWorld? values with
          | none => exact ⟨rfl, by rintro _ _ ⟨⟩⟩
          | some pair => exact ⟨rfl, fun _ _ _ => ih.2 _ _ found⟩
      | quotation => cases head; exact ⟨rfl, by rintro _ _ ⟨⟩⟩
      | world =>
          cases head with
          | world allowed =>
              cases tail with
              | nil => exact ⟨rfl, fun _ _ _ => allowed⟩
              | cons => exact ⟨rfl, by rintro _ _ ⟨⟩⟩

/-! ## Operand checks -/

theorem kinds_of_literals : ∀ {literals : List Literal} {values rest : List TValue},
    readLiterals values = some literals →
    (List.zipWith hasKind ((literals.map Literal.dataType).map .data) (values ++ rest)).all id
  | _, [], _, h => by cases h; rfl
  | _, value :: values, _, h => by
      simp only [readLiterals] at h
      split at h
      · rename_i literal literals read readAll
        cases h
        simp only [List.map_cons, List.cons_append, List.zipWith_cons_cons, List.all_cons,
          kinds_of_literals readAll, hasKind, read, id_eq, BEq.rfl, Bool.and_self]
      · cases h

theorem kinds_on_world : ∀ {literals : List Literal} {values rest : List TValue} {state},
    readOnWorld values = some (literals, state) →
    (List.zipWith hasKind ((literals.map Literal.dataType).map .data ++ [.world])
      (values ++ rest)).all id
  | _, [], _, _, h => by cases h
  | _, value :: values, rest, state, h => by
      unfold readOnWorld at h
      split at h
      · rename_i before; cases before
      · rename_i before; cases before
        split at h
        · cases h; rfl
        · cases h
      · rename_i before; cases before
        split at h
        · rename_i literal literals _ read readAll
          cases h
          simp only [List.map_cons, List.cons_append, List.zipWith_cons_cons, List.all_cons,
            kinds_on_world readAll, hasKind, read, id_eq, BEq.rfl, Bool.and_self]
        · cases h

theorem validate_prim_ok {key : PrimKey} {kinds : List Kind} {values rest : List TValue}
    (known : primitiveInputs key = some kinds) (length : values.length = kinds.length)
    (match_ : (List.zipWith hasKind kinds (values ++ rest)).all id) :
    validate (.prim key) (values ++ rest) [] [] = none := by
  simp only [validate, known, match_, if_true]
  rw [if_neg (by simp only [List.length_append, length]; omega)]

/-! ## Stacks -/

theorem splitTop_rel {W M s s'} (h : ListRel (ValRel W M) s s') : ∀ (count : Nat),
    match splitTop count s with
    | some (top, rest) => ∃ top' rest', s' = top' ++ rest' ∧ top'.length = count ∧
        ListRel (ValRel W M) top top' ∧ ListRel (ValRel W M) rest rest'
    | none => s'.length < count := by
  induction h with
  | nil =>
      intro count
      cases count with
      | zero => exact ⟨[], [], rfl, rfl, .nil, .nil⟩
      | succ => simp [splitTop]
  | @cons value value' values values' head tail ih =>
      intro count
      cases count with
      | zero => exact ⟨[], _, rfl, rfl, .nil, .cons head tail⟩
      | succ count =>
          have := ih count
          simp only [splitTop]
          split at this
          · rename_i found
            obtain ⟨top', rest', rfl, length, relTop, relRest⟩ := this
            rw [found]
            exact ⟨value' :: top', rest', rfl, by simp [length], .cons head relTop, relRest⟩
          · rename_i found
            rw [found]
            simpa using this

theorem listRel_append {α β} {R : α → β → Prop} {as bs as' bs'}
    (h : ListRel R as bs) (h' : ListRel R as' bs') : ListRel R (as ++ as') (bs ++ bs') := by
  induction h with
  | nil => exact h'
  | cons head _ ih => exact .cons head ih

/-- A stack too short for a primitive fails its operand check. -/
theorem tprim_short {key : PrimKey} {kinds : List Kind} {s : List TValue}
    (known : primitiveInputs key = some kinds) (short : s.length < kinds.length) :
    tprim key s = none := by
  simp only [tprim, validate, known, if_pos short]

/-! ## Agreement -/

/-- No primitive gives a `unit`, which has no target value. -/
theorem dataPrim_no_unit {key : PrimKey} {primitive : DataPrim}
    (h : dataPrim key = some primitive) : .unit ∉ primitive.outputs := by
  unfold dataPrim at h
  split at h
  · cases h; simp [Firth.Interpreter.intPrim]
  · cases h; simp [Firth.Interpreter.cmpPrim]
  · rename_i op; cases h; cases op <;> simp [Firth.Interpreter.boolPrim]
  · unfold Firth.Interpreter.eqPrim at h; split at h <;> cases h <;> simp
  · unfold Firth.Interpreter.intSeqPrim at h; split at h <;> cases h <;> simp
  · unfold Firth.Interpreter.boolSeqPrim at h; split at h <;> cases h <;> simp
  · rename_i op; cases h; cases op <;> simp [Firth.Interpreter.textPrim]
  · cases h

theorem ioPrim_no_unit (op : Firth.Interpreter.IoOp) : .unit ∉ (ioPrim op).outputs := by
  cases op <;> simp [ioPrim]

theorem data_agree {W M key primitive s s'} (found : dataPrim key = some primitive)
    (hs : ListRel (ValRel W M) s s') : PrimAgree W M key s s' := by
  have sound := Firth.Interpreter.dataPrim_sound found
  have hs1 : sprim key s = primitive.toSpec.delta s := by
    simp only [sprim, standardGamma, Firth.Interpreter.standardPrimitive_of_data found,
      Option.bind_some]
  have known : primitiveInputs key = some (primitive.inputs.map .data) := by
    unfold primitiveInputs; split
    · cases found
    · rw [found]; rfl
  have run : primitiveDelta key s' =
      match readLiterals (s'.take primitive.inputs.length) with
      | none => none
      | some arguments =>
          match primitive.eval arguments with
          | none => none
          | some results => (writeLiterals results).map (· ++ s'.drop primitive.inputs.length) := by
    unfold primitiveDelta; split
    · cases found
    · rw [found]; rfl
  have none_of (h : primitiveDelta key s' = none) : tprim key s' = none := by
    unfold tprim; split
    · rfl
    · exact h
  unfold PrimAgree
  rw [hs1]
  have split := splitTop_rel hs primitive.inputs.length
  simp only [Firth.Interpreter.PrimitiveSpec.delta, DataPrim.toSpec, List.length_map] at split ⊢
  split at split
  case h_2 short missing =>
    rw [missing]
    exact ⟨by rintro _ ⟨⟩, fun _ => tprim_short known (by simpa using split)⟩
  case h_1 top rest present =>
    obtain ⟨top', rest', rfl, length, relTop, relRest⟩ := split
    rw [present]
    rw [List.take_left' length, List.drop_left' length] at run
    obtain ⟨read, range⟩ := readLiterals_rel relTop
    simp only
    cases literals : literals? top with
    | none =>
        exact ⟨by rintro _ ⟨⟩, fun _ => none_of (by rw [run, read, literals])⟩
    | some arguments =>
        simp only
        rw [read, literals] at run
        cases computed : primitive.eval arguments with
        | none => exact ⟨by rintro _ ⟨⟩, fun _ => none_of (by rw [run]; simp only [computed])⟩
        | some results =>
            refine ⟨?_, by rintro ⟨⟩⟩
            rintro _ ⟨⟩
            obtain ⟨values, written, related⟩ := writeLiterals_rel (W := W) (M := M)
              (sound.inRange computed (range _ literals))
              (sound.outputs computed ▸ dataPrim_no_unit found)
            have checked : validate (.prim key) (top' ++ rest') [] [] = none := by
              refine validate_prim_ok known (by simpa using length) ?_
              rw [← sound.inputs computed]
              exact kinds_of_literals (read.trans literals)
            refine ⟨values ++ rest', ?_, listRel_append related relRest⟩
            simp only [tprim, checked, run, computed, written, Option.map_some]

theorem io_agree {W M op s s'} (hs : ListRel (ValRel W M) s s') : PrimAgree W M (.io op) s s' := by
  have sound := Firth.Interpreter.ioPrim_sound op
  have hs1 : sprim (.io op) s = (ioPrim op).toSpec.delta s := rfl
  have known : primitiveInputs (.io op) = some ((ioPrim op).inputs.map .data ++ [.world]) := rfl
  have run : primitiveDelta (.io op) s' =
      match readOnWorld (s'.take ((ioPrim op).inputs.length + 1)) with
      | none => none
      | some (arguments, state) =>
          match (ioPrim op).eval state arguments with
          | none => none
          | some (state, results) => (writeLiterals results).map
              (· ++ .world state :: s'.drop ((ioPrim op).inputs.length + 1)) := rfl
  have none_of (h : primitiveDelta (.io op) s' = none) : tprim (.io op) s' = none := by
    unfold tprim; split
    · rfl
    · exact h
  unfold PrimAgree
  rw [hs1]
  have split := splitTop_rel hs ((ioPrim op).inputs.length + 1)
  simp only [Firth.Interpreter.PrimitiveSpec.delta, IoPrim.toSpec, List.length_map,
    List.length_append, List.length_cons, List.length_nil, Nat.zero_add] at split ⊢
  split at split
  case h_2 short missing =>
    rw [missing]
    exact ⟨by rintro _ ⟨⟩, fun _ => tprim_short known (by simpa using split)⟩
  case h_1 top rest present =>
    obtain ⟨top', rest', rfl, length, relTop, relRest⟩ := split
    rw [present]
    rw [List.take_left' length, List.drop_left' length] at run
    obtain ⟨read, allowed⟩ := readOnWorld_rel relTop
    simp only
    cases literals : literalsOnWorld? top with
    | none =>
        exact ⟨by rintro _ ⟨⟩, fun _ => none_of (by rw [run, read, literals])⟩
    | some pair =>
        obtain ⟨arguments, state⟩ := pair
        simp only
        rw [read, literals] at run
        cases computed : (ioPrim op).eval state arguments with
        | none => exact ⟨by rintro _ ⟨⟩, fun _ => none_of (by rw [run]; simp only [computed])⟩
        | some result =>
            obtain ⟨after, results⟩ := result
            refine ⟨?_, by rintro ⟨⟩⟩
            rintro _ ⟨⟩
            obtain ⟨values, written, related⟩ := writeLiterals_rel (W := W) (M := M)
              (sound.inRange computed) (sound.outputs computed ▸ ioPrim_no_unit op)
            have checked : validate (.prim (.io op)) (top' ++ rest') [] [] = none := by
              refine validate_prim_ok known (by simpa using length) ?_
              rw [← sound.inputs computed]
              exact kinds_on_world (read.trans literals)
            refine ⟨values ++ .world after :: rest', ?_, ?_⟩
            · simp only [tprim, checked, run, computed, written, Option.map_some]
            · simp only [List.append_assoc, List.singleton_append]
              exact listRel_append related (.cons (.world (allowed _ _ literals)) relRest)

theorem prim_agree {W M key s s'} (known : (standardGamma.primitive key).isSome)
    (hs : ListRel (ValRel W M) s s') : PrimAgree W M key s s' := by
  simp only [standardGamma, Firth.Interpreter.standardPrimitive] at known
  split at known
  · exact io_agree hs
  · rw [Option.isSome_map] at known
    obtain ⟨_, found⟩ := Option.isSome_iff_exists.mp known
    exact data_agree found hs

end Firth.Compiler.LoweringCorrect
