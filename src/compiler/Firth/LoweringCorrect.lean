import Firth.ProgramLogic
import compiler.Firth.LoweringFacts
import compiler.Firth.TargetSemantics

/-!
The compiler's lowering is correct against the target semantics.

Part of step 3 of `todo.compiler-vm-agreement-proof`; the simulation theorems are in
`LoweringSimulation.lean`.

## Relations

`ValRel T W M v t` relates a reference value `v` to the target value `t` that
represents it, and `CodeRel T W M caps code p` relates target code `code`, running
with capture slots `caps`, to the reference program `p` it stands for. `M` is
the dictionary's name map. Both follow the lowering table of
`target-spec.md` §3 and are defined independently of `Lowering.lean`: that
`lowerProgram` emits related code is a theorem below, so a lowering rule that
departs from the table breaks the build.

`W` says whether a `World` may be related. `ValRel T false M` relates no value
that is or holds one, so on a stack it relates every value is `many`, and the
simulation over it has no exception for a `World`. `ValRel T true M` also relates
a `World` to a `World` with the same state. It does not relate a quotation that
has captured one (`todo.compiler-linear-captures`). The two agree on every
value that is not a `World` (`ValRel.cast`), so a statement about
`ValRel T true M` covers both.
-/

namespace Firth.Compiler.LoweringCorrect

open Firth.Compiler Firth.Compiler.Lowering
open Firth.Compiler.TargetSemantics (linearValue linearValues)

abbrev SValue := Firth.Interpreter.Value
abbrev SProgram := Firth.Interpreter.Program
abbrev TValue := Firth.Compiler.Target.Value
abbrev TCode := List Firth.Compiler.Target.Instruction

/-- Every capture slot of a quotation that has not run starts unconsumed. -/
def fresh (captures : List TValue) : List Bool := captures.map fun _ => false

mutual
inductive ValRel (T : Firth.Interpreter.Decls) (W : Bool) (M : List (String × String)) : SValue → TValue → Prop
  | int {n : Int} : Target.isInt64 n = true → ValRel T W M (.literal (.int n)) (.int n)
  | bool {b : Bool} : ValRel T W M (.literal (.bool b)) (.bool b)
  | data {l : Firth.Interpreter.Literal} : Target.isBoxed l = true → l.WellTyped T → l.InRange →
      ValRel T W M (.literal l) (.data l)
  | quotation {body : SProgram} {code : TCode} {caps : List TValue} :
      CodeRel T W M caps code body → linearValues caps = false →
      ValRel T W M (.quotation body .many) (.quotation code caps (fresh caps))
  | world {state : Firth.World.State} : W = true → ValRel T W M (.world state) (.world state)

inductive CodeRel (T : Firth.Interpreter.Decls) (W : Bool) (M : List (String × String)) : List TValue → TCode → SProgram → Prop
  | nil {caps} : CodeRel T W M caps [] .empty
  | lit {caps l v c p} : ValRel T W M (.literal l) v → CodeRel T W M caps c p →
      CodeRel T W M caps (.pushLiteral v :: c) (.cons (.lit l) p)
  | quotation {caps qc body c p} : CodeRel T W M [] qc body → CodeRel T W M caps c p →
      CodeRel T W M caps (.pushQuote qc [] [] :: c) (.cons (.quotation body) p)
  | capture {caps i t v c p} : caps[i]? = some t → ValRel T W M v t → CodeRel T W M caps c p →
      CodeRel T W M caps (.pushCapture i :: c) (.cons (.push v) p)
  | dup {caps c p} : CodeRel T W M caps c p → CodeRel T W M caps (.dup :: c) (.cons .dup p)
  | drop {caps c p} : CodeRel T W M caps c p → CodeRel T W M caps (.drop :: c) (.cons .drop p)
  | swap {caps c p} : CodeRel T W M caps c p → CodeRel T W M caps (.swap :: c) (.cons .swap p)
  | pick {caps n c p} : CodeRel T W M caps c p → CodeRel T W M caps (.pick n :: c) (.cons (.pick n) p)
  | roll {caps n c p} : CodeRel T W M caps c p → CodeRel T W M caps (.roll n :: c) (.cons (.roll n) p)
  | dip {caps c p} : CodeRel T W M caps c p → CodeRel T W M caps (.dip :: c) (.cons .dip p)
  | call {caps c p} : CodeRel T W M caps c p → CodeRel T W M caps (.call :: c) (.cons .call p)
  | compose {caps c p} : CodeRel T W M caps c p → CodeRel T W M caps (.compose :: c) (.cons .compose p)
  | quote {caps c p} : CodeRel T W M caps c p → CodeRel T W M caps (.quote :: c) (.cons .quote p)
  | ifThenElse {caps c p} : CodeRel T W M caps c p →
      CodeRel T W M caps (.ifThenElse :: c) (.cons .ifThenElse p)
  | word {caps name entry c p} : M.find? (fun e => e.1 == name) = some entry →
      CodeRel T W M caps c p → CodeRel T W M caps (.callWord entry.2 :: c) (.cons (.word name) p)
  | prim {caps key c p} : ((Firth.Interpreter.standardGamma T).primitive key).isSome →
      CodeRel T W M caps c p → CodeRel T W M caps (.prim key :: c) (.cons (.prim key) p)
end

/-! ## Structural facts -/

variable {T : Firth.Interpreter.Decls}

/-- The one linear value the relation admits is a `World`, and it stands for a
`World` with the same state. -/
theorem ValRel.linear_iff {W M} {v : SValue} {t : TValue} (h : ValRel T W M v t) :
    linearValue t = true ↔ W = true ∧ ∃ state, v = .world state ∧ t = .world state := by
  cases h <;> simp_all [linearValue]

/-- A related value is `many`, or it is a `World` on both sides. -/
theorem ValRel.many_or_world {W M} {v : SValue} {t : TValue} (h : ValRel T W M v t) :
    linearValue t = false ∨ W = true ∧ ∃ state, v = .world state ∧ t = .world state := by
  cases hl : linearValue t with
  | false => exact .inl rfl
  | true => exact .inr (h.linear_iff.mp hl)

theorem not_linear_of_get {caps : List TValue} {i : Nat} {t : TValue}
    (hcaps : linearValues caps = false) (hi : caps[i]? = some t) : linearValue t = false := by
  induction caps generalizing i with
  | nil => simp at hi
  | cons c caps ih =>
      simp only [linearValues, Bool.or_eq_false_iff] at hcaps
      cases i with
      | zero => simp only [List.getElem?_cons_zero, Option.some.injEq] at hi; exact hi ▸ hcaps.1
      | succ i => exact ih hcaps.2 (by simpa using hi)

mutual
/-- A value that is no `World` is related whether or not a `World` may be. -/
theorem ValRel.cast {W W' M} : ∀ {v t}, ValRel T W M v t → linearValue t = false → ValRel T W' M v t
  | _, _, .int h, _ => .int h
  | _, _, .bool, _ => .bool
  | _, _, .data hb ht hr, _ => .data hb ht hr
  | _, _, .quotation hq hl, _ => .quotation (hq.cast hl) hl
  | _, _, .world _, h => by simp [linearValue] at h

/-- Code whose capture slots hold no `World` stands for the same program
whether or not a `World` may be related. -/
theorem CodeRel.cast {W W' M caps} :
    ∀ {c p}, CodeRel T W M caps c p → linearValues caps = false → CodeRel T W' M caps c p
  | _, _, .nil, _ => .nil
  | _, _, .lit hv h, hl => .lit (hv.cast (by
      cases hv <;> simp [linearValue]))
        (h.cast hl)
  | _, _, .quotation hq h, hl => .quotation (hq.cast rfl) (h.cast hl)
  | _, _, .capture hi hv h, hl => .capture hi (hv.cast (not_linear_of_get hl hi)) (h.cast hl)
  | _, _, .dup h, hl => .dup (h.cast hl)
  | _, _, .drop h, hl => .drop (h.cast hl)
  | _, _, .swap h, hl => .swap (h.cast hl)
  | _, _, .pick h, hl => .pick (h.cast hl)
  | _, _, .roll h, hl => .roll (h.cast hl)
  | _, _, .dip h, hl => .dip (h.cast hl)
  | _, _, .call h, hl => .call (h.cast hl)
  | _, _, .compose h, hl => .compose (h.cast hl)
  | _, _, .quote h, hl => .quote (h.cast hl)
  | _, _, .ifThenElse h, hl => .ifThenElse (h.cast hl)
  | _, _, .word hf h, hl => .word hf (h.cast hl)
  | _, _, .prim hk h, hl => .prim hk (h.cast hl)
end

theorem linearValues_append {a b : List TValue} :
    linearValues (a ++ b) = (linearValues a || linearValues b) := by
  induction a with
  | nil => simp [linearValues]
  | cons x xs ih => simp [linearValues, ih, Bool.or_assoc]

theorem CodeRel.append {W M caps} :
    ∀ {c₁ p₁ c₂ p₂}, CodeRel T W M caps c₁ p₁ → CodeRel T W M caps c₂ p₂ →
      CodeRel T W M caps (c₁ ++ c₂) (p₁.append p₂)
  | _, _, _, _, .nil, h₂ => h₂
  | _, _, _, _, .lit hv h, h₂ => .lit hv (h.append h₂)
  | _, _, _, _, .quotation hq h, h₂ => .quotation hq (h.append h₂)
  | _, _, _, _, .capture hi hv h, h₂ => .capture hi hv (h.append h₂)
  | _, _, _, _, .dup h, h₂ => .dup (h.append h₂)
  | _, _, _, _, .drop h, h₂ => .drop (h.append h₂)
  | _, _, _, _, .swap h, h₂ => .swap (h.append h₂)
  | _, _, _, _, .pick h, h₂ => .pick (h.append h₂)
  | _, _, _, _, .roll h, h₂ => .roll (h.append h₂)
  | _, _, _, _, .dip h, h₂ => .dip (h.append h₂)
  | _, _, _, _, .call h, h₂ => .call (h.append h₂)
  | _, _, _, _, .compose h, h₂ => .compose (h.append h₂)
  | _, _, _, _, .quote h, h₂ => .quote (h.append h₂)
  | _, _, _, _, .ifThenElse h, h₂ => .ifThenElse (h.append h₂)
  | _, _, _, _, .word hf h, h₂ => .word hf (h.append h₂)
  | _, _, _, _, .prim hk h, h₂ => .prim hk (h.append h₂)

/-- Code keeps its meaning when more capture slots follow its own. -/
theorem CodeRel.extend {W M caps more} :
    ∀ {c p}, CodeRel T W M caps c p → CodeRel T W M (caps ++ more) c p
  | _, _, .nil => .nil
  | _, _, .lit hv h => .lit hv h.extend
  | _, _, .quotation hq h => .quotation hq h.extend
  | _, _, .capture hi hv h => .capture (by rw [List.getElem?_append_left (List.getElem?_eq_some_iff.mp hi).1]; exact hi) hv h.extend
  | _, _, .dup h => .dup h.extend
  | _, _, .drop h => .drop h.extend
  | _, _, .swap h => .swap h.extend
  | _, _, .pick h => .pick h.extend
  | _, _, .roll h => .roll h.extend
  | _, _, .dip h => .dip h.extend
  | _, _, .call h => .call h.extend
  | _, _, .compose h => .compose h.extend
  | _, _, .quote h => .quote h.extend
  | _, _, .ifThenElse h => .ifThenElse h.extend
  | _, _, .word hf h => .word hf h.extend
  | _, _, .prim hk h => .prim hk h.extend

/-- Code keeps its meaning when its capture slots move after `before`, if its
capture indices move with them, as `COMPOSE` moves its right half. -/
theorem CodeRel.rebase {W M caps before} :
    ∀ {c p}, CodeRel T W M caps c p →
      CodeRel T W M (before ++ caps) (TargetSemantics.rebase before.length c) p
  | _, _, .nil => .nil
  | _, _, .lit hv h => .lit hv h.rebase
  | _, _, .quotation hq h => .quotation hq h.rebase
  | _, _, .capture hi hv h => by
      refine .capture ?_ hv h.rebase
      rw [List.getElem?_append_right (by omega)]
      simpa [Nat.add_sub_cancel] using hi
  | _, _, .dup h => .dup h.rebase
  | _, _, .drop h => .drop h.rebase
  | _, _, .swap h => .swap h.rebase
  | _, _, .pick h => .pick h.rebase
  | _, _, .roll h => .roll h.rebase
  | _, _, .dip h => .dip h.rebase
  | _, _, .call h => .call h.rebase
  | _, _, .compose h => .compose h.rebase
  | _, _, .quote h => .quote h.rebase
  | _, _, .ifThenElse h => .ifThenElse h.rebase
  | _, _, .word hf h => .word hf h.rebase
  | _, _, .prim hk h => .prim hk h.rebase

/-! ## The lowering emits related code -/

theorem lowerLiteral_rel {W : Bool} {M : List (String × String)} {context : Context}
    {l : Firth.Interpreter.Literal} {v : TValue}
    (h : lowerLiteral context l = .ok v) : ValRel context.decls W M (.literal l) v := by
  have boxed (hb : Target.isBoxed l = true)
      (h : (if Firth.Interpreter.maxTypeNesting + 1 < l.dataType.nesting then
          .error (.typeTooDeep context.word l.dataType.render)
        else if !l.wellTyped context.decls then .error (.unsupportedLiteral context.word
          s!"a sequence holds a value that is not of its element type: {l.dataType.render}")
        else if l.inRange then .ok (.data l)
        else .error (.unsupportedLiteral context.word
          s!"sequence element exceeds the target integer: {l.firstOutOfRange.getD 0}")
        : Except CompileError TValue) = .ok v) : ValRel context.decls W M (.literal l) v := by
    split at h
    · cases h
    · split at h
      · cases h
      · rename_i typed
        split at h
        · rename_i range; cases h; exact .data hb (by simpa using typed) range
        · cases h
  cases l with
  | int n =>
      simp only [lowerLiteral] at h
      split at h
      · cases h; exact .int (by assumption)
      · cases h
  | bool b => cases h; exact .bool
  | unit => exact boxed rfl h
  | text bytes => exact boxed rfl h
  | seq element items => exact boxed rfl h
  | node type case fields => exact boxed rfl h

theorem resolveWord_rel {context : Context} {name target : String}
    (h : resolveWord context name = .ok target) :
    ∃ entry, context.words.find? (fun e => e.1 == name) = some entry ∧ entry.2 = target := by
  unfold resolveWord at h
  split at h
  · rename_i entry hentry
    cases h
    exact ⟨entry, hentry, rfl⟩
  · cases h

theorem lowerPrimitive_rel {context : Context} {key : Firth.Interpreter.PrimKey} {is : TCode}
    (h : lowerPrimitive context key = .ok is) :
    ((Firth.Interpreter.standardGamma context.decls).primitive key).isSome ∧ is = [.prim key] := by
  unfold lowerPrimitive at h
  split at h
  · cases h
  · split at h
    · rename_i found; cases h; exact ⟨found, rfl⟩
    · cases h

mutual
theorem lowerProgram_rel {W : Bool} {M : List (String × String)} {context : Context} (hM : context.words = M) :
    ∀ (p : SProgram) (c : TCode), lowerProgram context p = .ok c →
      ∀ caps, CodeRel context.decls W M caps c p
  | .empty, c, h, _ => by
      simp only [lowerProgram, Except.ok.injEq] at h
      subst h
      exact .nil
  | .cons atom rest, c, h, caps => by
      simp only [lowerProgram, bind, Except.bind] at h
      split at h
      · cases h
      · rename_i first hfirst
        split at h
        · cases h
        · rename_i tail htail
          simp only [pure, Except.pure, Except.ok.injEq] at h
          subst h
          exact lowerAtom_rel hM atom first hfirst caps tail rest
            (lowerProgram_rel hM rest tail htail caps)

theorem lowerAtom_rel {W : Bool} {M : List (String × String)} {context : Context} (hM : context.words = M) :
    ∀ (atom : Firth.Interpreter.Atom) (is : TCode), lowerAtom context atom = .ok is →
      ∀ caps c p, CodeRel context.decls W M caps c p → CodeRel context.decls W M caps (is ++ c) (.cons atom p)
  | .lit l, is, h, caps, c, p, hc => by
      simp only [lowerAtom, bind, Except.bind] at h
      split at h
      · cases h
      · rename_i v hv
        simp only [pure, Except.pure, Except.ok.injEq] at h
        subst h
        exact .lit (lowerLiteral_rel hv) hc
  | .push _, _, h, _, _, _, _ => by simp [lowerAtom] at h
  | .quotation body, is, h, caps, c, p, hc => by
      simp only [lowerAtom, bind, Except.bind] at h
      split at h
      · cases h
      · rename_i qc hqc
        simp only [pure, Except.pure, Except.ok.injEq] at h
        subst h
        exact .quotation (lowerProgram_rel hM body qc hqc []) hc
  | .dup, is, h, _, _, _, hc => by simp only [lowerAtom, Except.ok.injEq] at h; subst h; exact .dup hc
  | .drop, is, h, _, _, _, hc => by simp only [lowerAtom, Except.ok.injEq] at h; subst h; exact .drop hc
  | .swap, is, h, _, _, _, hc => by simp only [lowerAtom, Except.ok.injEq] at h; subst h; exact .swap hc
  | .pick _, is, h, _, _, _, hc => by simp only [lowerAtom, Except.ok.injEq] at h; subst h; exact .pick hc
  | .roll _, is, h, _, _, _, hc => by simp only [lowerAtom, Except.ok.injEq] at h; subst h; exact .roll hc
  | .dip, is, h, _, _, _, hc => by simp only [lowerAtom, Except.ok.injEq] at h; subst h; exact .dip hc
  | .call, is, h, _, _, _, hc => by simp only [lowerAtom, Except.ok.injEq] at h; subst h; exact .call hc
  | .compose, is, h, _, _, _, hc => by
      simp only [lowerAtom, Except.ok.injEq] at h; subst h; exact .compose hc
  | .quote, is, h, _, _, _, hc => by simp only [lowerAtom, Except.ok.injEq] at h; subst h; exact .quote hc
  | .ifThenElse, is, h, _, _, _, hc => by
      simp only [lowerAtom, Except.ok.injEq] at h; subst h; exact .ifThenElse hc
  | .word name, is, h, caps, c, p, hc => by
      simp only [lowerAtom, bind, Except.bind] at h
      split at h
      · cases h
      · rename_i target htarget
        simp only [pure, Except.pure, Except.ok.injEq] at h
        subst h
        obtain ⟨entry, hfind, rfl⟩ := resolveWord_rel htarget
        rw [hM] at hfind
        exact .word hfind hc
  | .prim key, is, h, caps, c, p, hc => by
      simp only [lowerAtom] at h
      obtain ⟨found, rfl⟩ := lowerPrimitive_rel h
      exact .prim found hc
end

end Firth.Compiler.LoweringCorrect
