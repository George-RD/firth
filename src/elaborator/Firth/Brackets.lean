import elaborator.Firth.TypeSyntax

/-!
Where the brackets of a word's body most likely went wrong.

The parser meets a wrong count of closing brackets where it can read no
further. That place is a fact, but it does not say which bracket was meant.
Here the changes of one place among the closing brackets, up to there, are
tried in turn: `}`, `]` or `] if` added (up to three times), taken away or
exchanged. One after which every bracket closes and the body can be read is
weighed by what bodies look like: `if` follows two quotations, two quotations
side by side are followed by something that takes them, a `locals` body is the
last thing in its brackets, and a line is indented deeper than the line of
every bracket it is inside, and not than one that is closed. Only when one
change is the best alone is it offered, as likely.

Nothing here decides whether a program is accepted. The parser has refused
the word, and its hint uses this.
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

/-- What was done to the closing brackets at one place. -/
inductive Change where
  /-- `count` of `closer` added. -/
  | missing (closer : String) (count : Nat)
  /-- `count` of `closer` taken away. -/
  | surplus (closer : String) (count : Nat)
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
  deriving Repr, BEq

/-- What a report says of a word whose brackets do not close. -/
structure Report where
  word : String
  /-- The brackets open where the parser stopped, innermost first. -/
  «open» : List Open
  /-- The likely change, if one stands out. -/
  repair : Option Repair := none
  /-- Whether the word is accepted with that change, when that was tried. -/
  accepted : Option Bool := none
  /-- Whether several changes would do as well as each other. -/
  several : Bool := false
  deriving Repr, BEq

/-- A token as the search reads it. `place` is its index in the body, or none
for one the search put there. `first` is whether it starts its line, and
`indent` where its line starts. -/
private structure Piece where
  text : String
  literal : Bool := false
  name : Bool := false
  place : Option Nat := none
  column : Nat := 0
  indent : Nat := 0
  first : Bool := false
  deriving Nonempty

private def textOf : TokenKind → String
  | .identifier text | .integer text | .symbol text => text
  | .character _ | .string _ => "a literal"

private def pieces (tokens : Array Token) : Array Piece :=
  (tokens.foldl (init := ((#[] : Array Piece), 0, 0)) fun (done, line, indent) token =>
    let start := token.span.start
    let first := start.line != line
    let indent := if first then start.column else indent
    let literal := match token.kind with
      | .integer _ | .character _ | .string _ => true
      | .identifier name => ["true", "false", "unit"].contains name
      | .symbol _ => false
    (done.push { text := textOf token.kind, literal, name := token.kind matches .identifier _
                 place := some done.size, column := start.column, indent, first }, start.line, indent)).1

/-- A bracket the reading is inside, or the whole body (`none`). -/
private structure Frame where
  role : Option Role
  /-- The body of an arm: its `]` ends no quotation. -/
  arm : Bool := false
  piece : Piece := { text := "" }
  /-- How many quotations end what has been read inside it. -/
  quotations : Nat := 0
  /-- Whether a `locals` body ends it. -/
  afterBlock : Bool := false
  /-- For a match: whether a case has been read and its body has not. -/
  inArm : Bool := false

/-- What the next piece has to be. -/
private inductive Due where
  | anything
  /-- The `{` of a `locals`' names. -/
  | names
  /-- The `{` of a `locals`' body. -/
  | block
  /-- The name of a primitive. -/
  | primitive
  /-- The `{` of a match. -/
  | arms
  deriving BEq

private inductive Fault where
  | ifShape | pair | afterBlock | tooShallow | tooDeep
  deriving BEq

/-- How much a fault speaks against a change. -/
private def Fault.weight : Fault → Nat
  | .afterBlock => 1
  | _ => 2

/-- A body read up to some piece. -/
private structure Reading where
  frames : List Frame := [{ role := none }]
  due : Due := .anything
  /-- The brackets closed since the last line started. -/
  closed : List Frame := []
  faults : List (Fault × Option Nat) := []

private instance : Inhabited Reading := ⟨{}⟩

/-- `reading` after the piece at `i`, or none when no body reads so. -/
private def step (body : Array Piece) (reading : Reading) (i : Nat) : Option Reading := do
  let piece ← body[i]?
  let frame :: outer := reading.frames | none
  let text := piece.text
  let closer := text == "]" || text == "}"
  -- What the start of a line says.
  let reading := if !piece.first then reading else
    let shallow := !closer && frame.role.isSome && piece.column ≤ frame.piece.indent
    let deep := !closer && reading.closed.any fun closed => closed.piece.first && piece.column > closed.piece.column
    { reading with
      closed := []
      faults := (if shallow then [(.tooShallow, piece.place)] else []) ++
        (if deep then [(.tooDeep, piece.place)] else []) ++ reading.faults }
  let faulty (fault : Fault) (when_ : Bool) (reading : Reading) : Reading :=
    if when_ then { reading with faults := (fault, piece.place) :: reading.faults } else reading
  let enter (role : Role) (arm : Bool := false) (frames := reading.frames) : Reading :=
    { reading with frames := { role := some role, arm, piece } :: frames, due := .anything }
  -- An item that is neither a quotation nor a `locals` body.
  let item (reading : Reading) : Reading :=
    { reading with due := .anything
                   frames := { frame with quotations := 0, afterBlock := false } :: outer }
  match reading.due with
  | .names => if text == "{" then some (enter .names) else none
  | .block => if text == "{" then some (enter .localsBody) else none
  | .arms => if text == "{" then some (enter .match) else none
  | .primitive => if closer || text == ";" then none else some (item reading)
  | .anything =>
  match frame.role with
  | some .names =>
      if text == "}" then
        match outer with
        | { role := some .match, .. } :: _ => some { reading with frames := outer }
        | _ => some { reading with frames := outer, due := .block }
      else if piece.name && !piece.literal then some reading else none
  | some .sequence =>
      if text == "{" then some (enter .sequence)
      else if text == "}" then match outer with
        | around :: rest => some { reading with frames :=
            (if around.role == some .sequence then around else { around with quotations := 0, afterBlock := false }) :: rest }
        | [] => none
      else if piece.literal then some reading else none
  | some .match =>
      if text == "}" && !frame.inArm then match outer with
        | around :: rest => some { reading with
            closed := frame :: reading.closed
            frames := { around with quotations := 0, afterBlock := false } :: rest }
        | [] => none
      else if frame.inArm then
        if text == "[" then some (enter .quotation true ({ frame with inArm := false } :: outer))
        else if text == "{" then some (enter .names)
        else none
      else if piece.name && !piece.literal then
        some { reading with frames := { frame with inArm := true } :: outer }
      else none
  | _ =>
      if text == "[" then some (faulty .afterBlock frame.afterBlock (enter .quotation))
      else if closer then
        if (text == "]") != (frame.role == some .quotation) || frame.role.isNone then none else
        match outer with
        | around :: rest =>
            let around := if frame.arm then around
              else if text == "]" then { around with quotations := around.quotations + 1, afterBlock := false }
              else { around with quotations := 0, afterBlock := true }
            some (faulty .pair (frame.quotations ≥ 2)
              { reading with closed := frame :: reading.closed, frames := around :: rest })
        | [] => none
      else if text == "{" then some (enter .sequence)
      else if text == ";" then if outer.isEmpty then some reading else none
      else if text == ":" then none
      else if text == "locals" then some { reading with due := .names }
      else if text == "prim" then
        some { faulty .afterBlock frame.afterBlock reading with due := .primitive }
      else if text == "match" && (body[i + 1]?).any (·.text == "{") &&
          (body[i + 2]?).any (fun next => !next.literal && next.text != "{") then
        some { item reading with due := .arms }
      else some (item (faulty .ifShape (text == "if" && frame.quotations < 2)
        (faulty .afterBlock (frame.afterBlock && text != "if") reading)))

/-- The whole of `body` read on from the piece at `i`, up to its `;`, which
is its last piece. -/
private def readOn (body : Array Piece) (reading : Reading) (i : Nat) : Option Reading := do
  let mut reading := reading
  for j in [i:body.size] do
    reading ← step body reading j
  match reading.frames, reading.due with
  | [_], .anything => some reading
  | _, _ => none

/-- Where the brackets of `tokens`, a word's body, stop making sense: at a
closing bracket that closes another than the innermost one or none at all, at
a `;` inside a bracket, or at the end when no `;` comes first; and the
brackets open there. None when they close at the body's `;`. -/
def stopOf (tokens : Array Token) : Option (Nat × List Open) := Id.run do
  let mut stack : List Open := []
  -- The brace that closed last, when it closed the names of a `locals`.
  let mut named := false
  for i in [0:tokens.size] do
    let some token := tokens[i]? | break
    let previous := if i == 0 then none else tokens[i - 1]?
    let follows (text : String) := previous.any (·.kind == .identifier text)
    match token.kind with
    | .symbol "[" => stack := ⟨.quotation, token.span⟩ :: stack
    | .symbol "{" =>
        let inMatch := match stack with
          | ⟨.match, _⟩ :: _ => true
          | _ => false
        let next := tokens[i + 1]?
        let role : Role := if follows "locals" || inMatch then .names
          else if named then .localsBody
          else if follows "match" && next.any (fun next => match next.kind with
            | .identifier name => !["true", "false", "unit"].contains name
            | .symbol "}" | .symbol "]" => true
            | _ => false) then .match
          else .sequence
        stack := ⟨role, token.span⟩ :: stack
    | .symbol "]" => match stack with
        | ⟨.quotation, _⟩ :: rest => stack := rest
        | _ => return some (i, stack)
    | .symbol "}" => match stack with
        | ⟨.quotation, _⟩ :: _ | [] => return some (i, stack)
        | _ :: rest => stack := rest
    | .symbol ";" => return if stack.isEmpty then none else some (i, stack)
    | _ => pure ()
    -- What stood after `locals` and before this `}`.
    named := token.kind == .symbol "}" && closedNames tokens i
  return some (tokens.size, stack)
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

/-- `body` with the pieces from `start` to `stop` replaced by `new`. -/
private structure Edit where
  change : Change
  start : Nat
  stop : Nat
  new : List String
  cost : Nat

private def Edit.apply (edit : Edit) (body : Array Piece) : Array Piece :=
  body.extract 0 edit.start ++ (edit.new.map fun text => { text, name := text == "if" : Piece }).toArray ++
    body.extract edit.stop body.size

/-- A `}`, a `]` or a `] if` of `body`: where it starts and stops. -/
private structure Closing where
  start : Nat
  stop : Nat
  text : String

private def closings (body : Array Piece) (last : Nat) : List Closing := Id.run do
  let mut found : List Closing := []
  let mut i := 0
  while i ≤ last && i < body.size do
    let text := (body[i]?).elim "" (·.text)
    if text == "]" && (body[i + 1]?).any (·.text == "if") then
      found := ⟨i, i + 2, "] if"⟩ :: found
      i := i + 2
    else
      if text == "]" || text == "}" then found := ⟨i, i + 1, text⟩ :: found
      i := i + 1
  return found.reverse

/-- The changes to try, none of them after the piece at `last`, where the
brackets stop making sense. Those far before it are left out of a long body. -/
private def edits (body : Array Piece) (last : Nat) : List Edit :=
  -- The bracket after the last may be the one that belongs before it.
  let written := (closings body (last + 2)).reverse.take 150 |>.reverse
  -- Where a quotation may end without its bracket.
  let ends := (List.range (min (last + 1) body.size)).filter fun i =>
    (body[i]?).any fun piece => piece.first || piece.text == "[" || piece.text == "if"
  let gaps := (written.flatMap (fun one => [one.start, one.stop]) ++ ends.reverse.take 150 ++ [last]).eraseDups.filter
    fun gap => 0 < gap && gap ≤ last
  let units := ["}", "]", "] if"]
  let added := gaps.flatMap fun gap => units.flatMap fun unit => [1, 2, 3].map fun count =>
    { change := .missing unit count, start := gap, stop := gap
      new := (List.replicate count (unit.splitOn " ")).flatten, cost := 2 * (count - 1) : Edit }
  let rec others : List Closing → List Edit
    | [] => []
    | one :: rest =>
        -- The same bracket up to three times side by side.
        let same := (rest.take 2).foldl (init := ([one], true)) (fun (same, on) next =>
          if on && next.text == one.text && (same.head?.map (·.stop)) == some next.start then (next :: same, true)
          else (same, false)) |>.1.reverse
        let removed := same.zipIdx.map fun (final, i) =>
          { change := .surplus one.text (i + 1), start := one.start, stop := final.stop, new := [], cost := 2 * i : Edit }
        let exchanged := (units.filter (· != one.text)).map fun unit =>
          { change := .instead one.text unit, start := one.start, stop := one.stop
            new := unit.splitOn " ", cost := 1 : Edit }
        let swapped := match rest with
          | next :: _ => if next.start == one.stop && next.text != one.text then
              [{ change := .swapped one.text next.text, start := one.start, stop := next.stop
                 new := next.text.splitOn " " ++ one.text.splitOn " ", cost := 1 : Edit }] else []
          | [] => []
        removed ++ exchanged ++ swapped ++ others rest
  added ++ (others written).filter (·.start ≤ last)

/-- A change among the closing brackets as a report describes it. -/
private def repairOf (tokens : Array Token) (edit : Edit) (body edited : Array Piece) : Repair := Id.run do
  let closing (i : Nat) : Bool := (edited[i]?).any fun piece => ["]", "}", "if"].contains piece.text
  let mut start := edit.start
  while start > 0 && closing (start - 1) do start := start - 1
  let mut stop := edit.start
  while closing stop do stop := stop + 1
  if (edited[stop]?).any (·.text == ";") then stop := stop + 1
  let run := (edited.extract start stop).toList
  let first := (body[start]?).bind (·.place) |>.bind (tokens[·]?)
  -- Some closing bracket of the run is written when it has a place, or one is replaced.
  let written := edit.stop > edit.start || run.any fun piece => piece.place.isSome && piece.text != ";"
  let run := if written then run else run.filter (·.place.isNone)
  let before := (tokens[start - 1]?).map fun token => (textOf token.kind, token.span.stop)
  return { change := edit.change, run := run.map (·.text), written
           start := match first, written, before with
             | some token, true, _ => token.span.start
             | _, _, some (_, stop) => stop
             | _, _, none => (first.map (·.span.start)).getD { offset := 0, line := 1, column := 1 }
           after := (before.map (·.1)).getD "" }

/-- The tokens of `tokens` with a change made. One that was added has no
width, and is where the token before it ends. -/
private def editedTokens (tokens : Array Token) (edit : Edit) (ending : List Token) : Array Token :=
  let at_ := ((tokens[edit.start - 1]?).map (·.span.stop)).getD { offset := 0, line := 1, column := 1 }
  let added := edit.new.map fun text =>
    { kind := if text == "if" then .identifier text else .symbol text, span := { start := at_, stop := at_ } : Token }
  tokens.extract 0 edit.start ++ added.toArray ++ tokens.extract edit.stop tokens.size ++ ending.toArray

/-- The best changes that close every bracket of `tokens`, a word's body with
the brackets wrong at `stop`: one when it stands out, several when they are
as good as each other. Each comes with the tokens after the change, which end
with the word's `;`. The body has no `;` but at its end; one that has none
gets it, and when `closed`, no bracket being open at its end, that is all it needs. -/
def repairs (tokens : Array Token) (stop : Nat) (closed : Bool) : List (Repair × Array Token) := Id.run do
  let ended := (tokens.back?).any (·.kind == .symbol ";")
  let endAt := ((tokens.back?).map (·.span.stop)).getD { offset := 0, line := 1, column := 1 }
  let end_ : Token := { kind := .symbol ";", span := { start := endAt, stop := endAt } }
  if closed && !ended && stop == tokens.size then
    return [({ change := .missing ";" 1, run := [";"], start := endAt, written := false
               after := ((tokens.back?).map (textOf ·.kind)).getD "" }, tokens.push end_)]
  let body := pieces tokens
  let body := if ended then body else body.push { text := ";" }
  -- The readings up to each place, which the changes there start from.
  let mut before : Array Reading := #[{}]
  for i in [0:min stop body.size] do
    match before.back?.bind (step body · i) with
    | some reading => before := before.push reading
    | none => break
  let mut found : List (Edit × List String × List (Fault × Option Nat)) := []
  for edit in edits body stop do
    let some reading := before[edit.start]? | continue
    let edited := edit.apply body
    let some reading := readOn edited reading edit.start | continue
    let texts := edited.toList.map (·.text)
    -- One more `}` beside others is the same change wherever it is put.
    match found.find? (·.2.1 == texts) with
    | some (same, _, _) => if edit.cost < same.cost then
        found := found.map fun (one, other, faults) => if other == texts then (edit, other, faults) else (one, other, faults)
    | none => found := found ++ [(edit, texts, reading.faults)]
  -- What speaks against every change says nothing about which it is.
  let weighed : List (Edit × Nat) := found.map fun (edit, _, faults) =>
    (edit, ((faults.filter fun fault => !found.all (·.2.2.contains fault)).map (·.1.weight)).foldl (· + ·) edit.cost)
  let some best := (weighed.map (·.2)).min? | return []
  return (weighed.filter (·.2 == best)).map fun (edit, _) =>
    (repairOf tokens edit body (edit.apply body),
      editedTokens tokens edit (if ended then [] else [end_]))

end Brackets

end Firth.Elaborator
