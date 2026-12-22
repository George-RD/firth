import compiler.Firth.LoweringWorlds

/-! Planted miscompiles for the simulation theorems in `LoweringSimulation.lean`.

The source word `inc` is `1 +`. Its real lowering, computed by `lowerProgram`,
satisfies `ImageRel` and runs `5` to `6` on the target. Each mutant image
publishes a wrong body under the same name: `1 -` (wrong primitive) and `2 +`
(wrong literal). Each runs `5` to a result other than `6`, and for each the
theorems prove `¬ ImageRel`: from `ImageRel`, `execute_halted` would give an
interpreter run of `1 +` from `5` ending in a stack related to the mutant's,
and the interpreter's run is unique. So the simulation statement tells a
miscompiled image from the real one, rather than holding of any image.

The last section does the same for a `World`: a relation that forgot the state
would accept each of its three wrong targets. -/

namespace Firth.Compiler.LoweringSimulationMutants
open Firth.Compiler Firth.Compiler.Lowering Firth.Compiler.TargetSemantics
open Firth.Compiler.LoweringCorrect

def incProgram : Firth.Interpreter.Program :=
  .cons (.lit (.int 1)) (.cons (.prim (.int .add)) .empty)

def dictionary : Firth.Interpreter.Dictionary := fun name =>
  if name == "inc" then
    some { type := { rowVariables := [], input := .row "ρ", output := .row "ρ" }, body := incProgram }
  else none

def names : List (String × String) := [("inc", "inc")]

def entryOf (code : List Target.Instruction) : Target.WordEntry :=
  { name := "inc", erasedWordType := "", code, kernelEvidenceDigest := .empty,
    refinementEvidenceDigest := .empty, generation := 0 }

def realCode : List Target.Instruction :=
  match lowerProgram { word := "inc", words := names } incProgram with
  | .ok code => code
  | .error _ => []

def wrongPrimitive : List Target.Instruction := [.pushLiteral (.int 1), .prim (.int .sub)]
def wrongLiteral : List Target.Instruction := [.pushLiteral (.int 2), .prim (.int .add)]

-- The real lowering is the target-spec table's `PUSH_LITERAL 1; PRIM int.add`.
#guard realCode.length == 2
example : realCode = [.pushLiteral (.int 1), .prim (.int .add)] := rfl

theorem real_image : ImageRel names dictionary [entryOf realCode] := by
  intro name entry h
  have hn : name = "inc" := by
    simp only [names, List.find?_cons, List.find?_nil] at h
    split at h
    · rename_i hb; exact (beq_iff_eq.mp hb).symm
    · cases h
  subst hn
  simp only [names, List.find?_cons, List.find?_nil] at h
  cases h
  refine ⟨_, entryOf realCode, rfl, rfl, ?_⟩
  exact lowerProgram_rel (context := { word := "inc", words := names }) rfl incProgram realCode rfl []

/-- The interpreter runs `inc` from `5` to `6`, in two steps. -/
theorem interpreter_run : ∃ k, Firth.Logic.Reaches Firth.Logic.int64Gamma dictionary
    Firth.Interpreter.defaultCosts ⟨[.literal (.int 5)], incProgram⟩ ⟨[.literal (.int 6)], .empty⟩ 2 k :=
  ⟨_, Firth.Logic.Reaches.head rfl (Firth.Logic.Reaches.head rfl (Firth.Logic.Reaches.refl _))⟩

theorem real_runs : ∃ m, execute [entryOf realCode] "inc" [.int 5] 10 = .halted [.int 6] m :=
  ⟨_, rfl⟩

theorem wrongPrimitive_runs : ∃ m, execute [entryOf wrongPrimitive] "inc" [.int 5] 10 = .halted [.int 4] m :=
  ⟨_, rfl⟩

theorem wrongLiteral_runs : ∃ m, execute [entryOf wrongLiteral] "inc" [.int 5] 10 = .halted [.int 7] m :=
  ⟨_, rfl⟩

/-- An image of `inc` that halts from `5` with a single integer other than `6`
does not stand for `dictionary`. -/
theorem rejected {code : List Target.Instruction} {r : Int} (hr : r ≠ 6) {m : Machine}
    (hrun : execute [entryOf code] "inc" [.int 5] 10 = .halted [.int r] m) :
    ¬ ImageRel names dictionary [entryOf code] := by
  intro hI
  obtain ⟨e, w, he, hw, hcode⟩ := hI "inc" ("inc", "inc") rfl
  simp [dictionary] at he
  subst he
  have hS : ListRel (ValRel true names) [.literal (.int 5)] [.int 5] :=
    .cons (.int rfl) .nil
  rcases execute_halted hI hw hcode hS hrun with ⟨S', n, hreach, hrel⟩ | ⟨⟨_, hworld⟩, _⟩
  rotate_left
  · simp at hworld
  obtain ⟨k, hint⟩ := interpreter_run
  obtain ⟨rfl, _, _⟩ := terminal_unique hreach hint
  cases hrel with
  | cons hv _ => cases hv; exact hr rfl

theorem wrongPrimitive_rejected : ¬ ImageRel names dictionary [entryOf wrongPrimitive] :=
  have ⟨_, h⟩ := wrongPrimitive_runs
  rejected (by decide) h

theorem wrongLiteral_rejected : ¬ ImageRel names dictionary [entryOf wrongLiteral] :=
  have ⟨_, h⟩ := wrongLiteral_runs
  rejected (by decide) h

/-! ### Worlds -/

def worldBefore : Firth.World.State :=
  { stdin := [104, 105], args := [], files := [], stdout := .ofBytes [97], stderr := .ofBytes [] }

/-- `inc` run above a `World`: the real image keeps the state, and the first
part of `compileWords_correct` covers the run. -/
theorem real_runs_over_world : ∃ m, execute [entryOf realCode] "inc"
    [.int 5, .world worldBefore] 10 = .halted [.int 6, .world worldBefore] m :=
  ⟨_, rfl⟩

/-- A target that changed the state is not related to the interpreter's, so no
theorem that ends in `ListRel (ValRel true M)` holds of it. -/
theorem changedState_rejected {M} {a b : Firth.World.State} (h : a ≠ b) :
    ¬ ValRel true M (.world a) (.world b) := by
  intro hv
  cases hv
  exact h rfl

/-- `io.write-out` compiled to `io.write-err` is refused: on related stacks
the text `b` (byte 98) goes to the wrong stream, so the two do not end in
related stacks. -/
theorem writeOut_as_writeErr_rejected {M} : ¬ ∃ r after,
    sprim (.io .writeOut) [.literal (.text [98]), .world worldBefore] = some r ∧
    tprim (.io .writeErr) [.primitiveValue Target.textTag (Target.textBytes [98]),
      .world worldBefore] = some after ∧ ListRel (ValRel true M) r after := by
  intro ⟨_, r, ran, hr, hrel⟩
  cases ran
  have hr' : r = [.world { worldBefore with stderr := .ofBytes [98] }] := by
    have : tprim (.io .writeErr) [.primitiveValue Target.textTag (Target.textBytes [98]),
        .world worldBefore] = some [.world { worldBefore with stderr := .ofBytes [98] }] := rfl
    rw [this] at hr
    cases hr
    rfl
  subst hr'
  cases hrel with
  | cons hv _ => exact changedState_rejected (by decide) hv

/-- The control: the right key agrees on the same stacks. -/
theorem writeOut_agrees {M} : PrimAgree true M (.io .writeOut) [.literal (.text [98]), .world worldBefore]
    [.primitiveValue Target.textTag (Target.textBytes [98]), .world worldBefore] :=
  io_agree (.cons .text (.cons (.world rfl) .nil))

/-! The same miscompile of a whole image. The source word is
`: inc "b" prim io.write-out ;`, under the name the image already has. -/

def sayProgram : Firth.Interpreter.Program :=
  .cons (.lit (.text [98])) (.cons (.prim (.io .writeOut)) .empty)

def sayDictionary : Firth.Interpreter.Dictionary := fun name =>
  if name == "inc" then
    some { type := { rowVariables := [], input := .row "ρ", output := .row "ρ" }, body := sayProgram }
  else none

def sayCode (primitive : Firth.Interpreter.PrimKey) : List Target.Instruction :=
  [.pushLiteral (.primitiveValue Target.textTag (Target.textBytes [98])), .prim primitive]

-- The real lowering, and the control below: its image stands for the source.
theorem say_lowers : lowerProgram { word := "inc", words := names } sayProgram =
    .ok (sayCode (.io .writeOut)) := rfl

theorem say_image : ImageRel names sayDictionary [entryOf (sayCode (.io .writeOut))] := by
  intro name entry h
  have hn : name = "inc" := by
    simp only [names, List.find?_cons, List.find?_nil] at h
    split at h
    · rename_i hb; exact (beq_iff_eq.mp hb).symm
    · cases h
  subst hn
  simp only [names, List.find?_cons, List.find?_nil] at h
  cases h
  refine ⟨_, entryOf (sayCode (.io .writeOut)), rfl, rfl, ?_⟩
  exact lowerProgram_rel (context := { word := "inc", words := names }) rfl sayProgram _ say_lowers []

/-- The interpreter's run from `worldBefore` writes to standard output, and
quotes nothing on the way. -/
theorem say_run {c : Firth.Interpreter.Config} {n k : Nat}
    (h : Firth.Logic.Reaches Firth.Logic.int64Gamma sayDictionary Firth.Interpreter.defaultCosts
      ⟨[.world worldBefore], sayProgram⟩ c n k) :
    ¬ WorldCaptureAt c ∧
      (c.program = .empty → c.stack = [.world (worldBefore.writeOut [98])]) := by
  obtain ⟨trace, _, _⟩ := h
  cases trace with
  | nil => exact ⟨(by rintro ⟨_, _, _, _, hp⟩; simp [sayProgram] at hp), (by intro hp; simp [sayProgram] at hp)⟩
  | cons _ first trace =>
    cases first
    cases trace with
    | nil => exact ⟨(by rintro ⟨_, _, _, _, hp⟩; simp at hp), (by intro hp; simp at hp)⟩
    | cons _ second trace =>
      cases second
      cases trace with
      | nil => exact ⟨(by rintro ⟨_, _, _, _, hp⟩; simp at hp), fun _ => rfl⟩
      | cons _ third _ => cases third

/-- The image with `io.write-err` for `io.write-out` runs to its end and does not
stand for the source. -/
theorem writeErr_image_rejected :
    ¬ ImageRel names sayDictionary [entryOf (sayCode (.io .writeErr))] := by
  intro hI
  obtain ⟨m, hrun⟩ : ∃ m, execute [entryOf (sayCode (.io .writeErr))] "inc" [.world worldBefore] 10 =
      .halted [.world { worldBefore with stderr := .ofBytes [98] }] m := ⟨_, rfl⟩
  obtain ⟨e, w, he, hw, hcode⟩ := hI "inc" ("inc", "inc") rfl
  simp [sayDictionary] at he
  subst he
  have hS : ListRel (ValRel true names) [.world worldBefore] [.world worldBefore] :=
    .cons (.world rfl) .nil
  rcases execute_halted hI hw hcode hS hrun with ⟨S', n, hreach, hrel⟩ | ⟨_, cfg, n, k, hreach, hquote⟩
  · obtain rfl := (say_run hreach).2 rfl
    cases hrel with
    | cons hv _ => exact changedState_rejected (by decide) hv
  · exact (say_run hreach).1 hquote

/-- A write that drops the text already written is refused. -/
theorem lostOutput_rejected {M} :
    ¬ ValRel true M (.world (worldBefore.writeOut [98]))
      (.world { worldBefore with stdout := .ofBytes [98] }) :=
  changedState_rejected (by decide)

/-- The copy exception is needed: the interpreter's untyped rules copy a
`World`, and the target refuses. -/
theorem copy_is_refused : ∃ m, execute [entryOf [.dup]] "inc" [.world worldBefore] 10 =
      .trapped .resourceFault m ∧
    Firth.Interpreter.step Firth.Logic.int64Gamma dictionary Firth.Interpreter.defaultCosts
        ⟨[.world worldBefore], .cons .dup .empty⟩ =
      .stepped ⟨[.world worldBefore, .world worldBefore], .empty⟩ 1 :=
  ⟨_, rfl, rfl⟩

end Firth.Compiler.LoweringSimulationMutants
