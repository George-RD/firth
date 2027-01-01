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
  /-- The names of a `locals`. -/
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

/-- What the `{` at `i` encloses. `named` is whether the token before it closed
the names of a `locals`. One with the name of an arm's payload counts as a
sequence: no report comes while it is open. -/
private def roleOf (tokens : Array Token) (i : Nat) (named : Bool) : Role :=
  let follows (text : String) := (tokens[i - 1]?).any (·.kind == .identifier text)
  if follows "locals" then .names
  else if named then .localsBody
  else if follows "match" && (tokens[i + 1]?).any (fun next => match next.kind with
    | .identifier name => !["true", "false", "unit"].contains name
    | .symbol "}" | .symbol "]" => true
    | _ => false) then .match
  else .sequence

/-- The brackets open at the first of `tokens` from `i` on that starts at
`place` or after it, innermost first, and the index of that token: one pass
over the tokens. None when a bracket before it closes another than the
innermost one. -/
def stopOf (tokens : Array Token) (place : Position) (i : Nat) (stack : List Open := []) (named : Bool := false) :
    Option (Nat × List Open) :=
  if _ : i < tokens.size then
    let token := tokens[i]
    if token.span.start.offset ≥ place.offset then some (i, stack) else
    match token.kind with
    | .symbol "[" => stopOf tokens place (i + 1) (⟨.quotation, token.span⟩ :: stack)
    | .symbol "{" => stopOf tokens place (i + 1) (⟨roleOf tokens i named, token.span⟩ :: stack)
    | .symbol "]" => match stack with
        | ⟨.quotation, _⟩ :: rest => stopOf tokens place (i + 1) rest
        | _ => none
    | .symbol "}" => match stack with
        | ⟨.quotation, _⟩ :: _ | [] => none
        | one :: rest => stopOf tokens place (i + 1) rest (one.role == .names)
    | _ => stopOf tokens place (i + 1) stack
  else some (i, stack)
termination_by tokens.size - i

/-- The report on a word whose body starts at `start`, when its brackets are
why the parser refused the token at `place`: a closing bracket, a `;`, the next
definition or the end of the source. A `:` starts a definition when a name and
the `(` of a stack effect follow it. -/
def reportOf (word : String) (inVocabulary : Bool) (tokens : Array Token) (start : Nat) (place : Position) :
    Option Report := do
  let (stop, «open») ← stopOf tokens place start
  let wrong := match (tokens[stop]?).map (·.kind) with
    | none => true
    | some (.symbol "]") | some (.symbol "}") | some (.symbol ";") => true
    | some (.symbol ":") => (tokens[stop + 1]?).any (·.kind matches .identifier _) &&
        (tokens[stop + 2]?).any (·.kind == .symbol "(")
    | _ => false
  if !wrong then none
  let before ← tokens[stop - 1]?
  return { word, inVocabulary, «open», after := (textOf before.kind, before.span.stop) }

end Brackets

end Firth.Elaborator
