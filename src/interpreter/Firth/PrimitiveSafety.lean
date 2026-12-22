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

variable {decls : Decls}

/-- What a data primitive must satisfy: it computes only on arguments that say
they are of its input types; its results have its output types and are well
typed inside if the arguments are, and are in range if the arguments are; and
it is total on well-typed arguments unless it says it faults. -/
structure DataPrim.Sound (decls : Decls) (primitive : DataPrim) : Prop where
  inputs : ∀ {arguments results}, primitive.eval arguments = some results →
    arguments.map Literal.dataType = primitive.inputs
  outputs : ∀ {arguments results}, primitive.eval arguments = some results →
    (∀ argument ∈ arguments, argument.WellTyped decls) →
    results.map Literal.dataType = primitive.outputs ∧ ∀ result ∈ results, result.WellTyped decls
  total : primitive.faults = false → ∀ {arguments},
    arguments.map Literal.dataType = primitive.inputs →
    (∀ argument ∈ arguments, argument.WellTyped decls) →
    ∃ results, primitive.eval arguments = some results
  inRange : ∀ {arguments results}, primitive.eval arguments = some results →
    (∀ argument ∈ arguments, argument.InRange) → ∀ result ∈ results, result.InRange

/-- The same for an I/O primitive. -/
structure IoPrim.Sound (decls : Decls) (primitive : IoPrim) : Prop where
  inputs : ∀ {world arguments result}, primitive.eval world arguments = some result →
    arguments.map Literal.dataType = primitive.inputs
  outputs : ∀ {world arguments result}, primitive.eval world arguments = some result →
    result.2.map Literal.dataType = primitive.outputs ∧ ∀ value ∈ result.2, value.WellTyped decls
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

theorem Literal.dataType_eq_seq {literal : Literal} {element : DataType} :
    literal.dataType = .seq element ↔ ∃ items, literal = .seq element items := by
  cases literal <;> simp [Literal.dataType]

theorem Literal.dataType_eq_named {literal : Literal} {type : String} :
    literal.dataType = .named type ↔ ∃ case fields, literal = .node type case fields := by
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

theorem sliceAt?_mem {α : Type} {values result : List α} {start stop : Int}
    (h : sliceAt? values start stop = some result) {element : α} (member : element ∈ result) :
    element ∈ values := by
  unfold sliceAt? at h
  split at h
  · cases h; exact List.mem_of_mem_drop (List.mem_of_mem_take member)
  · cases h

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
        Literal.dataType_eq_bool, Literal.dataType_eq_text] at $h:ident <;>
     repeat' (first
       | subst $h
       | (obtain ⟨_, _, rfl, ⟨_, rfl⟩, $h:ident⟩ := $h))))

set_option hygiene false in
/-- All but the range of the results, which each family shows for itself. -/
local macro "data_sound" : tactic =>
  `(tactic| refine ⟨by intro _ _ h; dsimp only at h; invert_eval h <;> rfl,
      by intro _ _ h _; dsimp only at h; invert_eval h <;> exact ⟨rfl, by simp⟩,
      by first
        | (intro faults; cases faults; done)
        | (intro _ _ h _; dsimp only at h ⊢; invert_types h; exact ⟨_, rfl⟩), ?_⟩)

theorem intPrim_sound (op : IntOp) : (intPrim op).Sound decls := by
  unfold intPrim; data_sound
  intro _ _ h range; dsimp only at h; invert_eval h
  rename_i computed
  have right := Literal.inRange_int.mp (range (.int _) (.head _))
  simp only [List.mem_singleton, forall_eq]
  exact Literal.inRange_int.mpr (IntOp.eval_inRange computed right)

theorem cmpPrim_sound (op : CmpOp) : (cmpPrim op).Sound decls := by
  unfold cmpPrim; data_sound
  intro _ _ h range; dsimp only at h; invert_eval h
  simp

theorem boolPrim_sound (op : BoolOp) : (boolPrim op).Sound decls := by
  cases op <;> unfold boolPrim <;> dsimp only <;> data_sound <;>
  (intro _ _ h range; dsimp only at h; invert_eval h; simp)

theorem lengthOf_inRange {α : Type} {values : List α} {length : Int}
    (h : checkedInt values.length = some length) : (Literal.int length).InRange :=
  Literal.inRange_int.mpr ((checkedInt_eq_some.mp h).2 ▸ (checkedInt_eq_some.mp h).1)

set_option hygiene false in
/-- Leaves the range of each result to show, given that of the arguments. -/
local macro "data_range" : tactic =>
  `(tactic| (intro _ _ h range; dsimp only at h; invert_eval h <;>
      simp only [List.mem_singleton, forall_eq]))

set_option hygiene false in
/-- Splits `(seqPrim element op).eval arguments = some results` into the
arguments it computes on and what it gives. -/
local macro "invert_seq" : tactic =>
  `(tactic| (intro _ _ h; dsimp only [seqPrim] at h; split at h <;>
      simp only [lengthOf, Option.ite_none_right_eq_some, Option.map_eq_some_iff,
        Option.some.injEq, reduceCtorEq] at h))

/-- The sequence operations at `element` are sound, whatever its type: what
goes into a sequence is what was in one or an argument of the element type. -/
theorem seqPrim_sound {element : DataType} (known : element.declared decls = true) (op : SeqOp) :
    (seqPrim element op).Sound decls := by
  -- A sequence made of items that are all of `element` and well typed.
  have made {items : List Literal}
      (h : ∀ item ∈ items, item.dataType = element ∧ item.WellTyped decls) :
      [Literal.seq element items].map Literal.dataType = [.seq element] ∧
        ∀ result ∈ [Literal.seq element items], result.WellTyped decls :=
    ⟨rfl, by simpa [Literal.wellTyped_seq, known] using h⟩
  have items {type : DataType} {items : List Literal}
      (h : (Literal.seq type items).WellTyped decls) := (Literal.wellTyped_seq.mp h).2
  cases op <;> constructor
  case empty.inputs => invert_seq; rfl
  case empty.outputs => invert_seq; subst h; exact fun _ => made (by simp)
  case empty.inRange => invert_seq; subst h; simp [Literal.inRange_seq]
  case empty.total =>
    intro _ arguments h _
    simp only [seqPrim, List.map_eq_nil_iff] at h
    subst h; exact ⟨_, rfl⟩
  case len.inputs => invert_seq; obtain ⟨rfl, _⟩ := h; rfl
  case len.outputs =>
    invert_seq
    obtain ⟨rfl, _, _, rfl⟩ := h
    exact fun _ => ⟨rfl, by simp⟩
  case len.inRange =>
    invert_seq
    obtain ⟨rfl, _, counted, rfl⟩ := h
    intro _; simpa using lengthOf_inRange counted
  case «at».inputs => invert_seq; obtain ⟨rfl, _⟩ := h; rfl
  case «at».outputs =>
    invert_seq
    obtain ⟨rfl, _, found, rfl⟩ := h
    intro typed
    have := items (typed _ (.tail _ (.head _))) _ (elementAt?_mem found)
    exact ⟨congrArg (fun type => [type]) this.1, by simpa using this.2⟩
  case «at».inRange =>
    invert_seq
    obtain ⟨rfl, _, found, rfl⟩ := h
    intro range
    simpa using Literal.inRange_seq.mp (range _ (.tail _ (.head _))) _ (elementAt?_mem found)
  case set.inputs => invert_seq; obtain ⟨⟨rfl, same⟩, _⟩ := h; simp only [seqPrim, List.map_cons, List.map_nil, same]; rfl
  case set.outputs =>
    invert_seq
    obtain ⟨⟨rfl, same⟩, _, found, rfl⟩ := h
    refine fun typed => made fun item member => ?_
    rcases replaceAt?_mem found member with member | rfl
    · exact items (typed _ (.tail _ (.tail _ (.head _)))) _ member
    · exact ⟨same, typed _ (by simp)⟩
  case set.inRange =>
    invert_seq
    obtain ⟨⟨rfl, same⟩, _, found, rfl⟩ := h
    intro range
    simp only [List.mem_singleton, forall_eq, Literal.inRange_seq]
    intro item member
    rcases replaceAt?_mem found member with member | rfl
    · exact Literal.inRange_seq.mp (range _ (.tail _ (.tail _ (.head _)))) _ member
    · exact range _ (by simp)
  case push.inputs => invert_seq; obtain ⟨⟨rfl, same⟩, _⟩ := h; simp only [seqPrim, List.map_cons, List.map_nil, same]; rfl
  case push.outputs =>
    invert_seq
    obtain ⟨⟨rfl, same⟩, rfl⟩ := h
    refine fun typed => made fun item member => ?_
    rcases List.mem_append.mp member with member | member
    · exact items (typed _ (.tail _ (.head _))) _ member
    · rw [List.mem_singleton] at member; subst member
      exact ⟨same, typed _ (by simp)⟩
  case push.inRange =>
    invert_seq
    obtain ⟨⟨rfl, same⟩, rfl⟩ := h
    intro range
    simp only [List.mem_singleton, forall_eq, Literal.inRange_seq]
    intro item member
    rcases List.mem_append.mp member with member | member
    · exact Literal.inRange_seq.mp (range _ (.tail _ (.head _))) _ member
    · rw [List.mem_singleton] at member; subst member
      exact range _ (by simp)
  case push.total =>
    intro _ arguments h _
    simp only [seqPrim, List.map_eq_cons_iff, List.map_eq_nil_iff, Literal.dataType_eq_seq] at h
    obtain ⟨_, _, rfl, same, _, _, rfl, ⟨_, rfl⟩, rfl⟩ := h
    exact ⟨_, by simp only [seqPrim, same, and_self, if_true]; rfl⟩
  case slice.inputs => invert_seq; obtain ⟨rfl, _⟩ := h; rfl
  case slice.outputs =>
    invert_seq
    obtain ⟨rfl, _, found, rfl⟩ := h
    exact fun typed => made fun item member =>
      items (typed _ (.tail _ (.tail _ (.head _)))) _ (sliceAt?_mem found member)
  case slice.inRange =>
    invert_seq
    obtain ⟨rfl, _, found, rfl⟩ := h
    intro range
    simp only [List.mem_singleton, forall_eq, Literal.inRange_seq]
    exact fun item member =>
      Literal.inRange_seq.mp (range _ (.tail _ (.tail _ (.head _)))) _ (sliceAt?_mem found member)
  case concat.inputs => invert_seq; obtain ⟨⟨rfl, rfl⟩, _⟩ := h; rfl
  case concat.outputs =>
    invert_seq
    obtain ⟨⟨rfl, rfl⟩, rfl⟩ := h
    refine fun typed => made fun item member => ?_
    simp only [List.mem_cons, List.not_mem_nil, or_false, forall_eq_or_imp, forall_eq] at typed
    rcases List.mem_append.mp member with member | member
    · exact items typed.2 _ member
    · exact items typed.1 _ member
  case concat.inRange =>
    invert_seq
    obtain ⟨⟨rfl, rfl⟩, rfl⟩ := h
    intro range
    simp only [List.mem_cons, List.not_mem_nil, or_false, forall_eq_or_imp, forall_eq,
      Literal.inRange_seq] at range ⊢
    intro item member
    rcases List.mem_append.mp member with member | member
    · exact range.2 _ member
    · exact range.1 _ member
  case concat.total =>
    intro _ arguments h _
    simp only [seqPrim, List.map_eq_cons_iff, List.map_eq_nil_iff, Literal.dataType_eq_seq] at h
    obtain ⟨_, _, rfl, ⟨_, rfl⟩, _, _, rfl, ⟨_, rfl⟩, rfl⟩ := h
    exact ⟨_, by simp only [seqPrim, and_self, if_true]; rfl⟩

  all_goals intro faults; cases faults

theorem textPrim_sound (op : TextOp) : (textPrim op).Sound decls := by
  cases op <;> unfold textPrim <;> dsimp only <;> data_sound
  case len => data_range; exact lengthOf_inRange (by assumption)
  case «at» => data_range; exact Literal.inRange_int.mpr (byte_inRange _)
  case toBytes =>
    data_range
    refine Literal.inRange_intSeq.mpr fun value member => ?_
    obtain ⟨byte, -, rfl⟩ := List.mem_map.mp member
    exact byte_inRange byte
  all_goals data_range; trivial

theorem eqPrim_sound (type : DataType) : (eqPrim type).Sound decls := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro _ _ h; dsimp only [eqPrim] at h; split at h
    · simp only [Option.ite_none_right_eq_some] at h; simp [eqPrim, h.1.1, h.1.2]
    · cases h
  · intro _ _ h _; dsimp only [eqPrim] at h; split at h
    · simp only [Option.ite_none_right_eq_some, Option.some.injEq] at h
      obtain ⟨_, rfl⟩ := h
      exact ⟨rfl, by simp⟩
    · cases h
  · intro _ _ h _
    simp only [eqPrim, List.map_eq_cons_iff, List.map_eq_nil_iff] at h
    obtain ⟨_, _, rfl, right, _, _, rfl, left, rfl⟩ := h
    exact ⟨_, by simp only [eqPrim, left, right, and_self, if_true]; rfl⟩
  · intro _ _ h _; dsimp only [eqPrim] at h; split at h
    · simp only [Option.ite_none_right_eq_some, Option.some.injEq] at h
      obtain ⟨_, rfl⟩ := h
      simp
    · cases h

/-! A key's numbers name a case and a field by where the declaration has them,
so the four operations agree on what is there. -/

theorem makePrim_sound {type : String} {case : Nat} {types : List DataType}
    (found : decls.fields? type case = some types) : (makePrim type case types).Sound decls := by
  constructor
  · intro _ _ h; simp only [makePrim, Option.ite_none_right_eq_some] at h; exact h.1
  · intro arguments _ h typed
    simp only [makePrim, Option.ite_none_right_eq_some, Option.some.injEq] at h
    obtain ⟨same, rfl⟩ := h
    refine ⟨rfl, ?_⟩
    simp only [List.mem_singleton, forall_eq, Literal.wellTyped_node]
    exact ⟨by rw [found, List.map_reverse, same, List.reverse_reverse],
      fun field member => typed field (List.mem_reverse.mp member)⟩
  · intro _ _ same _; exact ⟨_, if_pos same⟩
  · intro _ _ h range
    simp only [makePrim, Option.ite_none_right_eq_some, Option.some.injEq] at h
    obtain ⟨_, rfl⟩ := h
    simp only [List.mem_singleton, forall_eq, Literal.inRange_node]
    exact ⟨(Decls.fields?_some found).1,
      fun field member => range field (List.mem_reverse.mp member)⟩

theorem casePrim_sound (type : String) : (casePrim type).Sound decls := by
  constructor
  · intro _ _ h; dsimp only [casePrim] at h; split at h
    · simp only [Option.ite_none_right_eq_some] at h; obtain ⟨rfl, _⟩ := h; rfl
    · cases h
  · intro _ _ h _; dsimp only [casePrim] at h; split at h
    · simp only [Option.ite_none_right_eq_some, Option.some.injEq] at h
      obtain ⟨_, rfl⟩ := h; exact ⟨rfl, by simp⟩
    · cases h
  · intro _ _ h _
    simp only [casePrim, List.map_eq_cons_iff, List.map_eq_nil_iff, Literal.dataType_eq_named] at h
    obtain ⟨_, _, rfl, ⟨_, _, rfl⟩, rfl⟩ := h
    exact ⟨_, if_pos rfl⟩
  · intro _ _ h range; dsimp only [casePrim] at h; split at h
    · simp only [Option.ite_none_right_eq_some, Option.some.injEq] at h
      obtain ⟨_, rfl⟩ := h
      have := (Literal.inRange_node.mp (range _ (.head _))).1
      simp only [List.mem_singleton, forall_eq, Literal.inRange_int]
      unfold keyNumberBound at this; unfold InInt64; omega
    · cases h

/-- The one case of a type with no more than one. -/
theorem Decls.fields?_unique {type : String} {left right : Nat} {lefts rights : List DataType}
    (one : ¬ 1 < decls.caseCount type) (first : decls.fields? type left = some lefts)
    (second : decls.fields? type right = some rights) : left = right := by
  have := (Decls.fields?_some first).2
  have := (Decls.fields?_some second).2
  omega

theorem getPrim_sound {type : String} {case field : Nat} {types : List DataType}
    {result : DataType} (found : decls.fields? type case = some types)
    (present : types[field]? = some result) :
    (getPrim type case field result (decls.caseCount type)).Sound decls := by
  constructor
  · intro _ _ h; dsimp only [getPrim] at h; split at h
    · simp only [Option.ite_none_right_eq_some] at h; obtain ⟨⟨rfl, _⟩, _⟩ := h; rfl
    · cases h
  · intro _ _ h typed; dsimp only [getPrim] at h; split at h
    · simp only [Option.ite_none_right_eq_some, Option.map_eq_some_iff] at h
      obtain ⟨⟨rfl, rfl⟩, value, read, rfl⟩ := h
      have node := Literal.wellTyped_node.mp (typed _ (.head _))
      rw [found, Option.some.injEq] at node
      rw [node.1, List.getElem?_map, read, Option.map_some, Option.some.injEq] at present
      exact ⟨by simp [getPrim, present], by simpa using node.2 _ (List.mem_of_getElem? read)⟩
    · cases h
  · intro faults _ h typed
    simp only [getPrim, List.map_eq_cons_iff, List.map_eq_nil_iff, Literal.dataType_eq_named] at h
    obtain ⟨_, _, rfl, ⟨actual, fields, rfl⟩, rfl⟩ := h
    have node := Literal.wellTyped_node.mp (typed _ (.head _))
    cases Decls.fields?_unique (of_decide_eq_false faults) node.1 found
    rw [found, Option.some.injEq] at node
    rw [node.1, List.getElem?_map, Option.map_eq_some_iff] at present
    obtain ⟨value, read, _⟩ := present
    exact ⟨[value], by simp [getPrim, read]⟩
  · intro _ _ h range; dsimp only [getPrim] at h; split at h
    · simp only [Option.ite_none_right_eq_some, Option.map_eq_some_iff] at h
      obtain ⟨_, _, read, rfl⟩ := h
      simpa using (Literal.inRange_node.mp (range _ (.head _))).2 _ (List.mem_of_getElem? read)
    · cases h

theorem putPrim_sound {type : String} {case field : Nat} {types : List DataType}
    {value : DataType} (found : decls.fields? type case = some types)
    (present : types[field]? = some value) :
    (putPrim type case field value (decls.caseCount type)).Sound decls := by
  constructor
  · intro _ _ h; dsimp only [putPrim] at h; split at h
    · simp only [Option.ite_none_right_eq_some] at h
      obtain ⟨⟨rfl, _, same, _⟩, _⟩ := h
      simp only [putPrim, List.map_cons, List.map_nil, same]; rfl
    · cases h
  · intro _ _ h typed; dsimp only [putPrim] at h; split at h
    · simp only [Option.ite_none_right_eq_some, Option.some.injEq] at h
      obtain ⟨⟨rfl, rfl, same, inside⟩, rfl⟩ := h
      have node := Literal.wellTyped_node.mp (typed _ (.tail _ (.head _)))
      refine ⟨rfl, ?_⟩
      simp only [List.mem_singleton, forall_eq, Literal.wellTyped_node]
      refine ⟨?_, fun item member => ?_⟩
      · rw [found, Option.some.injEq] at node
        rw [found, List.map_set, ← node.1, same, Option.some.injEq]
        obtain ⟨inside, rfl⟩ := List.getElem?_eq_some_iff.mp present
        exact (List.set_getElem_self inside).symm
      · rcases List.mem_or_eq_of_mem_set member with member | rfl
        · exact node.2 _ member
        · exact typed _ (.head _)
    · cases h
  · intro faults _ h typed
    simp only [putPrim, List.map_eq_cons_iff, List.map_eq_nil_iff, Literal.dataType_eq_named] at h
    obtain ⟨new, _, rfl, same, _, _, rfl, ⟨actual, fields, rfl⟩, rfl⟩ := h
    have node := Literal.wellTyped_node.mp (typed _ (.tail _ (.head _)))
    cases Decls.fields?_unique (of_decide_eq_false faults) node.1 found
    rw [found, Option.some.injEq] at node
    have inside : field < fields.length := by
      have := (List.getElem?_eq_some_iff.mp present).1
      rwa [node.1, List.length_map] at this
    exact ⟨_, if_pos ⟨rfl, rfl, same, inside⟩⟩
  · intro _ _ h range; dsimp only [putPrim] at h; split at h
    · simp only [Option.ite_none_right_eq_some, Option.some.injEq] at h
      obtain ⟨⟨_, rfl, _⟩, rfl⟩ := h
      have node := Literal.inRange_node.mp (range _ (.tail _ (.head _)))
      simp only [List.mem_singleton, forall_eq, Literal.inRange_node]
      refine ⟨node.1, fun item member => ?_⟩
      rcases List.mem_or_eq_of_mem_set member with member | rfl
      · exact node.2 _ member
      · exact range _ (.head _)
    · cases h

theorem nodePrim_sound {op : NodeOp} {type : String} {case : Nat} {primitive : DataPrim}
    (h : nodePrim decls op type case = some primitive) : primitive.Sound decls := by
  obtain ⟨types, found, h⟩ := Option.bind_eq_some_iff.mp h
  cases op with
  | make => cases h; exact makePrim_sound found
  | get field =>
      obtain ⟨_, present, rfl⟩ := Option.map_eq_some_iff.mp h
      exact getPrim_sound found present
  | put field =>
      obtain ⟨_, present, rfl⟩ := Option.map_eq_some_iff.mp h
      exact putPrim_sound found present

/-- No premise about the declarations is needed: a type nobody declared, and
one with no finite value, are types without values. -/
theorem dataPrim_sound {key : PrimKey} {primitive : DataPrim}
    (h : dataPrim decls key = some primitive) : primitive.Sound decls := by
  unfold dataPrim at h
  split at h
  · cases h; exact intPrim_sound _
  · cases h; exact cmpPrim_sound _
  · cases h; exact boolPrim_sound _
  · split at h
    · cases h; exact eqPrim_sound _
    · cases h
  · split at h
    · rename_i known; cases h; exact seqPrim_sound known _
    · cases h
  · cases h; exact textPrim_sound _
  · exact nodePrim_sound h
  · split at h
    · cases h; exact casePrim_sound _
    · cases h
  · cases h
  · cases h

theorem ioPrim_sound (op : IoOp) : (ioPrim op).Sound decls := by
  cases op <;> unfold ioPrim <;> dsimp only <;> refine ⟨?_, ?_, ?_, ?_⟩
  all_goals first
    | (intro _ _ _ h; dsimp only at h; invert_eval h <;> rfl)
    | (intro _ _ _ h; dsimp only at h; invert_eval h <;> exact ⟨rfl, by simp⟩)
    | (intro faults; cases faults; done)
    | (intro _ _ _ h; dsimp only at h ⊢; invert_types h; exact ⟨_, rfl⟩)
    | (intro _ _ _ h; dsimp only at h; invert_eval h <;> simp; done)
    | skip
  case argCount.refine_4 =>
    intro world _ _ h; dsimp only at h; invert_eval h
    rename_i counted
    simp only [List.mem_singleton, forall_eq, Literal.inRange_int]
    unfold Firth.World.State.argCount at counted
    split at counted
    · cases counted; unfold InInt64; omega
    · cases counted

/-! ## From data to stacks -/

section

variable {gamma : Gamma} {dictionary : Dictionary}
  (literalTypes : ∀ literal, gamma.literalType literal =
    if literal.wellTyped decls then some (.data literal.dataType) else none)
include literalTypes

theorem literal_typing {literal : Literal} (typed : literal.WellTyped decls) :
    ValueTyping gamma dictionary (.literal literal) literal.dataType.value :=
  .literal ((literalTypes literal).trans (if_pos typed))

theorem valueTyping_data {value : Value} {type : DataType}
    (typing : ValueTyping gamma dictionary value type.value) :
    ∃ literal, value = .literal literal ∧ literal.dataType = type ∧ literal.WellTyped decls := by
  cases typing with
  | literal h =>
      rw [literalTypes, Option.ite_none_right_eq_some, Option.some.injEq,
        BaseType.data.injEq] at h
      exact ⟨_, rfl, h.2, h.1⟩

theorem valuesTyping_literals {literals : List Literal}
    (typed : ∀ literal ∈ literals, literal.WellTyped decls) :
    ValuesTyping gamma dictionary (literals.map .literal)
      (literals.map fun literal => literal.dataType.value) := by
  induction literals with
  | nil => exact .nil
  | cons literal _ ih =>
      exact .cons (literal_typing literalTypes (typed _ (.head _)))
        (ih fun _ member => typed _ (.tail _ member))

theorem valuesTyping_append_world {literals : List Literal}
    (typed : ∀ literal ∈ literals, literal.WellTyped decls) (state : Firth.World.State) :
    ValuesTyping gamma dictionary (literals.map .literal ++ [.world state])
      (literals.map (fun literal => literal.dataType.value) ++ [.base .world .linear]) := by
  induction literals with
  | nil => exact .cons .world .nil
  | cons literal _ ih =>
      exact .cons (literal_typing literalTypes (typed _ (.head _)))
        (ih fun _ member => typed _ (.tail _ member))

theorem literals?_of_typing : ∀ {types : List DataType} {arguments : List Value},
    ValuesTyping gamma dictionary arguments (types.map DataType.value) →
    ∃ literals, literals? arguments = some literals ∧ literals.map Literal.dataType = types ∧
      ∀ literal ∈ literals, literal.WellTyped decls
  | [], _, .nil => ⟨[], rfl, rfl, by simp⟩
  | _ :: _, _, .cons head tail => by
      obtain ⟨literal, rfl, rfl, typed⟩ := valueTyping_data literalTypes head
      obtain ⟨literals, read, rfl, rest⟩ := literals?_of_typing tail
      exact ⟨literal :: literals, by simp [literals?, read], rfl,
        List.forall_mem_cons.mpr ⟨typed, rest⟩⟩

theorem literalsOnWorld?_of_typing : ∀ {types : List DataType} {arguments : List Value},
    ValuesTyping gamma dictionary arguments
      (types.map DataType.value ++ [.base .world .linear]) →
    ∃ literals state, literalsOnWorld? arguments = some (literals, state) ∧
      literals.map Literal.dataType = types
  | [], _, .cons head .nil => by cases head; exact ⟨[], _, rfl, rfl⟩
  | _ :: _, _, .cons head tail => by
      obtain ⟨literal, rfl, rfl, _⟩ := valueTyping_data literalTypes head
      obtain ⟨literals, state, read, rfl⟩ := literalsOnWorld?_of_typing tail
      exact ⟨literal :: literals, state, by simp [literalsOnWorld?, read], rfl⟩

theorem DataPrim.Sound.toSpec {primitive : DataPrim} (sound : primitive.Sound decls) :
    primitive.toSpec.Sound gamma dictionary := by
  intro σ arguments typing
  have closed (types : List DataType) :
      (types.map DataType.value).map (·.subst σ) = types.map DataType.value := by
    simp [Function.comp_def, DataType.value, ValueType.subst]
  simp only [DataPrim.toSpec, closed] at typing ⊢
  obtain ⟨literals, read, types, typed⟩ := literals?_of_typing literalTypes typing
  simp only [read, Option.map_eq_some_iff]
  constructor
  · rintro _ ⟨results, computed, rfl⟩
    have outputs := sound.outputs computed typed
    rw [← outputs.1, List.map_map]
    exact valuesTyping_literals literalTypes outputs.2
  · intro faults
    obtain ⟨results, computed⟩ := sound.total faults types typed
    exact ⟨_, results, computed, rfl⟩

theorem IoPrim.Sound.toSpec {primitive : IoPrim} (sound : primitive.Sound decls) :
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
    have outputs := sound.outputs computed
    rw [← outputs.1, List.map_map]
    exact valuesTyping_append_world literalTypes outputs.2 next
  · intro faults
    obtain ⟨result, computed⟩ := sound.total faults types
    exact ⟨_, result, computed, rfl⟩

/-- Every primitive of `standardGamma` is sound, at a registry with the same
literal types: a typing may be one under another registry. -/
theorem standardPrimitive_sound {key : PrimKey} {specification : PrimitiveSpec}
    (h : standardPrimitive decls key = some specification) : specification.Sound gamma dictionary := by
  unfold standardPrimitive at h
  split at h
  · cases h; exact (ioPrim_sound _).toSpec literalTypes
  · obtain ⟨primitive, found, rfl⟩ := Option.map_eq_some_iff.mp h
    exact (dataPrim_sound found).toSpec literalTypes

end

/-! ## Running a primitive -/

theorem standardPrimitive_of_data {key : PrimKey} {primitive : DataPrim}
    (h : dataPrim decls key = some primitive) : standardPrimitive decls key = some primitive.toSpec := by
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

theorem DataPrim.toSpec_delta {primitive : DataPrim} (sound : primitive.Sound decls)
    {arguments results : List Literal} (computed : primitive.eval arguments = some results)
    (rest : Stack) :
    primitive.toSpec.delta (arguments.map .literal ++ rest) =
      some (results.map .literal ++ rest) := by
  have length : primitive.toSpec.inputs.length = (arguments.map Value.literal).length := by
    simp [DataPrim.toSpec, ← sound.inputs computed]
  simp only [PrimitiveSpec.delta, length, splitTop_of_append]
  simp only [DataPrim.toSpec, literals?_literals, computed, Option.map_some]

theorem IoPrim.toSpec_delta {primitive : IoPrim} (sound : primitive.Sound decls)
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

theorem standardGamma_literalTypingSound : LiteralTypingSound (standardGamma decls) := by
  intro literal h
  simp only [standardGamma, Option.ite_none_right_eq_some, Option.some.injEq,
    BaseType.data.injEq] at h
  exact Literal.dataType_eq_bool.mp h.2

/-- `standardGamma` satisfies both premises of progress and preservation:
every primitive preserves every instance of its declared stack, and every
primitive not declared `faults := true` is total on it. -/
theorem standardGamma_primitivesWellFormed (dictionary : Dictionary) :
    PrimitivesWellFormed (standardGamma decls) dictionary :=
  primitivesWellFormed_of_sound fun _ _ found =>
    standardPrimitive_sound (fun _ => rfl) found

/-- Progress for `standardGamma`: a well-typed configuration with program left
either steps or stops at a primitive fault. `standardGamma_faults_iff` lists
the primitives that may fault. -/
theorem standardGamma_progress (dictionary : Dictionary) (costs : CostTable)
    (dictionaryWellTyped : DictionaryWellTyped (standardGamma decls) dictionary) {config : Config}
    (typed : TypedConfig (standardGamma decls) dictionary config) (nonempty : config.program ≠ .empty) :
    (∃ next, HasSuccessor (standardGamma decls) dictionary costs config next) ∨
      PrimitiveFault (standardGamma decls) dictionary costs config :=
  progress (standardGamma decls) dictionary costs standardGamma_literalTypingSound dictionaryWellTyped
    (standardGamma_primitivesWellFormed dictionary) typed nonempty

/-- Type safety: a well-typed configuration under a well-typed dictionary
either has finished, steps to a configuration that is again well typed, or
stops at a primitive fault. No premise about primitives remains. -/
theorem standardGamma_typeSafety (dictionary : Dictionary) (costs : CostTable)
    (dictionaryWellTyped : DictionaryWellTyped (standardGamma decls) dictionary) {config : Config}
    (typed : TypedConfig (standardGamma decls) dictionary config) (nonempty : config.program ≠ .empty) :
    (∃ next, HasSuccessor (standardGamma decls) dictionary costs config next ∧
      TypedConfig (standardGamma decls) dictionary next) ∨
      PrimitiveFault (standardGamma decls) dictionary costs config := by
  rcases standardGamma_progress dictionary costs dictionaryWellTyped typed nonempty with
    ⟨next, successor⟩ | fault
  · exact .inl ⟨next, successor, preservation (standardGamma decls) dictionary costs dictionaryWellTyped
      (standardGamma_primitivesWellFormed dictionary).1 typed successor⟩
  · exact .inr fault

/-- The primitives that may fault: integer arithmetic (a result outside `i64`
or a zero divisor); a length of 2^63 or more; an index, a slice or a byte out of
range; a field of the wrong case, at a type that has more than one; and 2^63 or more arguments. No other I/O primitive faults: a
file that cannot be read or written and the end of input are results. -/
theorem standardGamma_faults_iff {key : Prim} {specification : PrimitiveSpec}
    (h : (standardGamma decls).primitive key = some specification) :
    specification.faults = true ↔
      (∃ op, key = .int op) ∨ (∃ type, key = .seq .len type ∨ key = .seq .at type ∨
        key = .seq .set type ∨ key = .seq .slice type) ∨ key = .text .len ∨ key = .text .at ∨ key = .text .slice ∨
        key = .text .fromBytes ∨ key = .io .argCount ∨
        ∃ type case field, 1 < decls.caseCount type ∧
          (key = .node (.get field) type case ∨ key = .node (.put field) type case) := by
  simp only [standardGamma, standardPrimitive] at h
  split at h
  · rename_i op; cases h; cases op <;> simp [ioPrim, IoPrim.toSpec]
  · obtain ⟨primitive, found, rfl⟩ := Option.map_eq_some_iff.mp h
    unfold dataPrim at found
    split at found
    · cases found; simp [DataPrim.toSpec, intPrim]
    · cases found; simp [DataPrim.toSpec, cmpPrim]
    · rename_i op _; cases found; cases op <;> simp [DataPrim.toSpec, boolPrim]
    · split at found <;> cases found; simp [DataPrim.toSpec, eqPrim]
    · rename_i op _ _; split at found <;> cases found
      cases op <;> simp [DataPrim.toSpec, seqPrim]
    · rename_i op _; cases found; cases op <;> simp [DataPrim.toSpec, textPrim]
    · rename_i op type case _
      obtain ⟨types, -, found⟩ := Option.bind_eq_some_iff.mp found
      cases op with
      | make => cases found; simp [DataPrim.toSpec, makePrim]
      | get field =>
          obtain ⟨_, -, rfl⟩ := Option.map_eq_some_iff.mp found
          simp [DataPrim.toSpec, getPrim]
      | put field =>
          obtain ⟨_, -, rfl⟩ := Option.map_eq_some_iff.mp found
          simp [DataPrim.toSpec, putPrim]
    · split at found <;> cases found; simp [DataPrim.toSpec, casePrim]
    · cases found
    · cases found

/-! ## The fault flags are needed

Mutants of `standardGamma` that drop a `faults` flag are not well formed. -/

/-- `standardGamma` with `key` declared total. -/
def unflagged (key : PrimKey) (decls : Decls := []) : Gamma :=
  { standardGamma decls with
    primitive := fun other => ((standardGamma decls).primitive other).map fun specification =>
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
  obtain ⟨values, long⟩ : ∃ values : List Int, ¬ InInt64 (values.length : Int) :=
    ⟨List.replicate 9223372036854775808 0, by
      rw [List.length_replicate]; unfold InInt64; omega⟩
  obtain ⟨result, computed⟩ := total (.seq .len .int) _ StackType.row
    [.literal (.intSeq values)] rfl rfl
    (.cons (.literal (if_pos (Literal.intSeq_wellTyped [] values))) .empty)
  have fault : lengthOf (values.map Literal.int) = none := by
    simp only [lengthOf, checkedInt, List.length_map, if_neg long, Option.map_none]
  have ran : (seqPrim .int .len).eval [.intSeq values] = lengthOf (values.map Literal.int) := rfl
  have stuck : PrimitiveSpec.delta { (seqPrim .int .len).toSpec with faults := false }
      [.literal (.intSeq values)] = none := by
    show ((((seqPrim .int .len).eval [.intSeq values]).map (·.map Value.literal)).map (· ++ [])) = _
    rw [ran, fault]; rfl
  cases stuck.symm.trans computed

/-- Reading a field of case 1 refuses a value of case 0, `Option Int`'s
`none`, so a type with two cases needs the flag. -/
theorem unflagged_get_not_total :
    let decls := [⟨"Option(Int)", [⟨"none", []⟩, ⟨"some", [("value", .int)]⟩]⟩]
    ¬ PrimitivesTotal (unflagged (.node (.get 0) "Option(Int)" 1) decls) emptyDictionary := by
  intro decls total
  obtain ⟨result, computed⟩ := total (.node (.get 0) "Option(Int)" 1) _ StackType.row
    [.literal (.node "Option(Int)" 0 [])] rfl rfl (.cons (.literal rfl) .empty)
  revert computed
  simp only [if_pos]
  intro computed
  cases computed

end Firth.Interpreter
