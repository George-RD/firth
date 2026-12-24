import Firth.SpecTyping

namespace Firth.Interpreter

abbrev OwnershipId := Nat
abbrev Ownerships := List OwnershipId

/-! Instrumented ownership semantics.

The plain interpreter intentionally has no runtime ownership identity.  The
following mutually recursive syntax is therefore a proof-only execution
instrument: tags identify linear occurrences, while a world's state remains
separate from its tag.  The distinction is what lets an I/O primitive change
the state while the token stays the same one: the world it returns has the
tag of the world it took.
-/

abbrev Tag := Nat

mutual
  inductive AValue where
    | literal (tag : Tag) (value : Literal)
    | quotation (tag : Tag) (body : AProgram) (usage : Usage)
    | world (tag : Tag) (state : Firth.World.State)

  inductive AAtom where
    | lit (value : Literal)
    | push (value : AValue)
    | quotation (body : AProgram)
    | dup | drop | swap | dip | call | compose | quote | ifThenElse
    | pick (depth : Nat) | roll (depth : Nat)
    | word (name : String)
    | prim (primitive : Prim)

  inductive AProgram where
    | empty
    | cons (head : AAtom) (tail : AProgram)
end

def AProgram.append : AProgram → AProgram → AProgram
  | .empty, right => right
  | .cons head tail, right => .cons head (AProgram.append tail right)

abbrev AStack := List AValue

structure AConfig where
  stack : AStack
  program : AProgram
  nextTag : Tag

mutual
  def eraseValue : AValue → Value
    | .literal _ value => .literal value
    | .quotation _ body usage => .quotation (eraseProgram body) usage
    | .world _ state => .world state

  def eraseAtom : AAtom → Atom
    | .lit value => .lit value
    | .push value => .push (eraseValue value)
    | .quotation body => .quotation (eraseProgram body)
    | .dup => .dup | .drop => .drop | .swap => .swap | .dip => .dip
    | .call => .call | .compose => .compose | .quote => .quote
    | .ifThenElse => .ifThenElse
    | .pick depth => .pick depth | .roll depth => .roll depth
    | .word name => .word name
    | .prim name => .prim name

  def eraseProgram : AProgram → Program
    | .empty => .empty
    | .cons head tail => .cons (eraseAtom head) (eraseProgram tail)
end

def eraseAConfig (config : AConfig) : Config :=
  { stack := config.stack.map eraseValue, program := eraseProgram config.program }

mutual
theorem eraseProgram_append (left right : AProgram) :
      eraseProgram (AProgram.append left right) =
        (eraseProgram left).append (eraseProgram right) := by
    cases left with
    | empty => rfl
    | cons head tail =>
        simp [AProgram.append, eraseProgram, eraseProgram_append, Program.append]
end

theorem usageMeet_decide (left right : Usage) :
    (if left == .linear || right == .linear then .linear else .many) =
      usageMeet left right := by
  cases left <;> cases right <;> rfl

theorem eraseProgram_if (condition : Bool) (trueBranch falseBranch : AProgram) :
    eraseProgram (if condition then trueBranch else falseBranch) =
      if condition then eraseProgram trueBranch else eraseProgram falseBranch := by
  cases condition <;> rfl

mutual
  def taggedLinearTagsValue : AValue → Ownerships
    | .literal _ _ => []
    | .world tag _ => [tag]
    | .quotation tag body usage =>
        (if usage == .linear then [tag] else []) ++ taggedLinearTagsProgram body

  def taggedLinearTagsAtom : AAtom → Ownerships
    | .push value => taggedLinearTagsValue value
    | .quotation body => taggedLinearTagsProgram body
    | _ => []

  def taggedLinearTagsProgram : AProgram → Ownerships
    | .empty => []
    | .cons head tail => taggedLinearTagsAtom head ++ taggedLinearTagsProgram tail
end

mutual
  theorem taggedLinearTagsProgram_append (left right : AProgram) :
      taggedLinearTagsProgram (AProgram.append left right) =
        taggedLinearTagsProgram left ++ taggedLinearTagsProgram right := by
    cases left with
    | empty => rfl
    | cons head tail =>
        simp [AProgram.append, taggedLinearTagsProgram,
          taggedLinearTagsProgram_append, List.append_assoc]
end

def taggedLinearTagsValueList : AStack → Ownerships
  | [] => []
  | value :: tail => taggedLinearTagsValue value ++ taggedLinearTagsValueList tail

def taggedLinearTags (config : AConfig) : Ownerships :=
  config.stack.foldr (fun value tags => taggedLinearTagsValue value ++ tags) [] ++
    taggedLinearTagsProgram config.program

/-! Adjacent ownership events.  These are identities in the instrumented
configuration, never payloads in the erased interpreter.  The filters use the
decidable `Bool` membership operation, so an event is constructive data. -/

def beforeTags (before after : AConfig) : Ownerships := taggedLinearTags before
def afterTags (before after : AConfig) : Ownerships := taggedLinearTags after
def ownershipContains : Ownerships → OwnershipId → Bool
  | [], _ => false
  | head :: tail, tag => if head = tag then true else ownershipContains tail tag
def ownershipAbsent (tags : Ownerships) (tag : OwnershipId) : Bool :=
  match ownershipContains tags tag with
  | true => false
  | false => true
theorem ownershipAbsent_of_false {tags : Ownerships} {tag : OwnershipId}
    (h : ownershipContains tags tag = false) : ownershipAbsent tags tag = true := by
  simp [ownershipAbsent, h]

theorem ownershipAbsent_of_true {tags : Ownerships} {tag : OwnershipId}
    (h : ownershipContains tags tag = true) : ownershipAbsent tags tag = false := by
  simp [ownershipAbsent, h]
def preserved (before after : AConfig) : Ownerships :=
  (beforeTags before after).filter (fun tag => ownershipContains (afterTags before after) tag)
def consumed (before after : AConfig) : Ownerships :=
  (beforeTags before after).filter (fun tag => ownershipAbsent (afterTags before after) tag)
def produced (before after : AConfig) : Ownerships :=
  (afterTags before after).filter (fun tag => ownershipAbsent (beforeTags before after) tag)

def traceConsumed (configs : List AConfig) : Ownerships :=
  match configs with
  | before :: after :: rest => consumed before after ++ traceConsumed (after :: rest)
  | _ => []

def InstrumentedTraceConsumed (trace : List AConfig) : Ownerships := traceConsumed trace

def traceProduced (configs : List AConfig) : Ownerships :=
  match configs with
  | before :: after :: rest => produced before after ++ traceProduced (after :: rest)
  | _ => []

def bornTags (start : AConfig) (configs : List AConfig) : Ownerships :=
  taggedLinearTags start ++ traceProduced (start :: configs)

def InstrumentedWellFormed (config : AConfig) : Prop :=
  (taggedLinearTags config).Nodup ∧
    ∀ tag, tag ∈ taggedLinearTags config → tag < config.nextTag

def freshTag (config : AConfig) : Tag := config.nextTag

def FreshTag (before after : AConfig) (tag : Tag) : Prop :=
  tag = before.nextTag ∧ after.nextTag = before.nextTag + 1

def TagPreserving (before after : AConfig) : Prop :=
  taggedLinearTags before = taggedLinearTags after ∧ after.nextTag = before.nextTag

theorem taggedLinearTagsValueList_eq_flatMap (stack : AStack) :
    taggedLinearTagsValueList stack = stack.flatMap taggedLinearTagsValue := by
  induction stack with
  | nil => rfl
  | cons value tail ih => simp [taggedLinearTagsValueList, ih]

theorem taggedLinearTagsValueList_eq_foldr (stack : AStack) :
    taggedLinearTagsValueList stack =
      stack.foldr (fun value tags => taggedLinearTagsValue value ++ tags) [] := by
  induction stack with
  | nil => rfl
  | cons value tail ih => simp [taggedLinearTagsValueList, ih]

theorem taggedLinearTagsValue_mem_foldr {stack : AStack} {tag : Tag}
    (h : ∃ value, value ∈ stack ∧ tag ∈ taggedLinearTagsValue value) :
    tag ∈ stack.foldr (fun value tags => taggedLinearTagsValue value ++ tags) [] := by
  induction stack with
  | nil => cases h with | intro value h => cases h.1
  | cons value tail ih =>
      simp only [List.foldr, List.mem_append]
      rcases h with ⟨value', hvalue', htag⟩
      rcases List.mem_cons.mp hvalue' with rfl | hvalue'
      · exact Or.inl htag
      · exact Or.inr (ih ⟨value', hvalue', htag⟩)

@[simp] theorem taggedLinearTagsValue_mem_foldr_iff {stack : AStack} {tag : Tag} :
    tag ∈ stack.foldr (fun value tags => taggedLinearTagsValue value ++ tags) [] ↔
      ∃ value, value ∈ stack ∧ tag ∈ taggedLinearTagsValue value := by
  induction stack with
  | nil =>
      constructor
      · intro h
        cases h
      · rintro ⟨value, hvalue, htag⟩
        cases hvalue
  | cons value tail ih =>
      constructor
      · intro h
        simp only [List.foldr, List.mem_append] at h
        rcases h with hvalue | htail
        · exact ⟨value, List.mem_cons_self, hvalue⟩
        · rcases ih.mp htail with ⟨value', hvalue', htag⟩
          exact ⟨value', List.mem_cons_of_mem _ hvalue', htag⟩
      · rintro ⟨value', hvalue', htag⟩
        simp only [List.foldr, List.mem_append]
        rcases List.mem_cons.mp hvalue' with rfl | hvalue'
        · exact Or.inl htag
        · exact Or.inr (ih.mpr ⟨value', hvalue', htag⟩)

attribute [-simp] List.mem_flatMap
attribute [-simp] List.mem_map
attribute [-simp] List.mem_flatten

theorem mem_filter_bool_iff {p : OwnershipId → Bool} {tag : OwnershipId}
    {tags : Ownerships} :
    tag ∈ tags.filter p ↔ tag ∈ tags ∧ p tag = true := by
  induction tags with
  | nil => simp only [List.filter, List.not_mem_nil, false_and, iff_false]
  | cons head tail ih =>
      by_cases h : p head = true
      · simp only [List.filter, h, List.mem_cons]
        constructor
        · intro hm
          rcases hm with rfl | hm
          · exact ⟨Or.inl rfl, h⟩
          · exact ⟨Or.inr (ih.mp hm).1, (ih.mp hm).2⟩
        · rintro ⟨hm, hp⟩
          rcases hm with rfl | hm
          · exact Or.inl rfl
          · exact Or.inr (ih.mpr ⟨hm, hp⟩)
      · simp only [List.filter, h, Bool.false_eq_true]
        constructor
        · intro hm
          exact ⟨List.mem_cons_of_mem _ (ih.mp hm).1, (ih.mp hm).2⟩
        · rintro ⟨hm, hp⟩
          rcases List.mem_cons.mp hm with hhead | hm
          · exact (h (by simpa [hhead] using hp)).elim
          · exact ih.mpr ⟨hm, hp⟩

theorem ownershipContains_eq_true_iff_mem {tags : Ownerships} {tag : OwnershipId} :
    ownershipContains tags tag = true ↔ tag ∈ tags := by
  induction tags with
  | nil => simp [ownershipContains]
  | cons head tail ih =>
      by_cases h : head = tag
      · simp [ownershipContains, h]
      · simp [ownershipContains, h, Ne.symm h, ih]

theorem mem_produced_iff {before after : AConfig} {tag : OwnershipId} :
    tag ∈ produced before after ↔
      tag ∈ afterTags before after ∧ tag ∉ beforeTags before after := by
  change tag ∈ (afterTags before after).filter
      (fun value => ownershipAbsent (beforeTags before after) value) ↔ _
  rw [mem_filter_bool_iff]
  constructor
  · rintro ⟨hafter, hnotContains⟩
    refine ⟨hafter, ?_⟩
    intro hbefore
    have hcontains : ownershipContains (beforeTags before after) tag = true :=
      ownershipContains_eq_true_iff_mem.mpr hbefore
    have hfalse := ownershipAbsent_of_true hcontains
    cases hnotContains.symm.trans hfalse
  · rintro ⟨hafter, hbefore⟩
    refine ⟨hafter, ?_⟩
    cases hcontains : ownershipContains (beforeTags before after) tag with
    | false => exact ownershipAbsent_of_false hcontains
    | true => exact (hbefore (ownershipContains_eq_true_iff_mem.mp hcontains)).elim

theorem nodup_filter_bool {p : OwnershipId → Bool} {tags : Ownerships}
    (h : tags.Nodup) : (tags.filter p).Nodup := by
  induction tags with
  | nil => exact List.nodup_nil
  | cons head tail ih =>
      by_cases hp : p head = true
      · simp only [List.filter, hp]
        have hparts := List.nodup_cons.mp h
        exact List.nodup_cons.mpr ⟨
          (fun hmem => hparts.1 (mem_filter_bool_iff.mp hmem).1),
          ih hparts.2⟩
      · simp only [List.filter, hp, Bool.false_eq_true]
        exact ih (List.nodup_cons.mp h).2

def TagsDisjoint (left right : Ownerships) : Prop :=
  ∀ tag, tag ∈ left → tag ∉ right

theorem filter_complement_disjoint {p : OwnershipId → Bool} {tags : Ownerships} :
    TagsDisjoint (tags.filter p) (tags.filter (fun tag => !p tag)) := by
  intro tag hleft hright
  have hpl := (mem_filter_bool_iff.mp hleft).2
  have hpr := (mem_filter_bool_iff.mp hright).2
  cases hp : p tag <;> simp [hp] at hpl hpr

theorem filter_partition_membership {p : OwnershipId → Bool} {tags : Ownerships} :
    ∀ tag, tag ∈ tags ↔
      tag ∈ tags.filter p ∨ tag ∈ tags.filter (fun value => !p value) := by
  intro tag
  constructor
  · intro htag
    by_cases hp : p tag = true
    · exact Or.inl ((mem_filter_bool_iff.mpr ⟨htag, hp⟩))
    · exact Or.inr (mem_filter_bool_iff.mpr ⟨htag, by simp [hp]⟩)
  · intro htag
    rcases htag with htag | htag
    · exact (mem_filter_bool_iff.mp htag).1
    · exact (mem_filter_bool_iff.mp htag).1

theorem filter_absent_eq_nil_of_subset (source candidates : Ownerships)
    (hsubset : ∀ tag, tag ∈ candidates → tag ∈ source) :
    candidates.filter (fun tag => ownershipAbsent source tag) = [] := by
  induction candidates with
  | nil => rfl
  | cons head tail ih =>
      have hhead : head ∈ source := hsubset head List.mem_cons_self
      have hcontains : ownershipContains source head = true :=
        ownershipContains_eq_true_iff_mem.mpr hhead
      have habsent : ownershipAbsent source head = false :=
        ownershipAbsent_of_true hcontains
      rw [List.filter, habsent]
      exact ih (by
        intro tag htag
        exact hsubset tag (List.mem_cons_of_mem head htag))

theorem filter_not_contains_self (tags : Ownerships) :
    tags.filter (fun tag => ownershipAbsent tags tag) = [] := by
  exact filter_absent_eq_nil_of_subset tags tags (fun _ htag => htag)

 theorem mem_filter_not_contains_self {tags : Ownerships} {tag : OwnershipId}
    (h : tag ∈ tags.filter (fun value => ownershipAbsent tags value)) : False := by
  rw [filter_not_contains_self tags] at h
  cases h

structure PrimitiveOwnershipPolicy where
  authorised : Prim → Ownerships → Ownerships → Prop

variable {policy : PrimitiveOwnershipPolicy}

/-- Data on an annotated stack. -/
def taggedLiterals (values : List (Tag × Literal)) : AStack :=
  values.map fun (tag, literal) => .literal tag literal

/-- What a primitive may do to the values on the stack: replace data on top by
data, or do so above one `World`, whose state may change and whose tag may
not. Everything below is the same `rest`. It does not name the primitive, so
it is the contract of every primitive of every registry; which data it leaves
is the `delta` field of `PrimitiveTagContract`. -/
inductive PrimitiveStackContract : AStack → AStack → Prop where
  | data (arguments results : List (Tag × Literal)) (rest : AStack) :
      PrimitiveStackContract (taggedLiterals arguments ++ rest) (taggedLiterals results ++ rest)
  | io (arguments results : List (Tag × Literal)) (tag : Tag)
      (before after : Firth.World.State) (rest : AStack) :
      PrimitiveStackContract (taggedLiterals arguments ++ .world tag before :: rest)
        (taggedLiterals results ++ .world tag after :: rest)

structure PrimitiveTagContract
    (policy : PrimitiveOwnershipPolicy) (gamma : Gamma) (name : Prim)
    (input output : AStack) (residue : AProgram)
    (specification : PrimitiveSpec) (plainInput plainOutput : Stack)
    (rowTail retained consumed produced : Ownerships)
    (nextTag nextTag' : Tag) : Prop where
  name_resolves : gamma.primitive name = some specification
  input_erases : input.map eraseValue = plainInput
  delta : specification.delta plainInput = some plainOutput
  output_erases : output.map eraseValue = plainOutput
  input_partition : ∀ tag, tag ∈ taggedLinearTagsValueList input ↔
    tag ∈ retained ∨ tag ∈ consumed
  output_partition : ∀ tag, tag ∈ taggedLinearTagsValueList output ↔
    tag ∈ retained ∨ tag ∈ produced
  retained_nodup : retained.Nodup
  consumed_nodup : consumed.Nodup
  produced_nodup : produced.Nodup
  retained_exact : ∀ tag, tag ∈ retained ↔
    tag ∈ taggedLinearTagsValueList input ∧ tag ∈ taggedLinearTagsValueList output
  consumed_exact : ∀ tag, tag ∈ consumed ↔
    tag ∈ taggedLinearTagsValueList input ∧ tag ∉ taggedLinearTagsValueList output
  produced_exact : ∀ tag, tag ∈ produced ↔
    tag ∈ taggedLinearTagsValueList output ∧ tag ∉ taggedLinearTagsValueList input
  retained_unchanged : retained =
    (taggedLinearTagsValueList input).filter
      (fun tag => ownershipContains (taggedLinearTagsValueList output) tag)
  consumed_absent : ∀ tag, tag ∈ consumed →
    tag ∉ taggedLinearTagsValueList output ∧ tag ∉ taggedLinearTagsProgram residue
  produced_fresh : ∀ tag, tag ∈ produced → nextTag ≤ tag ∧ tag < nextTag'
  output_residue_nodup :
    (taggedLinearTagsValueList output ++ taggedLinearTagsProgram residue).Nodup
  frontier_monotone : nextTag ≤ nextTag'
  row_tail_retained : ∀ tag, tag ∈ rowTail → tag ∈ retained
  stack_contract : PrimitiveStackContract input output
  authorised : policy.authorised name consumed produced

/- A dictionary body is annotated at the frontier at which the word is
unfolded.  It is not a globally tagged cache: each word step receives a fresh
annotation of the plain body and an advanced frontier. -/
def DictionaryTagContract (dictionary : Dictionary) : Prop :=
  ∀ name entry body frontier frontier',
    dictionary name = some entry →
    eraseProgram body = entry.body →
    (∀ tag, tag ∈ taggedLinearTagsProgram body → tag < frontier') →
    frontier ≤ frontier'

def aQuotationSource (stack : AStack) (body rest : AProgram) (nextTag : Tag) : AConfig :=
  { stack := stack, program := .cons (.quotation body) rest, nextTag := nextTag }

def aQuotationTarget (stack : AStack) (body rest : AProgram) (nextTag : Tag) : AConfig :=
  { stack := .quotation nextTag body (programUsage (eraseProgram body)) :: stack, program := rest,
    nextTag := nextTag + 1 }

def WordAnnotation (plain : Program) (body : AProgram) (frontier frontier' : Tag) : Prop :=
  eraseProgram body = plain ∧ frontier ≤ frontier' ∧
    (∀ tag, tag ∈ taggedLinearTagsProgram body → frontier ≤ tag ∧ tag < frontier') ∧
    (taggedLinearTagsProgram body).Nodup

inductive InstrumentedStep (policy : PrimitiveOwnershipPolicy) (gamma : Gamma)
    (dictionary : Dictionary) (costs : CostTable) :
    AConfig → AConfig → Prop where
  | lit {config : AConfig} {literal : Literal} {rest : AProgram}
      (h : (gamma.literalType literal).isSome)
      (nextTag : Tag) :
      InstrumentedStep policy gamma dictionary costs
        { stack := config.stack, program := (.cons (.lit literal) rest), nextTag := nextTag }
        { stack := (.literal nextTag literal :: config.stack), program := rest,
          nextTag := nextTag + 1 }
  | push {value : AValue} {stack : AStack} {rest : AProgram} {nextTag : Tag} :
      InstrumentedStep policy gamma dictionary costs
        { stack := stack, program := (.cons (.push value) rest), nextTag := nextTag }
        { stack := value :: stack, program := rest, nextTag := nextTag }
  | quotation {body : AProgram} {stack : AStack} {rest : AProgram} {nextTag : Tag}
      : InstrumentedStep policy gamma dictionary costs
          (aQuotationSource stack body rest nextTag)
          (aQuotationTarget stack body rest nextTag)
  | dup {value : AValue} {tail : AStack} {rest : AProgram} {nextTag : Tag}
      (h : taggedLinearTagsValue value = []) :
      InstrumentedStep policy gamma dictionary costs
        { stack := value :: tail, program := .cons .dup rest, nextTag := nextTag }
        { stack := value :: value :: tail, program := rest, nextTag := nextTag }
  | drop {value : AValue} {tail : AStack} {rest : AProgram} {nextTag : Tag}
      (h : taggedLinearTagsValue value = []) :
      InstrumentedStep policy gamma dictionary costs
        { stack := value :: tail, program := .cons .drop rest, nextTag := nextTag }
        { stack := tail, program := rest, nextTag := nextTag }
  | swap {first second : AValue} {tail : AStack} {rest : AProgram} {nextTag : Tag} :
      InstrumentedStep policy gamma dictionary costs
        { stack := second :: first :: tail, program := .cons .swap rest, nextTag := nextTag }
        { stack := first :: second :: tail, program := rest, nextTag := nextTag }
  | pick {above : AStack} {value : AValue} {tail : AStack} {rest : AProgram} {nextTag : Tag}
      (h : taggedLinearTagsValue value = []) :
      InstrumentedStep policy gamma dictionary costs
        { stack := above ++ value :: tail, program := .cons (.pick above.length) rest,
          nextTag := nextTag }
        { stack := value :: (above ++ value :: tail), program := rest, nextTag := nextTag }
  | roll {above : AStack} {value : AValue} {tail : AStack} {rest : AProgram} {nextTag : Tag} :
      InstrumentedStep policy gamma dictionary costs
        { stack := above ++ value :: tail, program := .cons (.roll above.length) rest,
          nextTag := nextTag }
        { stack := value :: (above ++ tail), program := rest, nextTag := nextTag }
  | call {body : AProgram} {tail : AStack} {rest : AProgram} {usage : Usage}
      {tag nextTag : Tag} :
      InstrumentedStep policy gamma dictionary costs
        { stack := .quotation tag body usage :: tail, program := .cons .call rest,
          nextTag := nextTag }
        { stack := tail, program := AProgram.append body rest, nextTag := nextTag }
  | dip {body : AProgram} {value : AValue} {tail : AStack} {rest : AProgram}
      {usage : Usage} {tag nextTag : Tag} :
      InstrumentedStep policy gamma dictionary costs
        { stack := .quotation tag body usage :: value :: tail,
          program := .cons .dip rest, nextTag := nextTag }
        { stack := tail, program := AProgram.append body (.cons (.push value) rest), nextTag := nextTag }
  | compose {first second : AProgram} {usage₁ usage₂ : Usage} {tail : AStack}
      {rest : AProgram} {tag₁ tag₂ nextTag : Tag} :
      InstrumentedStep policy gamma dictionary costs
        { stack := .quotation tag₂ second usage₂ :: .quotation tag₁ first usage₁ :: tail,
          program := .cons .compose rest, nextTag := nextTag }
        { stack := .quotation nextTag (AProgram.append first second)
            (if usage₁ == .linear || usage₂ == .linear then .linear else .many) :: tail,
          program := rest, nextTag := nextTag + 1 }
  | quote {value : AValue} {tail : AStack} {rest : AProgram} {nextTag : Tag} :
      InstrumentedStep policy gamma dictionary costs
        { stack := value :: tail, program := .cons .quote rest, nextTag := nextTag }
        { stack := .quotation nextTag (.cons (.push value) .empty) (quotationUsage (eraseValue value)) :: tail,
          program := rest, nextTag := nextTag + 1 }
  | ifThenElse {condition : Bool} {trueBranch falseBranch : AProgram} {tail : AStack}
      {rest : AProgram} {falseTag trueTag conditionTag nextTag : Tag}
      (trueOwnershipEmpty : taggedLinearTagsProgram trueBranch = [])
      (falseOwnershipEmpty : taggedLinearTagsProgram falseBranch = []) :
      InstrumentedStep policy gamma dictionary costs
        { stack := .quotation falseTag falseBranch .many :: .quotation trueTag trueBranch .many ::
            .literal conditionTag (.bool condition) :: tail,
          program := .cons .ifThenElse rest, nextTag := nextTag }
        { stack := tail, program := AProgram.append (if condition then trueBranch else falseBranch) rest,
          nextTag := nextTag }
  | word {name : String} {body : AProgram} {stack : AStack} {rest : AProgram}
      {nextTag nextTag' : Tag}
      (h : ∃ entry, dictionary name = some entry ∧ WordAnnotation entry.body body nextTag nextTag') :
      InstrumentedStep policy gamma dictionary costs
        { stack := stack, program := .cons (.word name) rest, nextTag := nextTag }
        { stack := stack, program := AProgram.append body rest, nextTag := nextTag' }
  | prim {primitive : Prim} {input output : AStack} {rest : AProgram}
      {specification : PrimitiveSpec} {plainInput plainOutput : Stack}
      {rowTail retained consumed produced : Ownerships}
      {nextTag nextTag' : Tag}
      (h : ∃ specification plainInput plainOutput rowTail retained consumed produced,
        PrimitiveTagContract policy gamma primitive input output rest
          specification plainInput plainOutput rowTail retained consumed produced
          nextTag nextTag') :
      InstrumentedStep policy gamma dictionary costs
        { stack := input, program := .cons (.prim primitive) rest, nextTag := nextTag }
        { stack := output, program := rest, nextTag := nextTag' }

def FrontierInvariant (config : AConfig) : Prop :=
  ∀ tag, tag ∈ taggedLinearTags config → tag < config.nextTag

theorem frontier_succ {tag frontier : Tag}
    (h : tag = frontier ∨ tag < frontier) : tag < frontier + 1 := by
  rcases h with rfl | h
  · exact Nat.lt_succ_self _
  · exact Nat.lt_succ_of_lt h

theorem instrumented_frontier_preserved
    (before after : AConfig) (hbefore : FrontierInvariant before)
    (hstep : InstrumentedStep policy gamma dictionary costs before after) :
    FrontierInvariant after := by
  cases hstep with
  | lit h nextTag =>
      intro tag htag
      have hold := hbefore tag (by simpa [taggedLinearTags,
          taggedLinearTagsProgram, taggedLinearTagsAtom, taggedLinearTagsValue] using htag)
      exact Nat.lt_succ_of_lt hold
  | push =>
      intro tag htag
      exact hbefore tag (by simpa [taggedLinearTags, taggedLinearTagsProgram,
        taggedLinearTagsAtom, taggedLinearTagsValue, or_comm, or_left_comm,
        or_assoc] using htag)
  | quotation =>
      rename_i body stack rest nextTag
      intro tag htag
      by_cases hlinear : programUsage (eraseProgram body) == Usage.linear
      · simp [aQuotationTarget, taggedLinearTags, taggedLinearTagsValue, hlinear] at htag
        rcases htag with hfresh | hrest
        · have : tag = nextTag := by simpa using hfresh
          subst tag
          exact Nat.lt_succ_self _
        · exact Nat.lt_succ_of_lt (hbefore tag (by simpa [aQuotationSource,
            taggedLinearTags, taggedLinearTagsProgram, taggedLinearTagsAtom,
            taggedLinearTagsValue, hlinear, or_comm, or_left_comm, or_assoc] using hrest))
      · simp [aQuotationTarget, taggedLinearTags, taggedLinearTagsValue, hlinear] at htag
        exact Nat.lt_succ_of_lt (hbefore tag (by simpa [aQuotationSource,
          taggedLinearTags, taggedLinearTagsProgram, taggedLinearTagsAtom,
          taggedLinearTagsValue, hlinear, or_comm, or_left_comm, or_assoc] using htag))
  | dup h =>
      intro tag htag
      exact hbefore tag (by simpa [taggedLinearTags, taggedLinearTagsProgram,
        taggedLinearTagsAtom, taggedLinearTagsValue, h, or_comm, or_left_comm,
        or_assoc] using htag)
  | drop h =>
      intro tag htag
      exact hbefore tag (by simpa [taggedLinearTags, taggedLinearTagsProgram,
        taggedLinearTagsAtom, taggedLinearTagsValue, h, or_comm, or_left_comm,
        or_assoc] using htag)
  | swap =>
      intro tag htag
      exact hbefore tag (by simpa [taggedLinearTags, taggedLinearTagsProgram,
        taggedLinearTagsAtom, taggedLinearTagsValue, or_comm, or_left_comm,
        or_assoc] using htag)
  | pick h =>
      rename_i above value tail rest nextTag
      intro tag htag
      apply hbefore tag
      simp only [taggedLinearTags, List.mem_append, taggedLinearTagsValue_mem_foldr_iff,
        List.mem_cons, taggedLinearTagsProgram, taggedLinearTagsAtom, List.nil_append] at htag ⊢
      rcases htag with ⟨value', hvalue', htag'⟩ | hprog
      · rcases hvalue' with rfl | hvalue'
        · exact Or.inl ⟨value', Or.inr (Or.inl rfl), htag'⟩
        · exact Or.inl ⟨value', hvalue', htag'⟩
      · exact Or.inr hprog
  | roll =>
      rename_i above value tail rest nextTag
      intro tag htag
      apply hbefore tag
      simp only [taggedLinearTags, List.mem_append, taggedLinearTagsValue_mem_foldr_iff,
        List.mem_cons, taggedLinearTagsProgram, taggedLinearTagsAtom, List.nil_append] at htag ⊢
      rcases htag with ⟨value', hvalue', htag'⟩ | hprog
      · refine Or.inl ⟨value', ?_, htag'⟩
        rcases hvalue' with rfl | hvalue' | hvalue'
        · exact Or.inr (Or.inl rfl)
        · exact Or.inl hvalue'
        · exact Or.inr (Or.inr hvalue')
      · exact Or.inr hprog
  | call =>
      rename_i body tail rest usage tag nextTag
      intro tag htag
      simp [taggedLinearTags] at htag
      apply hbefore tag
      rcases htag with htail | hprog
      · simp [taggedLinearTags, taggedLinearTagsProgram, taggedLinearTagsAtom,
          taggedLinearTagsValue, htail, or_comm, or_left_comm, or_assoc]
      · rw [taggedLinearTagsProgram_append] at hprog
        rcases List.mem_append.mp hprog with hbody | hrest
        · simp [taggedLinearTags, taggedLinearTagsProgram, taggedLinearTagsAtom,
            taggedLinearTagsValue, hbody, or_comm, or_left_comm, or_assoc]
        · simp [taggedLinearTags, taggedLinearTagsProgram, taggedLinearTagsAtom,
            taggedLinearTagsValue, hrest, or_comm, or_left_comm, or_assoc]
  | dip =>
      rename_i body value tail rest usage tag nextTag
      intro tag htag
      simp [taggedLinearTags] at htag
      apply hbefore tag
      rcases htag with htail | hprog
      · simp [taggedLinearTags, taggedLinearTagsProgram, taggedLinearTagsAtom,
          taggedLinearTagsValue, htail, or_comm, or_left_comm, or_assoc]
      · rw [taggedLinearTagsProgram_append] at hprog
        rcases List.mem_append.mp hprog with hbody | hrest
        · simp [taggedLinearTags, taggedLinearTagsProgram, taggedLinearTagsAtom,
            taggedLinearTagsValue, hbody, or_comm, or_left_comm, or_assoc]
        · change tag ∈ taggedLinearTagsValue value ++ taggedLinearTagsProgram rest at hrest
          rcases List.mem_append.mp hrest with hvalue | hrest
          · simp [taggedLinearTags, taggedLinearTagsProgram, taggedLinearTagsAtom,
              taggedLinearTagsValue, hvalue, or_comm, or_left_comm, or_assoc]
          · simp [taggedLinearTags, taggedLinearTagsProgram, taggedLinearTagsAtom,
              taggedLinearTagsValue, hrest, or_comm, or_left_comm, or_assoc]
  | compose =>
      rename_i first second usage₁ usage₂ tail rest tag₁ tag₂ nextTag
      intro tag htag
      simp only [taggedLinearTags, List.mem_append] at htag
      rcases htag with hstack | hprog
      · simp only [List.foldr, taggedLinearTagsValue, taggedLinearTagsProgram,
          taggedLinearTagsAtom, taggedLinearTagsProgram_append, List.mem_append,
          List.mem_cons] at hstack
        rcases hstack with h123 | htail
        · rcases h123 with hfresh | hbody | hbody
          · by_cases hlinear : ((if (usage₁ == Usage.linear) = true ∨
              (usage₂ == Usage.linear) = true then Usage.linear else Usage.many) ==
              Usage.linear) = true
            · simp [hlinear] at hfresh
              rcases hfresh with ⟨_, rfl⟩
              exact Nat.lt_succ_self _
            · simp [hlinear] at hfresh
          · apply Nat.lt_succ_of_lt
            apply hbefore tag
            simp only [taggedLinearTags, List.mem_append, List.foldr,
              taggedLinearTagsValue, taggedLinearTagsProgram, taggedLinearTagsAtom,
              List.mem_cons]
            exact Or.inl (Or.inr (Or.inl (Or.inr hbody)))
          · apply Nat.lt_succ_of_lt
            apply hbefore tag
            simp only [taggedLinearTags, List.mem_append, List.foldr,
              taggedLinearTagsValue, taggedLinearTagsProgram, taggedLinearTagsAtom,
              List.mem_cons]
            exact Or.inl (Or.inl (Or.inr hbody))
        · apply Nat.lt_succ_of_lt
          apply hbefore tag
          simp only [taggedLinearTags, List.mem_append, List.foldr,
            taggedLinearTagsValue, taggedLinearTagsProgram, taggedLinearTagsAtom,
            List.mem_cons]
          exact Or.inl (Or.inr (Or.inr htail))
      · apply Nat.lt_succ_of_lt
        apply hbefore tag
        simp only [taggedLinearTags, List.mem_append, taggedLinearTagsProgram,
          taggedLinearTagsProgram_append, List.mem_cons, List.foldr]
        exact Or.inr (Or.inr hprog)
  | quote =>
      rename_i value tail rest nextTag
      intro tag htag
      by_cases hlinear : quotationUsage (eraseValue value) == .linear
      · simp [taggedLinearTags, taggedLinearTagsValue, hlinear] at htag
        rcases htag with hfresh | hold
        · have : tag = nextTag := by simpa using hfresh
          subst tag
          exact Nat.lt_succ_self _
        · exact Nat.lt_succ_of_lt (hbefore tag (by simpa [taggedLinearTags,
          taggedLinearTagsProgram, taggedLinearTagsAtom, taggedLinearTagsValue,
          hlinear] using hold))
      · simp [taggedLinearTags, taggedLinearTagsValue, hlinear] at htag
        exact Nat.lt_succ_of_lt (hbefore tag (by simpa [taggedLinearTags,
          taggedLinearTagsProgram, taggedLinearTagsAtom, taggedLinearTagsValue,
          hlinear] using htag))
  | ifThenElse =>
      rename_i condition trueBranch falseBranch tail rest falseTag trueTag conditionTag nextTag
        htrueEmpty hfalseEmpty
      intro tag htag
      cases condition <;> apply hbefore tag <;>
        simp only [taggedLinearTags, taggedLinearTagsProgram_append, AProgram.append,
          List.mem_append, List.foldr, taggedLinearTagsProgram, taggedLinearTagsAtom,
          taggedLinearTagsValue, List.mem_cons, Bool.false_eq_true] at htag ⊢
      · rcases htag with htail | hbranch | hrest
        · exact Or.inl (Or.inr (Or.inr (Or.inr htail)))
        · exact Or.inl (Or.inl (Or.inr hbranch))
        · exact Or.inr (Or.inr hrest)
      · rcases htag with htail | hbranch | hrest
        · exact Or.inl (Or.inr (Or.inr (Or.inr htail)))
        · exact Or.inl (Or.inr (Or.inl (Or.inr hbranch)))
        · exact Or.inr (Or.inr hrest)
  | word h =>
      rcases h with ⟨entry, hname, hannotation⟩
      rcases hannotation with ⟨hbody, hadvance, htags, hnd⟩
      intro tag htag
      simp only [taggedLinearTags, List.mem_append] at htag
      rcases htag with hstack | hprog
      · exact Nat.lt_of_lt_of_le (hbefore tag (by
          simp only [taggedLinearTags, List.mem_append]
          exact Or.inl hstack)) hadvance
      · simp only [taggedLinearTagsProgram_append, List.mem_append] at hprog
        rcases hprog with hbody' | hrest
        · exact (htags tag hbody').2
        · exact Nat.lt_of_lt_of_le (hbefore tag (by
            simp [taggedLinearTags, taggedLinearTagsProgram, hrest])) hadvance
  | @prim primitive input output rest specification plainInput plainOutput rowTail retained consumed produced nextTag nextTag' h =>
      rcases h with ⟨specification, plainInput, plainOutput, rowTail, retained,
        consumed, produced, h⟩
      have hnext := h.frontier_monotone
      have hupper : ∀ tag, tag ∈ taggedLinearTagsValueList output → tag < nextTag' := by
        intro tag htag
        rcases (h.output_partition tag).mp htag with hretained | hproduced
        · apply Nat.lt_of_lt_of_le (hbefore tag ?_) hnext
          simp only [taggedLinearTags, List.mem_append]
          exact Or.inl (by
            simpa only [taggedLinearTagsValueList_eq_foldr] using
              (h.input_partition tag).mpr (Or.inl hretained))
        · exact (h.produced_fresh tag hproduced).2
      intro tag htag
      simp only [taggedLinearTags, List.mem_append] at htag
      rcases htag with houtput | hrest
      · exact hupper tag (by
          rw [taggedLinearTagsValueList_eq_foldr]
          exact houtput)
      · exact Nat.lt_of_lt_of_le
          (hbefore tag (by simp [taggedLinearTags, taggedLinearTagsProgram, hrest])) hnext

theorem instrumented_step_erases_lit
    {config : AConfig} {literal : Literal} {rest : AProgram}
    (h : (gamma.literalType literal).isSome) (nextTag : Tag) :
    HasSuccessor gamma dictionary costs
      (eraseAConfig ⟨config.stack, .cons (.lit literal) rest, nextTag⟩)
      (eraseAConfig ⟨.literal nextTag literal :: config.stack, rest,
        nextTag + 1⟩) := by
  refine ⟨costs.atom (.lit literal), ?_⟩
  simp only [step, h, eraseAConfig, eraseValue, eraseAtom, eraseProgram, List.map]
  rfl

theorem instrumented_step_erases_push
    {value : AValue} {stack : AStack} {rest : AProgram} {nextTag : Tag} :
    HasSuccessor gamma dictionary costs
      (eraseAConfig ⟨stack, .cons (.push value) rest, nextTag⟩)
      (eraseAConfig ⟨value :: stack, rest, nextTag⟩) := by
  refine ⟨0, ?_⟩
  rfl

theorem instrumented_step_erases_quotation
    {body : AProgram} {stack : AStack} {rest : AProgram} {nextTag : Tag} :
    HasSuccessor gamma dictionary costs
      (eraseAConfig (aQuotationSource stack body rest nextTag))
      (eraseAConfig (aQuotationTarget stack body rest nextTag)) := by
  refine ⟨costs.atom (.quotation (eraseProgram body)), ?_⟩
  rfl

theorem instrumented_step_erases_dup
    {value : AValue} {tail : AStack} {rest : AProgram} {nextTag : Tag}
    (h : taggedLinearTagsValue value = []) :
    HasSuccessor gamma dictionary costs
      (eraseAConfig ⟨value :: tail, .cons .dup rest, nextTag⟩)
      (eraseAConfig ⟨value :: value :: tail, rest, nextTag⟩) := by
  refine ⟨costs.atom .dup, ?_⟩
  rfl

theorem instrumented_step_erases_drop
    {value : AValue} {tail : AStack} {rest : AProgram} {nextTag : Tag}
    (h : taggedLinearTagsValue value = []) :
    HasSuccessor gamma dictionary costs
      (eraseAConfig ⟨value :: tail, .cons .drop rest, nextTag⟩)
      (eraseAConfig ⟨tail, rest, nextTag⟩) := by
  refine ⟨costs.atom .drop, ?_⟩
  rfl

theorem instrumented_step_erases_swap
    {first second : AValue} {tail : AStack} {rest : AProgram} {nextTag : Tag} :
    HasSuccessor gamma dictionary costs
      (eraseAConfig ⟨second :: first :: tail, .cons .swap rest, nextTag⟩)
      (eraseAConfig ⟨first :: second :: tail, rest, nextTag⟩) := by
  refine ⟨costs.atom .swap, ?_⟩
  rfl

theorem erased_getElem_middle (above : AStack) (value : AValue) (tail : AStack) :
    ((above ++ value :: tail).map eraseValue)[above.length]? = some (eraseValue value) := by
  induction above with
  | nil => rfl
  | cons head above ih => simpa using ih

theorem erased_rollOut_middle (above : AStack) (value : AValue) (tail : AStack) :
    rollOut ((above ++ value :: tail).map eraseValue) above.length =
      some (eraseValue value, (above ++ tail).map eraseValue) := by
  induction above with
  | nil => rfl
  | cons head above ih =>
      simp only [List.cons_append, List.map_cons, List.length_cons, rollOut, ih]
      rfl

theorem instrumented_step_erases_pick
    {above : AStack} {value : AValue} {tail : AStack} {rest : AProgram} {nextTag : Tag} :
    HasSuccessor gamma dictionary costs
      (eraseAConfig ⟨above ++ value :: tail, .cons (.pick above.length) rest, nextTag⟩)
      (eraseAConfig ⟨value :: (above ++ value :: tail), rest, nextTag⟩) := by
  refine ⟨costs.atom (.pick above.length), ?_⟩
  simp only [step, eraseAConfig, eraseAtom, eraseProgram, erased_getElem_middle, List.map_cons]

theorem instrumented_step_erases_roll
    {above : AStack} {value : AValue} {tail : AStack} {rest : AProgram} {nextTag : Tag} :
    HasSuccessor gamma dictionary costs
      (eraseAConfig ⟨above ++ value :: tail, .cons (.roll above.length) rest, nextTag⟩)
      (eraseAConfig ⟨value :: (above ++ tail), rest, nextTag⟩) := by
  refine ⟨costs.atom (.roll above.length), ?_⟩
  simp only [step, eraseAConfig, eraseAtom, eraseProgram, erased_rollOut_middle, List.map_cons]

theorem instrumented_step_erases_call
    {body : AProgram} {tail : AStack} {rest : AProgram}
    {usage : Usage} {tag nextTag : Tag} :
    HasSuccessor gamma dictionary costs
      (eraseAConfig ⟨.quotation tag body usage :: tail, .cons .call rest, nextTag⟩)
      (eraseAConfig ⟨tail, AProgram.append body rest, nextTag⟩) := by
  refine ⟨costs.atom .call, ?_⟩
  simp only [step, eraseAConfig, eraseValue, eraseAtom, eraseProgram,
    eraseProgram_append, List.map]

theorem instrumented_step_erases_dip
    {body : AProgram} {value : AValue} {tail : AStack} {rest : AProgram}
    {usage : Usage} {tag nextTag : Tag} :
    HasSuccessor gamma dictionary costs
      (eraseAConfig ⟨.quotation tag body usage :: value :: tail, .cons .dip rest, nextTag⟩)
      (eraseAConfig ⟨tail, AProgram.append body (.cons (.push value) rest), nextTag⟩) := by
  refine ⟨costs.atom .dip, ?_⟩
  simp only [step, eraseAConfig, eraseValue, eraseAtom, eraseProgram,
    eraseProgram_append, List.map]

theorem instrumented_step_erases_compose
    {first second : AProgram} {usage₁ usage₂ : Usage} {tail : AStack}
    {rest : AProgram} {tag₁ tag₂ nextTag : Tag} :
    HasSuccessor gamma dictionary costs
      (eraseAConfig ⟨.quotation tag₂ second usage₂ :: .quotation tag₁ first usage₁ :: tail,
        .cons .compose rest, nextTag⟩)
      (eraseAConfig ⟨.quotation nextTag (AProgram.append first second)
          (if usage₁ == .linear || usage₂ == .linear then .linear else .many) :: tail,
        rest, nextTag + 1⟩) := by
  refine ⟨costs.atom .compose, ?_⟩
  cases usage₁ <;> cases usage₂ <;>
    simp only [step, eraseAConfig, eraseValue, eraseAtom, eraseProgram,
      eraseProgram_append, List.map, Bool.false_eq_true, if_true, if_false]

theorem instrumented_step_erases_quote
    {value : AValue} {tail : AStack} {rest : AProgram} {nextTag : Tag} :
    HasSuccessor gamma dictionary costs
      (eraseAConfig ⟨value :: tail, .cons .quote rest, nextTag⟩)
      (eraseAConfig ⟨.quotation nextTag (.cons (.push value) .empty)
          (quotationUsage (eraseValue value)) :: tail, rest, nextTag + 1⟩) := by
  refine ⟨costs.atom .quote, ?_⟩
  rfl

theorem instrumented_step_erases_ifThenElse
    {condition : Bool} {trueBranch falseBranch : AProgram} {tail : AStack}
    {rest : AProgram} {falseTag trueTag conditionTag nextTag : Tag} :
    HasSuccessor gamma dictionary costs
      (eraseAConfig ⟨.quotation falseTag falseBranch .many ::
          .quotation trueTag trueBranch .many :: .literal conditionTag (.bool condition) :: tail,
        .cons .ifThenElse rest, nextTag⟩)
      (eraseAConfig ⟨tail, AProgram.append (if condition then trueBranch else falseBranch) rest,
        nextTag⟩) := by
  cases condition
  · refine ⟨costs.atom .ifThenElse, ?_⟩
    simp only [step, eraseAConfig, eraseValue, eraseAtom, eraseProgram, eraseProgram_append,
      eraseProgram_if, List.map, Bool.false_eq_true, if_false, if_true]
  · refine ⟨costs.atom .ifThenElse, ?_⟩
    simp only [step, eraseAConfig, eraseValue, eraseAtom, eraseProgram, eraseProgram_append,
      eraseProgram_if, List.map, Bool.false_eq_true, if_false, if_true]

theorem instrumented_step_erases_word
    {name : String} {body : AProgram} {stack : AStack} {rest : AProgram}
    {nextTag : Tag}
    {nextTag' : Tag}
    (h : ∃ entry, dictionary name = some entry ∧ WordAnnotation entry.body body nextTag nextTag') :
    HasSuccessor gamma dictionary costs
      (eraseAConfig ⟨stack, .cons (.word name) rest, nextTag⟩)
      (eraseAConfig ⟨stack, AProgram.append body rest, nextTag'⟩) := by
  rcases h with ⟨entry, hdict, ⟨herase, hadvance, hfront, hnd⟩⟩
  refine ⟨costs.unfold, ?_⟩
  simp only [step, eraseAConfig, eraseValue, eraseAtom, eraseProgram,
    hdict, herase, eraseProgram_append]

theorem instrumented_step_erases_prim
    {primitive : Prim} {input output : AStack} {rest : AProgram}
    {nextTag nextTag' : Tag}
    (h : ∃ specification plainInput plainOutput rowTail retained consumed produced,
      PrimitiveTagContract policy gamma primitive input output rest
        specification plainInput plainOutput rowTail retained consumed produced
        nextTag nextTag') :
    HasSuccessor gamma dictionary costs
      (eraseAConfig ⟨input, .cons (.prim primitive) rest, nextTag⟩)
      (eraseAConfig ⟨output, rest, nextTag'⟩) := by
  rcases h with ⟨specification, plainInput, plainOutput, rowTail, retained, consumed,
    produced, h⟩
  refine ⟨costs.primitive primitive, ?_⟩
  simp only [step, eraseAConfig, eraseValue, eraseAtom, eraseProgram,
    h.name_resolves, h.input_erases, h.delta, h.output_erases]

theorem instrumented_step_erases
    (hstep : InstrumentedStep policy gamma dictionary costs before after) :
    HasSuccessor gamma dictionary costs (eraseAConfig before) (eraseAConfig after) := by
  cases hstep with
  | lit h nextTag => exact instrumented_step_erases_lit h nextTag
  | push => exact instrumented_step_erases_push
  | quotation => exact instrumented_step_erases_quotation
  | dup h => exact instrumented_step_erases_dup h
  | drop h => exact instrumented_step_erases_drop h
  | swap => exact instrumented_step_erases_swap
  | pick _ => exact instrumented_step_erases_pick
  | roll => exact instrumented_step_erases_roll
  | call => exact instrumented_step_erases_call
  | dip => exact instrumented_step_erases_dip
  | compose => exact instrumented_step_erases_compose
  | quote => exact instrumented_step_erases_quote
  | ifThenElse => exact instrumented_step_erases_ifThenElse
  | word h => exact instrumented_step_erases_word h
  | prim h =>
      simpa using (instrumented_step_erases_prim (gamma := gamma)
        (dictionary := dictionary) (costs := costs) h)

def InstrumentedTrace (policy : PrimitiveOwnershipPolicy) (gamma : Gamma)
    (dictionary : Dictionary) (costs : CostTable) :
    AConfig → List AConfig → Prop
  | start, [] => True
  | start, next :: rest =>
        InstrumentedStep policy gamma dictionary costs start next ∧
        InstrumentedTrace policy gamma dictionary costs next rest

/-! The adjacent invariant is a property of a transition, not a field copied
from an accounting record.  In particular, all event lists below are computed
from the two configurations. -/
def StepOwnership (before after : AConfig)
    (hstep : InstrumentedStep policy gamma dictionary costs before after) : Prop :=
  (afterTags before after).Nodup ∧
    (∀ tag, tag ∈ consumed before after → tag ∉ afterTags before after) ∧
    (∀ tag, tag ∈ produced before after → tag ∉ beforeTags before after) ∧
    (∀ tag, tag ∈ produced before after →
      before.nextTag ≤ tag ∧ tag < after.nextTag) ∧
    before.nextTag ≤ after.nextTag

def InstrumentedWellFormedAt (config : AConfig) : Prop :=
  (taggedLinearTags config).Nodup ∧ FrontierInvariant config

theorem step_ownership_from_events
    {before after : AConfig}
    {hstep : InstrumentedStep policy gamma dictionary costs before after}
    (hafter : (afterTags before after).Nodup)
    (hproduced : ∀ tag, tag ∈ produced before after →
      before.nextTag ≤ tag ∧ tag < after.nextTag)
    (hfrontier : before.nextTag ≤ after.nextTag) :
    StepOwnership before after hstep := by
  refine ⟨hafter, ?_, ?_, hproduced, hfrontier⟩
  intro tag htag hafterTag
  have hfiltered := mem_filter_bool_iff.mp htag
  have hcontains : ownershipContains (afterTags before after) tag = true :=
    ownershipContains_eq_true_iff_mem.mpr hafterTag
  have hnot : ownershipContains (afterTags before after) tag ≠ true := by
    intro htrue
    have hfalse := ownershipAbsent_of_true htrue
    exact Bool.noConfusion (hfiltered.2.symm.trans hfalse)
  exact (hnot hcontains).elim
  intro tag htag hbeforeTag
  have hfiltered := mem_filter_bool_iff.mp htag
  have hcontains : ownershipContains (beforeTags before after) tag = true :=
    ownershipContains_eq_true_iff_mem.mpr hbeforeTag
  have hnot : ownershipContains (beforeTags before after) tag ≠ true := by
    intro htrue
    have hfalse := ownershipAbsent_of_true htrue
    cases hfiltered.2.symm.trans hfalse
  exact (hnot hcontains).elim

theorem perm_mem_constructive {left right : Ownerships}
    (h : left.Perm right) {tag : OwnershipId} :
    tag ∈ left ↔ tag ∈ right := by
  induction h with
  | nil => simp
  | cons ownership hperm ih =>
      simp only [List.mem_cons]
      exact or_congr (by rfl) ih
  | swap first second tail =>
      simp only [List.mem_cons]
      constructor
      · intro hmem
        rcases hmem with rfl | hmem
        · exact Or.inr (Or.inl rfl)
        · rcases hmem with rfl | hmem
          · exact Or.inl rfl
          · exact Or.inr (Or.inr hmem)
      · intro hmem
        rcases hmem with rfl | hmem
        · exact Or.inr (Or.inl rfl)
        · rcases hmem with rfl | hmem
          · exact Or.inl rfl
          · exact Or.inr (Or.inr hmem)
  | trans hleft hright ihleft ihright =>
      exact ihleft.trans ihright

theorem perm_nodup_constructive {left right : Ownerships}
    (h : left.Perm right) : left.Nodup ↔ right.Nodup := by
  induction h with
  | nil => simp
  | cons ownership hperm ih =>
      constructor
      · intro hnd
        apply List.nodup_cons.mpr
        refine ⟨?_, ih.mp (List.nodup_cons.mp hnd).2⟩
        intro hmem
        exact (List.nodup_cons.mp hnd).1 (perm_mem_constructive hperm |>.mpr hmem)
      · intro hnd
        apply List.nodup_cons.mpr
        refine ⟨?_, ih.mpr (List.nodup_cons.mp hnd).2⟩
        intro hmem
        exact (List.nodup_cons.mp hnd).1 (perm_mem_constructive hperm |>.mp hmem)
  | swap first second tail =>
      constructor
      · intro hnd
        rcases List.nodup_cons.mp hnd with ⟨hfirst, hrest⟩
        rcases List.nodup_cons.mp hrest with ⟨hsecond, htail⟩
        apply List.nodup_cons.mpr
        refine ⟨?_, ?_⟩
        · intro hmem
          rcases List.mem_cons.mp hmem with heq | hmem
          · exact hfirst (by simpa [heq] using List.mem_cons_self)
          · exact hsecond hmem
        · apply List.nodup_cons.mpr
          refine ⟨?_, htail⟩
          intro hmem
          exact hfirst (List.mem_cons_of_mem _ hmem)
      · intro hnd
        rcases List.nodup_cons.mp hnd with ⟨hfirst, hrest⟩
        rcases List.nodup_cons.mp hrest with ⟨hsecond, htail⟩
        apply List.nodup_cons.mpr
        refine ⟨?_, ?_⟩
        · intro hmem
          rcases List.mem_cons.mp hmem with heq | hmem
          · exact hfirst (by simpa [heq] using List.mem_cons_self)
          · exact hsecond hmem
        · apply List.nodup_cons.mpr
          refine ⟨?_, htail⟩
          intro hmem
          exact hfirst (List.mem_cons_of_mem _ hmem)
  | trans hleft hright ihleft ihright =>
      exact ihleft.trans ihright

theorem nodup_append_constructive {left right : Ownerships} :
    (left ++ right).Nodup ↔
      left.Nodup ∧ right.Nodup ∧
        ∀ tag, tag ∈ left → ∀ other, other ∈ right → tag = other → False := by
  induction left with
  | nil =>
      constructor
      · intro h
        exact ⟨List.nodup_nil, h, fun _ htag _ _ _ => List.not_mem_nil htag⟩
      · rintro ⟨_, h, _⟩
        exact h
  | cons head tail ih =>
      constructor
      · intro h
        have hhead := (List.nodup_cons.mp h).1
        have htail := (List.nodup_cons.mp h).2
        have hparts := ih.mp htail
        refine ⟨List.nodup_cons.mpr ⟨?_, hparts.1⟩, hparts.2.1, ?_⟩
        · intro hmem
          exact hhead (List.mem_append.mpr (Or.inl hmem))
        · intro tag htag other hright heq
          have htag' : tag = head ∨ tag ∈ tail := List.mem_cons.mp htag
          rcases htag' with hEq | hTail
          · have hheadOther : head = other := hEq.symm.trans heq
            exact hhead (List.mem_append.mpr (Or.inr (hheadOther ▸ hright)))
          · exact hparts.2.2 tag hTail other hright heq
      · rintro ⟨hleft, hright, hdisjoint⟩
        have hleft' := List.nodup_cons.mp hleft
        apply List.nodup_cons.mpr
        refine ⟨?_, ?_⟩
        · intro hmem
          rcases List.mem_append.mp hmem with heq | htail
          · exact hleft'.1 heq
          · exact hdisjoint head List.mem_cons_self head htail (by rfl)
        · exact (ih.mpr ⟨hleft'.2, hright, by
            intro tag htag other hother heq
            exact hdisjoint tag (List.mem_cons_of_mem _ htag) other hother heq⟩)

theorem nodup_reorder_three (left middle right : Ownerships)
    (h : (left ++ middle ++ right).Nodup) :
    (middle ++ left ++ right).Nodup := by
  have hperm := List.Perm.append_right right
    (List.perm_append_comm (l₁ := left) (l₂ := middle))
  exact (perm_nodup_constructive hperm).mp h

theorem step_ownership_of_tag_permutation
    {before after : AConfig}
    {hstep : InstrumentedStep policy gamma dictionary costs before after}
    (hbefore : (taggedLinearTags before).Nodup)
    (htags : (afterTags before after).Perm (beforeTags before after))
    (hfrontier : before.nextTag ≤ after.nextTag) :
    StepOwnership before after hstep := by
  apply step_ownership_from_events
  · exact (perm_nodup_constructive htags.symm).mp hbefore
  · intro tag htag
    have hfiltered := mem_filter_bool_iff.mp htag
    have hmem : tag ∈ beforeTags before after :=
      (perm_mem_constructive htags).mp hfiltered.1
    have hcontains := ownershipContains_eq_true_iff_mem.mpr hmem
    have hnot : ownershipContains (beforeTags before after) tag ≠ true := by
      intro htrue
      have hfalse := ownershipAbsent_of_true htrue
      cases hfiltered.2.symm.trans hfalse
    exact False.elim (hnot hcontains)
  · exact hfrontier

set_option maxHeartbeats 2000000 in
theorem step_ownership_of_step
    (hbefore : InstrumentedWellFormedAt before)
    (hstep : InstrumentedStep policy gamma dictionary costs before after) :
    StepOwnership before after hstep := by
  cases hstep with
  | @lit config literal rest h nextTag =>
      have htags : afterTags
          { stack := config.stack, program := .cons (.lit literal) rest, nextTag := nextTag }
          { stack := .literal nextTag literal :: config.stack, program := rest,
            nextTag := nextTag + 1 } =
          beforeTags
          { stack := config.stack, program := .cons (.lit literal) rest, nextTag := nextTag }
          { stack := .literal nextTag literal :: config.stack, program := rest,
            nextTag := nextTag + 1 } := rfl
      apply step_ownership_from_events
      · rw [htags]
        exact hbefore.1
      · intro tag htag
        have hfiltered := mem_filter_bool_iff.mp htag
        rw [htags] at hfiltered
        rcases hfiltered with ⟨hmem, hnot⟩
        have hcontains := ownershipContains_eq_true_iff_mem.mpr hmem
        have hfalse := ownershipAbsent_of_true hcontains
        cases hnot.symm.trans hfalse
      · exact Nat.le_add_right _ _
  | push =>
      rename_i value stack rest nextTag
      apply step_ownership_of_tag_permutation hbefore.1
      · simpa only [beforeTags, afterTags, taggedLinearTags, taggedLinearTagsAtom,
          taggedLinearTagsProgram, taggedLinearTagsValue, List.foldr, List.append_assoc]
          using (List.Perm.append_right (taggedLinearTagsProgram rest)
            (List.perm_append_comm
            (l₁ := List.foldr (fun value tags => taggedLinearTagsValue value ++ tags) [] stack)
            (l₂ := taggedLinearTagsValue value)).symm)
      · change nextTag ≤ nextTag
        exact Nat.le_refl _
  | quotation =>
      rename_i body stack rest nextTag
      by_cases hlinear : programUsage (eraseProgram body) == Usage.linear
      · rcases hbefore with ⟨hnodup, hfrontier⟩
        let stackTags :=
          List.foldr (fun value tags => taggedLinearTagsValue value ++ tags) [] stack
        let bodyTags := taggedLinearTagsProgram body
        let restTags := taggedLinearTagsProgram rest
        have hbeforeShape : taggedLinearTags (aQuotationSource stack body rest nextTag) =
            stackTags ++ (bodyTags ++ restTags) := by
          rfl
        have hafterShape : taggedLinearTags (aQuotationTarget stack body rest nextTag) =
            nextTag :: (bodyTags ++ (stackTags ++ restTags)) := by
          simp only [aQuotationTarget, taggedLinearTags, List.foldr,
            taggedLinearTagsValue, hlinear, if_true, List.singleton_append]
          simp only [stackTags, bodyTags, restTags, List.append_assoc]
          rw [List.cons_append]
        change ∀ tag, tag ∈ taggedLinearTags
          (aQuotationSource stack body rest nextTag) → tag < nextTag at hfrontier
        rw [hbeforeShape] at hnodup hfrontier
        have hbasePerm : (bodyTags ++ (stackTags ++ restTags)).Perm
            (stackTags ++ (bodyTags ++ restTags)) := by
          simpa only [List.append_assoc] using
            (List.Perm.append_right restTags
              (List.perm_append_comm (l₁ := bodyTags) (l₂ := stackTags)))
        have hbaseNodup : (bodyTags ++ (stackTags ++ restTags)).Nodup :=
          (perm_nodup_constructive hbasePerm.symm).mp hnodup
        have hfresh : nextTag ∉ bodyTags ++ (stackTags ++ restTags) := by
          intro htag
          exact Nat.lt_irrefl _
            (hfrontier nextTag ((perm_mem_constructive hbasePerm).mp htag))
        apply step_ownership_from_events
        · rw [afterTags, hafterShape]
          exact List.nodup_cons.mpr ⟨hfresh, hbaseNodup⟩
        · intro tag htag
          have hevent := mem_produced_iff.mp htag
          rw [afterTags, hafterShape, beforeTags, hbeforeShape] at hevent
          rcases List.mem_cons.mp hevent.1 with hnew | hbase
          · subst tag
            exact ⟨Nat.le_refl _, Nat.lt_succ_self _⟩
          · exact (hevent.2 ((perm_mem_constructive hbasePerm).mp hbase)).elim
        · exact Nat.le_add_right _ _
      · rcases hbefore with ⟨hnodup, hfrontier⟩
        apply step_ownership_of_tag_permutation hnodup
        · simpa only [beforeTags, afterTags, aQuotationSource, aQuotationTarget,
            taggedLinearTags, taggedLinearTagsProgram, taggedLinearTagsAtom,
            taggedLinearTagsValue, List.foldr, hlinear, List.append_assoc]
            using (List.Perm.append_right (taggedLinearTagsProgram rest)
              (List.perm_append_comm
                (l₁ := taggedLinearTagsProgram body)
                (l₂ := List.foldr
                  (fun value tags => taggedLinearTagsValue value ++ tags) [] stack)))
        · exact Nat.le_add_right _ _
  | dup h =>
      rename_i value tail rest nextTag
      apply step_ownership_of_tag_permutation hbefore.1
      · simpa only [beforeTags, afterTags, taggedLinearTags, taggedLinearTagsAtom,
          taggedLinearTagsProgram, taggedLinearTagsValue, List.foldr, List.append_assoc,
          h]
          using (List.Perm.refl _)
      · change nextTag ≤ nextTag
        exact Nat.le_refl _
  | drop h =>
      rename_i value tail rest nextTag
      apply step_ownership_of_tag_permutation hbefore.1
      · simpa only [beforeTags, afterTags, taggedLinearTags, taggedLinearTagsAtom,
          taggedLinearTagsProgram, taggedLinearTagsValue, List.foldr, List.append_assoc,
          h]
          using (List.Perm.refl _)
      · change nextTag ≤ nextTag
        exact Nat.le_refl _
  | swap =>
      rename_i first second tail rest nextTag
      apply step_ownership_of_tag_permutation hbefore.1
      · simpa only [beforeTags, afterTags, taggedLinearTags, taggedLinearTagsAtom,
          taggedLinearTagsProgram, taggedLinearTagsValue, List.foldr, List.append_assoc]
          using (List.Perm.append_right (taggedLinearTagsProgram rest)
            (List.Perm.append_right
              (List.foldr (fun value tags => taggedLinearTagsValue value ++ tags) [] tail)
              (List.perm_append_comm (l₁ := taggedLinearTagsValue second)
                (l₂ := taggedLinearTagsValue first))).symm)
      · change nextTag ≤ nextTag
        exact Nat.le_refl _
  | pick h =>
      rename_i above value tail rest nextTag
      apply step_ownership_of_tag_permutation hbefore.1
      · simp only [beforeTags, afterTags, taggedLinearTags, taggedLinearTagsAtom,
          taggedLinearTagsProgram, List.foldr, h, List.nil_append]
        exact List.Perm.refl _
      · change nextTag ≤ nextTag
        exact Nat.le_refl _
  | roll =>
      rename_i above value tail rest nextTag
      apply step_ownership_of_tag_permutation hbefore.1
      · simp only [beforeTags, afterTags, taggedLinearTags, taggedLinearTagsAtom,
          taggedLinearTagsProgram, List.nil_append, ← taggedLinearTagsValueList_eq_foldr,
          taggedLinearTagsValueList_eq_flatMap, List.flatMap_cons, List.flatMap_append,
          List.append_assoc]
        simp only [← List.append_assoc]
        exact List.Perm.append_right _ (List.Perm.append_right _ List.perm_append_comm)
      · change nextTag ≤ nextTag
        exact Nat.le_refl _
  | call =>
      rename_i body tail rest usage tag nextTag
      rcases hbefore with ⟨hnodup, hfrontier⟩
      let wrapper := if usage == .linear then [tag] else []
      let bodyTags := taggedLinearTagsProgram body
      let tailTags :=
        List.foldr (fun value tags => taggedLinearTagsValue value ++ tags) [] tail
      let restTags := taggedLinearTagsProgram rest
      have hbeforeShape : taggedLinearTags
          { stack := .quotation tag body usage :: tail,
            program := .cons .call rest, nextTag := nextTag } =
          wrapper ++ (bodyTags ++ (tailTags ++ restTags)) := by
        simp only [taggedLinearTags, List.foldr, taggedLinearTagsValue,
          taggedLinearTagsProgram, taggedLinearTagsAtom, List.nil_append,
          wrapper, bodyTags, tailTags, restTags, List.append_assoc]
      have hafterShape : taggedLinearTags
          { stack := tail, program := AProgram.append body rest, nextTag := nextTag } =
          tailTags ++ (bodyTags ++ restTags) := by
        simp only [taggedLinearTags, taggedLinearTagsProgram_append, tailTags,
          bodyTags, restTags, List.append_assoc]
      rw [hbeforeShape] at hnodup
      have hbaseNodup : (bodyTags ++ (tailTags ++ restTags)).Nodup :=
        (nodup_append_constructive.mp hnodup).2.1
      have hbasePerm : (bodyTags ++ (tailTags ++ restTags)).Perm
          (tailTags ++ (bodyTags ++ restTags)) := by
        simpa only [List.append_assoc] using
          (List.Perm.append_right restTags
            (List.perm_append_comm (l₁ := bodyTags) (l₂ := tailTags)))
      have hafterNodup : (tailTags ++ (bodyTags ++ restTags)).Nodup :=
        (perm_nodup_constructive hbasePerm).mp hbaseNodup
      have hafterMemBefore : ∀ ownership,
          ownership ∈ tailTags ++ (bodyTags ++ restTags) →
          ownership ∈ wrapper ++ (bodyTags ++ (tailTags ++ restTags)) := by
        intro ownership hownership
        rcases List.mem_append.mp hownership with htail | hbodyRest
        · exact List.mem_append.mpr (Or.inr (List.mem_append.mpr
            (Or.inr (List.mem_append.mpr (Or.inl htail)))))
        · rcases List.mem_append.mp hbodyRest with hbody | hrest
          · exact List.mem_append.mpr (Or.inr (List.mem_append.mpr (Or.inl hbody)))
          · exact List.mem_append.mpr (Or.inr (List.mem_append.mpr
              (Or.inr (List.mem_append.mpr (Or.inr hrest)))))
      apply step_ownership_from_events
      · rw [afterTags, hafterShape]
        exact hafterNodup
      · intro ownership hownership
        have hevent := mem_produced_iff.mp hownership
        rw [afterTags, hafterShape, beforeTags, hbeforeShape] at hevent
        exact (hevent.2 (hafterMemBefore ownership hevent.1)).elim
      · exact Nat.le_refl _
  | dip =>
      rename_i body value tail rest usage tag nextTag
      rcases hbefore with ⟨hnodup, hfrontier⟩
      let wrapper := if usage == .linear then [tag] else []
      let bodyTags := taggedLinearTagsProgram body
      let valueTags := taggedLinearTagsValue value
      let tailTags :=
        List.foldr (fun item tags => taggedLinearTagsValue item ++ tags) [] tail
      let restTags := taggedLinearTagsProgram rest
      have hbeforeShape : taggedLinearTags
          { stack := .quotation tag body usage :: value :: tail,
            program := .cons .dip rest, nextTag := nextTag } =
          wrapper ++ (bodyTags ++ (valueTags ++ (tailTags ++ restTags))) := by
        simp only [taggedLinearTags, List.foldr, taggedLinearTagsValue,
          taggedLinearTagsProgram, taggedLinearTagsAtom, List.nil_append,
          wrapper, bodyTags, valueTags, tailTags, restTags, List.append_assoc]
      have hafterShape : taggedLinearTags
          { stack := tail,
            program := AProgram.append body (.cons (.push value) rest),
            nextTag := nextTag } =
          tailTags ++ (bodyTags ++ (valueTags ++ restTags)) := by
        simp only [taggedLinearTags, taggedLinearTagsProgram_append,
          taggedLinearTagsProgram, taggedLinearTagsAtom, tailTags, bodyTags,
          valueTags, restTags, List.append_assoc]
      rw [hbeforeShape] at hnodup
      have hbaseNodup :
          (bodyTags ++ (valueTags ++ (tailTags ++ restTags))).Nodup :=
        (nodup_append_constructive.mp hnodup).2.1
      have hbasePerm : (bodyTags ++ (valueTags ++ (tailTags ++ restTags))).Perm
          (tailTags ++ (bodyTags ++ (valueTags ++ restTags))) := by
        simpa only [List.append_assoc] using
          (List.Perm.append_right restTags
            (List.perm_append_comm
              (l₁ := bodyTags ++ valueTags) (l₂ := tailTags)))
      have hafterNodup :
          (tailTags ++ (bodyTags ++ (valueTags ++ restTags))).Nodup :=
        (perm_nodup_constructive hbasePerm).mp hbaseNodup
      have hafterMemBefore : ∀ ownership,
          ownership ∈ tailTags ++ (bodyTags ++ (valueTags ++ restTags)) →
          ownership ∈
            wrapper ++ (bodyTags ++ (valueTags ++ (tailTags ++ restTags))) := by
        intro ownership hownership
        rcases List.mem_append.mp hownership with htail | hbodyValueRest
        · simp only [List.mem_append]
          exact Or.inr (Or.inr (Or.inr (Or.inl htail)))
        · rcases List.mem_append.mp hbodyValueRest with hbody | hvalueRest
          · simp only [List.mem_append]
            exact Or.inr (Or.inl hbody)
          · rcases List.mem_append.mp hvalueRest with hvalue | hrest
            · simp only [List.mem_append]
              exact Or.inr (Or.inr (Or.inl hvalue))
            · simp only [List.mem_append]
              exact Or.inr (Or.inr (Or.inr (Or.inr hrest)))
      apply step_ownership_from_events
      · rw [afterTags, hafterShape]
        exact hafterNodup
      · intro ownership hownership
        have hevent := mem_produced_iff.mp hownership
        rw [afterTags, hafterShape, beforeTags, hbeforeShape] at hevent
        exact (hevent.2 (hafterMemBefore ownership hevent.1)).elim
      · exact Nat.le_refl _
  | compose =>
      rename_i first second usage₁ usage₂ tail rest tag₁ tag₂ nextTag
      rcases hbefore with ⟨hnodup, hfrontier⟩
      let firstTags := taggedLinearTagsProgram first
      let secondTags := taggedLinearTagsProgram second
      let tailTags :=
        List.foldr (fun value tags => taggedLinearTagsValue value ++ tags) [] tail
      let restTags := taggedLinearTagsProgram rest
      let firstWrapper := if usage₁ == .linear then [tag₁] else []
      let secondWrapper := if usage₂ == .linear then [tag₂] else []
      let outputUsage : Usage :=
        if usage₁ == .linear || usage₂ == .linear then Usage.linear else Usage.many
      have hbeforeShape : taggedLinearTags
          { stack := .quotation tag₂ second usage₂ :: .quotation tag₁ first usage₁ :: tail,
            program := .cons .compose rest, nextTag := nextTag } =
          secondWrapper ++ secondTags ++ firstWrapper ++ firstTags ++
            tailTags ++ restTags := by
        simp [taggedLinearTags, taggedLinearTagsProgram, taggedLinearTagsAtom,
          taggedLinearTagsValue, secondWrapper, secondTags, firstWrapper, firstTags,
          tailTags, restTags, List.append_assoc]
      have hafterShape : taggedLinearTags
          { stack := .quotation nextTag (AProgram.append first second) outputUsage :: tail,
            program := rest, nextTag := nextTag + 1 } =
          (if outputUsage == .linear then [nextTag] else []) ++
            firstTags ++ secondTags ++ tailTags ++ restTags := by
        simp [taggedLinearTags, taggedLinearTagsProgram_append, taggedLinearTagsValue,
          outputUsage, firstTags, secondTags, tailTags, restTags, List.append_assoc]
      change ∀ tag, tag ∈ taggedLinearTags
        { stack := .quotation tag₂ second usage₂ :: .quotation tag₁ first usage₁ :: tail,
          program := .cons .compose rest, nextTag := nextTag } →
        tag < nextTag at hfrontier
      rw [hbeforeShape] at hnodup hfrontier
      have hsourceNodup : (secondWrapper ++ secondTags ++ firstWrapper ++ firstTags ++
          tailTags ++ restTags).Nodup := hnodup
      have hsourceFrontier : ∀ tag,
          tag ∈ secondWrapper ++ secondTags ++ firstWrapper ++ firstTags ++
            tailTags ++ restTags → tag < nextTag := hfrontier
      have hsub :
          (secondTags ++ firstTags ++ tailTags ++ restTags).Sublist
            (secondWrapper ++ secondTags ++ firstWrapper ++ firstTags ++
              tailTags ++ restTags) := by
        have hsecond : secondTags.Sublist (secondWrapper ++ secondTags) :=
          List.sublist_append_right secondWrapper secondTags
        have hfirst : firstTags.Sublist (firstWrapper ++ firstTags) :=
          List.sublist_append_right firstWrapper firstTags
        have hbodies := hsecond.append hfirst
        have htailRest := List.Sublist.refl (tailTags ++ restTags)
        simpa only [List.append_assoc] using hbodies.append htailRest
      have hbaseBeforeNodup :
          (secondTags ++ firstTags ++ tailTags ++ restTags).Nodup :=
        List.Nodup.sublist hsub hsourceNodup
      have hbaseAfterNodup :
          (firstTags ++ secondTags ++ tailTags ++ restTags).Nodup :=
        by
          simpa only [List.append_assoc] using
            (nodup_reorder_three secondTags firstTags (tailTags ++ restTags)
              (by simpa only [List.append_assoc] using hbaseBeforeNodup))
      have hbasePerm :
          (firstTags ++ secondTags ++ tailTags ++ restTags).Perm
            (secondTags ++ firstTags ++ tailTags ++ restTags) := by
        simpa only [List.append_assoc] using
          (List.Perm.append_right (tailTags ++ restTags)
            (List.perm_append_comm (l₁ := firstTags) (l₂ := secondTags)))
      have hbaseMemBefore : ∀ tag,
          tag ∈ firstTags ++ secondTags ++ tailTags ++ restTags →
            tag ∈ secondWrapper ++ secondTags ++ firstWrapper ++ firstTags ++
              tailTags ++ restTags := by
        intro tag htag
        exact List.Sublist.mem ((perm_mem_constructive hbasePerm).mp htag) hsub
      by_cases hout : outputUsage == .linear
      · have hfresh : nextTag ∉ firstTags ++ secondTags ++ tailTags ++ restTags := by
          intro htag
          exact Nat.lt_irrefl _ (hsourceFrontier nextTag (hbaseMemBefore nextTag htag))
        apply step_ownership_from_events
        · rw [afterTags, hafterShape]
          simp only [hout, if_true, List.singleton_append]
          exact List.nodup_cons.mpr ⟨hfresh, hbaseAfterNodup⟩
        · intro tag htag
          have hevent := mem_produced_iff.mp htag
          rw [afterTags, hafterShape, beforeTags, hbeforeShape] at hevent
          simp only [hout, if_true, List.mem_cons] at hevent
          have hafterMem : tag = nextTag ∨
              tag ∈ firstTags ++ secondTags ++ tailTags ++ restTags := by
            simpa [List.mem_cons, List.mem_append, or_assoc] using hevent.1
          rcases hafterMem with hnew | hbase
          · exact ⟨Nat.le_of_eq hnew.symm, hnew ▸ Nat.lt_succ_self nextTag⟩
          · exact (hevent.2 (hbaseMemBefore tag hbase)).elim
        · exact Nat.le_add_right _ _
      · apply step_ownership_from_events
        · rw [afterTags, hafterShape]
          simpa only [hout, if_false, List.nil_append] using hbaseAfterNodup
        · intro tag htag
          have hevent := mem_produced_iff.mp htag
          rw [afterTags, hafterShape, beforeTags, hbeforeShape] at hevent
          simp only [hout, if_false, List.nil_append] at hevent
          exact (hevent.2 (hbaseMemBefore tag hevent.1)).elim
        · exact Nat.le_add_right _ _
  | quote =>
      rename_i value tail rest nextTag
      rcases hbefore with ⟨hnodup, hfrontier⟩
      let valueTags := taggedLinearTagsValue value
      let tailTags :=
        List.foldr (fun item tags => taggedLinearTagsValue item ++ tags) [] tail
      let restTags := taggedLinearTagsProgram rest
      have hbeforeShape : taggedLinearTags
          { stack := value :: tail, program := .cons .quote rest, nextTag := nextTag } =
          valueTags ++ (tailTags ++ restTags) := by
        simp only [taggedLinearTags, List.foldr, taggedLinearTagsProgram,
          taggedLinearTagsAtom, List.nil_append, valueTags, tailTags, restTags,
          List.append_assoc]
      change ∀ tag, tag ∈ taggedLinearTags
        { stack := value :: tail, program := .cons .quote rest, nextTag := nextTag } →
        tag < nextTag at hfrontier
      rw [hbeforeShape] at hnodup hfrontier
      by_cases hlinear : quotationUsage (eraseValue value) == Usage.linear
      · have hafterShape : taggedLinearTags
            { stack := .quotation nextTag (.cons (.push value) .empty)
                (quotationUsage (eraseValue value)) :: tail,
              program := rest, nextTag := nextTag + 1 } =
            nextTag :: (valueTags ++ (tailTags ++ restTags)) := by
          simp only [taggedLinearTags, List.foldr, taggedLinearTagsValue, hlinear,
            if_true, taggedLinearTagsProgram, taggedLinearTagsAtom, List.append_nil,
            List.nil_append, List.singleton_append, valueTags, tailTags, restTags,
            List.append_assoc]
          rw [List.cons_append]
        have hfresh : nextTag ∉ valueTags ++ (tailTags ++ restTags) := by
          intro htag
          exact Nat.lt_irrefl _ (hfrontier nextTag htag)
        apply step_ownership_from_events
        · rw [afterTags, hafterShape]
          exact List.nodup_cons.mpr ⟨hfresh, hnodup⟩
        · intro tag htag
          have hevent := mem_produced_iff.mp htag
          rw [afterTags, hafterShape, beforeTags, hbeforeShape] at hevent
          rcases List.mem_cons.mp hevent.1 with hnew | hold
          · exact ⟨Nat.le_of_eq hnew.symm, hnew ▸ Nat.lt_succ_self nextTag⟩
          · exact (hevent.2 hold).elim
        · exact Nat.le_add_right _ _
      · apply step_ownership_of_tag_permutation
          (before :=
            { stack := value :: tail, program := .cons .quote rest, nextTag := nextTag })
          (after :=
            { stack := .quotation nextTag (.cons (.push value) .empty)
                (quotationUsage (eraseValue value)) :: tail,
              program := rest, nextTag := nextTag + 1 })
          (by rw [hbeforeShape]; exact hnodup)
        · simpa only [beforeTags, afterTags, taggedLinearTags, List.foldr,
            taggedLinearTagsValue, hlinear, if_false, taggedLinearTagsProgram,
            taggedLinearTagsAtom, List.append_nil, List.nil_append, valueTags,
            tailTags, restTags, List.append_assoc]
            using (List.Perm.refl (valueTags ++ (tailTags ++ restTags)))
        · exact Nat.le_add_right _ _
  | ifThenElse =>
      rename_i condition trueBranch falseBranch tail rest falseTag trueTag conditionTag nextTag
        htrueEmpty hfalseEmpty
      rcases hbefore with ⟨hnodup, hfrontier⟩
      let falseTags := taggedLinearTagsProgram falseBranch
      let trueTags := taggedLinearTagsProgram trueBranch
      let tailTags :=
        List.foldr (fun value tags => taggedLinearTagsValue value ++ tags) [] tail
      let restTags := taggedLinearTagsProgram rest
      have hmany : (Usage.many == Usage.linear) = false := rfl
      have hbeforeShape : taggedLinearTags
          { stack := .quotation falseTag falseBranch .many ::
              .quotation trueTag trueBranch .many ::
              .literal conditionTag (.bool condition) :: tail,
            program := .cons .ifThenElse rest, nextTag := nextTag } =
          falseTags ++ (trueTags ++ (tailTags ++ restTags)) := by
        simp only [taggedLinearTags, List.foldr, taggedLinearTagsValue,
          taggedLinearTagsProgram, taggedLinearTagsAtom, List.nil_append,
          falseTags, trueTags, tailTags, restTags, List.append_assoc, hmany,
          Bool.false_eq_true, if_false]
      rw [hbeforeShape] at hnodup
      cases condition with
      | false =>
          simp only [Bool.false_eq_true, if_false]
          have hafterShape : taggedLinearTags
              { stack := tail, program := AProgram.append falseBranch rest,
                nextTag := nextTag } =
              tailTags ++ (falseTags ++ restTags) := by
            simp only [taggedLinearTags, taggedLinearTagsProgram_append,
              falseTags, tailTags, restTags, List.append_assoc]
          have hparts := nodup_append_constructive.mp hnodup
          have hrightParts := nodup_append_constructive.mp hparts.2.1
          have hselectedNodup : (falseTags ++ (tailTags ++ restTags)).Nodup := by
            apply nodup_append_constructive.mpr
            refine ⟨hparts.1, hrightParts.2.1, ?_⟩
            intro ownership hfalse other htailRest heq
            exact hparts.2.2 ownership hfalse other
              (List.mem_append.mpr (Or.inr htailRest)) heq
          have hselectedPerm : (falseTags ++ (tailTags ++ restTags)).Perm
              (tailTags ++ (falseTags ++ restTags)) := by
            simpa only [List.append_assoc] using
              (List.Perm.append_right restTags
                (List.perm_append_comm (l₁ := falseTags) (l₂ := tailTags)))
          have hafterNodup : (tailTags ++ (falseTags ++ restTags)).Nodup :=
            (perm_nodup_constructive hselectedPerm).mp hselectedNodup
          apply step_ownership_from_events
          · rw [afterTags, hafterShape]
            exact hafterNodup
          · intro ownership hownership
            have hevent := mem_produced_iff.mp hownership
            rw [afterTags, hafterShape, beforeTags, hbeforeShape] at hevent
            rcases List.mem_append.mp hevent.1 with htail | hfalseRest
            · exact (hevent.2 (List.mem_append.mpr (Or.inr
                (List.mem_append.mpr (Or.inr
                  (List.mem_append.mpr (Or.inl htail))))))).elim
            · rcases List.mem_append.mp hfalseRest with hfalse | hrest
              · exact (hevent.2 (List.mem_append.mpr (Or.inl hfalse))).elim
              · exact (hevent.2 (List.mem_append.mpr (Or.inr
                  (List.mem_append.mpr (Or.inr
                    (List.mem_append.mpr (Or.inr hrest))))))).elim
          · exact Nat.le_refl _
      | true =>
          simp
          have hafterShape : taggedLinearTags
              { stack := tail, program := AProgram.append trueBranch rest,
                nextTag := nextTag } =
              tailTags ++ (trueTags ++ restTags) := by
            simp only [taggedLinearTags, taggedLinearTagsProgram_append,
              trueTags, tailTags, restTags, List.append_assoc]
          have hselectedNodup : (trueTags ++ (tailTags ++ restTags)).Nodup :=
            (nodup_append_constructive.mp hnodup).2.1
          have hselectedPerm : (trueTags ++ (tailTags ++ restTags)).Perm
              (tailTags ++ (trueTags ++ restTags)) := by
            simpa only [List.append_assoc] using
              (List.Perm.append_right restTags
                (List.perm_append_comm (l₁ := trueTags) (l₂ := tailTags)))
          have hafterNodup : (tailTags ++ (trueTags ++ restTags)).Nodup :=
            (perm_nodup_constructive hselectedPerm).mp hselectedNodup
          apply step_ownership_from_events
          · rw [afterTags, hafterShape]
            exact hafterNodup
          · intro ownership hownership
            have hevent := mem_produced_iff.mp hownership
            rw [afterTags, hafterShape, beforeTags, hbeforeShape] at hevent
            rcases List.mem_append.mp hevent.1 with htail | htrueRest
            · exact (hevent.2 (List.mem_append.mpr (Or.inr
                (List.mem_append.mpr (Or.inr
                  (List.mem_append.mpr (Or.inl htail))))))).elim
            · rcases List.mem_append.mp htrueRest with htrue | hrest
              · exact (hevent.2 (List.mem_append.mpr (Or.inr
                  (List.mem_append.mpr (Or.inl htrue))))).elim
              · exact (hevent.2 (List.mem_append.mpr (Or.inr
                  (List.mem_append.mpr (Or.inr
                    (List.mem_append.mpr (Or.inr hrest))))))).elim
          · exact Nat.le_refl _
  | word h =>
      rename_i name body stack rest nextTag nextTag'
      rcases h with ⟨entry, hname, hannotation⟩
      rcases hannotation with ⟨herase, hadvance, hfront, hnd⟩
      rcases hbefore with ⟨hnodup, hfrontier⟩
      let stackTags :=
        List.foldr (fun value tags => taggedLinearTagsValue value ++ tags) [] stack
      let bodyTags := taggedLinearTagsProgram body
      let restTags := taggedLinearTagsProgram rest
      have hbeforeShape : taggedLinearTags
          { stack := stack, program := .cons (.word name) rest, nextTag := nextTag } =
          stackTags ++ restTags := by
        simp only [taggedLinearTags, taggedLinearTagsProgram, List.foldr,
          taggedLinearTagsAtom, stackTags, restTags, List.append_assoc,
          List.nil_append]
      have hafterShape : taggedLinearTags
          { stack := stack, program := AProgram.append body rest, nextTag := nextTag' } =
          stackTags ++ (bodyTags ++ restTags) := by
        simp only [taggedLinearTags, taggedLinearTagsProgram_append, AProgram.append,
          taggedLinearTagsAtom, taggedLinearTagsProgram, List.foldr, stackTags,
          bodyTags, restTags, List.append_assoc]
      rw [hbeforeShape] at hnodup
      change ∀ tag, tag ∈ stackTags ++ restTags → tag < nextTag at hfrontier
      have hbaseNodup : (stackTags ++ restTags).Nodup := hnodup
      have hbodyBaseDisjoint : ∀ tag, tag ∈ bodyTags → tag ∉ stackTags ++ restTags := by
        intro tag hbody hbase
        rcases hfront tag hbody with ⟨hlo, _⟩
        exact Nat.not_lt_of_ge hlo (hfrontier tag hbase)
      have hafterNodup : (stackTags ++ (bodyTags ++ restTags)).Nodup := by
        have hbaseParts := nodup_append_constructive.mp hbaseNodup
        have hbodyRest : (bodyTags ++ restTags).Nodup := by
          apply nodup_append_constructive.mpr
          refine ⟨hnd, hbaseParts.2.1, ?_⟩
          intro tag hbody other hrest heq
          exact hbodyBaseDisjoint tag (by simpa [heq] using hbody) (by
            simp only [List.mem_append]
            exact Or.inr (by simpa [heq] using hrest))
        apply nodup_append_constructive.mpr
        refine ⟨hbaseParts.1, hbodyRest, ?_⟩
        intro tag hstack other hbodyRest heq
        rcases List.mem_append.mp hbodyRest with hbody | hrest
        · exact hbodyBaseDisjoint tag (by simpa [heq] using hbody) (by
            simp only [List.mem_append]
            exact Or.inl hstack)
        · exact hbaseParts.2.2 tag hstack other hrest heq
      apply step_ownership_from_events
      · rw [afterTags, hafterShape]
        exact hafterNodup
      · intro tag htag
        have hevent := mem_produced_iff.mp htag
        rw [afterTags, hafterShape, beforeTags, hbeforeShape] at hevent
        rcases List.mem_append.mp hevent.1 with hstack | hbodyrest
        · exact (hevent.2 (by simp only [List.mem_append]; exact Or.inl hstack)).elim
        · rcases List.mem_append.mp hbodyrest with hbody | hrest
          · exact hfront tag hbody
          · exact (hevent.2 (by simp only [List.mem_append]; exact Or.inr hrest)).elim
      · exact hadvance
  | prim h =>
      rename_i primitive input output rest specification₀ plainInput₀ plainOutput₀
        rowTail₀ retained₀ consumed₀ produced₀ nextTag nextTag'
      rcases h with ⟨specification, plainInput, plainOutput, rowTail, hname,
        hin, hdelta, hout, retained, consumed', produced', hinput, houtput,
        hretainedNd, hconsumedNd, hproducedNd, hretainedExact, hconsumedExact,
        hproducedExact, hretainedUnchanged, hconsumedAbsent, hproducedFresh,
        houtputResidueNd, hmonotone, hrowTail, hauthorised⟩
      rcases hbefore with ⟨hnodup, hfrontier⟩
      let inputTags :=
        List.foldr (fun value tags => taggedLinearTagsValue value ++ tags) [] input
      let outputTags :=
        List.foldr (fun value tags => taggedLinearTagsValue value ++ tags) [] output
      let restTags := taggedLinearTagsProgram rest
      have hbeforeShape : taggedLinearTags
          { stack := input, program := .cons (.prim primitive) rest,
            nextTag := nextTag } = inputTags ++ restTags := by
        simp only [taggedLinearTags, taggedLinearTagsProgram,
          taggedLinearTagsAtom, inputTags, restTags, List.nil_append]
      have hafterShape : taggedLinearTags
          { stack := output, program := rest, nextTag := nextTag' } =
          outputTags ++ restTags := by
        simp only [taggedLinearTags, outputTags, restTags]
      have houtputResidueNodup : (outputTags ++ restTags).Nodup := by
        rw [taggedLinearTagsValueList_eq_foldr] at houtputResidueNd
        simpa only [outputTags, restTags] using houtputResidueNd
      apply step_ownership_from_events
      · rw [afterTags, hafterShape]
        exact houtputResidueNodup
      · intro ownership hownership
        have hevent := mem_produced_iff.mp hownership
        rw [afterTags, hafterShape, beforeTags, hbeforeShape] at hevent
        rcases List.mem_append.mp hevent.1 with houtput | hrest
        · apply hproducedFresh ownership
          apply (hproducedExact ownership).mpr
          refine ⟨?_, ?_⟩
          · rw [taggedLinearTagsValueList_eq_foldr]
            exact houtput
          · intro hinput
            rw [taggedLinearTagsValueList_eq_foldr] at hinput
            exact hevent.2 (List.mem_append.mpr (Or.inl hinput))
        · exact (hevent.2 (List.mem_append.mpr (Or.inr hrest))).elim
      · exact hmonotone

theorem instrumented_well_formed_preserved_of_step_ownership
    (hbefore : InstrumentedWellFormedAt before)
    (hstep : InstrumentedStep policy gamma dictionary costs before after) :
    InstrumentedWellFormedAt after := by
  have hownership := step_ownership_of_step hbefore hstep
  exact ⟨hownership.1, instrumented_frontier_preserved before after hbefore.2 hstep⟩

theorem consumed_is_not_later
    {before after : AConfig} {hstep : InstrumentedStep policy gamma dictionary costs before after}
    (hownership : StepOwnership before after hstep) :
    ∀ tag, tag ∈ consumed before after → tag ∉ afterTags before after := hownership.2.1

def Trace (gamma : Gamma) (dictionary : Dictionary) (costs : CostTable) :
    Config → List Config → Prop
  | _, [] => True
  | start, next :: rest =>
      HasSuccessor gamma dictionary costs start next ∧
      Trace gamma dictionary costs next rest

theorem instrumented_trace_erases
    {policy : PrimitiveOwnershipPolicy}
    {start : AConfig} {configs : List AConfig}
    (htrace : InstrumentedTrace policy gamma dictionary costs start configs) :
    Trace gamma dictionary costs (eraseAConfig start) (configs.map eraseAConfig) := by
  induction configs generalizing start with
  | nil => trivial
  | cons next rest ih =>
      constructor
      · exact instrumented_step_erases htrace.1
      · exact ih htrace.2

theorem consumed_mem_before
    {before after : AConfig} {tag : Tag}
    (h : tag ∈ consumed before after) : tag ∈ beforeTags before after :=
  (mem_filter_bool_iff.mp h).1

theorem mem_consumed_of_contains_false
    {before after : AConfig} {tag : Tag}
    (hbefore : tag ∈ beforeTags before after)
    (hcontains : ownershipContains (afterTags before after) tag = false) :
    tag ∈ consumed before after := by
  apply mem_filter_bool_iff.mpr
  exact ⟨hbefore, ownershipAbsent_of_false hcontains⟩

theorem after_mem_before_or_produced
    {before after : AConfig} {tag : Tag}
    (h : tag ∈ afterTags before after) :
    tag ∈ beforeTags before after ∨ tag ∈ produced before after := by
  cases hcontains : ownershipContains (beforeTags before after) tag with
  | true => exact Or.inl (ownershipContains_eq_true_iff_mem.mp hcontains)
  | false =>
      apply Or.inr
      have hnot : ownershipAbsent (beforeTags before after) tag = true := by
        exact ownershipAbsent_of_false hcontains
      apply mem_filter_bool_iff.mpr
      exact ⟨h, hnot⟩

theorem consumed_lt_frontier
    (hbefore : InstrumentedWellFormedAt before)
    {after : AConfig} {tag : Tag}
    (h : tag ∈ consumed before after) : tag < before.nextTag :=
  hbefore.2 tag (consumed_mem_before h)

theorem tag_absent_through_trace
    {policy : PrimitiveOwnershipPolicy}
    {start : AConfig} {configs : List AConfig}
    (hstart : InstrumentedWellFormedAt start)
    (htrace : InstrumentedTrace policy gamma dictionary costs start configs)
    {tag : Tag} (hlt : tag < start.nextTag)
    (habsent : tag ∉ taggedLinearTags start) :
    ∀ config, config ∈ configs → tag ∉ taggedLinearTags config := by
  induction configs generalizing start with
  | nil => intro config hconfig; cases hconfig
  | cons after rest ih =>
      have hownership := step_ownership_of_step hstart htrace.1
      have hnext := instrumented_well_formed_preserved_of_step_ownership hstart htrace.1
      have hafter : tag ∉ taggedLinearTags after := by
        intro htag
        rcases after_mem_before_or_produced htag with hold | hnew
        · exact habsent hold
        · exact (Nat.not_lt_of_ge (hownership.2.2.2.1 tag hnew).1 hlt).elim
      intro config hconfig
      rcases List.mem_cons.mp hconfig with rfl | hconfig
      · exact hafter
      · exact ih hnext htrace.2 (Nat.lt_of_lt_of_le hlt hownership.2.2.2.2) hafter config hconfig

theorem tag_never_consumed_through_trace
    {policy : PrimitiveOwnershipPolicy}
    {start : AConfig} {configs : List AConfig}
    (hstart : InstrumentedWellFormedAt start)
    (htrace : InstrumentedTrace policy gamma dictionary costs start configs)
    {tag : Tag} (hlt : tag < start.nextTag)
    (habsent : tag ∉ taggedLinearTags start) :
    tag ∉ traceConsumed (start :: configs) := by
  induction configs generalizing start with
  | nil => exact List.not_mem_nil
  | cons after rest ih =>
      have hownership := step_ownership_of_step hstart htrace.1
      have hnext := instrumented_well_formed_preserved_of_step_ownership hstart htrace.1
      intro htag
      simp only [traceConsumed] at htag
      rcases List.mem_append.mp htag with hfirst | hlater
      · exact habsent (consumed_mem_before hfirst)
      · have hafter : tag ∉ taggedLinearTags after := by
          intro htagAfter
          rcases after_mem_before_or_produced htagAfter with hold | hnew
          · exact habsent hold
          · exact (Nat.not_lt_of_ge (hownership.2.2.2.1 tag hnew).1 hlt).elim
        exact ih hnext htrace.2
          (Nat.lt_of_lt_of_le hlt hownership.2.2.2.2) hafter hlater

theorem finite_trace_at_most_once
    {policy : PrimitiveOwnershipPolicy}
    {start : AConfig} {configs : List AConfig}
    (hstart : InstrumentedWellFormedAt start)
    (htrace : InstrumentedTrace policy gamma dictionary costs start configs) :
    (traceConsumed (start :: configs)).Nodup := by
  induction configs generalizing start with
  | nil => exact List.nodup_nil
  | cons after rest ih =>
      have hownership := step_ownership_of_step hstart htrace.1
      have hnext := instrumented_well_formed_preserved_of_step_ownership hstart htrace.1
      have hlater := ih hnext htrace.2
      apply nodup_append_constructive.mpr
      refine ⟨?_, hlater, ?_⟩
      · exact nodup_filter_bool hstart.1
      · intro tag htagBefore _ htagLater heq
        have hlt := consumed_lt_frontier hstart htagBefore
        have hafter : tag ∉ taggedLinearTags after := by
          exact hownership.2.1 tag htagBefore
        have hnot := tag_never_consumed_through_trace hnext htrace.2
          (Nat.lt_of_lt_of_le hlt hownership.2.2.2.2) hafter
        exact hnot (heq ▸ htagLater)

inductive TraceLast : List AConfig → AConfig → Prop where
  | single {terminal : AConfig} : TraceLast [terminal] terminal
  | cons {head : AConfig} {rest : List AConfig} {terminal : AConfig} :
      TraceLast rest terminal → TraceLast (head :: rest) terminal

theorem initial_tag_survives_or_consumed_at
    {policy : PrimitiveOwnershipPolicy}
    {start terminal : AConfig} {configs : List AConfig}
    (htrace : InstrumentedTrace policy gamma dictionary costs start configs)
    (hlast : TraceLast configs terminal)
    {tag : Tag} (hinitial : tag ∈ taggedLinearTags start) :
    tag ∈ taggedLinearTags terminal ∨
      tag ∈ traceConsumed (start :: configs) := by
  induction configs generalizing start terminal with
  | nil => cases hlast
  | cons after rest ih =>
      cases rest with
      | nil =>
          cases hlast with
          | single =>
              cases hcontains : ownershipContains (afterTags start after) tag with
              | true =>
                  exact Or.inl (ownershipContains_eq_true_iff_mem.mp hcontains)
              | false =>
                  exact Or.inr (by
                    change tag ∈ consumed start after ++ []
                    apply List.mem_append.mpr
                    exact Or.inl (mem_consumed_of_contains_false hinitial hcontains))
          | cons hlast => cases hlast
      | cons next rest =>
          cases hlast with
          | cons hlast =>
              cases hcontains : ownershipContains (afterTags start after) tag with
              | true =>
                  have hafter := ownershipContains_eq_true_iff_mem.mp hcontains
                  have hrest := ih htrace.2 hlast hafter
                  rcases hrest with hlive | hconsumed
                  · exact Or.inl hlive
                  · exact Or.inr (by
                      change tag ∈ consumed start after ++ traceConsumed (after :: next :: rest)
                      exact List.mem_append.mpr (Or.inr hconsumed))
              | false =>
                  exact Or.inr (by
                    change tag ∈ consumed start after ++ traceConsumed (after :: next :: rest)
                    apply List.mem_append.mpr
                    exact Or.inl (mem_consumed_of_contains_false hinitial hcontains))

theorem exact_once_of_terminating_empty_residue
    {policy : PrimitiveOwnershipPolicy}
    {start terminal : AConfig} {configs : List AConfig}
    (hstart : InstrumentedWellFormedAt start)
    (htrace : InstrumentedTrace policy gamma dictionary costs start configs)
    (hlast : TraceLast configs terminal)
    (hterm : terminal.program = .empty)
    (hempty : taggedLinearTags terminal = []) :
    TraceLast configs terminal ∧ terminal.program = .empty ∧
      taggedLinearTags terminal = [] ∧
      (traceConsumed (start :: configs)).Nodup ∧
      (∀ tag, tag ∈ taggedLinearTags start →
        tag ∈ traceConsumed (start :: configs)) := by
  have hatmost := finite_trace_at_most_once hstart htrace
  refine ⟨hlast, hterm, hempty, hatmost, ?_⟩
  intro tag hinitial
  rcases initial_tag_survives_or_consumed_at htrace hlast hinitial with hlive | hconsumed
  · rw [hempty] at hlive
    cases hlive
  · exact hconsumed

theorem trace_produced_ge_frontier
    {policy : PrimitiveOwnershipPolicy}
    {start : AConfig} {configs : List AConfig}
    (hstart : InstrumentedWellFormedAt start)
    (htrace : InstrumentedTrace policy gamma dictionary costs start configs) :
    ∀ tag, tag ∈ traceProduced (start :: configs) → start.nextTag ≤ tag := by
  induction configs generalizing start with
  | nil => intro tag htag; cases htag
  | cons after rest ih =>
      have hownership := step_ownership_of_step hstart htrace.1
      have hnext := instrumented_well_formed_preserved_of_step_ownership hstart htrace.1
      intro tag htag
      simp only [traceProduced, List.mem_append] at htag
      rcases htag with hfirst | hlater
      · exact (hownership.2.2.2.1 tag hfirst).1
      · exact Nat.le_trans hownership.2.2.2.2 (ih hnext htrace.2 tag hlater)

theorem born_tags_nodup
    {policy : PrimitiveOwnershipPolicy}
    {start : AConfig} {configs : List AConfig}
    (hstart : InstrumentedWellFormedAt start)
    (htrace : InstrumentedTrace policy gamma dictionary costs start configs) :
    (bornTags start configs).Nodup := by
  induction configs generalizing start with
  | nil => simpa [bornTags, traceProduced] using hstart.1
  | cons after rest ih =>
      have hownership := step_ownership_of_step hstart htrace.1
      have hnext := instrumented_well_formed_preserved_of_step_ownership hstart htrace.1
      have hlater := ih hnext htrace.2
      have hproducedNd : (produced start after).Nodup := nodup_filter_bool hownership.1
      have hfirst : (taggedLinearTags start ++ produced start after).Nodup := by
        apply nodup_append_constructive.mpr
        refine ⟨hstart.1, hproducedNd, ?_⟩
        intro tag htagBefore _ htagProduced heq
        exact hownership.2.2.1 tag (heq ▸ htagProduced) htagBefore
      have hlaterProduced : (traceProduced (after :: rest)).Nodup := by
        simpa [bornTags] using (nodup_append_constructive.mp hlater).2.1
      have hlaterGe : ∀ tag, tag ∈ traceProduced (after :: rest) → after.nextTag ≤ tag :=
        trace_produced_ge_frontier hnext htrace.2
      have hbaseLater :
          (taggedLinearTags start ++ produced start after ++
            traceProduced (after :: rest)).Nodup := by
        apply nodup_append_constructive.mpr
        refine ⟨hfirst, hlaterProduced, ?_⟩
        intro tag hbase _ hlaterTag heq
        have hbaseLt : tag < after.nextTag := by
          rcases List.mem_append.mp hbase with hinitial | hproduced
          · exact Nat.lt_of_lt_of_le (hstart.2 tag hinitial) hownership.2.2.2.2
          · exact (hownership.2.2.2.1 tag hproduced).2
        exact Nat.not_lt_of_ge (hlaterGe tag (heq ▸ hlaterTag)) hbaseLt
      simpa [bornTags, traceProduced, List.append_assoc] using hbaseLater

theorem born_tag_survives_or_consumed
    {policy : PrimitiveOwnershipPolicy}
    {start terminal : AConfig} {configs : List AConfig}
    (hstart : InstrumentedWellFormedAt start)
    (htrace : InstrumentedTrace policy gamma dictionary costs start configs)
    (hlast : TraceLast configs terminal) :
    ∀ tag, tag ∈ bornTags start configs →
      tag ∈ taggedLinearTags terminal ∨ tag ∈ traceConsumed (start :: configs) := by
  induction configs generalizing start terminal with
  | nil =>
      intro tag htag
      simp only [bornTags, traceProduced, List.mem_append] at htag
      rcases htag with hinitial | hnone
      · exact initial_tag_survives_or_consumed_at htrace hlast hinitial
      · cases hnone
  | cons after rest ih =>
      have hownership := step_ownership_of_step hstart htrace.1
      have hnext := instrumented_well_formed_preserved_of_step_ownership hstart htrace.1
      intro tag htag
      simp only [bornTags, traceProduced, List.mem_append] at htag
      rcases htag with hinitial | hproduced | hlater
      · exact initial_tag_survives_or_consumed_at htrace hlast hinitial
      · have hafter : tag ∈ taggedLinearTags after := (mem_produced_iff.mp hproduced).1
        cases rest with
        | nil =>
            cases hlast with
            | single => exact Or.inl hafter
            | cons h => cases h
        | cons next tail =>
            cases hlast with
            | cons hlastTail =>
                rcases initial_tag_survives_or_consumed_at htrace.2 hlastTail hafter with
                  hlive | hconsumed
                · exact Or.inl hlive
                · exact Or.inr (List.mem_append.mpr (Or.inr hconsumed))
      · cases rest with
        | nil => cases hlater
        | cons next tail =>
            cases hlast with
            | cons hlastTail =>
                rcases ih hnext htrace.2 hlastTail tag (by
                  simp only [bornTags, traceProduced, List.mem_append]
                  simp only [traceProduced, List.mem_append] at hlater
                  exact Or.inr hlater) with hlive | hconsumed
                · exact Or.inl hlive
                · exact Or.inr (List.mem_append.mpr (Or.inr hconsumed))

theorem exact_once_of_terminating_empty_residue_all_born
    {policy : PrimitiveOwnershipPolicy}
    {start terminal : AConfig} {configs : List AConfig}
    (hstart : InstrumentedWellFormedAt start)
    (htrace : InstrumentedTrace policy gamma dictionary costs start configs)
    (hlast : TraceLast configs terminal)
    (hterm : terminal.program = .empty)
    (hempty : taggedLinearTags terminal = []) :
    (bornTags start configs).Nodup ∧
      (traceConsumed (start :: configs)).Nodup ∧
      (∀ tag, tag ∈ bornTags start configs →
        tag ∈ traceConsumed (start :: configs)) := by
  refine ⟨born_tags_nodup hstart htrace, finite_trace_at_most_once hstart htrace, ?_⟩
  intro tag hborn
  rcases born_tag_survives_or_consumed hstart htrace hlast tag hborn with
    hlive | hconsumed
  · rw [hempty] at hlive
    cases hlive
  · exact hconsumed

theorem traceLast_mem {configs : List AConfig} {terminal : AConfig}
    (hlast : TraceLast configs terminal) : terminal ∈ configs := by
  induction hlast with
  | single => exact List.mem_cons_self
  | cons _ ih => exact List.mem_cons_of_mem _ ih

/-- A tag that is live at the end of a trace was not consumed in it. -/
theorem terminal_tag_not_consumed
    {policy : PrimitiveOwnershipPolicy}
    {start terminal : AConfig} {configs : List AConfig}
    (hstart : InstrumentedWellFormedAt start)
    (htrace : InstrumentedTrace policy gamma dictionary costs start configs)
    (hlast : TraceLast configs terminal)
    {tag : Tag} (hlive : tag ∈ taggedLinearTags terminal) :
    tag ∉ traceConsumed (start :: configs) := by
  induction configs generalizing start with
  | nil => cases hlast
  | cons after rest ih =>
      have hownership := step_ownership_of_step hstart htrace.1
      have hnext := instrumented_well_formed_preserved_of_step_ownership hstart htrace.1
      intro hconsumed
      simp only [traceConsumed, List.mem_append] at hconsumed
      rcases hconsumed with hfirst | hlater
      · have habsent := hownership.2.1 tag hfirst
        have hlt := Nat.lt_of_lt_of_le (consumed_lt_frontier hstart hfirst) hownership.2.2.2.2
        cases hlast with
        | single => exact habsent hlive
        | cons hlast =>
            exact tag_absent_through_trace hnext htrace.2 hlt habsent terminal
              (traceLast_mem hlast) hlive
      · cases hlast with
        | single => cases hlater
        | cons hlast => exact ih hnext htrace.2 hlast hlater

/-- Exact-once for a trace that ends with exactly one linear tag live, `world`.
Every other linear value it ever held was consumed exactly once, and that one
was not consumed at all. The use is a run that hands its `World` back on the
stack, to which `exact_once_of_terminating_empty_residue` does not apply.

Despite its name it does not assume that the run has terminated: `terminal` is
the last configuration of the trace, whatever program it has left. The name is
that of the case it is for. It does not cover a trace that ends with the
`World` inside a linear quotation, as `quote` leaves it. The quotation has a
tag of its own, so two are live there (`taggedLinearTagsValue`).

It holds for any `gamma`. The reference runner's is `standardGamma`, and
`standardGamma_trace_backward_adequacy` gives every run under it a trace. -/
theorem exact_once_of_terminating_world_residue
    {policy : PrimitiveOwnershipPolicy}
    {start terminal : AConfig} {configs : List AConfig}
    (hstart : InstrumentedWellFormedAt start)
    (htrace : InstrumentedTrace policy gamma dictionary costs start configs)
    (hlast : TraceLast configs terminal)
    {world : Tag} (hresidue : taggedLinearTags terminal = [world]) :
    (traceConsumed (start :: configs)).Nodup ∧
      (∀ tag, tag ∈ bornTags start configs → tag ≠ world →
        tag ∈ traceConsumed (start :: configs)) ∧
      world ∉ traceConsumed (start :: configs) := by
  refine ⟨finite_trace_at_most_once hstart htrace, ?_, ?_⟩
  · intro tag hborn hother
    rcases born_tag_survives_or_consumed hstart htrace hlast tag hborn with hlive | hconsumed
    · rw [hresidue] at hlive
      exact absurd (List.mem_singleton.mp hlive) hother
    · exact hconsumed
  · exact terminal_tag_not_consumed hstart htrace hlast
      (by rw [hresidue]; exact List.mem_singleton.mpr rfl)

def InfiniteInstrumentedTrace (policy : PrimitiveOwnershipPolicy) (gamma : Gamma)
    (dictionary : Dictionary)
    (costs : CostTable) (run : Nat → AConfig) : Prop :=
  (∀ n, InstrumentedStep policy gamma dictionary costs (run n) (run (n + 1))) ∧
  (∃ tag, ∀ n, tag ∈ taggedLinearTags (run n))

theorem divergence_may_leave_linear_live (policy : PrimitiveOwnershipPolicy) (gamma : Gamma) :
  ∃ (dictionary : Dictionary) (run : Nat → AConfig),
      InfiniteInstrumentedTrace policy gamma dictionary defaultCosts run := by
  let entry : WordEntry :=
    { type := { rowVariables := ["ρ"], input := .row "ρ", output := .row "ρ" },
      body := .cons (.word "loop") .empty }
  let dictionary : Dictionary := fun name =>
    some entry
  let live : AConfig :=
    { stack := [.world 0 default], program := .cons (.word "loop") .empty, nextTag := 1 }
  let run : Nat → AConfig := fun _ => live
  refine ⟨dictionary, run, ?_⟩
  constructor
  · intro n
    simp [run]
    refine InstrumentedStep.word (name := "loop")
        (body := .cons (.word "loop") .empty) (stack := [.world 0 default])
        (rest := .empty) (nextTag := 1) (nextTag' := 1) ?_
    refine ⟨entry, ?_, ?_⟩
    · simp [dictionary, entry]
    · refine ⟨rfl, Nat.le_refl _, ?_, ?_⟩
      · intro tag htag; cases htag
      · simp [taggedLinearTagsProgram, taggedLinearTagsAtom]
  · refine ⟨0, ?_⟩
    intro n
    simp [run, live, taggedLinearTags, taggedLinearTagsValue,
      taggedLinearTagsProgram, taggedLinearTagsAtom]

/-! Frontier-indexed annotation relations.

The lower bound is the input frontier, not a requirement that pre-existing
tags be freshly minted.  An annotation may therefore retain ownership tags
below `n`, while every identity tag introduced by the annotation lies in the
half-open interval `[n, n')`.
-/

mutual
  def annotationIdentityTagsValue : AValue → Ownerships
    | .literal tag _ => [tag]
    | .world tag _ => [tag]
    | .quotation tag body _ => tag :: annotationIdentityTagsProgram body

  def annotationIdentityTagsAtom : AAtom → Ownerships
    | .push value => annotationIdentityTagsValue value
    | .quotation body => annotationIdentityTagsProgram body
    | _ => []

  def annotationIdentityTagsProgram : AProgram → Ownerships
    | .empty => []
    | .cons head tail => annotationIdentityTagsAtom head ++ annotationIdentityTagsProgram tail
end

def AnnotationValue (input : Tag) (plain : Value) (annotated : AValue) (output : Tag) : Prop :=
  eraseValue annotated = plain ∧
    input ≤ output ∧
    (∀ tag, tag ∈ annotationIdentityTagsValue annotated →
      tag < input ∨ (input ≤ tag ∧ tag < output)) ∧
    (∀ tag, tag ∈ taggedLinearTagsValue annotated → tag < output)

def AnnotationProgram (input : Tag) (plain : Program) (annotated : AProgram)
    (output : Tag) : Prop :=
    eraseProgram annotated = plain ∧
    input ≤ output ∧
    (∀ tag, tag ∈ annotationIdentityTagsProgram annotated →
      tag < input ∨ (input ≤ tag ∧ tag < output)) ∧
    (∀ tag, tag ∈ taggedLinearTagsProgram annotated → tag < output)

def annotationIdentityTagsValueList : AStack → Ownerships
  | [] => []
  | value :: tail => annotationIdentityTagsValue value ++ annotationIdentityTagsValueList tail

def AnnotationConfig (input : Tag) (plain : Config) (annotated : AConfig) (output : Tag) : Prop :=
    eraseAConfig annotated = plain ∧
    input ≤ output ∧
    (∀ tag, tag ∈ annotationIdentityTagsValueList annotated.stack →
      tag < input ∨ (input ≤ tag ∧ tag < output)) ∧
    (∀ tag, tag ∈ annotationIdentityTagsProgram annotated.program →
      tag < input ∨ (input ≤ tag ∧ tag < output)) ∧
    (∀ tag, tag ∈ taggedLinearTags annotated → tag < output)

theorem annotation_value_erases {input output : Tag} {plain : Value} {annotated : AValue}
    (h : AnnotationValue input plain annotated output) : eraseValue annotated = plain := h.1

theorem annotation_value_advances {input output : Tag} {plain : Value} {annotated : AValue}
    (h : AnnotationValue input plain annotated output) : input ≤ output := h.2.1

theorem annotation_program_erases {input output : Tag} {plain : Program} {annotated : AProgram}
    (h : AnnotationProgram input plain annotated output) : eraseProgram annotated = plain := h.1

theorem annotation_program_advances {input output : Tag} {plain : Program} {annotated : AProgram}
    (h : AnnotationProgram input plain annotated output) : input ≤ output := h.2.1

theorem annotation_config_erases {input output : Tag} {plain : Config} {annotated : AConfig}
    (h : AnnotationConfig input plain annotated output) : eraseAConfig annotated = plain := h.1

theorem annotation_config_advances {input output : Tag} {plain : Config} {annotated : AConfig}
    (h : AnnotationConfig input plain annotated output) : input ≤ output := h.2.1

/-! ### Every value, program and configuration has a tagging

Each function takes the first tag it may use and gives the first it did not.
So a word step can annotate the body it unfolds from its own frontier on, and
the theorems below need nothing of the dictionary but its typing. -/

mutual
  def tagValue : Value → Tag → AValue × Tag
    | .literal c, n => (.literal n c, n)
    | .world s, n => (.world n s, n + 1)
    | .quotation b u, n => (.quotation n (tagProgram b (n + 1)).1 u, (tagProgram b (n + 1)).2)
  def tagAtom : Atom → Tag → AAtom × Tag
    | .push v, n => (.push (tagValue v n).1, (tagValue v n).2)
    | .quotation b, n => (.quotation (tagProgram b n).1, (tagProgram b n).2)
    | .lit c, n => (.lit c, n) | .dup, n => (.dup, n) | .drop, n => (.drop, n)
    | .swap, n => (.swap, n) | .pick d, n => (.pick d, n) | .roll d, n => (.roll d, n)
    | .dip, n => (.dip, n) | .call, n => (.call, n) | .compose, n => (.compose, n)
    | .quote, n => (.quote, n) | .ifThenElse, n => (.ifThenElse, n)
    | .word w, n => (.word w, n) | .prim p, n => (.prim p, n)
  def tagProgram : Program → Tag → AProgram × Tag
    | .empty, n => (.empty, n)
    | .cons a p, n => (.cons (tagAtom a n).1 (tagProgram p (tagAtom a n).2).1, (tagProgram p (tagAtom a n).2).2)
end

def tagStack : Stack → Tag → AStack × Tag
  | [], n => ([], n)
  | v :: V, n => ((tagValue v n).1 :: (tagStack V (tagValue v n).2).1, (tagStack V (tagValue v n).2).2)

/-- The identities in `tags` are distinct and lie in `[n, m)`. -/
def FreshTags (tags : List Nat) (n m : Nat) : Prop :=
  n ≤ m ∧ (∀ t ∈ tags, n ≤ t ∧ t < m) ∧ tags.Nodup

theorem FreshTags.append {a b : List Nat} {n m k : Nat} (h : FreshTags a n m)
    (g : FreshTags b m k) : FreshTags (a ++ b) n k := by
  obtain ⟨h₁, h₂, h₃⟩ := h
  obtain ⟨g₁, g₂, g₃⟩ := g
  refine ⟨Nat.le_trans h₁ g₁, fun t ht => ?_, List.nodup_append.mpr ⟨h₃, g₃, fun x hx y hy e => ?_⟩⟩
  · rcases List.mem_append.mp ht with ht | ht
    · have := h₂ t ht; omega
    · have := g₂ t ht; omega
  · subst e; have := h₂ x hx; have := g₂ x hy; omega

theorem FreshTags.nil (n) : FreshTags [] n n := ⟨Nat.le_refl _, by simp, .nil⟩
theorem FreshTags.one (n) : FreshTags [n] n (n + 1) := ⟨by omega, by simp, by simp⟩
theorem FreshTags.skip {a : List Nat} {n m : Nat} (h : FreshTags a (n + 1) m) : FreshTags a n m :=
  ⟨by have := h.1; omega, fun t ht => by have := h.2.1 t ht; omega, h.2.2⟩

mutual
  theorem tagValue_ok : (v : Value) → (n : Nat) → eraseValue (tagValue v n).1 = v ∧
      FreshTags (taggedLinearTagsValue (tagValue v n).1) n (tagValue v n).2
    | .literal _, n => ⟨rfl, .nil n⟩
    | .world _, n => ⟨rfl, .one n⟩
    | .quotation b u, n => by
        obtain ⟨e, f⟩ := tagProgram_ok b (n + 1)
        refine ⟨by simp [tagValue, eraseValue, e], ?_⟩
        cases u
        · simpa [tagValue, taggedLinearTagsValue] using f.skip
        · simpa [tagValue, taggedLinearTagsValue] using (FreshTags.one n).append f
  theorem tagAtom_ok : (a : Atom) → (n : Nat) → eraseAtom (tagAtom a n).1 = a ∧
      FreshTags (taggedLinearTagsAtom (tagAtom a n).1) n (tagAtom a n).2
    | .push v, n => ⟨by simp [tagAtom, eraseAtom, (tagValue_ok v n).1], (tagValue_ok v n).2⟩
    | .quotation b, n => ⟨by simp [tagAtom, eraseAtom, (tagProgram_ok b n).1], (tagProgram_ok b n).2⟩
    | .lit _, n | .dup, n | .drop, n | .swap, n | .pick _, n | .roll _, n | .dip, n | .call, n
    | .compose, n | .quote, n | .ifThenElse, n | .word _, n | .prim _, n => ⟨rfl, .nil n⟩
  theorem tagProgram_ok : (p : Program) → (n : Nat) → eraseProgram (tagProgram p n).1 = p ∧
      FreshTags (taggedLinearTagsProgram (tagProgram p n).1) n (tagProgram p n).2
    | .empty, n => ⟨rfl, .nil n⟩
    | .cons a p, n => ⟨by simp [tagProgram, eraseProgram, (tagAtom_ok a n).1, (tagProgram_ok p _).1],
        (tagAtom_ok a n).2.append (tagProgram_ok p _).2⟩
end

theorem tagStack_ok : (V : Stack) → (n : Nat) → (tagStack V n).1.map eraseValue = V ∧
    FreshTags (taggedLinearTagsValueList (tagStack V n).1) n (tagStack V n).2
  | [], n => ⟨rfl, .nil n⟩
  | v :: V, n => ⟨by simp [tagStack, (tagValue_ok v n).1, (tagStack_ok V _).1],
      (tagValue_ok v n).2.append (tagStack_ok V _).2⟩

/-- Every configuration has a tagging. -/
theorem tagged_start_exists (config : Config) :
    ∃ annotated : AConfig, eraseAConfig annotated = config ∧ InstrumentedWellFormed annotated := by
  obtain ⟨e₁, f₁⟩ := tagStack_ok config.stack 0
  obtain ⟨e₂, f₂⟩ := tagProgram_ok config.program (tagStack config.stack 0).2
  refine ⟨⟨(tagStack config.stack 0).1, (tagProgram config.program (tagStack config.stack 0).2).1,
    (tagProgram config.program (tagStack config.stack 0).2).2⟩, by simp [eraseAConfig, e₁, e₂], ?_⟩
  have f := f₁.append f₂
  simp only [InstrumentedWellFormed, taggedLinearTags, ← taggedLinearTagsValueList_eq_foldr]
  exact ⟨f.2.2, fun t ht => (f.2.1 t ht).2⟩

/-- Any program is annotated at any frontier, as `InstrumentedStep.word` asks. -/
theorem wordAnnotation_exists (plain : Program) (frontier : Tag) :
    ∃ body frontier', WordAnnotation plain body frontier frontier' :=
  let ⟨erases, fresh⟩ := tagProgram_ok plain frontier
  ⟨_, _, erases, fresh⟩

def PrimitiveTagLift (policy : PrimitiveOwnershipPolicy) (gamma : Gamma) (name : Prim) : Prop :=
  ∀ input residue nextTag specification plainInput plainOutput,
    gamma.primitive name = some specification →
    input.map eraseValue = plainInput →
    specification.delta plainInput = some plainOutput →
    InstrumentedWellFormed
      { stack := input, program := .cons (.prim name) residue, nextTag := nextTag } →
    ∃ output nextTag',
      output.map eraseValue = plainOutput ∧ nextTag ≤ nextTag' ∧
      (∃ specification plainInput plainOutput rowTail retained consumed produced,
        PrimitiveTagContract policy gamma name input output residue
          specification plainInput plainOutput rowTail retained consumed produced
          nextTag nextTag') ∧
      (∀ tag, tag ∈ taggedLinearTagsValueList output → tag < nextTag')

theorem primitive_tag_lift_is_contract
    (h : PrimitiveTagLift policy gamma name) :
    ∀ input residue nextTag specification plainInput plainOutput,
      gamma.primitive name = some specification →
      input.map eraseValue = plainInput →
      specification.delta plainInput = some plainOutput →
      InstrumentedWellFormed
        { stack := input, program := .cons (.prim name) residue, nextTag := nextTag } →
      ∃ output nextTag', ∃ specification plainInput plainOutput rowTail retained consumed produced,
        PrimitiveTagContract policy gamma name input output residue
          specification plainInput plainOutput rowTail retained consumed produced
          nextTag nextTag' := by
  intro input residue nextTag specification plainInput plainOutput hname hin hdelta hwellformed
  rcases h input residue nextTag specification plainInput plainOutput hname hin hdelta
      hwellformed with
    ⟨output, nextTag', _, _, hcontract, _⟩
  exact ⟨output, nextTag', hcontract⟩

mutual
  theorem many_annotated_value_has_no_linear_tags
      {value : AValue} {type : ValueType}
      (htyped : ValueTyping gamma dictionary (eraseValue value) type)
      (hmany : type.usage = .many) :
      taggedLinearTagsValue value = [] := by
    cases value with
    | literal tag literal => rfl
    | world tag payload =>
        cases htyped
        cases hmany
    | quotation tag body usage =>
        cases htyped with
        | quotation hbody =>
            have husage : programUsage (eraseProgram body) = .many := by
              simpa using hmany
            have hbodyTags := many_annotated_program_has_no_linear_tags hbody husage
            have hnotLinear : (Usage.many == Usage.linear) = false := rfl
            simp [taggedLinearTagsValue, husage, hbodyTags, hnotLinear]

  theorem many_annotated_atom_has_no_linear_tags
      {atom : AAtom} {input output : StackType}
      (htyped : AtomTyping gamma dictionary (eraseAtom atom) input output)
      (hmany : atomUsage (eraseAtom atom) = .many) :
      taggedLinearTagsAtom atom = [] := by
    cases atom with
    | lit literal => rfl
    | push value =>
        cases htyped with
        | push hvalue =>
            apply many_annotated_value_has_no_linear_tags hvalue
            rw [← quotationUsage_of_typing hvalue]
            exact hmany
    | quotation body =>
        cases htyped with
        | quotation hbody =>
            exact many_annotated_program_has_no_linear_tags hbody hmany
    | dup | drop | swap | dip | call | compose | quote | ifThenElse | pick | roll | word
    | prim => rfl

  theorem many_annotated_program_has_no_linear_tags
      {program : AProgram} {input output : StackType}
      (htyped : ProgramTyping gamma dictionary (eraseProgram program) input output)
      (hmany : programUsage (eraseProgram program) = .many) :
      taggedLinearTagsProgram program = [] := by
    cases program with
    | empty => rfl
    | cons head tail =>
        cases htyped with
        | cons hhead htail =>
            change usageMeet (atomUsage (eraseAtom head))
              (programUsage (eraseProgram tail)) = .many at hmany
            cases hheadUsage : atomUsage (eraseAtom head) with
            | linear =>
                rw [hheadUsage] at hmany
                change Usage.linear = Usage.many at hmany
                cases hmany
            | many =>
                cases htailUsage : programUsage (eraseProgram tail) with
                | linear =>
                    rw [hheadUsage, htailUsage] at hmany
                    change Usage.linear = Usage.many at hmany
                    cases hmany
                | many =>
                    simp [taggedLinearTagsProgram,
                      many_annotated_atom_has_no_linear_tags hhead hheadUsage,
                      many_annotated_program_has_no_linear_tags htail htailUsage]
end

theorem annotated_stack_pickAt {stack : AStack} {stackType : StackType}
    (typing : StackTyping gamma dictionary (stack.map eraseValue) stackType) :
    ∀ {depth : Nat} {type : ValueType}, stackType.pickAt depth = some type →
      ∃ above value tail, stack = above ++ value :: tail ∧ above.length = depth ∧
        ValueTyping gamma dictionary (eraseValue value) type := by
  induction stack generalizing stackType with
  | nil =>
      cases typing
      intro depth type found; simp [StackType.pickAt] at found
  | cons head tail ih =>
      cases typing with
      | cons valueTyping tailTyping =>
        intro depth type found
        cases depth with
        | zero =>
            simp [StackType.pickAt] at found
            subst found
            exact ⟨[], head, tail, rfl, rfl, valueTyping⟩
        | succ depth =>
            simp only [StackType.pickAt] at found
            rcases ih tailTyping found with ⟨above, value, rest, rfl, rfl, typed⟩
            exact ⟨head :: above, value, rest, rfl, rfl, typed⟩

theorem annotated_stack_rollAt {stack : AStack} {stackType : StackType}
    (typing : StackTyping gamma dictionary (stack.map eraseValue) stackType) :
    ∀ {depth : Nat} {rest : StackType} {type : ValueType},
      stackType.rollAt depth = some (rest, type) →
      ∃ above value tail, stack = above ++ value :: tail ∧ above.length = depth := by
  induction stack generalizing stackType with
  | nil =>
      cases typing
      intro depth rest type found; simp [StackType.rollAt] at found
  | cons head tail ih =>
      cases typing with
      | cons valueTyping tailTyping =>
        intro depth rest type found
        cases depth with
        | zero => exact ⟨[], head, tail, rfl, rfl⟩
        | succ depth =>
            simp only [StackType.rollAt, Option.map_eq_some_iff] at found
            rcases found with ⟨⟨remaining, moved⟩, inner, _⟩
            rcases ih tailTyping inner with ⟨above, value, rest', rfl, rfl⟩
            exact ⟨head :: above, value, rest', rfl, rfl⟩

set_option maxHeartbeats 2000000 in
theorem backward_adequacy
    (hprimitive : ∀ name, PrimitiveTagLift policy gamma name)
    {before after : Config} {annotatedBefore : AConfig}
    (hwellformed : InstrumentedWellFormed annotatedBefore)
    (herases : eraseAConfig annotatedBefore = before)
    (htyped : TypedConfig gamma dictionary before)
    (hstep : HasSuccessor gamma dictionary costs before after) :
    ∃ annotatedAfter,
      InstrumentedStep policy gamma dictionary costs annotatedBefore annotatedAfter ∧
      eraseAConfig annotatedAfter = after ∧
      InstrumentedWellFormed annotatedAfter := by
  subst before
  rcases annotatedBefore with ⟨stack, program, nextTag⟩
  rcases htyped with ⟨stackType, outputType, stackTyping, programTyping⟩
  rcases hstep with ⟨cost, hstep⟩
  cases program with
  | empty => simp [eraseAConfig, eraseProgram, step] at hstep
  | cons head rest =>
      cases programTyping with
      | cons headTyping restTyping =>
        cases head with
        | lit literal =>
            cases headTyping with
            | lit hliteral =>
                simp [eraseAConfig, eraseProgram, eraseAtom, step, hliteral] at hstep
                rcases hstep with ⟨rfl, rfl⟩
                have hisSome : (gamma.literalType literal).isSome = true := by
                  rw [hliteral]
                  rfl
                let annotatedAfter : AConfig :=
                  { stack := .literal nextTag literal :: stack, program := rest,
                    nextTag := nextTag + 1 }
                have hinstrumented : InstrumentedStep policy gamma dictionary costs
                    { stack := stack, program := .cons (.lit literal) rest,
                      nextTag := nextTag }
                    annotatedAfter := by
                  simpa [annotatedAfter] using
                    (InstrumentedStep.lit (gamma := gamma) (dictionary := dictionary)
                      (costs := costs)
                      (config := { stack := stack, program := .empty, nextTag := nextTag })
                      (rest := rest) hisSome nextTag)
                exact ⟨annotatedAfter, hinstrumented, rfl,
                  instrumented_well_formed_preserved_of_step_ownership
                    hwellformed hinstrumented⟩
        | push value =>
            cases headTyping with
            | push hvalue =>
                simp [eraseAConfig, eraseProgram, eraseAtom, step] at hstep
                rcases hstep with ⟨rfl, rfl⟩
                let annotatedAfter : AConfig :=
                  { stack := value :: stack, program := rest, nextTag := nextTag }
                have hinstrumented : InstrumentedStep policy gamma dictionary costs
                    { stack := stack, program := .cons (.push value) rest,
                      nextTag := nextTag }
                    annotatedAfter := .push
                exact ⟨annotatedAfter, hinstrumented, rfl,
                  instrumented_well_formed_preserved_of_step_ownership
                    hwellformed hinstrumented⟩
        | quotation body =>
            cases headTyping with
            | quotation hbody =>
                simp [eraseAConfig, eraseProgram, eraseAtom, step] at hstep
                rcases hstep with ⟨rfl, rfl⟩
                let annotatedAfter := aQuotationTarget stack body rest nextTag
                have hinstrumented : InstrumentedStep policy gamma dictionary costs
                    (aQuotationSource stack body rest nextTag) annotatedAfter :=
                  .quotation
                exact ⟨annotatedAfter, hinstrumented, rfl,
                  instrumented_well_formed_preserved_of_step_ownership
                    hwellformed hinstrumented⟩
        | dup =>
            cases headTyping with
            | dup hmany =>
                cases stack with
                | nil => cases stackTyping
                | cons value tail =>
                    cases stackTyping with
                    | cons valueTyping tailTyping =>
                        simp [eraseAConfig, eraseProgram, eraseAtom, step] at hstep
                        rcases hstep with ⟨rfl, rfl⟩
                        have htags := many_annotated_value_has_no_linear_tags
                          valueTyping hmany
                        let annotatedAfter : AConfig :=
                          { stack := value :: value :: tail, program := rest,
                            nextTag := nextTag }
                        have hinstrumented : InstrumentedStep policy gamma dictionary costs
                            { stack := value :: tail, program := .cons .dup rest,
                              nextTag := nextTag }
                            annotatedAfter := .dup htags
                        exact ⟨annotatedAfter, hinstrumented, rfl,
                          instrumented_well_formed_preserved_of_step_ownership
                            hwellformed hinstrumented⟩
        | drop =>
            cases headTyping with
            | drop hmany =>
                cases stack with
                | nil => cases stackTyping
                | cons value tail =>
                    cases stackTyping with
                    | cons valueTyping tailTyping =>
                        simp [eraseAConfig, eraseProgram, eraseAtom, step] at hstep
                        rcases hstep with ⟨rfl, rfl⟩
                        have htags := many_annotated_value_has_no_linear_tags
                          valueTyping hmany
                        let annotatedAfter : AConfig :=
                          { stack := tail, program := rest, nextTag := nextTag }
                        have hinstrumented : InstrumentedStep policy gamma dictionary costs
                            { stack := value :: tail, program := .cons .drop rest,
                              nextTag := nextTag }
                            annotatedAfter := .drop htags
                        exact ⟨annotatedAfter, hinstrumented, rfl,
                          instrumented_well_formed_preserved_of_step_ownership
                            hwellformed hinstrumented⟩
        | swap =>
            cases headTyping with
            | swap =>
                cases stack with
                | nil => cases stackTyping
                | cons second tail₁ =>
                    cases stackTyping with
                    | cons secondTyping tailTyping =>
                        cases tail₁ with
                        | nil => cases tailTyping
                        | cons first tail =>
                            cases tailTyping with
                            | cons firstTyping tailTyping =>
                                simp [eraseAConfig, eraseProgram, eraseAtom, step] at hstep
                                rcases hstep with ⟨rfl, rfl⟩
                                let annotatedAfter : AConfig :=
                                  { stack := first :: second :: tail, program := rest,
                                    nextTag := nextTag }
                                have hinstrumented : InstrumentedStep policy gamma dictionary costs
                                    { stack := second :: first :: tail,
                                      program := .cons .swap rest, nextTag := nextTag }
                                    annotatedAfter := .swap
                                exact ⟨annotatedAfter, hinstrumented, rfl,
                                  instrumented_well_formed_preserved_of_step_ownership
                                    hwellformed hinstrumented⟩
        | pick depth =>
            cases headTyping with
            | pick hpick hmany =>
                rcases annotated_stack_pickAt stackTyping hpick with
                  ⟨above, value, tail, rfl, rfl, valueTyping⟩
                simp only [eraseAConfig, eraseProgram, eraseAtom, step,
                  erased_getElem_middle, Option.some.injEq, StepResult.stepped.injEq] at hstep
                rcases hstep with ⟨rfl, rfl⟩
                have htags := many_annotated_value_has_no_linear_tags valueTyping hmany
                let annotatedAfter : AConfig :=
                  { stack := value :: (above ++ value :: tail), program := rest,
                    nextTag := nextTag }
                have hinstrumented : InstrumentedStep policy gamma dictionary costs
                    { stack := above ++ value :: tail,
                      program := .cons (.pick above.length) rest, nextTag := nextTag }
                    annotatedAfter := .pick htags
                exact ⟨annotatedAfter, hinstrumented, by simp [annotatedAfter, eraseAConfig],
                  instrumented_well_formed_preserved_of_step_ownership
                    hwellformed hinstrumented⟩
        | roll depth =>
            cases headTyping with
            | roll hroll =>
                rcases annotated_stack_rollAt stackTyping hroll with
                  ⟨above, value, tail, rfl, rfl⟩
                simp only [eraseAConfig, eraseProgram, eraseAtom, step,
                  erased_rollOut_middle, StepResult.stepped.injEq] at hstep
                rcases hstep with ⟨rfl, rfl⟩
                let annotatedAfter : AConfig :=
                  { stack := value :: (above ++ tail), program := rest,
                    nextTag := nextTag }
                have hinstrumented : InstrumentedStep policy gamma dictionary costs
                    { stack := above ++ value :: tail,
                      program := .cons (.roll above.length) rest, nextTag := nextTag }
                    annotatedAfter := .roll
                exact ⟨annotatedAfter, hinstrumented, by simp [annotatedAfter, eraseAConfig],
                  instrumented_well_formed_preserved_of_step_ownership
                    hwellformed hinstrumented⟩
        | call =>
            cases headTyping with
            | call =>
                cases stack with
                | nil => cases stackTyping
                | cons quotation tail =>
                    cases stackTyping with
                    | cons quotationTyping tailTyping =>
                        cases quotation with
                        | literal tag literal => cases quotationTyping
                        | world tag payload => cases quotationTyping
                        | quotation tag body usage =>
                            cases quotationTyping with
                            | quotation bodyTyping =>
                                simp [eraseAConfig, eraseProgram, eraseAtom, eraseValue, step] at hstep
                                rcases hstep with ⟨rfl, rfl⟩
                                let annotatedAfter : AConfig :=
                                  { stack := tail, program := AProgram.append body rest,
                                    nextTag := nextTag }
                                have hinstrumented : InstrumentedStep policy gamma dictionary costs
                                    { stack := .quotation tag body (programUsage (eraseProgram body)) :: tail,
                                      program := .cons .call rest, nextTag := nextTag }
                                    annotatedAfter := .call
                                exact ⟨annotatedAfter, hinstrumented,
                                  by simp [annotatedAfter, eraseAConfig, eraseProgram_append],
                                  instrumented_well_formed_preserved_of_step_ownership
                                    hwellformed hinstrumented⟩
        | dip =>
            cases headTyping with
            | dip =>
                cases stack with
                | nil => cases stackTyping
                | cons quotation tail₁ =>
                    cases stackTyping with
                    | cons quotationTyping tailTyping =>
                        cases tail₁ with
                        | nil => cases tailTyping
                        | cons value tail =>
                            cases tailTyping with
                            | cons valueTyping tailTyping =>
                                cases quotation with
                                | literal tag literal => cases quotationTyping
                                | world tag payload => cases quotationTyping
                                | quotation tag body usage =>
                                    cases quotationTyping with
                                    | quotation bodyTyping =>
                                        simp [eraseAConfig, eraseProgram, eraseAtom, eraseValue, step] at hstep
                                        rcases hstep with ⟨rfl, rfl⟩
                                        let annotatedAfter : AConfig :=
                                          { stack := tail,
                                            program := AProgram.append body
                                              (.cons (.push value) rest),
                                            nextTag := nextTag }
                                        have hinstrumented :
                                            InstrumentedStep policy gamma dictionary costs
                                              { stack := .quotation tag body
                                                  (programUsage (eraseProgram body)) :: value :: tail,
                                                program := .cons .dip rest,
                                                nextTag := nextTag }
                                              annotatedAfter := .dip
                                        exact ⟨annotatedAfter, hinstrumented,
                                          by simp [annotatedAfter, eraseAConfig,
                                            eraseProgram_append, eraseProgram, eraseAtom],
                                          instrumented_well_formed_preserved_of_step_ownership
                                            hwellformed hinstrumented⟩
        | compose =>
            cases headTyping with
            | compose =>
                cases stack with
                | nil => cases stackTyping
                | cons secondQuotation tail₁ =>
                    cases stackTyping with
                    | cons secondTyping tailTyping =>
                        cases tail₁ with
                        | nil => cases tailTyping
                        | cons firstQuotation tail =>
                            cases tailTyping with
                            | cons firstTyping tailTyping =>
                                cases secondQuotation with
                                | literal tag literal => cases secondTyping
                                | world tag payload => cases secondTyping
                                | quotation tag₂ second usage₂ =>
                                    cases secondTyping with
                                    | quotation secondBodyTyping =>
                                      cases firstQuotation with
                                      | literal tag literal => cases firstTyping
                                      | world tag payload => cases firstTyping
                                      | quotation tag₁ first usage₁ =>
                                        cases firstTyping with
                                        | quotation firstBodyTyping =>
                                          simp [eraseAConfig, eraseProgram, eraseAtom, eraseValue, step] at hstep
                                          rcases hstep with ⟨rfl, rfl⟩
                                          let annotatedAfter : AConfig :=
                                            { stack := .quotation nextTag
                                                (AProgram.append first second)
                                                (if programUsage (eraseProgram first) == .linear ||
                                                  programUsage (eraseProgram second) == .linear
                                                  then .linear else .many) :: tail,
                                              program := rest, nextTag := nextTag + 1 }
                                          have hinstrumented :
                                              InstrumentedStep policy gamma dictionary costs
                                                { stack := .quotation tag₂ second
                                                    (programUsage (eraseProgram second)) ::
                                                    .quotation tag₁ first
                                                      (programUsage (eraseProgram first)) :: tail,
                                                  program := .cons .compose rest,
                                                  nextTag := nextTag }
                                                annotatedAfter := .compose
                                          exact ⟨annotatedAfter, hinstrumented,
                                            by simp [annotatedAfter, eraseAConfig, eraseValue,
                                              eraseProgram_append],
                                            instrumented_well_formed_preserved_of_step_ownership
                                              hwellformed hinstrumented⟩
        | quote =>
            cases headTyping with
            | quote =>
                cases stack with
                | nil => cases stackTyping
                | cons value tail =>
                    cases stackTyping with
                    | cons valueTyping tailTyping =>
                        simp [eraseAConfig, eraseProgram, eraseAtom, step] at hstep
                        rcases hstep with ⟨rfl, rfl⟩
                        let annotatedAfter : AConfig :=
                          { stack := .quotation nextTag (.cons (.push value) .empty)
                              (quotationUsage (eraseValue value)) :: tail,
                            program := rest, nextTag := nextTag + 1 }
                        have hinstrumented : InstrumentedStep policy gamma dictionary costs
                            { stack := value :: tail, program := .cons .quote rest,
                              nextTag := nextTag }
                            annotatedAfter := .quote
                        exact ⟨annotatedAfter, hinstrumented, rfl,
                          instrumented_well_formed_preserved_of_step_ownership
                            hwellformed hinstrumented⟩
        | ifThenElse =>
            cases headTyping with
            | ifThenElse =>
                cases stack with
                | nil => cases stackTyping
                | cons falseQuotation tail₁ =>
                    cases stackTyping with
                    | cons falseTyping tailTyping =>
                        cases tail₁ with
                        | nil => cases tailTyping
                        | cons trueQuotation tail₂ =>
                            cases tailTyping with
                            | cons trueTyping tailTyping =>
                                cases tail₂ with
                                | nil => cases tailTyping
                                | cons conditionValue tail =>
                                    cases tailTyping with
                                    | cons conditionTyping tailTyping =>
                                      cases falseQuotation with
                                      | literal tag literal => cases falseTyping
                                      | world tag payload => cases falseTyping
                                      | quotation falseTag falseBranch falseUsage =>
                                        rcases valueTyping_quotation_inv falseTyping with
                                          ⟨hfalseStored, hfalseType, falseBodyTyping⟩
                                        have hfalseUsage : falseUsage = .many :=
                                          hfalseStored.trans hfalseType.symm
                                        cases hfalseUsage
                                        cases trueQuotation with
                                        | literal tag literal => cases trueTyping
                                        | world tag payload => cases trueTyping
                                        | quotation trueTag trueBranch trueUsage =>
                                          rcases valueTyping_quotation_inv trueTyping with
                                            ⟨htrueStored, htrueType, trueBodyTyping⟩
                                          have htrueUsage : trueUsage = .many :=
                                            htrueStored.trans htrueType.symm
                                          cases htrueUsage
                                          cases conditionValue with
                                          | world tag payload => cases conditionTyping
                                          | quotation tag body usage => cases conditionTyping
                                          | literal conditionTag literal =>
                                            cases literal with
                                            | int value =>
                                                simp [eraseAConfig, eraseProgram, eraseAtom,
                                                  eraseValue, step] at hstep
                                            | unit =>
                                                simp [eraseAConfig, eraseProgram, eraseAtom,
                                                  eraseValue, step] at hstep
                                            | seq element items =>
                                                simp [eraseAConfig, eraseProgram, eraseAtom,
                                                  eraseValue, step] at hstep
                                            | node type case fields =>
                                                simp [eraseAConfig, eraseProgram, eraseAtom,
                                                  eraseValue, step] at hstep
                                            | text bytes =>
                                                simp [eraseAConfig, eraseProgram, eraseAtom,
                                                  eraseValue, step] at hstep
                                            | bool condition =>
                                                simp [eraseAConfig, eraseProgram, eraseAtom,
                                                  eraseValue, step] at hstep
                                                rcases hstep with ⟨rfl, rfl⟩
                                                let annotatedAfter : AConfig :=
                                                  { stack := tail,
                                                    program := AProgram.append
                                                      (if condition then trueBranch
                                                        else falseBranch) rest,
                                                    nextTag := nextTag }
                                                have htrueEmpty :
                                                    taggedLinearTagsProgram trueBranch = [] :=
                                                  many_annotated_program_has_no_linear_tags
                                                    trueBodyTyping htrueStored.symm
                                                have hfalseEmpty :
                                                    taggedLinearTagsProgram falseBranch = [] :=
                                                  many_annotated_program_has_no_linear_tags
                                                    falseBodyTyping hfalseStored.symm
                                                have hinstrumented :
                                                    InstrumentedStep policy gamma dictionary costs
                                                      { stack := .quotation falseTag falseBranch .many ::
                                                          .quotation trueTag trueBranch .many ::
                                                          .literal conditionTag (.bool condition) :: tail,
                                                        program := .cons .ifThenElse rest,
                                                        nextTag := nextTag }
                                                      annotatedAfter := .ifThenElse htrueEmpty hfalseEmpty
                                                exact ⟨annotatedAfter, hinstrumented,
                                                  by cases condition <;>
                                                    simp [annotatedAfter, eraseAConfig,
                                                      eraseProgram_append],
                                                  instrumented_well_formed_preserved_of_step_ownership
                                                    hwellformed hinstrumented⟩
        | word name =>
            cases headTyping with
            | word hword =>
                rcases hword with ⟨entry, σ, hentry, hinput, houtput⟩
                simp [eraseAConfig, eraseProgram, eraseAtom, step, hentry] at hstep
                rcases hstep with ⟨rfl, rfl⟩
                rcases wordAnnotation_exists entry.body nextTag with
                  ⟨body, nextTag', hannotation⟩
                let annotatedAfter : AConfig :=
                  { stack := stack, program := AProgram.append body rest,
                    nextTag := nextTag' }
                have hinstrumented : InstrumentedStep policy gamma dictionary costs
                    { stack := stack, program := .cons (.word name) rest,
                      nextTag := nextTag }
                    annotatedAfter := .word ⟨entry, hentry, hannotation⟩
                exact ⟨annotatedAfter, hinstrumented,
                  by simp [annotatedAfter, eraseAConfig, eraseProgram_append,
                    hannotation.1],
                  instrumented_well_formed_preserved_of_step_ownership
                    hwellformed hinstrumented⟩
        | prim primitive =>
            cases headTyping with
            | prim hname =>
                rcases hname with ⟨specification, σ, hname, hinput, houtput⟩
                cases hdelta : specification.delta (stack.map eraseValue) with
                | none =>
                    simp [eraseAConfig, eraseProgram, eraseAtom, step,
                      hname, hdelta] at hstep
                | some plainOutput =>
                    simp [eraseAConfig, eraseProgram, eraseAtom, step,
                      hname, hdelta] at hstep
                    rcases hstep with ⟨rfl, rfl⟩
                    rcases hprimitive primitive stack rest nextTag specification
                      (stack.map eraseValue) plainOutput hname rfl hdelta
                      hwellformed with
                      ⟨output, nextTag', houtput, hmonotone, hcontract, hfrontier⟩
                    let annotatedAfter : AConfig :=
                      { stack := output, program := rest, nextTag := nextTag' }
                    have hinstrumented : InstrumentedStep policy gamma dictionary costs
                        { stack := stack, program := .cons (.prim primitive) rest,
                          nextTag := nextTag }
                        annotatedAfter := .prim
                          (specification := specification)
                          (plainInput := stack.map eraseValue)
                          (plainOutput := plainOutput)
                          (rowTail := []) (retained := []) (consumed := []) (produced := [])
                          hcontract
                    exact ⟨annotatedAfter, hinstrumented,
                      by simp [annotatedAfter, eraseAConfig, houtput],
                      instrumented_well_formed_preserved_of_step_ownership
                        hwellformed hinstrumented⟩

set_option maxHeartbeats 2000000 in
theorem trace_backward_adequacy
    (policy : PrimitiveOwnershipPolicy)
    (hprimitive : ∀ name, PrimitiveTagLift policy gamma name)
    (hdictionaryTyped : DictionaryWellTyped gamma dictionary)
    (hprimitivesPreserve : PrimitivesPreserve gamma dictionary)
    {start : Config} {configs : List Config} {annotatedStart : AConfig}
    (hwellformed : InstrumentedWellFormed annotatedStart)
    (herases : eraseAConfig annotatedStart = start)
    (htyped : TypedConfig gamma dictionary start)
    (htrace : Trace gamma dictionary costs start configs) :
    ∃ annotatedConfigs,
      InstrumentedTrace policy gamma dictionary costs annotatedStart annotatedConfigs ∧
      annotatedConfigs.map eraseAConfig = configs ∧
      (∀ config, config ∈ annotatedConfigs → InstrumentedWellFormed config) := by
  induction configs generalizing start annotatedStart with
  | nil =>
      exact ⟨[], trivial, rfl, fun _ hmem => False.elim (List.not_mem_nil hmem)⟩
  | cons next rest ih =>
      rcases htrace with ⟨hstep, hrest⟩
      rcases backward_adequacy hprimitive hwellformed herases htyped hstep with
        ⟨annotatedNext, hinstrumented, hnextErases, hnextWellFormed⟩
      have hnextTyped : TypedConfig gamma dictionary next :=
        preservation gamma dictionary costs hdictionaryTyped hprimitivesPreserve htyped hstep
      rcases ih hnextWellFormed hnextErases hnextTyped hrest with
        ⟨annotatedRest, hinstrumentedRest, hrestErases, hrestWellFormed⟩
      exact ⟨annotatedNext :: annotatedRest,
        ⟨hinstrumented, hinstrumentedRest⟩,
        by simp [hnextErases, hrestErases],
        by
          intro config hmem
          rcases List.mem_cons.mp hmem with rfl | hmem
          · exact hnextWellFormed
          · exact hrestWellFormed config hmem⟩

/-! ### The primitives of `standardGamma`

One proof for each shape of primitive covers every key, the I/O primitives
included. -/

/-- No primitive of `standardGamma` consumes or produces a linear value: a
`World` it takes comes back under the same tag. -/
def standardPolicy : PrimitiveOwnershipPolicy where
  authorised _ consumed produced := consumed = [] ∧ produced = []

theorem taggedLinearTagsValueList_append (left right : AStack) :
    taggedLinearTagsValueList (left ++ right) =
      taggedLinearTagsValueList left ++ taggedLinearTagsValueList right := by
  simp [taggedLinearTagsValueList_eq_flatMap, List.flatMap_append]

theorem taggedLiterals_no_tags (values : List (Tag × Literal)) :
    taggedLinearTagsValueList (taggedLiterals values) = [] := by
  induction values with
  | nil => rfl
  | cons value _ ih =>
      simpa [taggedLiterals, taggedLinearTagsValueList, taggedLinearTagsValue] using ih

theorem taggedLiterals_erase (tag : Tag) (literals : List Literal) :
    (taggedLiterals (literals.map fun literal => (tag, literal))).map eraseValue =
      literals.map .literal := by
  simp [taggedLiterals, Function.comp_def, eraseValue]

theorem filter_contains_self (tags : Ownerships) :
    tags.filter (fun tag => ownershipContains tags tag) = tags :=
  List.filter_eq_self.mpr fun _ member => ownershipContains_eq_true_iff_mem.mpr member

/-- A primitive step that leaves the stack's linear tags as they were retains
every tag, consumes none and produces none. -/
theorem retaining_tag_contract {name : Prim} {specification : PrimitiveSpec}
    {input output : AStack} {residue : AProgram} {nextTag : Tag}
    (found : gamma.primitive name = some specification)
    (same : taggedLinearTagsValueList output = taggedLinearTagsValueList input)
    (delta : specification.delta (input.map eraseValue) = some (output.map eraseValue))
    (contract : PrimitiveStackContract input output)
    (authorised : policy.authorised name [] [])
    (wellFormed : InstrumentedWellFormed
      { stack := input, program := .cons (.prim name) residue, nextTag := nextTag }) :
    (∃ specification plainInput plainOutput rowTail retained consumed produced,
      PrimitiveTagContract policy gamma name input output residue
        specification plainInput plainOutput rowTail retained consumed produced
        nextTag nextTag) ∧
    (∀ tag, tag ∈ taggedLinearTagsValueList output → tag < nextTag) := by
  have tags : taggedLinearTags
      { stack := input, program := .cons (.prim name) residue, nextTag := nextTag } =
      taggedLinearTagsValueList input ++ taggedLinearTagsProgram residue := by
    simp only [taggedLinearTags, taggedLinearTagsProgram, taggedLinearTagsAtom, List.nil_append]
    rw [← taggedLinearTagsValueList_eq_foldr]
  unfold InstrumentedWellFormed at wellFormed
  rw [tags] at wellFormed
  refine ⟨⟨specification, input.map eraseValue, output.map eraseValue, [],
    taggedLinearTagsValueList input, [], [], ?_⟩, ?_⟩
  · exact
      { name_resolves := found
        input_erases := rfl
        delta := delta
        output_erases := rfl
        input_partition := by simp
        output_partition := by simp [same]
        retained_nodup := (nodup_append_constructive.mp wellFormed.1).1
        consumed_nodup := List.nodup_nil
        produced_nodup := List.nodup_nil
        retained_exact := by simp [same]
        consumed_exact := by simp [same]
        produced_exact := by simp [same]
        retained_unchanged := by rw [same, filter_contains_self]
        consumed_absent := by simp
        produced_fresh := by simp
        output_residue_nodup := by rw [same]; exact wellFormed.1
        frontier_monotone := Nat.le_refl _
        row_tail_retained := by simp
        stack_contract := contract
        authorised := authorised }
  · intro tag member
    rw [same] at member
    exact wellFormed.2 tag (List.mem_append_left _ member)

theorem splitTop_append : ∀ {count : Nat} {stack top rest : Stack},
    splitTop count stack = some (top, rest) → stack = top ++ rest
  | 0, _, _, _, h => by cases h; rfl
  | _ + 1, [], _, _, h => by cases h
  | count + 1, value :: tail, _, _, h => by
      simp only [splitTop] at h
      split at h
      · rename_i split; cases h; rw [splitTop_append split]; rfl
      · cases h

/-- Annotated values that erase to data are annotated data. -/
theorem taggedLiterals_of_literals? : ∀ {values : AStack} {literals : List Literal},
    literals? (values.map eraseValue) = some literals →
    ∃ arguments, values = taggedLiterals arguments
  | [], _, _ => ⟨[], rfl⟩
  | .literal tag literal :: values, _, h => by
      simp only [List.map_cons, eraseValue, literals?] at h
      split at h
      · rename_i read
        obtain ⟨arguments, rfl⟩ := taggedLiterals_of_literals? read
        exact ⟨(tag, literal) :: arguments, rfl⟩
      · cases h
  | .world .. :: _, _, h => by simp [eraseValue, literals?] at h
  | .quotation .. :: _, _, h => by simp [eraseValue, literals?] at h

/-- Annotated values that erase to data above a `World` are annotated data
above a `World` with some tag. -/
theorem taggedLiterals_of_literalsOnWorld? : ∀ {values : AStack} {literals : List Literal}
    {state : Firth.World.State},
    literalsOnWorld? (values.map eraseValue) = some (literals, state) →
    ∃ arguments tag, values = taggedLiterals arguments ++ [.world tag state]
  | [], _, _, h => by simp [literalsOnWorld?] at h
  | [.world tag _], _, _, h => by
      simp only [List.map_cons, List.map_nil, eraseValue, literalsOnWorld?, Option.some.injEq,
        Prod.mk.injEq] at h
      obtain ⟨-, rfl⟩ := h
      exact ⟨[], tag, rfl⟩
  | .literal tag literal :: values, _, _, h => by
      simp only [List.map_cons, eraseValue, literalsOnWorld?] at h
      split at h
      · rename_i read
        simp only [Option.some.injEq, Prod.mk.injEq] at h
        obtain ⟨-, rfl⟩ := h
        obtain ⟨arguments, world, rfl⟩ := taggedLiterals_of_literalsOnWorld? read
        exact ⟨(tag, literal) :: arguments, world, rfl⟩
      · cases h
  | .world .. :: _ :: _, _, _, h => by simp [eraseValue, literalsOnWorld?] at h
  | .quotation .. :: _, _, _, h => by simp [eraseValue, literalsOnWorld?] at h

theorem DataPrim.tagLift {name : Prim} {primitive : DataPrim}
    (found : gamma.primitive name = some primitive.toSpec)
    (authorised : policy.authorised name [] []) : PrimitiveTagLift policy gamma name := by
  intro input residue nextTag specification _ plainOutput resolved erased delta wellFormed
  cases found.symm.trans resolved
  subst erased
  have computed := delta
  simp only [PrimitiveSpec.delta, DataPrim.toSpec] at computed
  split at computed
  · rename_i split
    obtain ⟨top, rest, rfl, topErased, restErased⟩ :=
      List.map_eq_append_iff.mp (splitTop_append split)
    subst topErased; subst restErased
    split at computed
    · rename_i read
      obtain ⟨arguments, rfl⟩ := taggedLiterals_of_literals? read
      simp only [Option.map_map, Option.map_eq_some_iff, Function.comp_def] at computed
      obtain ⟨results, -, rfl⟩ := computed
      let output := taggedLiterals (results.map fun literal => (nextTag, literal)) ++ rest
      have erases : output.map eraseValue = results.map .literal ++ rest.map eraseValue := by
        simp only [output, List.map_append, taggedLiterals_erase]
      have lifted := retaining_tag_contract (output := output) resolved
        (by simp [output, taggedLinearTagsValueList_append, taggedLiterals_no_tags])
        (by rw [erases]; exact delta) (.data _ _ _) authorised wellFormed
      exact ⟨output, nextTag, erases, Nat.le_refl _, lifted.1, lifted.2⟩
    · cases computed
  · cases computed

theorem IoPrim.tagLift {name : Prim} {primitive : IoPrim}
    (found : gamma.primitive name = some primitive.toSpec)
    (authorised : policy.authorised name [] []) : PrimitiveTagLift policy gamma name := by
  intro input residue nextTag specification _ plainOutput resolved erased delta wellFormed
  cases found.symm.trans resolved
  subst erased
  have computed := delta
  simp only [PrimitiveSpec.delta, IoPrim.toSpec] at computed
  split at computed
  · rename_i split
    obtain ⟨top, rest, rfl, topErased, restErased⟩ :=
      List.map_eq_append_iff.mp (splitTop_append split)
    subst topErased; subst restErased
    split at computed
    · rename_i read
      obtain ⟨arguments, tag, rfl⟩ := taggedLiterals_of_literalsOnWorld? read
      simp only [Option.map_map, Option.map_eq_some_iff, Function.comp_def] at computed
      obtain ⟨⟨after, results⟩, -, rfl⟩ := computed
      let output := taggedLiterals (results.map fun literal => (nextTag, literal)) ++
        .world tag after :: rest
      have erases : output.map eraseValue =
          results.map .literal ++ [.world after] ++ rest.map eraseValue := by
        simp only [output, List.map_append, taggedLiterals_erase, List.map_cons, eraseValue,
          List.append_assoc, List.singleton_append]
      have lifted := retaining_tag_contract (output := output) resolved
        (by simp [output, taggedLinearTagsValueList_append, taggedLiterals_no_tags,
          taggedLinearTagsValueList, taggedLinearTagsValue])
        (by rw [erases]; exact delta)
        (by simpa [output] using PrimitiveStackContract.io arguments _ tag _ after rest)
        authorised wellFormed
      exact ⟨output, nextTag, erases, Nat.le_refl _, lifted.1, lifted.2⟩
    · cases computed
  · cases computed

variable {decls : Decls}

/-- Every primitive of `standardGamma` has a tagged step for each of its
steps, and that step retains every linear value. -/
theorem standardGamma_primitiveTagLift (name : Prim) :
    PrimitiveTagLift standardPolicy (standardGamma decls) name := by
  cases found : standardPrimitive decls name with
  | none =>
      intro _ _ _ specification _ _ resolved
      exact absurd (resolved.symm.trans found) (by simp)
  | some specification =>
      have resolves := found
      unfold standardPrimitive at found
      split at found
      · obtain rfl := Option.some.inj found
        exact IoPrim.tagLift resolves ⟨rfl, rfl⟩
      · obtain ⟨primitive, -, rfl⟩ := Option.map_eq_some_iff.mp found
        exact DataPrim.tagLift resolves ⟨rfl, rfl⟩

/-- Every run of the reference runner's registry from a well-typed
configuration is the erasure of a tagged run, so the linearity theorems above
apply to it, primitive and I/O steps included. -/
theorem standardGamma_trace_backward_adequacy
    (hdictionaryTyped : DictionaryWellTyped (standardGamma decls) dictionary)
    {start : Config} {configs : List Config} {annotatedStart : AConfig}
    (hwellformed : InstrumentedWellFormed annotatedStart)
    (herases : eraseAConfig annotatedStart = start)
    (htyped : TypedConfig (standardGamma decls) dictionary start)
    (htrace : Trace (standardGamma decls) dictionary costs start configs) :
    ∃ annotatedConfigs,
      InstrumentedTrace standardPolicy (standardGamma decls) dictionary costs annotatedStart
        annotatedConfigs ∧
      annotatedConfigs.map eraseAConfig = configs ∧
      (∀ config, config ∈ annotatedConfigs → InstrumentedWellFormed config) :=
  trace_backward_adequacy standardPolicy standardGamma_primitiveTagLift hdictionaryTyped
    (standardGamma_primitivesWellFormed dictionary).1 hwellformed herases htyped htrace

/-! ### Linearity of the interpreter's runs

The theorems above are about tagged runs. Those here are about a program, its
dictionary and its run. -/

theorem trace_typed {gamma : Gamma} {dictionary : Dictionary} {costs : CostTable}
    (dictionaryTyped : DictionaryWellTyped gamma dictionary)
    (primitives : PrimitivesPreserve gamma dictionary) :
    ∀ {configs : List Config} {start : Config}, TypedConfig gamma dictionary start →
      Trace gamma dictionary costs start configs →
        ∀ config ∈ start :: configs, TypedConfig gamma dictionary config
  | [], _, typed, _ => by simpa using typed
  | _ :: _, _, typed, ⟨first, rest⟩ => by
      have next := preservation gamma dictionary costs dictionaryTyped primitives typed first
      intro config mem
      rcases List.mem_cons.mp mem with rfl | mem
      · exact typed
      · exact trace_typed dictionaryTyped primitives next rest config mem

/-- A typed stack of values that are all `many` has no linear tag. -/
theorem many_stack_no_tags {gamma : Gamma} {dictionary : Dictionary} :
    ∀ {stack : AStack} {stackType : StackType},
      StackTyping gamma dictionary (stack.map eraseValue) stackType →
      (∀ value ∈ stack.map eraseValue, quotationUsage value = .many) →
        taggedLinearTagsValueList stack = []
  | [], _, _, _ => rfl
  | value :: tail, _, typing, many => by
      cases typing with
      | cons valueTyping tailTyping =>
        have head := many_annotated_value_has_no_linear_tags valueTyping
          ((quotationUsage_of_typing valueTyping).symm.trans (many _ (by simp)))
        have rest := many_stack_no_tags tailTyping fun v mem => many v (by simp [mem])
        simp [taggedLinearTagsValueList, head, rest]

/-- A typed stack whose one linear value is a `World` has one linear tag. -/
theorem world_stack_one_tag {gamma : Gamma} {dictionary : Dictionary} :
    ∀ {above : Stack} {stack : AStack} {stackType : StackType} {state : Firth.World.State}
      {below : Stack}, StackTyping gamma dictionary (stack.map eraseValue) stackType →
      stack.map eraseValue = above ++ .world state :: below →
      (∀ value ∈ above ++ below, quotationUsage value = .many) →
        ∃ world, taggedLinearTagsValueList stack = [world]
  | _, [], _, _, _, _, shape, _ => by simp at shape
  | [], value :: tail, _, _, _, typing, shape, many => by
      obtain ⟨isWorld, rfl⟩ := List.cons.inj shape
      cases typing with
      | cons _ tailTyping =>
        cases value <;> simp [eraseValue] at isWorld
        rename_i tag _ _
        exact ⟨tag, by simp [taggedLinearTagsValueList, taggedLinearTagsValue,
          many_stack_no_tags tailTyping many]⟩
  | _ :: above, value :: tail, _, _, _, typing, shape, many => by
      obtain ⟨rfl, rest⟩ := List.cons.inj shape
      cases typing with
      | cons valueTyping tailTyping =>
        obtain ⟨world, one⟩ := world_stack_one_tag (above := above) tailTyping rest
          fun v mem => many v (by simp only [List.cons_append, List.mem_cons]; exact .inr mem)
        have head := many_annotated_value_has_no_linear_tags valueTyping
          ((quotationUsage_of_typing valueTyping).symm.trans (many _ (by simp)))
        exact ⟨world, by simp [taggedLinearTagsValueList, head, one]⟩

/-- The last configuration of a run, the start if the run has no step. -/
def Last (configs : List α) (last : α) : Prop := configs.getLast? = some last

theorem Last.traceLast : ∀ {configs : List AConfig} {first terminal : AConfig},
    Last (first :: configs) terminal → configs ≠ [] → TraceLast configs terminal
  | [], _, _, _, steps => absurd rfl steps
  | [_], _, _, last, _ => by cases last; exact .single
  | head :: next :: rest, first, _, last, _ =>
      .cons (Last.traceLast (configs := next :: rest) (first := head) (by simpa [Last] using last) (by simp))

/-- Every linear value a run ever held is live at its end or was consumed. -/
theorem born_live_or_consumed {policy : PrimitiveOwnershipPolicy} {gamma : Gamma}
    {dictionary : Dictionary} {costs : CostTable} {start terminal : AConfig} {configs : List AConfig}
    (wellFormed : InstrumentedWellFormed start)
    (trace : InstrumentedTrace policy gamma dictionary costs start configs)
    (last : Last (start :: configs) terminal) :
    ∀ tag ∈ bornTags start configs,
      tag ∈ taggedLinearTags terminal ∨ tag ∈ traceConsumed (start :: configs) := by
  cases configs with
  | nil => cases last; intro tag born; exact .inl (by simpa [bornTags, traceProduced] using born)
  | cons => exact born_tag_survives_or_consumed wellFormed trace (last.traceLast (by simp))

/-- A linear value that is live at the end of a run was not consumed in it. -/
theorem live_not_consumed {policy : PrimitiveOwnershipPolicy} {gamma : Gamma}
    {dictionary : Dictionary} {costs : CostTable} {start terminal : AConfig} {configs : List AConfig}
    (wellFormed : InstrumentedWellFormed start)
    (trace : InstrumentedTrace policy gamma dictionary costs start configs)
    (last : Last (start :: configs) terminal) {tag : Tag} (live : tag ∈ taggedLinearTags terminal) :
    tag ∉ traceConsumed (start :: configs) := by
  cases configs with
  | nil => simp [traceConsumed]
  | cons => exact terminal_tag_not_consumed wellFormed trace (last.traceLast (by simp)) live

/-- A body that captures nothing linear is annotated with no linear tag, so
unfolding its word brings no linear value into a run. The specification's bodies
are all of this kind (`programUsage_of_captures_nil`): they are programs of §2,
whose atoms do not include `push`. The Lean `Dictionary` can hold a body such as
`push (world s)`, and each unfolding of that one is a new linear value. -/
theorem unfolded_body_no_tags {gamma : Gamma} {dictionary : Dictionary} {plain : Program}
    {input output : StackType} {body : AProgram} {frontier frontier' : Tag}
    (typed : ProgramTyping gamma dictionary plain input output)
    (capturesNoLinear : programUsage plain = .many)
    (annotation : WordAnnotation plain body frontier frontier') :
    taggedLinearTagsProgram body = [] := by
  obtain ⟨rfl, -⟩ := annotation
  exact many_annotated_program_has_no_linear_tags typed capturesNoLinear

/-- §6 obligations 4 and 5 (`files/firth-kernel-spec-draft.md`) for every run of
the reference interpreter from a well-typed start, under a well-typed dictionary.
Nothing is assumed about tags. Such a run is the erasure of a tagged run, in which

* no configuration holds one linear value twice (`InstrumentedWellFormed`), and
  no linear value is consumed twice;
* if the run terminates with no linear value on the stack, every linear value
  it ever held was consumed;
* if it terminates with one linear value left, a `World` (`world` is its tag),
  every other one was consumed and that one was not.

No primitive of the reference `Γ` consumes a `World` (`standardPolicy`), and in a
typed configuration every linear value is a `World` or a quotation that holds
one. So the second item holds only of runs that never held a linear value, and
what the third counts as consumed are the quotations built on the way. A typed
run can also end in neither case, with the `World` inside a quotation or with
two `World`s it started with; §6 calls that a linearity failure, and only the
first item speaks of it.

That no step discards a linear value silently is in the steps of
`InstrumentedStep`: `drop` takes a value with no tag. -/
theorem standardGamma_run_linear {decls : Decls} {dictionary : Dictionary} {costs : CostTable}
    (dictionaryTyped : DictionaryWellTyped (standardGamma decls) dictionary)
    {start : Config} {configs : List Config}
    (typed : SpecTypedConfig (standardGamma decls) dictionary start)
    (trace : Trace (standardGamma decls) dictionary costs start configs) :
    ∃ (taggedStart : AConfig) (tagged : List AConfig),
      eraseAConfig taggedStart = start ∧ tagged.map eraseAConfig = configs ∧
      InstrumentedTrace standardPolicy (standardGamma decls) dictionary costs taggedStart tagged ∧
      (∀ config ∈ taggedStart :: tagged, InstrumentedWellFormed config) ∧
      (traceConsumed (taggedStart :: tagged)).Nodup ∧
      ∀ terminal, Last (start :: configs) terminal → terminal.program = .empty →
        ((∀ value ∈ terminal.stack, quotationUsage value = .many) →
          ∀ tag ∈ bornTags taggedStart tagged, tag ∈ traceConsumed (taggedStart :: tagged)) ∧
        (∀ above state below, terminal.stack = above ++ .world state :: below →
          (∀ value ∈ above ++ below, quotationUsage value = .many) →
          ∃ world taggedTerminal, Last (taggedStart :: tagged) taggedTerminal ∧
            taggedLinearTags taggedTerminal = [world] ∧
            (∀ tag ∈ bornTags taggedStart tagged, tag ≠ world →
              tag ∈ traceConsumed (taggedStart :: tagged)) ∧
            world ∉ traceConsumed (taggedStart :: tagged)) := by
  have typed := specTypedConfig_iff.mp typed
  obtain ⟨taggedStart, startErases, wellFormed⟩ := tagged_start_exists start
  obtain ⟨tagged, taggedTrace, erases, allWellFormed⟩ :=
    standardGamma_trace_backward_adequacy dictionaryTyped wellFormed startErases
      typed trace
  refine ⟨taggedStart, tagged, startErases, erases, taggedTrace, ?_,
    finite_trace_at_most_once wellFormed taggedTrace, fun terminal last ended => ?_⟩
  · intro config mem
    rcases List.mem_cons.mp mem with rfl | mem
    · exact wellFormed
    · exact allWellFormed config mem
  obtain ⟨taggedTerminal, taggedLast, rfl⟩ : ∃ t, Last (taggedStart :: tagged) t ∧ eraseAConfig t = terminal := by
    have : ((taggedStart :: tagged).map eraseAConfig).getLast? = some terminal := by
      rw [List.map_cons, startErases, erases]; exact last
    rwa [List.getLast?_map, Option.map_eq_some_iff] at this
  obtain ⟨_, _, stackTyping, _⟩ := trace_typed dictionaryTyped
    (standardGamma_primitivesWellFormed dictionary).1 typed trace _ (List.mem_of_getLast? last)
  have programEmpty : taggedTerminal.program = .empty := by
    rcases taggedTerminal with ⟨_, _ | _, _⟩
    · rfl
    · simp [eraseAConfig, eraseProgram] at ended
  have tags : taggedLinearTags taggedTerminal = taggedLinearTagsValueList taggedTerminal.stack := by
    simp [taggedLinearTags, programEmpty, taggedLinearTagsProgram, taggedLinearTagsValueList_eq_foldr]
  have born := born_live_or_consumed wellFormed taggedTrace taggedLast
  constructor
  · intro many tag isBorn
    refine (born tag isBorn).resolve_left ?_
    rw [tags, many_stack_no_tags stackTyping many]
    exact List.not_mem_nil
  · intro above state below shape many
    obtain ⟨world, worldTag⟩ : ∃ world, taggedLinearTags taggedTerminal = [world] := by
      rw [tags]
      exact world_stack_one_tag stackTyping shape many
    refine ⟨world, taggedTerminal, taggedLast, worldTag, fun tag isBorn other => (born tag isBorn).resolve_left ?_,
      live_not_consumed wellFormed taggedTrace taggedLast (by simp [worldTag])⟩
    simpa [worldTag] using other

end Firth.Interpreter
