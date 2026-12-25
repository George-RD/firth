import compiler.Firth.KernelTyping

/-!
# The starting stack, by the kernel's rules

`checkEntry` types the word `entry` on a starting stack, by the kernel's (WORD):
the stack must be an instance of the input the word declares.
`checkEntry_sound` proves what its acceptance gives: the stack is an instance of the
declared input, and the word's body on it is a typed configuration at that instance
of the declared output (`Fits`), from which a run is safe (`execute_safe` in
`Firth/ReferenceLoop.lean`).

The reference runner asks it of every request with `typing` (`startOf` in
`FirthReferenceRun.lean`). `firth run` and `firth build` ask it before they compile,
and `firth test` after that and before any executor starts (`Pipeline.checkStart`). `validate_initial_stack` in
`mvp_agent_gate.py` is a check of its own that no theorem is about: the Python
tools run the reference after it and before any other executor.
-/

namespace Firth.Interpreter.Search

/-- Searches the choices for `config`, as `checkStart` takes them: those of the
stack's values from the bottom up, and then the program's. -/
def searchStart (Γ : Gamma) (D : Dictionary) (config : Config) (limit : Nat := workLimit) : Found :=
  let types : M Unit := do
    let mut stack := ofStack [] (.row "ρ")
    for value in config.stack.reverse do
      stack := .snoc stack (← inferValue Γ D value)
    let _ ← inferProgram Γ D config.program stack
  let (ended, s) := types.run.run { work := limit }
  let stopped := match ended with
    | .ok () => none
    | .error stop => some stop
  let many := settle s.usages {}
  match (s.choices.toList.mapM (readS s many)).run s.work with
  | some (choices, _) => { choices, stopped }
  | none => { choices := [], stopped := some .limit }

end Firth.Interpreter.Search

namespace Firth.Compiler.KernelTyping
open Firth.Interpreter

inductive StartError where
  /-- The words themselves are not well typed. -/
  | words (error : Error)
  | unknownEntry (entry : String)
  /-- The stack is no instance of the entry's declared input. -/
  | unfit (entry : String) (declared : WordType) (refusal : Refusal)
  /-- The search took all the steps it may take, so nothing is known. -/
  | gaveUp (entry : String) (limit : Nat)
  deriving Repr

/-- A stack type in a message, its lower part left out when it is long. -/
private def shortStack (type : StackType) : String :=
  let text := stackText type
  if text.length ≤ 400 then text else "... " ++ (text.drop (text.length - 400)).toString

def StartError.message : StartError → String
  | .words error => s!"`{error.word}`: {error.message}"
  | .unknownEntry entry => s!"`{entry}` is no word of the dictionary"
  | .unfit entry declared refusal =>
      let found := match refusal.atom with
        | some (.word _) => s!"the starting stack is `{shortStack refusal.stack}`"
        | some atom => s!"{atomText atom} in the starting stack has no type on `{shortStack refusal.stack}`"
        | none => s!"the starting stack is `{shortStack refusal.stack}`"
      s!"{found}, but `{entry}` takes `{shortStack declared.input}`"
  | .gaveUp entry limit => s!"the check of the starting stack of `{entry}` stopped after {limit} steps"

/-- Whether a value is a quotation. The commands take none on a starting stack. -/
def _root_.Firth.Interpreter.Value.isQuotation : Value → Bool
  | .quotation _ _ => true
  | _ => false

/-- The program that enters a word. -/
def enter (entry : String) : Program := .cons (.word entry) .empty

/-- Types the word `entry` on `stack` and gives the type of the stack it leaves.
`typed` is a dictionary that `check` accepted. -/
def checkEntry (decls : Decls) (typed : Entries) (entry : String) (stack : Stack)
    (limit : Nat := Search.workLimit) : Except StartError StackType :=
  match typed.dictionary entry with
  | none => .error (.unknownEntry entry)
  | some word =>
      let config : Config := { stack, program := enter entry }
      let found := Search.searchStart (standardGamma decls) typed.dictionary config limit
      match checkStart (standardGamma decls) typed.dictionary config found.choices with
      | .ok output => .ok output
      | .error refusal =>
          if found.stopped == some .limit then .error (.gaveUp entry limit)
          else .error (.unfit entry word.type refusal)

private theorem append_empty : (program : Program) → program.append .empty = program
  | .empty => rfl
  | .cons _ rest => by simp only [Program.append, append_empty rest]

/-- `stack` is an instance of the input that `type` declares, and `output` is the
declared output at the same instance: the same types for its rows. -/
def Fits (Γ : Gamma) (D : Dictionary) (type : WordType) (stack : Stack) (output : StackType) : Prop :=
  ∃ σ : RowSubst, StackTyping Γ D stack (type.input.subst σ) ∧ type.output.subst σ = output

private theorem fits_of_enter {Γ : Gamma} {D : Dictionary} {entry : String} {word : WordEntry} {stack : Stack}
    {output : StackType} (known : D entry = some word)
    (start : TypedConfigAt Γ D { stack, program := enter entry } output) : Fits Γ D word.type stack output := by
  obtain ⟨input, typed, program⟩ := start
  simp only [enter] at program
  cases program with
  | cons first rest =>
      cases rest
      cases first with
      | word called =>
          obtain ⟨found, σ, here, taken, given⟩ := called
          rw [known] at here
          cases here
          subst taken
          exact ⟨σ, typed, given⟩

/-- What `checkEntry` accepts: the stack fits the entry's declared type, and the
entry's body on it is typed. -/
theorem checkEntry_sound {decls : Decls} {typed : Entries} {entry : String} {stack : Stack} {limit : Nat}
    {output : StackType} (wellTyped : DictionaryWellTyped (standardGamma decls) typed.dictionary)
    (accepted : checkEntry decls typed entry stack limit = .ok output) :
    ∃ word, typed.dictionary entry = some word ∧
      Fits (standardGamma decls) typed.dictionary word.type stack output ∧
      TypedConfigAt (standardGamma decls) typed.dictionary { stack, program := word.body } output := by
  simp only [checkEntry] at accepted
  split at accepted
  · cases accepted
  · rename_i word known
    split at accepted
    · rename_i started
      cases accepted
      have moved : step (standardGamma decls) typed.dictionary defaultCosts { stack, program := enter entry } =
          .stepped { stack, program := word.body.append .empty } defaultCosts.unfold := by
        simp [enter, step, known]
      have after := step_keeps wellTyped rfl (checkStart_sound started) moved
      rw [append_empty] at after
      exact ⟨word, known, fits_of_enter known (checkStart_sound started), after⟩
    · split at accepted <;> cases accepted

private theorem checkStack_literals {Γ : Gamma} {D D' : Dictionary} : ∀ {stack : Stack} {choices : Choices},
    (∀ value ∈ stack, value.isQuotation = false) → checkStack Γ D stack choices = checkStack Γ D' stack choices
  | [], _, _ => rfl
  | value :: tail, choices, plain => by
      have below := checkStack_literals (Γ := Γ) (D := D) (D' := D') (choices := choices)
        fun value member => plain value (.tail _ member)
      have here := plain value (.head _)
      simp only [checkStack, below]
      cases value with
      | quotation => simp [Value.isQuotation] at here
      | literal | world => rfl

/-- On a stack without quotations `checkEntry` reads nothing of the dictionary but
the entry's declared type. So it can be asked before the words are compiled, of a
dictionary `shell` that has only that type. -/
theorem checkEntry_of_type {decls : Decls} {typed shell : Entries} {entry : String} {word shape : WordEntry}
    {stack : Stack} {limit : Nat} {output : StackType}
    (wellTyped : DictionaryWellTyped (standardGamma decls) typed.dictionary)
    (known : typed.dictionary entry = some word) (shown : shell.dictionary entry = some shape)
    (same : shape.type = word.type) (plain : ∀ value ∈ stack, value.isQuotation = false)
    (accepted : checkEntry decls shell entry stack limit = .ok output) :
    Fits (standardGamma decls) typed.dictionary word.type stack output ∧
      TypedConfigAt (standardGamma decls) typed.dictionary { stack, program := word.body } output := by
  simp only [checkEntry, shown] at accepted
  split at accepted
  · rename_i started
    cases accepted
    have moved : step (standardGamma decls) typed.dictionary defaultCosts { stack, program := enter entry } =
        .stepped { stack, program := word.body.append .empty } defaultCosts.unfold := by
      simp [enter, step, known]
    have here := started
    simp only [checkStart, enter, checkProgram, checkAtom, shown, same,
      checkStack_literals (D' := typed.dictionary) plain] at here
    have entered := checkStart_sound (Γ := standardGamma decls) (D := typed.dictionary)
      (config := { stack, program := enter entry }) (output := output)
      (by simp only [checkStart, enter, checkProgram, checkAtom, known]; exact here)
    have after := step_keeps wellTyped rfl entered moved
    rw [append_empty] at after
    exact ⟨fits_of_enter known entered, after⟩
  · split at accepted <;> cases accepted

/-- Types every word at its declared type, and then `entry` on `stack`. -/
def checkRun (decls : Decls) (words : List Word) (entry : String) (stack : Stack)
    (limit : Nat := Search.workLimit) : Except StartError Entries :=
  match check decls words limit with
  | .error error => .error (.words error)
  | .ok typed => match checkEntry decls typed entry stack limit with
      | .ok _ => .ok typed
      | .error error => .error error

theorem checkRun_sound {decls : Decls} {words : List Word} {entry : String} {stack : Stack} {limit : Nat}
    {typed : Entries} (accepted : checkRun decls words entry stack limit = .ok typed) :
    DictionaryWellTyped (standardGamma decls) typed.dictionary ∧ words.mapM entryOf = some typed ∧
      ∃ word output, typed.dictionary entry = some word ∧
        Fits (standardGamma decls) typed.dictionary word.type stack output ∧
        TypedConfigAt (standardGamma decls) typed.dictionary { stack, program := word.body } output := by
  simp only [checkRun] at accepted
  split at accepted
  · cases accepted
  · rename_i checked
    obtain ⟨wellTyped, mapped⟩ := check_sound checked
    split at accepted
    · rename_i started
      cases accepted
      obtain ⟨word, known, fits, typedStart⟩ := checkEntry_sound wellTyped started
      exact ⟨wellTyped, mapped, word, _, known, fits, typedStart⟩
    · cases accepted

end Firth.Compiler.KernelTyping
