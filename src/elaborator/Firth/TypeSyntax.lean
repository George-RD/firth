/-!
# Types as the source writes them

A type in a stack effect is a tree (`todo.type-expression-trees`): a name, or
a name applied to type arguments, as in `Seq Int` or `Seq (Seq Int)`. The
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

/-- A type as written: a name, or a head applied to its arguments. An
application always has at least one argument. -/
inductive TypeTree where
  /-- A type written as a name alone: `Int`, `Seq`, `inv.Item`. -/
  | name (name : String) (span : Span)
  /-- A head applied to type arguments: `Seq Int`, `Seq (Seq Int)`. `span`
  runs from the head to the end of the last argument. -/
  | app (head : String) (headSpan : Span) (args : List TypeTree) (span : Span)
  deriving Repr, BEq, Nonempty

namespace TypeTree

def span : TypeTree → Span
  | .name _ span | .app _ _ _ span => span

/-- The name a type is written with: the name itself, or the head of an
application. -/
def head : TypeTree → String
  | .name written _ | .app written _ _ _ => written

/-- The type in source notation, with one space between a head and each of
its arguments and parentheses around an argument that has arguments of its
own: `Seq Int`, `Seq (Seq Int)`. -/
partial def render : TypeTree → String
  | .name written _ => written
  | .app written _ args _ =>
      written ++ String.join (args.map fun arg => match arg with
        | .name argument _ => " " ++ argument
        | applied => " (" ++ render applied ++ ")")

end TypeTree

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
