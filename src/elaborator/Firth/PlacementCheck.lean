import elaborator.Firth.StackEffect

/-!
# Whether a word's locals were erased to the right places

Erasure turns the uses of a word's locals into moves of values on the stack,
by a prediction of how deep each call reaches. The type checker reads what
erasure made, which has no names. So it accepts a wrong place where the value
there has the same type.

This check runs the source and the erased word beside each other, on the types
of the stack. Where a local is held it puts a type that only this binding has
(`Term.held`). It takes nothing from erasure but the program: a wrong
prediction is refused whoever made it, and so is a form of erased code that no
rule here knows. The rules:

1. **Locals.** A use finds the type of its own binding, and an operation of the
   source never takes, moves or changes a value of such a type. No value that a
   quotation is given names in its type a local that the quotation binds
   (`namesNoLocal`).
2. **Order.** A move that erasure put in may take a value past a local, and
   not past another value (`move`).
3. **Frames.** Where erasure puts values aside and runs an operation beneath
   them, the operation is typed on a row of its own. Below the values that it
   takes there has to be a bare row at the end, and one below those that it
   leaves (`bare`): an operation that reaches further would take a value of the
   caller's for one put aside, and one that leaves more would leave it on the
   wrong side. No type of a value that the body is given may name these rows
   (`quotation`).
4. **Branches.** Both branches of an `if` leave the same stack, locals included,
   unless one never returns (`returnsTo`). What that one does is checked up to the
   call that never returns, and what follows is not run. The same holds for the
   word's own body, and for a `locals` block in either.
5. **Nothing left over.** Each item of the source has its code, and all code has
   its item.

It runs on a word that the type checker has accepted, so it says nothing of
usages: that is the type checker's. It holds for a program whose words all pass,
as a word is taken to do what the source of the words it calls says.

## Why these rules should be enough

This is an argument, with tests, and not a proof
(`todo.placement-check-proof`). Take the locals' values off the stack of the
erased word: what is left has to run as the source does.

- Each item takes its own code, in order. So it is enough that every operation
  finds the values that the source gives it, and that a use finds its local.
- A use finds a value of the type `held id`. Each run of the quotation that binds
  `id` makes one. That of another run could be found only if code from outside had
  left it there, and the type of that code would name it.
- An operation that has a type for every row does the same on every stack, and
  leaves what lies below as it is. So it may run beneath the values put aside if
  its type leaves the row open. For a quotation whose code is in the word, the
  type tells all that the code does. For one that a body is given, it tells only
  what the body knows of it: such a one may not be tied to the row. For one that
  the word itself is given, `dec.quotation-parameter-rows` says what is meant.

The weakest step is the last. A row may belong to a body around the frame and
become known only later, as the stack of the word itself does. That this changes
nothing rests on the type of each quotation being the most general one of its code
at the moment of the frame. A first form of this check looked only at some of the
rows, and passed wrong programs (`FirthPlacementTest`, rule 3).
-/

namespace Firth.Elaborator.PlacementCheck

open Firth.Interpreter (Atom)
open Firth.Elaborator.StackEffect (AType AStack Env Scheme)

/-- The types of values and of stacks, in one kind of term: a row is a stack. -/
inductive Term where
  /-- A type constructor and its arguments; also a row that the word binds, a
  type variable that it binds, and the empty stack (`""`), by their names. -/
  | con (name : String) (arguments : List Term)
  | quotation (input output : Term)
  /-- A stack with one value more. -/
  | snoc (rest top : Term)
  /-- A type or a row still to be found. It never stands for `held` itself. -/
  | var (id : Nat)
  /-- What lies where a binding of a local holds its value. -/
  | held (id : Nat)
  deriving BEq, Repr, Inhabited

/-- What is known of a value on the stack. -/
structure Entry where
  type : Term
  /-- Each use may choose anew for the variables above this level: the value is
  a quotation written in the source, which fits every stack its body does. -/
  generic : Option Nat := none
  deriving BEq, Repr, Inhabited

def Entry.isHeld (entry : Entry) : Bool := entry.type matches .held _

/-- A variable. What stands for it has only variables of its level or of a lower
one. A level is the body of a quotation, or a frame. -/
structure Variable where
  level : Nat
  value : Option Term := none
  deriving Inhabited

/-- A binding of a local, and what it holds. -/
structure Binding where
  name : LocatedName
  entry : Entry

structure State where
  /-- The erased code of the body still to be read. -/
  code : KernelProgram
  /-- The values on the stack that are known one by one, top first. -/
  values : List Entry := []
  /-- The stack below them. -/
  below : Term
  level : Nat := 0
  variables : Array Variable := #[]
  bindings : Array Binding := #[]
  /-- Rows that a frame ran on or left and that belong to the body around it, for
  the end of that body (`quotation`). -/
  bodyRows : List Term := []
  /-- The row that the word starts on. -/
  caller : Term
  /-- How much work has been done (`step`). -/
  steps : Nat := 0
  /-- The item of the source being read, for the report. -/
  place : Span

/-- Why a word is refused, at the item `span` of its source. `name` is the local
that it is about, if it is about one. -/
structure Refusal where
  span : Span
  reason : String
  name : Option String := none
  deriving BEq, Repr

abbrev Check := StateT State (Except Refusal)

private def refuse (reason : String) (name : Option String := none) : Check α := do
  throw { span := (← get).place, reason, name }

private def binding (id : Nat) : Check Binding := do
  let some found := (← get).bindings[id]? | refuse "a local has no binding"
  pure found

private def refuseReach (id : Nat) : Check α := do
  let name := (← binding id).name.name
  refuse s!"it reaches local {name}" name

/-! ## Terms -/

/-- Counts a visit to a part of a type. A type can be as large as two to the length
of the word, so the work is bounded, to a few seconds. The words of this
repository take some two thousand steps at most. -/
private def step : Check Unit := do
  modify fun state => { state with steps := state.steps + 1 }
  if (← get).steps > 10000000 then refuse "its types are too large to check"

private def fresh : Check Term := modifyGet fun state =>
  (.var state.variables.size, { state with variables := state.variables.push { level := state.level } })

/-- What `term` stands for, as far as its outside, and the last variable on the
way there. -/
private partial def lookup (term : Term) (last : Option Nat := none) : Check (Term × Option Nat) := do
  match term with
  | .var id => match (← get).variables[id]!.value with
      | some value => lookup value (some id)
      | none => pure (term, some id)
  | _ => pure (term, last)

private def outside (term : Term) : Check Term := (·.1) <$> lookup term

private def assign (id : Nat) (value : Term) : Check Unit := modify fun state =>
  { state with variables := state.variables.modify id ({ · with value := some value }) }

/-- Visits the parts of `term`, what a variable stands for only once. -/
private partial def visit (on : Term → Check Unit) (term : Term)
    (seen : Std.HashSet Nat := {}) : Check (Std.HashSet Nat) := do
  step
  match term with
  | .var id =>
      if seen.contains id then pure seen else
      on term
      match (← get).variables[id]!.value with
      | some value => visit on value (seen.insert id)
      | none => pure (seen.insert id)
  | .held _ => on term; pure seen
  | .con _ arguments => arguments.foldlM (fun seen argument => visit on argument seen) seen
  | .quotation first second | .snoc first second => visit on second (← visit on first seen)

private def lower (level id : Nat) : Check Unit := modify fun state =>
  { state with variables := state.variables.modify id fun one => { one with level := min one.level level } }

private partial def unify (left right : Term) : Check Unit := do
  step
  let (left, leftVariable) ← lookup left
  let (right, rightVariable) ← lookup right
  if leftVariable.isSome && leftVariable == rightVariable then return
  let stand (id : Nat) (value : Term) : Check Unit := do
    let level := (← get).variables[id]!.level
    discard <| visit (term := value) fun
      | .var other => do
          if other == id then refuse "a type would hold itself"
          lower level other
      | _ => pure ()
    assign id value
  match left, right with
  | .held one, .held other => if one != other then refuse "one local lies where another is taken"
  -- An unknown type is the type of a value: were it a local's, no rule would see it.
  | .held id, _ | _, .held id => refuseReach id
  | .var id, _ => stand id ((rightVariable.map .var).getD right)
  | _, .var id => stand id ((leftVariable.map .var).getD left)
  | .con one arguments, .con other others =>
      if one != other || arguments.length != others.length then refuse s!"{one} lies where {other} is taken"
      for (argument, another) in arguments.zip others do unify argument another
      share leftVariable rightVariable
  | .quotation input output, .quotation input' output' =>
      unify input input'
      unify output output'
      share leftVariable rightVariable
  | .snoc rest top, .snoc rest' top' =>
      unify top top'
      unify rest rest'
      share leftVariable rightVariable
  | _, _ => refuse "the stack is not the one that is taken"
where
  /-- Two variables found equal are one from here on, so that a part that two
  types share is compared once. -/
  share : Option Nat → Option Nat → Check Unit
    | some one, some other => assign one (.var other)
    | _, _ => pure ()

private partial def copyAbove (level : Nat) (term : Term) : StateT (Std.HashMap Nat Term) Check Term := do
  step
  match term with
  | .var id =>
      if let some copied := (← get)[id]? then return copied
      let known := (← getThe State).variables[id]!
      if known.level ≤ level then return term
      let value ← known.value.mapM (copyAbove level)
      let copied ← fresh
      if let (.var new, some value) := (copied, value) then assign new value
      modify (·.insert id copied)
      pure copied
  | .con name arguments => .con name <$> arguments.mapM (copyAbove level)
  | .quotation input output => .quotation <$> copyAbove level input <*> copyAbove level output
  | .snoc rest top => .snoc <$> copyAbove level rest <*> copyAbove level top
  | .held _ => pure term

/-- The type of a value at one use. -/
private def Entry.once (entry : Entry) : Check Term :=
  match entry.generic with
  | some level => (·.1) <$> (copyAbove level entry.type).run {}
  | none => pure entry.type

/-! ## The stack -/

private def push (entry : Entry) : Check Unit := modify fun state =>
  { state with values := entry :: state.values }

private def pushAll (entries : List Entry) : Check Unit := modify fun state =>
  { state with values := entries ++ state.values }

/-- Brings the top value into `values`. -/
private def expose : Check Bool := do
  let state ← get
  unless state.values.isEmpty do return true
  let .snoc rest top ← outside state.below | return false
  -- A local's type is seen as such wherever it is.
  let top ← match ← outside top with
    | .held id => pure (.held id)
    | _ => pure top
  modify ({ · with values := [{ type := top }], below := rest })
  pure true

private def pop : Check Entry := do
  unless ← expose do
    let (rest, top) := (← fresh, ← fresh)
    unify (← get).below (.snoc rest top)
    discard expose
  match (← get).values with
  | top :: rest => modify ({ · with values := rest }); pure top
  | [] => refuse "a value is missing"

/-- The top `count` values, top first. -/
private def popMany (count : Nat) : Check (List Entry) := (List.range count).mapM fun _ => pop

/-- The top value, which an operation of the source takes. -/
private def value : Check Entry := do
  let entry ← pop
  if let .held id := entry.type then refuseReach id
  pure entry

/-- The whole stack as a term. -/
private def wholeStack : Check Term := do
  let state ← get
  state.values.reverse.foldlM (init := state.below) fun rest entry => return .snoc rest (← entry.once)

/-- Runs `action` on `code` alone, all of which it has to read. -/
private def within (code : KernelProgram) (action : Check α) : Check α := do
  let after := (← get).code
  modify ({ · with code })
  let result ← action
  unless (← get).code.isEmpty do refuse "erased code is left over"
  modify ({ · with code := after })
  pure result

private def take (atom : Atom) : Check Unit := do
  match (← get).code with
  | next :: rest =>
      unless next.atom == atom do refuse "the erased code is not that of the item"
      modify ({ · with code := rest })
  | [] => refuse "the item has no erased code"

private def takeQuotation : Check KernelProgram := do
  match (← get).code with
  | { atom := .quotation _, children, .. } :: rest =>
      modify ({ · with code := rest })
      pure children
  | _ => refuse "the erased code is not that of the item"

/-! ## Moves -/

/-- How deep the value lies that a move brings to the top. -/
private def moveDepth : Atom → Option Nat
  | .swap => some 1
  | .roll depth => some depth
  | _ => none

/-- The moves at `span` that `code` starts with, and what follows them. -/
private def movesAt (span : Span) : KernelProgram → List Nat × KernelProgram
  | next :: rest => match moveDepth next.atom with
      | some depth => if next.span != span then ([], next :: rest) else
          let (moves, after) := movesAt span rest
          (depth :: moves, after)
      | none => ([], next :: rest)
  | [] => ([], [])

/-- Moves that erasure put in. With `ordered`, the values stay in their order:
only what a local holds may move past a value. -/
private def move (moves : List Nat) (ordered : Bool) : Check Unit := do
  if moves.isEmpty then return
  let entries ← popMany (moves.foldl max 0 + 1)
  let moved := moves.foldl (init := entries.zipIdx) fun entries depth =>
    (entries[depth]?.toList) ++ entries.eraseIdx depth
  let order := moved.filterMap fun (entry, index) => if entry.isHeld then none else some index
  if ordered && (order.zip (order.drop 1)).any (fun (one, next) => one > next) then
    refuse "the values are left in another order"
  pushAll (moved.map (·.1))

/-! ## Quotations and frames -/

/-- Steps out of a body whose types are of one level more: what it leaves for
the rest belongs to the level around it. -/
private def leaveLevel (level : Nat) : Check Unit := do
  let state ← get
  let settle (generic : Option Nat) (term : Term) := visit (term := term) fun
    | .var id => do if generic.all ((← get).variables[id]!.level ≤ ·) then lower level id
    | _ => pure ()
  for entry in state.values do discard <| settle entry.generic entry.type
  discard <| settle none state.below
  modify ({ · with level })

/-- The values above the row at the bottom of a stack, and that row. -/
private partial def rowOf (stack : Term) (above : List Term := []) : Check (List Term × Term) := do
  match ← outside stack with
  | .snoc rest top => rowOf rest (top :: above)
  | row => pure (above, row)

/-- What lies below the values that an operation in a frame takes, and below those
it leaves, has to be a row, of which nothing else is known: one of the frame's own,
one of the body around it (`State.bodyRows`), or the caller's stack. A quotation
that the word is given at that row is run beneath the body's own values, whatever
it reaches: `dec.quotation-parameter-rows`, point 6. -/
private def bare (row : Term) (level : Nat) : Check Unit := do
  match row with
  | .con .. => unless row == (← get).caller do refuse "values were put aside above a stack that is not the caller's"
  | .var id => if (← get).variables[id]!.level ≤ level then
      modify fun state => { state with bodyRows := row :: state.bodyRows }
  | _ => refuse "it reaches the values below those put aside for it"

/-- A value that a quotation is given, or takes with it, does not have in its type
a local that the quotation binds: those are the bindings from `first` on. Such a
value could leave the local of another run of the quotation for that of this one. -/
private def namesNoLocal (first : Nat) (type : Term) : Check Unit :=
  discard <| visit (term := type) fun
    | .held id => do if id ≥ first then
        let name := (← binding id).name.name
        refuse s!"local {name} is in the type of a value from outside its quotation" name
    | _ => pure ()

/-- A quotation written in the source, or made by erasure, with the erased code
`code`. `action` reads its body, on a row of its own. -/
private def quotation (code : KernelProgram) (action : Check Unit) : Check Entry := do
  let outer ← get
  let level := outer.level
  modify ({ · with level := level + 1, values := [], bodyRows := [] })
  let input ← fresh
  modify ({ · with below := input })
  within code action
  let type := .quotation input (← wholeStack)
  -- A frame in the body may have run on a row that can be any stack. It cannot
  -- where a value that the body is given is tied to that row: the value may be a
  -- quotation that reaches further, or leaves more. The code of other quotations
  -- is known here, or in the body around this one if the row belongs to that.
  let (given, _) ← rowOf input
  for type in given do namesNoLocal outer.bindings.size type
  let mut outerRows := outer.bodyRows
  for one in (← get).bodyRows do
    match ← outside one with
    | .var id =>
        for type in given do
          discard <| visit (term := type) fun other =>
            if other == .var id then refuse "a value given to the quotation is tied to the stack below it" else pure ()
        if (← get).variables[id]!.level ≤ level then outerRows := .var id :: outerRows
    | .snoc .. => refuse "values were put aside above other values"
    | row => bare row level
  modify ({ · with level, values := outer.values, below := outer.below, bodyRows := outerRows })
  pure { type, generic := some level }

/-- `count` quotations, each run beneath the top value: `[ [ code ] dip ] dip`. -/
private def beneath (span : Span) : Nat → KernelProgram → Option (KernelProgram × KernelProgram)
  | 0, code => some (code, [])
  | count + 1, code => match code with
      | { atom := .quotation _, children, span := one, .. } :: { atom := .dip, span := other, .. } :: rest =>
          if one != span || other != span then none else
          if count == 0 then some (children, rest) else
          match beneath span count children with
          | some (inner, []) => some (inner, rest)
          | _ => none
      | _ => none

/-- `quote [ deeper ] compose`, which makes the quotation on top run beneath
values that lie below those it takes; or the same for the quotation `position`
places down. -/
private partial def deepening (span : Span) : KernelProgram → Option (Nat × KernelProgram × KernelProgram)
  | { atom := .quote, span := one, .. } :: { atom := .quotation _, children, .. } ::
      { atom := .compose, span := other, .. } :: rest =>
      if one == span && other == span then some (0, children, rest) else none
  | { atom := .swap, span := one, .. } :: rest => match deepening span rest with
      | some (0, deeper, { atom := .swap, .. } :: rest) => if one == span then some (1, deeper, rest) else none
      | _ => none
  | code => match beneath span 1 code with
      | some (inner, rest) => match deepening span inner with
          | some (position, deeper, []) => some (position + 1, deeper, rest)
          | _ => none
      | none => none

/-- An operation, which leaves the values that `action` returns on top. Each use of
one may choose anew for what is open in its type and not in the row at the bottom,
and so may each use of a value that is found above that row. -/
private def make (action : Check (List Term)) : Check Unit := do
  let level := (← get).level
  modify ({ · with level := level + 1 })
  let made ← action
  let (left, below) ← rowOf (← get).below
  discard <| visit (term := below) fun
    | .var id => lower level id
    | _ => pure ()
  let left ← left.reverse.mapM fun type => return match ← outside type with
    | .held id => { type := .held id }
    | _ => { type, generic := some level }
  modify fun state => { state with level, below, values := state.values ++ left }
  for type in made do push { type, generic := some level }

/-- Runs `quotation` on the stack. -/
private def run (quotation : Entry) : Check Unit := make do
  let after ← fresh
  unify (← quotation.once) (.quotation (← wholeStack) after)
  modify ({ · with values := [], below := after })
  return []

/-- An operation of the source at `span`, with what erasure put around it. `own`
is the operation by itself. -/
private partial def operation (span : Span) (own : Check Unit) : Check Unit := do
  let code := (← get).code
  if let some (position, deeper, rest) := deepening span code then
    let above ← popMany position
    let given ← value
    push (← quotation deeper do
      push given
      operation span do
        take .call
        run (← value))
    pushAll above
    modify ({ · with code := rest })
    return ← operation span own
  let (moves, framed) := movesAt span code
  let count := max 1 moves.length
  let some (inner, rest) := beneath span count framed | own
  move moves (ordered := false)
  let aside ← popMany count
  if aside.all Entry.isHeld then
    within inner (operation span own)
    pushAll aside
    modify ({ · with code := rest })
  else
    -- The values put aside lay below the `reach` ones that the operation takes.
    let reach := moves.headD 0 + 1 - count
    unless moves.all (· == reach + count - 1) do refuse "values were not put aside as one"
    let taken ← popMany reach
    let state ← get
    modify ({ · with level := state.level + 1 })
    let row ← fresh
    modify ({ · with values := taken, below := row })
    within inner (operation span own)
    let (left, below) ← rowOf (← get).below
    let left := (← get).values ++ left.reverse.map ({ type := · })
    modify ({ · with values := left, below })
    let row ← outside row
    bare row state.level
    bare below state.level
    leaveLevel state.level
    let (back, rest) := (rest.take left.length, rest.drop left.length)
    unless back.length == left.length && back.all (moveDepth ·.atom == some (count + left.length - 1)) do
      refuse "what it left was not put back above the values put aside"
    modify ({ · with values := state.values, below := state.below })
    unify row (← wholeStack)
    modify ({ · with values := [], below })
    pushAll (left ++ aside)
    modify ({ · with code := rest })

/-! ## The operations of the source -/

private partial def term (named : String → Term) : AType → Term
  | .con name arguments _ => .con name (arguments.map (term named))
  | .quotation input output _ => .quotation (stack input) (stack output)
  | .var name => named name
  -- No declared effect has one.
  | .mvar .. => .con "?" []
where
  stack : AStack → Term
    | .empty => .con "" []
    | .row (.rigid name) => named name
    | .row (.mvar _) => .con "?" []
    | .snoc rest top => .snoc (stack rest) (term named top)

/-- A call of a word or a primitive. -/
private def apply (scheme : Scheme) : Check Unit := make do
  let into ← (scheme.rowVariables ++ scheme.typeVariables).mapM fun name => return (name, ← fresh)
  let named (name : String) := (into.lookup name).getD (.con name [])
  let (inputs, row) := StackEffect.stackValues scheme.input
  let (outputs, after) := StackEffect.stackValues scheme.output
  for input in inputs.reverse do
    unify (term named input) (← (← value).once)
  let bottom (row : Option StackEffect.Row) : Term := term.stack named (row.elim .empty .row)
  unify (bottom row) (← wholeStack)
  modify ({ · with values := [], below := bottom after })
  return outputs.map (term named)

private def atom : String → Check Unit
  | "dup" => do
      take .dup
      let top ← value
      pushAll [top, top]
  | "drop" => do
      take .drop
      discard value
  | "swap" => do
      take .swap
      let (top, next) := (← value, ← value)
      pushAll [next, top]
  | "quote" => make do
      take .quote
      let (top, row) := (← value, ← fresh)
      return [.quotation row (.snoc row (← top.once))]
  | "compose" => make do
      take .compose
      let (second, first) := (← value, ← value)
      let (before, between, after) := (← fresh, ← fresh, ← fresh)
      unify (← first.once) (.quotation before between)
      unify (← second.once) (.quotation between after)
      return [.quotation before after]
  | "call" => do
      take .call
      run (← value)
  | "dip" => do
      take .dip
      let (quotation, kept) := (← value, ← value)
      run quotation
      push kept
  | "if" => make do
      take .ifThenElse
      let (onFalse, onTrue, condition) := (← value, ← value, ← value)
      unify (← condition.once) (.con "Bool" [])
      let (before, after) := (← wholeStack, ← fresh)
      for branch in [onTrue, onFalse] do unify (← branch.once) (.quotation before after)
      modify ({ · with values := [], below := after })
      return []
  | name => refuse s!"no rule for {name}"

/-! ## Locals -/

/-- The locals in sight, the innermost block's first, and their bindings. -/
private abbrev Scope := List (String × Nat)

private def bind (name : LocatedName) (entry : Entry) : Check Nat := modifyGet fun state =>
  (state.bindings.size, { state with bindings := state.bindings.push { name, entry } })

/-- Names the top values that a body can see, which leaves out what locals hold.
`names` has the name of the top value first. -/
private partial def bindAll : List LocatedName → Check Scope
  | [] => pure []
  | name :: names => do
      let entry ← pop
      let (scope, kept) ← if entry.isHeld then pure (← bindAll (name :: names), entry) else do
        let id ← bind name entry
        pure ((name.name, id) :: (← bindAll names), { type := .held id })
      push kept
      pure scope

/-- A use of a local: a copy of what it holds, or the value itself moved up. -/
private def use (id : Nat) (span : Span) : Check Unit := do
  let state ← get
  let (copied, depth, rest) := match state.code with
    | next :: rest => if next.span != span then (false, 0, state.code) else match next.atom with
        | .dup => (true, 0, rest)
        | .pick depth => (true, depth, rest)
        | atom => match moveDepth atom with
            | some depth => (false, depth, rest)
            | none => (false, 0, state.code)
    | [] => (false, 0, [])
  let above ← popMany depth
  let found ← pop
  let binding ← binding id
  unless found.type == .held id do
    refuse s!"the use of {binding.name.name} reads another place" binding.name.name
  if copied then push found
  pushAll above
  push binding.entry
  modify ({ · with code := rest })

/-- Drops of locals that are not used again. One that is used is not found there. -/
private partial def cleanup : Check Unit := do
  let before ← get
  let first :: rest := before.code | return
  let (depth, code) := match moveDepth first.atom with
    | some depth => (depth, rest)
    | none => (0, before.code)
  let { atom := .drop, span, .. } :: rest := code | return
  let above ← popMany depth
  match (← pop).type with
  | .held id =>
      if span == first.span && span == (← binding id).name.span then
        pushAll above
        modify ({ · with code := rest })
        cleanup
      else set before
  | _ => set before

/-- The locals of `scope` that `items` uses, in the order of their first uses:
the order in which a quotation takes them with it. -/
private partial def captured (scope : List String) (items : List Item) : List String :=
  items.foldl (init := []) fun found item =>
    let more := match item with
      | .word name _ => if scope.contains name then [name] else []
      | .quotation body _ => captured scope body
      | .locals names body _ => captured (scope.filter fun name => !names.any (·.name == name)) body
      | _ => []
    found ++ more.filter (!found.contains ·)

/-- What is on the stack once two branches have come to one. Where they leave two
quotations, each use of what is left may choose anew what both leave open. -/
private partial def join (left right : List Entry × Term) : Check Unit := do
  match left, right with
  | (one :: lefts, below), (other :: rights, below') =>
      let entry ← if one == other then pure one else do
        let level := (← get).level
        modify ({ · with level := level + 1 })
        let type ← one.once
        unify type (← other.once)
        modify ({ · with level })
        pure { type, generic := some level }
      join (lefts, below) (rights, below')
      push entry
  | (values, below), (values', below') =>
      modify ({ · with values := values', below := below' })
      let other ← wholeStack
      modify ({ · with values, below })
      let whole ← wholeStack
      unify whole other
      modify ({ · with values := [], below := whole })

/-- Whether a branch entered at `level` returns. One that does leaves a stack that
was there before it, with values above. A stack that nothing from before is known
of can only be left by a call that never returns: there is none of its type. -/
private def returnsTo (level : Nat) : Check Bool := do
  match (← rowOf (← get).below).2 with
  | .var id => return (← get).variables[id]!.level ≤ level
  | _ => return true

/-! ## The source and its code, side by side -/

variable (env : Env)

mutual
  /-- Reads `items`. In a branch entered at the level `branch`, or in the word itself,
  only up to a call that never returns. -/
  private partial def readItems (scope : Scope) (items : List Item) (branch : Option Nat := none) :
      Check Unit := do
    if let some level := branch then unless ← returnsTo level do return
    match items with
    | [] => pure ()
    | item :: rest => match literalIf items with
      | some (branches, rest) =>
          readBranches scope branches
          readItems scope rest branch
      | none =>
          readItem scope item branch
          readItems scope rest branch

  private partial def readItem (scope : Scope) (item : Item) (branch : Option Nat := none) : Check Unit := do
    modify ({ · with place := itemSpan item })
    match item with
    | .literal literal _ =>
        let some value := dataLiteral literal.value | refuse "the literal has no value"
        let some type := env.literal value | refuse "the literal has no type"
        take (.lit value)
        push { type := term (.con · []) type }
    | .word name span => match scope.lookup name with
        | some id => use id span
        | none => operation span do
            let some scheme := env.word name | refuse s!"{name} has no effect"
            take (.word name)
            apply scheme
    | .primitive name span => operation span do
        let some scheme := env.primitive name | refuse s!"{name} has no effect"
        take (.prim (.ofSurface name))
        apply scheme
    | .atom name span => operation span (atom name)
    | .locals names body _ =>
        let bound ← bindAll names.reverse
        readItems (bound ++ scope) body branch
        cleanup
    | .quotation body span => match captured (scope.map (·.1)) body with
        | [] =>
            let code ← takeQuotation
            push (← quotation code (readItems [] body))
        | names => readClosure scope names body span
    | .matchOn .. => refuse "a match has not been written as its branches"

  /-- A quotation that uses locals around it: `x quote y quote compose [ body ]
  compose`, where the body starts on the values of `x` and `y` and binds them
  anew. -/
  private partial def readClosure (scope : Scope) (names : List String) (body : List Item)
      (span : Span) : Check Unit := do
    let mut held := []
    for name in names do
      let some id := scope.lookup name | refuse s!"{name} is not in sight"
      use id span
      take .quote
      discard pop
      unless held.isEmpty do
        take .compose
        discard pop
      -- The quotation built so far.
      push { type := .con "" [] }
      held := ({ name, span : LocatedName }, (← binding id).entry) :: held
    let code ← takeQuotation
    take .compose
    discard pop
    let first := (← get).bindings.size
    push (← quotation code do
      let bound ← held.reverse.mapM fun (name, entry) => do
        let id ← bind name entry
        push { type := .held id }
        pure (name.name, id)
      readItems bound body
      cleanup)
    for (_, entry) in held do namesNoLocal first entry.type

  /-- An `if` of two quotations that are written there: they run in place, on the
  stack as it is, or are two quotations of their own. -/
  private partial def readBranches (scope : Scope) (branches : Branches) : Check Unit := do
    let (moves, code) := movesAt branches.span (← get).code
    match code with
    | { atom := .quotation _, children := onTrue, .. } :: { atom := .quotation _, children := onFalse, .. } ::
        { atom := .ifThenElse, .. } :: rest =>
        modify ({ · with place := branches.span })
        move moves (ordered := true)
        unify (← (← value).once) (.con "Bool" [])
        let start ← get
        -- What the branch leaves, unless it never returns.
        let runBranch (code : KernelProgram) (items : List Item) : Check (Option (List Entry × Term)) := do
          modify ({ · with values := start.values, below := start.below, level := start.level + 1 })
          within code do
            cleanup
            readItems scope items (branch := some start.level)
            let returns ← returnsTo start.level
            if returns then
              let some moves := (← get).code.mapM (moveDepth ·.atom) | refuse "erased code is left over"
              move moves (ordered := true)
            modify ({ · with code := [] })
            leaveLevel start.level
            let state ← get
            return if returns then some (state.values, state.below) else none
        let left ← runBranch onTrue branches.onTrue
        let right ← runBranch onFalse branches.onFalse
        modify ({ · with place := branches.span })
        match left, right with
        | some left, some right => join left right
        | some (values, below), none => modify ({ · with values, below })
        | none, _ => pure ()
        modify ({ · with code := rest })
    | _ =>
        readItem scope (.quotation branches.onTrue branches.trueSpan)
        readItem scope (.quotation branches.onFalse branches.falseSpan)
        readItem scope (.atom "if" branches.span)
end

/-- Whether the code that each quotation carries with its places is its body. -/
private partial def carriesBodies (program : KernelProgram) : Bool :=
  program.all fun located => match located.atom with
    | .quotation body => toProgram located.children == body && carriesBodies located.children
    | _ => true

/-- Why it is not clear that `program`, the erased code of `body`, has every
value where the source means it. `none` when all of the rules above hold. -/
def misplaced (env : Env) (scheme : Scheme) (body : List Item) (program : KernelProgram)
    (span : Span) : Option Refusal :=
  if !carriesBodies program then some { span, reason := "a quotation does not carry its body" } else
  let own := term.stack (.con · [])
  -- The word starts at level 1, so that a stack of which nothing is known is above
  -- 0: only a call that never returns leaves one here, as every value of the word
  -- has a declared type. In a quotation it could also be left by a quotation that
  -- was given.
  let check : Check Unit := do
    let returns ← within program do
      readItems env [] body (branch := some 0)
      let returns ← returnsTo 0
      unless returns do modify ({ · with code := [] })
      pure returns
    modify ({ · with place := span })
    if returns then unify (← wholeStack) (own scheme.output)
  let caller := term.stack (.con · []) ((StackEffect.stackValues scheme.input).2.elim .empty .row)
  match check.run { code := program, below := own scheme.input, level := 1, caller, place := span } with
  | .ok _ => none
  | .error refusal => some refusal

end Firth.Elaborator.PlacementCheck
