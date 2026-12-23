import elaborator.Firth.StackEffect

/-!
# What each branch of an `if` does, value by value

A diagnostic aid, not part of checking. When the checker refuses an `if`
whose branches disagree, it knows how many values each branch takes and
leaves, and sometimes their types, but not which operation in the source is
responsible. This module walks a word's body as written and names every value
on the stack by the source that pushed it: a local's name, a literal, one of
the word's inputs, or "the result of" a word or primitive. At the `if` the
checker refused, it records the first operation in each branch that takes a
value the branch did not push, and the values each branch leaves.

The walk only follows what it can count exactly: literal quotations run by
`call`, `dip` and `if`, and words and primitives with known effects. Anything
else ends it, and the message falls back to the checker's own account. It
never changes whether a program is accepted.
-/

namespace Firth.Elaborator.Account

open Firth.Elaborator
open Firth.Elaborator.StackEffect

/-- What the walk needs to know besides the body: the words of the file, a
primitive's input and output types, the source text, and the `if` the
checker refused, by the byte offset where it starts. -/
structure Context where
  words : List WordDefinition
  primitive : String → Option (List AType × List AType)
  external : String → Option (Nat × Nat) := fun _ => none
  source : String
  target : Nat
  /-- Stop instead at the first word or primitive handed a value whose known
  type is not the one it takes at that position (`Account.firstMisfed`). -/
  misfed : Bool := false

/-- One value on the stack, named by the source that pushed it. `own` marks
the values a branch pushed itself; `quotation` keeps a literal quotation's
body so that `call`, `dip` and `if` can run it. -/
structure Entry where
  label : String
  /-- The value's type, where the walk knows it. -/
  type : Option AType := none
  own : Bool := true
  quotation : Option (List Item × Span) := none
  /-- For a quotation, the types of the locals where it was written: a
  local it names is that one, whatever the locals where it runs. -/
  scope : List (String × AType) := []
  /-- The byte range of the source that pushed this value and nothing else,
  where there is one: a literal, a local, a quotation, or an operation with
  one result together with the source that pushed its inputs. -/
  origin : Option (Nat × Nat) := none
  /-- The local this value was pushed by writing, while it is that local's
  value as written. -/
  localName : Option String := none
  /-- The operation that pushed this value as its single result. -/
  made : Option Made := none
  /-- For the result of an `if`, the local both paths' values stand for
  (`source`), where they stand for the same one. -/
  stands : Option String := none
  /-- The operation this value is one of the results of. -/
  resultOf : Option Made := none

/-- The stack (top first), the locals in scope, whether the word's inputs
were bound by `locals`, and the first operation that took a value its branch
did not push. -/
structure Walk where
  stack : List Entry
  locals : List String := []
  /-- The types of the locals in scope, where known. -/
  localTypes : List (String × AType) := []
  inLocals : Bool := false
  reach : Option BranchReach := none
  /-- The values not pushed by the branch that it took, and how many more it
  took that were not there. -/
  took : List String := []
  missing : Nat := 0
  /-- How many quotations deep the walk is inside the branch it accounts for. -/
  nesting : Nat := 0
  /-- The innermost quotation the walk is in inside that branch, as a report
  says it (`BranchReach.within`). -/
  within : Option String := none
  /-- After an operation was handed values of the wrong known type (see
  `misreads`), the reach the walk had then, that operation's own if it
  became the reach. The counts still follow the program, but which value
  an operation takes may not, so a reach recorded after it, replacing this
  one, is not reported. -/
  trusted : Option (Option BranchReach) := none
  /-- Whether the walk is inside a branch of the refused `if`, where it
  records reaches. Before it, reaches are discarded when the branches start. -/
  inBranch : Bool := false

inductive Outcome where
  | lost
  | next (walk : Walk)
  | found (account : IfAccount)
  | called (account : CallAccount)
deriving Inhabited

private def sourceText (source : String) (span : Span) : String :=
  (String.fromUTF8? (source.toUTF8.extract span.start.offset span.stop.offset)).getD ""

/-- The start of a quotation as written, with its whitespace collapsed: all
of it when short, else its first eight tokens and `...`. -/
def quotationStart (source : String) (span : Span) : String :=
  let spaced := (sourceText source span).map fun c => if c.isWhitespace then ' ' else c
  let tokens := (spaced.splitOn " ").filter (!·.isEmpty)
  if tokens.length ≤ 10 then " ".intercalate tokens
  else " ".intercalate (tokens.take 8) ++ " ..."

/-- Whether only whitespace lies between byte offsets `start` and `stop`. -/
private def blank (source : String) (start stop : Nat) : Bool :=
  start ≤ stop && (sourceText source { start := { offset := start, line := 0, column := 0 },
                                       stop := { offset := stop, line := 0, column := 0 } }).all Char.isWhitespace

/-- The source ranges that pushed `values` (bottom to top), when each has
one and they follow one another, with only whitespace between them and
before `stop`. -/
private def pieces (source : String) (values : List Entry) (stop : Nat) : Option (List (Nat × Nat)) := do
  let ranges ← values.mapM (·.origin)
  let ends := ranges.map (·.2)
  let starts := (ranges.drop 1).map (·.1) ++ [stop]
  if (ends.zip starts).all fun (a, b) => blank source a b then some ranges else none

/-- The source ranges that pushed `values` (bottom to top), in whatever
order, when each has one, they do not overlap, and between them and before
`stop` there is only whitespace and `swap`: the source from the first of
them to `stop` does nothing but push these values and exchange them. -/
private def callPieces (source : String) (values : List Entry) (stop : Nat) : Option (List (Nat × Nat)) := do
  let ranges ← values.mapM (·.origin)
  let sorted := ranges.toArray.qsort (fun a b => a.1 < b.1) |>.toList
  let ends := sorted.map (·.2)
  let starts := (sorted.drop 1).map (·.1) ++ [stop]
  let gap (a b : Nat) : Bool :=
    a ≤ b && ((sourceText source { start := { offset := a, line := 0, column := 0 },
                                   stop := { offset := b, line := 0, column := 0 } }).map
      (fun c => if c.isWhitespace then ' ' else c) |>.splitOn " ").all fun token => token.isEmpty || token == "swap"
  if (ends.zip starts).all fun (a, b) => gap a b then some ranges else none

/-- The origin of an operation's single result: from where the source that
pushed its inputs starts, or the operation itself when it takes nothing, to
the end of the operation. -/
private def resultOrigin (source : String) (taken : List Entry) (span : Span) : Option (Nat × Nat) := do
  let ranges ← pieces source taken.reverse span.start.offset
  pure ((ranges.head?.map (·.1)).getD span.start.offset, span.stop.offset)

private def literalText : Firth.Elaborator.Literal → String
  | .integer value => toString value
  | .boolean value => if value then "true" else "false"
  | _ => "a literal"

/-- Whether a stack effect keeps the stack below its inputs as it is: both
sides start with the same row variable. A closed effect, or one whose output
row differs, constrains the whole stack, which the walk does not model. -/
private def keepsRow (effect : StackEffect) : Bool :=
  match effect.input, effect.output with
  | .row input _ :: _, .row output _ :: _ => input == output
  | _, _ => false

/-- A stack effect's values with their types, as the checker holds them, so
that they compare with a primitive's types and with the checker's stack. -/
private def valueItems (items : List StackItem) : List (String × AType) :=
  items.filterMap fun
    | .value name type _ => some (name, typeOfExpr type)
    | .row _ _ => none

/-- Whether an operation's result of `type`, handed one local of that type,
is a new value of that local. A sequence is: a sequence computed from one
sequence is that sequence changed, as `prim seq-int.push` makes it. A number
is only when `prim +` or `prim -` computed it, as a count or a sum is
stepped, and a truth value only when `prim and` or `prim or` did, as a flag
is accumulated. Others need not be: `n 10 prim mod` is a digit of `n`,
`xs i prim seq-int.at` an element read at `i`, and a word's Int result may
be anything computed from its inputs. -/
private def updates (operation : String) (type : AType) : Bool :=
  type.isSeq ||
    ["`prim +`", "`prim -`", "`prim and`", "`prim or`"].contains operation

/-- The local a value stands for: the one that pushed it, or the one local
of its type the operation that pushed it was handed, where the value is a
new value of that local (`updates`). -/
private def source (entry : Entry) : Option String :=
  (entry.localName.orElse fun _ => entry.stands).orElse fun _ => entry.made.bind fun made =>
    match made.type with
    | none => none
    | some type =>
      if !updates made.operation type then none else
      match (made.locals.filter (·.2 == some type)).map (·.1) |>.eraseDups with
      | [name] => some name
      | _ => none

/-- Takes `count` values for `operation`, recording it as the branch's first
reach below its own values when it takes one it did not push, or as its
first reach past the bottom when it takes a value that is not there. Returns
the values taken, top first. -/
private def take (walk : Walk) (operation : String) (inputs : List DeclaredValue) (count : Nat)
    (span : Option Span := none) : List Entry × Walk :=
  let taken := walk.stack.take count
  let ownTop := (walk.stack.takeWhile (·.own)).length
  let this : BranchReach :=
    { operation, inputs, count
      own := (taken.takeWhile (·.own)).reverse.map (·.label)
      ownTypes := (taken.takeWhile (·.own)).reverse.map (·.type)
      below := (taken.dropWhile (·.own)).reverse.map (·.label)
      missing := count - taken.length
      inLocals := walk.inLocals
      nested := walk.nesting > 0
      within := if walk.nesting > 0 then walk.within else none
      span
      ownOrigins := (taken.takeWhile (·.own)).reverse.map (·.origin)
      scope := walk.locals.map fun name => (name, walk.localTypes.lookup name)
      ownSources := (taken.takeWhile (·.own)).reverse.map source }
  -- The first operation that takes a value that is not there is the
  -- mistake to report, even when an earlier one took a value from below
  -- that was there.
  let reach := match walk.reach with
    | some earlier => if this.missing > 0 && earlier.missing == 0 then some this else some earlier
    | none => if count ≤ ownTop then none else some this
  let took := walk.took ++ (taken.filter (!·.own)).map (·.label)
  -- A value that is not there is still taken, so the walk can go on and
  -- report what the branch leaves.
  let absent := List.replicate (count - taken.length) { label := "a value that is not there" }
  (taken ++ absent, { walk with stack := walk.stack.drop count, reach, took,
                                missing := walk.missing + (count - taken.length) })

/-- Pushes values named `labels`, bottom to top. -/
private def push (walk : Walk) (labels : List String) : Walk :=
  { walk with stack := labels.reverse.map ({ label := · }) ++ walk.stack }

/-- Whether an operation declaring input `types` (bottom to top) was handed
values, `taken` (top first), whose known types no order of its inputs fits:
more values of some type than it takes. Values in the wrong order
(`idx xs prim seq-int.at`) are a mistake the report can still count past,
but values of the wrong kind mean the walk, which hands values out by
count, may have given this operation values meant for another, as when an
argument is missing before it. Only concrete types are compared. -/
private def misreads (taken : List Entry) (types : List AType) : Bool :=
  let known := taken.filterMap fun entry => entry.type.filter (·.isConcrete)
  types.all (·.isConcrete) && known.any fun type => known.count type > types.count type

/-- Marks the first operation handed values of the wrong kind: the reach the
walk has after it can still be reported (it was recorded before, or it is
that operation, which is then reported with the values it gets, as
`true prim +` is), but a later one replacing it cannot. -/
private def noteMisread (after : Walk) (taken : List Entry) (types : List AType) : Walk :=
  if after.trusted.isNone && misreads taken types then
    { after with trusted := some after.reach }
  else after

/-- Pushes values with their labels and types, bottom to top. -/
private def pushTyped (walk : Walk) (values : List (String × Option AType)) : Walk :=
  { walk with stack := values.reverse.map (fun (label, type) => { label, type }) ++ walk.stack }

/-- The type of a literal. -/
def literalType : Firth.Elaborator.Literal → Option AType
  | .integer _ => some .int
  | .boolean _ => some .bool
  | .string _ => some .text
  | .character _ => some .int
  | .integers _ => some (.seq .int)
  | .booleans _ => some (.seq .bool)

/-- A label for each result of an operation. One of several is told apart by
its name, or by its type where the operation gives it none: no primitive
leaves two values of one type. -/
private def resultLabels (operation : String) (values : List (String × Option AType)) :
    List String :=
  match values with
  -- What an arm of a match starts with (`payloadWord`).
  | [_] => if operation.endsWith "#value`" then
      [s!"the payload of `{((operation.splitOn "#").headD "").splitOn "." |>.getLastD ""}`"]
    else [s!"the result of {operation}"]
  | _ => values.map fun (name, type) => match name, type with
    | "", some type => s!"the {renderType type} output of {operation}"
    | "", none => s!"an output of {operation}"
    | _, _ => s!"the output `{name}` of {operation}"

/-- What the `if` at `span` leaves: a match is `if`s by now, the first at the
match and each other at one of its arms. -/
private def resultOfIf (context : Context) (span : Span) : String :=
  match context.words.findSome? fun word => word.matches_.find? fun info => info.span == span || info.arms.any (·.2 == span) with
  | some info => s!"the result of `{info.type} match`"
  | none => "the result of an `if`"

private def ownValues (walk : Walk) : List String :=
  (walk.stack.takeWhile (·.own)).reverse.map (·.label)

/-- Pushes an operation's results after it took `taken` (top first): a
single result keeps where in the source it and its inputs were pushed. -/
private def pushResults (context : Context) (walk : Walk) (operation : String)
    (values : List (String × Option AType)) (taken : List Entry) (span : Span) : Walk :=
  let origin := if values.length == 1 then resultOrigin context.source taken span else none
  let made (type : Option AType) : Option Made := if values.length != 1 then none else
    some { operation, span, type
           locals := taken.reverse.filterMap fun entry => entry.localName.map (·, entry.type) }
  let resultOf : Made := { operation, span
                           locals := taken.reverse.filterMap fun entry => entry.localName.map (·, entry.type) }
  { walk with stack := values.reverse.map (fun (label, type) =>
      { label, type, origin, made := made type, resultOf := some resultOf }) ++ walk.stack }

/-- What a value of type `given` makes the type variables of a word called,
where it declares `declared`, beyond those in `chosen`. `none` when no choice
fits. -/
private partial def choose (chosen : List (String × AType)) : AType → AType → Option (List (String × AType))
  | .var name, given => match chosen.lookup name with
      | some type => if type == given then some chosen else none
      | none => some ((name, given) :: chosen)
  | .con name args usage, .con givenName givenArgs givenUsage =>
      if name == givenName && args.length == givenArgs.length && usage == givenUsage then
        (args.zip givenArgs).foldlM (init := chosen) fun chosen (declared, given) => choose chosen declared given
      else none
  | _, _ => none

/-- What a value of type `given` adds to `chosen` where the word called
declares `declared`, and whether the two cannot fit. A quotation the word was
given has a type too, and its values are compared from the top, since the row
below them may stand for more. What is not known yet fits. -/
private partial def fit (chosen : List (String × AType)) : AType → AType → List (String × AType) × Bool
  | .quotation input output _, .quotation givenInput givenOutput _ =>
      let side (declared given : AStack) := (stackValues declared).1.reverse.zip (stackValues given).1.reverse
      (side input givenInput ++ side output givenOutput).foldl (init := (chosen, false))
        fun (chosen, misfed) (declared, given) =>
          let (chosen, misfit) := fit chosen declared given
          (chosen, misfed || misfit)
  | .quotation .., .con .. => (chosen, true)
  | .con .., .quotation .. => (chosen, true)
  | declared, given =>
      if !declared.isKnown || !given.isKnown then (chosen, false) else
      match choose chosen declared given with
      | some chosen => (chosen, false)
      | none => (chosen, true)

/-- The types the values `taken` (top first) choose for the type variables of
a word that declares `types` (bottom to top), and whether some value whose
type is known does not fit. -/
private def chosenBy (taken : List Entry) (types : List AType) : List (String × AType) × Bool :=
  (taken.reverse.zip types).foldl (init := ([], false)) fun (chosen, misfed) (entry, declared) =>
    match entry.type with
    | none => (chosen, misfed)
    | some type =>
        let (chosen, misfit) := fit chosen declared type
        (chosen, misfed || misfit)

/-- Whether values `taken` (top first) have a known type, at some position,
other than the one `types` (bottom to top) declares there. -/
private def misfedAt (taken : List Entry) (types : List AType) : Bool :=
  (chosenBy taken types).2

/-- The values the operation at the context's target is handed, when every
one of them is there. -/
private def called (context : Context) (walk : Walk) (operation : String) (inputs : List DeclaredValue)
    (count : Nat) (span : Span) : CallAccount :=
  let taken := (walk.stack.take count).reverse
  { operation, inputs, span
    values := if taken.length == count then taken.map (·.label) else []
    types := taken.map (·.type)
    valuesStart := (taken.mapM fun (entry : Entry) => entry.origin.map (·.1)).bind (·.min?)
    missing := count - taken.length
    present := if taken.length == count then [] else taken.map (·.label)
    locals := walk.locals
    localTypes := walk.locals.filterMap fun name => (walk.localTypes.lookup name).map (name, ·)
    pieces := if taken.length == count then callPieces context.source taken span.start.offset else none
    presentPieces := if taken.length == count then none else pieces context.source taken span.start.offset
    presentSources := if taken.length == count then [] else taken.map source }

mutual
  /-- Runs `items` from `walk`, stopping at the `if` the context names. -/
  partial def walkItems (context : Context) (walk : Walk) : List Item → Outcome
    | [] => .next walk
    | item :: rest =>
        match step context walk item with
        | .next walk => walkItems context walk rest
        | other => other

  /-- Runs a quotation body on `walk`, keeping the locals of the caller: a
  quotation sees the locals of the block it is written in. The types of
  those locals are the ones in `scope`, recorded where it was written. -/
  partial def runQuotation (context : Context) (walk : Walk) (body : List Item)
      (scope : List (String × AType)) (within : String) : Outcome :=
    match walkItems context { walk with nesting := walk.nesting + 1, localTypes := scope, within := some within } body with
    | .next after => .next { after with nesting := walk.nesting, localTypes := walk.localTypes, within := walk.within }
    | other => other

  partial def step (context : Context) (walk : Walk) : Item → Outcome
    | .literal literal span =>
        .next { walk with stack := { label := s!"`{literalText literal.value}`", type := literalType literal.value
                                     origin := some (span.start.offset, span.stop.offset) } :: walk.stack }
    | .quotation items span =>
        .next { walk with stack := { label := s!"the quotation `{quotationStart context.source span}`", quotation := some (items, span), scope := walk.localTypes
                                     origin := some (span.start.offset, span.stop.offset) } :: walk.stack }
    | .word name span =>
        if walk.locals.contains name then
          .next { walk with stack := { label := s!"`{name}`", type := walk.localTypes.lookup name
                                       origin := some (span.start.offset, span.stop.offset)
                                       localName := some name } :: walk.stack } else
        match context.words.find? (·.name == name) with
        | some word =>
            if !keepsRow word.effect then .lost else
            let inputs := valueItems word.effect.input
            let outputs := valueItems word.effect.output
            let described : List DeclaredValue := inputs.map fun (name, type) => { name := some name, type }
            if span.start.offset == context.target ||
                (context.misfed && (misfedAt (walk.stack.take inputs.length) (inputs.map (·.2)) ||
                  walk.stack.length < inputs.length)) then
              .called (called context walk s!"`{name}`" described inputs.length span) else
            let (taken, after) := take walk s!"`{name}`" described inputs.length (some span)
            let walk := noteMisread after taken (inputs.map (·.2))
            -- An output whose type variables no value decided has no known type.
            let chosen := (chosenBy taken (inputs.map (·.2))).1
            let result (type : AType) : Option AType :=
              if type.anyVariable fun | .var name => (chosen.lookup name).isNone | _ => false then none
              -- Nor has one that is too large to be used.
              else some (({ types := chosen } : Substitution).type type) |>.filter (·.fits)
            .next (pushResults context walk s!"`{name}`" ((resultLabels s!"`{name}`" (outputs.map fun (label, type) => (label, result type))).zip (outputs.map fun (_, type) => result type)) taken span)
        | none => match context.external name with
          | some (inputs, outputs) =>
              if span.start.offset == context.target then
                .called (called context walk s!"`{name}`" [] inputs span) else
              let (taken, walk) := take walk s!"`{name}`" [] inputs
              .next (pushResults context walk s!"`{name}`" ((resultLabels s!"`{name}`" (List.replicate outputs ("", none))).map (·, none)) taken span)
          | none => .lost
    | .primitive name span => match context.primitive name with
        | some (inputs, outputs) =>
            let operation := s!"`prim {name}`"
            -- At the types its values choose, where they do.
            let chosen := (chosenBy (walk.stack.take inputs.length) inputs).1
            let decided (type : AType) : AType := ({ types := chosen } : Substitution).type type
            let result (type : AType) : Option AType :=
              if type.anyVariable fun | .var name => (chosen.lookup name).isNone | _ => false then none
              else some (decided type) |>.filter (·.fits)
            let described : List DeclaredValue := inputs.map fun type => { type := decided type }
            if span.start.offset == context.target ||
                (context.misfed && (misfedAt (walk.stack.take inputs.length) inputs ||
                  walk.stack.length < inputs.length)) then
              .called (called context walk operation described inputs.length span) else
            let (taken, after) := take walk operation described inputs.length (some span)
            let walk := noteMisread after taken inputs
            .next (pushResults context walk operation ((resultLabels operation (outputs.map fun output => ("", result output))).zip (outputs.map result)) taken span)
        | none => .lost
    | .locals names body _ =>
        let (taken, inner) := take walk "`locals`" [] names.length
        -- `taken` is top first; the block names its values bottom to top.
        let bound := (names.map (·.name)).zip (taken.reverse.map (·.type))
        let typed := if taken.length == names.length then
            bound.filterMap fun (name, type) => type.map (name, ·) else []
        let shadowed := walk.localTypes.filter fun (name, _) => !names.any (·.name == name)
        match walkItems context { inner with locals := names.map (·.name) ++ walk.locals, inLocals := true,
                                             localTypes := typed ++ shadowed } body with
        | .next after => .next { after with locals := walk.locals, inLocals := walk.inLocals, localTypes := walk.localTypes }
        | other => other
    | .atom "dup" _ =>
        let (taken, walk) := take walk "`dup`" [] 1
        match taken with
        | [value] =>
            -- Two copies: neither is the only one the local or operation pushed.
            let copy := { value with own := true, origin := none, localName := none, made := none, stands := none, resultOf := none }
            .next { walk with stack := copy :: copy :: walk.stack }
        | _ => .lost
    | .atom "drop" _ => .next (take walk "`drop`" [] 1).2
    | .atom "swap" _ =>
        let (taken, walk) := take walk "`swap`" [] 2
        match taken with
        | [top, second] => .next { walk with stack := { second with own := true } :: { top with own := true } :: walk.stack }
        | _ => .lost
    | .atom "call" span =>
        let (taken, walk) := take walk "`call`" [] 1
        match taken with
        | [{ quotation := some (body, _), scope, .. }] =>
            runQuotation context walk body scope s!"the quotation run by `call` at line {span.start.line}, column {span.start.column}"
        | _ => .lost
    | .atom "dip" span =>
        let (taken, walk) := take walk "`dip`" [] 2
        match taken with
        | [{ quotation := some (body, _), scope, .. }, kept] =>
            match runQuotation context walk body scope s!"the quotation run by `dip` at line {span.start.line}, column {span.start.column}" with
            | .next after => .next { after with stack := { kept with own := true, origin := none } :: after.stack }
            | other => other
        | _ => .lost
    | .atom "if" span =>
        let (taken, below) := take walk "`if`" [] 3
        match taken with
        | [{ quotation := some (onFalse, _), scope := falseScope, .. },
            { quotation := some (onTrue, trueSpan), scope := trueScope, .. }, _] =>
            if span.start.offset == context.target then
              -- An `if` that takes its own condition or quotations from where
              -- there are none is its own mistake, not its branches'; the
              -- checker's account of what it reaches for says more.
              if below.missing > walk.missing then .lost else
              -- The refused `if`: each branch starts from the stack below
              -- the condition, none of it its own.
              let base : Walk :=
                { below with stack := below.stack.map ({ · with own := false }),
                             reach := none, took := [], missing := 0, nesting := 0,
                             inBranch := true
                             -- After a misread before the `if`, no reach in
                             -- its branches is reported.
                             trusted := below.trusted.map fun _ => none }
              let branch (body : List Item) (scope : List (String × AType)) : Option BranchAccount :=
                match walkItems context { base with localTypes := scope } body with
                -- After a misread, a later operation the branch reaches below
                -- with may not be the mistake: its count is right, but the
                -- values it would take may be meant for an earlier one.
                | .next after =>
                    if after.trusted.any (· != after.reach) then none else
                    some { reach := after.reach, took := after.took,
                           missing := after.missing, leaves := ownValues after
                           made := (after.stack.takeWhile (·.own)).reverse.map (·.made)
                           stands := (after.stack.takeWhile (·.own)).reverse.map fun entry =>
                             if entry.localName.isSome then none else source entry
                           origins := (after.stack.takeWhile (·.own)).reverse.map (·.origin)
                           resultOf := (after.stack.takeWhile (·.own)).reverse.map (·.resultOf) }
                | _ => none
              match branch onTrue trueScope, branch onFalse falseScope with
              | some onTrueAccount, some onFalseAccount =>
                  .found { trueSource := quotationStart context.source trueSpan,
                           onTrue := onTrueAccount, onFalse := onFalseAccount }
              | _, _ => .lost
            else
              match runQuotation context below onTrue trueScope s!"the true branch of the `if` at line {span.start.line}, column {span.start.column}",
                  runQuotation context below onFalse falseScope s!"the false branch of the `if` at line {span.start.line}, column {span.start.column}" with
              | .found account, _ | _, .found account => .found account
              | .called account, _ | _, .called account => .called account
              | .next afterTrue, .next afterFalse =>
                  -- Inside the refused `if`'s branch, a path that takes a
                  -- value that is not there, where the other path does not,
                  -- is the mistake: the checker accepted this `if` by giving
                  -- it that value from below, which the other path leaves in
                  -- place, and that is why the branch takes a value from
                  -- below the refused `if`. Its reach is the first that takes
                  -- a value that is not there, which `take` never replaces,
                  -- and a report of such a reach says nothing the path does
                  -- after it, so the walk goes on along that path alone.
                  -- Before the refused `if`, the values its branches find
                  -- would be that path's, which may not run.
                  let short (after : Walk) := after.reach.any (·.missing > 0)
                  if walk.inBranch && short afterTrue != short afterFalse then
                    .next (if short afterTrue then afterTrue else afterFalse)
                  else
                  -- Either path may run, so the walk goes on only where
                  -- both first reached below the refused `if` the same way
                  -- and leave the same number of values, each pushed by the
                  -- refused `if`'s branch on both paths or on neither.
                  -- Otherwise what comes after depends on which ran. The
                  -- checker accepted this `if`, so both paths leave the same
                  -- depth: with the same number of values they missed the
                  -- same number. With the same values left in place below,
                  -- they took the same ones, since values below are taken
                  -- from the top down; only the order they were taken in
                  -- may differ, and the true path's is kept.
                  -- The same operation reaching below with as many of the
                  -- branch's own values, taking the same values from below
                  -- and missing as many, is one account, whichever path
                  -- pushed them; a value the paths push differently is
                  -- named by both. Paths whose reaches differ in anything
                  -- else are lost. Equal counts, values below and missing
                  -- values leave the two paths as many own values.
                  -- Before the refused `if`, reaches are dropped when its
                  -- branches start, so only the stacks need to agree.
                  let reach : Option (Option BranchReach) :=
                    if !walk.inBranch then some afterTrue.reach else
                    match afterTrue.reach, afterFalse.reach with
                    | none, none => some none
                    | some onTrue, some onFalse =>
                        -- Where the paths wrote the operation and its
                        -- values is kept only where they agree.
                        if { onTrue with own := onFalse.own, ownTypes := onFalse.ownTypes, span := onFalse.span
                                         ownOrigins := onFalse.ownOrigins, ownSources := onFalse.ownSources
                                         scope := onFalse.scope, within := onFalse.within } == onFalse then
                          some (some { onTrue with
                            within := if onTrue.within == onFalse.within then onTrue.within else none
                            own := (onTrue.own.zip onFalse.own).map fun (a, b) =>
                              if a == b then a else s!"{a} or {b}"
                            ownTypes := (onTrue.ownTypes.zip onFalse.ownTypes).map fun (a, b) =>
                              if a == b then a else none
                            span := if onTrue.span == onFalse.span then onTrue.span else none
                            scope := if onTrue.scope == onFalse.scope then onTrue.scope else []
                            ownOrigins := (onTrue.ownOrigins.zip onFalse.ownOrigins).map fun (a, b) =>
                              if a == b then a else none
                            ownSources := (onTrue.ownSources.zip onFalse.ownSources).map fun (a, b) =>
                              if a == b then a else none })
                        else none
                    -- A path that reaches below and one that does not also
                    -- leave different values in place or a different number,
                    -- so this case is caught below as well.
                    | _, _ => none
                  match reach with
                  | none => .lost
                  | some reach =>
                  if afterTrue.stack.length != afterFalse.stack.length ||
                      (afterTrue.stack.zip afterFalse.stack).any (fun (a, b) => a.own != b.own) then
                    .lost
                  else
                  -- Where the branches leave different values, the value is
                  -- whichever branch ran.
                  let merged := (afterTrue.stack.zip afterFalse.stack).map fun (onTrue, onFalse) =>
                    -- Two quotations can share a label, which shows only a
                    -- long quotation's start: only the same quotation is kept.
                    if onTrue.label == onFalse.label && onTrue.type == onFalse.type &&
                        onTrue.quotation == onFalse.quotation then
                      { onTrue with origin := if onTrue.origin == onFalse.origin then onTrue.origin else none
                                    localName := if onTrue.localName == onFalse.localName then onTrue.localName else none
                                    made := if onTrue.made == onFalse.made then onTrue.made else none
                                    resultOf := if onTrue.resultOf == onFalse.resultOf then onTrue.resultOf else none
                                    -- Two results of an `if` look alike
                                    -- but may stand for different locals.
                                    stands := if onTrue.stands == onFalse.stands then onTrue.stands else none }
                    else { label := resultOfIf context span, own := onTrue.own,
                           type := if onTrue.type == onFalse.type then onTrue.type else none
                           stands := if source onTrue == source onFalse then source onTrue else none }
                  -- A reach both paths still trust is trusted merged.
                  let trusted : Option (Option BranchReach) :=
                    if afterTrue.trusted.isNone && afterFalse.trusted.isNone then none
                    else if afterTrue.trusted.all (· == afterTrue.reach) &&
                        afterFalse.trusted.all (· == afterFalse.reach) then some reach
                    else some none
                  -- A single value both paths push, over the stack below the
                  -- `if` left as it was, is pushed by the `if` and the source
                  -- that pushed its condition and quotations.
                  let same (a b : Entry) := a.label == b.label && a.type == b.type && a.origin == b.origin
                  let pushesOne (after : Walk) := after.stack.length == below.stack.length + 1 &&
                    ((after.stack.drop 1).zip below.stack).all fun (a, b) => same a b
                  let merged := match merged with
                    | top :: rest =>
                        if pushesOne afterTrue && pushesOne afterFalse then
                          { top with origin := resultOrigin context.source taken span } :: rest
                        else merged
                    | [] => []
                  .next { afterTrue with stack := merged, reach, trusted }
              | _, _ => .lost
        | _ => .lost
    | .atom _ _ => .lost
    -- Written out as `if`s before a walk starts.
    | .matchOn .. => .lost
end

/-- The account of the `if` starting at `context.target` in `word`, if the
walk can follow the body that far. The word's inputs are named as such. -/
def ofWord (context : Context) (word : WordDefinition) : Option IfAccount :=
  let inputs := (valueItems word.effect.input).map fun (name, type) => (s!"the input `{name}`", some type)
  match walkItems context (pushTyped { stack := [] } inputs) word.body with
  | .found account => some account
  | _ => none

/-- The account of the refused `if` at `span`, searching every word, since
the checker's report names the word but the span is what identifies the `if`. -/
def ofIf (context : Context) (span : Span) : Option IfAccount :=
  let context := { context with target := span.start.offset }
  context.words.findSome? fun word =>
    if word.span.start.offset ≤ span.start.offset && span.start.offset < word.span.stop.offset
    then ofWord context word else none

/-- The values handed to the word or primitive at `span`, as the walk names
them, searching every word for the one the span is in. -/
def ofCall (context : Context) (span : Span) : Option CallAccount :=
  let context := { context with target := span.start.offset }
  context.words.findSome? fun word =>
    if word.span.start.offset ≤ span.start.offset && span.start.offset < word.span.stop.offset then
      let inputs := (valueItems word.effect.input).map fun (name, type) => (s!"the input `{name}`", some type)
      match walkItems context (pushTyped { stack := [] } inputs) word.body with
      | .called account => if account.values.isEmpty then none else some account
      | _ => none
    else none

/-- The values handed to the word or primitive at `span`, when, as the
body is written, it is handed fewer than it takes. -/
def ofShortCall (context : Context) (span : Span) : Option CallAccount :=
  let context := { context with target := span.start.offset }
  context.words.findSome? fun word =>
    if word.span.start.offset ≤ span.start.offset && span.start.offset < word.span.stop.offset then
      let inputs := (valueItems word.effect.input).map fun (name, type) => (s!"the input `{name}`", some type)
      match walkItems context (pushTyped { stack := [] } inputs) word.body with
      | .called account => if account.missing > 0 then some account else none
      | _ => none
    else none

/-- The first word or primitive in `word`'s body, as the walk follows it,
handed a value whose known type is not the one it takes at that position,
or fewer values than it takes (`CallAccount.missing`). The checker infers a
quotation's input from what its body does, so a mistake inside a branch can
surface later, at another operation; the walk knows the types of the locals
and inputs where they are written. And the checker checks the program
erasure writes, so an operation in a `locals` block handed fewer values than
it takes can be refused at a `dip` or `compose` erasure wrote, where the
author wrote neither. -/
def firstMisfed (context : Context) (word : WordDefinition) : Option CallAccount :=
  let context := { context with misfed := true, target := context.source.utf8ByteSize + 1 }
  let inputs := (valueItems word.effect.input).map fun (name, type) => (s!"the input `{name}`", some type)
  match walkItems context (pushTyped { stack := [] } inputs) word.body with
  | .called account => if account.values.isEmpty && account.missing == 0 then none else some account
  | _ => none

/-- The quotation a call was given that cannot fit its input, when the other
values do, as the checker finds it at a call outside a branch
(`StackEffect.callbackFault`): the lowest one, since those above it may take
their types from it. -/
def quotationFault (account : CallAccount) : Option CallbackFault := do
  let given := (account.inputs.zip account.types).zipIdx.map fun ((input, type), index) =>
    (input, type, account.inputs.length - 1 - index)
  let isQuotation (input : DeclaredValue) : Bool := input.type matches .quotation ..
  let (chosen, misfed) := chosenBy
    ((given.filter fun (input, _, _) => !isQuotation input).reverse.map fun (_, type, _) => { label := "", type })
    ((given.map (·.1)).filter (!isQuotation ·) |>.map (·.type))
  if misfed then none else
  let rec first (chosen : List (String × AType)) :
      List (DeclaredValue × Option AType × Nat) → Option CallbackFault
    | [] => none
    | (input, type, position) :: rest =>
        let (after, misfit) := (type.map (fit chosen input.type)).getD (chosen, false)
        if !misfit then first after rest else
        match input.type, type with
        | .quotation takes leaves _, some (.quotation givenTakes givenLeaves _) =>
            let values (stack : AStack) := (stackValues stack).1
            -- A type that no other value decided may be any.
            let known (stack : AStack) := (values stack).map fun
              | .var name => (chosen.lookup name).getD (.mvar 0 .many)
              | type => ({ types := chosen } : Substitution).type type
            let declared := (known takes, known leaves)
            let given := (values givenTakes, values givenLeaves)
            some { position, parameter := input.name, declared, given
                   reason := if declared.1.length + given.2.length != declared.2.length + given.1.length
                     then .arity else .types }
        | _, _ => none
  first chosen (given.filter fun (input, _, _) => isQuotation input)

/-- A primitive's input and output types, bottom to top, from its scheme,
when the scheme keeps the stack below its inputs as it is. -/
def primitiveShape (scheme : Scheme) : Option (List AType × List AType) :=
  let (inputs, below) := stackValues scheme.input
  let (outputs, after) := stackValues scheme.output
  if below.isSome && below == after then some (inputs, outputs) else none

end Firth.Elaborator.Account
