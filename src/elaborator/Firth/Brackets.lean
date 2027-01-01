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
  /-- The brackets open where the parser stopped, innermost first: the first
  six, and how many more there are. -/
  «open» : List Open
  more : Nat
  /-- The item before that place, and where it ends. -/
  after : String × Position
  deriving Repr, BEq

private def textOf : TokenKind → String
  | .identifier text | .integer text | .symbol text => text
  | .character _ | .string _ => "a literal"

private def isName (tokens : Array Token) (i : Nat) (text : String) : Bool :=
  (tokens[i]?).any (·.kind == .identifier text)

/-- Whether the token before `i` is the `}` that closes the names of a `locals`:
only names are between it and the `{` after that word. -/
private def afterNames (tokens : Array Token) (i : Nat) : Bool :=
  (tokens[i - 1]?).any (·.kind == .symbol "}") && go (i - 2)
where
  go : Nat → Bool
    | 0 => false
    | i + 1 => match tokens[i + 1]? with
      | some { kind := .identifier _, .. } => go i
      | some { kind := .symbol "{", .. } => isName tokens i "locals"
      | _ => false

private def isLiteral : TokenKind → Bool
  | .integer _ | .string _ | .character _ => true
  | .identifier name => ["true", "false", "unit"].contains name
  | .symbol _ => false

/-- Whether the tokens from `i` are `{` and something no sequence literal
starts with: where `match` comes before it, the arms of a match. A literal
with a `[` after it is an arm as other languages write one. -/
def opensArms (tokens : Array Token) (i : Nat) : Bool :=
  (tokens[i]?).any (·.kind == .symbol "{") && (tokens[i + 1]?).any fun next =>
    next.kind != .symbol "}" && next.kind != .symbol "{" &&
      (!isLiteral next.kind || (tokens[i + 2]?).any (·.kind == .symbol "["))

/-- The open bracket at `i`. After `match` a `{` is that of the arms where the
parser reads them (`opensArms`), and where nothing is in it yet. The `{` around
the name of an arm's payload counts as one of a sequence: no report comes while
it is open. -/
private def openAt (tokens : Array Token) (i : Nat) : Option Open := do
  let token ← tokens[i]?
  let role : Role := if token.kind == .symbol "[" then .quotation
    else if isName tokens (i - 1) "locals" then .names
    else if afterNames tokens i then .localsBody
    else if isName tokens (i - 1) "match" && (opensArms tokens i || (tokens[i + 1]?).all (·.kind == .symbol "}")) then .match
    else .sequence
  pure ⟨role, token.span⟩

/-- The index of the first of `tokens` from `i` on that starts at `place` or
after it, and the indices of the brackets open there, innermost first: one pass
over the tokens. The parser has accepted those before it, so each closing one
closes the innermost. -/
def stopOf (tokens : Array Token) (place : Position) (i : Nat) (stack : List Nat := []) : Nat × List Nat :=
  if _ : i < tokens.size then
    let token := tokens[i]
    if token.span.start.offset ≥ place.offset then (i, stack) else
    match token.kind with
    | .symbol "[" | .symbol "{" => stopOf tokens place (i + 1) (i :: stack)
    | .symbol "]" | .symbol "}" => stopOf tokens place (i + 1) stack.tail
    | _ => stopOf tokens place (i + 1) stack
  else (i, stack)
termination_by tokens.size - i

/-- The report on a word whose body starts at `start`, when its brackets are
why the parser refused the token at `place`: a closing bracket, a `;`, the next
definition or the end of the source. A `:` starts a definition when a name and
the `(` of a stack effect follow it. -/
def reportOf (word : String) (inVocabulary : Bool) (tokens : Array Token) (start : Nat) (place : Position) :
    Option Report := do
  let (stop, «open») := stopOf tokens place start
  let wrong := match (tokens[stop]?).map (·.kind) with
    | none => true
    | some (.symbol "]") | some (.symbol "}") | some (.symbol ";") => true
    | some (.symbol ":") => (tokens[stop + 1]?).any (·.kind matches .identifier _) &&
        (tokens[stop + 2]?).any (·.kind == .symbol "(")
    | _ => false
  if !wrong then none
  let before ← tokens[stop - 1]?
  return { word, inVocabulary, «open» := (open.take 6).filterMap (openAt tokens), more := open.length - 6
           after := (textOf before.kind, before.span.stop) }

end Brackets

end Firth.Elaborator
