import Firth.SeqLogic
import Firth.MapModel

/-!
# The rules for a map

`stdlib/map.firth` is generic, so each program that uses it has instances of its
own (`dec.generic-words`). As `Firth.SeqLogic` does for `fold`, this file writes the
bodies of `get-by`, `put-by` and the eight words under them as functions of what two
instances differ in: the types and the names of the words (`Map.Instance`). The
rules hold in every program that has these bodies (`Map.Words`) and declares these
types (`Map.Types`), for any types of key and value, and for any order of the keys
given by a quotation with a bound. An exported instance meets both premises by
`rfl`.

`get_rule` and `put_rule` say that the words compute `Tree.get` and `Tree.put` of
`Firth.MapModel`, and bound their steps and cost by the height of the tree, which is
at most `2 · log2 (n + 1) + 1` for `n` entries.
-/

namespace Firth.Logic.Map
open Firth.Interpreter
open Firth.MapModel

/-- What two instances of the words differ in. -/
structure Instance where
  /-- The types of the keys and of the values. -/
  key : DataType
  value : DataType
  /-- The names of the types `Map K V`, `Node K V` and `Option V`. -/
  map : String
  node : String
  option : String
  /-- The names of the words. -/
  getBy : String
  putBy : String
  height : String
  taller : String
  join : String
  balance : String
  turnRight : String
  turnLeft : String
  leanLeft : String
  leanRight : String

namespace Body
variable (n : Instance)

def height : Program :=
  .cons .dup <| .cons (.prim (.caseOf n.map)) <| .cons (.lit (.int 1)) <|
  .cons (.prim (.cmp .lt)) <| .cons (.quotation (.cons .drop <| .cons (.lit (.int 0)) <|
  .empty)) <| .cons (.quotation (.cons (.prim (.node (.get 0) n.map 1)) <|
  .cons (.prim (.node (.get 4) n.node 0)) <| .empty)) <| .cons .ifThenElse <| .empty

def taller : Program :=
  .cons .swap <| .cons (.word n.height) <| .cons .swap <| .cons (.word n.height) <|
  .cons (.prim (.cmp .gt)) <| .empty

def join : Program :=
  .cons (.pick 3) <| .cons (.roll 3) <| .cons (.roll 3) <| .cons (.pick 3) <| .cons (.pick 5) <|
  .cons (.pick 5) <| .cons (.word n.taller) <| .cons (.quotation (.cons (.roll 4) <|
  .cons .drop <| .cons (.roll 4) <| .empty)) <| .cons (.quotation (.cons (.roll 5) <|
  .cons .drop <| .cons (.roll 4) <| .empty)) <| .cons .ifThenElse <| .cons (.word n.height) <|
  .cons (.lit (.int 1)) <| .cons (.prim (.int .add)) <| .cons (.prim (.node .make n.node 0)) <|
  .cons (.prim (.node .make n.map 1)) <| .empty

def turnRight : Program :=
  .cons (.pick 3) <| .cons .dup <| .cons (.prim (.caseOf n.map)) <| .cons (.lit (.int 1)) <|
  .cons (.prim (.cmp .lt)) <| .cons (.quotation (.cons .drop <| .cons (.roll 3) <|
  .cons (.roll 3) <| .cons (.roll 3) <| .cons (.roll 3) <| .cons (.word n.join) <| .empty)) <|
  .cons (.quotation (.cons (.roll 4) <| .cons .drop <|
  .cons (.prim (.node (.get 0) n.map 1)) <| .cons .dup <|
  .cons (.prim (.node (.get 0) n.node 0)) <| .cons (.pick 1) <|
  .cons (.prim (.node (.get 1) n.node 0)) <| .cons (.pick 2) <|
  .cons (.prim (.node (.get 2) n.node 0)) <| .cons (.roll 3) <|
  .cons (.prim (.node (.get 3) n.node 0)) <| .cons (.roll 6) <| .cons (.roll 6) <|
  .cons (.roll 6) <| .cons (.word n.join) <| .cons (.word n.join) <| .empty)) <|
  .cons .ifThenElse <| .empty

def turnLeft : Program :=
  .cons .dup <| .cons .dup <| .cons (.prim (.caseOf n.map)) <| .cons (.lit (.int 1)) <|
  .cons (.prim (.cmp .lt)) <| .cons (.quotation (.cons .drop <| .cons (.roll 3) <|
  .cons (.roll 3) <| .cons (.roll 3) <| .cons (.roll 3) <| .cons (.word n.join) <| .empty)) <|
  .cons (.quotation (.cons .swap <| .cons .drop <| .cons (.prim (.node (.get 0) n.map 1)) <|
  .cons (.roll 3) <| .cons (.roll 3) <| .cons (.roll 3) <| .cons (.pick 3) <|
  .cons (.prim (.node (.get 0) n.node 0)) <| .cons (.word n.join) <| .cons (.pick 1) <|
  .cons (.prim (.node (.get 1) n.node 0)) <| .cons (.pick 2) <|
  .cons (.prim (.node (.get 2) n.node 0)) <| .cons (.roll 3) <|
  .cons (.prim (.node (.get 3) n.node 0)) <| .cons (.word n.join) <| .empty)) <|
  .cons .ifThenElse <| .empty

def leanLeft : Program :=
  .cons .dup <| .cons .dup <| .cons (.prim (.caseOf n.map)) <| .cons (.lit (.int 1)) <|
  .cons (.prim (.cmp .lt)) <| .cons (.quotation (.cons .drop <| .empty)) <|
  .cons (.quotation (.cons (.prim (.node (.get 0) n.map 1)) <| .cons .dup <|
  .cons (.prim (.node (.get 3) n.node 0)) <| .cons (.pick 1) <|
  .cons (.prim (.node (.get 0) n.node 0)) <| .cons (.word n.taller) <|
  .cons (.quotation (.cons .swap <| .cons .drop <| .cons .dup <|
  .cons (.prim (.node (.get 0) n.node 0)) <| .cons (.pick 1) <|
  .cons (.prim (.node (.get 1) n.node 0)) <| .cons (.pick 2) <|
  .cons (.prim (.node (.get 2) n.node 0)) <| .cons (.roll 3) <|
  .cons (.prim (.node (.get 3) n.node 0)) <| .cons (.word n.turnLeft) <| .empty)) <|
  .cons (.quotation (.cons .drop <| .empty)) <| .cons .ifThenElse <| .empty)) <|
  .cons .ifThenElse <| .empty

def leanRight : Program :=
  .cons .dup <| .cons .dup <| .cons (.prim (.caseOf n.map)) <| .cons (.lit (.int 1)) <|
  .cons (.prim (.cmp .lt)) <| .cons (.quotation (.cons .drop <| .empty)) <|
  .cons (.quotation (.cons (.prim (.node (.get 0) n.map 1)) <| .cons .dup <|
  .cons (.prim (.node (.get 0) n.node 0)) <| .cons (.pick 1) <|
  .cons (.prim (.node (.get 3) n.node 0)) <| .cons (.word n.taller) <|
  .cons (.quotation (.cons .swap <| .cons .drop <| .cons .dup <|
  .cons (.prim (.node (.get 0) n.node 0)) <| .cons (.pick 1) <|
  .cons (.prim (.node (.get 1) n.node 0)) <| .cons (.pick 2) <|
  .cons (.prim (.node (.get 2) n.node 0)) <| .cons (.roll 3) <|
  .cons (.prim (.node (.get 3) n.node 0)) <| .cons (.word n.turnRight) <| .empty)) <|
  .cons (.quotation (.cons .drop <| .empty)) <| .cons .ifThenElse <| .empty)) <|
  .cons .ifThenElse <| .empty

def balance : Program :=
  .cons (.pick 3) <| .cons (.word n.height) <| .cons (.pick 1) <| .cons (.word n.height) <|
  .cons (.prim (.int .sub)) <| .cons .dup <| .cons (.lit (.int 1)) <|
  .cons (.prim (.cmp .gt)) <| .cons (.quotation (.cons .drop <| .cons (.roll 3) <|
  .cons (.word n.leanLeft) <| .cons (.roll 3) <| .cons (.roll 3) <| .cons (.roll 3) <|
  .cons (.word n.turnRight) <| .empty)) <| .cons (.quotation (.cons (.lit (.int (-1))) <|
  .cons (.prim (.cmp .lt)) <| .cons (.quotation (.cons (.roll 3) <| .cons (.roll 3) <|
  .cons (.roll 3) <| .cons (.roll 3) <| .cons (.word n.leanRight) <| .cons (.word n.turnLeft) <|
  .empty)) <| .cons (.quotation (.cons (.roll 3) <| .cons (.roll 3) <| .cons (.roll 3) <|
  .cons (.roll 3) <| .cons (.word n.join) <| .empty)) <| .cons .ifThenElse <| .empty)) <|
  .cons .ifThenElse <| .empty

def getBy : Program :=
  .cons (.roll 2) <| .cons .dup <| .cons (.prim (.caseOf n.map)) <| .cons (.lit (.int 1)) <|
  .cons (.prim (.cmp .lt)) <| .cons (.quotation (.cons .swap <| .cons .drop <| .cons .swap <|
  .cons .drop <| .cons .drop <| .cons (.prim (.node .make n.option 1)) <| .empty)) <|
  .cons (.quotation (.cons (.prim (.node (.get 0) n.map 1)) <| .cons (.pick 2) <|
  .cons (.pick 1) <| .cons (.prim (.node (.get 1) n.node 0)) <| .cons (.pick 3) <|
  .cons (.roll 5) <| .cons (.roll 5) <| .cons (.roll 5) <|
  .cons (.quotation (.cons (.quotation (.cons (.quotation (.cons .call <| .empty)) <|
  .cons .dip <| .empty)) <| .cons .dip <| .empty)) <| .cons .dip <| .cons (.roll 3) <|
  .cons (.quotation (.cons (.prim (.node (.get 0) n.node 0)) <| .cons (.roll 2) <|
  .cons (.roll 2) <| .cons (.word n.getBy) <| .empty)) <| .cons (.quotation (.cons .dup <|
  .cons (.prim (.node (.get 1) n.node 0)) <| .cons (.pick 3) <| .cons (.pick 3) <|
  .cons (.roll 5) <| .cons (.roll 5) <| .cons (.roll 5) <|
  .cons (.quotation (.cons (.quotation (.cons (.quotation (.cons .call <| .empty)) <|
  .cons .dip <| .empty)) <| .cons .dip <| .empty)) <| .cons .dip <| .cons (.roll 3) <|
  .cons (.quotation (.cons (.prim (.node (.get 3) n.node 0)) <| .cons (.roll 2) <|
  .cons (.roll 2) <| .cons (.word n.getBy) <| .empty)) <| .cons (.quotation (.cons .swap <|
  .cons .drop <| .cons .swap <| .cons .drop <| .cons (.prim (.node (.get 2) n.node 0)) <|
  .cons (.prim (.node .make n.option 0)) <| .empty)) <| .cons .ifThenElse <| .empty)) <|
  .cons .ifThenElse <| .empty)) <| .cons .ifThenElse <| .empty

def putBy : Program :=
  .cons (.roll 3) <| .cons .dup <| .cons (.prim (.caseOf n.map)) <| .cons (.lit (.int 1)) <|
  .cons (.prim (.cmp .lt)) <| .cons (.quotation (.cons .swap <| .cons .drop <| .cons .drop <|
  .cons (.quotation (.cons (.quotation (.cons (.prim (.node .make n.map 0)) <| .empty)) <|
  .cons .dip <| .empty)) <| .cons .dip <| .cons .swap <| .cons .swap <|
  .cons (.prim (.node .make n.map 0)) <| .cons (.word n.join) <| .empty)) <|
  .cons (.quotation (.cons (.prim (.node (.get 0) n.map 1)) <| .cons (.pick 3) <|
  .cons (.pick 1) <| .cons (.prim (.node (.get 1) n.node 0)) <| .cons (.pick 3) <|
  .cons (.roll 6) <| .cons (.roll 6) <| .cons (.roll 6) <| .cons (.roll 6) <|
  .cons (.quotation (.cons (.quotation (.cons (.quotation (.cons (.quotation (.cons .call <|
  .empty)) <| .cons .dip <| .empty)) <| .cons .dip <| .empty)) <| .cons .dip <| .empty)) <|
  .cons .dip <| .cons (.roll 4) <| .cons (.quotation (.cons .dup <|
  .cons (.prim (.node (.get 0) n.node 0)) <| .cons (.roll 4) <| .cons (.roll 4) <|
  .cons (.roll 4) <| .cons (.roll 4) <| .cons (.quotation (.cons (.word n.putBy) <| .empty)) <|
  .cons .dip <| .cons .dup <| .cons (.prim (.node (.get 1) n.node 0)) <| .cons (.pick 1) <|
  .cons (.prim (.node (.get 2) n.node 0)) <| .cons (.roll 2) <|
  .cons (.prim (.node (.get 3) n.node 0)) <| .cons (.word n.balance) <| .empty)) <|
  .cons (.quotation (.cons .dup <| .cons (.prim (.node (.get 1) n.node 0)) <|
  .cons (.pick 4) <| .cons (.pick 3) <| .cons (.roll 6) <| .cons (.roll 6) <| .cons (.roll 6) <|
  .cons (.roll 6) <|
  .cons (.quotation (.cons (.quotation (.cons (.quotation (.cons (.quotation (.cons .call <|
  .empty)) <| .cons .dip <| .empty)) <| .cons .dip <| .empty)) <| .cons .dip <| .empty)) <|
  .cons .dip <| .cons (.roll 4) <| .cons (.quotation (.cons .dup <|
  .cons (.prim (.node (.get 0) n.node 0)) <| .cons (.pick 1) <|
  .cons (.prim (.node (.get 1) n.node 0)) <| .cons (.pick 2) <|
  .cons (.prim (.node (.get 2) n.node 0)) <| .cons (.roll 3) <|
  .cons (.prim (.node (.get 3) n.node 0)) <| .cons (.roll 6) <| .cons (.roll 6) <|
  .cons (.roll 6) <| .cons (.roll 6) <| .cons (.roll 6) <| .cons (.roll 6) <|
  .cons (.quotation (.cons (.quotation (.cons (.quotation (.cons (.word n.putBy) <|
  .empty)) <| .cons .dip <| .empty)) <| .cons .dip <| .empty)) <| .cons .dip <|
  .cons (.roll 3) <| .cons (.word n.balance) <| .empty)) <| .cons (.quotation (.cons .swap <|
  .cons .drop <| .cons (.roll 2) <| .cons .drop <| .cons .swap <|
  .cons (.prim (.node (.put 2) n.node 0)) <| .cons (.prim (.node .make n.map 1)) <| .empty)) <|
  .cons .ifThenElse <| .empty)) <| .cons .ifThenElse <| .empty)) <| .cons .ifThenElse <| .empty

end Body

/-- The declarations the words need. -/
structure Types (decls : Decls) (n : Instance) : Prop where
  empty : decls.fields? n.map 0 = some []
  node : decls.fields? n.map 1 = some [.named n.node]
  pack : decls.fields? n.node 0 =
    some [.named n.map, n.key, n.value, .named n.map, .int]
  some : decls.fields? n.option 0 = some [n.value]
  none : decls.fields? n.option 1 = Option.some []

/-- The dictionary has the body of each word under its name. -/
structure Words (dictionary : Dictionary) (n : Instance) : Prop where
  getBy : ∃ type, dictionary n.getBy = Option.some ⟨type, Body.getBy n⟩
  putBy : ∃ type, dictionary n.putBy = Option.some ⟨type, Body.putBy n⟩
  height : ∃ type, dictionary n.height = Option.some ⟨type, Body.height n⟩
  taller : ∃ type, dictionary n.taller = Option.some ⟨type, Body.taller n⟩
  join : ∃ type, dictionary n.join = Option.some ⟨type, Body.join n⟩
  balance : ∃ type, dictionary n.balance = Option.some ⟨type, Body.balance n⟩
  turnRight : ∃ type, dictionary n.turnRight = Option.some ⟨type, Body.turnRight n⟩
  turnLeft : ∃ type, dictionary n.turnLeft = Option.some ⟨type, Body.turnLeft n⟩
  leanLeft : ∃ type, dictionary n.leanLeft = Option.some ⟨type, Body.leanLeft n⟩
  leanRight : ∃ type, dictionary n.leanRight = Option.some ⟨type, Body.leanRight n⟩

/-! ## A map as a value -/

/-- The value of a tree. -/
def literal (n : Instance) : Tree Literal Literal → Literal
  | .empty => .node n.map 0 []
  | .node l k v r h =>
    .node n.map 1 [.node n.node 0 [literal n l, k, v, literal n r, .int h]]

/-- Every key is one that `Key` allows, and every value has the type of the values. -/
def Holds (n : Instance) (Key : Literal → Prop) : Tree Literal Literal → Prop
  | .empty => True
  | .node l k v r _ => Holds n Key l ∧ (Key k ∧ k.dataType = n.key) ∧ v.dataType = n.value ∧
      Holds n Key r

theorem dataType_literal (n : Instance) (m : Tree Literal Literal) :
    (literal n m).dataType = .named n.map := by
  cases m <;> rfl

/-- The call of a word, with whatever lies below its arguments. -/
abbrev Call (decls : Decls) (dictionary : Dictionary) (word : String) (before after : Stack)
    (steps cost : Nat) : Prop :=
  ∀ below, RunsWithin (standardGamma decls) dictionary defaultCosts (.cons (.word word) .empty)
    (before ++ below) (after ++ below) steps cost

section Rules
variable {decls : Decls} {dictionary : Dictionary} {n : Instance}

theorem declared_of_fields {type : String} {case : Nat} {types : List DataType}
    (h : decls.fields? type case = some types) : (DataType.named type).declared decls = true := by
  have := (Decls.fields?_some h).2
  simp only [DataType.declared]
  unfold Decls.caseCount at this
  split at this
  · rename_i found; rw [found]; rfl
  · omega

/-- Brings what the words need of the declarations into the context. -/
local macro "known" types:term : tactic => `(tactic| (
  have := declared_of_fields (Types.empty $types)
  have := Types.empty $types
  have := Types.node $types
  have := Types.pack $types
  have := Types.some $types
  have := Types.none $types))

theorem height_call (types : Types decls n) (words : Words dictionary n)
    (m : Tree Literal Literal) :
    Call decls dictionary n.height [.literal (literal n m)] [.literal (.int m.height)] 10 10 := by
  intro below
  obtain ⟨_, entry⟩ := words.height
  known types
  refine RunsWithin.word entry ?_
  cases m with
  | empty => simp only [literal, List.cons_append, List.nil_append]; data_chain
  | node l k v r h => simp only [literal, List.cons_append, List.nil_append]; data_chain

theorem taller_call (types : Types decls n) (words : Words dictionary n)
    (a b : Tree Literal Literal) :
    Call decls dictionary n.taller [.literal (literal n b), .literal (literal n a)]
      [.literal (.bool (decide (b.height < a.height)))] 24 24 := by
  intro below
  obtain ⟨_, entry⟩ := words.taller
  refine RunsWithin.word entry ?_
  data_chain [height_call types words _ _]

/-- The height and those of the two sides are from 0 to `top`. -/
def Within (top : Int) (m : Tree Literal Literal) : Prop :=
  0 ≤ m.height ∧ m.height ≤ top ∧
    match m with
    | .empty => True
    | .node l _ _ r _ => 0 ≤ l.height ∧ l.height ≤ top ∧ 0 ≤ r.height ∧ r.height ≤ top

theorem Within.of_balanced {m : Tree Literal Literal} (h : m.Balanced) {top : Int}
    (hTop : m.height ≤ top) : Within top m := by
  refine ⟨h.nonneg, hTop, ?_⟩
  cases m with
  | empty => trivial
  | node l k v r h' =>
    have := h.1.nonneg
    have := h.2.1.nonneg
    have := h.2.2.1
    simp only [Tree.height_node] at hTop
    simp only; omega

theorem join_call (types : Types decls n) (words : Words dictionary n)
    {l r : Tree Literal Literal} {k v : Literal} (hk : k.dataType = n.key)
    (hv : v.dataType = n.value) (hl : 0 ≤ l.height ∧ l.height < 2 ^ 62)
    (hr : 0 ≤ r.height ∧ r.height < 2 ^ 62) :
    Call decls dictionary n.join
      [.literal (literal n r), .literal v, .literal k, .literal (literal n l)]
      [.literal (literal n (.join l k v r))] 51 51 := by
  intro below
  obtain ⟨_, entry⟩ := words.join
  known types
  refine RunsWithin.word entry ?_
  have hL := dataType_literal n l
  have hR := dataType_literal n r
  simp only [Tree.join, literal, List.cons_append, List.nil_append]
  data_chain [taller_call types words _ _ _, height_call types words _ _]

variable {Key : Literal → Prop}

theorem turnRight_call (types : Types decls n) (words : Words dictionary n)
    {l r : Tree Literal Literal} {k v : Literal} (hk : k.dataType = n.key)
    (hv : v.dataType = n.value) (tl : Holds n Key l) (hl : Within (2 ^ 61) l)
    (hr : 0 ≤ r.height ∧ r.height ≤ 2 ^ 61) :
    Call decls dictionary n.turnRight
      [.literal (literal n r), .literal v, .literal k, .literal (literal n l)]
      [.literal (literal n (.turnRight l k v r))] 125 125 := by
  intro below
  obtain ⟨_, entry⟩ := words.turnRight
  known types
  refine RunsWithin.word entry ?_
  cases l with
  | empty =>
    have := join_call types words (l := .empty) (r := r) hk hv (by decide) (by omega)
    simp only [Tree.turnRight, List.cons_append, List.nil_append] at this ⊢
    simp only [literal] at this ⊢
    data_chain [this _]
  | node a k' v' b h =>
    obtain ⟨ta, ⟨-, hk'⟩, hv', tb⟩ := tl
    obtain ⟨-, -, ha0, ha, hb0, hb⟩ := hl
    have inner := join_call types words (l := b) (r := r) hk hv (by omega) (by omega)
    have hj := Tree.height_join b r k v
    have outer := join_call types words (l := a) (r := .join b k v r) hk' hv' (by omega)
      (by omega)
    have hA := dataType_literal n a
    have hB := dataType_literal n b
    simp only [Tree.turnRight, List.cons_append, List.nil_append] at inner outer ⊢
    rw [show literal n (.node a k' v' b h) =
      .node n.map 1 [.node n.node 0 [literal n a, k', v', literal n b, .int h]] from rfl]
    data_chain [inner _, outer _]

theorem turnLeft_call (types : Types decls n) (words : Words dictionary n)
    {l r : Tree Literal Literal} {k v : Literal} (hk : k.dataType = n.key)
    (hv : v.dataType = n.value) (tr : Holds n Key r) (hr : Within (2 ^ 61) r)
    (hl : 0 ≤ l.height ∧ l.height ≤ 2 ^ 61) :
    Call decls dictionary n.turnLeft
      [.literal (literal n r), .literal v, .literal k, .literal (literal n l)]
      [.literal (literal n (.turnLeft l k v r))] 125 125 := by
  intro below
  obtain ⟨_, entry⟩ := words.turnLeft
  known types
  refine RunsWithin.word entry ?_
  cases r with
  | empty =>
    have := join_call types words (l := l) (r := .empty) hk hv (by omega) (by decide)
    simp only [Tree.turnLeft, List.cons_append, List.nil_append] at this ⊢
    simp only [literal] at this ⊢
    data_chain [this _]
  | node a k' v' b h =>
    obtain ⟨ta, ⟨-, hk'⟩, hv', tb⟩ := tr
    obtain ⟨-, -, ha0, ha, hb0, hb⟩ := hr
    have inner := join_call types words (l := l) (r := a) hk hv (by omega) (by omega)
    have hj := Tree.height_join l a k v
    have outer := join_call types words (l := .join l k v a) (r := b) hk' hv' (by omega)
      (by omega)
    have hA := dataType_literal n a
    have hB := dataType_literal n b
    simp only [Tree.turnLeft, List.cons_append, List.nil_append] at inner outer ⊢
    rw [show literal n (.node a k' v' b h) =
      .node n.map 1 [.node n.node 0 [literal n a, k', v', literal n b, .int h]] from rfl]
    data_chain [inner _, outer _]

theorem holds_join {l r : Tree Literal Literal} {k v : Literal} :
    Holds n Key (.join l k v r) ↔
      Holds n Key l ∧ (Key k ∧ k.dataType = n.key) ∧ v.dataType = n.value ∧ Holds n Key r :=
  Iff.rfl

theorem holds_turnRight {l r : Tree Literal Literal} {k v : Literal} (hl : Holds n Key l)
    (hk : Key k ∧ k.dataType = n.key) (hv : v.dataType = n.value) (hr : Holds n Key r) :
    Holds n Key (.turnRight l k v r) := by
  cases l with
  | empty => exact ⟨hl, hk, hv, hr⟩
  | node => exact ⟨hl.1, hl.2.1, hl.2.2.1, hl.2.2.2, hk, hv, hr⟩

theorem holds_turnLeft {l r : Tree Literal Literal} {k v : Literal} (hl : Holds n Key l)
    (hk : Key k ∧ k.dataType = n.key) (hv : v.dataType = n.value) (hr : Holds n Key r) :
    Holds n Key (.turnLeft l k v r) := by
  cases r with
  | empty => exact ⟨hl, hk, hv, hr⟩
  | node => exact ⟨⟨hl, hk, hv, hr.1⟩, hr.2.1, hr.2.2.1, hr.2.2.2⟩

theorem holds_leanLeft {m : Tree Literal Literal} (h : Holds n Key m) :
    Holds n Key m.leanLeft := by
  cases m with
  | empty => exact h
  | node =>
    simp only [Tree.leanLeft]; split
    · exact holds_turnLeft h.1 h.2.1 h.2.2.1 h.2.2.2
    · exact h

theorem holds_leanRight {m : Tree Literal Literal} (h : Holds n Key m) :
    Holds n Key m.leanRight := by
  cases m with
  | empty => exact h
  | node =>
    simp only [Tree.leanRight]; split
    · exact holds_turnRight h.1 h.2.1 h.2.2.1 h.2.2.2
    · exact h

theorem holds_balance {l r : Tree Literal Literal} {k v : Literal} (hl : Holds n Key l)
    (hk : Key k ∧ k.dataType = n.key) (hv : v.dataType = n.value) (hr : Holds n Key r) :
    Holds n Key (.balance l k v r) := by
  unfold Tree.balance; repeat' split
  · exact holds_turnRight (holds_leanLeft hl) hk hv hr
  · exact holds_turnLeft hl hk hv (holds_leanRight hr)
  · exact ⟨hl, hk, hv, hr⟩

theorem holds_put {before : Literal → Literal → Bool} {key value : Literal}
    (hk : Key key ∧ key.dataType = n.key) (hv : value.dataType = n.value) :
    ∀ {m : Tree Literal Literal}, Holds n Key m → Holds n Key (m.put before key value)
  | .empty, h => ⟨h, hk, hv, h⟩
  | .node l k v r h, hm => by
    simp only [Tree.put]; repeat' split
    · exact holds_balance (holds_put hk hv hm.1) hm.2.1 hm.2.2.1 hm.2.2.2
    · exact holds_balance hm.1 hm.2.1 hm.2.2.1 (holds_put hk hv hm.2.2.2)
    · exact ⟨hm.1, hm.2.1, hv, hm.2.2.2⟩

theorem within_leanLeft {m : Tree Literal Literal} (h : m.Balanced) (hTop : m.height ≤ 2 ^ 60) :
    Within (2 ^ 61) m.leanLeft := by
  cases m with
  | empty => exact ⟨by decide, by decide, trivial⟩
  | node l k v r h' =>
    simp only [Tree.leanLeft]; split
    · obtain ⟨hl, hr, hh, -, -⟩ := h
      have := hl.nonneg
      have := hr.nonneg
      simp only [Tree.height_node] at hTop
      cases r with
      | empty =>
        simp only [Tree.turnLeft, Tree.join, Within, Tree.height_node, Tree.height_empty] at *
        split <;> omega
      | node a _ _ b _ =>
        have := hr.1.nonneg
        have := hr.2.1.nonneg
        have := hr.2.2.1
        simp only [Tree.turnLeft, Tree.join, Within, Tree.height_node] at *
        repeat' split
        all_goals omega
    · exact .of_balanced h (by omega)

theorem leanLeft_call (types : Types decls n) (words : Words dictionary n)
    {m : Tree Literal Literal} (tm : Holds n Key m) (hm : m.Balanced)
    (hTop : m.height ≤ 2 ^ 60) :
    Call decls dictionary n.leanLeft [.literal (literal n m)] [.literal (literal n m.leanLeft)]
      176 176 := by
  intro below
  obtain ⟨_, entry⟩ := words.leanLeft
  known types
  refine RunsWithin.word entry ?_
  cases m with
  | empty => simp only [Tree.leanLeft, literal, List.cons_append, List.nil_append]; data_chain
  | node l k v r h =>
    obtain ⟨tl, ⟨-, hk⟩, hv, tr⟩ := tm
    obtain ⟨hl, hr, hh, h1, h2⟩ := hm
    have := hl.nonneg
    have := hr.nonneg
    simp only [Tree.height_node] at hTop
    have turn := turnLeft_call types words (l := l) hk hv tr (.of_balanced hr (by omega)) (by omega)
    simp only [Tree.leanLeft, List.cons_append, List.nil_append] at turn ⊢
    rw [show literal n (.node l k v r h) =
      .node n.map 1 [.node n.node 0 [literal n l, k, v, literal n r, .int h]] from rfl]
    data_chain [taller_call types words r l _, turn _]
    all_goals simp only [*, if_true]

theorem within_leanRight {m : Tree Literal Literal} (h : m.Balanced) (hTop : m.height ≤ 2 ^ 60) :
    Within (2 ^ 61) m.leanRight := by
  cases m with
  | empty => exact ⟨by decide, by decide, trivial⟩
  | node l k v r h' =>
    simp only [Tree.leanRight]; split
    · obtain ⟨hl, hr, hh, -, -⟩ := h
      have := hl.nonneg
      have := hr.nonneg
      simp only [Tree.height_node] at hTop
      cases l with
      | empty =>
        simp only [Tree.turnRight, Tree.join, Within, Tree.height_node, Tree.height_empty] at *
        split <;> omega
      | node a _ _ b _ =>
        have := hl.1.nonneg
        have := hl.2.1.nonneg
        have := hl.2.2.1
        simp only [Tree.turnRight, Tree.join, Within, Tree.height_node] at *
        repeat' split
        all_goals omega
    · exact .of_balanced h (by omega)

theorem leanRight_call (types : Types decls n) (words : Words dictionary n)
    {m : Tree Literal Literal} (tm : Holds n Key m) (hm : m.Balanced)
    (hTop : m.height ≤ 2 ^ 60) :
    Call decls dictionary n.leanRight [.literal (literal n m)] [.literal (literal n m.leanRight)]
      176 176 := by
  intro below
  obtain ⟨_, entry⟩ := words.leanRight
  known types
  refine RunsWithin.word entry ?_
  cases m with
  | empty => simp only [Tree.leanRight, literal, List.cons_append, List.nil_append]; data_chain
  | node l k v r h =>
    obtain ⟨tl, ⟨-, hk⟩, hv, tr⟩ := tm
    obtain ⟨hl, hr, hh, h1, h2⟩ := hm
    have := hl.nonneg
    have := hr.nonneg
    simp only [Tree.height_node] at hTop
    have turn := turnRight_call types words (r := r) hk hv tl (.of_balanced hl (by omega))
      (by omega)
    simp only [Tree.leanRight, List.cons_append, List.nil_append] at turn ⊢
    rw [show literal n (.node l k v r h) =
      .node n.map 1 [.node n.node 0 [literal n l, k, v, literal n r, .int h]] from rfl]
    data_chain [taller_call types words l r _, turn _]
    all_goals simp only [*, if_true]

/-- `balance` of balanced sides whose heights differ by at most two. -/
theorem balance_call (types : Types decls n) (words : Words dictionary n)
    {l r : Tree Literal Literal} {k v : Literal} (hk : k.dataType = n.key)
    (hv : v.dataType = n.value) (tl : Holds n Key l) (tr : Holds n Key r) (hl : l.Balanced)
    (hr : r.Balanced) (hTop : l.height ≤ 2 ^ 60 ∧ r.height ≤ 2 ^ 60) :
    Call decls dictionary n.balance
      [.literal (literal n r), .literal v, .literal k, .literal (literal n l)]
      [.literal (literal n (.balance l k v r))] 340 340 := by
  intro below
  obtain ⟨_, entry⟩ := words.balance
  refine RunsWithin.word entry ?_
  have := hl.nonneg
  have := hr.nonneg
  have lean₁ := leanLeft_call types words tl hl hTop.1
  have lean₂ := leanRight_call types words tr hr hTop.2
  have turn₁ := turnRight_call types words hk hv (holds_leanLeft tl) (within_leanLeft hl hTop.1)
    (r := r) (by omega)
  have turn₂ := turnLeft_call types words hk hv (holds_leanRight tr) (within_leanRight hr hTop.2)
    (l := l) (by omega)
  have join := join_call types words (l := l) (r := r) hk hv (by omega) (by omega)
  simp only [Tree.balance, List.cons_append, List.nil_append] at lean₁ lean₂ turn₁ turn₂ join ⊢
  data_chain [height_call types words _ _, lean₁ _, lean₂ _, turn₁ _, turn₂ _, join _]
  all_goals simp only [*, if_true, if_false]

/-! ## The two words -/

/-- The value of an `Option V`. -/
def optional (n : Instance) : Option Literal → Literal
  | Option.some value => .node n.option 0 [value]
  | Option.none => .node n.option 1 []

/-- `f` is a program that says whether its first argument comes before its second. -/
def Compares (decls : Decls) (dictionary : Dictionary) (f : Program) (Key : Literal → Prop)
    (before : Literal → Literal → Bool) (steps cost : Nat) : Prop :=
  ∀ a b, Key a → Key b → Callback (standardGamma decls) dictionary f
    [.literal b, .literal a] [.literal (.bool (before a b))] steps cost

/-- `get-by` computes `Tree.get`. -/
theorem get_rule (types : Types decls n) (words : Words dictionary n) {f : Program}
    {usage : Usage} {before : Literal → Literal → Bool} {steps cost : Nat}
    (hf : Compares decls dictionary f Key before steps cost) {key : Literal} (hKey : Key key) :
    ∀ {m : Tree Literal Literal}, Holds n Key m → m.Balanced →
      Call decls dictionary n.getBy
        [.quotation f usage, .literal key, .literal (literal n m)]
        [.literal (optional n (m.get before key))]
        (15 + (55 + 2 * steps) * m.height.toNat) (15 + (49 + 2 * cost) * m.height.toNat)
  | .empty, _, _ => by
    intro below
    obtain ⟨_, entry⟩ := words.getBy
    known types
    refine (RunsWithin.word entry (steps := 14) (cost := 14) ?_).weaken
      (by rw [Tree.height_empty]; simp) (by rw [Tree.height_empty]; simp)
    simp only [Tree.get, literal, optional, Tree.height_empty, List.cons_append,
      List.nil_append]
    data_chain
  | .node l k v r h, tm, hm => by
    intro below
    obtain ⟨_, entry⟩ := words.getBy
    known types
    refine (RunsWithin.word entry (steps := 14 + (55 + 2 * steps) * h.toNat)
      (cost := 14 + (49 + 2 * cost) * h.toNat) ?_).weaken (by rw [Tree.height_node]; omega)
      (by rw [Tree.height_node]; omega)
    obtain ⟨tl, ⟨hk, hk'⟩, hv, tr⟩ := tm
    obtain ⟨hl, hr, hh, h1, h2⟩ := hm
    have := hl.nonneg
    have := hr.nonneg
    have ihl := get_rule types words (usage := usage) hf hKey tl hl
    have ihr := get_rule types words (usage := usage) hf hKey tr hr
    have first := hf key k hKey hk
    have second := hf k key hk hKey
    have more : ∀ {side : Int} (a : Nat), 0 ≤ side → side + 1 ≤ h →
        a * side.toNat + a ≤ a * h.toNat := fun a h0 h1 => by
      rw [← Nat.mul_succ]; exact Nat.mul_le_mul_left _ (by omega)
    have := more (55 + 2 * steps) hl.nonneg (by omega)
    have := more (49 + 2 * cost) hl.nonneg (by omega)
    have := more (55 + 2 * steps) hr.nonneg (by omega)
    have := more (49 + 2 * cost) hr.nonneg (by omega)
    simp only [Tree.get, List.cons_append, List.nil_append] at ihl ihr ⊢
    rw [show literal n (.node l k v r h) =
      .node n.map 1 [.node n.node 0 [literal n l, k, v, literal n r, .int h]] from rfl]
    data_chain [first _, second _, ihl _, ihr _]
    all_goals first | (simp only [optional]; done) | simp only [*, if_true, if_false, optional]

/-- `put-by` computes `Tree.put`. -/
theorem put_rule (types : Types decls n) (words : Words dictionary n) {f : Program}
    {usage : Usage} {before : Literal → Literal → Bool} {steps cost : Nat}
    (hf : Compares decls dictionary f Key before steps cost) {key value : Literal}
    (hKey : Key key ∧ key.dataType = n.key) (hValue : value.dataType = n.value) :
    ∀ {m : Tree Literal Literal}, Holds n Key m → m.Balanced → m.height < 2 ^ 60 →
      Call decls dictionary n.putBy
        [.quotation f usage, .literal value, .literal key, .literal (literal n m)]
        [.literal (literal n (m.put before key value))]
        (73 + (424 + 2 * steps) * m.height.toNat) (73 + (413 + 2 * cost) * m.height.toNat)
  | .empty, _, _, _ => by
    intro below
    obtain ⟨_, entry⟩ := words.putBy
    known types
    refine (RunsWithin.word entry (steps := 72) (cost := 72) ?_).weaken
      (by rw [Tree.height_empty]; simp) (by rw [Tree.height_empty]; simp)
    have join := join_call types words (l := .empty) (r := .empty) hKey.2 hValue (by decide)
      (by decide)
    simp only [Tree.put, Tree.height_empty, List.cons_append, List.nil_append] at join ⊢
    rw [show literal n .empty = .node n.map 0 [] from rfl] at join ⊢
    data_chain [join _]
  | .node l k v r h, tm, hm, hTop => by
    intro below
    obtain ⟨_, entry⟩ := words.putBy
    known types
    refine (RunsWithin.word entry (steps := 72 + (424 + 2 * steps) * h.toNat)
      (cost := 72 + (413 + 2 * cost) * h.toNat) ?_).weaken (by rw [Tree.height_node]; omega)
      (by rw [Tree.height_node]; omega)
    obtain ⟨tl, ⟨hk, hk'⟩, hv, tr⟩ := tm
    obtain ⟨hl, hr, hh, h1, h2⟩ := hm
    have := hl.nonneg
    have := hr.nonneg
    simp only [Tree.height_node] at hTop
    have ihl := put_rule types words (usage := usage) hf hKey hValue tl hl (by omega)
    have ihr := put_rule types words (usage := usage) hf hKey hValue tr hr (by omega)
    have first := hf key k hKey.1 hk
    have second := hf k key hk hKey.1
    have bl := Tree.balanced_put before key value hl
    have br := Tree.balanced_put before key value hr
    have balanceL := balance_call types words (n := n) hk' hv
      (holds_put (before := before) hKey hValue tl) tr bl.1 hr (by omega)
    have balanceR := balance_call types words (n := n) hk' hv tl
      (holds_put (before := before) hKey hValue tr) hl br.1 (by omega)
    have more : ∀ {side : Int} (a : Nat), 0 ≤ side → side + 1 ≤ h →
        a * side.toNat + a ≤ a * h.toNat := fun a h0 h1 => by
      rw [← Nat.mul_succ]; exact Nat.mul_le_mul_left _ (by omega)
    have := more (424 + 2 * steps) hl.nonneg (by omega)
    have := more (413 + 2 * cost) hl.nonneg (by omega)
    have := more (424 + 2 * steps) hr.nonneg (by omega)
    have := more (413 + 2 * cost) hr.nonneg (by omega)
    have hL := dataType_literal n l
    have hR := dataType_literal n r
    simp only [Tree.put, List.cons_append, List.nil_append] at ihl ihr balanceL balanceR ⊢
    rw [show literal n (.node l k v r h) =
      .node n.map 1 [.node n.node 0 [literal n l, k, v, literal n r, .int h]] from rfl]
    data_chain [first _, second _, ihl _, ihr _, balanceL _, balanceR _]
    all_goals simp only [*, if_true, if_false, literal]

/-! ## Maps from texts

`map.get` and `map.put` are the two words with `prim text.lt` for the order. -/

/-- The kernel programs of `map.get` and `map.put`. -/
def Body.get (n : Instance) : Program :=
  .cons (.quotation (.cons (.prim (.text .lt)) .empty)) <| .cons (.word n.getBy) .empty
def Body.put (n : Instance) : Program :=
  .cons (.quotation (.cons (.prim (.text .lt)) .empty)) <| .cons (.word n.putBy) .empty

def IsText (key : Literal) : Prop := ∃ bytes, key = .text bytes

/-- The order of `prim text.lt`: by the bytes. -/
def textBefore : Literal → Literal → Bool
  | .text a, .text b => Firth.World.bytesLt a b
  | _, _ => false

theorem textOrder : Tree.Order IsText textBefore where
  irrefl := by rintro _ ⟨a, rfl⟩; exact bytesLt_irrefl a
  trans := by rintro _ _ _ ⟨a, rfl⟩ ⟨b, rfl⟩ ⟨c, rfl⟩ h₁ h₂; exact bytesLt_trans h₁ h₂
  total := by
    rintro _ _ ⟨a, rfl⟩ ⟨b, rfl⟩ h₁ h₂; exact congrArg Literal.text (eq_of_not_bytesLt h₁ h₂)

/-- What every map from texts has that these words built: keys and values of its
types, the keys in order, and balance. An `Int` can count its entries. -/
structure Valid (n : Instance) (m : Tree Literal Literal) : Prop where
  holds : Holds n IsText m
  balanced : m.Balanced
  ordered : m.Ordered IsText textBefore
  size : m.size < 2 ^ 63

theorem valid_empty (n : Instance) : Valid n .empty :=
  ⟨trivial, trivial, Tree.ordered_empty .., by decide⟩

theorem Valid.height {m : Tree Literal Literal} (h : Valid n m) :
    m.height.toNat ≤ 2 * (m.size + 1).log2 + 1 ∧ m.height < 2 ^ 60 := by
  have low := Tree.height_le h.balanced
  have : (m.size + 1).log2 ≤ 63 := by
    have := (Nat.log2_lt (n := m.size + 1) (k := 64) (by omega)).mpr (by have := h.size; omega)
    omega
  exact ⟨low, by omega⟩

theorem get_text_rule (types : Types decls n) (words : Words dictionary n)
    {m : Tree Literal Literal} (h : Valid n m) (key : List UInt8) (below : Stack) :
    RunsWithin (standardGamma decls) dictionary defaultCosts (Body.get n)
      (.literal (.text key) :: .literal (literal n m) :: below)
      (.literal (optional n (m.get textBefore (.text key))) :: below)
      (73 + 114 * (m.size + 1).log2) (67 + 102 * (m.size + 1).log2) := by
  have high := h.height.1
  have := get_rule types words (f := .cons (.prim (.text .lt)) .empty) (usage := .many)
    (steps := 1) (cost := 1) (before := textBefore) (Key := IsText)
    (by rintro _ _ ⟨a, rfl⟩ ⟨b, rfl⟩ below; simp only [textBefore]; data_chain)
    ⟨key, rfl⟩ h.holds h.balanced below
  simp only [List.cons_append, List.nil_append] at this
  data_chain [this]

theorem put_text_rule (types : Types decls n) (words : Words dictionary n)
    (text : n.key = .text) {m : Tree Literal Literal} (h : Valid n m) (key : List UInt8)
    {value : Literal} (hValue : value.dataType = n.value) (below : Stack) :
    RunsWithin (standardGamma decls) dictionary defaultCosts (Body.put n)
      (.literal value :: .literal (.text key) :: .literal (literal n m) :: below)
      (.literal (literal n (m.put textBefore (.text key) value)) :: below)
      (500 + 852 * (m.size + 1).log2) (489 + 830 * (m.size + 1).log2) := by
  have high := h.height.1
  have := put_rule types words (f := .cons (.prim (.text .lt)) .empty) (usage := .many)
    (steps := 1) (cost := 1) (before := textBefore) (Key := IsText)
    (by rintro _ _ ⟨a, rfl⟩ ⟨b, rfl⟩ below; simp only [textBefore]; data_chain)
    ⟨⟨key, rfl⟩, text.symm⟩ hValue h.holds h.balanced h.height.2 below
  simp only [List.cons_append, List.nil_append] at this
  data_chain [this]

/-- `put` on a map gives a map, whose size grows by at most one. -/
theorem Valid.put (text : n.key = .text) {m : Tree Literal Literal} (h : Valid n m)
    (key : List UInt8) {value : Literal} (hValue : value.dataType = n.value)
    (room : m.size + 1 < 2 ^ 63) : Valid n (m.put textBefore (.text key) value) where
  holds := holds_put ⟨⟨key, rfl⟩, show (Literal.text key).dataType = n.key from text.symm⟩ hValue
    h.holds
  balanced := (Tree.balanced_put _ _ _ h.balanced).1
  ordered := Tree.ordered_put textOrder ⟨key, rfl⟩ h.ordered
  size := Nat.lt_of_le_of_lt (Tree.size_put _ _ _ m) room

end Rules
end Firth.Logic.Map
