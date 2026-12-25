import Firth.KernelCheck

/-!
# What the kernel checker's acceptance gives

`checkDictionary` checks every word of a dictionary against its declared type,
and `checkDictionary_sound` gives `DictionaryWellTyped`, the premise of
preservation and progress. `checkStart` checks a program on a starting stack.
`checked_run_safe` puts the two together: a run of the reference `Γ` from a
checked start, under a dictionary with the checked bodies, stops only at a
stack of the program's output type or at a fault of a primitive declared
partial.

The dictionary that runs need not be the one checked. A step reads the body of
a word and never its declared type (`step_bodies`), so a dictionary whose
entries have a placeholder type, as the exports and the reference runner have,
runs as the checked one does.
-/

namespace Firth.Interpreter

/-! ## A whole dictionary -/

/-- The words of a dictionary by name. Of two with one name the first counts. -/
abbrev Entries := List (String × WordEntry)

def Entries.dictionary (entries : Entries) : Dictionary := fun name => entries.lookup name

/-- Checks one word against its declared type. -/
def checkEntry (Γ : Gamma) (D : Dictionary) (entry : WordEntry) (choices : Choices) : Except Refusal Unit :=
  match checkProgram Γ D entry.body entry.type.input choices with
  | .ok (output, _) =>
      if output = entry.type.output then .ok ()
      else .error { atom := none, stack := output, wanted := some entry.type.output }
  | .error refusal => .error refusal

/-- Checks every entry against its declared type, with the choices `certificate`
gives for it. A name it does not list has none. -/
def checkEntries (Γ : Gamma) (D : Dictionary) (certificate : String → Choices) :
    Entries → Except (String × Refusal) Unit
  | [] => .ok ()
  | (name, entry) :: rest =>
      match checkEntry Γ D entry (certificate name) with
      | .ok _ => checkEntries Γ D certificate rest
      | .error refusal => .error (name, refusal)

/-- Checks every word of `entries` against its declared type, in the
dictionary they make. -/
def checkDictionary (Γ : Gamma) (certificate : String → Choices) (entries : Entries) :
    Except (String × Refusal) Unit :=
  checkEntries Γ entries.dictionary certificate entries

theorem checkEntries_sound {Γ D certificate} : ∀ {entries : Entries},
    checkEntries Γ D certificate entries = .ok () →
      ∀ name entry, (name, entry) ∈ entries →
        ProgramTyping Γ D entry.body entry.type.input entry.type.output
  | [], _, _, _, found => by cases found
  | (_, first) :: rest, accepted, name, entry, found => by
      simp only [checkEntries] at accepted
      split at accepted
      · rename_i typed
        rcases List.mem_cons.mp found with here | later
        · cases here
          simp only [checkEntry] at typed
          split at typed
          · rename_i body
            split at typed
            · rename_i same
              exact same ▸ checkProgram_sound _ body
            · cases typed
          · cases typed
        · exact checkEntries_sound accepted name entry later
      · cases accepted

theorem lookup_mem {α β} [BEq α] [LawfulBEq α] {name : α} {value : β} : ∀ {entries : List (α × β)},
    entries.lookup name = some value → (name, value) ∈ entries
  | [], found => by cases found
  | (key, first) :: rest, found => by
      simp only [List.lookup] at found
      split at found
      · rename_i same
        cases found
        exact eq_of_beq same ▸ .head _
      · exact .tail _ (lookup_mem found)

/-- The premise preservation and progress take, for the dictionary checked. -/
theorem checkDictionary_sound {Γ certificate} {entries : Entries}
    (accepted : checkDictionary Γ certificate entries = .ok ()) :
    DictionaryWellTyped Γ entries.dictionary :=
  fun name entry found => checkEntries_sound accepted name entry (lookup_mem found)

/-! ## A run does not read the types of the entries -/

/-- The bodies of a dictionary: all that `step` reads of it. -/
def Dictionary.bodies (D : Dictionary) (name : String) : Option Program := (D name).map (·.body)

theorem step_bodies {Γ : Gamma} {D D' : Dictionary} (same : D.bodies = D'.bodies) (costs : CostTable)
    (config : Config) : step Γ D costs config = step Γ D' costs config := by
  obtain ⟨stack, program⟩ := config
  cases program with
  | empty => rfl
  | cons atom rest =>
    cases atom with
    | word name =>
        have here := congrFun same name
        simp only [Dictionary.bodies] at here
        simp only [step]
        cases left : D name <;> cases right : D' name <;> simp_all
    | _ => rfl

theorem run_bodies {Γ : Gamma} {D D' : Dictionary} (same : D.bodies = D'.bodies) (costs : CostTable) :
    ∀ fuel config, run Γ D costs fuel config = run Γ D' costs fuel config := by
  intro fuel
  induction fuel with
  | zero => intro config; unfold run; rw [step_bodies same]
  | succ fuel ih => intro config; unfold run; rw [step_bodies same]; simp only [ih]

/-! ## One step and one configuration -/

/-- One step of the dictionary that runs keeps the type at the declared one. -/
theorem step_keeps {decls : Decls} {typed D : Dictionary} {costs : CostTable} {config next : Config} {cost : Nat}
    {output : StackType} (wellTyped : DictionaryWellTyped (standardGamma decls) typed)
    (sameBodies : D.bodies = typed.bodies)
    (here : TypedConfigAt (standardGamma decls) typed config output)
    (moved : step (standardGamma decls) D costs config = .stepped next cost) :
    TypedConfigAt (standardGamma decls) typed next output :=
  preservation_output _ _ costs wellTyped (standardGamma_primitivesWellFormed (decls := decls) typed).1 here
    ⟨cost, step_bodies sameBodies costs config ▸ moved⟩

/-- A typed configuration has ended with a stack of its output type, or can
step, or is at a fault of a primitive declared partial: in any dictionary with
the bodies of the well-typed one. -/
theorem typed_safeAt {decls : Decls} {typed D : Dictionary} (costs : CostTable) {config : Config} {output : StackType}
    (wellTyped : DictionaryWellTyped (standardGamma decls) typed) (sameBodies : D.bodies = typed.bodies)
    (here : TypedConfigAt (standardGamma decls) typed config output) :
    (config.program = .empty ∧ StackTyping (standardGamma decls) typed config.stack output) ∨
    (config.program ≠ .empty ∧ ((∃ next, HasSuccessor (standardGamma decls) D costs config next) ∨
      PrimitiveFault (standardGamma decls) D costs config)) := by
  obtain ⟨_, stackTyping, programTyping⟩ := here
  by_cases ended : config.program = .empty
  · refine .inl ⟨ended, ?_⟩
    rw [ended] at programTyping
    cases programTyping; exact stackTyping
  · refine .inr ⟨ended, ?_⟩
    simpa only [HasSuccessor, PrimitiveFault, step_bodies sameBodies] using
      standardGamma_progress _ costs wellTyped ⟨_, _, stackTyping, programTyping⟩ ended

/-! ## What a run from a typed start gives -/

/-- What type safety promises of a run's end, at the output type `output`: a
stack of that type, a typed configuration when the fuel is spent, and
otherwise a stop at a primitive declared partial. -/
def SafeEnd (Γ : Gamma) (D : Dictionary) (costs : CostTable) (output : StackType) : RunResult → Prop
  | .terminal final _ _ => final.program = .empty ∧ StackTyping Γ D final.stack output
  | .outOfFuel last _ _ => TypedConfigAt Γ D last output
  | .stuck last _ _ => TypedConfigAt Γ D last output ∧ PrimitiveFault Γ D costs last

theorem step_terminal {Γ D costs config final} (h : step Γ D costs config = .terminal final) :
    final = config ∧ config.program = .empty := by
  obtain ⟨stack, program⟩ := config
  cases program with
  | empty => simp only [step, StepResult.terminal.injEq] at h; exact ⟨h.symm, rfl⟩
  | cons atom rest =>
      exfalso
      cases atom <;> simp only [step] at h <;> (repeat' split at h) <;> cases h

theorem run_safe {decls : Decls} {D : Dictionary} (costs : CostTable)
    (typed : DictionaryWellTyped (standardGamma decls) D) {output : StackType} :
    ∀ fuel config, TypedConfigAt (standardGamma decls) D config output →
      SafeEnd (standardGamma decls) D costs output (run (standardGamma decls) D costs fuel config) := by
  have wellFormed := standardGamma_primitivesWellFormed (decls := decls) D
  have stuckEnd : ∀ config last, TypedConfigAt (standardGamma decls) D config output →
      step (standardGamma decls) D costs config = .stuck last →
      TypedConfigAt (standardGamma decls) D last output ∧ PrimitiveFault (standardGamma decls) D costs last := by
    intro config last start stopped
    obtain ⟨stackType, stackTyping, programTyping⟩ := id start
    have nonempty : config.program ≠ .empty := by
      intro empty
      obtain ⟨stack, program⟩ := config
      simp only at empty
      subst empty
      simp [step] at stopped
    rcases standardGamma_progress D costs typed ⟨_, _, stackTyping, programTyping⟩ nonempty with
      ⟨next, cost, moved⟩ | fault
    · rw [stopped] at moved; cases moved
    · have := fault
      obtain ⟨_, _, _, _, _, _, stuck⟩ := this
      rw [stopped] at stuck
      cases stuck
      exact ⟨start, fault⟩
  have doneEnd : ∀ config final, TypedConfigAt (standardGamma decls) D config output →
      step (standardGamma decls) D costs config = .terminal final →
      final.program = .empty ∧ StackTyping (standardGamma decls) D final.stack output := by
    intro config final start done
    obtain ⟨rfl, empty⟩ := step_terminal done
    obtain ⟨stackType, stackTyping, programTyping⟩ := start
    rw [empty] at programTyping
    cases programTyping
    exact ⟨empty, stackTyping⟩
  intro fuel
  induction fuel with
  | zero =>
      intro config start
      unfold run
      split
      · rename_i done; exact doneEnd _ _ start done
      · rename_i stopped; exact stuckEnd _ _ start stopped
      · exact start
  | succ fuel ih =>
      intro config start
      unfold run
      split
      · rename_i done; exact doneEnd _ _ start done
      · rename_i stopped; exact stuckEnd _ _ start stopped
      · rename_i next stepCost moved
        have after := ih next (preservation_output _ D costs typed wellFormed.1 start ⟨_, moved⟩)
        dsimp only
        split <;> rename_i ended <;> rw [ended] at after <;> exact after

/-! ## The start: a program on a stack -/

/-- The type of a stack, over the row `ρ`. The choices go from the bottom up,
the order in which a program would push the values. -/
def checkStack (Γ : Gamma) (D : Dictionary) : Stack → Choices → Except Refusal (StackType × Choices)
  | [], choices => .ok (.row "ρ", choices)
  | value :: tail, choices =>
      match checkStack Γ D tail choices with
      | .ok (rest, choices) =>
          match checkValue Γ D value choices with
          | .ok (type, choices) => .ok (.snoc rest type, choices)
          | .error refusal => .error refusal
      | .error refusal => .error refusal

theorem checkStack_sound {Γ D} : ∀ {stack : Stack} {type : StackType} {choices left : Choices},
    checkStack Γ D stack choices = .ok (type, left) → StackTyping Γ D stack type
  | [], _, _, _, found => by
      simp only [checkStack, Except.ok.injEq, Prod.mk.injEq] at found
      obtain ⟨rfl, _⟩ := found
      exact .empty
  | value :: tail, _, _, _, found => by
      simp only [checkStack] at found
      split at found
      · rename_i below
        split at found
        · rename_i typed
          simp only [Except.ok.injEq, Prod.mk.injEq] at found
          obtain ⟨rfl, _⟩ := found
          exact .cons (checkValue_sound value typed) (checkStack_sound below)
        · cases found
      · cases found

/-- Checks that the program of `config` is typed on its stack, and gives the
type of the stack it leaves. -/
def checkStart (Γ : Gamma) (D : Dictionary) (config : Config) (choices : Choices) :
    Except Refusal StackType :=
  match checkStack Γ D config.stack choices with
  | .ok (input, choices) =>
      match checkProgram Γ D config.program input choices with
      | .ok (output, _) => .ok output
      | .error refusal => .error refusal
  | .error refusal => .error refusal

theorem checkStart_sound {Γ D config choices output}
    (accepted : checkStart Γ D config choices = .ok output) : TypedConfigAt Γ D config output := by
  simp only [checkStart] at accepted
  split at accepted
  · rename_i stack
    split at accepted
    · rename_i program
      cases accepted
      exact ⟨_, checkStack_sound stack, checkProgram_sound _ program⟩
    · cases accepted
  · cases accepted

/-- What the checker's acceptance gives, with no premise left: `D` is any
dictionary with the bodies checked, such as the one that runs. -/
theorem checked_run_safe {decls : Decls} {entries : Entries} {certificate : String → Choices}
    {config : Config} {choices : Choices} {output : StackType} {D : Dictionary} (costs : CostTable)
    (words : checkDictionary (standardGamma decls) certificate entries = .ok ())
    (start : checkStart (standardGamma decls) entries.dictionary config choices = .ok output)
    (sameBodies : D.bodies = entries.dictionary.bodies) (fuel : Nat) :
    SafeEnd (standardGamma decls) entries.dictionary costs output
      (run (standardGamma decls) D costs fuel config) := by
  rw [run_bodies sameBodies]
  exact run_safe costs (checkDictionary_sound words) fuel config (checkStart_sound start)

end Firth.Interpreter
