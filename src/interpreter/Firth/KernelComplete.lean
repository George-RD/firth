import Firth.KernelCheck

/-!
# Every typed program passes the kernel checker

`checkProgram_iff`: the programs `checkProgram` accepts with some list of
choices are exactly those with a typing. So a refusal is the fault of the
choices or of the program, never of the checker.
-/

namespace Firth.Interpreter

/-- Every binding is what `σ` gives. -/
def Bindings.Agrees (found : Bindings) (σ : RowSubst) : Prop :=
  ∀ name stack, found.lookup name = some stack → stack = σ name

mutual
  theorem bindType_agrees (σ : RowSubst) : (type : ValueType) → (found : Bindings) → found.Agrees σ →
      (bindType type (type.subst σ) found).Agrees σ ∧
        ∀ name, (name ∈ type.rows ∨ (found.lookup name).isSome) →
          ((bindType type (type.subst σ) found).lookup name).isSome
    | .base _ _, found, agrees => by simpa [bindType, ValueType.subst, ValueType.rows] using agrees
    | .quotation input output _, found, agrees => by
        obtain ⟨first, has⟩ := bindStack_agrees σ input found agrees
        obtain ⟨second, has'⟩ := bindStack_agrees σ output _ first
        simp only [bindType, ValueType.subst, ValueType.rows, List.mem_append]
        refine ⟨second, fun name which => has' name ?_⟩
        rcases which with (inInput | inOutput) | already
        · exact .inr (has name (.inl inInput))
        · exact .inl inOutput
        · exact .inr (has name (.inr already))
  theorem bindStack_agrees (σ : RowSubst) : (stack : StackType) → (found : Bindings) → found.Agrees σ →
      (bindStack stack (stack.subst σ) found).Agrees σ ∧
        ∀ name, (name ∈ stack.rows ∨ (found.lookup name).isSome) →
          ((bindStack stack (stack.subst σ) found).lookup name).isSome
    | .row row, found, agrees => by
        simp only [bindStack, StackType.subst, StackType.rows, List.mem_singleton]
        split
        · rename_i known
          refine ⟨agrees, fun name which => ?_⟩
          rcases which with rfl | already
          · simp [known]
          · exact already
        · refine ⟨fun name stack here => ?_, fun name which => ?_⟩
          · simp only [List.lookup] at here
            split at here
            · rename_i same
              cases here
              rw [eq_of_beq same]
            · exact agrees _ _ here
          · simp only [List.lookup]
            split
            · rfl
            · rename_i other
              rcases which with rfl | already
              · simp at other
              · exact already
    | .snoc rest value, found, agrees => by
        obtain ⟨first, has⟩ := bindStack_agrees σ rest found agrees
        obtain ⟨second, has'⟩ := bindType_agrees σ value _ first
        simp only [bindStack, StackType.subst, StackType.rows, List.mem_append]
        refine ⟨second, fun name which => has' name ?_⟩
        rcases which with (inRest | inValue) | already
        · exact .inr (has name (.inl inRest))
        · exact .inl inValue
        · exact .inr (has name (.inr already))
end

theorem lookup_zip_map (σ : RowSubst) (name : String) : ∀ rows : List String,
    (rows.zip (rows.map σ)).lookup name = if name ∈ rows then some (σ name) else none
  | [] => rfl
  | row :: rows => by
      simp only [List.map_cons, List.zip_cons_cons, List.lookup, lookup_zip_map σ name rows, List.mem_cons]
      by_cases same : name = row
      · subst same; simp
      · simp [same, beq_eq_false_iff_ne.mpr same]

theorem zip_map_append (σ : RowSubst) (rest : Choices) : ∀ rows : List String,
    rows.zip (rows.map σ ++ rest) = rows.zip (rows.map σ)
  | [] => rfl
  | row :: rows => by simp [zip_map_append σ rest rows]

theorem instantiate_complete (atom : Atom) (input output : StackType) (σ : RowSubst) (rest : Choices) :
    instantiate atom input output (input.subst σ) ((outputRows input output).map σ ++ rest) =
      .ok (output.subst σ, rest) := by
  obtain ⟨agrees, has⟩ := bindStack_agrees σ input [] (fun _ _ h => by simp at h)
  have zipped := zip_map_append σ rest (outputRows input output)
  have onRows : ∀ name, name ∈ input.rows ∨ name ∈ output.rows →
      Bindings.on ((outputRows input output).zip ((outputRows input output).map σ ++ rest) ++
        bindStack input (input.subst σ) []) name = σ name := by
    intro name which
    rw [zipped]
    simp only [Bindings.on, List.lookup_append, lookup_zip_map]
    by_cases free : name ∈ outputRows input output
    · simp [free]
    · have inInput : name ∈ input.rows := by
        rcases which with h | h
        · exact h
        · simp only [outputRows, List.mem_eraseDups, List.mem_filter, not_and] at free
          simpa using free h
      have known := has name (.inl inInput)
      obtain ⟨stack, here⟩ := Option.isSome_iff_exists.mp known
      simp only [free, if_false, Option.none_or, here]
      exact agrees _ _ here
  have inputSame := StackType.subst_congr input fun name here => onRows name (.inl here)
  have outputSame := StackType.subst_congr output fun name here => onRows name (.inr here)
  simp only [instantiate, List.length_take, List.length_append, List.length_map]
  rw [if_pos (by omega), if_pos inputSame, outputSame]
  simp

mutual
  theorem checkProgram_complete {Γ : Gamma} {D : Dictionary} : (program : Program) →
      ∀ {input output : StackType}, ProgramTyping Γ D program input output →
        ∃ choices : Choices, ∀ rest, checkProgram Γ D program input (choices ++ rest) = .ok (output, rest)
    | .empty, _, _, typing => by cases typing; exact ⟨[], fun _ => rfl⟩
    | .cons head tail, _, _, typing => by
        cases typing with
        | cons headTyping tailTyping =>
          obtain ⟨first, accepts⟩ := checkAtom_complete head headTyping
          obtain ⟨second, accepts'⟩ := checkProgram_complete tail tailTyping
          exact ⟨first ++ second, fun rest => by
            simp only [checkProgram, List.append_assoc, accepts, accepts']⟩

  theorem checkAtom_complete {Γ : Gamma} {D : Dictionary} : (atom : Atom) →
      ∀ {input output : StackType}, AtomTyping Γ D atom input output →
        ∃ choices : Choices, ∀ rest, checkAtom Γ D atom input (choices ++ rest) = .ok (output, rest)
    | .lit _, _, _, typing => by
        cases typing with | lit h => exact ⟨[], fun _ => by simp [checkAtom, h]⟩
    | .push value, _, _, typing => by
        cases typing with
        | push h =>
          obtain ⟨choices, accepts⟩ := checkValue_complete value h
          exact ⟨choices, fun rest => by simp [checkAtom, accepts]⟩
    | .quotation body, _, _, typing => by
        cases typing with
        | @quotation _ input _ _ h =>
          obtain ⟨choices, accepts⟩ := checkProgram_complete body h
          exact ⟨input :: choices, fun rest => by simp [checkAtom, accepts]⟩
    | .dup, _, _, typing => by cases typing with | dup h => exact ⟨[], fun _ => by simp [checkAtom, h]⟩
    | .drop, _, _, typing => by cases typing with | drop h => exact ⟨[], fun _ => by simp [checkAtom, h]⟩
    | .swap, _, _, typing => by cases typing; exact ⟨[], fun _ => by simp [checkAtom]⟩
    | .pick _, _, _, typing => by
        cases typing with | pick h many => exact ⟨[], fun _ => by simp [checkAtom, h, many]⟩
    | .roll _, _, _, typing => by cases typing with | roll h => exact ⟨[], fun _ => by simp [checkAtom, h]⟩
    | .dip, _, _, typing => by cases typing; exact ⟨[], fun _ => by simp [checkAtom]⟩
    | .call, _, _, typing => by cases typing; exact ⟨[], fun _ => by simp [checkAtom]⟩
    | .compose, _, _, typing => by cases typing; exact ⟨[], fun _ => by simp [checkAtom]⟩
    | .quote, _, _, typing => by
        cases typing with | @quote _ frame _ => exact ⟨[frame], fun _ => by simp [checkAtom]⟩
    | .ifThenElse, _, _, typing => by cases typing; exact ⟨[], fun _ => by simp [checkAtom]⟩
    | .word name, _, _, typing => by
        cases typing with
        | word h =>
          obtain ⟨entry, σ, known, rfl, rfl⟩ := h
          exact ⟨_, fun rest => by simp only [checkAtom, known]; exact instantiate_complete _ _ _ σ rest⟩
    | .prim key, _, _, typing => by
        cases typing with
        | prim h =>
          obtain ⟨specification, σ, known, rfl, rfl⟩ := h
          exact ⟨_, fun rest => by simp only [checkAtom, known]; exact instantiate_complete _ _ _ σ rest⟩

  theorem checkValue_complete {Γ : Gamma} {D : Dictionary} : (value : Value) →
      ∀ {type : ValueType}, ValueTyping Γ D value type →
        ∃ choices : Choices, ∀ rest, checkValue Γ D value (choices ++ rest) = .ok (type, rest)
    | .literal _, _, typing => by cases typing with | literal h => exact ⟨[], fun _ => by simp [checkValue, h]⟩
    | .world _, _, typing => by cases typing; exact ⟨[], fun _ => by simp [checkValue]⟩
    | .quotation body _, _, typing => by
        cases typing with
        | @quotation _ input _ h =>
          obtain ⟨choices, accepts⟩ := checkProgram_complete body h
          exact ⟨input :: choices, fun rest => by simp [checkValue, accepts]⟩
end

/-- The checker accepts some certificate of exactly the programs with a typing. -/
theorem checkProgram_iff {Γ : Gamma} {D : Dictionary} {program : Program} {input output : StackType} :
    (∃ choices, checkProgram Γ D program input choices = .ok (output, [])) ↔
      ProgramTyping Γ D program input output :=
  ⟨fun ⟨_, accepted⟩ => checkProgram_sound program accepted, fun typing =>
    let ⟨choices, accepts⟩ := checkProgram_complete program typing
    ⟨choices, by simpa using accepts []⟩⟩

end Firth.Interpreter
