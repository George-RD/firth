import elaborator.Firth.TypeSyntax

/-!
Which brackets of a word's body are open where the parser stopped at a closing
bracket that does not fit, or at the end of the word. Nothing here decides
whether a program is accepted. The parser has refused the word, and its
message uses this.
-/

namespace Firth.Elaborator

structure Token where
  kind : TokenKind
  span : Span
  deriving Repr, BEq

namespace Brackets

/-- What a bracket encloses. -/
inductive Role where
  | quotation
  /-- The names of a `locals`, or of the payload of an arm. -/
  | names
  | localsBody
  | «match»
  | sequence
  deriving Repr, BEq

/-- A bracket that is still open. -/
structure Open where
  role : Role
  span : Span
  deriving Repr, BEq

/-- What a report says of a word whose brackets do not close. -/
structure Report where
  word : String
  /-- Whether the word is in a vocabulary, which a `}` closes too. -/
  inVocabulary : Bool
  /-- The brackets open where the parser stopped, innermost first. -/
  «open» : List Open
  /-- The item before that place, and where it ends. -/
  after : String × Position
  deriving Repr, BEq

private def textOf : TokenKind → String
  | .identifier text | .integer text | .symbol text => text
  | .character _ | .string _ => "a literal"

/-- The brackets open at the first of `tokens` that starts at `place` or after
it, innermost first, and the index of that token: one pass over the tokens from
`start`, where the body of a word starts. None when a bracket before it closes
another than the innermost one. -/
def stopOf (tokens : Array Token) (start : Nat) (place : Position) : Option (Nat × List Open) := do
  let mut stack : List Open := []
  -- Whether the last token closed the names of a `locals`.
  let mut named := false
  for i in [start:tokens.size] do
    let some token := tokens[i]? | none
    if token.span.start.offset ≥ place.offset then return (i, stack)
    let follows (text : String) := i > start && (tokens[i - 1]?).any (·.kind == .identifier text)
    let inMatch := (stack.head?).any (·.role == .match)
    let afterNames := named
    named := false
    match token.kind with
    | .symbol "[" => stack := ⟨.quotation, token.span⟩ :: stack
    | .symbol "{" =>
        let role : Role := if follows "locals" || inMatch then .names
          else if afterNames then .localsBody
          else if follows "match" && (tokens[i + 1]?).any (fun next => match next.kind with
            | .identifier name => !["true", "false", "unit"].contains name
            | .symbol "}" | .symbol "]" => true
            | _ => false) then .match
          else .sequence
        stack := ⟨role, token.span⟩ :: stack
    | .symbol "]" => match stack with
        | ⟨.quotation, _⟩ :: rest => stack := rest
        | _ => none
    | .symbol "}" => match stack with
        | ⟨.quotation, _⟩ :: _ | [] => none
        | one :: rest =>
            named := one.role == .names && !(rest.head?).any (·.role == .match)
            stack := rest
    | _ => pure ()
  return (tokens.size, stack)

/-- The report on a word whose body starts at `start`, when its brackets are
why the parser stopped at `place`: at a closing bracket that closes another than
the innermost one or none, at a `;` inside a bracket, at the next definition or
at the end of the source. A `:` starts a definition when a name and the `(` of
a stack effect follow it. -/
def reportOf (word : String) (inVocabulary : Bool) (tokens : Array Token) (start : Nat) (place : Position) :
    Option Report := do
  let (stop, «open») ← stopOf tokens start place
  let wrong := match (tokens[stop]?).map (·.kind) with
    | none => true
    | some (.symbol "]") => !(open.head?).any (·.role == .quotation)
    | some (.symbol "}") => (open.head?).all (·.role == .quotation)
    | some (.symbol ";") => !open.isEmpty
    | some (.symbol ":") => (tokens[stop + 1]?).any (·.kind matches .identifier _) &&
        (tokens[stop + 2]?).any (·.kind == .symbol "(")
    | _ => false
  if !wrong then none
  let before ← tokens[stop - 1]?
  return { word, inVocabulary, «open», after := (textOf before.kind, before.span.stop) }

end Brackets

end Firth.Elaborator
