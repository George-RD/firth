import Firth.PrimitiveSafety

/-!
Values of declared types (`dec.declared-data`): the four operations against
results written by hand, and a `match` on a recursive type as the elaborator
is to lower it, typed by the kernel's own rules and run.

    Tree: leaf (value:Int) or branch (left:Tree, right:Tree)
    Row:  pack (name:Text, cells:Seq Int)
-/

namespace Firth.DeclaredDataTest

open Firth.Interpreter

private def tree : DataType := .named "Tree"

def decls : Decls :=
  [⟨"Row", [⟨"pack", [("name", .text), ("cells", .seq .int)]⟩]⟩,
   ⟨"Tree", [⟨"leaf", [("value", .int)]⟩, ⟨"branch", [("left", .named "Tree"), ("right", .named "Tree")]⟩]⟩]

#guard decls.fault? == none

private def leaf (value : Int) : Literal := .node "Tree" 0 [.int value]
private def branch (left right : Literal) : Literal := .node "Tree" 1 [left, right]
private def row (name : List UInt8) (cells : List Int) : Literal :=
  .node "Row" 0 [.text name, .intSeq cells]

/-! ### The operations -/

/-- A primitive, its arguments in the order a program pushes them, and its
one result, or `none` for a fault. -/
private structure Case where
  key : Prim
  arguments : List Literal
  result : Option Literal

private def cases : List Case := [
  -- The arguments of `make` are the fields in the order declared.
  ⟨.node .make "Row" 0, [.text [97], .intSeq [1, 2]], some (row [97] [1, 2])⟩,
  ⟨.node .make "Tree" 0, [.int 5], some (leaf 5)⟩,
  ⟨.node .make "Tree" 1, [leaf 1, leaf 2], some (branch (leaf 1) (leaf 2))⟩,
  ⟨.caseOf "Tree", [leaf 5], some (.int 0)⟩,
  ⟨.caseOf "Tree", [branch (leaf 1) (leaf 2)], some (.int 1)⟩,
  ⟨.caseOf "Row", [row [] []], some (.int 0)⟩,
  ⟨.node (.get 0) "Row" 0, [row [97] [1]], some (.text [97])⟩,
  ⟨.node (.get 1) "Row" 0, [row [97] [1]], some (.intSeq [1])⟩,
  ⟨.node (.get 1) "Tree" 1, [branch (leaf 1) (leaf 2)], some (leaf 2)⟩,
  -- A field of another case is a fault, not a default.
  ⟨.node (.get 0) "Tree" 1, [leaf 5], none⟩,
  ⟨.node (.get 0) "Tree" 0, [branch (leaf 1) (leaf 2)], none⟩,
  ⟨.node (.put 0) "Row" 0, [row [97] [1], .text [98]], some (row [98] [1])⟩,
  ⟨.node (.put 1) "Row" 0, [row [97] [1], .intSeq []], some (row [97] [])⟩,
  ⟨.node (.put 0) "Tree" 1, [branch (leaf 1) (leaf 2), leaf 3], some (branch (leaf 3) (leaf 2))⟩,
  ⟨.node (.put 0) "Tree" 0, [branch (leaf 1) (leaf 2), .int 3], none⟩,
  ⟨.eq (.named "Tree"), [branch (leaf 1) (leaf 2), branch (leaf 1) (leaf 2)], some (.bool true)⟩,
  ⟨.eq (.named "Tree"), [branch (leaf 1) (leaf 2), branch (leaf 2) (leaf 1)], some (.bool false)⟩,
  ⟨.seq .push (.named "Row"), [.seq (.named "Row") [row [97] []], row [98] [1]],
    some (.seq (.named "Row") [row [97] [], row [98] [1]])⟩,
  ⟨.seq .at (.named "Row"), [.seq (.named "Row") [row [97] [], row [98] [1]], .int 1],
    some (row [98] [1])⟩]

private def beneath : Value := .quotation .empty .many

private def Case.holds (gamma : Gamma) (test : Case) : Bool :=
  match gamma.primitive test.key with
  | none => false
  | some specification =>
      specification.delta (test.arguments.reverse.map .literal ++ [beneath]) ==
        test.result.map fun value => [.literal value, beneath]

private def failing (gamma : Gamma) : List Prim :=
  ((cases.filter fun test => !test.holds gamma).map (·.key)).eraseDups

#guard failing (standardGamma decls) == []

-- No case, no field, no type of that name, and a value of another type.
#guard [PrimKey.node .make "Tree" 2, .node (.get 2) "Tree" 1, .node (.put 1) "Tree" 0,
  .node .make "Bush" 0, .caseOf "Bush", .eq (.seq (.named "Bush"))].all
    fun key => ((standardGamma decls).primitive key).isNone
#guard (((standardGamma decls).primitive (.caseOf "Tree")).bind (·.delta [.literal (row [] [])])).isNone
#guard (((standardGamma decls).primitive (.node (.put 0) "Row" 0)).bind
  (·.delta [.literal (.int 1), .literal (row [] [])])).isNone

/-! ### Planted bugs -/

private def planted (key : Prim) (primitive : DataPrim) : Gamma :=
  { standardGamma decls with
    primitive := fun other =>
      if other = key then some primitive.toSpec else (standardGamma decls).primitive other }

/- `get` that does not look at the case reads a field of the wrong one. -/
#guard failing (planted (.node (.get 0) "Tree" 0)
  { getPrim "Tree" 0 0 .int 2 with
    eval := fun
      | [.node _ _ (field :: _)] => some [field]
      | _ => none }) == [.node (.get 0) "Tree" 0]

/- `make` that takes the last field first. -/
#guard failing (planted (.node .make "Tree" 1)
  { makePrim "Tree" 1 [tree, tree] with
    eval := fun arguments => some [.node "Tree" 1 arguments] }) == [.node .make "Tree" 1]

/-! ### A match, typed and run

`sum ( ρ t:Tree -- ρ total:Int )` is `Tree match { leaf [ ] branch [ … ] }`:

    dup prim node.case[Tree] 1 prim eq[Int]
    [ dup prim node.get[Tree,1,0] sum swap prim node.get[Tree,1,1] sum prim int.add ]
    [ prim node.get[Tree,0,0] ] if

Both branches start with the value matched on top, so both are typed from
`ρ Tree` by the kernel's `if`. -/

private def program : List Atom → Program := fun atoms => atoms.foldr .cons .empty

def branchArm : Program :=
  .cons .dup (.cons (.prim (.node (.get 0) "Tree" 1)) (.cons (.word "sum") (.cons .swap
    (.cons (.prim (.node (.get 1) "Tree" 1)) (.cons (.word "sum") (.cons (.prim (.int .add))
      .empty))))))

def leafArm : Program := .cons (.prim (.node (.get 0) "Tree" 0)) .empty

def sumBody : Program :=
  .cons .dup (.cons (.prim (.caseOf "Tree")) (.cons (.lit (.int 1)) (.cons (.prim (.eq .int))
    (.cons (.quotation branchArm) (.cons (.quotation leafArm) (.cons .ifThenElse .empty))))))

private abbrev ρ : StackType := .row "ρ"
private abbrev T : ValueType := tree.value
private abbrev I : ValueType := .base .int .many
abbrev on (stack : StackType) : RowSubst := fun _ => stack

def dictionary : Dictionary
  | "sum" => some
      { type := { rowVariables := ["ρ"], input := .snoc ρ T, output := .snoc ρ I }, body := sumBody }
  | _ => none

theorem branchArm_typed :
    ProgramTyping (standardGamma decls) dictionary branchArm (.snoc ρ T) (.snoc ρ I) :=
  .cons (.dup rfl) (.cons (.prim ⟨_, on (.snoc ρ T), rfl, rfl, rfl⟩)
    (.cons (.word ⟨_, on (.snoc ρ T), rfl, rfl, rfl⟩) (.cons .swap
      (.cons (.prim ⟨_, on (.snoc ρ I), rfl, rfl, rfl⟩)
        (.cons (.word ⟨_, on (.snoc ρ I), rfl, rfl, rfl⟩)
          (.cons (.prim ⟨_, on ρ, rfl, rfl, rfl⟩) .empty))))))

theorem leafArm_typed :
    ProgramTyping (standardGamma decls) dictionary leafArm (.snoc ρ T) (.snoc ρ I) :=
  .cons (.prim ⟨_, on ρ, rfl, rfl, rfl⟩) .empty

theorem dictionary_wellTyped : DictionaryWellTyped (standardGamma decls) dictionary := by
  intro name entry found
  unfold dictionary at found
  split at found <;> cases found
  exact .cons (.dup rfl) (.cons (.prim ⟨_, on (.snoc ρ T), rfl, rfl, rfl⟩) (.cons (.lit rfl)
    (.cons (.prim ⟨_, on (.snoc ρ T), rfl, rfl, rfl⟩) (.cons (.quotation branchArm_typed)
      (.cons (.quotation leafArm_typed) (.cons .ifThenElse .empty))))))

/-- So a call of `sum` on any tree is safe: it steps to a well-typed
configuration or stops at a primitive fault. -/
theorem sum_safe {literal : Literal} (typed : literal.WellTyped decls)
    (isTree : literal.dataType = tree) (costs : CostTable) :
    let start : Config := { stack := [.literal literal], program := .cons (.word "sum") .empty }
    (∃ next, HasSuccessor (standardGamma decls) dictionary costs start next ∧
      TypedConfig (standardGamma decls) dictionary next) ∨
      PrimitiveFault (standardGamma decls) dictionary costs start :=
  standardGamma_typeSafety dictionary costs dictionary_wellTyped
    ⟨.snoc ρ T, .snoc ρ I,
      .cons (.literal ((if_pos typed).trans (by rw [isTree]))) .empty,
      .cons (.word ⟨_, on ρ, rfl, rfl, rfl⟩) .empty⟩ (by simp)

private def total (atoms : List Atom) : Option Stack :=
  match run (standardGamma decls) dictionary defaultCosts 200 { stack := [], program := program atoms } with
  | .terminal { stack, program := .empty } _ _ => some stack
  | _ => none

-- ((1 + 2) + 4), built by the program from its constructors, with 9 beneath.
#guard total [.lit (.int 9),
    .lit (.int 1), .prim (.node .make "Tree" 0), .lit (.int 2), .prim (.node .make "Tree" 0),
    .prim (.node .make "Tree" 1), .lit (.int 4), .prim (.node .make "Tree" 0),
    .prim (.node .make "Tree" 1), .word "sum"] == some [.literal (.int 7), .literal (.int 9)]

#print axioms dictionary_wellTyped
#print axioms sum_safe

end Firth.DeclaredDataTest
