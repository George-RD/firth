/-!
# Types as the source writes them

A type in a stack effect is a tree (`todo.type-expression-trees`): a name, or
a name applied to type arguments, as in `Seq Int` or `Seq (Seq Int)`, or the
type of a quotation, as in `[ x:Int -- y:Int ]`. The
tree keeps the span of every part, so a diagnostic can point at the part it
is about. The checker's own types (`Types.lean`) are built from these trees.

The positions, spans and tokens the parser shares with types are defined
here too, since a refinement keeps its tokens.
-/

namespace Firth.Elaborator

structure Position where
  offset : Nat
  line : Nat
  column : Nat
  deriving Repr, BEq, Nonempty

structure Span where
  start : Position
  stop : Position
  deriving Repr, BEq, Nonempty

inductive TokenKind where
  | identifier (text : String)
  | integer (text : String)
  | character (value : Char)
  | string (value : String)
  | symbol (text : String)
  deriving Repr, BEq, Inhabited

inductive Usage where
  | many | linear
  deriving Repr, BEq

structure Refinement where
  span : Span
  tokens : List TokenKind
  deriving Repr, BEq

mutual
/-- A type as written: a name, a head applied to its arguments, or a
quotation's type. An application always has at least one argument. -/
inductive TypeTree where
  /-- A type written as a name alone: `Int`, `Seq`, `inv.Item`. -/
  | name (name : String) (span : Span)
  /-- A head applied to type arguments: `Seq Int`, `Seq (Seq Int)`. `span`
  runs from the head to the end of the last argument. -/
  | app (head : String) (headSpan : Span) (args : List TypeTree) (span : Span)
  /-- What a quotation takes and leaves, each bottom to top:
  `[ x:Int -- y:Int ]`. The parser fills in the row of a quotation type that
  names none (`TypeTree.withRow`), so after parsing a side with no row is
  one that runs on the empty stack, as in a word whose own effect has no row. -/
  | quotation (input output : List TypeItem) (span : Span)
  deriving Repr, BEq

/-- One item of a quotation type. -/
inductive TypeItem where
  /-- A row variable, first in its side. `written` is false for one the
  parser filled in. -/
  | row (name : String) (span : Span) (written : Bool)
  | value (name : String) (type : TypeTree) (usage : Usage) (span : Span)
  deriving Repr, BEq
end

instance : Inhabited TypeTree :=
  ⟨.name "" { start := { offset := 0, line := 1, column := 1 }
              stop := { offset := 0, line := 1, column := 1 } }⟩

namespace TypeTree

def span : TypeTree → Span
  | .name _ span | .app _ _ _ span | .quotation _ _ span => span

/-- The name a type is written with: the name itself, or the head of an
application. A quotation type has none. -/
def head? : TypeTree → Option String
  | .name written _ | .app written _ _ _ => some written
  | .quotation .. => none

/-- The type in source notation, with one space between a head and each of
its arguments and parentheses around an argument that has arguments of its
own: `Seq Int`, `Seq (Seq Int)`. A quotation type shows only the rows and the
`^linear` usages written in it: `[ x:Int -- y:Int ]`. -/
partial def render : TypeTree → String
  | .name written _ => written
  | .app written _ args _ =>
      written ++ String.join (args.map fun arg => match arg with
        | .app .. => " (" ++ render arg ++ ")"
        | _ => " " ++ render arg)
  | .quotation input output _ =>
      let item : TypeItem → Option String
        | .row row _ written => if written then some row else none
        | .value label type usage _ =>
            some (s!"{label}:{render type}" ++ if usage == .linear then "^linear" else "")
      " ".intercalate (["["] ++ input.filterMap item ++ ["--"] ++ output.filterMap item ++ ["]"])

/-- The row a side of a quotation type starts with. -/
def rowOf : List TypeItem → Option (String × Bool)
  | .row row _ written :: _ => some (row, written)
  | _ => none

/-- The rows of the two sides of each quotation type in a type: `none` for a
side with no row. -/
partial def rows : TypeTree → List (Option String)
  | .name .. => []
  | .app _ _ args _ => args.flatMap rows
  | .quotation input output _ =>
      (rowOf input).map (·.1) :: (rowOf output).map (·.1) :: (input ++ output).flatMap fun
        | .value _ type _ _ => rows type
        | .row .. => []

/-- The type with a row in every quotation type that names none: `row` in
one that is not inside another, and in one that is, the row of the side of
the quotation type around it (`dec.quotation-parameter-rows`). With `row :=
none` such a quotation type runs on the empty stack. -/
partial def withRow (row : Option String) : TypeTree → TypeTree
  | .name written span => .name written span
  | .app head headSpan args span => .app head headSpan (args.map (withRow row)) span
  | .quotation input output span =>
      let side (items : List TypeItem) : List TypeItem :=
        let inner := ((rowOf items).map (·.1)).orElse fun _ => row
        let filled := items.map fun
          | .value label type usage at_ => .value label (withRow inner type) usage at_
          | item => item
        match rowOf items, row with
        | none, some row => .row row { start := span.start, stop := span.start } false :: filled
        | _, _ => filled
      .quotation (side input) (side output) span

end TypeTree

/-- Whether `name` has the form of a type variable: one ASCII capital letter,
then digits only, as in `T` or `A1`. No type has a name of this form
(`dec.generic-words`), so a variable that is not bound and a type that does
not exist are told apart. -/
def isTypeVariable (name : String) : Bool :=
  match name.toList with
  | first :: rest => 'A' ≤ first && first ≤ 'Z' && rest.all (fun c => '0' ≤ c && c ≤ '9')
  | [] => false

/-- The type variables written in a type, in the order they first appear. -/
partial def TypeTree.typeVariables : TypeTree → List (String × Span)
  | .name written span => if isTypeVariable written then [(written, span)] else []
  | .app _ _ args _ => args.flatMap typeVariables
  | .quotation input output _ => (input ++ output).flatMap fun
      | .row .. => []
      | .value _ type _ _ => type.typeVariables

/-- The type of a stack item: the tree, its usage, and any refinement
written after it. The usage and the refinement apply to the whole type. -/
structure TypeExpr where
  tree : TypeTree
  usage : Usage := .many
  refinements : List Refinement := []
  span : Span
  deriving Repr, BEq

/-- The type as the source writes it, for display: `Seq Int`. Not for
comparing types. -/
def TypeExpr.name (type : TypeExpr) : String := type.tree.render

end Firth.Elaborator
