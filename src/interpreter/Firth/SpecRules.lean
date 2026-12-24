import Firth.SpecTyping

/-! # The specification's rules, restated and proved equal to the mechanised ones

`SpecAtomRule`, `SpecProgramRule`, `SpecValueRule` and `SpecStackRule` are the
typing rules of `files/firth-kernel-spec-draft.md` §4, and `SpecStep` the
reduction rules of its §5, transcribed from the text one constructor for each
rule. They use no mechanised judgement. The theorems say that they are the
mechanised judgements:

- `specProgramRule_iff`, `specAtomRule_iff` and `specValueRule_iff`: they type
  what `ProgramTyping`, `AtomTyping` and `ValueTyping` type;
- `specStackRule_iff`: the stack rule is `SpecStackTyping`, which
  `specTypedConfig_iff` relates to `StackTyping`;
- `specStep_iff`: the reduction rules are `HasSuccessor`, that is `step` without
  its cost, for every configuration, typed or not.

So a change to a mechanised rule that departs from this transcription does not
build. The equality does not check the definitions both sides share, nor the
transcription itself: those are checked by reading. Shared are

- the syntax of atoms, programs, values and types, `Config`, `Gamma` and
  `Dictionary`;
- `Program.append` (the text's `p ; q`), `StackType.pushAll` and row
  substitution (`StackType.subst`);
- `usage(τ)` (`ValueType.usage`), `usage(v)` (`quotationUsage`), `C(p)`
  (`Program.captures`) and the meet of usages (`usageMeet`, `usageMeetAll`);
- a primitive's signature and `δ_π`: the fields `inputs`, `outputs`, `run` and
  `faults` of `PrimitiveSpec`, with `PrimitiveSpec.input`, `.output` and `.delta`.

The last part states obligations 1 to 3 of §6 for the transcribed rules, and
that §4's condition on primitives gives the premise they take
(`specPrims_wellFormed`). The reference `Γ` meets that condition
(`standardGamma_specPrimitiveRule`).
`src/interpreter/FirthSpecRulesTest.lean` has rules with one mistake each, and
proves that they are not the mechanised ones.

Lists of values and types are written top first here, so the text's
`Σ · τ · τ₁ ⋯ τₙ` is `(Σ · τ).pushAll above` with `above.length = n`, and
`V v v₁ ⋯ vₙ` is `above ++ v :: V`. Row and stack names follow the text, with
`T₁`, `T₂` for its `Σ₁`, `Σ₂` (`Σ` is reserved in Lean). -/

namespace Firth.Interpreter

/-! ## §4, the typing rules -/

/-- §3: `quotationUsage(p, C(p))`, where `literalUsage(p)` is `many` because
(LIT) gives every constant the usage `many`. -/
abbrev capturedUsage (p : Program) : Usage := usageMeetAll (p.captures.map quotationUsage)

mutual
  /-- §4, `Γ;D ⊢ᵥ v : τ`: one rule for each form of value of §2. -/
  inductive SpecValueRule (Γ : Gamma) (D : Dictionary) : Value → ValueType → Prop where
    /-- §4: `c : ι^many` when `c : ι^many ∈ Γ`. -/
    | const {c ι} : Γ.literalType c = some ι → SpecValueRule Γ D (.literal c) (.base ι .many)
    /-- §4: `world s : World^linear` for every `s`. -/
    | world {s} : SpecValueRule Γ D (.world s) (.base .world .linear)
    /-- §4: `⟦q⟧ : [Σ₁ → Σ₂]^u` when `Γ;D ⊢ q : Σ₁ → Σ₂` and the usage `u` it
    stores is `quotationUsage(q, C(q))`. -/
    | quot {q T₁ T₂ u} : SpecProgramRule Γ D q T₁ T₂ → u = capturedUsage q →
        SpecValueRule Γ D (.quotation q u) (.quotation T₁ T₂ u)

  /-- §4, `Γ;D ⊢ a : Σ₁ → Σ₂` for one atom. -/
  inductive SpecAtomRule (Γ : Gamma) (D : Dictionary) : Atom → StackType → StackType → Prop where
    /-- §4 (LIT): `lit c : Σ → Σ · ι^many` when `c : ι^many ∈ Γ`. `Γ.literalType`
    gives a constant a base type and no usage, which is always `many`, so a `Γ`
    that types a constant as `World`, which is linear, is outside the
    specification. -/
    | LIT {c ι S} : Γ.literalType c = some ι → SpecAtomRule Γ D (.lit c) S (.snoc S (.base ι .many))
    /-- §4 (PUSH): `push v : Σ → Σ · τ` when `Γ;D ⊢ᵥ v : τ`. -/
    | PUSH {v τ S} : SpecValueRule Γ D v τ → SpecAtomRule Γ D (.push v) S (.snoc S τ)
    /-- §4 (QUOT): `[p] : Σ → Σ · [Σ₁ → Σ₂]^{quotationUsage(p, C(p))}` when `Γ;D ⊢ p : Σ₁ → Σ₂`. -/
    | QUOT {p T₁ T₂ S} : SpecProgramRule Γ D p T₁ T₂ →
        SpecAtomRule Γ D (.quotation p) S (.snoc S (.quotation T₁ T₂ (capturedUsage p)))
    /-- §4 (DUP): `dup : Σ · τ → Σ · τ · τ` when `usage(τ) = many`. -/
    | DUP {S τ} : τ.usage = .many → SpecAtomRule Γ D .dup (.snoc S τ) (.snoc (.snoc S τ) τ)
    /-- §4 (DROP): `drop : Σ · τ → Σ` when `usage(τ) = many`. -/
    | DROP {S τ} : τ.usage = .many → SpecAtomRule Γ D .drop (.snoc S τ) S
    /-- §4 (SWAP): `swap : Σ · τ₁ · τ₂ → Σ · τ₂ · τ₁`. -/
    | SWAP {S τ₁ τ₂} : SpecAtomRule Γ D .swap (.snoc (.snoc S τ₁) τ₂) (.snoc (.snoc S τ₂) τ₁)
    /-- §4 (PICK): `pick n : Σ · τ · τ₁ ⋯ τₙ → Σ · τ · τ₁ ⋯ τₙ · τ` when `usage(τ) = many`. -/
    | PICK {S τ} (above : List ValueType) : τ.usage = .many →
        SpecAtomRule Γ D (.pick above.length) ((StackType.snoc S τ).pushAll above)
          (.snoc ((StackType.snoc S τ).pushAll above) τ)
    /-- §4 (ROLL): `roll n : Σ · τ · τ₁ ⋯ τₙ → Σ · τ₁ ⋯ τₙ · τ`. -/
    | ROLL {S : StackType} {τ} (above : List ValueType) :
        SpecAtomRule Γ D (.roll above.length) ((StackType.snoc S τ).pushAll above) (.snoc (S.pushAll above) τ)
    /-- §4 (CALL): `call : Σ₁ · [Σ₁ → Σ₂]^u → Σ₂`. -/
    | CALL {T₁ T₂ u} : SpecAtomRule Γ D .call (.snoc T₁ (.quotation T₁ T₂ u)) T₂
    /-- §4 (DIP): `dip : Σ₁ · τ · [Σ₁ → Σ₂]^u → Σ₂ · τ`. -/
    | DIP {T₁ T₂ τ u} : SpecAtomRule Γ D .dip (.snoc (.snoc T₁ τ) (.quotation T₁ T₂ u)) (.snoc T₂ τ)
    /-- §4 (COMPOSE): `compose : Σ · [Σ₁ → Σ₂]^{u₁} · [Σ₂ → Σ₃]^{u₂} → Σ · [Σ₁ → Σ₃]^{u₁ ⊓ u₂}`. -/
    | COMPOSE {S T₁ T₂ T₃ u₁ u₂} : SpecAtomRule Γ D .compose
        (.snoc (.snoc S (.quotation T₁ T₂ u₁)) (.quotation T₂ T₃ u₂))
        (.snoc S (.quotation T₁ T₃ (usageMeet u₁ u₂)))
    /-- §4 (QUOTE): `quote : Σ · τ → Σ · [Σ' → Σ' · τ]^{many ⊓ usage(τ)}` for any `Σ'`. -/
    | QUOTE {S S' τ} : SpecAtomRule Γ D .quote (.snoc S τ)
        (.snoc S (.quotation S' (.snoc S' τ) (usageMeet .many τ.usage)))
    /-- §4 (IF): `if : Σ · Bool^many · [Σ → Σ']^many · [Σ → Σ']^many → Σ'`. -/
    | IF {S S'} : SpecAtomRule Γ D .ifThenElse
        (.snoc (.snoc (.snoc S (.base .bool .many)) (.quotation S S' .many)) (.quotation S S' .many)) S'
    /-- §4 (WORD): `w : (Σ₁ → Σ₂)[σ]` for any row substitution `σ`, when `D(w) = (∀ρ⃗. Σ₁ → Σ₂, _)`. -/
    | WORD {w entry} (σ : RowSubst) : D w = some entry →
        SpecAtomRule Γ D (.word w) (entry.type.input.subst σ) (entry.type.output.subst σ)
    /-- §4 (PRIM): `prim π : (Σ₁ → Σ₂)[σ]` for any row substitution `σ`, when `π : Σ₁ → Σ₂ ∈ Γ`. -/
    | PRIM {π spec} (σ : RowSubst) : Γ.primitive π = some spec →
        SpecAtomRule Γ D (.prim π) (spec.input.subst σ) (spec.output.subst σ)

  /-- §4, `Γ;D ⊢ p : Σ₁ → Σ₂`. -/
  inductive SpecProgramRule (Γ : Gamma) (D : Dictionary) : Program → StackType → StackType → Prop where
    /-- §4 (EMPTY): `ε : Σ → Σ`. -/
    | EMPTY {S} : SpecProgramRule Γ D .empty S S
    /-- §4 (SEQ): `a p : Σ₁ → Σ₃` when `a : Σ₁ → Σ₂` and `p : Σ₂ → Σ₃`. -/
    | SEQ {a p T₁ T₂ T₃} : SpecAtomRule Γ D a T₁ T₂ → SpecProgramRule Γ D p T₂ T₃ →
        SpecProgramRule Γ D (.cons a p) T₁ T₃
end

/-- §4, `Γ;D ⊢ᵥ V : Σ`: the pointwise typing of the values of `V` against `Σ`,
so the empty stack has the type `ρ` for every row variable `ρ`. -/
inductive SpecStackRule (Γ : Gamma) (D : Dictionary) : Stack → StackType → Prop where
  | empty (ρ : String) : SpecStackRule Γ D [] (.row ρ)
  | cons {v V τ S} : SpecValueRule Γ D v τ → SpecStackRule Γ D V S → SpecStackRule Γ D (v :: V) (.snoc S τ)

/-! ### They are the mechanised judgements -/

theorem pickAt_pushAll (S : StackType) (τ : ValueType) : (above : List ValueType) →
    ((StackType.snoc S τ).pushAll above).pickAt above.length = some τ
  | [] => rfl
  | _ :: above => pickAt_pushAll S τ above

theorem rollAt_pushAll (S : StackType) (τ : ValueType) : (above : List ValueType) →
    ((StackType.snoc S τ).pushAll above).rollAt above.length = some (S.pushAll above, τ)
  | [] => rfl
  | t :: above => by simp [StackType.pushAll, StackType.rollAt, rollAt_pushAll S τ above]

theorem pickAt_inv : ∀ {T : StackType} {n τ}, T.pickAt n = some τ →
    ∃ S above, above.length = n ∧ T = (StackType.snoc S τ).pushAll above
  | .snoc S t, 0, τ, h => by cases h; exact ⟨S, [], rfl, rfl⟩
  | .snoc R t, n + 1, τ, h => by
      obtain ⟨S, above, rfl, rfl⟩ := pickAt_inv (T := R) (n := n) h
      exact ⟨S, t :: above, rfl, rfl⟩
  | .row _, _, _, h => by simp [StackType.pickAt] at h

theorem rollAt_inv : ∀ {T R : StackType} {n τ}, T.rollAt n = some (R, τ) →
    ∃ S above, above.length = n ∧ T = (StackType.snoc S τ).pushAll above ∧ R = S.pushAll above
  | .snoc S t, _, 0, τ, h => by cases h; exact ⟨S, [], rfl, rfl, rfl⟩
  | .snoc R t, _, n + 1, τ, h => by
      simp only [StackType.rollAt, Option.map_eq_some_iff] at h
      obtain ⟨⟨r, m⟩, inner, eq⟩ := h
      cases eq
      obtain ⟨S, above, rfl, rfl, rfl⟩ := rollAt_inv inner
      exact ⟨S, t :: above, rfl, rfl, rfl⟩
  | .row _, _, _, _, h => by simp [StackType.rollAt] at h

mutual
  theorem SpecValueRule.toLean {Γ D v τ} (h : SpecValueRule Γ D v τ) : ValueTyping Γ D v τ := by
    cases h with
    | const h => exact .literal h
    | world => exact .world
    | quot h u => subst u; rw [capturedUsage, ← programUsage_eq_captures]; exact .quotation h.toLean
  theorem SpecAtomRule.toLean {Γ D a S T} (h : SpecAtomRule Γ D a S T) : AtomTyping Γ D a S T := by
    cases h with
    | LIT h => exact .lit h
    | PUSH h => exact .push h.toLean
    | QUOT h => rw [capturedUsage, ← programUsage_eq_captures]; exact .quotation h.toLean
    | DUP h => exact .dup h
    | DROP h => exact .drop h
    | SWAP => exact .swap
    | PICK above h => exact .pick (pickAt_pushAll _ _ above) h
    | ROLL above => exact .roll (rollAt_pushAll _ _ above)
    | CALL => exact .call
    | DIP => exact .dip
    | COMPOSE => exact .compose
    | QUOTE => exact .quote
    | IF => exact .ifThenElse
    | WORD σ h => exact .word ⟨_, σ, h, rfl, rfl⟩
    | PRIM σ h => exact .prim ⟨_, σ, h, rfl, rfl⟩
  theorem SpecProgramRule.toLean {Γ D p S T} (h : SpecProgramRule Γ D p S T) : ProgramTyping Γ D p S T := by
    cases h with
    | EMPTY => exact .empty
    | SEQ a p => exact .cons a.toLean p.toLean
end

mutual
  theorem SpecValueRule.ofLean {Γ D v τ} (h : ValueTyping Γ D v τ) : SpecValueRule Γ D v τ := by
    cases h with
    | literal h => exact .const h
    | world => exact .world
    | quotation h => exact .quot (SpecProgramRule.ofLean h) (programUsage_eq_captures _)
  theorem SpecAtomRule.ofLean {Γ D a S T} (h : AtomTyping Γ D a S T) : SpecAtomRule Γ D a S T := by
    cases h with
    | lit h => exact .LIT h
    | push h => exact .PUSH (SpecValueRule.ofLean h)
    | quotation h => rw [programUsage_eq_captures]; exact .QUOT (SpecProgramRule.ofLean h)
    | dup h => exact .DUP h
    | drop h => exact .DROP h
    | swap => exact .SWAP
    | pick h many => obtain ⟨S, above, rfl, rfl⟩ := pickAt_inv h; exact .PICK above many
    | roll h => obtain ⟨S, above, rfl, rfl, rfl⟩ := rollAt_inv h; exact .ROLL above
    | call => exact .CALL
    | dip => exact .DIP
    | compose => exact .COMPOSE
    | quote => exact .QUOTE
    | ifThenElse => exact .IF
    | word h => obtain ⟨_, σ, h, rfl, rfl⟩ := h; exact .WORD σ h
    | prim h => obtain ⟨_, σ, h, rfl, rfl⟩ := h; exact .PRIM σ h
  theorem SpecProgramRule.ofLean {Γ D p S T} (h : ProgramTyping Γ D p S T) : SpecProgramRule Γ D p S T := by
    cases h with
    | empty => exact .EMPTY
    | cons a p => exact .SEQ (SpecAtomRule.ofLean a) (SpecProgramRule.ofLean p)
end

/-- §4's value rules are `ValueTyping`. -/
theorem specValueRule_iff {Γ D v τ} : SpecValueRule Γ D v τ ↔ ValueTyping Γ D v τ :=
  ⟨SpecValueRule.toLean, SpecValueRule.ofLean⟩

/-- §4's rules for one atom are `AtomTyping`. -/
theorem specAtomRule_iff {Γ D a S T} : SpecAtomRule Γ D a S T ↔ AtomTyping Γ D a S T :=
  ⟨SpecAtomRule.toLean, SpecAtomRule.ofLean⟩

/-- §4's program rules are `ProgramTyping`. -/
theorem specProgramRule_iff {Γ D p S T} : SpecProgramRule Γ D p S T ↔ ProgramTyping Γ D p S T :=
  ⟨SpecProgramRule.toLean, SpecProgramRule.ofLean⟩

/-- §4's stack typing is `SpecStackTyping`. -/
theorem specStackRule_iff {Γ D V S} : SpecStackRule Γ D V S ↔ SpecStackTyping Γ D V S := by
  constructor <;> intro h <;> induction h with
  | empty ρ => exact .empty ρ
  | cons v _ ih => first | exact .cons v.toLean ih | exact .cons (SpecValueRule.ofLean v) ih

/-! ## §5, the reduction rules -/

/-- §5, `⟨V ∣ p⟩ → ⟨V' ∣ p'⟩`. A quotation value here stores its usage: S-QUOT
and S-QUOTE store `quotationUsage` of the body and S-COMP the meet of the two it
takes (§4, value typing). `entry.body` is the text's `body_D(w)`. -/
inductive SpecStep (Γ : Gamma) (D : Dictionary) : Config → Config → Prop where
  /-- §5 (S-LIT) `⟨V ∣ lit c ; p⟩ → ⟨V c ∣ p⟩`, for `c : ι^many`. -/
  | LIT {V c p ι} : Γ.literalType c = some ι → SpecStep Γ D ⟨V, .cons (.lit c) p⟩ ⟨.literal c :: V, p⟩
  /-- §5 (S-PUSH) `⟨V ∣ push v ; p⟩ → ⟨V v ∣ p⟩`. -/
  | PUSH {V v p} : SpecStep Γ D ⟨V, .cons (.push v) p⟩ ⟨v :: V, p⟩
  /-- §5 (S-QUOT) `⟨V ∣ [q] ; p⟩ → ⟨V ⟦q⟧ ∣ p⟩`. -/
  | QUOT {V q p} : SpecStep Γ D ⟨V, .cons (.quotation q) p⟩ ⟨.quotation q (capturedUsage q) :: V, p⟩
  /-- §5 (S-DUP) `⟨V v ∣ dup ; p⟩ → ⟨V v v ∣ p⟩`. -/
  | DUP {V v p} : SpecStep Γ D ⟨v :: V, .cons .dup p⟩ ⟨v :: v :: V, p⟩
  /-- §5 (S-DROP) `⟨V v ∣ drop ; p⟩ → ⟨V ∣ p⟩`. -/
  | DROP {V v p} : SpecStep Γ D ⟨v :: V, .cons .drop p⟩ ⟨V, p⟩
  /-- §5 (S-SWAP) `⟨V v₁ v₂ ∣ swap ; p⟩ → ⟨V v₂ v₁ ∣ p⟩`. -/
  | SWAP {V v₁ v₂ p} : SpecStep Γ D ⟨v₂ :: v₁ :: V, .cons .swap p⟩ ⟨v₁ :: v₂ :: V, p⟩
  /-- §5 (S-PICK) `⟨V v v₁ ⋯ vₙ ∣ pick n ; p⟩ → ⟨V v v₁ ⋯ vₙ v ∣ p⟩`. -/
  | PICK {V v p} (above : Stack) :
      SpecStep Γ D ⟨above ++ v :: V, .cons (.pick above.length) p⟩ ⟨v :: (above ++ v :: V), p⟩
  /-- §5 (S-ROLL) `⟨V v v₁ ⋯ vₙ ∣ roll n ; p⟩ → ⟨V v₁ ⋯ vₙ v ∣ p⟩`. -/
  | ROLL {V v p} (above : Stack) :
      SpecStep Γ D ⟨above ++ v :: V, .cons (.roll above.length) p⟩ ⟨v :: (above ++ V), p⟩
  /-- §5 (S-CALL) `⟨V ⟦q⟧ ∣ call ; p⟩ → ⟨V ∣ q ; p⟩`. -/
  | CALL {V q u p} : SpecStep Γ D ⟨.quotation q u :: V, .cons .call p⟩ ⟨V, q.append p⟩
  /-- §5 (S-DIP) `⟨V v ⟦q⟧ ∣ dip ; p⟩ → ⟨V ∣ q ; push v ; p⟩`. -/
  | DIP {V v q u p} : SpecStep Γ D ⟨.quotation q u :: v :: V, .cons .dip p⟩ ⟨V, q.append (.cons (.push v) p)⟩
  /-- §5 (S-COMP) `⟨V ⟦q₁⟧ ⟦q₂⟧ ∣ compose ; p⟩ → ⟨V ⟦q₁ ; q₂⟧ ∣ p⟩`. -/
  | COMP {V q₁ q₂ u₁ u₂ p} : SpecStep Γ D ⟨.quotation q₂ u₂ :: .quotation q₁ u₁ :: V, .cons .compose p⟩
      ⟨.quotation (q₁.append q₂) (usageMeet u₁ u₂) :: V, p⟩
  /-- §5 (S-QUOTE) `⟨V v ∣ quote ; p⟩ → ⟨V ⟦push v⟧ ∣ p⟩`. -/
  | QUOTE {V v p} : SpecStep Γ D ⟨v :: V, .cons .quote p⟩
      ⟨.quotation (.cons (.push v) .empty) (capturedUsage (.cons (.push v) .empty)) :: V, p⟩
  /-- §5 (S-IF-T) `⟨V true ⟦q₁⟧ ⟦q₂⟧ ∣ if ; p⟩ → ⟨V ∣ q₁ ; p⟩`. -/
  | IFT {V q₁ q₂ u₁ u₂ p} : SpecStep Γ D
      ⟨.quotation q₂ u₂ :: .quotation q₁ u₁ :: .literal (.bool true) :: V, .cons .ifThenElse p⟩ ⟨V, q₁.append p⟩
  /-- §5 (S-IF-F) `⟨V false ⟦q₁⟧ ⟦q₂⟧ ∣ if ; p⟩ → ⟨V ∣ q₂ ; p⟩`. -/
  | IFF {V q₁ q₂ u₁ u₂ p} : SpecStep Γ D
      ⟨.quotation q₂ u₂ :: .quotation q₁ u₁ :: .literal (.bool false) :: V, .cons .ifThenElse p⟩ ⟨V, q₂.append p⟩
  /-- §5 (S-WORD) `⟨V ∣ w ; p⟩ → ⟨V ∣ body_D(w) ; p⟩`. -/
  | WORD {V w entry p} : D w = some entry → SpecStep Γ D ⟨V, .cons (.word w) p⟩ ⟨V, entry.body.append p⟩
  /-- §5 (S-PRIM) `⟨V V_args ∣ prim π ; p⟩ → ⟨V V_results ∣ p⟩` per `δ_π` from `Γ`. -/
  | PRIM {V args results π spec p} : Γ.primitive π = some spec → args.length = spec.inputs.length →
      spec.run args = some results → SpecStep Γ D ⟨args ++ V, .cons (.prim π) p⟩ ⟨results ++ V, p⟩

theorem rollOut_append (v : Value) (V : Stack) : (above : Stack) →
    rollOut (above ++ v :: V) above.length = some (v, above ++ V)
  | [] => rfl
  | a :: above => by simp [rollOut, rollOut_append v V above]

theorem rollOut_inv : ∀ {W R : Stack} {n v}, rollOut W n = some (v, R) →
    ∃ above V, above.length = n ∧ W = above ++ v :: V ∧ R = above ++ V
  | w :: W, _, 0, _, h => by cases h; exact ⟨[], W, rfl, rfl, rfl⟩
  | w :: W, _, n + 1, _, h => by
      simp only [rollOut, Option.map_eq_some_iff] at h
      obtain ⟨⟨m, r⟩, inner, eq⟩ := h
      cases eq
      obtain ⟨above, V, rfl, rfl, rfl⟩ := rollOut_inv inner
      exact ⟨w :: above, V, rfl, rfl, rfl⟩
  | [], _, _, _, h => by simp [rollOut] at h

theorem splitTop_inv : ∀ {n W top rest}, splitTop n W = some (top, rest) →
    top.length = n ∧ W = top ++ rest
  | 0, _, _, _, h => by cases h; exact ⟨rfl, rfl⟩
  | n + 1, w :: W, _, _, h => by
      simp only [splitTop] at h
      split at h
      · cases h
        rename_i eq
        obtain ⟨rfl, rfl⟩ := splitTop_inv eq
        exact ⟨rfl, rfl⟩
      · cases h
  | n + 1, [], _, _, h => by simp [splitTop] at h

/-- §5's reduction rules are the successors `step` finds, at any cost table. -/
theorem specStep_iff {Γ D costs c c'} : SpecStep Γ D c c' ↔ HasSuccessor Γ D costs c c' := by
  constructor
  · intro h
    cases h with
    | PICK above => exact ⟨_, by simp [step]; rfl⟩
    | ROLL above => exact ⟨_, by simp [step, rollOut_append]; rfl⟩
    | QUOT => exact ⟨_, by simp [step, programUsage_eq_captures]; rfl⟩
    | QUOTE => exact ⟨_, by simp [step, Program.captures, Atom.captures, usageMeetAll, usageMeet]; exact ⟨by cases quotationUsage _ <;> rfl, rfl⟩⟩
    | COMP => exact ⟨_, by simp [step, compose_usage_runtime_eq]; rfl⟩
    | LIT h => exact ⟨_, by simp [step, h]; rfl⟩
    | WORD h => exact ⟨_, by simp [step, h]; rfl⟩
    | PRIM h len run =>
        exact ⟨_, by simp [step, h, PrimitiveSpec.delta, ← len, splitTop_of_append, run]; rfl⟩
    | _ => exact ⟨_, by simp [step]; rfl⟩
  · rintro ⟨cost, h⟩
    rcases c with ⟨V, _ | ⟨a, p⟩⟩
    · simp [step] at h
    · cases a <;> simp only [step] at h
      case lit c =>
        split at h
        · cases h; rename_i some; obtain ⟨ι, found⟩ := Option.isSome_iff_exists.mp some; exact .LIT found
        · cases h
      case push => cases h; exact .PUSH
      case quotation => cases h; rw [programUsage_eq_captures]; exact .QUOT
      case dup => split at h <;> cases h; exact .DUP
      case drop => split at h <;> cases h; exact .DROP
      case swap => split at h <;> cases h; exact .SWAP
      case pick n =>
        split at h <;> cases h
        rename_i v found
        obtain ⟨inside, rfl⟩ := List.getElem?_eq_some_iff.mp found
        have split : V = V.take n ++ V[n] :: V.drop (n + 1) := by simp
        have len : (V.take n).length = n := by simp; omega
        have := SpecStep.PICK (Γ := Γ) (D := D) (V := V.drop (n + 1)) (v := V[n]) (p := p) (V.take n)
        rwa [← split, len] at this
      case roll n =>
        split at h <;> cases h
        rename_i found
        obtain ⟨above, W, rfl, rfl, rfl⟩ := rollOut_inv found
        exact .ROLL above
      case call => split at h <;> cases h; exact .CALL
      case dip => split at h <;> cases h; exact .DIP
      case compose =>
        split at h <;> cases h
        simp only [Bool.or_eq_true, compose_usage_runtime_eq]
        exact .COMP
      case quote =>
        split at h <;> cases h
        rename_i v V _ _
        have : quotationUsage v = capturedUsage (.cons (.push v) .empty) := by
          simp only [capturedUsage, Program.captures, Atom.captures, List.map, List.append_nil,
            usageMeetAll, List.foldr]
          cases quotationUsage v <;> rfl
        rw [this]; exact .QUOTE
      case ifThenElse =>
        split at h <;> cases h
        rename_i b _ _ _
        cases b
        · exact .IFF
        · exact .IFT
      case word w => split at h <;> cases h; exact .WORD (by assumption)
      case prim π =>
        split at h
        · split at h <;> cases h
          rename_i ran
          simp only [PrimitiveSpec.delta] at ran
          split at ran
          · rename_i args rest eq
            obtain ⟨len, rfl⟩ := splitTop_inv eq
            obtain ⟨results, run, rfl⟩ := Option.map_eq_some_iff.mp ran
            exact .PRIM (by assumption) len run
          · cases ran
        · cases h

/-! ## §6, obligations 1 to 3 for these rules -/

/-- §5: `⟨V ∣ p⟩` is well typed, with `Γ;D ⊢ᵥ V : Σ₁` and `Γ;D ⊢ p : Σ₁ → S`. -/
def SpecTypedAt (Γ : Gamma) (D : Dictionary) (c : Config) (S : StackType) : Prop :=
  ∃ S₁, SpecStackRule Γ D c.stack S₁ ∧ SpecProgramRule Γ D c.program S₁ S

/-- §4's dictionary well-formedness. -/
def SpecDictionaryRule (Γ : Gamma) (D : Dictionary) : Prop :=
  ∀ w entry, D w = some entry → SpecProgramRule Γ D entry.body entry.type.input entry.type.output

/-- §4's primitive-signature well-formedness, as far as obligations 2 and 3 use
it: at every instance of its input shape, `δ_π` gives a stack of the same
instance of its output shape, and it has a result there unless `π` is declared
partial. The text's condition on ownership is not a premise of either. -/
def SpecPrimitiveRule (Γ : Gamma) (D : Dictionary) : Prop :=
  ∀ π spec (σ : RowSubst) V, Γ.primitive π = some spec → SpecStackRule Γ D V (spec.input.subst σ) →
    (∀ V', spec.delta V = some V' → SpecStackRule Γ D V' (spec.output.subst σ)) ∧
    (spec.faults = false → ∃ V', spec.delta V = some V')

theorem bottomRow_of_stackTyping {Γ D V S} (h : StackTyping Γ D V S) : bottomRow S = "ρ" := by
  induction V generalizing S with
  | nil => cases h; rfl
  | cons v V ih => cases h with | cons _ t => simpa [bottomRow] using ih t

theorem SpecStackTyping.toBase {Γ D V S} (h : SpecStackTyping Γ D V S) (base : bottomRow S = "ρ") :
    StackTyping Γ D V S := by
  induction h with
  | empty r => cases base; exact .empty
  | cons v _ ih => exact .cons v (ih base)

theorem bottomRow_pushAll_subst (σ : RowSubst) (types : List ValueType) :
    bottomRow ((StackType.pushAll (.row "ρ") types).subst σ) = bottomRow (σ "ρ") := by
  induction types with
  | nil => rfl
  | cons _ _ ih => simpa [StackType.pushAll, StackType.subst, bottomRow] using ih

/-- §4's condition on primitives gives the premise `PrimitivesWellFormed`, which
is stated with the mechanised stack typing, where an empty stack has the row `ρ`
only. So the theorems that take it hold of every `Γ` that meets the text's. -/
theorem specPrims_wellFormed {Γ D} (h : SpecPrimitiveRule Γ D) : PrimitivesWellFormed Γ D := by
  refine ⟨fun π spec σ V V' found typed ran => ?_, fun π spec σ V found total typed =>
    (h π spec σ V found (specStackRule_iff.mpr typed.toSpec)).2 total⟩
  have out := (h π spec σ V found (specStackRule_iff.mpr typed.toSpec)).1 V' ran
  refine (specStackRule_iff.mp out).toBase ?_
  exact (bottomRow_pushAll_subst σ spec.outputs).trans
    ((bottomRow_pushAll_subst σ spec.inputs).symm.trans (bottomRow_of_stackTyping typed))

theorem specStackTyping_split {Γ D} {σ : RowSubst} : ∀ {types : List ValueType} {V : Stack},
    SpecStackTyping Γ D V ((StackType.pushAll (.row "ρ") types).subst σ) →
    ∃ top rest, splitTop types.length V = some (top, rest) ∧
      ValuesTyping Γ D top (types.map (·.subst σ)) ∧ SpecStackTyping Γ D rest (σ "ρ")
  | [], V, typed => ⟨[], V, rfl, .nil, typed⟩
  | τ :: types, V, typed => by
      have typed : SpecStackTyping Γ D V
        (.snoc ((StackType.pushAll (.row "ρ") types).subst σ) (τ.subst σ)) := typed
      cases typed with
      | cons head below =>
        obtain ⟨top, rest, split, tops, below⟩ := specStackTyping_split below
        exact ⟨_ :: top, rest, by simp [splitTop, split], .cons head tops, below⟩

theorem specStackTyping_append {Γ D} {σ : RowSubst} : ∀ {types : List ValueType} {top rest : Stack},
    ValuesTyping Γ D top (types.map (·.subst σ)) → SpecStackTyping Γ D rest (σ "ρ") →
    SpecStackTyping Γ D (top ++ rest) ((StackType.pushAll (.row "ρ") types).subst σ)
  | [], _, _, .nil, below => below
  | _ :: _, _, _, .cons head tops, below => .cons head (specStackTyping_append tops below)

/-- A `Γ` whose primitives are sound (`PrimitiveSpec.Sound`), each on its own
operands, meets the condition, which is about whole stacks. -/
theorem specPrimitiveRule_of_sound {Γ D}
    (sound : ∀ π spec, Γ.primitive π = some spec → spec.Sound Γ D) : SpecPrimitiveRule Γ D := by
  intro π spec σ V found typed
  obtain ⟨top, rest, split, tops, below⟩ := specStackTyping_split (specStackRule_iff.mp typed)
  refine ⟨fun V' ran => ?_, fun total => ?_⟩
  · simp only [PrimitiveSpec.delta, split, Option.map_eq_some_iff] at ran
    obtain ⟨results, run, rfl⟩ := ran
    exact specStackRule_iff.mpr (specStackTyping_append ((sound π spec found σ top tops).1 results run) below)
  · obtain ⟨results, run⟩ := (sound π spec found σ top tops).2 total
    exact ⟨results ++ rest, by simp [PrimitiveSpec.delta, split, run]⟩

/-- The reference `Γ` meets §4's condition on primitives as `SpecPrimitiveRule`
states it, at every set of declared types and every dictionary, so
`specPrims_wellFormed` has an instance. -/
theorem standardGamma_specPrimitiveRule {decls : Decls} (D : Dictionary) :
    SpecPrimitiveRule (standardGamma decls) D :=
  specPrimitiveRule_of_sound fun _ _ found => standardPrimitive_sound (fun _ => rfl) found

/-- §6 obligation 1: every configuration has at most one successor. -/
theorem specStep_deterministic {Γ D c c₁ c₂} (h₁ : SpecStep Γ D c c₁) (h₂ : SpecStep Γ D c c₂) : c₁ = c₂ :=
  step_deterministic Γ D defaultCosts c _ _ (specStep_iff.mp h₁) (specStep_iff.mp h₂)

/-- §6 obligation 2, with the stack type the program ends at kept. -/
theorem specStep_preservation {Γ D c c' S} (dict : SpecDictionaryRule Γ D) (prims : PrimitivesPreserve Γ D)
    (typed : SpecTypedAt Γ D c S) (next : SpecStep Γ D c c') : SpecTypedAt Γ D c' S := by
  obtain ⟨S₁, stack, program⟩ := typed
  obtain ⟨S₂, stack', program'⟩ := spec_preservation_output Γ D defaultCosts
    (fun w e h => (dict w e h).toLean) prims ⟨S₁, specStackRule_iff.mp stack, program.toLean⟩ (specStep_iff.mp next)
  exact ⟨S₂, specStackRule_iff.mpr stack', SpecProgramRule.ofLean program'⟩

/-- §6 obligation 3's primitive fault: the next atom is a primitive
declared partial whose `δ_π` has no result on the stack. -/
def SpecPrimitiveFault (Γ : Gamma) (c : Config) : Prop :=
  ∃ π spec p, c.program = .cons (.prim π) p ∧ Γ.primitive π = some spec ∧ spec.faults = true ∧
    spec.delta c.stack = none

/-- §6 obligation 3: a well-typed configuration that is not terminal steps, or
stops at a primitive fault. -/
theorem specStep_progress {Γ D c S} (lits : LiteralTypingSound Γ) (dict : SpecDictionaryRule Γ D)
    (prims : PrimitivesWellFormed Γ D) (typed : SpecTypedAt Γ D c S) (more : c.program ≠ .empty) :
    (∃ c', SpecStep Γ D c c') ∨ SpecPrimitiveFault Γ c := by
  obtain ⟨S₁, stack, program⟩ := typed
  rcases spec_progress Γ D defaultCosts lits (fun w e h => (dict w e h).toLean) prims
      ⟨S₁, S, specStackRule_iff.mp stack, program.toLean⟩ more with ⟨c', h⟩ | ⟨π, spec, p, eq, found, partly, stuck⟩
  · exact .inl ⟨c', specStep_iff.mpr h⟩
  · refine .inr ⟨π, spec, p, eq, found, partly, ?_⟩
    rcases c with ⟨V, q⟩
    cases eq
    simp only [step, found] at stuck
    split at stuck
    · cases stuck
    · assumption

/-- The reference `Γ`, at every set of declared types: nothing assumed but a
well-typed dictionary and configuration. -/
theorem specStep_standardGamma_safety {decls : Decls} {D c S} (dict : SpecDictionaryRule (standardGamma decls) D)
    (typed : SpecTypedAt (standardGamma decls) D c S) (more : c.program ≠ .empty) :
    (∃ c', SpecStep (standardGamma decls) D c c' ∧ SpecTypedAt (standardGamma decls) D c' S) ∨
      SpecPrimitiveFault (standardGamma decls) c := by
  rcases specStep_progress standardGamma_literalTypingSound dict (standardGamma_primitivesWellFormed D) typed more with
    ⟨c', h⟩ | fault
  · exact .inl ⟨c', h, specStep_preservation dict (standardGamma_primitivesWellFormed D).1 typed h⟩
  · exact .inr fault

/-- In any `Γ`, the only values of a linear base type are Worlds (§2 has no
other form), so a `Γ` that declares another linear type has no value of it. -/
theorem linear_base_value_is_world {Γ D v ι} (h : SpecValueRule Γ D v (.base ι .linear)) : ι = .world := by
  cases h; rfl

end Firth.Interpreter
