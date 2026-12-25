import Std.Data.HashMap
import elaborator.Firth.Erasure
import elaborator.Firth.Types

namespace Firth.Elaborator.StackEffect

open Firth.Interpreter
open Firth.Elaborator

/-- The values above a stack's row variable, bottom first, and whether the
stack bottoms out in a row variable (the caller's untouched stack). -/
def stackValues : AStack → List AType × Option Row
  | .empty => ([], none)
  | .row row => ([], some row)
  | .snoc rest value =>
      let (values, row) := stackValues rest
      (values ++ [value], row)

structure Effect where
  input : AStack
  output : AStack
  deriving Repr, BEq

structure Scheme where
  rowVariables : List String
  input : AStack
  output : AStack
  /-- The names of the inputs, top first, for reports about one of them. -/
  inputNames : List String := []
  /-- The rows given to outputs that are quotations and name none
  (`StackEffect.implicitRows`). For reports. -/
  implicitRows : List String := []
  /-- The type variables a call chooses types for, in the order the word binds
  them (`dec.generic-words`). -/
  typeVariables : List String := []
  /-- The usages a call chooses: one for each `^linear` quotation parameter
  (`dec.linear-quotation-parameters`), in the order of the inputs. -/
  usageParams : List String := []
  deriving Repr, BEq

/-- Whether a word with this scheme is generic: each choice of types and
usages is a dictionary word of its own, an instance. -/
def Scheme.isGeneric (scheme : Scheme) : Bool :=
  !scheme.typeVariables.isEmpty || !scheme.usageParams.isEmpty

/-- A call of a generic word or primitive in a checked program, and what it
chose. -/
structure Site where
  /-- Which `word` or `prim` atom of the program it is, counting from 0 in the
  order the checker visits them: the atoms of a quotation where the quotation
  is written. -/
  index : Nat
  callee : String
  /-- Whether it is a primitive. -/
  primitive : Bool := false
  /-- The type for each type variable and the usage for each usage parameter
  of the callee. In a generic word they may be the word's own variables. -/
  types : List (String × AType)
  usages : List (String × AUsage)
  span : Span
  deriving Repr, BEq

/-- A place in a generic word that cannot be used at `World`: it copies or
drops a value of type `typeVariable`, leaves it where a value that may be
copied is declared, or makes or uses a type that holds one. -/
structure Need where
  typeVariable : String
  span : Span
  /-- The type that has the variable as an argument, or as part of one, when
  that is the reason: `Seq T`, `Option T`. What it holds is data. -/
  holder : Option AType := none
  deriving Repr, BEq

/-- What is wrong with a type a call chooses for a type variable. -/
inductive TypeArgumentReason where
  /-- Nothing at the call says what it is. -/
  | undetermined
  /-- Two inputs say different things: the input `first` and the input
  `second` need `type` and `other`. -/
  | conflicting (first second : String) (other : AType)
  /-- It is linear, and the word at `place` copies or drops values of that
  type. `place` is in `word`, which `callee` calls when they differ. -/
  | copied (word path : String) (place : Span)
  /-- It is linear, and the word at `place` makes or uses `holder`, whose
  argument is data. `place` is in `word`, as for `copied`. -/
  | held (word path : String) (place : Span) (holder : AType)
  /-- It is a quotation's type. -/
  | quotation
  /-- Its usage is not the type's own: `Int^linear`, or `World` written
  without `^linear`. -/
  | usage
  /-- It is no data type and not the world, or the word uses it where only
  data of some types is allowed: `used` is the type it would make. -/
  | notData (used : AType)
  /-- The call is on a path by which a generic word calls itself, at a type
  that grows each time. -/
  | growing
  deriving Repr, BEq

/-- A call that chooses a type its callee cannot be used at. -/
structure TypeArgumentFault where
  /-- The word called, and its type variable. -/
  callee : String
  typeVariable : String
  /-- The type chosen, when known. -/
  type : Option AType := none
  /-- The instances the program needs that lead from the reported call to
  the one at fault, when it is not itself at fault: words, outermost first. -/
  via : List String := []
  reason : TypeArgumentReason
  deriving Repr, BEq

def TypeArgumentReason.code : TypeArgumentReason → String
  | .undetermined => "firth.type.undetermined-type-argument"
  | .conflicting .. => "firth.type.conflicting-type-argument"
  | .copied .. => "firth.linearity.type-argument-copied"
  | .quotation => "firth.type.quotation-type-argument"
  | .usage => "firth.linearity.type-argument-usage"
  | .held .. | .notData _ => "firth.type.non-data-type-argument"
  | .growing => "firth.type.polymorphic-recursion"

/-- What a stack effect may write with a type constructor's name: how many
arguments it takes, and which arguments it admits. -/
structure TypeInfo where
  arity : Nat
  admits : List AType → Bool := fun _ => true

structure Env where
  literal : Firth.Interpreter.Literal → Option AType := fun _ => none
  word : String → Option Scheme := fun _ => none
  primitive : String → Option Scheme := fun _ => none
  /-- The type constructors a stack effect may declare, by name, when the
  environment restricts them; `none` accepts any type. -/
  typeInfo : Option (String → Option TypeInfo) := none

/-- A call refused because the word's effect has no row, so it takes the
whole stack, while there is more on the stack below its inputs. Found by
checking the definition again with that word given a row: the refusal goes
away with that change and with no other word's. Diagnostics only. -/
structure ClosedCall where
  word : String
  /-- The word's declared effect with a row added, `(forall ρ; ρ ... -- ρ
  ...)`, when the word is defined in the source checked and its effect has no
  row binders or refinements. -/
  withRow : Option String := none
  /-- The name of the row in `withRow`. -/
  rowName : String := "ρ"
  /-- Whether, with only the word's effect written as `withRow`, the source is
  refused in the word's own body: its body has to change as well. -/
  rowRefusesBody : Bool := false
  /-- The diagnostic's `primary` when this was found. A later pass that moves
  the report to another operation leaves it behind, so a reader compares. -/
  reported : Span
  deriving Repr, BEq

/-- Why a declared type is not one the environment knows
(`firth.type.unknown-type`). -/
inductive UnknownReason where
  /-- No type constructor has this name. -/
  | unknownName
  /-- The constructor takes a different number of arguments. -/
  | wrongArity (takes : Nat)
  /-- The constructor does not take these arguments, as `Seq` takes no
  `World`. -/
  | notAdmitted
  /-- `Seq` with no element type. -/
  | bareSeq
  deriving Repr, BEq

/-- How a quotation given to a word differs from the type the word declares
for it. -/
inductive CallbackReason where
  /-- It changes the depth of the stack by another number of values. -/
  | arity
  /-- It takes or leaves values of other types. -/
  | types
  /-- It changes the stack below the values the word gives it, which the word
  declares that it leaves as it was. -/
  | below
  /-- It leaves the values below those the word gives it as they were, but
  needs ones that are not there. -/
  | reads
  /-- It takes no more values than the word declares, of the types it
  declares, but runs on another stack than the word runs it on. -/
  | elsewhere
  /-- It captured a linear value, and the word may use it more than once. -/
  | captures
  deriving Repr, BEq

/-- A quotation given to a word that declares another type for it, where
every value that is not a quotation is as the word declares. -/
structure CallbackFault where
  /-- Which input it is, counted from the top, and its declared name. -/
  position : Nat
  parameter : Option String
  /-- What it takes and leaves above its row, bottom to top: as the word
  declares, and as the quotation given does. -/
  declared : List AType × List AType
  given : List AType × List AType
  reason : CallbackReason
  deriving Repr, BEq

/-- The code a callback fault is reported with. -/
def CallbackReason.code : CallbackReason → String
  | .arity | .types | .reads | .elsewhere => "firth.type.callback-mismatch"
  | .below => "firth.type.callback-changes-stack"
  | .captures => "firth.linearity.callback-captures-linear"

/-- How the branches of an `if` leave different `^linear` quotation parameters
in one place: the same ones in different orders, or not the
same ones. -/
inductive LinearLeft where
  | orders
  | others
  deriving Repr, BEq

/-- A local holding a quotation, two of whose uses need the quotation to run
on two stacks: the pipeline checked that each would do with a quotation of its
own (`twoStacks`). Diagnostics only. -/
structure TwoStacks where
  /-- The local's name. -/
  held : String
  /-- Where the other use is. -/
  other : Span
  deriving Repr, BEq

/-- What a word would be too large for with the copies it needs. -/
inductive CopyBound where
  /-- So many operations would be added, and at most so many may be. -/
  | operations (added most : Nat)
  /-- Compiled, quotations would nest so deep, and at most so deep. -/
  | nesting (depth most : Nat)
  /-- Compiled, one body would have so many operations, and at most so many. -/
  | length (count most : Nat)
  deriving Repr, BEq

/-- A local holding a quotation that the word needs written again at a use, where that
would make the word too large. Diagnostics only. -/
structure CopyFault where
  /-- The local's name. -/
  held : String
  bound : CopyBound
  /-- The locals that the quotation uses, first use first. -/
  captures : List String := []
  deriving Repr, BEq

structure Diagnostic where
  code : String
  primary : Span
  state : AStack
  expected : Option AStack := none
  actual : Option AStack := none
  /-- The source operation that failed, such as `prim +` or `dup`. -/
  subject : Option String := none
  /-- The definition whose body was being checked. -/
  word : Option String := none
  /-- For an `if` whose branches both accept the stack below it but leave
  different stacks: what the true branch and the false branch leave. `state`
  is then the stack below the condition and the two quotations. -/
  branchOutputs : Option (AStack × AStack) := none
  /-- For an `if` with a branch that cannot run on the stack below the
  condition: whether it is the true branch, and the stack it takes. `state` is
  then the stack below the condition and the two quotations. -/
  branchInput : Option (Bool × AStack) := none
  /-- For a branch mismatch: what each branch does, value by value, as the
  pipeline recounts it from the source. Diagnostics only. -/
  ifAccount : Option IfAccount := none
  /-- For a word or primitive handed values it does not take: the values it
  gets, by the source that pushed them. Diagnostics only. -/
  callAccount : Option CallAccount := none
  /-- For an error in the condition of an `if` written after its two
  quotations, as in `[ a ] [ b ] x 0 prim < if`, or at that `if`: the edit
  that moves the condition before the first quotation, checked by the
  pipeline. Diagnostics only. -/
  conditionEdit : Option CallEdit := none
  /-- For a word-input mismatch, or an `if` branch that cannot run on the
  stack below it, caused by a call to a word whose effect has no row. -/
  closedCall : Option ClosedCall := none
  /-- For `firth.type.unknown-type`: why the type is not known. -/
  unknownReason : Option UnknownReason := none
  /-- For a word given a quotation of another type than it declares: which
  input, and what is wrong with it. `expected` and `actual` are the whole
  stacks. -/
  callback : Option CallbackFault := none
  /-- The word's inputs that are `^linear` quotations, when this may be about
  one: each has to be used exactly once on every path. -/
  linearQuotations : List String := []
  /-- For an `if` whose branches leave two different `^linear` quotation
  parameters in one place: each has a usage of its own, so the two are not of
  one type, even if they are written alike. -/
  linearLeft : Option LinearLeft := none
  /-- The rows of the word's outputs that are quotations and name none. -/
  implicitRows : List String := []
  /-- For a call of a generic word: the type it cannot be used at. -/
  typeArgument : Option TypeArgumentFault := none
  /-- For an instance of a generic word that the checker refused although the
  word itself was accepted, which is a defect of the elaborator: the
  instance's name, and why. -/
  instanceFailure : Option (String × String) := none
  /-- For a type that is too large: the field or case of `subject` that would
  hold it, or none when it is `subject` itself. -/
  typePlace : Option String := none
  /-- For a type that is too large at a call of a generic word: the word that
  makes it, and the call in that word. -/
  typeMaker : Option (String × String) := none
  /-- For `firth.type.quotation-two-stacks`: the local, and its other use. -/
  twoStacks : Option TwoStacks := none
  /-- For `firth.type.quotation-copies`: the local, and what the copy is too large for. -/
  copyFault : Option CopyFault := none
  /-- For `firth.type.occurs-check`: whether what would contain itself is the
  stack a quotation runs on, or a quotation's type. -/
  quotationLoop : Bool := false
  /-- Whether the pipeline stopped looking for the stacks that the word's held
  quotations can run on, as it had done the work it may do. -/
  searchStopped : Bool := false
  /-- For `firth.linearity.usage-mismatch`: whether the usage at fault is that
  of a quotation made by `compose`, whose parts were not known where it was
  used. -/
  ofComposed : Bool := false
  deriving Repr, BEq, Nonempty

/-- A report at another operation of the same word than `diagnostic`, with `state`
the stack there. It is made new and not changed from `diagnostic`, so that nothing
said of the old operation is said of this one: only what is known of the word stays. -/
def Diagnostic.movedTo (diagnostic : Diagnostic) (code : String) (primary : Span) (state : AStack)
    (subject : String) : Diagnostic :=
  { code, primary, state, subject := some subject, word := diagnostic.word
    linearQuotations := diagnostic.linearQuotations, implicitRows := diagnostic.implicitRows }

structure TypedHole where
  span : Span
  state : AStack
  deriving Repr, BEq

structure Definition where
  name : String
  declared : StackEffect
  program : KernelProgram
  span : Span

structure CheckedDefinition where
  name : String
  effect : Scheme
  deriving Repr, BEq

/-- What a usage is the meet of: nothing for `many`. -/
private structure UsageParts where
  linear : Bool := false
  unsolved : Std.HashSet Nat := {}
  /-- Usages of type variables and of `^linear` parameters. -/
  rigid : List AUsage := []

private structure InferState where
  nextRow : Nat := 0
  nextType : Nat := 0
  nextUsage : Nat := 0
  rows : Std.HashMap Nat AStack := {}
  types : Std.HashMap Nat AType := {}
  usages : Std.HashMap Nat AUsage := {}
  /-- Pairs of usages that have to be equal, by number, with a meet and an
  unsolved part in each pair. `unifyUsage` leaves only pairs that some solution
  makes equal, all at once. -/
  pending : Std.HashMap Nat (UsageParts × UsageParts) := {}
  nextPending : Nat := 0
  /-- The pairs each unsolved usage is in, and some that are gone. -/
  pendingOf : Std.HashMap Nat (List Nat) := {}
  /-- The unsolved usages of the pairs added since `pending` was last seen to
  have a solution. -/
  pendingChanged : Std.HashSet Nat := {}
  /-- How many `word` and `prim` atoms have been checked. -/
  atoms : Nat := 0
  /-- The calls of generic words so far, the last first. -/
  sites : List Site := []
  needs : List Need := []
  deriving Nonempty

private abbrev InferM := StateT InferState (Except Diagnostic)

mutual
  private partial def resolveUsage (state : InferState) : AUsage → AUsage
    | .many => .many
    | .linear => .linear
    | .typeVar name => .typeVar name
    | .param name => .param name
    | .mvar id => match state.usages[id]? with
      | none => .mvar id
      | some usage => resolveUsage state usage
    | .meet left right =>
        match resolveUsage state left, resolveUsage state right with
        | .many, .many => .many
        | .linear, _ | _, .linear => .linear
        | .many, .typeVar name | .typeVar name, .many => .typeVar name
        | .many, .param name | .param name, .many => .param name
        | left, right => if left == right then left else .meet left right

  /-- The type with what is known of its parts in place, or
  `AType.tooLarge`: a few unknown types can stand for a type of any size, so
  the parts are counted while it is built. One level more than `maxTypeNesting`
  is kept: a kernel key's type has at most that, and `seq.at[T]` takes a
  sequence of it. The calls of a source are held to the bound itself. -/
  private partial def resolveType (state : InferState) (type : AType) : AType :=
    ((resolveWithin state (maxTypeNesting + 1) maxTypeSize type).map (·.1)).getD .tooLarge

  /-- `resolveType` for a type that may nest `depth` deep and have `budget`
  parts, and what is left of the budget. -/
  private partial def resolveWithin (state : InferState) (depth budget : Nat) :
      AType → Option (AType × Nat)
    | .mvar id usage => match state.types[id]? with
      | none => if budget == 0 then none else some (.mvar id (resolveUsage state usage), budget - 1)
      | some type => resolveWithin state depth budget type
    | type => if budget == 0 then none else match type with
      | .con name [] usage => some (.con name [] (resolveUsage state usage), budget - 1)
      | .con name args usage =>
          if depth == 0 then none else do
          let (args, budget) ← args.foldlM (init := ([], budget - 1)) fun (args, budget) arg => do
            let (arg, budget) ← resolveWithin state (depth - 1) budget arg
            some (arg :: args, budget)
          some (.con name args.reverse (resolveUsage state usage), budget)
      | .quotation input output usage =>
          some (.quotation (resolveStack state input) (resolveStack state output)
            (resolveUsage state usage), budget - 1)
      | other => some (other, budget - 1)

  private partial def resolveStack (state : InferState) (stack : AStack) : AStack :=
    (changedStack state stack).getD stack

  /-- `resolveStack` for a stack that something is now known of, and `none`
  for one that stays as it is. Most operations look at the whole stack and
  change its top, and each quotation that is run keeps the stack it ran on, so
  a stack is built again only from its lowest changed value. -/
  private partial def changedStack (state : InferState) : AStack → Option AStack
    | .empty | .row (.rigid _) => none
    | .row (.mvar id) => state.rows[id]?.map (resolveStack state)
    | .snoc rest value => match changedStack state rest, changedType state value with
      | none, none => none
      | below, top => some (.snoc (below.getD rest) (top.getD value))

  /-- `changedStack` for a type. -/
  private partial def changedType (state : InferState) (type : AType) : Option AType :=
    match type with
    | .quotation input output usage =>
        let known := resolveUsage state usage
        match changedStack state input, changedStack state output with
        | none, none => if known == usage then none else some (.quotation input output known)
        | takes, leaves => some (.quotation (takes.getD input) (leaves.getD output) known)
    | _ =>
        let known := resolveType state type
        if known == type then none else some known
end

mutual
  private partial def rowOccursInUsage (_id : Nat) (_usage : AUsage) : Bool := false

  private partial def rowOccursInType (id : Nat) : AType → Bool
    | .con _ args usage => args.any (rowOccursInType id) || rowOccursInUsage id usage
    | .quotation input output usage =>
        rowOccursInStack id input || rowOccursInStack id output || rowOccursInUsage id usage
    | .mvar _ usage => rowOccursInUsage id usage
    | .var _ => false

  private partial def rowOccursInStack (id : Nat) : AStack → Bool
    | .empty => false
    | .row (.rigid _) => false
    | .row (.mvar other) => id == other
    | .snoc rest value => rowOccursInStack id rest || rowOccursInType id value
end

mutual
  private partial def typeOccursInType (id : Nat) : AType → Bool
    | .con _ args _ => args.any (typeOccursInType id)
    | .quotation input output _ => typeOccursInStack id input || typeOccursInStack id output
    | .mvar other _ => id == other
    | .var _ => false

  private partial def typeOccursInStack (id : Nat) : AStack → Bool
    | .empty | .row _ => false
    | .snoc rest value => typeOccursInStack id rest || typeOccursInType id value
end

private def failAt (code : String) (span : Span) (current : AStack)
    (expected actual : Option AStack := none) (quotationLoop : Bool := false) : InferM α := fun state =>
  .error {
    code
    primary := span
    state := resolveStack state current
    expected := expected.map (resolveStack state)
    actual := actual.map (resolveStack state)
    quotationLoop }

/-- Refuses the operation at `span`, which would make a type of data that is
too large. -/
private def refuseSize (span : Span) : InferM α :=
  throw { code := "firth.type.type-size", primary := span, state := .empty }

private def freshRow : InferM AStack := do
  let state ← get
  set { state with nextRow := state.nextRow + 1 }
  pure (.row (.mvar state.nextRow))

private def freshUsage : InferM AUsage := do
  let state ← get
  set { state with nextUsage := state.nextUsage + 1 }
  pure (.mvar state.nextUsage)

private def freshType : InferM AType := do
  let state ← get
  let usage := AUsage.mvar state.nextUsage
  set { state with nextType := state.nextType + 1, nextUsage := state.nextUsage + 1 }
  pure (.mvar state.nextType usage)

private def usageOccurs (id : Nat) : AUsage → Bool
  | .many | .linear | .typeVar _ | .param _ => false
  | .mvar other => id == other
  | .meet left right => usageOccurs id left || usageOccurs id right

/-! Usages. A quotation made by `compose` has the meet of the usages of its two
parts: `many` when both are, and otherwise `linear`. Where a meet has to equal
another usage before its parts are known, no substitution says so ("the meet of
`u` and `v` is `linear`" leaves open which one is), so the equation is kept in
`InferState.pending`. It is looked at again whenever a usage in it is solved.
After every unification there is a solution to all that is kept
(`lowestUsages`), so the operation refused is the one that first leaves none. -/

private def UsageParts.of (usage : AUsage) : UsageParts :=
  let rec collect (parts : UsageParts) : AUsage → UsageParts
    | .many => parts
    | .linear => { parts with linear := true }
    | .mvar id => { parts with unsolved := parts.unsolved.insert id }
    | .meet left right => collect (collect parts left) right
    | rigid => if parts.rigid.contains rigid then parts else { parts with rigid := rigid :: parts.rigid }
  collect {} usage

private def UsageParts.isMany (parts : UsageParts) : Bool :=
  !parts.linear && parts.unsolved.isEmpty && parts.rigid.isEmpty

private def UsageParts.same (left right : UsageParts) : Bool :=
  left.linear == right.linear && left.unsolved.size == right.unsolved.size &&
    left.unsolved.all right.unsolved.contains &&
    left.rigid.all right.rigid.contains && right.rigid.all left.rigid.contains

private def UsageParts.toList (parts : UsageParts) : List AUsage :=
  (if parts.linear then [.linear] else []) ++ parts.rigid ++ parts.unsolved.toList.map .mvar

private def UsageParts.toUsage (parts : UsageParts) : AUsage := parts.toList.foldl .meet .many

/-- A usage as the parameters and type variables it is the meet of; `none` is
`linear`, which is below them all. -/
private abbrev Bound := Option (List AUsage)

/-- The lowest usage that is above both. -/
private def Bound.join : Bound → Bound → Bound
  | none, other | other, none => other
  | some left, some right => some (left.filter right.contains)

private def Bound.same : Bound → Bound → Bool
  | none, none => true
  | some left, some right => left.all right.contains && right.all left.contains
  | _, _ => false

/-- The usage of a side of an equation, with `bounds` for the unsolved ones. -/
private def boundOf (bounds : Std.HashMap Nat Bound) (parts : UsageParts) : Bound := do
  guard !parts.linear
  let mut sum := parts.rigid
  for id in parts.unsolved do
    for rigid in ← (bounds[id]?).getD none do
      unless sum.contains rigid do sum := rigid :: sum
  return sum

/-- The lowest solution of the equations, if they have one: what each unsolved
usage is when it is as near to `linear` as they allow. Each starts at `linear`
and is raised, by each equation it is in, to at least the other side, until
nothing changes. Every solution is above what that gives, and the meet of all
solutions is one, so the equations have a solution just when this is one. -/
private partial def lowestUsages (equations : List (UsageParts × UsageParts)) : Option (Std.HashMap Nat Bound) :=
  let raise (found : Std.HashMap Nat Bound × Bool) (parts : UsageParts) (other : Bound) :=
    if other.isNone then found else
    parts.unsolved.fold (init := found) fun (bounds, changed) id =>
      let now : Bound := (bounds[id]?).getD none
      let next := now.join other
      if now.same next then (bounds, changed) else (bounds.insert id next, true)
  let rec settle (bounds : Std.HashMap Nat Bound) :=
    let (bounds, changed) := equations.foldl (init := (bounds, false)) fun found (left, right) =>
      let found := raise found left (boundOf found.1 right)
      raise found right (boundOf found.1 left)
    if changed then settle bounds else bounds
  let bounds := settle {}
  if equations.all fun (left, right) => (boundOf bounds left).same (boundOf bounds right) then some bounds else none

/-- The equations kept that share an unsolved usage with `ids`, or with another
of them that does. The others have a solution apart from these. -/
private def InferState.connected (state : InferState) (ids : Std.HashSet Nat) : List (UsageParts × UsageParts) :=
  -- Each usage is looked at once, so there are steps enough.
  let rec go : Nat → List Nat → Std.HashSet Nat → Std.HashMap Nat (UsageParts × UsageParts) → List (UsageParts × UsageParts)
    | 0, _, _, found | _, [], _, found => found.values
    | fuel + 1, id :: rest, seen, found =>
        let (rest, seen, found) := ((state.pendingOf[id]?).getD []).foldl (init := (rest, seen, found))
          fun (rest, seen, found) number =>
            if found.contains number then (rest, seen, found) else
            match state.pending[number]? with
            | none => (rest, seen, found)
            | some (left, right) =>
                let new := (left.unsolved.insertMany right.unsolved).toList.filter (!seen.contains ·)
                (new ++ rest, seen.insertMany new, found.insert number (left, right))
        go fuel rest seen found
  go (state.nextUsage + 1) ids.toList ids {}

/-- Records that values of type `name` must be ones that may be copied and
dropped, at `span`. -/
private def need (name : String) (span : Span) : InferM Unit := modify fun state =>
  let found : Need := { typeVariable := name, span }
  if state.needs.contains found then state else { state with needs := state.needs ++ [found] }

mutual
  private partial def equateUsages (span : Span) (current : AStack)
      (expected actual : AUsage) : InferM Unit := do
    let state ← get
    let expected := resolveUsage state expected
    let actual := resolveUsage state actual
    let kept : InferM Unit := do
      let (left, right) := (UsageParts.of expected, UsageParts.of actual)
      let hasVariable := (left.rigid ++ right.rigid).any (· matches .typeVar _)
      if left.same right then pure ()
      -- A meet is `many` only when each of its parts is. A type variable's
      -- values are taken to be ones that may be copied here too, unless the
      -- equation asks for `linear`.
      else if left.isMany || right.isMany || (hasVariable && !left.linear && !right.linear) then
        for part in left.toList ++ right.toList do equateUsages span current part .many
      else if left.unsolved.isEmpty && right.unsolved.isEmpty then
        throw {
          code := "firth.linearity.usage-mismatch"
          primary := span
          state := resolveStack state current
          ofComposed := true }
      else modify fun state =>
        let ids := left.unsolved.insertMany right.unsolved
        { state with
          pending := state.pending.insert state.nextPending (left, right)
          nextPending := state.nextPending + 1
          pendingOf := ids.fold (init := state.pendingOf) fun pairs id =>
            pairs.insert id (state.nextPending :: ((pairs[id]?).getD []).filter state.pending.contains)
          pendingChanged := state.pendingChanged.insertMany ids }
    match expected, actual with
    | .many, .many | .linear, .linear => pure ()
    -- A type variable's values are taken to be ones that may be copied where
    -- they have to be, and the need is recorded: each call is held to it.
    | .many, .typeVar name | .typeVar name, .many => need name span
    | .typeVar left, .typeVar right =>
        if left == right then pure () else do need left span; need right span
    | .param left, .param right =>
        if left == right then pure () else failAt "firth.linearity.usage-mismatch" span current
    | .mvar left, .mvar right =>
        if left == right then pure () else solveUsage span current left actual
    | .mvar id, usage | usage, .mvar id =>
        if usageOccurs id usage then kept else solveUsage span current id usage
    | .meet .., _ | _, .meet .. => kept
    | _, _ => failAt "firth.linearity.usage-mismatch" span current

  /-- Solves a usage, and looks again at the equations it is in. -/
  private partial def solveUsage (span : Span) (current : AStack) (id : Nat) (usage : AUsage) : InferM Unit := do
    modify fun state => { state with usages := state.usages.insert id usage }
    for number in ((← get).pendingOf[id]?).getD [] do
      if let some (left, right) := (← get).pending[number]? then
        modify fun state => { state with pending := state.pending.erase number }
        tryCatch (equateUsages span current left.toUsage right.toUsage) fun diagnostic =>
          throw { diagnostic with ofComposed := true }
end

/-- Makes two usages equal, or refuses when that and the equations kept have no
solution. -/
private def unifyUsage (span : Span) (current : AStack) (expected actual : AUsage) : InferM Unit := do
  equateUsages span current expected actual
  let state ← get
  unless state.pendingChanged.isEmpty do
    if (lowestUsages (state.connected state.pendingChanged)).isNone then
      throw {
        code := "firth.linearity.usage-mismatch"
        primary := span
        state := resolveStack state current
        ofComposed := true }
    set { state with pendingChanged := {} }

/-- Chooses the usages that the equations kept leave open, once the body is
checked, the oldest first: `many` if they allow it, as everywhere, and otherwise
the lowest one. What a call chose (`Site`) may be one of them. -/
private def settleUsages (span : Span) : InferM Unit := do
  let open_ := (← get).pending.fold (init := ({} : Std.HashSet Nat)) fun ids _ (left, right) =>
    ids.insertMany left.unsolved |>.insertMany right.unsolved
  for id in open_.toArray.qsort (· < ·) do
    let state ← get
    -- One that no equation holds any more is as good as `many`.
    if state.usages.contains id || (state.connected {id}).isEmpty then continue
    match (unifyUsage span .empty (.mvar id) .many).run state with
    | .ok ((), settled) => set settled
    | .error _ =>
        let lowest := ((lowestUsages (state.connected {id})).bind (·[id]?)).getD none
        unifyUsage span .empty (.mvar id) (lowest.elim .linear fun rigid => rigid.foldl .meet .many)

mutual
  private partial def unifyType (code : String) (span : Span) (current : AStack)
      (expected actual : AType) : InferM Unit := do
    let state ← get
    let expected := resolveType state expected
    let actual := resolveType state actual
    if expected == .tooLarge || actual == .tooLarge then refuseSize span else
    match expected, actual with
    | .mvar left leftUsage, .mvar right rightUsage =>
        if left == right then unifyUsage span current leftUsage rightUsage
        else do
          unifyUsage span current leftUsage rightUsage
          let updated ← get
          set { updated with types := updated.types.insert left actual }
    | .mvar id usage, type | type, .mvar id usage =>
        if typeOccursInType id type then
          failAt "firth.type.occurs-check" span current
            (some (.snoc .empty expected)) (some (.snoc .empty actual))
            (quotationLoop := type matches .quotation ..)
        else do
          unifyUsage span current usage type.usage
          let updated ← get
          set { updated with types := updated.types.insert id type }
    | .con expectedName expectedArgs expectedUsage, .con actualName actualArgs actualUsage =>
        -- Two applications of one constructor agree argument by argument. A
        -- disagreement in an argument is reported as one between the whole
        -- types, in the state before the arguments were compared, so the
        -- report reads `Seq Int` against `Seq Bool`, not `Int` against `Bool`.
        let whole : InferM Unit :=
          failAt code span current (some (.snoc .empty expected)) (some (.snoc .empty actual))
        if expectedName != actualName || expectedArgs.length != actualArgs.length then whole
        else do
          tryCatch ((expectedArgs.zip actualArgs).forM fun (expectedArg, actualArg) =>
            unifyType code span current expectedArg actualArg) fun diagnostic =>
              if diagnostic.code == "firth.type.type-size" then throw diagnostic else whole
          unifyUsage span current expectedUsage actualUsage
    | .quotation expectedInput expectedOutput expectedUsage,
        .quotation actualInput actualOutput actualUsage => do
        unifyUsage span current expectedUsage actualUsage
        unifyStack code span current expectedInput actualInput
        unifyStack code span current expectedOutput actualOutput
    | .var left, .var right =>
        if left == right then pure ()
        else failAt code span current (some (.snoc .empty expected)) (some (.snoc .empty actual))
    | _, _ => failAt code span current (some (.snoc .empty expected)) (some (.snoc .empty actual))

  private partial def unifyStack (code : String) (span : Span) (current : AStack)
      (expected actual : AStack) : InferM Unit := do
    let state ← get
    unifyResolved code span current (resolveStack state expected) (resolveStack state actual)

  /-- `unifyStack` for two resolved stacks. The values are compared from the
  lowest up, so nothing is learnt on the way down. -/
  private partial def unifyResolved (code : String) (span : Span) (current : AStack)
      (expected actual : AStack) : InferM Unit := do
    let state ← get
    match expected, actual with
    | .empty, .empty => pure ()
    | .row (.rigid left), .row (.rigid right) =>
        if left == right then pure () else failAt code span current (some expected) (some actual)
    | .row (.mvar left), .row (.mvar right) =>
        if left == right then pure ()
        else set { state with rows := state.rows.insert left actual }
    | .row (.mvar id), stack | stack, .row (.mvar id) =>
        if rowOccursInStack id stack then
          failAt "firth.type.occurs-check" span current (some expected) (some actual) (quotationLoop := true)
        else set { state with rows := state.rows.insert id stack }
    | .snoc expectedRest expectedValue, .snoc actualRest actualValue => do
        unifyResolved code span current expectedRest actualRest
        unifyType code span current expectedValue actualValue
    | _, _ => failAt code span current (some expected) (some actual)
end

private def requireMany (span : Span) (current : AStack) (type : AType) : InferM Unit :=
  unifyUsage span current type.usage .many

private def push (stack : AStack) (type : AType) : AStack := .snoc stack type

/-- The top value of `source`, which is resolved, and the stack below it. -/
private def popResolved (code : String) (span : Span) (diagnosticState source : AStack) :
    InferM (AStack × AType) := do
  let rest ← freshRow
  let value ← freshType
  match source with
  | .snoc below top => if top == .tooLarge then refuseSize span else pure (below, top)
  | _ =>
      unifyResolved code span diagnosticState (.snoc rest value) source
      let state ← get
      pure (resolveStack state rest, resolveType state value)

private def pop (code : String) (span : Span) (diagnosticState source : AStack) :
    InferM (AStack × AType) := do
  popResolved code span diagnosticState (resolveStack (← get) source)

/-- Pop `count` values, top first. -/
private def popMany (span : Span) (diagnosticState : AStack) (count : Nat) (source : AStack) :
    InferM (AStack × List AType) := do
  let rec go : Nat → AStack → InferM (AStack × List AType)
    | 0, source => pure (source, [])
    | count + 1, source => do
        let (rest, value) ← popResolved "firth.type.stack-underflow" span diagnosticState source
        let (rest, values) ← go count rest
        pure (rest, value :: values)
  go count (resolveStack (← get) source)

/-- Unify two whole stacks, reporting the whole stacks rather than the
innermost pair that disagreed, so a reader sees every value involved. -/
private def unifyWhole (code : String) (span : Span) (current expected actual : AStack) :
    InferM Unit := do
  let before ← get
  tryCatch (unifyStack code span current expected actual) fun diagnostic =>
    throw { diagnostic with
      expected := some (resolveStack before expected)
      actual := some (resolveStack before actual) }

/-- What is wrong with `actual`, a quotation given for an input of type
`expected`, in the state where they did not unify. `declared` is `expected`
with its row not yet resolved, so that the values above the row are the ones
the word declares. -/
private def callbackReason (span : Span) (declared expected actual : AType)
    (state : InferState) : Option (CallbackReason × (List AType × List AType) × (List AType × List AType)) :=
  match declared, expected, actual with
  | .quotation declaredInput declaredOutput _, .quotation input output usage,
      .quotation actualInput actualOutput _ =>
      let depth (stack : AStack) := (stackValues stack).1.length
      -- The values of `whole`, bottom to top, that `declared` names.
      let named (declared whole : AStack) : List AType :=
        let values := (stackValues whole).1
        values.drop (values.length - depth declared)
      let takes := named declaredInput input
      let leaves := named declaredOutput output
      let given := ((stackValues actualInput).1, (stackValues actualOutput).1)
      some <| (·, (takes, leaves), given) <|
      let unifies (action : InferM Unit) : Bool := (action.run state).toOption.isSome
      let agree := unifyType "" span .empty (.quotation input output usage)
      if unifies (agree (.quotation actualInput actualOutput usage)) then
        .captures
      else
        if takes.length + given.2.length != leaves.length + given.1.length then .arity
        else
          let pairs := takes.reverse.zip given.1.reverse ++ leaves.reverse.zip given.2.reverse
          (if unifies (pairs.forM fun (expected, actual) =>
            unifyType "" span .empty expected actual) then
            (if given.1.length ≤ takes.length then .elsewhere
            else if (stackValues actualInput).2 == (stackValues actualOutput).2 &&
                ((given.1.zip given.2).take (given.1.length - takes.length)).all fun (taken, left) =>
                  taken.sameShown left && taken.undecided == left.undecided then .reads
            else .below) else .types)
  | _, _, _ => none

/-- The quotation at fault when a word that takes `expected` is refused on
`current`: the values that are not quotations are unified first, which fixes
the word's row, and then each quotation is tried on its own, the lowest one
first: it was written first, and may decide the types of those above it. `none` when something other than a quotation is at fault. -/
private def callbackFault (span : Span) (names : List String) (expected current : AStack) :
    InferM (Option CallbackFault) := do
  let rec split : AStack → AStack → List (AType × AType) × AStack × AStack
    | .snoc rest value, .snoc currentRest currentValue =>
        let (pairs, below) := split rest currentRest
        ((value, currentValue) :: pairs, below)
    | expected, current => ([], expected, current)
  let (pairs, expectedBelow, currentBelow) := split expected current
  let isQuotation : AType → Bool
    | .quotation .. => true
    | _ => false
  let mismatch := "firth.type.word-input-mismatch"
  unifyStack mismatch span current expectedBelow currentBelow
  for (value, currentValue) in pairs.reverse do
    if !isQuotation value then unifyType mismatch span current value currentValue
  for ((value, currentValue), position) in pairs.zipIdx.reverse do
    if isQuotation value then
      let before ← get
      match (unifyType mismatch span current value currentValue).run before with
      | .ok ((), after) => set after
      | .error _ =>
          let expected := resolveType before value
          let actual := resolveType before currentValue
          return (callbackReason span value expected actual before).map fun (reason, declared, given) =>
            { position, parameter := names[position]?, declared, given, reason }
  pure none

/-- A text with `\\`, `\"`, newline, carriage return and tab written as the
escapes `spec/surface/syntax.md` defines, so it reads as the literal it came
from. -/
private def escapeText (text : String) : String :=
  String.join (text.toList.map fun character => match character with
    | '\\' => "\\\\"
    | '"' => "\\\""
    | '\n' => "\\n"
    | '\r' => "\\r"
    | '\t' => "\\t"
    | other => other.toString)

/-- A data value as source writes it, for diagnostics. -/
partial def literalName : Firth.Interpreter.Literal → String
  | .int value => toString value
  | .bool value => if value then "true" else "false"
  | .unit => "unit"
  | .text bytes => match String.fromUTF8? ⟨bytes.toArray⟩ with
      | some text => "\"" ++ escapeText text ++ "\""
      | none => s!"a text of {bytes.length} bytes"
  | .seq _ items => "{ " ++ String.intercalate " " (items.map literalName) ++ " }"
  | .node type _ _ => s!"a value of {type}"

/-- The surface spelling of a kernel atom, for diagnostics. -/
def atomName : Atom → String
  | .lit literal => literalName literal
  | .push _ => "value"
  | .quotation _ => "[ ... ]"
  | .dup => "dup"
  | .drop => "drop"
  | .swap => "swap"
  | .pick depth => s!"pick {depth}"
  | .roll depth => s!"roll {depth}"
  | .dip => "dip"
  | .call => "call"
  | .compose => "compose"
  | .quote => "quote"
  | .ifThenElse => "if"
  | .word name => name
  | .prim key => s!"prim {key.surfaceName}"

private def allocateRows : List String → InferM (List (String × AStack))
  | [] => pure []
  | name :: rest => do
      let row ← freshRow
      let tail ← allocateRows rest
      pure ((name, row) :: tail)

/-- What `env` calls a primitive, and its type: by its key's spelling
(`seq.at[Int]`), which is how monomorphisation names one at chosen types, or by
its source name (`seq-int.at`). -/
private def primitiveOf (env : Env) (key : Firth.Interpreter.PrimKey) : Option (String × Scheme) :=
  [key.render, key.surfaceName].findSome? fun name => (env.primitive name).map (name, ·)

/-- The scheme's effect at a call: fresh rows, types and usages for the ones
it quantifies, which the values at the call then decide. -/
private def instantiate (scheme : Scheme) : InferM (Effect × Substitution) := do
  let rows ← allocateRows scheme.rowVariables
  let types ← scheme.typeVariables.mapM fun name => do pure (name, ← freshType)
  let usages ← scheme.usageParams.mapM fun name => do pure (name, ← freshUsage)
  let into : Substitution := { rows, types, usages }
  pure ({ input := into.stack scheme.input, output := into.stack scheme.output }, into)

/-- What a word refused on `current` takes, as far as its inputs that fit
say: their types are chosen from the values that are not quotations, and then
from the quotations, the lowest first, as `callbackFault` tries them. One that
does not fit is passed over, and a type variable none of them decides keeps
its name. For reports about generic words. -/
private def describedInput (span : Span) (scheme : Scheme) (into : Substitution)
    (expected current : AStack) : InferM AStack := do
  let pairs := (((stackValues expected).1.reverse).zip (stackValues current).1.reverse).reverse
  let (quotations, values) := pairs.partition (·.1 matches .quotation ..)
  for (value, currentValue) in values ++ quotations do
    let before ← get
    match (unifyType "" span current value currentValue).run before with
    | .ok ((), after) => set after
    | .error _ => pure ()
  let state ← get
  let types := into.types.map fun (name, type) => match resolveType state type with
    | .mvar .. => (name, .var name)
    | type => (name, type)
  pure (resolveStack state (({ into with types } : Substitution).stack scheme.input))

/-- The type variable that two inputs of a word refused on `current` want
different types for, where each input fits on its own. -/
private def conflictingArgument (span : Span) (callee : String) (scheme : Scheme) (into : Substitution)
    (expected current : AStack) : InferM (Option TypeArgumentFault) := do
  let start ← get
  let values := ((stackValues scheme.input).1.zip (stackValues expected).1).reverse
  let present := (stackValues (resolveStack start current)).1.reverse
  let inputs := ((values.zip present).zipIdx.map fun (((declared, value), given), index) =>
    (declared, value, given, (scheme.inputNames[index]?).getD "")).reverse
  let fits (state : InferState) (value given : AType) : Option InferState :=
    match (unifyType "" span .empty value given).run state with
    | .ok ((), after) => some after
    | .error _ => none
  let mentions (type : AType) (name : String) := type.anyVariable (· == .var name)
  let mut state := start
  let mut before : List (AType × String) := []
  for (declared, value, given, label) in inputs do
    match fits state value given with
    | some after => state := after
    | none =>
        let some alone := fits start value given | return none
        for (name, type) in into.types do
          let earlier := resolveType state type
          let later := resolveType alone type
          if mentions declared name && (fits start earlier later).isNone then
            if let some (_, first) := before.find? (mentions ·.1 name) then
              return some { callee, typeVariable := name, type := some earlier
                            reason := .conflicting first label later }
        return none
    before := before ++ [(declared, label)]
  return none

/-- Records a call of a generic word or primitive. Every `word` and `prim`
atom counts, so that a site can be found again in the program. -/
private def recordSite (callee : String) (primitive : Bool) (scheme : Scheme) (into : Substitution)
    (span : Span) : InferM Unit := modify fun state =>
  let site : Site := { index := state.atoms, callee, primitive, types := into.types, usages := into.usages, span }
  { state with atoms := state.atoms + 1
               sites := if scheme.isGeneric then site :: state.sites else state.sites }

/-- A data type as the checker writes it. -/
def dataAType : Firth.Interpreter.DataType → AType
  | .int => .int
  | .bool => .bool
  | .unit => .con "Unit" [] .many
  | .text => .text
  | .seq element => .seq (dataAType element)
  | .named name => .con name [] .many

/-- The type of a literal in a program that declares the types `decls`. -/
def literalTypeUnder (decls : Firth.Interpreter.Decls) (literal : Firth.Interpreter.Literal) :
    Option AType :=
  if literal.wellTyped decls then some (dataAType literal.dataType) else none

def defaultLiteralType : Firth.Interpreter.Literal → Option AType := literalTypeUnder []

private def algorithmicUsage : Firth.Interpreter.Usage → AUsage
  | .many => .many
  | .linear => .linear

private def literalType (env : Env) (span : Span) (current : AStack)
    (literal : Firth.Interpreter.Literal) : InferM AType :=
  match env.literal literal with
  | none => failAt "firth.type.unknown-literal" span current
  | some type => match type with
      | .con _ _ .many => pure type
      | _ => failAt "firth.linearity.literal-not-many" span current

/-- Whether an atom can leave a type larger than those it was given: a call
at the types its inputs have. -/
private def grows : Atom → Bool
  | .word _ | .prim _ | .call | .dip | .compose | .ifThenElse => true
  | _ => false

private def programAtoms : Program → List Atom
  | .empty => []
  | .cons head tail => head :: programAtoms tail

private def stripLocations : KernelProgram → Program
  | [] => .empty
  | item :: rest => .cons item.atom (stripLocations rest)

private def locateProgram (fallback : Span) (spans : List Span) (program : Program) : KernelProgram :=
  let rec go : List Span → List Atom → KernelProgram
    | _, [] => []
    | [], atom :: rest => { span := fallback, atom } :: go [] rest
    | span :: moreSpans, atom :: rest => { span, atom } :: go moreSpans rest
  go spans (programAtoms program)

/-- What a quotation runs: the operations it carries, or else its body with the
spans it carries. -/
private def quotationBody (located : LocatedKernel) (body : Program) : KernelProgram :=
  if located.children.isEmpty then locateProgram located.span located.childSpans body else located.children

/-- The operations erasure runs beneath the top value (`dipWrap`): a
quotation and the `dip` that runs it, both at the span of the source item.
No source gives a quotation and a `dip` one span. -/
private def beneathTop : KernelProgram → Option (KernelProgram × KernelProgram)
  | { atom := .quotation body, span, children, .. } :: { atom := .dip, span := dipSpan, .. } :: rest =>
      if span == dipSpan && !children.isEmpty && stripLocations children == body then
        some (children, rest)
      else none
  | _ => none

/-- The two quotations and the `if` that `program` starts with, and what
follows them. -/
private def literalBranches : KernelProgram →
    Option (LocatedKernel × LocatedKernel × LocatedKernel × KernelProgram)
  | onTrue :: onFalse :: choice :: rest => match onTrue.atom, onFalse.atom, choice.atom with
      | .quotation _, .quotation _, .ifThenElse => some (onTrue, onFalse, choice, rest)
      | _, _, _ => none
  | _ => none

/-- Where two stacks of the same depth have, in one place, two `^linear`
quotation parameters that are not the same one: whether the stacks hold the same parameters in all. -/
private def linearLeftDiffers (left right : AStack) : Option LinearLeft :=
  let (first, second) := ((stackValues left).1, (stackValues right).1)
  let apart := first.length == second.length && (first.zip second).any fun
    | (.quotation _ _ (.param one), .quotation _ _ (.param other)) => one != other
    | _ => false
  let parameters (values : List AType) := values.filterMap fun
    | .quotation _ _ (.param usage) => some usage
    | _ => none
  if !apart then none
  else if (parameters first).isPerm (parameters second) then some .orders else some .others

mutual
private partial def valueType (env : Env) (span : Span) (current : AStack)
    (value : Value) : InferM AType :=
  match value with
  | .literal literal => literalType env span current literal
  | .world _ => pure (.con "World" [] .linear)
  | .quotation body usage => do
      let effect ← inferSequence env (locateProgram span [] body) (← freshRow)
      let stored := algorithmicUsage usage
      let inferred := algorithmicUsage (programUsage body)
      if stored == inferred then pure (.quotation effect.1 effect.2 inferred)
      else failAt "firth.linearity.invalid-quotation-usage" span current

private partial def inferAtom (env : Env) (located : LocatedKernel)
    (current : AStack) : InferM AStack := do
  let span := located.span
  let diagnosticState := current
  match located.atom with
  | .lit literal => pure (push current (← literalType env span current literal))
  | .push value => pure (push current (← valueType env span current value))
  | .quotation body =>
      let input ← freshRow
      let children := quotationBody located body
      if stripLocations children != body then
        failAt "firth.elaboration.provenance-mismatch" span current
      let (_, output) ← inferSequence env children input
      pure (push current (.quotation input output (algorithmicUsage (programUsage body))))
  | .dup =>
      let (rest, value) ← pop "firth.type.stack-underflow" span diagnosticState current
      requireMany span current value
      pure (push (push rest value) value)
  | .drop =>
      let (rest, value) ← pop "firth.type.stack-underflow" span diagnosticState current
      requireMany span current value
      pure rest
  | .swap =>
      let (rest, second) ← pop "firth.type.stack-underflow" span diagnosticState current
      let (rest, first) ← pop "firth.type.stack-underflow" span diagnosticState rest
      pure (push (push rest second) first)
  | .pick depth =>
      let (rest, _) ← popMany span diagnosticState depth current
      let (_, value) ← pop "firth.type.stack-underflow" span diagnosticState rest
      requireMany span current value
      let state ← get
      pure (push (resolveStack state current) (resolveType state value))
  | .roll depth =>
      let (rest, above) ← popMany span diagnosticState depth current
      let (rest, value) ← pop "firth.type.stack-underflow" span diagnosticState rest
      let state ← get
      let restored := above.foldr (fun type stack => push stack (resolveType state type))
        (resolveStack state rest)
      pure (push restored (resolveType state value))
  | .call =>
      let (rest, quotation) ← pop "firth.type.stack-underflow" span diagnosticState current
      let input ← freshRow
      let output ← freshRow
      let usage ← freshUsage
      unifyType "firth.type.expected-quotation" span current
        (.quotation input output usage) quotation
      unifyStack "firth.type.quotation-input-mismatch" span current input rest
      let state ← get
      pure (resolveStack state output)
  | .dip =>
      let (rest, quotation) ← pop "firth.type.stack-underflow" span diagnosticState current
      let (rest, preserved) ← pop "firth.type.stack-underflow" span diagnosticState rest
      let input ← freshRow
      let output ← freshRow
      let usage ← freshUsage
      unifyType "firth.type.expected-quotation" span current
        (.quotation input output usage) quotation
      unifyStack "firth.type.quotation-input-mismatch" span current input rest
      let state ← get
      pure (push (resolveStack state output) (resolveType state preserved))
  | .compose =>
      let (rest, second) ← pop "firth.type.stack-underflow" span diagnosticState current
      let (rest, first) ← pop "firth.type.stack-underflow" span diagnosticState rest
      let input ← freshRow
      let middle ← freshRow
      let output ← freshRow
      let firstUsage ← freshUsage
      let secondUsage ← freshUsage
      unifyType "firth.type.expected-quotation" span current
        (.quotation input middle firstUsage) first
      unifyType "firth.type.quotation-compose-mismatch" span current
        (.quotation middle output secondUsage) second
      let state ← get
      pure (push (resolveStack state rest)
        (.quotation (resolveStack state input) (resolveStack state output)
          (.meet (resolveUsage state firstUsage) (resolveUsage state secondUsage))))
  | .quote =>
      let (rest, value) ← pop "firth.type.stack-underflow" span diagnosticState current
      let row ← freshRow
      pure (push rest (.quotation row (push row value) value.usage))
  | .ifThenElse =>
      let (rest, falseBranch) ← pop "firth.type.stack-underflow" span diagnosticState current
      let (rest, trueBranch) ← pop "firth.type.stack-underflow" span diagnosticState rest
      let (rest, condition) ← pop "firth.type.stack-underflow" span diagnosticState rest
      unifyType "firth.type.expected-bool" span current .bool condition
      -- Each branch runs on the stack below the condition. What each leaves
      -- is found first and compared afterwards, so a mismatch can report both.
      -- A branch that cannot run on that stack is reported with what it
      -- takes, beside what is there.
      let asItIs (error : Diagnostic) : Bool :=
        ["firth.linearity.usage-mismatch", "firth.type.type-size"].contains error.code
      let runsOn (onTrueBranch : Bool) (branch : AType) (output : AStack) : InferM Unit := do
        let before ← get
        match (unifyType "firth.type.branch-mismatch" span current
            (.quotation rest output .many) branch).run before with
        | .ok ((), after) => set after
        | .error error => match resolveType before branch with
          | .quotation input _ _ =>
              -- A linearity error or a type too large stays as it is; any other failure here (including
              -- an occurs check on the shared row) means the stacks differ.
              if asItIs error then throw error else
              throw {
                code := "firth.type.branch-mismatch"
                primary := span
                state := resolveStack before rest
                expected := some (resolveStack before input)
                actual := some (resolveStack before rest)
                branchInput := some (onTrueBranch, resolveStack before input) }
          | _ => throw error
      let onTrue ← freshRow
      let onFalse ← freshRow
      runsOn true trueBranch onTrue
      runsOn false falseBranch onFalse
      let before ← get
      match (unifyStack "firth.type.branch-mismatch" span current onTrue onFalse).run before with
      | .ok ((), after) =>
          set after
          pure (resolveStack after onTrue)
      | .error error =>
          -- As above: any other error is reported as a mismatch. Branches
          -- that leave different depths over the same row fail the occurs
          -- check, and that is a branch mismatch too.
          let (left, right) := (resolveStack before onTrue, resolveStack before onFalse)
          let apart := if error.code == "firth.linearity.usage-mismatch" then linearLeftDiffers left right else none
          if apart.isSome then throw { error with linearLeft := apart } else
          if asItIs error then throw error else
          throw {
            code := "firth.type.branch-mismatch"
            primary := span
            state := resolveStack before rest
            expected := some (resolveStack before onTrue)
            actual := some (resolveStack before onFalse)
            branchOutputs := some (resolveStack before onTrue, resolveStack before onFalse) }
  | .word name => match env.word name with
      | none => failAt "firth.name.unknown-word" span current
      | some scheme => do
          let (effect, into) ← instantiate scheme
          recordSite name false scheme into span
          let before ← get
          let given := resolveStack before current
          tryCatch (unifyWhole "firth.type.word-input-mismatch" span current effect.input current)
            fun diagnostic =>
              if diagnostic.code == "firth.type.type-size" then throw diagnostic else
              let diagnostic := if scheme.typeVariables.isEmpty then diagnostic else
                match (describedInput span scheme into effect.input given).run before with
                | .ok (input, _) => { diagnostic with expected := some input }
                | .error _ => diagnostic
              match ((callbackFault span scheme.inputNames effect.input given).run before).toOption with
              | some (some fault, _) =>
                  throw { diagnostic with code := fault.reason.code, callback := some fault }
              | _ =>
              if scheme.typeVariables.isEmpty then throw diagnostic else
              match ((conflictingArgument span name scheme into effect.input given).run before).toOption with
              | some (some fault, _) =>
                  throw { diagnostic with code := fault.reason.code, typeArgument := some fault }
              | _ => throw diagnostic
          let state ← get
          pure (resolveStack state effect.output)
  | .prim key => match primitiveOf env key with
      | none => failAt "firth.name.unknown-primitive" span current
      | some (name, scheme) => do
          let (effect, into) ← instantiate scheme
          recordSite name true scheme into span
          let before ← get
          tryCatch (unifyWhole "firth.type.primitive-input-mismatch" span current effect.input current)
            fun diagnostic =>
              if diagnostic.code == "firth.type.type-size" || scheme.typeVariables.isEmpty then throw diagnostic else
              match (describedInput span scheme into effect.input (resolveStack before current)).run before with
              | .ok (input, _) => throw { diagnostic with expected := some input }
              | .error _ => throw diagnostic
          let state ← get
          pure (resolveStack state effect.output)

private partial def inferSequence (env : Env) : KernelProgram → AStack → InferM (AStack × AStack)
  | [], input => pure (input, input)
  | item :: rest, input => do
      -- What a quotation takes is inferred from its body, so a disagreement
      -- between the branches of an `if` inside it can come out as values it is
      -- said to take, at the `if` that runs it. When such a report is made of
      -- an `if` after two quotations, the branch it is about is checked again
      -- on the stack it runs on, and an `if` inside whose own branches leave
      -- different stacks there is reported instead. In the same way a branch
      -- that hands a linear quotation to a word that may run it any number of
      -- times seems to take one it may copy or drop, and the word is reported.
      let single (item : LocatedKernel) (input : AStack) : InferM AStack := do
        let next ← tryCatch (inferAtom env item input) fun diagnostic =>
          throw (if diagnostic.subject.isSome then diagnostic
            else { diagnostic with subject := some (atomName item.atom) })
        if grows item.atom && next.hasTooLarge then
          throw { code := "firth.type.type-size", primary := item.span, state := .empty
                  subject := some (atomName item.atom) }
        pure next
      let (next, rest) ← match literalBranches (item :: rest) with
        | some (onTrue, onFalse, choice, rest) =>
            let next ← tryCatch (do single choice (← single onFalse (← single onTrue input))) fun diagnostic => do
              if diagnostic.primary != choice.span then throw diagnostic else
              let state ← get
              let below := match input with
                | .snoc below _ => below
                | other => other
              let again (branch : LocatedKernel) : Option Diagnostic :=
                let children := match branch.atom with
                  | .quotation body => quotationBody branch body
                  | _ => branch.children
                match (inferSequence env children below).run state with
                | .error inner => if inner.primary == choice.span then none else some inner
                | .ok _ => none
              throw <| Option.getD (dflt := diagnostic) <| match diagnostic.branchInput with
                | some (onTrueBranch, _) =>
                    (again (if onTrueBranch then onTrue else onFalse)).filter (·.branchOutputs.isSome)
                | none =>
                    if diagnostic.code != "firth.linearity.usage-mismatch" then none else
                    [onTrue, onFalse].findSome? fun branch =>
                      (again branch).filter (·.code == CallbackReason.captures.code)
            pure (next, rest)
        | none => match beneathTop (item :: rest) with
        | some (moved, rest) =>
            -- Checked where it runs, not as a quotation on its own first, so
            -- an error in it is reported against the values it is given.
            let (below, preserved) ← pop "firth.type.stack-underflow" item.span input input
            let (_, output) ← inferSequence env moved below
            let state ← get
            pure (push (resolveStack state output) (resolveType state preserved), rest)
        | none => pure (← single item input, rest)
      match rest with
      | [] => pure (input, next)
      | _ =>
          let (_, output) ← inferSequence env rest next
          pure (input, output)
end

private def runEffect (action : InferM Effect) : Except Diagnostic Effect := do
  let (effect, state) ← (do
    let effect ← action
    settleUsages { start := { line := 1, column := 1, offset := 0 }, stop := { line := 1, column := 1, offset := 0 } }
    pure effect).run {}
  pure { input := resolveStack state effect.input, output := resolveStack state effect.output }

def infer (env : Env) (program : KernelProgram) : Except Diagnostic Effect :=
  runEffect do
    let input ← freshRow
    let (_, output) ← inferSequence env program input
    pure { input, output }

/-- The dictionary words a program calls, in quotations too. -/
private partial def calledWordNames : Program → List String
  | .empty => []
  | .cons atom rest =>
      let here := match atom with
        | .word name => [name]
        | .quotation body => calledWordNames body
        | .push (.quotation body _) => calledWordNames body
        | _ => []
      here ++ calledWordNames rest

private def rowBelow : AStack → Option Row
  | .empty => none
  | .row row => some row
  | .snoc rest _ => rowBelow rest

private def onRow (row : AStack) : AStack → AStack
  | .empty => row
  | .row tail => .row tail
  | .snoc rest value => .snoc (onRow row rest) value

/-- `scheme` with a row below its inputs and outputs where they have none.
The row's name is not one a source can bind. -/
private def openScheme (scheme : Scheme) : Scheme :=
  let row : AStack := .row (.rigid "·closed")
  { scheme with
    rowVariables := "·closed" :: scheme.rowVariables
    input := onRow row scheme.input
    output := onRow row scheme.output }

/-- Whether a usage may be written on a type: it is made of the language's
own types. -/
private partial def usageCanBeWritten : TypeTree → Bool
  | .name name _ => reservedTypeNames.contains name
  | .app name _ args _ => reservedTypeNames.contains name && args.all fun
      | .name argument _ => isTypeVariable argument || reservedTypeNames.contains argument
      | argument => usageCanBeWritten argument
  | .quotation .. => true

/-- A declared effect that uses no row, with a row below its inputs and
outputs, as the author would write it, and the row's name. The row is the
first one the effect binds, else `ρ`, bound with `forall`. -/
def withRowText (effect : StackEffect) : Option (String × String) := do
  let row := (effect.rowBinders.head?.map (·.name)).getD "ρ"
  let binders := " ".intercalate ((if effect.rowBinders.isEmpty then [row]
    else effect.rowBinders.map (·.name)) ++ effect.typeBinders.map (·.name))
  let item : StackItem → Option String
    | .row _ _ => none
    | .value name type _ =>
        if !type.refinements.isEmpty then none else
        let usage := match type.usage with
          -- No usage is written on a type variable or a declared type.
          | .many => if usageCanBeWritten type.tree then "^many" else ""
          | .linear => "^linear"
        some ((if name.isEmpty then "" else name ++ ":") ++ type.name ++ usage)
  let input ← effect.input.mapM item
  let output ← effect.output.mapM item
  let side (items : List String) := " ".intercalate (row :: items)
  pure (s!"(forall {binders}; {side input} -- {side output})", row)

/-- What checking a program found: its effect, the generic words and
primitives it calls and the types it calls them at, in the order of the
program, and the type variables of its own that must be `many`. -/
structure Checked where
  effect : Effect
  sites : List Site := []
  needs : List Need := []

/-- Whether every part of a type is one `table` has, with arguments it
admits: what `unknownPart` asks of a type as written. -/
partial def admittedType (table : String → Option TypeInfo) : AType → Bool
  | .con name args _ => (table name).any fun info =>
      args.length == info.arity && info.admits args && args.all (admittedType table)
  | .quotation input output _ =>
      ((stackValues input).1 ++ (stackValues output).1).all (admittedType table)
  | .var _ | .mvar .. => true

/-- What is wrong with calling `callee`, whose scheme is `scheme`, at
`types`, before anything is known of its body. `none` when nothing is, or
nothing yet, since a type still has a variable of the caller's. A type may be
one of data or the world, with the usage such values have by themselves; a
quotation is refused (`dec.generic-words`), and so is the world where a
primitive is called, whose type parameter is data. -/
def argumentFault (env : Env) (callee : String) (scheme : Scheme) (types : List (String × AType))
    (primitive : Bool := false) : Option TypeArgumentFault :=
  let callee := if primitive then s!"prim {callee}" else callee
  let own := types.findSome? fun (name, type) =>
    let fault (reason : TypeArgumentReason) (type : Option AType := some type) :=
      some { callee, typeVariable := name, type, reason : TypeArgumentFault }
    match type with
    | .quotation .. => fault .quotation
    | .con name _ usage =>
        if type.isUnsolved then fault .undetermined none
        else if (primitive && name == "World") || env.typeInfo.any (!admittedType · type) then
          fault (.notData type)
        else if (usage == .many || usage == .linear) && usage != ownUsage name then fault .usage
        else none
    | .mvar .. => fault .undetermined none
    | .var _ => none
  own.orElse fun _ => env.typeInfo.bind fun table =>
    let into : Substitution := { types }
    -- The declared types with the ones chosen in place, each beside the
    -- variables it mentions.
    ((stackValues scheme.input).1 ++ (stackValues scheme.output).1).findSome? fun declared =>
      if !declared.hasVariable then none else
      (unadmitted table into declared).bind fun (part, used) => do
        let (name, type) ← types.find? fun (name, _) => part.anyVariable (· == .var name)
        some { callee, typeVariable := name, type := some type, reason := .notData used }
where
  /-- The innermost part of `declared` that is no type once the types chosen
  are in place: as declared, and as it then is. -/
  unadmitted (table : String → Option TypeInfo) (into : Substitution) (declared : AType) :
      Option (AType × AType) :=
    (parts declared).findSome? fun part =>
      if part matches .con _ (_ :: _) _ then
        let used := into.type part
        if !used.isUnsolved && !admittedType table used then some (part, used) else none
      else none
  /-- A type's parts, the innermost first. -/
  parts : AType → List AType
    | type@(.con _ args _) => partsOf args ++ [type]
    | type@(.quotation input output _) => partsIn input ++ partsIn output ++ [type]
    | type => [type]
  partsOf : List AType → List AType
    | [] => []
    | type :: rest => parts type ++ partsOf rest
  partsIn : AStack → List AType
    | .snoc rest value => partsIn rest ++ parts value
    | _ => []

/-- Whether a call of a word with this scheme at `types` has a type that is
too large, in what it takes or leaves. -/
def callTooLarge (scheme : Scheme) (types : List (String × AType)) : Bool :=
  let sizes := types.map fun (name, type) => (name, type.measure)
  let sizeOf (name : String) := (sizes.lookup name).getD (1, 0)
  types.any (fun (_, type) => type == .tooLarge || !type.fits) ||
    (scheme.input.oversized? sizeOf).isSome || (scheme.output.oversized? sizeOf).isSome

/-- The variables among a type's arguments, each with the innermost type that
has it as one: what that type holds is data, so each stands for data. -/
private partial def heldVariables : AType → List (String × AType)
  | type@(.con _ args _) => args.flatMap fun
      | .var name => [(name, type)]
      | arg => heldVariables arg
  | .quotation input output _ =>
      ((stackValues input).1 ++ (stackValues output).1).flatMap heldVariables
  | _ => []

/-- What a call of a word or primitive with this scheme at `types` needs of
the caller's own variables: a type variable that is an argument of a type,
in the scheme or in what the call chooses, stands for data, and so does every
type parameter of a primitive (`prim =`), where the variable is its own
holder. One rule serves the operations of declared types and all primitives. -/
private def heldAt (scheme : Scheme) (site : Site) : List Need :=
  let inScheme := (stackValues scheme.input).1 ++ (stackValues scheme.output).1
  let holders := inScheme.flatMap heldVariables
  site.types.flatMap fun (name, type) =>
    let own := match type with
      | .var own => ((holders.lookup name).orElse fun _ => if site.primitive then some (.var name) else none).toList.map fun holder =>
          (own, ({ types := site.types } : Substitution).type holder)
      | _ => []
    (heldVariables type ++ own).map fun (name, holder) => { typeVariable := name, span := site.span, holder := some holder }

/-- `usage` with each part nothing decides taken to be `many`. -/
private def settled : AUsage → AUsage
  | .mvar _ => .many
  | .meet left right => match settled left, settled right with
      | .many, other | other, .many => other
      | .linear, _ | _, .linear => .linear
      | left, right => .meet left right
  | usage => usage

private def checkOnce (env : Env) (scheme : Scheme) (program : KernelProgram)
    (boundary : Span) : Except Diagnostic Checked := do
  let (actual, state) ← (do
    let (_, actual) ← inferSequence env program scheme.input
    unifyWhole "firth.type.declared-effect-mismatch" boundary actual scheme.output actual
    settleUsages boundary
    pure actual).run {}
  -- What each call chose is read once the whole body is checked, since a
  -- later operation may decide it. A usage nothing decides is `many`.
  let sites := state.sites.reverse.map fun site =>
    { site with
      types := site.types.map fun (name, type) => (name, resolveType state type)
      usages := site.usages.map fun (name, usage) => (name, settled (resolveUsage state usage)) }
  let mut needs := state.needs
  for site in sites do
    let callee := if site.primitive then env.primitive site.callee else env.word site.callee
    if callee.any (callTooLarge · site.types) then
      throw { code := "firth.type.type-size", primary := site.span, state := .empty
              subject := some (atomName (if site.primitive then .prim (.ofSurface site.callee) else .word site.callee)) }
    for found in (callee.map (heldAt · site)).getD [] do
      if !needs.any (fun need => need.typeVariable == found.typeVariable && need.holder.isSome) then
        needs := needs ++ [found]
    if let some fault := callee.bind (argumentFault env site.callee · site.types site.primitive) then
      throw { code := fault.reason.code, primary := site.span, state := resolveStack state actual
              subject := some (atomName (if site.primitive then .prim (.ofSurface site.callee) else .word site.callee))
              typeArgument := some fault }
  pure {
    effect := { input := resolveStack state scheme.input, output := resolveStack state scheme.output }
    sites, needs }

/-- The word whose effect has no row and whose call `diagnostic` refuses:
checking `program` again with that word given a row, and only that word, no
longer refuses it there. `none` when no word, or more than one, does. The
effect with a row is left for the caller, which has the source, to write. -/
private def closedCallFor (env : Env) (scheme : Scheme) (program : KernelProgram)
    (boundary : Span) (diagnostic : Diagnostic) : Option ClosedCall :=
  let applies := diagnostic.code == "firth.type.word-input-mismatch" ||
    (diagnostic.code == "firth.type.branch-mismatch" && diagnostic.branchInput.isSome)
  if !applies then none else
  let closed := (calledWordNames (stripLocations program)).eraseDups.filter fun name =>
    (env.word name).any fun scheme => (rowBelow scheme.input).isNone
  let sameRefusal (again : Diagnostic) :=
    again.code == diagnostic.code && again.primary == diagnostic.primary &&
      again.branchInput.map (·.1) == diagnostic.branchInput.map (·.1)
  let fixes := closed.filter fun name =>
    let opened : Env := { env with
      word := fun other => if other == name then (env.word name).map openScheme else env.word other }
    match checkOnce opened scheme program boundary with
    | .ok _ => true
    | .error again => !sameRefusal again
  match fixes with
  | [name] => some { word := name, reported := diagnostic.primary }
  | _ => none

/-- Checks a word's kernel program against its scheme, and finds what each call
of a generic word chooses (`Checked`). -/
def checkSites (env : Env) (scheme : Scheme) (program : KernelProgram)
    (boundary : Span) : Except Diagnostic Checked :=
  (checkOnce env scheme program boundary).mapError fun diagnostic =>
    let linearQuotations := (scheme.inputNames.zip (stackValues scheme.input).1.reverse).filterMap
      fun (name, type) => match type with
        | .quotation _ _ (.param _) => some name
        | _ => none
    let shown := [some diagnostic.state, diagnostic.expected, diagnostic.actual].filterMap id
    let shownLinear := shown.any fun stack => (stackValues stack).1.any fun
      | .quotation _ _ (.param _) => true
      | _ => false
    { diagnostic with
      closedCall := closedCallFor env scheme program boundary diagnostic
      linearQuotations := if shownLinear then linearQuotations else []
      implicitRows := scheme.implicitRows }

/-- `checkSites`, for its effect alone. -/
def check (env : Env) (scheme : Scheme) (program : KernelProgram)
    (boundary : Span) : Except Diagnostic Effect :=
  (checkSites env scheme program boundary).map (·.effect)

private def stackFromItems (bound : List String)
    (items : List StackItem) : Except Diagnostic AStack :=
  let fail span := .error {
    code := "firth.type.invalid-signature"
    primary := span
    state := .empty }
  let rec values (stack : AStack) : List StackItem → Except Diagnostic AStack
    | [] => .ok stack
    | .row _ span :: _ => fail span
    | .value _ type _ :: rest =>
        values (.snoc stack (typeOfExpr type)) rest
  let rec misplacedRow : List StackItem → Option Span
    | [] => none
    | .row _ span :: _ => some span
    | _ :: rest => misplacedRow rest
  match items with
  | [] => .ok .empty
  | .row name span :: rest =>
      if bound.contains name then values (.row (.rigid name)) rest else fail span
  | _ :: rest => match misplacedRow rest with
      | some rowSpan => fail rowSpan
      | none => values .empty items

def schemeOfEffect (effect : StackEffect) : Except Diagnostic Scheme := do
  let names := effect.rowBinders.map (·.name) ++ effect.implicitRows
  if names.any (fun name => names.count name > 1) then
    .error { code := "firth.type.invalid-signature", primary := effect.span, state := .empty }
  else
    let input ← stackFromItems names effect.input
    let output ← stackFromItems names effect.output
    let inputNames := effect.input.reverse.filterMap fun
      | .value name _ _ => some name
      | .row .. => none
    let (input, usageParams) := usageGeneric effect.input input
    pure { rowVariables := names, input, output, inputNames, implicitRows := effect.implicitRows
           typeVariables := effect.typeBinders.map (·.name), usageParams }
where
  /-- The inputs with a usage parameter for each `^linear` quotation, and
  those parameters, bottom to top. Each is named by its input, with its
  position, which tells two inputs of one name apart. -/
  usageGeneric (items : List StackItem) (input : AStack) : AStack × List String :=
    let names := items.zipIdx.map fun
      | (.value name _ _, index) => s!"{name}#{index}"
      | (.row name _, _) => name
    let rec go : List String → AStack → AStack × List String
      | name :: names, .snoc rest value =>
          let (rest, params) := go names rest
          match value with
          | .quotation takes leaves .linear =>
              (.snoc rest (.quotation takes leaves (.param name)), params ++ [name])
          | _ => (.snoc rest value, params)
      | _, stack => (stack, [])
    go names.reverse input

/-- The types a source stack effect may declare (`dec.source-type-names`),
by the names of their constructors: `Int`, `Bool`, `Unit` and `Text`, which
literals give, `Seq` of a type of data, and `World`, which the I/O
primitives take and give back. For display; `sourceTypeTable`
is what the checker reads. The agent's `sourceTypes` is the same list,
and its tests check that this list, the table and the primitives' types agree
with it. -/
def sourceTypeNames : List String :=
  ["Int", "Bool", "Unit", "Text", "Seq", "World"]

/-- The type constructors a source stack effect may write, which give
exactly the types `sourceTypeNames` lists: `Int`, `Bool`, `Unit`, `Text` and
`World`, which take no arguments, and `Seq`, which takes one, any type of
data (`dec.generic-sequences`). A type variable there stands for data too
(`heldAt`). -/
def sourceTypeTable : String → Option TypeInfo
  | "Int" | "Bool" | "Unit" | "Text" | "World" => some { arity := 0 }
  | "Seq" => some {
      arity := 1
      admits := fun
        | [.con "World" _ _] | [.quotation ..] => false
        | _ => true }
  | _ => none

/-- The first part of `tree` that `table` does not know, and why. A part is
checked before its arguments, so `Seq Foo` is refused as a whole, since `Seq`
does not take `Foo`. `none` when every part is known. -/
partial def unknownPart (table : String → Option TypeInfo) (tree : TypeTree) :
    Option (TypeTree × UnknownReason) :=
  let applied (head : String) (args : List TypeTree) :=
    match table head with
    | none => some (tree, .unknownName)
    | some info =>
        if args.length != info.arity then
          some (tree, if args.isEmpty && head == "Seq" then .bareSeq else .wrongArity info.arity)
        else if !info.admits (args.map (typeOfTree · .many)) then some (tree, .notAdmitted)
        else args.findSome? (unknownPart table)
  match tree with
  | .name head _ => if isTypeVariable head then none else applied head []
  | .app head _ args _ => applied head args
  | .quotation input output _ => (input ++ output).findSome? fun
      | .row .. => none
      | .value _ type _ _ => unknownPart table type

/-- The first type variable in `effect` that its `forall` does not bind, or,
failing that, the first it binds that no input mentions, so that no call could
say what it is. -/
def badVariable (effect : StackEffect) : Option Diagnostic :=
  let bound := effect.typeBinders.map (·.name)
  let written (items : List StackItem) := items.flatMap fun
    | .value _ type _ => type.tree.typeVariables
    | .row .. => []
  let report (code : String) (name : String) (primary : Span) : Diagnostic :=
    { code, primary, state := .empty, subject := some name }
  let unbound := (written (effect.input ++ effect.output)).find? (!bound.contains ·.1)
  let inputs := (written effect.input).map (·.1)
  (unbound.map fun (name, span) => report "firth.type.unbound-type-variable" name span).orElse fun _ =>
    (effect.typeBinders.find? (!inputs.contains ·.name)).map fun binder =>
      report "firth.type.undetermined-type-variable" binder.name binder.span

/-- The first declared type in `effect` that `env` does not know, as a
`firth.type.unknown-type` diagnostic at the part of it that is not known,
written as the source writes it as the subject. When that part is the whole
type, the report covers the usage and refinement written after it too. A type
variable the effect does not bind, or no input decides, comes first
(`badVariable`). -/
def unknownType (env : Env) (effect : StackEffect) : Option Diagnostic :=
  (badVariable effect).orElse fun _ =>
  match env.typeInfo with
  | none => none
  | some table => (effect.input ++ effect.output).findSome? fun item =>
      match item with
      | .value name type _ => match unknownPart table type.tree with
          | some (part, reason) => some {
              code := "firth.type.unknown-type"
              primary := if part == type.tree then type.span else part.span
              state := .empty
              subject := some part.render
              unknownReason := some reason }
          | none => (AStack.oversized? (.snoc .empty (typeOfTree type.tree .many))).map fun _ => {
              code := "firth.type.type-size", primary := type.span, state := .empty
              typePlace := some name }
      | .row _ _ => none

/-- `schemeOfEffect`, once every type the effect declares is one `env`
knows. -/
def schemeIn (env : Env) (effect : StackEffect) : Except Diagnostic Scheme :=
  match unknownType env effect with
  | some diagnostic => .error diagnostic
  | none => schemeOfEffect effect

private def usageCeiling : AUsage → Nat
  | .many | .linear | .typeVar _ | .param _ => 0
  | .mvar id => id + 1
  | .meet left right => max (usageCeiling left) (usageCeiling right)

private def maxCeilings (left right : Nat × Nat × Nat) : Nat × Nat × Nat :=
  (max left.1 right.1, max left.2.1 right.2.1, max left.2.2 right.2.2)

mutual
  /-- One more than the highest row, type and usage variable in a type. -/
  private partial def typeCeilings : AType → Nat × Nat × Nat
    | .con _ args usage => args.foldl (fun found arg => maxCeilings found (typeCeilings arg))
        (0, 0, usageCeiling usage)
    | .mvar id usage => (0, id + 1, usageCeiling usage)
    | .var _ => (0, 0, 0)
    | .quotation input output usage =>
        maxCeilings (maxCeilings (stackCeilings input) (stackCeilings output))
          (0, 0, usageCeiling usage)

  private partial def stackCeilings : AStack → Nat × Nat × Nat
    | .empty | .row (.rigid _) => (0, 0, 0)
    | .row (.mvar id) => (id + 1, 0, 0)
    | .snoc rest value => maxCeilings (stackCeilings rest) (typeCeilings value)
end

def typedHole (env : Env) (input : AStack) (programPrefix : KernelProgram)
    (span : Span) : Except Diagnostic TypedHole := do
  let (hole, state) ← (do
    let (_, output) ← inferSequence env programPrefix input
    pure output).run (freshStateFor input)
  pure { span, state := resolveStack state hole }

where
  freshStateFor (input : AStack) : InferState :=
    let ceilings := stackCeilings input
    { nextRow := ceilings.1, nextType := ceilings.2.1, nextUsage := ceilings.2.2 }

private def collectSchemes (gamma : Env) (definitions : List Definition) :
    Except Diagnostic (List (String × Scheme)) :=
  let rec go (seen : List (String × Scheme)) : List Definition →
      Except Diagnostic (List (String × Scheme))
    | [] => .ok seen.reverse
    | definition :: rest =>
        if seen.any (fun entry => entry.1 == definition.name) then
          .error { code := "firth.name.duplicate-word", primary := definition.span, state := .empty }
        else do
          let scheme ← schemeIn gamma definition.declared
          go ((definition.name, scheme) :: seen) rest
  go [] definitions

def checkDictionary (gamma : Env) (definitions : List Definition) :
    Except Diagnostic (List CheckedDefinition) := do
  let schemes ← collectSchemes gamma definitions
  let env : Env := {
    literal := gamma.literal
    word := fun name =>
      match schemes.find? (fun entry => entry.1 == name) with
      | some entry => some entry.2
      | none => gamma.word name
    primitive := gamma.primitive
    typeInfo := gamma.typeInfo }
  let rec checkAll : List Definition → Except Diagnostic (List CheckedDefinition)
    | [] => .ok []
    | definition :: rest => do
        let scheme := (schemes.find? (fun entry => entry.1 == definition.name)).map (·.2)
        match scheme with
        | none => .error { code := "firth.name.unknown-word", primary := definition.span, state := .empty }
        | some declared =>
            let _ ← (check env declared definition.program definition.declared.span).mapError
              fun diagnostic => { diagnostic with word := some definition.name }
            let tail ← checkAll rest
            pure ({ name := definition.name, effect := declared } :: tail)
  checkAll definitions

end Firth.Elaborator.StackEffect
