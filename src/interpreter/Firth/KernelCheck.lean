import Firth.SpecTyping

/-!
# A checker for the kernel's typing judgement

`checkProgram Γ D program input choices` computes the output stack type of
`program` on `input`, or refuses. The typing rules leave a few stack types
open, and `choices` gives them, in program order: the input of each quotation,
the frame of each `quote`, and what each row stands for that a word or
primitive has only in its output. All else the rules determine.

`checkProgram_sound` proves that what it accepts has a derivation,
`ProgramTyping Γ D program input output`. Nothing about `choices` is assumed:
wrong ones are refused. `Firth/KernelSearch.lean` finds them, and
`Firth/KernelComplete.lean` proves that a typed program has some.
-/

namespace Firth.Interpreter

/-- The stack types the rules leave open, in program order. -/
abbrev Choices := List StackType

/-- Where the checker stopped: the atom, if it stopped at one, the stack type
there, and the stack type wanted instead, if there is one to name. -/
structure Refusal where
  atom : Option Atom
  stack : StackType
  wanted : Option StackType := none
  deriving Repr

/-- What rows stand for. The first binding of a row counts. -/
abbrev Bindings := List (String × StackType)

/-- `σ` of a list of bindings; a row it does not list stays as it is. -/
def Bindings.on (found : Bindings) : RowSubst := fun name =>
  match found.lookup name with
  | some stack => stack
  | none => .row name

/- Reads off what each row of `declared` stands for in `actual`. Nothing about
the result is trusted: `instantiate` compares. -/
mutual
  def bindType : ValueType → ValueType → Bindings → Bindings
    | .quotation input output _, .quotation input' output' _, found =>
        bindStack output output' (bindStack input input' found)
    | _, _, found => found
  def bindStack : StackType → StackType → Bindings → Bindings
    | .row name, actual, found =>
        match found.lookup name with
        | some _ => found
        | none => (name, actual) :: found
    | .snoc rest value, .snoc rest' value', found => bindType value value' (bindStack rest rest' found)
    | .snoc _ _, .row _, found => found
end

/-- The rows of a signature that its input does not fix, in order. -/
def outputRows (input output : StackType) : List String :=
  (output.rows.filter (!input.rows.contains ·)).eraseDups

/-- (WORD) and (PRIM): the output of a signature whose input is `actual` under
some `σ`. A row that only the output has takes the next of the choices. -/
def instantiate (atom : Atom) (input output actual : StackType) (choices : Choices) :
    Except Refusal (StackType × Choices) :=
  let free := outputRows input output
  if (choices.take free.length).length = free.length then
    let σ := Bindings.on (free.zip choices ++ bindStack input actual [])
    if input.subst σ = actual then .ok (output.subst σ, choices.drop free.length)
    else .error { atom := some atom, stack := actual, wanted := some input }
  else .error { atom := some atom, stack := actual }

mutual
  /-- The output type of `program` on `input`, and the choices left. -/
  def checkProgram (Γ : Gamma) (D : Dictionary) :
      Program → StackType → Choices → Except Refusal (StackType × Choices)
    | .empty, input, choices => .ok (input, choices)
    | .cons head tail, input, choices =>
        match checkAtom Γ D head input choices with
        | .ok (middle, choices) => checkProgram Γ D tail middle choices
        | .error refusal => .error refusal

  def checkAtom (Γ : Gamma) (D : Dictionary) :
      Atom → StackType → Choices → Except Refusal (StackType × Choices)
    | .lit literal, stack, choices =>
        match Γ.literalType literal with
        | some base => .ok (.snoc stack (.base base .many), choices)
        | none => .error { atom := some (.lit literal), stack }
    | .push value, stack, choices =>
        match checkValue Γ D value choices with
        | .ok (type, choices) => .ok (.snoc stack type, choices)
        | .error refusal => .error refusal
    | .quotation body, stack, input :: choices =>
        match checkProgram Γ D body input choices with
        | .ok (output, choices) => .ok (.snoc stack (.quotation input output (programUsage body)), choices)
        | .error refusal => .error refusal
    | .dup, .snoc stack type, choices =>
        if type.usage = .many then .ok (.snoc (.snoc stack type) type, choices)
        else .error { atom := some .dup, stack := .snoc stack type }
    | .drop, .snoc stack type, choices =>
        if type.usage = .many then .ok (stack, choices)
        else .error { atom := some .drop, stack := .snoc stack type }
    | .swap, .snoc (.snoc stack first) second, choices => .ok (.snoc (.snoc stack second) first, choices)
    | .pick depth, stack, choices =>
        match stack.pickAt depth with
        | some type =>
            if type.usage = .many then .ok (.snoc stack type, choices)
            else .error { atom := some (.pick depth), stack }
        | none => .error { atom := some (.pick depth), stack }
    | .roll depth, stack, choices =>
        match stack.rollAt depth with
        | some (rest, type) => .ok (.snoc rest type, choices)
        | none => .error { atom := some (.roll depth), stack }
    | .call, .snoc stack (.quotation input output _), choices =>
        if stack = input then .ok (output, choices)
        else .error { atom := some .call, stack, wanted := some input }
    | .dip, .snoc (.snoc stack type) (.quotation input output _), choices =>
        if stack = input then .ok (.snoc output type, choices)
        else .error { atom := some .dip, stack, wanted := some input }
    | .compose, .snoc (.snoc stack (.quotation input middle usage₁)) (.quotation middle' output usage₂), choices =>
        if middle' = middle then .ok (.snoc stack (.quotation input output (usageMeet usage₁ usage₂)), choices)
        else .error { atom := some .compose, stack := middle, wanted := some middle' }
    | .quote, .snoc stack type, frame :: choices =>
        .ok (.snoc stack (.quotation frame (.snoc frame type) (usageMeet .many type.usage)), choices)
    | .ifThenElse, .snoc (.snoc (.snoc stack condition) onTrue) onFalse, choices =>
        match onTrue with
        | .quotation input output .many =>
            if condition = .base .bool .many ∧ onFalse = onTrue ∧ stack = input then .ok (output, choices)
            else .error { atom := some .ifThenElse, stack := .snoc (.snoc (.snoc stack condition) onTrue) onFalse }
        | _ => .error { atom := some .ifThenElse, stack := .snoc (.snoc (.snoc stack condition) onTrue) onFalse }
    | .word name, stack, choices =>
        match D name with
        | some entry => instantiate (.word name) entry.type.input entry.type.output stack choices
        | none => .error { atom := some (.word name), stack }
    | .prim key, stack, choices =>
        match Γ.primitive key with
        | some specification => instantiate (.prim key) specification.input specification.output stack choices
        | none => .error { atom := some (.prim key), stack }
    | atom, stack, _ => .error { atom := some atom, stack }

  def checkValue (Γ : Gamma) (D : Dictionary) :
      Value → Choices → Except Refusal (ValueType × Choices)
    | .literal literal, choices =>
        match Γ.literalType literal with
        | some base => .ok (.base base .many, choices)
        | none => .error { atom := some (.lit literal), stack := .row "ρ" }
    | .world _, choices => .ok (.base .world .linear, choices)
    | .quotation body usage, input :: choices =>
        match checkProgram Γ D body input choices with
        | .ok (output, choices) =>
            if usage = programUsage body then .ok (.quotation input output usage, choices)
            else .error { atom := some (.push (.quotation body usage)), stack := input }
        | .error refusal => .error refusal
    | .quotation body usage, [] => .error { atom := some (.push (.quotation body usage)), stack := .row "ρ" }
end

theorem instantiate_sound {atom : Atom} {input output actual result : StackType}
    {choices left : Choices} (found : instantiate atom input output actual choices = .ok (result, left)) :
    ∃ σ : RowSubst, input.subst σ = actual ∧ output.subst σ = result := by
  simp only [instantiate] at found
  split at found
  · split at found
    · rename_i same
      simp only [Except.ok.injEq, Prod.mk.injEq] at found
      exact ⟨_, same, found.1⟩
    · cases found
  · cases found

mutual
  /-- What the checker accepts has a typing derivation. -/
  theorem checkProgram_sound {Γ : Gamma} {D : Dictionary} : (program : Program) →
      ∀ {input output : StackType} {choices left : Choices},
        checkProgram Γ D program input choices = .ok (output, left) →
          ProgramTyping Γ D program input output
    | .empty, _, _, _, _, found => by
        simp only [checkProgram, Except.ok.injEq, Prod.mk.injEq] at found
        obtain ⟨rfl, _⟩ := found
        exact .empty
    | .cons head tail, _, _, _, _, found => by
        simp only [checkProgram] at found
        split at found
        · rename_i step
          exact .cons (checkAtom_sound head step) (checkProgram_sound tail found)
        · cases found

  theorem checkAtom_sound {Γ : Gamma} {D : Dictionary} : (atom : Atom) →
      ∀ {input output : StackType} {choices left : Choices},
        checkAtom Γ D atom input choices = .ok (output, left) → AtomTyping Γ D atom input output := by
    intro atom input output choices left found
    unfold checkAtom at found
    split at found
    case h_1 => -- lit
      split at found
      · rename_i typed
        simp only [Except.ok.injEq, Prod.mk.injEq] at found
        obtain ⟨rfl, _⟩ := found
        exact .lit typed
      · cases found
    case h_2 _ _ value => -- push
      split at found
      · rename_i typed
        simp only [Except.ok.injEq, Prod.mk.injEq] at found
        obtain ⟨rfl, _⟩ := found
        exact .push (checkValue_sound value typed)
      · cases found
    case h_3 _ body _ _ => -- quotation
      split at found
      · rename_i typed
        simp only [Except.ok.injEq, Prod.mk.injEq] at found
        obtain ⟨rfl, _⟩ := found
        exact .quotation (checkProgram_sound body typed)
      · cases found
    case h_4 => -- dup
      split at found
      · rename_i many
        simp only [Except.ok.injEq, Prod.mk.injEq] at found
        obtain ⟨rfl, _⟩ := found
        exact .dup many
      · cases found
    case h_5 => -- drop
      split at found
      · rename_i many
        simp only [Except.ok.injEq, Prod.mk.injEq] at found
        obtain ⟨rfl, _⟩ := found
        exact .drop many
      · cases found
    case h_6 => -- swap
      simp only [Except.ok.injEq, Prod.mk.injEq] at found
      obtain ⟨rfl, _⟩ := found
      exact .swap
    case h_7 => -- pick
      split at found
      · split at found
        · rename_i place many
          simp only [Except.ok.injEq, Prod.mk.injEq] at found
          obtain ⟨rfl, _⟩ := found
          exact .pick place many
        · cases found
      · cases found
    case h_8 => -- roll
      split at found
      · rename_i place
        simp only [Except.ok.injEq, Prod.mk.injEq] at found
        obtain ⟨rfl, _⟩ := found
        exact .roll place
      · cases found
    case h_9 => -- call
      split at found
      · rename_i same
        simp only [Except.ok.injEq, Prod.mk.injEq] at found
        obtain ⟨rfl, _⟩ := found
        subst same
        exact .call
      · cases found
    case h_10 => -- dip
      split at found
      · rename_i same
        simp only [Except.ok.injEq, Prod.mk.injEq] at found
        obtain ⟨rfl, _⟩ := found
        subst same
        exact .dip
      · cases found
    case h_11 => -- compose
      split at found
      · rename_i same
        simp only [Except.ok.injEq, Prod.mk.injEq] at found
        obtain ⟨rfl, _⟩ := found
        subst same
        exact .compose
      · cases found
    case h_12 => -- quote
      simp only [Except.ok.injEq, Prod.mk.injEq] at found
      obtain ⟨rfl, _⟩ := found
      exact .quote
    case h_13 => -- if
      split at found
      · split at found
        · rename_i same
          simp only [Except.ok.injEq, Prod.mk.injEq] at found
          obtain ⟨rfl, _⟩ := found
          obtain ⟨rfl, rfl, rfl⟩ := same
          exact .ifThenElse
        · cases found
      · cases found
    case h_14 => -- word
      split at found
      · rename_i entry known
        obtain ⟨σ, taken, given⟩ := instantiate_sound found
        exact .word ⟨entry, σ, known, taken, given⟩
      · cases found
    case h_15 => -- prim
      split at found
      · rename_i specification known
        obtain ⟨σ, taken, given⟩ := instantiate_sound found
        exact .prim ⟨specification, σ, known, taken, given⟩
      · cases found
    case h_16 => cases found

  theorem checkValue_sound {Γ : Gamma} {D : Dictionary} : (value : Value) →
      ∀ {type : ValueType} {choices left : Choices},
        checkValue Γ D value choices = .ok (type, left) → ValueTyping Γ D value type := by
    intro value type choices left found
    unfold checkValue at found
    split at found
    · split at found
      · rename_i typed
        simp only [Except.ok.injEq, Prod.mk.injEq] at found
        obtain ⟨rfl, _⟩ := found
        exact .literal typed
      · cases found
    · simp only [Except.ok.injEq, Prod.mk.injEq] at found
      obtain ⟨rfl, _⟩ := found
      exact .world
    · rename_i body usage input choices
      split at found
      · rename_i typed
        split at found
        · rename_i same
          simp only [Except.ok.injEq, Prod.mk.injEq] at found
          obtain ⟨rfl, _⟩ := found
          subst same
          exact .quotation (checkProgram_sound body typed)
        · cases found
      · cases found
    · cases found
end

end Firth.Interpreter
