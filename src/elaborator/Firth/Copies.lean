import elaborator.Firth.Parser

/-!
# Writing a quotation again at a use of the local that holds it

A quotation in a local has one type. Where two uses need two, the pipeline
(`copying`) checks the word with the quotation's text in place of a use, as its author
could have written it (`dec.quotation-copies`). This module makes that word. It knows
nothing of types: whether a copy helps is the checker's to say.

What is put in a copy keeps its place in the source, so a report names a place that the
author wrote.
-/

namespace Firth.Elaborator

/-- A use of a local, and where the quotation that stands in its place is written. -/
structure Copy where
  use : Span
  place : Span
  deriving Repr, BEq

/-- A name for the local that `binding` binds, unlike that of any other. No source can
write one with a space. -/
def LocatedName.distinct (binding : LocatedName) : LocatedName :=
  { binding with name := s!"{binding.name} {binding.span.start.offset}" }

/-- The local's name as the source writes it. -/
def LocatedName.asWritten (binding : LocatedName) : LocatedName :=
  { binding with name := (binding.name.takeWhile (· != ' ')).toString }

/-- `items` with a name of its own for each local, so that no block hides a local that a
copy uses. `names` are those in scope, innermost first. -/
partial def distinctNames (names : List (String × String)) (items : List Item) : List Item :=
  items.map fun
    | .word name span => .word ((names.lookup name).getD name) span
    | .quotation body span => .quotation (distinctNames names body) span
    | .locals bound body span =>
        .locals (bound.map (·.distinct))
          (distinctNames (bound.map (fun binding => (binding.name, binding.distinct.name)) ++ names) body) span
    | item => item

/-- The quotations written in `items`, by place. -/
private partial def quotationsIn (items : List Item) : List (Span × List Item) :=
  items.flatMap fun
    | .quotation body span => (span, body) :: quotationsIn body
    | .locals _ body _ => quotationsIn body
    | _ => []

/-- The names that blocks in `items` bind. -/
private partial def boundIn (items : List Item) : List String :=
  items.flatMap fun
    | .quotation body _ => boundIn body
    | .locals names body _ => names.map (·.name) ++ boundIn body
    | _ => []

/-- A word whose locals have names of their own, ready to be copied in. -/
structure Copyable where
  body : List Item
  quotations : List (Span × List Item)
  locals : List String

def Copyable.of (items : List Item) : Copyable :=
  let body := distinctNames [] items
  { body, quotations := quotationsIn body, locals := boundIn body }

/-- `name` as the source writes it, when it is that of a local. -/
def Copyable.asWritten (word : Copyable) (name : String) : String :=
  if word.locals.contains name then (name.takeWhile (· != ' ')).toString else name

/-- The locals that `items` uses and does not bind, first use first. -/
partial def Copyable.free (word : Copyable) (items : List Item) : List String :=
  (go items).eraseDups
where
  go (items : List Item) : List String :=
    items.flatMap fun
      | .word name _ => if word.locals.contains name then [name] else []
      | .quotation body _ => go body
      | .locals names body _ => (go body).filter fun name => !names.any (·.name == name)
      | _ => []

/-- How many operations `items` writes: each number, word, primitive and quotation, and
what is in it. A `locals` block is none, but its body counts. -/
partial def operations (items : List Item) : Nat :=
  (items.map fun
    | .quotation body _ => operations body + 1
    | .locals _ body _ => operations body
    | _ => 1).sum

/-- Why copies cannot be made. -/
inductive NoCopy where
  /-- A local that the quotation uses is not in scope at the use. -/
  | scope
  /-- They would add more than the number of operations given. -/
  | size
  deriving Repr, BEq

/-- The word's body with each of `copies` made, those in the text of a copy too, and how
many operations they add. It stops once that is more than `most`: a copy that holds
copies can double at every level. -/
partial def Copyable.withCopies (word : Copyable) (copies : List Copy) (most : Nat) :
    Except NoCopy (List Item × Nat) :=
  ((go false [] word.body).run 0)
where
  /-- One operation more, if it is in a copy. -/
  count (inCopy : Bool) : StateT Nat (Except NoCopy) Unit := do
    if inCopy then
      let added := (← get) + 1
      if added > most then throw .size
      set added
  go (inCopy : Bool) (scope : List String) (items : List Item) : StateT Nat (Except NoCopy) (List Item) :=
    items.mapM fun
      | .word name span => match copies.find? (·.use == span) with
          | none => do
              count inCopy
              pure (.word name span)
          | some copy => do
              let some body := word.quotations.lookup copy.place | throw .scope
              if !(word.free body).all scope.contains then throw .scope
              count true
              pure (.quotation (← go true scope body) span)
      | .quotation body span => do
          count inCopy
          pure (.quotation (← go inCopy scope body) span)
      | .locals names body span => do
          pure (.locals names (← go inCopy (names.map (·.name) ++ scope) body) span)
      | item => do
          count inCopy
          pure item

end Firth.Elaborator
