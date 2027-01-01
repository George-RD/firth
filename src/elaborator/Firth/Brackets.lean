import elaborator.Firth.TypeSyntax
import Std.Data.HashSet

/-!
Which closing bracket of a word's body most likely went wrong.

The parser meets a wrong count of closing brackets where it can read no
further. That place is a fact, but it does not say which bracket was meant.
Here single changes of the closing brackets up to there after which all of
them close are found: one `}`, `]` or `] if` added, left out, exchanged for
another or swapped with the next (`edits` says which are not tried). Which of them is meant is for the type
checker to say (`withBrackets`); where it accepts several, the
indentation of the lines may tell them apart (`layoutFaults`).

Nothing here decides whether a program is accepted. The parser has refused
the word, and its hint uses this.
-/

namespace Firth.Elaborator

structure Token where
  kind : TokenKind
  span : Span
  deriving Repr, BEq

namespace Brackets

/-- How large sources are, in numbers that one pass over their tokens gives. -/
structure Size where
  files : Nat := 1
  characters : Nat := 0
  tokens : Nat := 0
  /-- Those of `record` and `variant` declarations. -/
  types : Nat := 0
  /-- Those of `export` and of `use` declarations. -/
  exports : Nat := 0
  uses : Nat := 0
  /-- The characters of the longest token. -/
  longest : Nat := 0
  /-- The tokens of the longest stack effect. -/
  effect : Nat := 0
  deriving Repr, BEq

/-- The largest source for which a change is looked for, with the files it
imports. Each number is well above that of the largest program written for
this language when it was chosen. A larger one has the report alone, as the search
can take long in it: that is decided before any of the search is done. -/
def Size.most : Size :=
  { files := 50, characters := 200000, tokens := 50000, types := 1000, exports := 300, uses := 40, longest := 300, effect := 250 }

/-- As `Size.most`, for the body of the word: its tokens, and how many of them
are `compose`, each of which can double the values a quotation leaves. -/
def mostBody : Nat := 1500
@[inherit_doc mostBody] def mostCompositions : Nat := 4

/-- The most values on a stack for which a change is tried. -/
def mostValues : Nat := 100

/-- The most parts that the types on the stacks may have for each unit of work
(`Env.most`). Words in use have two at most. -/
def mostParts : Nat := 4

/-- The size of two sources together. -/
def Size.and (one other : Size) : Size :=
  { files := one.files + other.files, characters := one.characters + other.characters
    tokens := one.tokens + other.tokens, types := one.types + other.types
    exports := one.exports + other.exports, uses := one.uses + other.uses
    longest := max one.longest other.longest, effect := max one.effect other.effect }

def Size.fits (size : Size) : Bool :=
  let most := Size.most
  size.files ≤ most.files && size.characters ≤ most.characters && size.tokens ≤ most.tokens &&
    size.types ≤ most.types && size.exports ≤ most.exports && size.uses ≤ most.uses &&
    size.longest ≤ most.longest && size.effect ≤ most.effect

def sizeOf (source : String) (tokens : List Token) : Size := Id.run do
  let mut size : Size := { characters := source.utf8ByteSize, tokens := tokens.length }
  -- The declaration that a token is in, by its first word, and the tokens of
  -- the stack effect so far.
  let mut inside := ""
  let mut effect := 0
  for token in tokens do
    size := { size with longest := max size.longest (token.span.stop.offset - token.span.start.offset) }
    match token.kind with
    | .symbol "(" => effect := 1
    | .symbol ")" => effect := 0
    | .identifier text =>
        if inside.isEmpty && ["record", "variant", "export", "use"].contains text then inside := text
    | _ => pure ()
    if effect > 0 then
      size := { size with effect := max size.effect effect }
      effect := effect + 1
    match inside with
    | "record" | "variant" => size := { size with types := size.types + 1 }
    | "export" => size := { size with exports := size.exports + 1 }
    | "use" => size := { size with uses := size.uses + 1 }
    | _ => pure ()
    let ends := if inside == "record" || inside == "variant" then "}" else ";"
    if token.kind == .symbol ends then inside := ""
  return size

/-- The work that the search may do in a file that is small enough:
`ErasureResult.work`, the tokens of each changed body, and the lookup of the
words it calls. It is counted and not timed, so a report is the same everywhere. -/
def limit : Nat := 1000000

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
  /-- Its place among the tokens of the body. -/
  index : Nat
  deriving Repr, BEq

/-- What was done to one closing bracket: `}`, `]` or `] if`. -/
inductive Change where
  | missing (closer : String)
  | surplus (closer : String)
  | instead (written meant : String)
  | swapped (first second : String)
  deriving Repr, BEq

/-- A change that closes every bracket of a word. -/
structure Repair where
  change : Change
  /-- The closing brackets, side by side, that the change is among, as they
  are to be written: with `if`, and the word's `;` when it is there. Only what
  is to be added, when none of them is written yet. -/
  run : List String
  /-- Where that run starts in the source, or where it belongs when nothing
  of it is written. -/
  start : Position
  /-- Whether any of the run is written. -/
  written : Bool
  /-- The item before the run. -/
  after : String
  /-- When the word has no `;`, which is to be written too: the item it goes
  after, and where that ends. -/
  ends : Option (String × Position) := none
  deriving Repr, BEq

/-- What the search for the change that was meant came to. -/
inductive Outcome where
  /-- No search: other words are not known, or it would be too much work. -/
  | untried
  /-- Every bracket closes, and only the word's `;` is missing. `checked` is
  whether the word type-checks with it. -/
  | unended (after : String) (place : Position) (checked : Bool)
  /-- The word type-checks with this change: with no other (`alone`), or with
  others that fit the indentation of the lines less well. -/
  | likely (repair : Repair) (alone : Bool)
  /-- It does with several, and nothing tells which is meant. -/
  | several
  /-- It does with none. -/
  | noneFits
  deriving Repr, BEq

/-- What a report says of a word whose brackets do not close. -/
structure Report where
  word : String
  /-- The brackets open where the parser stopped, innermost first. -/
  «open» : List Open
  outcome : Outcome := .untried
  deriving Repr, BEq

private def textOf : TokenKind → String
  | .identifier text | .integer text | .symbol text => text
  | .character _ | .string _ => "a literal"

private def textAt (tokens : Array Token) (i : Nat) : String := (tokens[i]?).elim "" (textOf ·.kind)

/-- The brackets open before each of `tokens`, a word's body, innermost
first, up to where they stop making sense: at a closing bracket that closes
another than the innermost one or none at all, at a `;` inside a bracket, or at
the end when no `;` comes first. And whether they do: not when all are closed
at the body's `;`. -/
private def openBefore (tokens : Array Token) : Array (List Open) × Bool := Id.run do
  let mut stack : List Open := []
  let mut before : Array (List Open) := #[]
  -- The brace that closed last, when it closed the names of a `locals`.
  let mut named := false
  for i in [0:tokens.size] do
    let some token := tokens[i]? | break
    before := before.push stack
    let previous := if i == 0 then none else tokens[i - 1]?
    let follows (text : String) := previous.any (·.kind == .identifier text)
    match token.kind with
    | .symbol "[" => stack := ⟨.quotation, token.span, i⟩ :: stack
    | .symbol "{" =>
        let inMatch := match stack with
          | ⟨.match, _, _⟩ :: _ => true
          | _ => false
        let next := tokens[i + 1]?
        let role : Role := if follows "locals" || inMatch then .names
          else if named then .localsBody
          else if follows "match" && next.any (fun next => match next.kind with
            | .identifier name => !["true", "false", "unit"].contains name
            | .symbol "}" | .symbol "]" => true
            | _ => false) then .match
          else .sequence
        stack := ⟨role, token.span, i⟩ :: stack
    | .symbol "]" => match stack with
        | ⟨.quotation, _, _⟩ :: rest => stack := rest
        | _ => return (before, true)
    | .symbol "}" => match stack with
        | ⟨.quotation, _, _⟩ :: _ | [] => return (before, true)
        | _ :: rest => stack := rest
    | .symbol ";" => return (before, !stack.isEmpty)
    | _ => pure ()
    -- What stood after `locals` and before this `}`.
    named := token.kind == .symbol "}" && closedNames tokens i
  return (before.push stack, true)
where
  /-- Whether the `}` at `i` closes the names of a `locals`: only names are
  between it and the `{` after that word. -/
  closedNames (tokens : Array Token) (i : Nat) : Bool := Id.run do
    let mut j := i
    while j > 0 do
      j := j - 1
      match (tokens[j]?.map (·.kind) : Option TokenKind) with
      | some (.identifier _) => pure ()
      | some (.symbol "{") => return j > 0 && (tokens[j - 1]?).any (·.kind == .identifier "locals")
      | _ => return false
    return false

/-- Where the brackets of `tokens`, a word's body, stop making sense, and the
brackets open there. None when they close at the body's `;`. -/
def stopOf (tokens : Array Token) : Option (Nat × List Open) :=
  let (before, wrong) := openBefore tokens
  if wrong then before.back?.map (before.size - 1, ·) else none

/-- The tokens from `start` to `stop` replaced by `new`. -/
structure Edit where
  change : Change
  start : Nat
  stop : Nat
  new : List String
  deriving Repr, BEq

/-- A `}`, a `]` or a `] if`: where it starts and stops. -/
private structure Closing where
  start : Nat
  stop : Nat
  text : String

private def isCloser (text : String) : Bool := text == "]" || text == "}"

/-- The closing brackets among `tokens` up to the one at `last`. -/
private def closings (tokens : Array Token) (last : Nat) : List Closing := Id.run do
  let mut found : List Closing := []
  let mut i := 0
  while i ≤ last && i < tokens.size do
    let text := textAt tokens i
    let one : Closing := if text == "]" && textAt tokens (i + 1) == "if" then ⟨i, i + 2, "] if"⟩ else ⟨i, i + 1, text⟩
    if isCloser text then found := one :: found
    i := one.stop
  return found.reverse

/-- Where a `locals` body has another meaning if it ends before the token: at
each use of a name that the body binds and that would mean something else after
it, a word, by `hides`, or an outer local. A use inside brackets counts at the
start of the item straight inside that body that has them: at the `locals` of
a nested block, and at the type of a `match`. -/
private def rebound (tokens : Array Token) (before : Array (List Open)) (hides : String → Bool) :
    Array Bool := Id.run do
  let mut bound : Std.HashSet String := {}
  let mut twice : Std.HashSet String := {}
  -- The names between braces that closed last, and for each body that is open
  -- the place of its `{`, its names, and the start of the last item straight inside it.
  let mut names : List String := []
  let mut bodies : List (Nat × List String × Nat) := []
  let mut found := Array.replicate before.size false
  for (inside, i) in before.toList.zipIdx do
    let text := textAt tokens i
    let isName := (tokens[i]?).any (·.kind matches .identifier _)
    match inside with
    | ⟨.names, _, _⟩ :: _ =>
        if isName then
          names := text :: names
          if bound.contains text then twice := twice.insert text else bound := bound.insert text
    | ⟨.localsBody, _, start⟩ :: _ =>
        if (bodies.head?).all (·.1 != start) then bodies := (start, names, i) :: bodies
        let opened := if text == "{" then ((before[i + 1]?).bind (·.head?)).map (·.role) else none
        let item := match opened with
          -- The `locals` before it starts the item.
          | some .names | some .localsBody => none
          | some .match => some (i - 2)
          | _ => some i
        if let (some item, (_, binds, _) :: rest) := (item, bodies) then bodies := (start, binds, item) :: rest
    | _ => pure ()
    if isName && !(inside.head?).any (·.role == .names) && (twice.contains text || (bound.contains text && hides text)) then
      if let some (_, _, place) := bodies.find? (·.2.1.contains text) then found := found.set! place true
    if text == "locals" then names := []
    if text == "}" && (inside.head?).any (·.role == .localsBody) then bodies := bodies.tail
  return found

/-- The single changes to try, none of them after the token at `stop`, where
the brackets stop making sense. `before` are the brackets open before each token.
Changes that give the same text are one: a `}` more beside others is put before
them all. So are those that differ only in where a `locals` body ends
inside the brackets around it: it ends last. Where that has another meaning, by
`rebound`, it is tried there too. -/
private def edits (tokens : Array Token) (before : Array (List Open)) (stop : Nat) (hides : String → Bool) :
    List Edit := Id.run do
  let mut found : List Edit := []
  let rebound := rebound tokens before hides
  for gap in [1:stop + 1] do
    let some («open» :: _) := before[gap]? | continue
    let previous := textAt tokens (gap - 1)
    let next := textAt tokens gap
    let add (unit : String) (new : List String) : Edit := { change := .missing unit, start := gap, stop := gap, new }
    if «open».role == .quotation then
      if previous != "]" then found := add "]" ["]"] :: found
      -- Both quotations of an `if` are nearly always written before it.
      if !(previous == "if" && gap > 1 && textAt tokens (gap - 2) == "]") && «open».index > 0 &&
          textAt tokens («open».index - 1) == "]" then found := add "] if" ["]", "if"] :: found
    else if previous != "}" && («open».role != .localsBody || isCloser next || next == ";" || gap == tokens.size ||
        (rebound[gap]?).getD false) then
      found := add "}" ["}"] :: found
  -- The bracket after the last may be the one that belongs before it.
  let written := (closings tokens (stop + 2)).toArray
  for (one, i) in written.toList.zipIdx do
    if one.start > stop then break
    let beside := written[i + 1]?.filter (·.start == one.stop)
    let again := i > 0 && (written[i - 1]?).any fun before => before.stop == one.start && before.text == one.text
    if !again then found := { change := .surplus one.text, start := one.start, stop := one.stop, new := [] } :: found
    for unit in ["}", "]", "] if"] do
      if unit != one.text then
        found := { change := .instead one.text unit, start := one.start, stop := one.stop, new := unit.splitOn " " } :: found
    if let some next := beside then
      if next.text != one.text then
        found := { change := .swapped one.text next.text, start := one.start, stop := next.stop
                   new := next.text.splitOn " " ++ one.text.splitOn " " } :: found
  return found.reverse

/-- The tokens after `edit`, ended by a `;`. One that was added has no width,
and is where the token before it ends. -/
def Edit.apply (edit : Edit) (tokens : Array Token) : Array Token :=
  let at_ (i : Nat) : Span := match (if i == 0 then none else tokens[i - 1]?) with
    | some token => { start := token.span.stop, stop := token.span.stop }
    | none => { start := { offset := 0, line := 1, column := 1 }, stop := { offset := 0, line := 1, column := 1 } }
  let added := edit.new.map fun text =>
    ({ kind := if text == "if" then .identifier text else .symbol text, span := at_ edit.start } : Token)
  let ended := (tokens.back?).any (·.kind == .symbol ";")
  tokens.extract 0 edit.start ++ added.toArray ++ tokens.extract edit.stop tokens.size ++
    (if ended then #[] else #[{ kind := .symbol ";", span := at_ tokens.size }])

/-- The single changes after which every bracket of `tokens` closes, and what
is left of `budget`, which counts the brackets read. None when it is not
enough. `hides` is whether a local of that name hides a word. -/
def closingEdits (tokens : Array Token) (budget : Nat) (hides : String → Bool := fun _ => false) : Option (List Edit × Nat) := Id.run do
  let (before, wrong) := openBefore tokens
  if !wrong || tokens.size > budget then return none
  let mut left := budget - tokens.size
  -- The brackets that are written, for each token how many come before it, and
  -- the closers that are due there.
  let mut brackets : Array String := #[]
  let mut counts : Array Nat := #[]
  let mut dues : Array (List String) := #[[]]
  for token in tokens do
    counts := counts.push brackets.size
    let text := match token.kind with
      | .symbol text => text
      | _ => ""
    let due := dues.back!
    if isCloser text || text == "[" || text == "{" then brackets := brackets.push text
    dues := dues.push (if text == "[" then "]" :: due else if text == "{" then "}" :: due
      else if isCloser text then due.tail else due)
  let mut found : List Edit := []
  for edit in edits tokens before (before.size - 1) hides do
    let mut stack := (dues[edit.start]?).getD []
    let mut closes := true
    for text in edit.new do
      if isCloser text then
        if stack.head? == some text then stack := stack.tail else closes := false
    if left == 0 then return none
    left := left - 1
    for i in [(counts[edit.stop]?).getD brackets.size:brackets.size] do
      if !closes then break
      if left == 0 then return none
      left := left - 1
      let text := (brackets[i]?).getD ""
      if isCloser text then
        if stack.head? == some text then stack := stack.tail else closes := false
      else stack := (if text == "[" then "]" else "}") :: stack
    if closes && stack.isEmpty then found := edit :: found
  return some (found.reverse, left)

/-- Whether the lines of `tokens` start in more than one column. Else their
indentation says nothing. -/
def indents (tokens : Array Token) : Bool := Id.run do
  let mut columns : List Nat := []
  let mut line := 0
  for token in tokens do
    if token.span.start.line != line then
      line := token.span.start.line
      if !columns.contains token.span.start.column then
        if columns.isEmpty then columns := [token.span.start.column] else return true
  return false

/-- How much the lines speak against `edit`: a line that is not indented
deeper than the line of a bracket it is inside, one indented deeper than a
bracket that is closed before it, a closing bracket added between two items of a line,
and one that leaves nothing in its brackets. -/
def layoutFaults (tokens : Array Token) (edit : Edit) : Nat := Id.run do
  let edited := edit.apply tokens
  let mut faults := 0
  -- For each open bracket, the column of its line, its own when it starts
  -- one, and whether it is a `[`.
  let mut stack : List (Nat × Option Nat × Bool) := []
  let mut closed : List Nat := []
  let mut line := 0
  let mut indent := 0
  for token in edited do
    let start := token.span.start
    let text := match token.kind with
      | .symbol text => text
      | _ => ""
    let first := start.line != line
    if first then
      line := start.line
      indent := start.column
      if !isCloser text then
        if let some (outer, _, quotation) := stack.head? then
          if start.column < outer || (quotation && start.column == outer) then faults := faults + 1
        if closed.any (start.column > ·) then faults := faults + 1
      closed := []
    if text == "[" || text == "{" then
      stack := (indent, if first then some start.column else none, text == "[") :: stack
    else if isCloser text then
      if let some (_, some column, _) := stack.head? then closed := column :: closed
      stack := stack.tail
  if let .missing _ := edit.change then
    let previous := textAt tokens (edit.start - 1)
    let next := textAt tokens edit.start
    let lineOf (i : Nat) := (tokens[i]?).map (·.span.start.line)
    if !isCloser previous && previous != "if" && !isCloser next && next != ";" &&
        lineOf (edit.start - 1) == lineOf edit.start then faults := faults + 1
  if edit.new.head?.any isCloser && ["[", "{"].contains (textAt tokens (edit.start - 1)) then faults := faults + 1
  return faults

/-- `edit` as a report describes it. -/
def repairOf (tokens : Array Token) (edit : Edit) : Repair := Id.run do
  let edited := edit.apply tokens
  let closing (i : Nat) : Bool := ["]", "}", "if"].contains (textAt edited i)
  let mut start := edit.start
  while start > 0 && closing (start - 1) do start := start - 1
  let mut stop := edit.start
  while closing stop do stop := stop + 1
  if textAt edited stop == ";" then stop := stop + 1
  let isWritten (token : Token) : Bool := token.span.start.offset < token.span.stop.offset
  let run := (edited.extract start stop).toList
  -- Some closing bracket of the run is written, or one is replaced.
  let written := edit.stop > edit.start || run.any fun token => isWritten token && token.kind != .symbol ";"
  let run := if written then run else run.filter (!isWritten ·)
  let before : Option Token := if start == 0 then none else tokens[start - 1]?
  let place : Option Position := match written, before with
    | false, some token => some token.span.stop
    | _, _ => (tokens[start]?).map (·.span.start)
  let last := if edit.stop == tokens.size then before.orElse fun _ => tokens[start]? else tokens.back?
  let ends := if (tokens.back?).any (·.kind == .symbol ";") then none
    else last.map fun token => (textOf token.kind, token.span.stop)
  return { change := edit.change, run := run.map (textOf ·.kind), written, ends
           start := place.getD { offset := 0, line := 1, column := 1 }
           after := (before.map (textOf ·.kind)).getD "" }

/-- The report on a body whose brackets all close and that has no `;`. -/
def unended (tokens : Array Token) (checked : Bool) : Outcome :=
  .unended ((tokens.back?.map (textOf ·.kind)).getD "")
    ((tokens.back?.map (·.span.stop)).getD { offset := 0, line := 1, column := 1 }) checked

end Brackets

end Firth.Elaborator
