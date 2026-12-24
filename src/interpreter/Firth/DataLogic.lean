import Firth.ProgramLogic

/-!
# Proofs about programs that use declared data

`Firth.ProgramLogic` has a rule for each primitive on numbers, texts and
sequences. This file adds the rules for values of a declared type
(`dec.declared-data`), `eq` among them, and for `bool.and`, `or` and `not`, the order
facts about `text.lt`, and `data_chain`, which proves a `RunsWithin` goal for a program
that branches.

A rule about a declared type is stated over any declarations. What it asks of
them is a lookup, such as `decls.fields? "Point" 0 = some [.int, .int]`, which
`rfl` proves of the declarations of a program.
-/

namespace Firth.Logic
open Firth.Interpreter
open Firth.World (bytesLt)

section Primitives
variable {decls : Decls} {dictionary : Dictionary} {costs : CostTable}

/-! ## Declared types -/

/-- `node.make`: the value of a case from its fields. `arguments` are the
fields as they lie on the stack, the last on top. -/
theorem runs_node_make {type : String} {case : Nat} {types : List DataType}
    {arguments fields : List Literal} (tail : Stack) (hCase : decls.fields? type case = some types)
    (hTypes : arguments.map Literal.dataType = types.reverse)
    (hFields : arguments.reverse = fields) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.node .make type case)) .empty)
      (arguments.map .literal ++ tail) (.literal (.node type case fields) :: tail) 1
      (costs.primitive (.node .make type case)) := by
  subst hFields
  exact runs_data (results := [.node type case arguments.reverse]) tail
    (by simp only [dataPrim, nodePrim, hCase, Option.bind_some]; rfl)
    (by simp only [makePrim, hTypes, if_true])

/-- `node.get`: a field of a value of the case the key names. A value of
another case faults, so it has no rule. -/
theorem runs_node_get {type : String} {case field : Nat} {types : List DataType}
    {result : DataType} {fields : List Literal} {value : Literal} (tail : Stack)
    (hCase : decls.fields? type case = some types) (hField : types[field]? = some result)
    (hValue : fields[field]? = some value) :
    Runs (standardGamma decls) dictionary costs
      (.cons (.prim (.node (.get field) type case)) .empty)
      (.literal (.node type case fields) :: tail) (.literal value :: tail) 1
      (costs.primitive (.node (.get field) type case)) :=
  runs_data (arguments := [.node type case fields]) (results := [value]) tail
    (by simp only [dataPrim, nodePrim, hCase, Option.bind_some, hField, Option.map_some]; rfl)
    (by simp [getPrim, hValue])

/-- `node.put`: the value with one field replaced. -/
theorem runs_node_put {type : String} {case field : Nat} {types : List DataType}
    {expected : DataType} {fields : List Literal} {value : Literal} (tail : Stack)
    (hCase : decls.fields? type case = some types) (hField : types[field]? = some expected)
    (hValue : value.dataType = expected) (hBound : field < fields.length) :
    Runs (standardGamma decls) dictionary costs
      (.cons (.prim (.node (.put field) type case)) .empty)
      (.literal value :: .literal (.node type case fields) :: tail)
      (.literal (.node type case (fields.set field value)) :: tail) 1
      (costs.primitive (.node (.put field) type case)) :=
  runs_data (arguments := [value, .node type case fields]) (results := [.node _ _ _]) tail
    (by simp only [dataPrim, nodePrim, hCase, Option.bind_some, hField, Option.map_some]; rfl)
    (by simp [putPrim, hValue, hBound])

/-- `node.case`: the index of the case of a value. -/
theorem runs_node_case {type : String} {case : Nat} {fields : List Literal} (tail : Stack)
    (known : (DataType.named type).declared decls = true) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.caseOf type)) .empty)
      (.literal (.node type case fields) :: tail) (.literal (.int case) :: tail) 1
      (costs.primitive (.caseOf type)) :=
  runs_data (arguments := [.node type case fields]) (results := [.int _]) tail (if_pos known)
    (by simp [casePrim])

/-- `eq` at a type the values are known to have. `runs_eq_at` finds the type from
the value on the left, which says nothing when that value is a variable. -/
theorem runs_eq_type {type : DataType} {left right : Literal} (tail : Stack)
    (known : type.declared decls = true) (hLeft : left.dataType = type)
    (hRight : right.dataType = type) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.eq type)) .empty)
      (.literal right :: .literal left :: tail)
      (.literal (.bool (decide (left = right))) :: tail) 1 (costs.primitive (.eq type)) := by
  subst hLeft
  exact runs_eq_at known hRight tail

/-! ## Booleans

The condition of an `if` is most often a comparison, or two joined by `and`.
The rules ending in `_decide` keep it as `decide` of one proposition, so that a
branch gets that proposition as its hypothesis. -/

theorem runs_and (left right : Bool) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.bool .and)) .empty)
      (.literal (.bool right) :: .literal (.bool left) :: tail)
      (.literal (.bool (left && right)) :: tail) 1 (costs.primitive (.bool .and)) :=
  runs_data (arguments := [.bool right, .bool left]) (results := [.bool _]) tail rfl rfl

theorem runs_or (left right : Bool) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.bool .or)) .empty)
      (.literal (.bool right) :: .literal (.bool left) :: tail)
      (.literal (.bool (left || right)) :: tail) 1 (costs.primitive (.bool .or)) :=
  runs_data (arguments := [.bool right, .bool left]) (results := [.bool _]) tail rfl rfl

theorem runs_not (value : Bool) (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.bool .not)) .empty)
      (.literal (.bool value) :: tail) (.literal (.bool (!value)) :: tail) 1
      (costs.primitive (.bool .not)) :=
  runs_data (arguments := [.bool value]) (results := [.bool _]) tail rfl rfl

theorem runs_and_decide (left right : Prop) [Decidable left] [Decidable right] (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.bool .and)) .empty)
      (.literal (.bool (decide right)) :: .literal (.bool (decide left)) :: tail)
      (.literal (.bool (decide (left ∧ right))) :: tail) 1 (costs.primitive (.bool .and)) := by
  rw [Bool.decide_and]
  exact runs_and _ _ _

theorem runs_or_decide (left right : Prop) [Decidable left] [Decidable right] (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.bool .or)) .empty)
      (.literal (.bool (decide right)) :: .literal (.bool (decide left)) :: tail)
      (.literal (.bool (decide (left ∨ right))) :: tail) 1 (costs.primitive (.bool .or)) := by
  rw [Bool.decide_or]
  exact runs_or _ _ _

theorem runs_not_decide (value : Prop) [Decidable value] (tail : Stack) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.bool .not)) .empty)
      (.literal (.bool (decide value)) :: tail) (.literal (.bool (decide (¬ value))) :: tail) 1
      (costs.primitive (.bool .not)) := by
  rw [decide_not]
  exact runs_not _ _

/-! ## Sequences and texts -/

/-- `seq.at` at an index written as any `Int` expression equal to `position`. -/
theorem runs_seq_at_int {element : DataType} (known : element.declared decls = true)
    {items : List Literal} {index : Int} {position : Nat} {item : Literal} (tail : Stack)
    (h : items[position]? = some item) (hIndex : index = position) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.seq .at element)) .empty)
      (.literal (.int index) :: .literal (.seq element items) :: tail)
      (.literal item :: tail) 1 (costs.primitive (.seq .at element)) := by
  subst hIndex
  exact runs_seq_at known tail h

/-- `text.at` at an index written as any `Int` expression equal to `position`. -/
theorem runs_text_at_int {bytes : List UInt8} {index : Int} {position : Nat} {byte : UInt8}
    (tail : Stack) (h : bytes[position]? = some byte) (hIndex : index = position) :
    Runs (standardGamma decls) dictionary costs (.cons (.prim (.text .at)) .empty)
      (.literal (.int index) :: .literal (.text bytes) :: tail)
      (.literal (.int byte.toNat) :: tail) 1 (costs.primitive (.text .at)) := by
  subst hIndex
  exact runs_text_at tail h

end Primitives

/-! ## The order of texts

`text.lt` compares with `bytesLt`, a strict total order. -/

theorem bytesLt_irrefl : ∀ bytes, bytesLt bytes bytes = false
  | [] => rfl
  | byte :: bytes => by simp [bytesLt, bytesLt_irrefl bytes]

theorem bytesLt_trans : ∀ {a b c}, bytesLt a b = true → bytesLt b c = true → bytesLt a c = true
  | [], [], _, h, _ => by simp [bytesLt] at h
  | [], _ :: _, [], _, h => by simp [bytesLt] at h
  | [], _ :: _, _ :: _, _, _ => rfl
  | _ :: _, [], _, h, _ => by simp [bytesLt] at h
  | _ :: _, _ :: _, [], _, h => by simp [bytesLt] at h
  | a :: as, b :: bs, c :: cs, h₁, h₂ => by
      have ih := bytesLt_trans (a := as) (b := bs) (c := cs)
      simp only [bytesLt] at h₁ h₂ ⊢
      repeat' split at h₁
      all_goals repeat' split at h₂
      all_goals repeat' split
      all_goals first | rfl | contradiction | omega | exact ih h₁ h₂

/-- Of two different texts, one comes before the other. -/
theorem eq_of_not_bytesLt : ∀ {a b}, bytesLt a b = false → bytesLt b a = false → a = b
  | [], [], _, _ => rfl
  | [], _ :: _, h, _ => by simp [bytesLt] at h
  | _ :: _, [], _, h => by simp [bytesLt] at h
  | a :: as, b :: bs, h₁, h₂ => by
      have ih := eq_of_not_bytesLt (a := as) (b := bs)
      simp only [bytesLt] at h₁ h₂
      repeat' split at h₁
      all_goals repeat' split at h₂
      all_goals first
        | contradiction
        | omega
        | (rw [ih h₁ h₂, UInt8.toNat_inj.mp (by omega : a.toNat = b.toNat)])

theorem bytesLt_asymm {a b} (h : bytesLt a b = true) : bytesLt b a = false := by
  cases h' : bytesLt b a with
  | false => rfl
  | true => rw [← bytesLt_irrefl a, bytesLt_trans h h']

/-! ## The declarations of a larger program -/

/-- `larger` declares every type `smaller` declares, the same way. -/
def DeclsExtend (larger smaller : Decls) : Prop :=
  ∀ name decl, smaller.find name = some decl → larger.find name = some decl

section DeclsExtend
variable {larger smaller : Decls}

/-- It is enough to look at the types `smaller` lists, which `decide` can do. -/
theorem DeclsExtend.of_all
    (h : smaller.all (fun decl => larger.find decl.name == smaller.find decl.name) = true) :
    DeclsExtend larger smaller := by
  intro name decl found
  have hName : decl.name = name := by simpa using List.find?_some found
  have := List.all_eq_true.mp h decl (List.mem_of_find?_eq_some found)
  rw [hName, found] at this
  exact LawfulBEq.eq_of_beq this

theorem DeclsExtend.fields? (hExt : DeclsExtend larger smaller) {type : String} {case : Nat}
    {types : List DataType} (h : smaller.fields? type case = some types) :
    larger.fields? type case = some types := by
  unfold Decls.fields? at h ⊢
  split at h
  · obtain ⟨decl, found, h⟩ := Option.bind_eq_some_iff.mp h
    simp only [*, if_true, hExt _ _ found, Option.bind_some]
  · cases h

theorem DeclsExtend.caseCount (hExt : DeclsExtend larger smaller) {type : String} {case : Nat}
    {types : List DataType} (h : smaller.fields? type case = some types) :
    larger.caseCount type = smaller.caseCount type := by
  unfold Decls.fields? at h
  split at h
  · obtain ⟨decl, found, h⟩ := Option.bind_eq_some_iff.mp h
    simp only [Decls.caseCount, found, hExt _ _ found]
  · cases h

theorem DeclsExtend.declared (hExt : DeclsExtend larger smaller) :
    ∀ {type : DataType}, type.declared smaller = true → type.declared larger = true
  | .seq element, h => by
    simp only [DataType.declared] at h ⊢
    exact hExt.declared h
  | .named name, h => by
    simp only [DataType.declared, Option.isSome_iff_exists] at h ⊢
    exact h.imp fun decl => hExt name decl
  | .int, _ | .bool, _ | .text, _ | .unit, _ => rfl

mutual
theorem DeclsExtend.wellTyped (hExt : DeclsExtend larger smaller) :
    ∀ literal : Literal, literal.wellTyped smaller = true → literal.wellTyped larger = true
  | .seq element items, h => by
    simp only [Literal.wellTyped, Bool.and_eq_true] at h ⊢
    exact ⟨hExt.declared h.1, hExt.allTyped element items h.2⟩
  | .node type case fields, h => by
    unfold Literal.wellTyped at h ⊢
    cases found : smaller.fields? type case with
    | none => simp [found] at h
    | some types =>
      simp only [found] at h
      simp only [hExt.fields? found]
      exact hExt.fieldsTyped types fields h
  | .int _, _ | .bool _, _ | .text _, _ | .unit, _ => by simp [Literal.wellTyped]

theorem DeclsExtend.allTyped (hExt : DeclsExtend larger smaller) (type : DataType) :
    ∀ items : List Literal, Literal.allTyped smaller type items = true →
      Literal.allTyped larger type items = true
  | [], _ => by simp [Literal.allTyped]
  | item :: items, h => by
    simp only [Literal.allTyped, Bool.and_eq_true] at h ⊢
    exact ⟨⟨h.1.1, hExt.wellTyped item h.1.2⟩, hExt.allTyped type items h.2⟩

theorem DeclsExtend.fieldsTyped (hExt : DeclsExtend larger smaller) :
    ∀ (types : List DataType) (fields : List Literal),
      Literal.fieldsTyped smaller types fields = true →
        Literal.fieldsTyped larger types fields = true
  | [], [], _ => by simp [Literal.fieldsTyped]
  | [], _ :: _, h | _ :: _, [], h => by simp [Literal.fieldsTyped] at h
  | type :: types, field :: fields, h => by
    simp only [Literal.fieldsTyped, Bool.and_eq_true] at h ⊢
    exact ⟨⟨h.1.1, hExt.wellTyped field h.1.2⟩, hExt.fieldsTyped types fields h.2⟩
end

/-- The registry of a program with more declarations has all the other's has. -/
theorem DeclsExtend.gamma (hExt : DeclsExtend larger smaller) :
    GammaExtends (standardGamma larger) (standardGamma smaller) where
  literals literal h := by
    by_cases typed : literal.wellTyped smaller = true
    · simp [standardGamma, hExt.wellTyped literal typed]
    · simp [standardGamma, typed] at h
  primitives name spec h := by
    have data : ∀ {key : PrimKey} {found}, dataPrim smaller key = some found →
        dataPrim larger key = some found := by
      intro key found h
      cases key with
      | eq type | seq op type | caseOf type =>
        simp only [dataPrim, Option.ite_none_right_eq_some] at h ⊢
        exact ⟨hExt.declared h.1, h.2⟩
      | node op type case =>
        simp only [dataPrim, nodePrim] at h ⊢
        obtain ⟨types, fields, h⟩ := Option.bind_eq_some_iff.mp h
        simpa [hExt.fields? fields, hExt.caseCount fields] using h
      | _ => exact h
    cases name with
    | io op => exact h
    | _ =>
      simp only [standardGamma, standardPrimitive] at h ⊢
      obtain ⟨found, hFound, rfl⟩ := Option.map_eq_some_iff.mp h
      rw [data hFound]; rfl
end DeclsExtend

/-- A contract of an imported file's word holds in a program that has the file's words
and types among its own. -/
theorem WordContract.Holds.imported {contract : WordContract} {larger smaller : Decls}
    {all own : Dictionary} {program : Program} (hTypes : DeclsExtend larger smaller)
    (hWords : DictionaryExtends all own)
    (h : contract.Holds (standardGamma smaller) own defaultCosts program) :
    contract.Holds (standardGamma larger) all defaultCosts program :=
  (h.extendGamma hTypes.gamma).extend hWords

/-!
## Chains that branch

`runs_chain` proves an exact cost, so it needs every `if` settled, and a word
with four paths needs four lemmas. `Budget` is `RunsWithin` with what has been
spent so far written beside the limits. Nothing in it is left to be found, so an
`if` can split the goal, and each path ends by comparing its own total with the
limits.
-/

/-- `program` takes `before` to `after`, and its steps and cost on top of
`steps` and `cost` stay within the limits. -/
def Budget (gamma : Gamma) (dictionary : Dictionary) (program : Program) (before after : Stack)
    (steps cost maxSteps maxCost : Nat) : Prop :=
  ∃ moreSteps moreCost, Runs gamma dictionary defaultCosts program before after moreSteps moreCost ∧
    steps + moreSteps ≤ maxSteps ∧ cost + moreCost ≤ maxCost

section Budget
variable {gamma : Gamma} {dictionary : Dictionary} {before middle after : Stack}
  {tail : Program} {steps cost maxSteps maxCost : Nat}

theorem RunsWithin.of_budget {program : Program}
    (h : Budget gamma dictionary program before after 0 0 maxSteps maxCost) :
    RunsWithin gamma dictionary defaultCosts program before after maxSteps maxCost := by
  obtain ⟨s, c, h, hs, hc⟩ := h
  exact ⟨s, c, h, by omega, by omega⟩

/-- `runsWithin_word` with the costs of `defaultCosts` as numbers: the bound of a
call from the bound of the body. -/
theorem RunsWithin.word {name : String} {entry : WordEntry}
    (hEntry : dictionary name = some entry)
    (h : RunsWithin gamma dictionary defaultCosts entry.body before after steps cost) :
    RunsWithin gamma dictionary defaultCosts (.cons (.word name) .empty) before after (steps + 1)
      (cost + 1) :=
  (runsWithin_word hEntry h).weaken (Nat.le_refl _) (Nat.le_of_eq (Nat.add_comm ..))

theorem Budget.empty (h : before = after) (hSteps : steps ≤ maxSteps) (hCost : cost ≤ maxCost) :
    Budget gamma dictionary .empty before after steps cost maxSteps maxCost :=
  ⟨0, 0, h ▸ runs_empty _, hSteps, hCost⟩

/-- Any program with a bound of its own, in front of the rest. -/
theorem Budget.append {program : Program} {headSteps headCost : Nat}
    (head : RunsWithin gamma dictionary defaultCosts program before middle headSteps headCost)
    (rest : Budget gamma dictionary tail middle after (steps + headSteps) (cost + headCost)
      maxSteps maxCost) :
    Budget gamma dictionary (program.append tail) before after steps cost maxSteps maxCost := by
  obtain ⟨s, c, h, hs, hc⟩ := head
  obtain ⟨s', c', h', hs', hc'⟩ := rest
  exact ⟨s + s', c + c', runs_append h h', by omega, by omega⟩

/-- A program with a bound of its own, and nothing after it. -/
theorem Budget.last {program : Program} {headSteps headCost : Nat}
    (head : RunsWithin gamma dictionary defaultCosts program before middle headSteps headCost)
    (rest : Budget gamma dictionary .empty middle after (steps + headSteps) (cost + headCost)
      maxSteps maxCost) :
    Budget gamma dictionary program before after steps cost maxSteps maxCost := by
  rw [← programAppend_empty program]
  exact Budget.append head rest

/-- One atom with a bound, such as a word call. -/
theorem Budget.atom {atom : Atom} {headSteps headCost : Nat}
    (head : RunsWithin gamma dictionary defaultCosts (.cons atom .empty) before middle
      headSteps headCost)
    (rest : Budget gamma dictionary tail middle after (steps + headSteps) (cost + headCost)
      maxSteps maxCost) :
    Budget gamma dictionary (.cons atom tail) before after steps cost maxSteps maxCost :=
  Budget.append (program := .cons atom .empty) head rest

/-- One atom with a rule of `Firth.ProgramLogic`. Under `defaultCosts` each
costs 1 or, for `push`, 0. -/
theorem Budget.rule {atom : Atom}
    (head : Runs gamma dictionary defaultCosts (.cons atom .empty) before middle 1 1)
    (rest : Budget gamma dictionary tail middle after (steps + 1) (cost + 1) maxSteps maxCost) :
    Budget gamma dictionary (.cons atom tail) before after steps cost maxSteps maxCost :=
  Budget.atom head.within rest

theorem Budget.push {value : Value}
    (rest : Budget gamma dictionary tail (value :: before) after (steps + 1) cost
      maxSteps maxCost) :
    Budget gamma dictionary (.cons (.push value) tail) before after steps cost maxSteps maxCost :=
  Budget.atom (runs_push value before).within rest

/-- An atom that puts a program in front of the rest. -/
theorem Budget.enter {atom : Atom} {next : Program} {stepCost : Nat}
    (first : ∀ rest, step gamma dictionary defaultCosts
      { stack := before, program := .cons atom (tail.append rest) } =
        .stepped { stack := middle, program := next.append rest } stepCost)
    (h : Budget gamma dictionary next middle after (steps + 1) (cost + stepCost)
      maxSteps maxCost) :
    Budget gamma dictionary (.cons atom tail) before after steps cost maxSteps maxCost := by
  obtain ⟨s, c, h, hs, hc⟩ := h
  refine ⟨s + 1, stepCost + c, fun rest => ?_, by omega, by omega⟩
  simpa [Program.append] using Reaches.head (first rest) (h rest)

theorem Budget.call {body : Program} {usage : Usage}
    (h : Budget gamma dictionary (body.append tail) before after (steps + 1) (cost + 1)
      maxSteps maxCost) :
    Budget gamma dictionary (.cons .call tail) (.quotation body usage :: before) after steps cost
      maxSteps maxCost :=
  Budget.enter (fun rest => by simp [step, programAppend_assoc]) h

theorem Budget.dip {body : Program} {usage : Usage} {value : Value}
    (h : Budget gamma dictionary (body.append (.cons (.push value) tail)) before after (steps + 1)
      (cost + 1) maxSteps maxCost) :
    Budget gamma dictionary (.cons .dip tail) (.quotation body usage :: value :: before) after
      steps cost maxSteps maxCost :=
  Budget.enter (fun rest => by simp [step, ← programAppend_assoc, Program.append]) h

/-- A word call, by the body its dictionary entry gives. -/
theorem Budget.word {name : String} {entry : WordEntry} (hEntry : dictionary name = some entry)
    (h : Budget gamma dictionary (entry.body.append tail) before after (steps + 1) (cost + 1)
      maxSteps maxCost) :
    Budget gamma dictionary (.cons (.word name) tail) before after steps cost maxSteps maxCost :=
  Budget.enter (fun rest => by simp [step, hEntry, programAppend_assoc]) h

theorem Budget.ifTrue {condition : Bool} (hCondition : condition = true)
    {yes no : Program} {usage₁ usage₂ : Usage}
    (h : Budget gamma dictionary (yes.append tail) before after (steps + 1) (cost + 1)
      maxSteps maxCost) :
    Budget gamma dictionary (.cons .ifThenElse tail)
      (.quotation no usage₂ :: .quotation yes usage₁ :: .literal (.bool condition) :: before) after
      steps cost maxSteps maxCost :=
  Budget.enter (fun rest => by simp [step, hCondition, programAppend_assoc]) h

theorem Budget.ifFalse {condition : Bool} (hCondition : condition = false)
    {yes no : Program} {usage₁ usage₂ : Usage}
    (h : Budget gamma dictionary (no.append tail) before after (steps + 1) (cost + 1)
      maxSteps maxCost) :
    Budget gamma dictionary (.cons .ifThenElse tail)
      (.quotation no usage₂ :: .quotation yes usage₁ :: .literal (.bool condition) :: before) after
      steps cost maxSteps maxCost :=
  Budget.enter (fun rest => by simp [step, hCondition, programAppend_assoc]) h

/-- Both paths of an `if` on a proposition that was decided. -/
theorem Budget.ifDecide {condition : Prop} [Decidable condition]
    {yes no : Program} {usage₁ usage₂ : Usage}
    (hYes : condition → Budget gamma dictionary (yes.append tail) before after (steps + 1)
      (cost + 1) maxSteps maxCost)
    (hNo : ¬ condition → Budget gamma dictionary (no.append tail) before after (steps + 1)
      (cost + 1) maxSteps maxCost) :
    Budget gamma dictionary (.cons .ifThenElse tail)
      (.quotation no usage₂ :: .quotation yes usage₁ :: .literal (.bool (decide condition)) ::
        before) after steps cost maxSteps maxCost := by
  by_cases h : condition
  · exact .ifTrue (decide_eq_true h) (hYes h)
  · exact .ifFalse (decide_eq_false h) (hNo h)

/-- Both paths of an `if` on any condition. -/
theorem Budget.ifBool {condition : Bool} {yes no : Program} {usage₁ usage₂ : Usage}
    (hYes : condition = true → Budget gamma dictionary (yes.append tail) before after (steps + 1)
      (cost + 1) maxSteps maxCost)
    (hNo : condition = false → Budget gamma dictionary (no.append tail) before after (steps + 1)
      (cost + 1) maxSteps maxCost) :
    Budget gamma dictionary (.cons .ifThenElse tail)
      (.quotation no usage₂ :: .quotation yes usage₁ :: .literal (.bool condition) :: before) after
      steps cost maxSteps maxCost := by
  cases h : condition
  · exact .ifFalse rfl (hNo h)
  · exact .ifTrue rfl (hYes h)

end Budget

/-- Closes a side goal of a chain: a hypothesis, a lookup in the declarations
or in a list that computes, or arithmetic. -/
macro "data_side" : tactic => `(tactic| first
  | with_reducible assumption
  | (with_reducible rfl)
  | (runs_clear_nonarith; omega)
  | (runs_clear_nonarith; simp only [InInt64] at *; omega)
  | (runs_clear_nonarith; simp only [List.length_cons, List.length_nil]; omega)
  | rfl
  | assumption
  | (simp only [List.map_cons, List.map_nil, *]; rfl))

/-- Proves a condition the hypotheses already settle. -/
macro "data_fact" : tactic => `(tactic| first
  | with_reducible assumption
  | with_reducible rfl
  | (runs_clear_nonarith; omega))

open Lean Meta in
/-- The elements of a list that computes. -/
private partial def listOf? (list : Expr) : MetaM (Option (List Expr)) := do
  let list ← whnf list
  if list.isAppOfArity ``List.nil 1 then return some []
  if list.isAppOfArity ``List.cons 3 then
    return (← listOf? list.appArg!).map (list.appFn!.appArg! :: ·)
  return none

open Lean Meta in
/-- The number that a value on the stack is, when it is written as one. -/
private def place? (value : Expr) : MetaM (Option Nat) := do
  let value ← whnfR value
  unless value.isAppOfArity ``Value.literal 1 do return none
  let literal ← whnfR value.appArg!
  unless literal.isAppOfArity ``Literal.int 1 do return none
  match (← instantiateMVars literal.appArg!).int? with
  | some (.ofNat i) => return some i
  | _ => return none

open Lean Elab Tactic Meta in
/-- Whether a fact is about another word than `name`: it is a dictionary entry of
a word or a bound of a call, and names that word. Trying such a fact would have
Lean compare two entries of the dictionary by unfolding it. -/
private def namesAnother (name : Expr) (fact : Term) : TacticM Bool := withoutModifyingState do
  let (_, _, type) ← forallMetaTelescope (← inferType (← elabTerm fact none true))
  let type ← whnfR type
  let named : Option Expr := if type.isAppOfArity ``Eq 3 then some (type.getArg! 1).appArg!
    else if type.isAppOf ``RunsWithin then
      ((type.getArg! 3).find? fun part => part.isAppOf ``Atom.word).map (·.appArg!)
    else none
  match named, name with
  | some (.lit (.strVal found)), .lit (.strVal wanted) => return found != wanted
  | _, _ => return false

open Lean Elab Tactic Meta in
/-- One step of a `Budget` goal, chosen by the next atom. It fails when that
atom has no rule: every primitive `standardGamma` has is covered. A word or a program held in a variable needs a fact from the
list or the context: a bound for it, or the word's dictionary entry. -/
elab "data_step" "[" facts:term,* "]" : tactic => withMainContext do
  let goal ← getMainGoal
  let type ← whnfR (← instantiateMVars (← goal.getType))
  unless type.isAppOfArity ``Budget 9 do throwError "data_step: not a Budget goal"
  let args := type.getAppArgs
  let program ← whnfD args[2]!
  -- Closes the side goals it can. Those left come after the rest of the
  -- program, and a value no side goal found comes last.
  let settle (rest sides : List MVarId) : TacticM Unit := do
    let mut left := []
    for side in sides do
      unless ← side.isAssigned do
        if ← side.withContext (do isProp (← side.getType)) then
          left := left ++ (← evalTacticAt (← `(tactic| try data_side)) side)
        else left := left ++ [side]
    replaceMainGoal (← (rest ++ left).filterM fun goal => return !(← goal.isAssigned))
  let simple (rule : TSyntax `term) : TacticM Unit := do
    let goal ← getMainGoal
    let (proof, holes) ← elabTermWithHoles (← `(Budget.rule $rule ?_)) (some (← goal.getType))
      `data_step (allowNaturalHoles := true)
    goal.assign proof
    let (rest, sides) ← holes.partitionM fun hole =>
      return (← instantiateMVars (← hole.getType)).isAppOf ``Budget
    settle rest sides
  -- Applies `rule`, whose first goal is a bound that one of the facts gives.
  let known (rule : Name) (facts : Array Term) : TacticM Unit := do
    let goal ← getMainGoal
    let saved ← saveState
    let attempt (fact : TSyntax `tactic) : TacticM Unit := do
      let head :: rest ← goal.apply (← mkConstWithFreshMVarLevels rule) | throwError "no goal"
      settle [rest.head!] (← evalTacticAt fact head)
    for fact in facts do
      try
        attempt (← `(tactic| apply $fact))
        return
      catch _ => restoreState saved
    attempt (← `(tactic| assumption))
  if program.isAppOfArity ``Program.empty 0 then
    replaceMainGoal [← goal.replaceTargetDefEq (mkAppN type.getAppFn (args.set! 2 program))]
    evalTactic (← `(tactic| refine Budget.empty ?_ ?_ ?_ <;> try data_side))
  else if program.isAppOfArity ``Program.cons 2 then
    let atom ← whnfD program.appFn!.appArg!
    let program := mkApp2 program.appFn!.appFn! atom program.appArg!
    replaceMainGoal [← goal.replaceTargetDefEq (mkAppN type.getAppFn (args.set! 2 program))]
    match atom.getAppFn.constName? with
    | some ``Atom.dup => simple (← `(runs_dup _ _))
    | some ``Atom.drop => simple (← `(runs_drop _ _))
    | some ``Atom.swap => simple (← `(runs_swap _ _ _))
    | some ``Atom.pick => simple (← `(runs_pick (by rfl)))
    | some ``Atom.roll => simple (← `(runs_roll (by rfl)))
    | some ``Atom.quote => simple (← `(runs_quote _ _))
    | some ``Atom.compose => simple (← `(runs_compose _ _ _ _ _))
    | some ``Atom.push => evalTactic (← `(tactic| refine Budget.push ?_))
    | some ``Atom.quotation => simple (← `(runs_quotation _ _))
    | some ``Atom.lit => evalTactic (← `(tactic| first
        | refine Budget.rule (runs_literal_int _ _) ?_
        | refine Budget.rule (runs_literal_bool _ _) ?_
        | refine Budget.rule (runs_literal_text _ _) ?_))
    | some ``Atom.call => evalTactic (← `(tactic| refine Budget.call ?_))
    | some ``Atom.dip => evalTactic (← `(tactic| refine Budget.dip ?_))
    | some ``Atom.ifThenElse => evalTactic (← `(tactic| first
        | refine Budget.ifTrue (by first | rfl | decide | assumption) ?_
        | refine Budget.ifFalse (by first | rfl | decide | assumption) ?_
        | refine Budget.ifTrue (decide_eq_true (by data_fact)) ?_
        | refine Budget.ifFalse (decide_eq_false (by data_fact)) ?_
        | refine Budget.ifDecide (fun h => ?_) (fun h => ?_)
        | refine Budget.ifBool (fun h => ?_) (fun h => ?_)))
    | some ``Atom.word =>
        let facts ← facts.getElems.filterM fun fact => return !(← namesAnother atom.appArg! fact)
        let saved ← saveState
        for fact in facts do
          try
            evalTactic (← `(tactic| refine Budget.word $fact ?_))
            return
          catch _ => restoreState saved
        known ``Budget.atom facts
    | some ``Atom.prim =>
        let key ← whnfD atom.appArg!
        let op := (← whnfD (key.getArg! 0)).getAppFn.constName?
        match key.getAppFn.constName?, op with
        | some ``PrimKey.node, some ``NodeOp.make =>
            -- How many values it takes off the stack is the length of the declared fields.
            let gamma ← whnfR args[0]!
            let types ← mkFreshExprMVar (mkApp (mkConst ``List [0]) (mkConst ``DataType))
            let lookup ← mkEq (← mkAppM ``Decls.fields? #[gamma.appArg!, key.getArg! 1, key.getArg! 2])
              (← mkAppM ``Option.some #[types])
            let found ← mkFreshExprMVar lookup
            let [] ← evalTacticAt (← `(tactic| first | assumption | rfl)) found.mvarId!
              | throwError "data_step: no declaration for {atom}"
            let some fields ← listOf? types | throwError "data_step: unknown fields of {atom}"
            let values ← fields.toArray.mapM fun _ => do
              Term.exprToSyntax (← mkFreshExprMVar (mkConst ``Firth.Interpreter.Literal))
            let stacked := values.reverse
            let found ← Term.exprToSyntax found
            simple (← `(runs_node_make (arguments := [$stacked,*]) (fields := [$values,*])
              _ $found ?_ rfl))
        | some ``PrimKey.node, some ``NodeOp.get => simple (← `(runs_node_get _ ?_ ?_ ?_))
        | some ``PrimKey.node, some ``NodeOp.put => simple (← `(runs_node_put _ ?_ ?_ ?_ ?_))
        | some ``PrimKey.caseOf, _ => simple (← `(runs_node_case _ ?_))
        | some ``PrimKey.seq, some ``SeqOp.empty => simple (← `(runs_seq_empty ?_ _))
        | some ``PrimKey.seq, some ``SeqOp.len => simple (← `(runs_seq_len ?_ _ ?_))
        | some ``PrimKey.seq, some ``SeqOp.at =>
            -- With a place that is a number, the element there can be computed.
            let saved ← saveState
            try
              let some i ← place? ((← whnfR args[3]!).getArg! 1) | throwError "no number"
              simple (← `(runs_seq_at_int (position := $(Syntax.mkNumLit (toString i)))
                ?_ _ ?_ rfl))
            catch _ =>
              restoreState saved
              simple (← `(runs_seq_at_int ?_ _ ?_ ?_))
        | some ``PrimKey.seq, some ``SeqOp.push => simple (← `(runs_seq_push ?_ _ ?_ _))
        | some ``PrimKey.seq, some ``SeqOp.set => simple (← `(runs_seq_set ?_ ?_ _ ?_ ?_))
        | some ``PrimKey.seq, some ``SeqOp.slice => simple (← `(runs_seq_slice ?_ _ ?_ ?_ ?_))
        | some ``PrimKey.seq, some ``SeqOp.concat => simple (← `(runs_seq_concat ?_ _ _ _))
        | some ``PrimKey.text, some ``TextOp.at => simple (← `(runs_text_at_int _ ?_ ?_))
        | some ``PrimKey.text, some ``TextOp.slice => simple (← `(runs_text_slice _ ?_ ?_ ?_))
        | some ``PrimKey.text, some ``TextOp.toBytes => simple (← `(runs_text_to_bytes _ _))
        | some ``PrimKey.text, some ``TextOp.fromBytes => simple (← `(runs_text_from_bytes _ ?_))
        | some ``PrimKey.io, some ``IoOp.readLine => simple (← `(runs_ioReadLine _ _))
        | some ``PrimKey.io, some ``IoOp.readAll => simple (← `(runs_ioReadAll _ _))
        | some ``PrimKey.io, some ``IoOp.writeOut => simple (← `(runs_ioWriteOut _ _ _))
        | some ``PrimKey.io, some ``IoOp.writeErr => simple (← `(runs_ioWriteErr _ _ _))
        | some ``PrimKey.io, some ``IoOp.argCount => simple (← `(runs_ioArgCount _ _ ?_))
        | some ``PrimKey.io, some ``IoOp.arg => simple (← `(runs_ioArg _ _ _))
        | some ``PrimKey.io, some ``IoOp.readFile => simple (← `(runs_ioReadFile _ _ _))
        | some ``PrimKey.io, some ``IoOp.writeFile => simple (← `(runs_ioWriteFile _ _ _ _))
        | _, _ => evalTactic (← `(tactic| first
            | refine Budget.rule (runs_lt _ _ _) ?_
            | refine Budget.rule (runs_le _ _ _) ?_
            | refine Budget.rule (runs_gt _ _ _) ?_
            | refine Budget.rule (runs_ge _ _ _) ?_
            | refine Budget.rule (runs_eq _ _ _) ?_
            | refine Budget.rule (runs_text_eq _ _ _) ?_
            | refine Budget.rule (runs_text_lt _ _ _) ?_
            | refine Budget.rule (runs_and_decide _ _ _) ?_
            | refine Budget.rule (runs_and _ _ _) ?_
            | refine Budget.rule (runs_or_decide _ _ _) ?_
            | refine Budget.rule (runs_or _ _ _) ?_
            | refine Budget.rule (runs_not_decide _ _) ?_
            | refine Budget.rule (runs_not _ _) ?_
            | (refine Budget.rule (runs_add _ ?_) ?_ <;> try data_side)
            | (refine Budget.rule (runs_sub _ ?_) ?_ <;> try data_side)
            | (refine Budget.rule (runs_mul _ ?_) ?_ <;> try data_side)
            | (refine Budget.rule (runs_div _ ?_ ?_) ?_ <;> try data_side)
            | (refine Budget.rule (runs_mod _ ?_) ?_ <;> try data_side)
            | refine Budget.rule (runs_text_concat _ _ _) ?_
            | (refine Budget.rule (runs_text_len _ ?_) ?_ <;> try data_side)
            | (refine Budget.rule (runs_eq_type _ ?_ ?_ ?_) ?_ <;> try data_side)))
    | _ => throwError "data_step: no rule for {atom}"
  else if args[2]!.isAppOf ``Program.append then known ``Budget.append facts.getElems
  else known ``Budget.last facts.getElems

/-- Proves a `RunsWithin` or `Budget` goal by one step for each atom, splitting
at each `if` that the hypotheses do not settle. `facts` are bounds of the words the program
calls and of programs it holds in variables, or dictionary entries of words to
unfold. It leaves the goals it cannot close: the stack a path ends with, and
the side conditions of a rule that need a proof. -/
syntax "data_chain" ("[" term,* "]")? : tactic

macro_rules
  | `(tactic| data_chain) => `(tactic| data_chain [])
  | `(tactic| data_chain [$facts,*]) => `(tactic| (
      try refine RunsWithin.of_budget ?_
      repeat' data_step [$facts,*]))

end Firth.Logic
