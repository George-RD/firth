import Firth.KernelMetatheory

namespace Firth.Interpreter

/-! Progress for the frozen kernel transition system.

The executable `Gamma` type is intentionally permissive, so progress carries
the one fact about literal types it uses (a literal typed `Bool` is a boolean)
as a premise. Likewise, primitive totality, at every instance of a primitive's
signature, is a premise because `PrimitiveSpec.delta` is
represented as an `Option` in the unchecked interpreter. A primitive declared
with `faults := true` (a sequence or text index read or replaced, a text
slice whose range is out of order or past the end, a `Seq Int` element outside
0 to 255 given to `text.from-bytes`, a zero divisor, a count of 2^63 or more
arguments, or an integer result or a length outside the `i64` range) is exempt
from totality, so progress has exactly one exception: such a primitive
faulting on its typed input. `Firth/PrimitiveSafety.lean` discharges the
premises for the reference `Γ`.
-/

/-- The one fact about literal types that progress uses: a literal typed
`Bool` is a boolean, so `if` can read it. -/
def LiteralTypingSound (gamma : Gamma) : Prop :=
  ∀ literal, gamma.literalType literal = some .bool → ∃ condition, literal = .bool condition

/-- Every primitive not declared `faults := true` has a result on every stack
typed at an instance of its input, as (PRIM) types it. -/
def PrimitivesTotal (gamma : Gamma) (dictionary : Dictionary) : Prop :=
  ∀ name specification (σ : RowSubst) stack,
    gamma.primitive name = some specification →
    specification.faults = false →
    StackTyping gamma dictionary stack (specification.input.subst σ) →
    ∃ result, specification.delta stack = some result

def PrimitivesWellFormed (gamma : Gamma) (dictionary : Dictionary) : Prop :=
  PrimitivesPreserve gamma dictionary ∧ PrimitivesTotal gamma dictionary

/-- The one way a well-typed configuration may stop before its program ends:
its next atom is a primitive declared `faults := true` whose delta refused the
stack, and the interpreter is stuck there (a primitive fault). -/
def PrimitiveFault (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable)
    (config : Config) : Prop :=
  ∃ name specification rest, config.program = .cons (.prim name) rest ∧
    gamma.primitive name = some specification ∧ specification.faults = true ∧
    step gamma dictionary costs config = .stuck config

theorem progress (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable)
    (literalTypingSound : LiteralTypingSound gamma)
    (_dictionaryWellTyped : DictionaryWellTyped gamma dictionary)
    (primitivesWellFormed : PrimitivesWellFormed gamma dictionary) {config : Config} :
    /- Dictionary well-typedness is retained as the specification-level
       premise.  The `AtomTyping.word` constructor supplies the concrete body
       lookup needed by this progress proof; preservation uses this premise
       when it needs the body's typing derivation. -/
    TypedConfig gamma dictionary config →
      config.program ≠ .empty →
      (∃ next, HasSuccessor gamma dictionary costs config next) ∨
        PrimitiveFault gamma dictionary costs config := by
  intro configTyping nonterminal
  rcases config with ⟨stack, program⟩
  rcases configTyping with ⟨stackType, outputType, stackTyping, programTyping⟩
  cases program with
  | empty => exact False.elim (nonterminal rfl)
  | cons head rest =>
      cases programTyping with
      | cons headTyping restTyping =>
        cases head with
        | lit literal =>
            cases headTyping with
            | lit h =>
                refine .inl ⟨{ stack := .literal literal :: stack, program := rest }, ?_⟩
                exact ⟨costs.atom (.lit literal), by simp [step, h]⟩
        | push value =>
            cases headTyping with
            | push h =>
                refine .inl ⟨{ stack := value :: stack, program := rest }, ?_⟩
                exact ⟨0, by simp [step]⟩
        | quotation body =>
            cases headTyping with
            | quotation h =>
                let next : Config :=
                  { stack := (Value.quotation body (programUsage body)) :: stack,
                    program := rest }
                refine .inl ⟨next, ?_⟩
                exact ⟨costs.atom (.quotation body), by simp [next, step]⟩
        | dup =>
            cases headTyping with
            | dup h =>
                rcases stackTyping_snoc_inv stackTyping with
                  ⟨value, tail, rfl, valueTyping, tailTyping⟩
                refine .inl ⟨{ stack := value :: value :: tail, program := rest }, ?_⟩
                exact ⟨costs.atom .dup, by simp [step]⟩
        | drop =>
            cases headTyping with
            | drop h =>
                rcases stackTyping_snoc_inv stackTyping with
                  ⟨value, tail, rfl, valueTyping, tailTyping⟩
                refine .inl ⟨{ stack := tail, program := rest }, ?_⟩
                exact ⟨costs.atom .drop, by simp [step]⟩
        | swap =>
            cases headTyping with
            | swap =>
                rcases stackTyping_snoc_inv stackTyping with
                  ⟨second, tail₁, rfl, secondTyping, tailTyping⟩
                rcases stackTyping_snoc_inv tailTyping with
                  ⟨first, tail, rfl, firstTyping, tailTyping⟩
                refine .inl ⟨{ stack := first :: second :: tail, program := rest }, ?_⟩
                exact ⟨costs.atom .swap, by simp [step]⟩
        | pick depth =>
            cases headTyping with
            | pick h many =>
                rcases stackTyping_pickAt stackTyping h with ⟨value, found, valueTyping⟩
                refine .inl ⟨{ stack := value :: stack, program := rest }, ?_⟩
                exact ⟨costs.atom (.pick depth), by simp [step, found]⟩
        | roll depth =>
            cases headTyping with
            | roll h =>
                rcases stackTyping_rollAt stackTyping h with
                  ⟨value, tail, found, valueTyping, tailTyping⟩
                refine .inl ⟨{ stack := value :: tail, program := rest }, ?_⟩
                exact ⟨costs.atom (.roll depth), by simp [step, found]⟩
        | call =>
            cases headTyping with
            | call =>
                rcases stackTyping_snoc_inv stackTyping with
                  ⟨quotation, tail, rfl, quotationTyping, tailTyping⟩
                rcases valueTyping_quotation_unpack quotationTyping with
                  ⟨body, rfl, usageEq, bodyTyping⟩
                refine .inl ⟨{ stack := tail, program := body.append rest }, ?_⟩
                exact ⟨costs.atom .call, by simp [step]⟩
        | dip =>
            cases headTyping with
            | dip =>
                rcases stackTyping_snoc_inv stackTyping with
                  ⟨quotation, tail₁, rfl, quotationTyping, tailTyping⟩
                rcases stackTyping_snoc_inv tailTyping with
                  ⟨value, tail, rfl, valueTyping, tailTyping⟩
                rcases valueTyping_quotation_unpack quotationTyping with
                  ⟨body, rfl, usageEq, bodyTyping⟩
                let next : Config :=
                  { stack := tail, program := body.append (.cons (.push value) rest) }
                refine .inl ⟨next, ?_⟩
                exact ⟨costs.atom .dip, by simp [next, step]⟩
        | compose =>
            cases headTyping with
            | compose =>
                rcases stackTyping_snoc_inv stackTyping with
                  ⟨secondQuotation, tail₁, rfl, secondTyping, tailTyping⟩
                rcases stackTyping_snoc_inv tailTyping with
                  ⟨firstQuotation, tail, rfl, firstTyping, baseTyping⟩
                rcases valueTyping_quotation_unpack secondTyping with
                  ⟨second, rfl, usage₂Eq, secondTyping⟩
                rcases valueTyping_quotation_unpack firstTyping with
                  ⟨first, rfl, usage₁Eq, firstTyping⟩
                let next : Config :=
                  { stack := (Value.quotation (first.append second)
                      (usageMeet (programUsage first) (programUsage second))) :: tail,
                    program := rest }
                refine .inl ⟨next, ?_⟩
                exact ⟨costs.atom .compose, by simp [next, step,
                  compose_usage_runtime_eq]⟩
        | quote =>
            cases headTyping with
            | quote =>
                rcases stackTyping_snoc_inv stackTyping with
                  ⟨value, tail, rfl, valueTyping, tailTyping⟩
                let next : Config :=
                  { stack := (Value.quotation (.cons (.push value) .empty)
                      (quotationUsage value)) :: tail, program := rest }
                refine .inl ⟨next, ?_⟩
                exact ⟨costs.atom .quote, by simp [next, step]⟩
        | ifThenElse =>
            cases headTyping with
            | ifThenElse =>
                rcases stackTyping_snoc_inv stackTyping with
                  ⟨falseQuotation, tail₁, rfl, falseTyping, tailTyping⟩
                rcases stackTyping_snoc_inv tailTyping with
                  ⟨trueQuotation, tail₂, rfl, trueTyping, tailTyping⟩
                rcases stackTyping_snoc_inv tailTyping with
                  ⟨conditionValue, tail, rfl, conditionTyping, baseTyping⟩
                cases conditionValue with
                | world id => cases conditionTyping
                | quotation body usage => cases conditionTyping
                | literal literal =>
                  cases conditionTyping with
                  | literal conditionType =>
                    obtain ⟨condition, rfl⟩ := literalTypingSound literal conditionType
                    rcases valueTyping_quotation_unpack falseTyping with
                      ⟨falseBody, rfl, falseUsageEq, falseBodyTyping⟩
                    rcases valueTyping_quotation_unpack trueTyping with
                      ⟨trueBody, rfl, trueUsageEq, trueBodyTyping⟩
                    let chosen := if condition then trueBody else falseBody
                    refine .inl ⟨{ stack := tail, program := chosen.append rest }, ?_⟩
                    exact ⟨costs.atom .ifThenElse, by simp [step, chosen]⟩
        | word name =>
            cases headTyping with
            | word h =>
                rcases h with ⟨entry, σ, entryEq, entryInput, entryOutput⟩
                refine .inl ⟨{ stack := stack, program := entry.body.append rest }, ?_⟩
                exact ⟨costs.unfold, by simp [step, entryEq]⟩
        | prim name =>
            cases headTyping with
            | prim h =>
                rcases h with ⟨specification, σ, h, rfl, rfl⟩
                cases faults : specification.faults with
                | false =>
                    rcases primitivesWellFormed.2 name _ σ stack h faults stackTyping with
                      ⟨result, deltaEq⟩
                    exact .inl ⟨{ stack := result, program := rest },
                      costs.primitive name, by simp [step, h, deltaEq]⟩
                | true =>
                    cases deltaEq : specification.delta stack with
                    | some result =>
                        exact .inl ⟨{ stack := result, program := rest },
                          costs.primitive name, by simp [step, h, deltaEq]⟩
                    | none =>
                        exact .inr ⟨name, specification, rest, rfl, h, faults,
                          by simp [step, h, deltaEq]⟩


/-! ### Framed primitives

A primitive's typing concerns its arguments and results alone. The stack below
them is carried by the shape of `PrimitiveSpec`, so what a registry has to
show of each primitive is `PrimitiveSpec.Sound`. -/

/-- Values with their types, both top first. -/
inductive ValuesTyping (gamma : Gamma) (dictionary : Dictionary) :
    List Value → List ValueType → Prop where
  | nil : ValuesTyping gamma dictionary [] []
  | cons {value : Value} {values : List Value} {type : ValueType} {types : List ValueType}
      (head : ValueTyping gamma dictionary value type)
      (tail : ValuesTyping gamma dictionary values types) :
      ValuesTyping gamma dictionary (value :: values) (type :: types)

/-- At every instance of its signature, a primitive's results have their
declared types, and it has results unless it is declared `faults := true`. -/
def PrimitiveSpec.Sound (gamma : Gamma) (dictionary : Dictionary)
    (specification : PrimitiveSpec) : Prop :=
  ∀ (σ : RowSubst) arguments,
    ValuesTyping gamma dictionary arguments (specification.inputs.map (·.subst σ)) →
    (∀ results, specification.run arguments = some results →
      ValuesTyping gamma dictionary results (specification.outputs.map (·.subst σ))) ∧
    (specification.faults = false → ∃ results, specification.run arguments = some results)

/-- A stack typed at `types` on a row holds values of those types above a
stack typed at the row. -/
theorem stackTyping_split {gamma : Gamma} {dictionary : Dictionary} {σ : RowSubst} :
    ∀ {types : List ValueType} {stack : Stack},
      StackTyping gamma dictionary stack ((StackType.pushAll (.row "ρ") types).subst σ) →
      ∃ top rest, splitTop types.length stack = some (top, rest) ∧
        ValuesTyping gamma dictionary top (types.map (·.subst σ)) ∧
        StackTyping gamma dictionary rest (σ "ρ")
  | [], stack, typing => ⟨[], stack, rfl, .nil, typing⟩
  | _ :: _, _, typing => by
      obtain ⟨value, tail, rfl, head, below⟩ := stackTyping_snoc_inv typing
      obtain ⟨top, rest, split, types, restTyping⟩ := stackTyping_split below
      exact ⟨value :: top, rest, by simp [splitTop, split], .cons head types, restTyping⟩

theorem stackTyping_append {gamma : Gamma} {dictionary : Dictionary} {σ : RowSubst} :
    ∀ {types : List ValueType} {top rest : Stack},
      ValuesTyping gamma dictionary top (types.map (·.subst σ)) →
      StackTyping gamma dictionary rest (σ "ρ") →
      StackTyping gamma dictionary (top ++ rest)
        ((StackType.pushAll (.row "ρ") types).subst σ)
  | [], _, _, .nil, below => below
  | _ :: _, _, _, .cons head tail, below => .cons head (stackTyping_append tail below)

/-- A registry of sound primitives satisfies both premises of preservation
and progress. -/
theorem primitivesWellFormed_of_sound {gamma : Gamma} {dictionary : Dictionary}
    (sound : ∀ name specification, gamma.primitive name = some specification →
      specification.Sound gamma dictionary) :
    PrimitivesWellFormed gamma dictionary := by
  constructor
  · intro name specification σ stack result found typing delta
    obtain ⟨top, rest, split, types, below⟩ := stackTyping_split typing
    simp only [PrimitiveSpec.delta, split, Option.map_eq_some_iff] at delta
    obtain ⟨results, run, rfl⟩ := delta
    exact stackTyping_append ((sound name specification found σ top types).1 results run) below
  · intro name specification σ stack found faults typing
    obtain ⟨top, rest, split, types, -⟩ := stackTyping_split typing
    obtain ⟨results, run⟩ := (sound name specification found σ top types).2 faults
    exact ⟨results ++ rest, by simp [PrimitiveSpec.delta, split, run]⟩

end Firth.Interpreter
