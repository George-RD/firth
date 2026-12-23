import compiler.Firth.LoweringPrimitives

/-!
The target machine simulates the reference interpreter on lowered code.

Step 3 of `todo.compiler-vm-agreement-proof`.

## What is proved

`compileWords_correct`: for each source word that `compileWords` compiles,
run on the target from a stack that stands for the interpreter stack `S`,

* when the target halts, the interpreter runs the word's body from `S` to a
  terminal configuration whose stack stands for the target's, and the target's
  kernel cost is exactly the cost the interpreter charges;
* when the interpreter runs the body from `S` to a terminal configuration in
  `N` steps charging `k`, the target given at least `N` fuel halts with a
  related stack and kernel cost `k`, unless the target exceeds its 256-frame
  call-depth bound, a VM resource limit the interpreter does not model.

A `World` stands for a `World` with the same state, so related final stacks
that hold one mean the same bytes written, the same input left and the same
files. A run of a well-typed program ends with the `World` it was given, on
the stack or in a quotation left there. An ill-typed one may discard it in the
interpreter (`dec.world-primitives` item 1). Where `S`
holds a `World` there are two more exceptions, both about what the
interpreter's run does with it (`WorldRun`; false of any `S` without one):

* `WorldCopyAt`: it copies or discards the `World`, which its untyped rules
  allow and the target refuses. This excepts the second part only, and no
  typed program does it (`typed_no_world_copy` in `LoweringWorlds.lean`).
* `WorldCaptureAt`: it quotes the `World`. The quotation is linear, and
  `ValRel` relates `many` quotations only, so both parts except it. A
  typed program can do this, so it is a real gap
  (`todo.compiler-linear-captures`): in source, a `World` named as a local and
  used inside a quotation run by `call` or `dip`, or an explicit `quote`. An
  `if` branch, and so the body of a recursive loop, cannot capture the
  `World`, because the typing asks for `many` branches and the target faults
  on a linear one. It takes the `World` from the stack, which is covered
  unless the branch itself quotes it there.

The interpreter runs under `int64Gamma`, the reference runner's registry,
which faults wherever the target traps on an integer result outside i64, the
length of a sequence of 2^63 or more elements included (`dec.int64-arithmetic`),
so no length needs an exception.

`execute_of_stuck` and `execute_trapped` relate faults: when the interpreter
gets stuck after `n` steps, the target given more than `n` fuel traps, and not
for want of fuel; and a target trap other than the depth bound and fuel
exhaustion means the interpreter gets stuck, with the same exceptions for a
`World`. The kernel cost spent before a
fault is not related.

The one hypothesis is that the interpreter's dictionary gives each source word
its checked body. Typing is not assumed. The compiler refuses a body holding
the interpreter's run-time `push` atom, which costs nothing in the interpreter
and has no free target instruction, so every program it accepts is covered.

What this does not cover: the cost of a run that faults; the target's total cost adds a word-entry charge
the interpreter has no counterpart for, so only the kernel cost is related;
the target semantics is a Lean model of `target-spec.md` that the Rust VM is
tested against (step 2), not proved against; and the image the VM loads is
the one `Compile.lean` serialises, which this proof does not cover.
`LoweringSimulationMutants.lean` plants miscompiled images that the theorems
reject.

## The machine relation

A target machine stands for an interpreter configuration when its stack is
related value by value and its frames, read innermost first, spell out the
interpreter's program: each frame's remaining code, followed by the value a
`DIP` frame restores when it ends, followed by its callers. The interpreter
keeps that restore as an administrative `push` atom, which is why a `DIP`
frame's exit is part of the program.
-/

namespace Firth.Compiler.LoweringCorrect

open Firth.Compiler Firth.Compiler.Lowering Firth.Compiler.TargetSemantics
open Firth.Interpreter (Config)

variable {T : Firth.Interpreter.Decls}

/-- A frame as the lowering's code leaves it: its code stands for `p`, its
capture slots hold no linear value and none is consumed, and a transfer from
its last instruction may replace it. -/
structure FrameOk (T : Firth.Interpreter.Decls) (W : Bool) (M : List (String × String)) (f : Frame) (p : SProgram) : Prop where
  code : CodeRel T W M f.captures f.code p
  consumed : f.consumed = fresh f.captures
  many : linearValues f.captures = false
  tail : f.allowTail = true

/-- What a frame's exit adds to the program after its code: nothing, or the
value a `DIP` restores. -/
inductive ExitRel (T : Firth.Interpreter.Decls) (W : Bool) (M : List (String × String)) : Exit → SProgram → SProgram → Prop
  | halt {q} : ExitRel T W M .halt q q
  | plain {q} : ExitRel T W M .plain q q
  | checked {q} : ExitRel T W M .checked q q
  | dip {q v saved} : ValRel T W M v saved → ExitRel T W M (.dip saved) q (.cons (.push v) q)

inductive FramesRel (T : Firth.Interpreter.Decls) (W : Bool) (M : List (String × String)) : List Frame → SProgram → Prop
  | nil : FramesRel T W M [] .empty
  | cons {f callers p q q'} : FrameOk T W M f p → ExitRel T W M f.exit q q' → FramesRel T W M callers q →
      FramesRel T W M (f :: callers) (p.append q')

/-! ## Small facts -/

theorem CodeRel.nil_inv {W M caps p} (h : CodeRel T W M caps [] p) : p = .empty := by
  cases h; rfl

theorem fresh_length (caps : List TValue) : (fresh caps).length = caps.length := by
  simp [fresh]

theorem fresh_append (a b : List TValue) : fresh (a ++ b) = fresh a ++ fresh b := by
  simp [fresh]

theorem owesCapture_fresh : ∀ caps : List TValue, linearValues caps = false →
    owesCapture caps (fresh caps) = false
  | [], _ => rfl
  | v :: caps, h => by
      simp only [linearValues, Bool.or_eq_false_iff] at h
      have := owesCapture_fresh caps h.2
      simp only [fresh, List.map_cons, owesCapture, h.1, Bool.false_and, Bool.false_or] at this ⊢
      exact this

theorem program_empty_append (q : SProgram) : Firth.Interpreter.Program.append .empty q = q := rfl

theorem program_cons_append (a : Firth.Interpreter.Atom) (p q : SProgram) :
    Firth.Interpreter.Program.append (.cons a p) q = .cons a (p.append q) := rfl

section Simulation
variable {D : Firth.Interpreter.Dictionary}

local notation "Reach" => Firth.Logic.Reaches (Firth.Interpreter.standardGamma T) D Firth.Interpreter.defaultCosts
local notation "istep" => Firth.Interpreter.step (Firth.Interpreter.standardGamma T) D Firth.Interpreter.defaultCosts

theorem istep_push (v : SValue) (S : List SValue) (q : SProgram) :
    istep ⟨S, .cons (.push v) q⟩ = .stepped ⟨v :: S, q⟩ 0 := rfl

/-- Ending finished frames is a run of zero-cost interpreter steps: none for a
plain return, one administrative `push` for each `DIP` restore. It never
faults on related frames, which owe no capture. -/
theorem unwind_sim {W M} {frames : List Frame} {P : SProgram} (hF : FramesRel T W M frames P) :
    ∀ {s : List TValue} {S : List SValue}, ListRel (ValRel T W M) S s →
      ∃ s' frames' S' P' n, unwind s frames = .ok (s', frames') ∧
        Reach ⟨S, P⟩ ⟨S', P'⟩ n 0 ∧ ListRel (ValRel T W M) S' s' ∧ FramesRel T W M frames' P' ∧
        ∀ f rest, frames' = f :: rest → f.code ≠ [] := by
  induction hF with
  | nil =>
      intro s S hS
      exact ⟨s, [], S, .empty, 0, by simp [unwind], Firth.Logic.Reaches.refl _, hS, .nil,
        by simp⟩
  | @cons f callers p q q' hf he hc ih =>
      intro s S hS
      rcases f with ⟨word, code, caps, consumed, exit, allowTail⟩
      obtain ⟨hcodeRel, hconsumed, hmany, htail⟩ := hf
      simp only at hcodeRel hconsumed hmany htail he
      subst hconsumed
      cases code with
      | nil =>
          have hp : p = .empty := hcodeRel.nil_inv
          subst hp
          rw [program_empty_append]
          cases he with
          | halt => simpa [unwind] using ih hS
          | plain => simpa [unwind] using ih hS
          | checked => simpa [unwind, owesCapture_fresh _ hmany] using ih hS
          | @dip _ v saved hv =>
              obtain ⟨s', frames', S', P', n, hu, hr, hs', hf', hne⟩ := ih (.cons hv hS)
              exact ⟨s', frames', S', P', n + 1, by simpa [unwind, owesCapture_fresh _ hmany] using hu,
                by simpa using Firth.Logic.Reaches.head (istep_push v S q) hr, hs', hf', hne⟩
      | cons i rest =>
          refine ⟨s, ⟨word, i :: rest, caps, fresh caps, exit, allowTail⟩ :: callers, S, p.append q', 0,
            by rw [unwind]; rfl, Firth.Logic.Reaches.refl _, hS,
            .cons (f := ⟨word, i :: rest, caps, fresh caps, exit, allowTail⟩)
              ⟨hcodeRel, rfl, hmany, htail⟩ he hc, ?_⟩
          intro g r h; cases h; simp

/-- The interpreter cannot step. -/
def Stuck (T : Firth.Interpreter.Decls) (D : Firth.Interpreter.Dictionary) (cfg : Config) : Prop :=
  ∃ c, Firth.Interpreter.step (Firth.Interpreter.standardGamma T) D Firth.Interpreter.defaultCosts cfg = .stuck c

/-- The image publishes, under each name the map gives a source word, code that
stands for that word's body. No body holds a `World`, so the relation without
one says this (`CodeRel.cast`). -/
def ImageRel (T : Firth.Interpreter.Decls) (M : List (String × String)) (D : Firth.Interpreter.Dictionary)
    (image : List Target.WordEntry) : Prop :=
  ∀ name entry, M.find? (fun e => e.1 == name) = some entry →
    ∃ e w, D name = some e ∧ image.find? (·.name == entry.2) = some w ∧ CodeRel T false M [] w.code e.body

/-- The interpreter is about to copy or discard a `World`, which its rules
allow and the target refuses with a `resource-fault`. No typed program does
(`typed_no_world_copy` in `LoweringWorlds.lean`). -/
def WorldCopyAt (cfg : Config) : Prop :=
  (∃ state S rest, cfg.stack = .world state :: S ∧
    (cfg.program = .cons .dup rest ∨ cfg.program = .cons .drop rest)) ∨
  ∃ n state rest, cfg.program = .cons (.pick n) rest ∧ cfg.stack[n]? = some (.world state)

/-- The interpreter is about to quote a `World`. The quotation it makes is
linear, and `ValRel` relates no linear quotation
(`todo.compiler-linear-captures`), so nothing is said of the run from here
on. -/
def WorldCaptureAt (cfg : Config) : Prop :=
  ∃ state S rest, cfg.stack = .world state :: S ∧ cfg.program = .cons .quote rest

/-- Why the target refuses to go on from `cfg`: the interpreter is stuck there
too, or, if a `World` may be related, is about to copy or discard one. -/
def Refused (T : Firth.Interpreter.Decls) (W : Bool) (D : Firth.Interpreter.Dictionary) (cfg : Config) : Prop :=
  Stuck T D cfg ∨ W = true ∧ WorldCopyAt cfg

/-- The interpreter's run from `cfg` comes to a point where it quotes a
`World`, which is where the simulation ends. -/
def Escapes (T : Firth.Interpreter.Decls) (W : Bool) (D : Firth.Interpreter.Dictionary) (cfg : Config) : Prop :=
  W = true ∧ ∃ cfg' n k,
    Firth.Logic.Reaches (Firth.Interpreter.standardGamma T) D Firth.Interpreter.defaultCosts cfg cfg' n k ∧
      WorldCaptureAt cfg'

/-- What one validated, charged instruction does, against the interpreter
configuration `cfg` its frame stands for. -/
def InstrOk (T : Firth.Interpreter.Decls) (W : Bool) (M : List (String × String)) (D : Firth.Interpreter.Dictionary) (cfg : Config)
    (cost : Cost) : Effect → Prop
  | .ok stack frames cost' => ∃ S' P' n k,
      Firth.Logic.Reaches (Firth.Interpreter.standardGamma T) D Firth.Interpreter.defaultCosts cfg ⟨S', P'⟩ (n + 1) k ∧
      cost'.kernel = cost.kernel + k ∧ ListRel (ValRel T W M) S' stack ∧ FramesRel T W M frames P'
  | .fault trap _ _ _ => trap = .callDepthExceeded ∨ Stuck T D cfg

theorem listRel_length {α β} {R : α → β → Prop} : ∀ {a b}, ListRel R a b → a.length = b.length
  | _, _, .nil => rfl
  | _, _, .cons _ h => by simp [listRel_length h]

theorem listRel_getElem? {α β} {R : α → β → Prop} : ∀ {a b}, ListRel R a b → ∀ n : Nat,
    (a[n]? = none ∧ b[n]? = none) ∨ ∃ x y, a[n]? = some x ∧ b[n]? = some y ∧ R x y
  | _, _, .nil, _ => .inl ⟨rfl, rfl⟩
  | _, _, .cons h _, 0 => .inr ⟨_, _, rfl, rfl, h⟩
  | _, _, .cons _ t, n + 1 => by simpa using listRel_getElem? t n

theorem ValRel.usage {W M v t} (h : ValRel T W M v t) (hl : linearValue t = false) :
    Firth.Interpreter.quotationUsage v = .many := by
  cases h with
  | world => simp [linearValue] at hl
  | _ => rfl

theorem CodeRel.usage {W M caps} (hl : linearValues caps = false) :
    ∀ {c p}, CodeRel T W M caps c p → Firth.Interpreter.programUsage p = .many
  | _, _, .nil => rfl
  | _, _, .lit _ h => by simp [Firth.Interpreter.programUsage, Firth.Interpreter.atomUsage, h.usage hl,
      Firth.Interpreter.usageMeet]
  | _, _, .quotation hq h => by
      simp [Firth.Interpreter.programUsage, Firth.Interpreter.atomUsage, hq.usage rfl, h.usage hl,
        Firth.Interpreter.usageMeet]
  | _, _, .capture hi hv h => by
      simp [Firth.Interpreter.programUsage, Firth.Interpreter.atomUsage,
        hv.usage (not_linear_of_get hl hi), h.usage hl, Firth.Interpreter.usageMeet]
  | _, _, .dup h | _, _, .drop h | _, _, .swap h | _, _, .pick h | _, _, .roll h | _, _, .dip h
  | _, _, .call h | _, _, .compose h | _, _, .quote h | _, _, .ifThenElse h | _, _, .word _ h
  | _, _, .prim _ h => by
      simp [Firth.Interpreter.programUsage, Firth.Interpreter.atomUsage, h.usage hl,
        Firth.Interpreter.usageMeet]

theorem reach1 {a b : Config} {k : Nat} (h : istep a = .stepped b k) : Reach a b 1 k := by
  simpa using Firth.Logic.Reaches.head h (Firth.Logic.Reaches.refl b)

theorem isLiteral_of {W M l v} (h : ValRel T W M (.literal l) v) : isLiteral T v = true := by
  cases h with
  | int h => exact h
  | bool => rfl
  | data boxed typed range =>
      have typed : l.wellTyped T = true := typed
      have range : l.inRange = true := range
      simp [isLiteral, boxed, typed, range]

theorem stuck_self {cfg : Config} (h : istep cfg = .stuck cfg) : Stuck T D cfg := ⟨cfg, h⟩

theorem refused_self {W : Bool} {cfg : Config} (h : istep cfg = .stuck cfg) : Refused T W D cfg :=
  .inl (stuck_self h)

theorem listRel_rollOut {W M} : ∀ {S : List SValue} {s : List TValue}, ListRel (ValRel T W M) S s → ∀ n : Nat,
    (Firth.Interpreter.rollOut S n = none ∧ TargetSemantics.rollOut s n = none) ∨
    ∃ x y S' s', Firth.Interpreter.rollOut S n = some (x, S') ∧ TargetSemantics.rollOut s n = some (y, s') ∧
      ValRel T W M x y ∧ ListRel (ValRel T W M) S' s'
  | _, _, .nil, _ => .inl ⟨rfl, rfl⟩
  | _, _, .cons h t, 0 => .inr ⟨_, _, _, _, rfl, rfl, h, t⟩
  | _, _, .cons h t, n + 1 => by
      rcases listRel_rollOut t n with ⟨h1, h2⟩ | ⟨x, y, S', s', h1, h2, hx, hr⟩
      · exact .inl ⟨by simp [Firth.Interpreter.rollOut, h1], by simp [TargetSemantics.rollOut, h2]⟩
      · exact .inr ⟨x, y, _, _, by simp [Firth.Interpreter.rollOut, h1], by simp [TargetSemantics.rollOut, h2],
          hx, .cons h hr⟩

theorem rollOut_none_iff : ∀ (s : List TValue) (n : Nat), TargetSemantics.rollOut s n = none ↔ s.length ≤ n
  | [], n => by simp [TargetSemantics.rollOut]
  | _ :: s, 0 => by simp [TargetSemantics.rollOut]
  | _ :: s, n + 1 => by simp [TargetSemantics.rollOut, rollOut_none_iff s n]

theorem istep_prim (name : Firth.Interpreter.PrimKey) (S : List SValue) (P : SProgram) :
    istep ⟨S, .cons (.prim name) P⟩ =
      match sprim T name S with
      | some r => .stepped ⟨r, P⟩ 1
      | none => .stuck ⟨S, .cons (.prim name) P⟩ := by
  simp only [Firth.Interpreter.step, sprim]
  cases (Firth.Interpreter.standardGamma T).primitive name with
  | none => rfl
  | some spec =>
      simp only [Option.bind_some]
      cases spec.delta S <;> rfl

theorem validate_prim (k : Firth.Interpreter.PrimKey) (s : List TValue) (caps : List TValue) (cons : List Bool) :
    validate T (.prim k) s caps cons = validate T (.prim k) s [] [] := rfl

theorem tprim_of_validate {k : Firth.Interpreter.PrimKey} {s : List TValue} (h : validate T (.prim k) s [] [] = none) :
    tprim T k s = primitiveDelta T k s := by simp [tprim, h]

theorem instr_sim {W M image} (hI : ImageRel T M D image) {f : Frame} {callers : List Frame}
    {i : Target.Instruction} {rest : TCode} {P0 q q' : SProgram} {S : List SValue} {s : List TValue}
    {c : Cost}
    (hcode : CodeRel T W M f.captures (i :: rest) P0) (hcons : f.consumed = fresh f.captures)
    (hmany : linearValues f.captures = false) (htail : f.allowTail = true)
    (he : ExitRel T W M f.exit q q') (hc : FramesRel T W M callers q) (hS : ListRel (ValRel T W M) S s) :
    (∀ t, validate T i s f.captures f.consumed = some t → Refused T W D ⟨S, P0.append q'⟩) ∧
    (validate T i s f.captures f.consumed = none →
      InstrOk T W M D ⟨S, P0.append q'⟩ c (exec T image f callers i rest s (charge c i)) ∨
        W = true ∧ WorldCaptureAt ⟨S, P0.append q'⟩) := by
  have here : ∀ {pr}, CodeRel T W M f.captures rest pr →
      FramesRel T W M ({ f with code := rest } :: callers) (pr.append q') :=
    fun h => .cons (f := { f with code := rest }) ⟨h, hcons, hmany, htail⟩ he hc
  suffices h : (∀ t, validate T i s f.captures f.consumed = some t → Refused T W D ⟨S, P0.append q'⟩) ∧
      (validate T i s f.captures f.consumed = none →
        InstrOk T W M D ⟨S, P0.append q'⟩ c (exec T image f callers i rest s (charge c i))) ∨
      W = true ∧ WorldCaptureAt ⟨S, P0.append q'⟩ ∧ validate T i s f.captures f.consumed = none by
    rcases h with h | ⟨hW, hcap, hv⟩
    · exact ⟨h.1, fun hv => .inl (h.2 hv)⟩
    · exact ⟨fun t ht => by (rw [hv] at ht; cases ht), fun _ => .inr ⟨hW, hcap⟩⟩
  cases hcode with
  | lit hv hr =>
      left
      refine ⟨fun t ht => by simp [validate, isLiteral_of hv] at ht, fun _ => ?_⟩
      refine ⟨_, _, 0, 1, ?_, by simp [charge], .cons hv hS, here hr⟩
      apply reach1
      cases hv with
      | data _ typed _ =>
          have typed : Firth.Interpreter.Literal.wellTyped T _ = true := typed
          simp [Firth.Interpreter.step, Firth.Interpreter.Program.append,
            Firth.Interpreter.standardGamma, typed]
      | _ => rfl
  | quotation hq hr =>
      left
      refine ⟨fun t ht => by simp [validate, linearValues] at ht, fun _ => ?_⟩
      refine ⟨_, _, 0, 1, ?_, by simp [charge], .cons (.quotation hq rfl) hS, here hr⟩
      apply reach1
      rw [program_cons_append]; simp [Firth.Interpreter.step, hq.usage rfl]
  | dup hr =>
      left
      cases hS with
      | nil =>
          refine ⟨fun _ _ => .inl ⟨_, rfl⟩, fun h => by simp [validate] at h⟩
      | cons hv hS' =>
          rcases hv.many_or_world with hl | ⟨hW, state, rfl, rfl⟩
          · refine ⟨fun t ht => by simp [validate, hl] at ht, fun _ => ?_⟩
            exact ⟨_, _, 0, 1, reach1 rfl, by simp [charge], .cons hv (.cons hv hS'), here hr⟩
          · exact ⟨fun _ _ => .inr ⟨hW, .inl ⟨state, _, _, rfl, .inl rfl⟩⟩,
              fun h => by simp [validate, linearValue] at h⟩
  | drop hr =>
      left
      cases hS with
      | nil =>
          refine ⟨fun _ _ => .inl ⟨_, rfl⟩, fun h => by simp [validate] at h⟩
      | cons hv hS' =>
          rcases hv.many_or_world with hl | ⟨hW, state, rfl, rfl⟩
          · refine ⟨fun t ht => by simp [validate, hl] at ht, fun _ => ?_⟩
            exact ⟨_, _, 0, 1, reach1 rfl, by simp [charge], hS', here hr⟩
          · exact ⟨fun _ _ => .inr ⟨hW, .inl ⟨state, _, _, rfl, .inr rfl⟩⟩,
              fun h => by simp [validate, linearValue] at h⟩
  | swap hr =>
      left
      rcases hS with _ | ⟨hv, _ | ⟨hw, hS'⟩⟩
      · exact ⟨fun _ _ => .inl ⟨_, rfl⟩, fun h => by simp [validate] at h⟩
      · exact ⟨fun _ _ => .inl ⟨_, rfl⟩, fun h => by simp [validate] at h⟩
      · refine ⟨fun t ht => by simp [validate] at ht; omega, fun _ => ?_⟩
        exact ⟨_, _, 0, 1, reach1 rfl, by simp [charge], .cons hw (.cons hv hS'), here hr⟩
  | capture hi hv hr =>
      left
      have hlt : _ < f.captures.length := (List.getElem?_eq_some_iff.mp hi).1
      refine ⟨fun t ht => ?_, fun _ => ?_⟩
      · rw [hcons] at ht
        simp [validate, fresh, hlt] at ht; omega
      · simp only [exec, hi, Option.getD_some, not_linear_of_get hmany hi, Bool.false_eq_true, ↓reduceIte]
        exact ⟨_, _, 0, 0, reach1 rfl, by simp [charge], .cons hv hS, here hr⟩
  | pick hr =>
      left
      rename_i n _
      rcases listRel_getElem? hS n with ⟨h1, h2⟩ | ⟨x, y, h1, h2, hxy⟩
      · exact ⟨fun _ _ => refused_self (by simp [Firth.Interpreter.step, program_cons_append, h1]),
          fun h => by simp [validate, h2] at h⟩
      · rcases hxy.many_or_world with hl | ⟨hW, state, rfl, rfl⟩
        · refine ⟨fun t ht => by simp [validate, h2, hl] at ht, fun _ => ?_⟩
          simp only [exec, h2]
          refine ⟨_, _, 0, 1, reach1 ?_, by simp [charge], .cons hxy hS, here hr⟩
          simp [Firth.Interpreter.step, program_cons_append, h1]
        · exact ⟨fun _ _ => .inr ⟨hW, .inr ⟨n, state, _, rfl, h1⟩⟩,
            fun h => by simp [validate, h2, linearValue] at h⟩
  | roll hr =>
      left
      rename_i n _
      rcases listRel_rollOut hS n with ⟨h1, h2⟩ | ⟨x, y, S', s', h1, h2, hxy, hr'⟩
      · refine ⟨fun _ _ => refused_self (by simp [Firth.Interpreter.step, program_cons_append, h1]), fun h => ?_⟩
        · simp only [validate] at h
          rw [if_pos ((rollOut_none_iff s n).mp h2)] at h
          cases h
      · refine ⟨fun t ht => ?_, fun _ => ?_⟩
        · simp only [validate] at ht
          rw [if_neg (fun hle => by rw [(rollOut_none_iff s n).mpr hle] at h2; cases h2)] at ht
          cases ht
        · simp only [exec, h2]
          refine ⟨_, _, 0, 1, reach1 ?_, by simp [charge], .cons hxy hr', here hr⟩
          simp [Firth.Interpreter.step, program_cons_append, h1]
  | quote hr =>
      cases hS with
      | nil => exact .inl ⟨fun _ _ => refused_self rfl, fun h => by simp [validate] at h⟩
      | cons hv hS' =>
          rcases hv.many_or_world with hl | ⟨hW, state, rfl, rfl⟩
          · refine .inl ⟨fun t ht => by simp [validate] at ht, fun _ => ?_⟩
            refine ⟨_, _, 0, 1, reach1 ?_, by simp [charge],
              .cons (.quotation (caps := [_]) (.capture rfl hv .nil) (by simp [linearValues, hl])) hS',
              here hr⟩
            simp [Firth.Interpreter.step, program_cons_append, hv.usage hl]
          · exact .inr ⟨hW, ⟨state, _, _, rfl, rfl⟩, by simp [validate]⟩
  | prim hk hr =>
      left
      rename_i k _
      have hag := prim_agree hk hS
      rw [validate_prim]
      refine ⟨fun t ht => ?_, fun hv => ?_⟩
      · cases hsp : sprim T k S with
        | none => exact refused_self (by rw [program_cons_append, istep_prim, hsp])
        | some r =>
            obtain ⟨r', ht', _⟩ := hag.1 r hsp
            simp [tprim, ht] at ht'
      · have htp := tprim_of_validate hv
        simp only [exec]
        cases hpd : primitiveDelta T k s with
        | some r' =>
            cases hsp : sprim T k S with
            | none => have := hag.2 hsp; rw [htp, hpd] at this; cases this
            | some r =>
                obtain ⟨r'', h1, h2⟩ := hag.1 r hsp
                rw [htp, hpd] at h1
                cases h1
                refine ⟨_, _, 0, 1, reach1 ?_, by simp [charge, primitiveCost], h2, here hr⟩
                rw [program_cons_append, istep_prim, hsp]
        | none =>
            show _ ∨ _
            cases hsp : sprim T k S with
            | none => exact .inr (stuck_self (by rw [program_cons_append, istep_prim, hsp]))
            | some r =>
                obtain ⟨r'', h1, _⟩ := hag.1 r hsp
                rw [htp, hpd] at h1; cases h1
  | call hr =>
      left
      rcases hS with _ | ⟨hv, hS'⟩
      · exact ⟨fun _ _ => refused_self rfl, fun h => by simp [validate] at h⟩
      · cases hv with
        | int _ => exact ⟨fun _ _ => refused_self rfl, fun h => by simp [validate] at h⟩
        | bool => exact ⟨fun _ _ => refused_self rfl, fun h => by simp [validate] at h⟩
        | data _ _ _ => exact ⟨fun _ _ => refused_self rfl, fun h => by simp [validate] at h⟩
        | world _ => exact ⟨fun _ _ => refused_self rfl, fun h => by simp [validate] at h⟩
        | quotation hq hlin =>
            rename_i body code caps
            refine ⟨fun t ht => by simp [validate] at ht, fun _ => ?_⟩
            cases rest with
            | nil =>
                have := hr.nil_inv; subst this
                simp only [exec, htail, hlin, List.isEmpty_nil, Bool.and_self, Bool.not_false, ↓reduceIte]
                refine ⟨_, _, 0, 1, reach1 rfl, by simp [charge], hS', ?_⟩
                exact .cons (f := { enter f.word code caps (fresh caps) .plain with exit := f.exit, allowTail := true })
                  ⟨hq, rfl, hlin, rfl⟩ he hc
            | cons j rest' =>
                simp only [exec, hlin, List.isEmpty_cons, Bool.and_false, Bool.false_and,
                  Bool.false_eq_true, ↓reduceIte]
                split
                · exact .inl rfl
                · refine ⟨_, _, 0, 1, reach1 rfl, by simp [charge], hS', ?_⟩
                  exact .cons (f := enter f.word code caps (fresh caps) .checked)
                    ⟨hq, rfl, hlin, by simp [enter, hlin]⟩ .checked (here hr)
  | dip hr =>
      left
      rcases hS with _ | ⟨hv, _ | ⟨hw, hS'⟩⟩
      · exact ⟨fun _ _ => refused_self rfl, fun h => by simp [validate] at h⟩
      · exact ⟨fun _ _ => refused_self (by cases hv <;> rfl), fun h => by simp [validate] at h⟩
      · cases hv with
        | int _ => exact ⟨fun _ _ => refused_self rfl, fun h => by simp [validate] at h⟩
        | bool => exact ⟨fun _ _ => refused_self rfl, fun h => by simp [validate] at h⟩
        | data _ _ _ => exact ⟨fun _ _ => refused_self rfl, fun h => by simp [validate] at h⟩
        | world _ => exact ⟨fun _ _ => refused_self rfl, fun h => by simp [validate] at h⟩
        | quotation hq hlin =>
            rename_i body code caps
            refine ⟨fun t ht => by simp [validate] at ht, fun _ => ?_⟩
            simp only [exec]
            split
            · exact .inl rfl
            · refine ⟨_, _, 0, 1, reach1 rfl, by simp [charge], hS', ?_⟩
              exact .cons (f := enter f.word code caps (fresh caps) (.dip _))
                ⟨hq, rfl, hlin, by simp [enter, hlin]⟩ (.dip hw) (here hr)
  | compose hr =>
      left
      rcases hS with _ | ⟨hv, _ | ⟨hw, hS'⟩⟩
      · exact ⟨fun _ _ => refused_self rfl, fun h => by simp [validate] at h⟩
      · exact ⟨fun _ _ => refused_self (by cases hv <;> rfl), fun h => by simp [validate] at h⟩
      · cases hv <;> cases hw <;>
          first
          | exact ⟨fun _ _ => refused_self rfl, fun h => by simp [validate, isQuotation] at h⟩
          | skip
        rename_i rbody rcode rcaps hrq hrl lbody lcode lcaps hlq hll
        refine ⟨fun t ht => by simp [validate, isQuotation] at ht, fun _ => ?_⟩
        simp only [exec]
        have hrel : ValRel T W M (.quotation (lbody.append rbody) .many)
            (.quotation (lcode ++ TargetSemantics.rebase lcaps.length rcode) (lcaps ++ rcaps)
              (fresh lcaps ++ fresh rcaps)) := by
          rw [← fresh_append]
          exact .quotation (CodeRel.append hlq.extend hrq.rebase) (by simp [linearValues_append, hll, hrl])
        refine ⟨_, _, 0, 1, reach1 rfl, by simp [charge], .cons hrel hS', here hr⟩
  | ifThenElse hr =>
      left
      rcases hS with _ | ⟨hv, _ | ⟨hw, _ | ⟨hx, hS'⟩⟩⟩
      · exact ⟨fun _ _ => refused_self rfl, fun h => by simp [validate] at h⟩
      · exact ⟨fun _ _ => refused_self (by cases hv <;> rfl), fun h => by simp [validate] at h⟩
      · exact ⟨fun _ _ => refused_self (by cases hv <;> cases hw <;> rfl),
          fun h => by simp [validate] at h⟩
      · cases hv <;> cases hw <;> cases hx <;>
          first
          | exact ⟨fun _ _ => refused_self rfl, fun h => by simp [validate, isQuotation] at h⟩
          | skip
        case data l boxed _ _ =>
          exact ⟨fun _ _ => refused_self (by cases l <;> first | rfl | cases boxed),
            fun h => by simp [validate, isQuotation] at h⟩
        rename_i fbody fcode fcaps hfq hfl tbody tcode tcaps htq htl b
        refine ⟨fun t ht => by simp [validate, isQuotation] at ht, fun _ => ?_⟩
        cases rest with
        | nil =>
            have := hr.nil_inv; subst this
            cases b
            · simp only [exec, htail, hfl, htl, List.isEmpty_nil, Bool.and_self, Bool.or_self,
                Bool.false_eq_true, ↓reduceIte]
              refine ⟨_, _, 0, 1, reach1 rfl, by simp [charge], hS', .cons ⟨?_, rfl, hfl, rfl⟩ he hc⟩
              simpa using hfq
            · simp only [exec, htail, hfl, htl, List.isEmpty_nil, Bool.and_self, Bool.or_self,
                Bool.false_eq_true, ↓reduceIte]
              refine ⟨_, _, 0, 1, reach1 rfl, by simp [charge], hS', .cons ⟨?_, rfl, htl, rfl⟩ he hc⟩
              simpa using htq
        | cons j rest' =>
            cases b
            · simp only [exec, hfl, htl, List.isEmpty_cons, Bool.and_false, Bool.or_self,
                Bool.false_eq_true, ↓reduceIte]
              split
              · exact .inl rfl
              · refine ⟨_, _, 0, 1, reach1 rfl, by simp [charge], hS', ?_⟩
                refine .cons ⟨?_, rfl, hfl, by simp [enter, hfl]⟩ .plain (here hr)
                simpa using hfq
            · simp only [exec, hfl, htl, List.isEmpty_cons, Bool.and_false, Bool.or_self,
                Bool.false_eq_true, ↓reduceIte]
              split
              · exact .inl rfl
              · refine ⟨_, _, 0, 1, reach1 rfl, by simp [charge], hS', ?_⟩
                refine .cons ⟨?_, rfl, htl, by simp [enter, htl]⟩ .plain (here hr)
                simpa using htq
  | word hfind hr =>
      left
      rename_i name entry _
      obtain ⟨e, w, hD, hW, hcw⟩ := hI name entry hfind
      replace hcw : CodeRel T W M [] w.code e.body := hcw.cast rfl
      refine ⟨fun t ht => by simp [validate] at ht, fun _ => ?_⟩
      cases rest with
      | nil =>
          have := hr.nil_inv; subst this
          simp only [exec, hW, htail, List.isEmpty_nil, Bool.and_self, ↓reduceIte]
          refine ⟨_, _, 0, 1, reach1 ?_, by simp [charge, chargeEntry], hS, .cons ⟨hcw, rfl, rfl, rfl⟩ he hc⟩
          simp [Firth.Interpreter.step, program_cons_append, hD, program_empty_append]
      | cons j rest' =>
          simp only [exec, hW, List.isEmpty_cons, Bool.and_false, Bool.false_eq_true, ↓reduceIte]
          split
          · exact .inl rfl
          · refine ⟨_, _, 0, 1, reach1 ?_, by simp [charge, chargeEntry], hS,
              .cons ⟨hcw, rfl, rfl, rfl⟩ .plain (here hr)⟩
            simp [Firth.Interpreter.step, program_cons_append, hD]

end Simulation

section Runs
variable {D : Firth.Interpreter.Dictionary}
local notation "Reach" => Firth.Logic.Reaches (Firth.Interpreter.standardGamma T) D Firth.Interpreter.defaultCosts

/-- Only the fuel check traps for want of fuel. -/
theorem validate_ne_fuel {i : Target.Instruction} {s c : List Target.Value} {k : List Bool} :
    validate T i s c k ≠ some .fuelExhausted := by
  unfold validate
  split <;> (repeat' split) <;> simp <;> (repeat' split) <;> simp
theorem exec_ne_fuel {image f callers i rest s cost} {s' fr c'} :
    exec T image f callers i rest s cost ≠ .fault .fuelExhausted s' fr c' := by
  unfold exec
  split <;> (repeat' split) <;> simp <;> (repeat' split) <;> simp
/-- What one target step says about the interpreter, from the configuration
`cfg` the machine `m` stands for. -/
def StepOk (T : Firth.Interpreter.Decls) (W : Bool) (M : List (String × String)) (D : Firth.Interpreter.Dictionary) (cfg : Config)
    (m : Machine) : Step → Prop
  | .next m' => ∃ S' P' n k,
      Firth.Logic.Reaches (Firth.Interpreter.standardGamma T) D Firth.Interpreter.defaultCosts cfg ⟨S', P'⟩ (n + 1) k ∧
      m'.cost.kernel = m.cost.kernel + k ∧ m'.fuel + 1 = m.fuel ∧
      ListRel (ValRel T W M) S' m'.stack ∧ FramesRel T W M m'.frames P'
  | .halted s m' => ∃ S' n,
      Firth.Logic.Reaches (Firth.Interpreter.standardGamma T) D Firth.Interpreter.defaultCosts cfg ⟨S', .empty⟩ n 0 ∧
      ListRel (ValRel T W M) S' s ∧ m'.cost = m.cost
  | .trapped t _ => t = .callDepthExceeded ∨
      (t = .fuelExhausted ∧ m.fuel = 0 ∧ ∃ cfg' n,
        Firth.Logic.Reaches (Firth.Interpreter.standardGamma T) D Firth.Interpreter.defaultCosts cfg cfg' n 0 ∧
        cfg'.program ≠ .empty) ∨
      t ≠ .fuelExhausted ∧ ∃ cfg' n k,
        Firth.Logic.Reaches (Firth.Interpreter.standardGamma T) D Firth.Interpreter.defaultCosts cfg cfg' n k ∧
        Refused T W D cfg'

/-- Nothing linear is left on a related stack but a `World`, which the target
reports. -/
theorem terminalStack_rel {W M} : ∀ {S : List SValue} {s : List TValue}, ListRel (ValRel T W M) S s →
    terminalStack s = some s
  | _, _, .nil => rfl
  | _, _, .cons hv hr => by
      cases hv <;> simp_all [terminalStack, terminalStack_rel hr, linearValue]

theorem step_sim {W M image} (hI : ImageRel T M D image) {m : Machine} {P : SProgram} {S : List SValue}
    (hF : FramesRel T W M m.frames P) (hS : ListRel (ValRel T W M) S m.stack) :
    StepOk T W M D ⟨S, P⟩ m (step T image m) ∨ Escapes T W D ⟨S, P⟩ := by
  obtain ⟨s', frames', S', P', n, hu, hr, hs', hf', hne⟩ := unwind_sim (D := D) hF hS
  unfold step
  rw [hu]
  cases hf' with
  | nil =>
      simp only [terminalStack_rel hs']
      exact .inl ⟨S', n, hr, hs', rfl⟩
  | @cons f callers p q q' hfo he hc =>
      obtain ⟨hcode, hcons, hmany, htail⟩ := hfo
      cases hcf : f.code with
      | nil => exact absurd hcf (hne f callers rfl)
      | cons i rest =>
          rw [hcf] at hcode
          simp only [hcf]
          by_cases hfuel : m.fuel = 0
          · simp only [hfuel, ↓reduceIte]
            refine .inl (.inr (.inl ⟨rfl, hfuel, _, n, hr, ?_⟩))
            cases hcode <;> simp [program_cons_append]
          · simp only [hfuel, ↓reduceIte]
            have hI2 := instr_sim (D := D) hI (f := f) (callers := callers) (c := m.cost) hcode hcons hmany
              htail he hc hs'
            cases hv : validate T i s' f.captures f.consumed with
            | some t =>
                exact .inl (.inr (.inr ⟨by rintro rfl; exact validate_ne_fuel hv, _, n, 0, hr, hI2.1 t hv⟩))
            | none =>
                rcases hI2.2 hv with hx | ⟨hW, hcap⟩
                rotate_left
                · exact .inr ⟨hW, _, n, 0, hr, hcap⟩
                left
                simp only
                cases hex : exec T image f callers i rest s' (charge m.cost i) with
                | ok s2 fr2 c2 =>
                    rw [hex] at hx
                    obtain ⟨S2, P2, n2, k, hr2, hk, hs2, hf2⟩ := hx
                    refine ⟨S2, P2, n + n2, k, ?_, hk, by simp; omega, hs2, hf2⟩
                    have := Firth.Logic.Reaches.trans hr hr2
                    simpa [Nat.add_assoc] using this
                | fault t s2 fr2 c2 =>
                    rw [hex] at hx
                    rcases hx with h | h
                    · exact .inl h
                    · exact .inr (.inr ⟨by rintro rfl; exact exec_ne_fuel hex, _, n, 0, hr, .inl h⟩)
/-! ## The interpreter is deterministic -/

theorem reaches_split {a b c : Config} {n k n' k' : Nat} (h1 : Reach a b n k) (h2 : Reach a c n' k')
    (hle : n ≤ n') : ∃ k'', Reach b c (n' - n) k'' ∧ k' = k + k'' := by
  rcases h1 with ⟨tr, hl, hc⟩
  subst hl hc
  induction tr generalizing n' k' with
  | nil => exact ⟨k', by simpa [Firth.Interpreter.traceLength] using h2, by simp [Firth.Interpreter.traceCost]⟩
  | @cons start mid fin cost hstep tail ih =>
      rcases h2 with ⟨tr2, hl2, hc2⟩
      subst hl2 hc2
      cases tr2 with
      | nil => simp [Firth.Interpreter.traceLength] at hle
      | @cons _ mid2 _ cost2 hstep2 tail2 =>
          rw [hstep] at hstep2
          cases hstep2
          simp only [Firth.Interpreter.traceLength, Nat.succ_le_succ_iff] at hle
          obtain ⟨k'', h, hk⟩ := ih ⟨tail2, rfl, rfl⟩ hle
          refine ⟨k'', by simpa [Firth.Interpreter.traceLength] using h, ?_⟩
          simp [Firth.Interpreter.traceCost, hk, Nat.add_assoc]

theorem reaches_from_terminal {X : List SValue} {c : Config} {m k : Nat}
    (h : Reach ⟨X, .empty⟩ c m k) : m = 0 ∧ c = ⟨X, .empty⟩ := by
  rcases h with ⟨tr, hl, _⟩
  cases tr with
  | nil => exact ⟨hl.symm, rfl⟩
  | cons _ hstep _ => cases hstep

theorem reaches_from_stuck {c d : Config} {m k : Nat} (hs : Stuck T D c) (h : Reach c d m k) :
    m = 0 ∧ d = c := by
  rcases h with ⟨tr, hl, _⟩
  cases tr with
  | nil => exact ⟨hl.symm, rfl⟩
  | cons _ hstep _ => obtain ⟨_, h⟩ := hs; rw [h] at hstep; cases hstep

/-- A run that reaches a terminal configuration never meets a stuck one. -/
theorem not_stuck_of_terminal {a c : Config} {X : List SValue} {N K n k : Nat}
    (ht : Reach a ⟨X, .empty⟩ N K) (hc : Reach a c n k) (hs : Stuck T D c) : False := by
  rcases Nat.le_total N n with hle | hle
  · obtain ⟨_, h, _⟩ := reaches_split ht hc hle
    obtain ⟨_, rfl⟩ := reaches_from_terminal h
    obtain ⟨_, h⟩ := hs
    cases h
  · obtain ⟨_, h, _⟩ := reaches_split hc ht hle
    obtain ⟨hm, _⟩ := reaches_from_stuck hs h
    obtain ⟨tr, _, _⟩ := h
    have : c = ⟨X, .empty⟩ := by
      cases tr with
      | nil => rfl
      | cons _ hstep _ => obtain ⟨_, h⟩ := hs; rw [h] at hstep; cases hstep
    subst this
    obtain ⟨_, h⟩ := hs
    cases h

/-- Two runs to terminal configurations end in the same one, after the same
steps and cost. -/
theorem terminal_unique {a : Config} {X Y : List SValue} {n k n' k' : Nat}
    (h1 : Reach a ⟨X, .empty⟩ n k) (h2 : Reach a ⟨Y, .empty⟩ n' k') : X = Y ∧ n = n' ∧ k = k' := by
  rcases Nat.le_total n n' with hle | hle
  · obtain ⟨k'', h, hk⟩ := reaches_split h1 h2 hle
    obtain ⟨hm, he⟩ := reaches_from_terminal h
    cases he
    obtain ⟨tr, hl, hc⟩ := h
    cases tr with
    | nil =>
        have hl' : n' - n = 0 := by simpa [Firth.Interpreter.traceLength] using hl.symm
        have hc' : k'' = 0 := by simpa [Firth.Interpreter.traceCost] using hc.symm
        refine ⟨rfl, by omega, by omega⟩
    | cons _ hstep _ => cases hstep
  · obtain ⟨k'', h, hk⟩ := reaches_split h2 h1 hle
    obtain ⟨hm, he⟩ := reaches_from_terminal h
    cases he
    obtain ⟨tr, hl, hc⟩ := h
    cases tr with
    | nil =>
        have hl' : n - n' = 0 := by simpa [Firth.Interpreter.traceLength] using hl.symm
        have hc' : k'' = 0 := by simpa [Firth.Interpreter.traceCost] using hc.symm
        refine ⟨rfl, by omega, by omega⟩
    | cons _ hstep _ => cases hstep

/-! ## Whole runs -/

/-- What a bounded target run says about the interpreter, from the
configuration `cfg` the starting machine `m` stands for. -/
def RunOk (T : Firth.Interpreter.Decls) (W : Bool) (M : List (String × String)) (D : Firth.Interpreter.Dictionary) (cfg : Config)
    (m : Machine) : Outcome → Prop
  | .halted s m' => ∃ S' n k,
      Firth.Logic.Reaches (Firth.Interpreter.standardGamma T) D Firth.Interpreter.defaultCosts cfg ⟨S', .empty⟩ n k ∧
      m'.cost.kernel = m.cost.kernel + k ∧ ListRel (ValRel T W M) S' s
  | .trapped t _ => t = .callDepthExceeded ∨
      (t = .fuelExhausted ∧ ∃ cfg' n k,
        Firth.Logic.Reaches (Firth.Interpreter.standardGamma T) D Firth.Interpreter.defaultCosts cfg cfg' n k ∧
        m.fuel ≤ n ∧ cfg'.program ≠ .empty) ∨
      t ≠ .fuelExhausted ∧ ∃ cfg' n k,
        Firth.Logic.Reaches (Firth.Interpreter.standardGamma T) D Firth.Interpreter.defaultCosts cfg cfg' n k ∧
        Refused T W D cfg'
  | .outOfBound _ => True

theorem RunOk.prepend {W M} {cfg cfg' : Config} {m m' : Machine} {n k : Nat} {o : Outcome}
    (hr : Reach cfg cfg' (n + 1) k) (hk : m'.cost.kernel = m.cost.kernel + k) (hf : m'.fuel + 1 = m.fuel)
    (h : RunOk T W M D cfg' m' o) : RunOk T W M D cfg m o := by
  cases o with
  | halted s m'' =>
      obtain ⟨S', n', k', h1, h2, h3⟩ := h
      exact ⟨S', _, _, Firth.Logic.Reaches.trans hr h1, by rw [h2, hk, Nat.add_assoc], h3⟩
  | trapped t m'' =>
      rcases h with h | ⟨ht, c, n', k', h1, h2, h3⟩ | ⟨hne, c, n', k', h1, h2⟩
      · exact .inl h
      · exact .inr (.inl ⟨ht, c, _, _, Firth.Logic.Reaches.trans hr h1, by omega, h3⟩)
      · exact .inr (.inr ⟨hne, c, _, _, Firth.Logic.Reaches.trans hr h1, h2⟩)
  | outOfBound _ => trivial

theorem Escapes.prepend {W} {cfg cfg' : Config} {n k : Nat} (hr : Reach cfg cfg' n k)
    (h : Escapes T W D cfg') : Escapes T W D cfg := by
  obtain ⟨hW, c, n', k', h1, h2⟩ := h
  exact ⟨hW, c, _, _, Firth.Logic.Reaches.trans hr h1, h2⟩

theorem run_sim {W M image} (hI : ImageRel T M D image) :
    ∀ (bound : Nat) (m : Machine) {P : SProgram} {S : List SValue},
      FramesRel T W M m.frames P → ListRel (ValRel T W M) S m.stack →
        RunOk T W M D ⟨S, P⟩ m (run T image bound m) ∨ Escapes T W D ⟨S, P⟩
  | bound, m, P, S, hF, hS => by
      rcases step_sim (D := D) hI hF hS with hs | hesc
      rotate_left
      · exact .inr hesc
      unfold run
      cases hst : step T image m with
      | halted s m' =>
          rw [hst] at hs
          obtain ⟨S', n, h1, h2, h3⟩ := hs
          exact .inl ⟨S', n, 0, h1, by rw [h3]; rfl, h2⟩
      | trapped t m' =>
          rw [hst] at hs
          rcases hs with h | ⟨ht, hz, c, n, h1, h2⟩ | h
          · exact .inl (.inl h)
          · exact .inl (.inr (.inl ⟨ht, c, n, 0, h1, by omega, h2⟩))
          · exact .inl (.inr (.inr h))
      | next m' =>
          rw [hst] at hs
          obtain ⟨S', P', n, k, h1, h2, h3, h4, h5⟩ := hs
          cases bound with
          | zero => exact .inl trivial
          | succ bound =>
              exact (run_sim hI bound m' h5 h4).imp (RunOk.prepend h1 h2 h3) (Escapes.prepend h1)

/-! ## Running an entry word -/

theorem start_rel {W M} {w : Target.WordEntry} {body : SProgram} (hbody : CodeRel T W M [] w.code body)
    (stack : List TValue) (fuel : Nat) : FramesRel T W M (start w stack fuel).frames body := by
  have := FramesRel.cons (M := M) (f := enter w.name w.code [] [] .halt) (q := .empty)
    ⟨hbody, rfl, rfl, rfl⟩ .halt .nil
  simpa [start, Firth.Logic.programAppend_empty] using this

theorem execute_sim {W M image} (hI : ImageRel T M D image) {entry : String} {w : Target.WordEntry}
    {body : SProgram} (hentry : image.find? (·.name == entry) = some w)
    (hbody : CodeRel T false M [] w.code body)
    {S : List SValue} {stack : List TValue} (hS : ListRel (ValRel T W M) S stack) (fuel : Nat) :
    RunOk T W M D ⟨S, body⟩ (start w stack fuel) (execute T image entry stack fuel) ∨
      Escapes T W D ⟨S, body⟩ := by
  unfold execute
  rw [hentry]
  exact run_sim hI fuel _ (start_rel (hbody.cast rfl) stack fuel) hS

theorem listRel_no_world {M} : ∀ {S : List SValue} {stack : List TValue},
    ListRel (ValRel T true M) S stack → (¬ ∃ state, .world state ∈ S) → ListRel (ValRel T false M) S stack
  | _, _, .nil, _ => .nil
  | _, _, .cons hv hr, hno => by
      refine .cons (hv.cast ?_) (listRel_no_world hr fun ⟨state, h⟩ => hno ⟨state, List.mem_cons_of_mem _ h⟩)
      rcases hv.many_or_world with hl | ⟨_, state, rfl, _⟩
      · exact hl
      · exact absurd ⟨state, List.mem_cons_self⟩ hno

theorem listRel_any_world {M} : ∀ {S : List SValue} {stack : List TValue},
    ListRel (ValRel T false M) S stack → ListRel (ValRel T true M) S stack
  | _, _, .nil => .nil
  | _, _, .cons hv hr => by
      refine .cons (hv.cast ?_) (listRel_any_world hr)
      rcases hv.many_or_world with hl | ⟨hW, _⟩
      · exact hl
      · cases hW

/-- The runs the theorems below do not cover, or cover in part: `S` holds a
`World`, and the interpreter's run from `cfg`, which starts on `S`, comes to
a configuration where `P` holds. For a stack without a `World` it is false
whatever `P` is. -/
def WorldRun (T : Firth.Interpreter.Decls) (D : Firth.Interpreter.Dictionary) (cfg : Config) (P : Config → Prop) : Prop :=
  (∃ state, .world state ∈ cfg.stack) ∧ ∃ cfg' n k,
    Firth.Logic.Reaches (Firth.Interpreter.standardGamma T) D Firth.Interpreter.defaultCosts cfg cfg' n k ∧ P cfg'

/-- Soundness: when the target halts, the interpreter runs the same body from
the related stack to a terminal configuration, its stack related to the
target's, charging exactly the target's kernel cost, unless its run quotes a
`World`. A `World` left on the stack has the same state on both sides. -/
theorem execute_halted {M image} (hI : ImageRel T M D image) {entry : String} {w : Target.WordEntry}
    {body : SProgram} (hentry : image.find? (·.name == entry) = some w)
    (hbody : CodeRel T false M [] w.code body)
    {S : List SValue} {stack : List TValue} (hS : ListRel (ValRel T true M) S stack) {fuel : Nat}
    {s : List TValue} {m' : Machine} (h : execute T image entry stack fuel = .halted s m') :
    (∃ S' n, Reach ⟨S, body⟩ ⟨S', .empty⟩ n m'.cost.kernel ∧ ListRel (ValRel T true M) S' s) ∨
      WorldRun T D ⟨S, body⟩ WorldCaptureAt := by
  have sound : ∀ {W}, ListRel (ValRel T W M) S stack →
      (∃ S' n, Reach ⟨S, body⟩ ⟨S', .empty⟩ n m'.cost.kernel ∧ ListRel (ValRel T W M) S' s) ∨
        Escapes T W D ⟨S, body⟩ := by
    intro W hS
    rcases execute_sim hI hentry hbody hS fuel with hsim | hesc
    · rw [h] at hsim
      obtain ⟨S', n, k, h1, h2, h3⟩ := hsim
      refine .inl ⟨S', n, ?_, h3⟩
      rw [h2]
      simpa [start] using h1
    · exact .inr hesc
  by_cases hworld : ∃ state, .world state ∈ S
  · exact (sound hS).imp id fun ⟨_, hesc⟩ => ⟨hworld, hesc⟩
  · rcases sound (listRel_no_world hS hworld) with ⟨S', n, h1, h2⟩ | ⟨hW, _⟩
    · exact .inl ⟨S', n, h1, listRel_any_world h2⟩
    · cases hW

/-- Completeness: when the interpreter runs the body to a terminal
configuration in `N` steps charging `k`, the target given at least `N` fuel
halts with a related stack and kernel cost `k`, unless it runs out of frames
(`call-depth-exceeded`) or the interpreter's run copies, discards or quotes a
`World`. -/
theorem execute_of_reaches {M image} (hI : ImageRel T M D image) {entry : String} {w : Target.WordEntry}
    {body : SProgram} (hentry : image.find? (·.name == entry) = some w)
    (hbody : CodeRel T false M [] w.code body)
    {S S' : List SValue} {stack : List TValue} (hS : ListRel (ValRel T true M) S stack) {N k fuel : Nat}
    (hrun : Reach ⟨S, body⟩ ⟨S', .empty⟩ N k) (hfuel : N ≤ fuel) :
    (∃ s m', execute T image entry stack fuel = .halted s m' ∧ ListRel (ValRel T true M) S' s ∧
        m'.cost.kernel = k) ∨
      (∃ m', execute T image entry stack fuel = .trapped .callDepthExceeded m') ∨
      WorldRun T D ⟨S, body⟩ fun cfg => WorldCopyAt cfg ∨ WorldCaptureAt cfg := by
  have complete : ∀ {W}, ListRel (ValRel T W M) S stack →
      (∃ s m', execute T image entry stack fuel = .halted s m' ∧ ListRel (ValRel T W M) S' s ∧
        m'.cost.kernel = k) ∨
      (∃ m', execute T image entry stack fuel = .trapped .callDepthExceeded m') ∨
      (W = true ∧ ∃ cfg n k', Reach ⟨S, body⟩ cfg n k' ∧ (WorldCopyAt cfg ∨ WorldCaptureAt cfg)) := by
    intro W hS
    rcases execute_sim hI hentry hbody hS fuel with hsim | ⟨hW, cfg, n, k', h1, h2⟩
    rotate_left
    · exact .inr (.inr ⟨hW, cfg, n, k', h1, .inr h2⟩)
    cases ho : execute T image entry stack fuel with
    | halted s m' =>
        rw [ho] at hsim
        obtain ⟨S'', n, k', h1, h2, h3⟩ := hsim
        obtain ⟨rfl, _, hk⟩ := terminal_unique h1 hrun
        exact .inl ⟨s, m', rfl, h3, by rw [h2, hk]; simp [start]⟩
    | trapped t m' =>
        rw [ho] at hsim
        rcases hsim with rfl | ⟨_, c, n, k', h1, h2, h3⟩ | ⟨_, c, n, k', h1, h2 | ⟨hW, h2⟩⟩
        · exact .inr (.inl ⟨m', rfl⟩)
        · exfalso
          obtain ⟨_, h, _⟩ := reaches_split hrun h1 (by simp [start] at h2; omega)
          obtain ⟨_, rfl⟩ := reaches_from_terminal h
          exact h3 rfl
        · exact (not_stuck_of_terminal hrun h1 h2).elim
        · exact .inr (.inr ⟨hW, c, n, k', h1, .inl h2⟩)
    | outOfBound last => exact absurd ho (execute_within_bound last)
  by_cases hworld : ∃ state, .world state ∈ S
  · exact (complete hS).imp id (.imp id fun ⟨_, hrest⟩ => ⟨hworld, hrest⟩)
  · rcases complete (listRel_no_world hS hworld) with ⟨s, m', h1, h2, h3⟩ | h | ⟨hW, _⟩
    · exact .inl ⟨s, m', h1, listRel_any_world h2, h3⟩
    · exact .inr (.inl h)
    · cases hW

/-- Faults: when the interpreter gets stuck (a type or stack fault, or a
primitive fault) on the body after `n` steps, the target given more than `n`
fuel traps, and not for want of fuel, unless the interpreter's run quotes a
`World`. With `execute_trapped`, the trap is the depth bound, the
interpreter's own fault, or the target's refusal to copy or discard a
`World`. The kernel cost spent before a fault is not related. -/
theorem execute_of_stuck {M image} (hI : ImageRel T M D image) {entry : String} {w : Target.WordEntry}
    {body : SProgram} (hentry : image.find? (·.name == entry) = some w)
    (hbody : CodeRel T false M [] w.code body)
    {S : List SValue} {stack : List TValue} (hS : ListRel (ValRel T true M) S stack) {c : Config} {n k : Nat}
    (hc : Reach ⟨S, body⟩ c n k) (hstuck : Stuck T D c) {fuel : Nat} (hfuel : n < fuel) :
    (∃ t m', execute T image entry stack fuel = .trapped t m' ∧ t ≠ .fuelExhausted) ∨
      WorldRun T D ⟨S, body⟩ WorldCaptureAt := by
  cases ho : execute T image entry stack fuel with
  | halted s m' =>
      rcases execute_halted hI hentry hbody hS ho with ⟨S'', n', h1, _⟩ | hworld
      · exact (not_stuck_of_terminal h1 hc hstuck).elim
      · exact .inr hworld
  | trapped t m' =>
      by_cases ht : t = .fuelExhausted
      rotate_left
      · exact .inl ⟨t, m', rfl, ht⟩
      subst ht
      have starved : ∀ {W}, ListRel (ValRel T W M) S stack → Escapes T W D ⟨S, body⟩ := by
        intro W hS
        rcases execute_sim hI hentry hbody hS fuel with hsim | hesc
        rotate_left
        · exact hesc
        rw [ho] at hsim
        rcases hsim with h | ⟨_, c', n', k', h1, h2, _⟩ | ⟨hne, _⟩
        · cases h
        · simp only [start] at h2
          obtain ⟨_, h, _⟩ := reaches_split hc h1 (by omega)
          obtain ⟨h0, _⟩ := reaches_from_stuck hstuck h
          omega
        · exact absurd rfl hne
      by_cases hworld : ∃ state, .world state ∈ S
      · exact .inr ⟨hworld, (starved hS).2⟩
      · cases (starved (listRel_no_world hS hworld)).1
  | outOfBound last => exact absurd ho (execute_within_bound last)

/-- And the converse: a target trap other than the depth bound and running
out of fuel means the interpreter, from the related start, reaches a
configuration where it is stuck, or where it copies, discards or quotes a
`World`. -/
theorem execute_trapped {M image} (hI : ImageRel T M D image) {entry : String} {w : Target.WordEntry}
    {body : SProgram} (hentry : image.find? (·.name == entry) = some w)
    (hbody : CodeRel T false M [] w.code body)
    {S : List SValue} {stack : List TValue} (hS : ListRel (ValRel T true M) S stack) {fuel : Nat}
    {t : Trap} {m' : Machine} (h : execute T image entry stack fuel = .trapped t m')
    (hdepth : t ≠ .callDepthExceeded) (hfuel : t ≠ .fuelExhausted) :
    (∃ cfg n k, Reach ⟨S, body⟩ cfg n k ∧ Stuck T D cfg) ∨
      WorldRun T D ⟨S, body⟩ fun cfg => WorldCopyAt cfg ∨ WorldCaptureAt cfg := by
  have trapped : ∀ {W}, ListRel (ValRel T W M) S stack →
      (∃ cfg n k, Reach ⟨S, body⟩ cfg n k ∧ Stuck T D cfg) ∨
        (W = true ∧ ∃ cfg n k, Reach ⟨S, body⟩ cfg n k ∧ (WorldCopyAt cfg ∨ WorldCaptureAt cfg)) := by
    intro W hS
    rcases execute_sim hI hentry hbody hS fuel with hsim | ⟨hW, cfg, n, k, h1, h2⟩
    · rw [h] at hsim
      rcases hsim with h1 | ⟨h1, _⟩ | ⟨_, cfg, n, k, h1, h2 | ⟨hW, h2⟩⟩
      · exact absurd h1 hdepth
      · exact absurd h1 hfuel
      · exact .inl ⟨cfg, n, k, h1, h2⟩
      · exact .inr ⟨hW, cfg, n, k, h1, .inl h2⟩
    · exact .inr ⟨hW, cfg, n, k, h1, .inr h2⟩
  by_cases hworld : ∃ state, .world state ∈ S
  · exact (trapped hS).imp id fun ⟨_, hrest⟩ => ⟨hworld, hrest⟩
  · rcases trapped (listRel_no_world hS hworld) with h | ⟨hW, _⟩
    · exact .inl h
    · cases hW

end Runs

section Compiled
variable {D : Firth.Interpreter.Dictionary}
local notation "Reach" => Firth.Logic.Reaches (Firth.Interpreter.standardGamma T) D Firth.Interpreter.defaultCosts

theorem listRel_mem_left {α β} {R : α → β → Prop} :
    ∀ {as : List α} {bs : List β}, ListRel R as bs → ∀ {a}, a ∈ as → ∃ b ∈ bs, R a b
  | _, _, .nil, _, h => by cases h
  | _, _, .cons hab hr, _, h => by
      rcases List.mem_cons.mp h with rfl | h
      · exact ⟨_, List.mem_cons_self, hab⟩
      · obtain ⟨b, hb, h⟩ := listRel_mem_left hr h
        exact ⟨b, List.mem_cons_of_mem _ hb, h⟩

theorem listRel_mem_right {α β} {R : α → β → Prop} :
    ∀ {as : List α} {bs : List β}, ListRel R as bs → ∀ {b}, b ∈ bs → ∃ a ∈ as, R a b
  | _, _, .nil, _, h => by cases h
  | _, _, .cons hab hr, _, h => by
      rcases List.mem_cons.mp h with rfl | h
      · exact ⟨_, List.mem_cons_self, hab⟩
      · obtain ⟨a, ha, h⟩ := listRel_mem_right hr h
        exact ⟨a, List.mem_cons_of_mem _ ha, h⟩

/-- In a map whose target names are distinct, two members with the same
target name are the same member. -/
theorem eq_of_snd_eq {mapping : List (String × String)} (hnodup : (mapping.map Prod.snd).Nodup)
    {p q : String × String} (hp : p ∈ mapping) (hq : q ∈ mapping) (h : p.2 = q.2) : p = q := by
  induction mapping with
  | nil => cases hp
  | cons r rest ih =>
      rw [List.map_cons, List.nodup_cons] at hnodup
      rcases List.mem_cons.mp hp with hp1 | hp1 <;> rcases List.mem_cons.mp hq with hq1 | hq1
      · rw [hp1, hq1]
      · subst hp1
        exact absurd (h ▸ List.mem_map_of_mem (f := Prod.snd) hq1) hnodup.1
      · subst hq1
        exact absurd (h ▸ List.mem_map_of_mem (f := Prod.snd) hp1) hnodup.1
      · exact ih hnodup.2 hp1 hq1

/-- The image `compileWords` emits stands for the dictionary `D`, when `D`
gives each source word its checked body. -/
theorem compileWords_image {words : List CheckedWord} {image : List Target.WordEntry}
    (hc : compileWords words T = .ok image)
    (hD : ∀ word ∈ words, ∃ e, D word.name = some e ∧ e.body = word.program) :
    ∃ M, nameMap words = .ok M ∧ ImageRel T M D image := by
  obtain ⟨M, hM, hrel⟩ := compileWords_ok hc
  obtain ⟨hnames, hnd, _⟩ := nameMapOf_ok hM
  refine ⟨M, hM, fun name entry hfind => ?_⟩
  have hmem := List.mem_of_find?_eq_some hfind
  have hname : entry.1 = name := by simpa using List.find?_some hfind
  have : name ∈ words.map (·.name) := hnames ▸ hname ▸ List.mem_map_of_mem hmem
  obtain ⟨word, hword, rfl⟩ := List.mem_map.mp this
  obtain ⟨we, hwe, hwfind, _⟩ := listRel_mem_left hrel hword
  rw [hwfind] at hfind
  cases hfind
  obtain ⟨w, hw⟩ : ∃ w, image.find? (·.name == we.name) = some w := by
    cases h : image.find? (·.name == we.name) with
    | some w => exact ⟨w, rfl⟩
    | none => exact absurd (List.find?_eq_none.mp h we hwe) (by simp)
  have hwmem := List.mem_of_find?_eq_some hw
  have hwname : w.name = we.name := by simpa using List.find?_some hw
  obtain ⟨word', hword', hfind', hlower'⟩ := listRel_mem_right hrel hwmem
  have hsame := eq_of_snd_eq hnd (List.mem_of_find?_eq_some hfind')
    (List.mem_of_find?_eq_some hwfind) (by simp [hwname])
  simp only [Prod.mk.injEq] at hsame
  obtain ⟨e, he, hbody⟩ := hD word' hword'
  refine ⟨e, w, hsame.1 ▸ he, hw, ?_⟩
  rw [hbody]
  exact lowerProgram_rel rfl word'.program w.code hlower' []

/-- Each source word is published under its mangled name, as code that stands
for its body in that image. -/
theorem compileWords_entry {words : List CheckedWord} {image : List Target.WordEntry}
    (hc : compileWords words T = .ok image)
    (hD : ∀ word ∈ words, ∃ e, D word.name = some e ∧ e.body = word.program)
    {word : CheckedWord} (hword : word ∈ words) :
    ∃ M target w, nameMap words = .ok M ∧ ImageRel T M D image ∧
      M.find? (fun e => e.1 == word.name) = some (word.name, target) ∧
      image.find? (·.name == target) = some w ∧ CodeRel T false M [] w.code word.program := by
  obtain ⟨M, hM, hI⟩ := compileWords_image hc hD
  obtain ⟨M', hM', hrel⟩ := compileWords_ok hc
  rw [hM] at hM'
  cases hM'
  obtain ⟨we, _, hfind, _⟩ := listRel_mem_left hrel hword
  obtain ⟨e, w, he, hw, hcode⟩ := hI _ _ hfind
  obtain ⟨e', he', hbody⟩ := hD word hword
  rw [he] at he'
  cases he'
  exact ⟨M, we.name, w, hM, hI, hfind, hw, hbody ▸ hcode⟩

/-- The compiler is correct for each source word it compiles. Running the
word's published entry on the target from a stack that stands for `S`:

* when it halts, the interpreter runs the word's body from `S` to a terminal
  configuration whose stack stands for the target's, charging exactly the
  target's kernel cost, unless `S` holds a `World` and the interpreter's run
  quotes it;
* when the interpreter runs the body from `S` to a terminal configuration in
  `N` steps charging `k`, the target given at least `N` fuel halts with a
  related stack and kernel cost `k`, unless it exceeds its call-depth bound,
  or `S` holds a `World` and the interpreter's run copies, discards or quotes
  it.

`ValRel T true M` relates a `World` only to one with the same state. So where
these say the final stacks are related and a `World` is on them, every byte
the program wrote, the input it left unread and every file are the same on
both sides. That a `World` is still there is a fact about well-typed programs
(`dec.world-primitives` item 1), which these do not assume: they hold of any
program the compiler accepts. -/
theorem compileWords_correct {words : List CheckedWord} {image : List Target.WordEntry}
    (hc : compileWords words T = .ok image)
    (hD : ∀ word ∈ words, ∃ e, D word.name = some e ∧ e.body = word.program)
    {word : CheckedWord} (hword : word ∈ words) :
    ∃ M target, nameMap words = .ok M ∧
      M.find? (fun e => e.1 == word.name) = some (word.name, target) ∧
      (∀ {S stack fuel s m'}, ListRel (ValRel T true M) S stack →
        execute T image target stack fuel = .halted s m' →
        (∃ S' n, Reach ⟨S, word.program⟩ ⟨S', .empty⟩ n m'.cost.kernel ∧
            ListRel (ValRel T true M) S' s) ∨
          WorldRun T D ⟨S, word.program⟩ WorldCaptureAt) ∧
      (∀ {S S' stack N k fuel}, ListRel (ValRel T true M) S stack →
        Reach ⟨S, word.program⟩ ⟨S', .empty⟩ N k → N ≤ fuel →
        (∃ s m', execute T image target stack fuel = .halted s m' ∧ ListRel (ValRel T true M) S' s ∧
            m'.cost.kernel = k) ∨
          (∃ m', execute T image target stack fuel = .trapped .callDepthExceeded m') ∨
          WorldRun T D ⟨S, word.program⟩ fun cfg => WorldCopyAt cfg ∨ WorldCaptureAt cfg) := by
  obtain ⟨M, target, w, hM, hI, hfind, hw, hcode⟩ := compileWords_entry hc hD hword
  exact ⟨M, target, hM, hfind, fun hS h => execute_halted hI hw hcode hS h,
    fun hS hrun hfuel => execute_of_reaches hI hw hcode hS hrun hfuel⟩

end Compiled

end Firth.Compiler.LoweringCorrect
