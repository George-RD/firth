import elaborator.Firth.Parser
import Firth.Primitives

namespace Firth.Elaborator

open Firth.Interpreter

structure LocatedKernel where
  span : Span
  atom : Atom
  childSpans : List Span := []
  children : List LocatedKernel := []
  deriving Repr, BEq

abbrev KernelProgram := List LocatedKernel

structure Signature where
  input : List Usage := []
  output : List Usage := []
  /-- Whether the effect keeps the rest of the stack, as `ρ ... -- ρ ...`
  does. One that does not, like `ρ -- ρ2`, can leave a stack of any depth,
  so its input and output counts do not give the depth it leaves. -/
  rowPreserving : Bool := true
  /-- Whether the effect's input has no row, as `( a b -- r )`: the word
  then takes the whole stack, so no unused local may lie below its inputs. -/
  closed : Bool := false
  deriving Repr, BEq

structure EffectEnv where
  word : String → Option Signature := fun _ => none
  primitive : String → Option Signature := fun _ => none

/-- Where erasure lost track of the stack: the higher-order atom that ran a
quotation of unknown stack effect. -/
structure LostTrack where
  atom : String
  span : Span
  deriving Repr, BEq

/-- The first operation in a branch that takes a value the branch did not
push itself. Values are named by the source that pushed them, such as `xs`,
`0` or "the result of `prim +`". Diagnostics only. -/
structure BranchReach where
  /-- The operation, as written: `check-pair`, `prim seq-int.push`, `swap`. -/
  operation : String
  /-- What it takes, bottom to top: a word's declared inputs (`xs:Seq Int`),
  a primitive's input types, or nothing for a stack atom. -/
  inputs : List String := []
  /-- The types it declares for what it takes, bottom to top, when it
  declares them: a word's or a primitive's. Empty for a stack atom, which
  takes values of any type. -/
  types : List String := []
  count : Nat
  /-- The branch's own values it found, bottom to top. -/
  own : List String := []
  /-- Their types, where the walk knows them: a literal's, a local's or
  input's declared type, a word's or primitive's declared output type. -/
  ownTypes : List (Option String) := []
  /-- The values from below the `if` it takes, bottom to top. -/
  below : List String := []
  /-- How many more it takes that are not there at all. -/
  missing : Nat := 0
  /-- Whether the word's inputs were bound by a `locals` block, so nothing of
  them is left on the stack. -/
  inLocals : Bool := false
  /-- Whether the operation is inside a quotation within the branch, such as
  a branch of an inner `if`, rather than in the branch itself. -/
  nested : Bool := false
  /-- For a nested operation, the quotation it is in, as a report says it:
  "the true branch of the `if` at line 72, column 39". -/
  within : Option String := none
  /-- Where the operation is, for a word or primitive. -/
  span : Option Span := none
  /-- For each of the branch's own values it takes, bottom to top, the byte
  range of the source that pushed it and nothing else, where there is one. -/
  ownOrigins : List (Option (Nat × Nat)) := []
  /-- The locals in scope there, innermost first, with their types where
  known. -/
  scope : List (String × Option String) := []
  /-- For each of the branch's own values it takes, bottom to top, the local
  it stands for, where there is one: the local that pushed it, or the one
  local of its type an operation computed it from. -/
  ownSources : List (Option String) := []
  deriving Repr, BEq

/-- The operation that pushed a value, where the walk knows it: the
operation as written, where it is, the locals it was handed (bottom to top,
with their types where known), and the type of the value. Diagnostics only. -/
structure Made where
  operation : String
  span : Span
  locals : List (String × Option String) := []
  type : Option String := none
  deriving Repr, BEq

/-- What one branch of an `if` does, value by value. Diagnostics only. -/
structure BranchAccount where
  /-- The first operation that takes a value that is not there, or failing
  that the first that takes a value from below the `if`. -/
  reach : Option BranchReach := none
  /-- The values from below the `if` the branch takes, in the order it takes
  them, and how many more it takes that are not there at all. -/
  took : List String := []
  missing : Nat := 0
  /-- The values the branch leaves above what it took, bottom to top. -/
  leaves : List String := []
  /-- For each of `leaves`, the operation that pushed it, where known. -/
  made : List (Option Made) := []
  /-- For each of `leaves`, the local it is a new value of: the one local of
  its type an operation computed it from, or the local both paths of an
  `if` that pushed it stand for. `none` for a local pushed as it is. -/
  stands : List (Option String) := []
  /-- For each of `leaves`, the byte range of the source that pushed it and
  nothing else, where there is one. -/
  origins : List (Option (Nat × Nat)) := []
  /-- For each of `leaves`, the operation it is one of the results of. -/
  resultOf : List (Option Made) := []
  deriving Repr, BEq

/-- Which mistake a `BranchEdit` mends. `stale`: a branch leaves values
more than the other because each is a new value of a local, computed from it
by an operation or chosen by an `if`, and a later call was handed those
locals again, as in `result prim seq-int.push xs idx result rev-iter`; the
edit binds the new values to the locals' names (`names`) for the call.
`values` names the values left behind, bottom to top. `missing`: an operation in a branch
takes more values than the branch pushed, and the ones it lacks are inputs
named like locals in scope, as in `candidate 1 prim + n collect-primes` for
`collect-primes ( result:Seq Int candidate:Int n:Int -- ... )`; the edit
writes those locals where the inputs go, and `reordered` when it also puts
the values the branch pushed in the order of the inputs they stand for.
Diagnostics only. -/
inductive BranchFix where
  | stale (names values : List String) (call : String)
  | missing (names : List String) (reordered : Bool)
  deriving Repr, BEq

/-- An edit for a refused `if`: the source from `start` to `stop`,
`written`, becomes `replacement`. `after` is where the word's next error is
once the edit is made, as a line and column of the edited source, or `none`
when the word then checks. Diagnostics only. -/
structure BranchEdit where
  fix : BranchFix
  start : Nat
  stop : Nat
  /-- The line `start` is on. -/
  line : Nat
  /-- The column `start` is at, counting from 1, when `written` is found
  more than once on the lines the edit spans, so the line alone does not
  say which to replace. -/
  column : Option Nat := none
  written : String
  replacement : String
  after : Option (Nat × Nat) := none
  /-- The words whose declared effects checking the edit read. -/
  consulted : List String := []
  deriving Repr, BEq

/-- Both branches of an `if`, and the start of its true branch as written, so
a message can say which `if` it means without a location. Diagnostics only. -/
structure IfAccount where
  trueSource : String
  onTrue : BranchAccount
  onFalse : BranchAccount
  /-- An edit that mends the branch the account reports, checked by the
  pipeline. -/
  edit : Option BranchEdit := none
  deriving Repr, BEq

/-- An edit that pushes an operation's values in the order it takes them:
the source from `start` to `stop` (byte offsets) replaced by `replacement`,
the pieces of source that pushed each value, reordered. `after` is where the
word's next error is once the edit is made, as a line and column of the edited
source, or `none` when the word then checks. Diagnostics only. -/
structure CallEdit where
  start : Nat
  stop : Nat
  /-- The line `start` is on, and its column when `written` is found more
  than once on the lines the edit spans, as for `BranchEdit`. -/
  line : Nat
  column : Option Nat := none
  written : String
  replacement : String
  after : Option (Nat × Nat) := none
  /-- The words whose declared effects checking the edit read. -/
  consulted : List String := []
  /-- For an operation handed fewer values than it takes, the locals the
  edit writes for the inputs missing, bottom to top; empty when the edit
  moves values written after the operation instead. -/
  pushedLocals : List String := []
  /-- Those of `pushedLocals` written just after the operation that the edit
  moves into place, rather than writing them again. -/
  movedLocals : List String := []
  /-- How far checking the edited word got: the stage that refused it
  (`PipelineDiagnostic.stage`) and where in the source as written, as a byte
  offset (the end of the text replaced when that is inside the edit), or
  `none` when it then checks. -/
  reached : Option (Nat × Nat) := none
  /-- For an operation handed one value more than it takes, the local or
  literal the edit removes, as written, and where it starts, as a line and
  column: the one value written before the operation whose removal alone
  lets the word check. -/
  removed : Option (String × Nat × Nat) := none
  deriving Repr, BEq

/-- For a word whose stack effect has no row and whose body runs short of
values where no unused local could have been meant: how many inputs the
effect declares, and how many the body takes. `takes` is found by checking
the word again with more inputs declared below its own, adding as many as the
body ran short each time, until the body no longer runs short (`exact`) or
the word is refused for another reason first, when the body takes at least
`takes`. Diagnostics only. -/
structure DeclaredInputs where
  declared : Nat
  takes : Nat
  exact : Bool
  deriving Repr, BEq

/-- The values an operation the checker refused was handed, named by the
source that pushed them, as `BranchReach` names them. Diagnostics only. -/
structure CallAccount where
  /-- The operation, as written: `sum-loop`, `prim seq-int.at`. -/
  operation : String
  /-- Where it is in the source. -/
  span : Span
  /-- What it takes, bottom to top: a word's declared inputs (`xs:Seq Int`)
  or a primitive's input types. -/
  inputs : List String := []
  /-- The values it gets, bottom to top. -/
  values : List String := []
  /-- Their types, where the walk knows them. -/
  types : List (Option String) := []
  /-- How many of the values it takes are not on the stack as the body is
  written: `values` is then empty, and `present` names the ones that are,
  bottom to top, with their types in `types`. -/
  missing : Nat := 0
  present : List String := []
  /-- The locals in scope where it is written. -/
  locals : List String := []
  /-- Their types, where the walk knows them. -/
  localTypes : List (String × String) := []
  /-- The byte ranges of source that pushed each value, bottom to top, when
  each value was pushed by its own piece of source, one after another, just
  before the operation. -/
  pieces : Option (List (Nat × Nat)) := none
  /-- When some values are missing: the byte ranges of source that pushed
  the ones present, bottom to top, when each was pushed by its own piece of
  source, one after another in that order, just before the operation. -/
  presentPieces : Option (List (Nat × Nat)) := none
  /-- When some values are missing: the local each value present stands
  for, where it stands for one (`Account.source`). -/
  presentSources : List (Option String) := []
  /-- An edit that pushes the values in the order the operation takes them,
  checked by the pipeline. -/
  edit : Option CallEdit := none
  /-- When the values were pushed one after another but their types and
  names do not say which input each is for: for each input, bottom to top,
  the source that pushed the value for it where that is certain, and
  otherwise the sources that could have pushed it. Diagnostics only. -/
  assignment : List (String × List String) := []
  /-- When the inputs missing can only have been meant to come from the
  word's caller (`DeclaredInputs`). Filled by the agent's diagnostics. -/
  declaredInputs : Option DeclaredInputs := none
  deriving Repr, BEq

/-- For a depth-mismatched `if`: what the condition and the values its
branches take below it are looked for in place of. `reached` names the unused
locals among them: a block's unused locals are names, not values on the stack.
`missing` counts those that lie below everything the word was given or pushed,
in the caller's part of the stack or past the start of a quotation's inputs. -/
structure BranchLocals where
  reached : List String := []
  missing : Nat := 0
  deriving Repr, BEq

/-- What a `locals` block that names more values than the body can see, or
an operation handed fewer values than it takes, was short of: the names the
block binds (none for an operation), how many values it needed, how many the
body could see for them, and how many unused locals are on the stack (a
block's unused locals are names, not values the body can see; an operation's
are those below the ones set aside on top for it). `tracked` is
false once a quotation of unknown stack effect has run, when the stack as
tracked may not be the real one. `inBlock` is true where an operation is
inside a `locals` block, so a local may have been meant. Diagnostics only. -/
structure Shortfall where
  names : List String
  needed : Nat
  present : Nat
  hidden : Nat
  tracked : Bool
  inBlock : Bool := false
  /-- How an operation is written (`swap`, `prim +`); empty for a block. -/
  operation : String := ""
  /-- Filled by the agent's diagnostics (`DeclaredInputs`). -/
  inputs : Option DeclaredInputs := none
  deriving Repr, BEq

inductive ErasureError where
  | duplicateLocal (name : String) (span : Span)
  | unboundLocal (name : String) (span : Span)
  | unsupportedCapture (name : String) (span : Span)
  /-- No value where one is needed. `short` is filled where a `locals` block
  names more values than the body can see. -/
  | missingStackValue (span : Span) (short : Option Shortfall)
  /-- A linear local used again at `span`; `first` is its use before, when
  there was one. -/
  | linearCopy (name : String) (span : Span) (first : Option Span)
  | linearUnused (name : String) (span : Span)
  | unresolvedEffect (name : String) (span : Span)
  /-- `account` is filled by the pipeline where the operation, as the body is
  written, is handed fewer values than it takes (`CallAccount.missing`).
  `short` is filled where a kernel atom, word or primitive is handed fewer
  values than it takes and each value missing is one it could have been
  given by the word's caller: for `call`, `dip` and `if`, only once the
  quotations they run are on the stack with known effects. -/
  | effectUnderflow (name : String) (span : Span) (account : Option CallAccount := none)
      (short : Option Shortfall := none)
  | usageMismatch (name : String) (span : Span)
  | unsupportedLiteral (span : Span)
  | unsupportedAtom (name : String) (span : Span)
  /-- A local is used after `call`, `dip` or `if` ran a quotation whose stack
  effect is not known here, so where the local sits can't be determined. -/
  | untrackedStack (name : String) (span : Span) (lost : Option LostTrack)
  /-- An `if` whose two branches have known effects (values consumed, values
  produced) that change the stack depth by different amounts. Both branches
  run on the same stack and must leave the same one, so the program is
  ill-typed wherever the `if` sits. -/
  | branchShape (span : Span) (onTrue onFalse : Nat × Nat) (locals : BranchLocals := {})
      (account : Option IfAccount := none)
  /-- An operation would take a local that is not yet used, and it could not
  be moved out of the way. A block's locals are off the stack for its body. -/
  | hiddenLocal (name : String) (span : Span)
  deriving Repr, BEq

structure LintWarning where
  code : String
  span : Span
  deriving Repr, BEq

structure ErasureResult where
  program : KernelProgram
  warnings : List LintWarning := []
  deriving Repr, BEq

structure Slot where
  id : Nat
  name : String
  usage : Usage
  origin : Span
  restoredId : Option Nat := none
  family : Nat := 0
  available : Bool := true
  expanded : Bool := false
  /-- The stack effect of the quotation the local holds, when known, so that
  running a selected copy keeps the tracked stack exact. -/
  effect : Option (Nat × Nat) := none
  /-- Whether `effect` is the depth change the quotation really makes: see
  `StackEntry.exact`. -/
  exact : Bool := false
  /-- Where erasing the quotation the local holds lost track of the stack: see
  `StackEntry.lost`. Kept so that running the local blames that atom. -/
  lost : Option LostTrack := none
  deriving Repr, BEq

structure StackEntry where
  slot : Option Slot := none
  usage : Usage
  /-- For a quotation built in this body: how many values it consumes and
  produces, as inferred when it was erased. -/
  effect : Option (Nat × Nat) := none
  /-- Whether `effect` is the depth change the quotation really makes: its
  body runs only signatures that keep the rest of the stack. `effect` alone
  may count a word typed `ρ -- ρ2` as taking and leaving nothing. -/
  exact : Bool := false
  /-- For a quotation built in this body whose effect is unknown because
  erasing its body lost track of the stack: where that happened. -/
  lost : Option LostTrack := none
  /-- Whether this entry stands for the row of a word's stack effect: the
  caller's values below the word's declared inputs, which the body does not
  know. Diagnostics only. -/
  row : Bool := false
  deriving Repr, BEq

structure State where
  stack : List StackEntry
  nextId : Nat := 0
  /-- Set once a quotation of unknown stack effect has run: from then on the
  tracked stack may not match the real one, so no local may be located. -/
  untracked : Bool := false
  /-- The atom that set `untracked`, for the diagnostic. -/
  lostAt : Option LostTrack := none
  /-- Set once a signature that does not keep the rest of the stack has run,
  directly or inside a quotation: from then on a quotation built here has no
  exact effect. -/
  inexact : Bool := false
  deriving Repr, BEq

/-- The stack entry of a local: it carries what is known about the quotation
the local holds (effect, exactness and where it lost track). -/
def slotEntry (slot : Slot) : StackEntry :=
  { slot := some slot, usage := slot.usage, effect := slot.effect, exact := slot.exact,
    lost := slot.lost }

private def located (span : Span) (atom : Atom) : LocatedKernel := { span, atom }

private def emptySpan : Span :=
  { start := { offset := 0, line := 1, column := 1 }, stop := { offset := 0, line := 1, column := 1 } }

private instance : Inhabited ErasureError := ⟨.missingStackValue emptySpan none⟩

private def toProgram : KernelProgram → Program
  | [] => .empty
  | x :: xs => .cons x.atom (toProgram xs)

private def locatedQuotation (span : Span) (program : KernelProgram) : LocatedKernel :=
  { span, atom := .quotation (toProgram program), childSpans := program.map (·.span), children := program }

private def atomList (atom : Atom) (span : Span) : KernelProgram := [located span atom]

private def structural : Atom → Bool
  | .dup | .drop | .swap | .pick _ | .roll _ | .dip => true
  | _ => false

private def longestStructuralRun (program : KernelProgram) : Nat :=
  let rec go (items : KernelProgram) (run best : Nat) : Nat :=
    match items with
    | [] => max run best
    | item :: rest => if structural item.atom then go rest (run + 1) best else go rest 0 (max run best)
  go program 0 0

private def duplicateName : List LocatedName → Option LocatedName
  | [] => none
  | x :: xs => match xs.find? (fun y => y.name == x.name) with
    | some duplicate => some duplicate
    | none => duplicateName xs

/-- The slot named `name` of the innermost block that binds it. Blocks name
values where they sit, so an inner block's locals can lie below an outer
block's; scope, not stack position, decides. Families are numbered as blocks
are entered, so the innermost block has the largest. -/
private def firstNamedSlot (name : String) : List StackEntry → Option Slot
  | [] => none
  | x :: xs =>
    let deeper := firstNamedSlot name xs
    match x.slot with
    | some slot =>
        if slot.name == name then match deeper with
          | some other => if other.family > slot.family then some other else some slot
          | none => some slot
        else deeper
    | none => deeper

private def availableFamily (name : String) (family : Nat) : List StackEntry → Option Slot
  | [] => none
  | x :: xs => match x.slot with
    | some slot => if slot.name == name && slot.family == family && slot.available then some slot
      else availableFamily name family xs
    | none => availableFamily name family xs

private def findSlotFrom (name : String) (span : Span) (stack : List StackEntry) : Except ErasureError Slot :=
  match firstNamedSlot name stack with
  | none => .error (.unboundLocal name span)
  | some first => match availableFamily name first.family stack with
    | some slot => .ok slot
    | none => if first.usage == .linear then .error (.linearUnused name span)
      else .error (.unboundLocal name span)

private def findSlot (name : String) (span : Span) (stack : List StackEntry) : Except ErasureError Slot :=
  findSlotFrom name span stack

private def markUnavailable (id : Nat) : List StackEntry → List StackEntry
  | [] => []
  | x :: xs => match x.slot with
    | some slot => if slot.id == id then { x with slot := some { slot with available := false } } :: xs
                   else x :: markUnavailable id xs
    | none => x :: markUnavailable id xs

private def markExpanded (id : Nat) : List StackEntry → List StackEntry
  | [] => []
  | x :: xs => match x.slot with
    | some slot => if slot.id == id then { x with slot := some { slot with expanded := true } } :: xs
                   else x :: markExpanded id xs
    | none => x :: markExpanded id xs

private def isFocusTarget (id : Nat) (entry : StackEntry) : Bool :=
  match entry.slot with
  | some slot => slot.id == id
  | none => false

/-! Higher-order atoms move the tracked stack by the effect of the quotation
they run. A quotation whose effect is unknown (it came from the input or a
word) leaves the tracked stack as it was; the type checker still decides. -/

/-- Runs a quotation of known effect on `stack`. Fails, rather than
truncating, when the stack holds fewer values than the effect consumes: the
caller then retries a quotation body with more seed values, so the effect it
records is the body's true depth. -/
private def applyEffect (effect : Nat × Nat) (stack : List StackEntry) :
    Option (List StackEntry) :=
  if stack.length < effect.1 then none
  else some (List.replicate effect.2 { usage := .many } ++ stack.drop effect.1)

/-- Both branches run on the same stack, so they must change its depth by the
same amount; the deeper of the two inputs is consumed. -/
private def branchEffect : Option (Nat × Nat) → Option (Nat × Nat) → Option (Nat × Nat)
  | some (i, o), some (i', o') =>
      if o + i' = o' + i then some (max i i', max i i' + o - i) else none
  | _, _ => none

/-- The tracked stack after a higher-order atom, and whether it is still
exact. A quotation of unknown effect leaves the stack as it was and marks it
inexact; a stack too short for the atom, or for the effect it runs, is an
error. -/
private def runKnown (effect : Option (Nat × Nat)) (stack whole : List StackEntry)
    (wrap : List StackEntry → List StackEntry) : Option (List StackEntry × Bool) :=
  match effect with
  | some effect => (applyEffect effect stack).map (fun next => (wrap next, true))
  | none => some (whole, false)

private def callMove : List StackEntry → Option (List StackEntry × Bool)
  | quotation :: rest => runKnown quotation.effect rest (quotation :: rest) id
  | [] => none

private def dipMove : List StackEntry → Option (List StackEntry × Bool)
  | quotation :: preserved :: rest =>
      runKnown quotation.effect rest (quotation :: preserved :: rest) (preserved :: ·)
  | _ => none

/-- The branch effects of an `if` whose branches are both exactly known and
change the stack depth by different amounts. -/
private def ifMismatch : List StackEntry → Option ((Nat × Nat) × (Nat × Nat))
  | { effect := some falseEffect, exact := true, .. }
      :: { effect := some trueEffect, exact := true, .. } :: _ :: _ =>
      if (branchEffect (some trueEffect) (some falseEffect)).isNone then
        some (trueEffect, falseEffect)
      else none
  | _ => none

/-- Where the quotations `atom` runs lost track of the stack inside their own
bodies, if they did. -/
private def runLost : String → List StackEntry → Option LostTrack
  | "call", quotation :: _ | "dip", quotation :: _ => quotation.lost
  | "if", falseBranch :: trueBranch :: _ => falseBranch.lost <|> trueBranch.lost
  | _, _ => none

/-- Whether a quotation `atom` runs has no exact effect. -/
private def runInexact : String → List StackEntry → Bool
  | "call", quotation :: _ | "dip", quotation :: _ => !quotation.exact
  | "if", falseBranch :: trueBranch :: _ => !falseBranch.exact || !trueBranch.exact
  | _, _ => false

/-- `lostAt` after an atom: kept once the stack is untracked, and otherwise
recorded when this atom loses track. When the quotation it runs lost track
inside its own body, that inner place is the one recorded, so the message
names the atom whose quotation really has the unknown effect. -/
private def lostAfter (state : State) (exact : Bool) (atom : String) (span : Span) :
    Option LostTrack :=
  if state.untracked || exact then state.lostAt else
    (runLost atom state.stack).orElse fun _ => some { atom, span }

/-- What an `if` with branch effects `onTrue` and `onFalse` reaches for on
`stack`, as `BranchLocals` describes. -/
private def branchLocals (stack : List StackEntry) (onTrue onFalse : Nat × Nat) : BranchLocals :=
  let rec walk (needed : Nat) : List StackEntry → BranchLocals
    | [] => { missing := needed }
    | entry :: rest =>
        if needed == 0 then {}
        else if entry.row then { missing := needed }
        else match entry.slot with
          | some slot =>
              if slot.available then
                let below := walk needed rest
                { below with reached := slot.name :: below.reached }
              else walk (needed - 1) rest
          | none => walk (needed - 1) rest
  walk (1 + max onTrue.1 onFalse.1) (stack.drop 2)

private def ifMove : List StackEntry → Option (List StackEntry × Bool)
  | falseBranch :: trueBranch :: condition :: rest =>
      runKnown (branchEffect trueBranch.effect falseBranch.effect) rest
        (falseBranch :: trueBranch :: condition :: rest) id
  | _ => none

/-- The effect a quotation body records, unless running it lost track of the stack. -/
private def bodyEffect (seedCount : Nat) (final : State) : Option (Nat × Nat) :=
  if final.untracked then none else some (seedCount, final.stack.length)

/-- Where a quotation body lost track of the stack, if it did. -/
private def bodyLost (final : State) : Option LostTrack :=
  if final.untracked then final.lostAt else none

private def composeEffect : Option (Nat × Nat) → Option (Nat × Nat) → Option (Nat × Nat)
  | some (i₁, o₁), some (i₂, o₂) => some (i₁ + (i₂ - o₁), o₂ + (o₁ - i₂))
  | _, _ => none

private def composeMove : List StackEntry → Option (List StackEntry × Bool)
  | second :: first :: rest =>
      some ({ usage := .many, effect := composeEffect first.effect second.effect,
              exact := first.exact && second.exact,
              lost := first.lost <|> second.lost } :: rest, true)
  | _ => none

/-- The nearest value marked `id` sits `depth` places below the top; moving it
there keeps the other values in order. -/
inductive FocusRel (id : Nat) :
    List StackEntry → Nat → List StackEntry → Prop where
  | top {target : StackEntry} {rest : List StackEntry}
      (targeted : isFocusTarget id target = true) :
      FocusRel id (target :: rest) 0 (target :: rest)
  | deeper {guard focusedTarget : StackEntry} {rest after : List StackEntry} {depth : Nat}
      (guarded : isFocusTarget id guard = false)
      (innerFocus : FocusRel id rest depth (focusedTarget :: after)) :
      FocusRel id (guard :: rest) (depth + 1) (focusedTarget :: guard :: after)

/-- Brings the value `depth` places down to the top in one step: nothing,
`swap`, or `roll depth`, so a use costs the same however deep the local is. -/
def focusProgram (span : Span) : Nat → KernelProgram
  | 0 => []
  | 1 => atomList .swap span
  | depth => atomList (.roll depth) span

/-- Copies the value `depth` places down to the top in one step. -/
def pickProgram (span : Span) : Nat → KernelProgram
  | 0 => atomList .dup span
  | depth => atomList (.pick depth) span

private theorem FocusRel.focused_ne_nil {id : Nat}
    {stack : List StackEntry} {depth : Nat} {focused : List StackEntry}
    (relation : FocusRel id stack depth focused) : focused ≠ [] := by
  cases relation with
  | top | deeper =>
      intro impossible
      cases impossible

private structure FocusRun (id : Nat) (stack : List StackEntry) where
  depth : Nat
  focused : List StackEntry
  evidence : FocusRel id stack depth focused

private def focusAtomsWithProof (id : Nat) (span : Span) :
    (stack : List StackEntry) → Except ErasureError (FocusRun id stack)
  | [] => .error (.missingStackValue span none)
  | target :: rest =>
      match targetEq : isFocusTarget id target with
      | true => .ok { depth := 0, focused := target :: rest, evidence := .top targetEq }
      | false => match focusAtomsWithProof id span rest with
        | .error error => .error error
        | .ok inner => match focusedEq : inner.focused with
          | [] => False.elim (inner.evidence.focused_ne_nil focusedEq)
          | focusedTarget :: after => .ok {
              depth := inner.depth + 1
              focused := focusedTarget :: target :: after
              evidence := .deeper targetEq (focusedEq ▸ inner.evidence) }

private def focusAtoms (id : Nat) (span : Span) (stack : List StackEntry) :
    Except ErasureError (Nat × List StackEntry) :=
  focusAtomsWithProof id span stack |>.map (fun run => (run.depth, run.focused))

private def literalAtom : Firth.Elaborator.Literal → Option Firth.Interpreter.Literal
  | .integer value => some (.int value)
  | .boolean value => some (.bool value)
  | .integers values => some (.intSeq values)
  | .booleans values => some (.boolSeq values)
  -- A text literal is its UTF-8 bytes; a character literal is the `Int` of
  -- its Unicode code point (`spec/surface/syntax.md`).
  | .string value => some (.text value.toUTF8.data.toList)
  | .character value => some (.int value.toNat)

private def applySignature (name : String) (span : Span) (signature : Signature) (state : State) : Except ErasureError State :=
  if state.stack.length < signature.input.length then .error (.effectUnderflow name span)
  else if (signature.input.zip (state.stack.take signature.input.length)).any
      (fun (expected, actual) => expected == .many && actual.usage == .linear) then
    .error (.usageMismatch name span)
  else
    let remaining := state.stack.drop signature.input.length
    let produced := signature.output.map (fun usage => { usage })
    .ok { state with
          stack := produced ++ remaining
          inexact := state.inexact || !signature.rowPreserving }

private def initialState (effect : StackEffect) : State :=
  { stack := effect.input.reverse.map fun item => match item with
    | .row _ _ => { usage := .many, row := true }
    | .value _ type _ => { usage := type.usage } }

/-- A local not yet used: a name, not a value the body can see on the stack. -/
def hiddenEntry (entry : StackEntry) : Bool :=
  (entry.slot.map (·.available)).getD false

/-- The top `count` values the body can see, top first, passing over unused
locals: those are off the stack for the body, wherever they physically sit. -/
def bindable : Nat → List StackEntry → List StackEntry
  | 0, _ => []
  | _, [] => []
  | count + 1, entry :: rest =>
      if hiddenEntry entry then bindable (count + 1) rest else entry :: bindable count rest

/-- Replaces the values `bindable` chose with `named`, top first, in place. -/
def nameInPlace : List StackEntry → List StackEntry → List StackEntry
  | [], stack => stack
  | _, [] => []
  | name :: names, entry :: rest =>
      if hiddenEntry entry then entry :: nameInPlace (name :: names) rest
      else name :: nameInPlace names rest

/-- What a `locals` block naming `names` is short of on `state`. -/
private def shortfall (names : List LocatedName) (state : State) : Shortfall :=
  { names := names.map (·.name), needed := names.length
    present := (bindable names.length state.stack).length
    hidden := (state.stack.filter hiddenEntry).length, tracked := !state.untracked }

/-- What an operation that needs `needed` values is short of on `state`. -/
private def operationShortfall (operation : String) (needed : Nat) (state : State) (inBlock : Bool) :
    Shortfall :=
  { names := [], needed, present := state.stack.length
    hidden := (state.stack.filter hiddenEntry).length, tracked := !state.untracked, inBlock, operation }

private def boundSlots (names : List LocatedName) (state : State) : List Slot :=
  let top := bindable names.length state.stack
  let slots : List Slot := (names.zip top.reverse).map (fun (name, entry) =>
    { id := 0, name := name.name, usage := entry.usage, origin := name.span,
      family := state.nextId,
      restoredId := entry.slot.map (·.id), effect := entry.effect, exact := entry.exact,
      lost := entry.lost })
  slots.zip (List.range slots.length) |>.map (fun (slot, index) =>
    { slot with id := state.nextId + index })

/-- A block names values where they sit, so binding emits no code. -/
private def enteredLocalState (names : List LocatedName) (state : State) : State :=
  let slots := boundSlots names state
  let named := slots.reverse.map slotEntry
  { state with stack := nameInPlace named state.stack, nextId := state.nextId + names.length }

private def localStack (names : List LocatedName) (state : State) : Except ErasureError (State × List Slot) :=
  if (bindable names.length state.stack).length < names.length then
    .error (.missingStackValue (names.head?.map (·.span) |>.getD emptySpan) (some (shortfall names state)))
  else .ok (enteredLocalState names state, boundSlots names state)

/-- When a block ends its names go out of scope. Whatever is left on the stack
of its locals has been used (cleanup dropped the rest), so it becomes an
anonymous value; a name left on it would hide the same name of an enclosing
block. -/
private def restoreParents (slots : List Slot) (stack : List StackEntry) : List StackEntry :=
  stack.map fun entry => match entry.slot with
  | some child =>
      if slots.any (fun declared => declared.family == child.family) then
        { entry with slot := none }
      else entry
  | none => entry

private def cleanup (slots : List Slot) (state : State) : Except ErasureError (KernelProgram × State) :=
  let rec loop (fuel : Nat) (current : State) (out : KernelProgram) : Except ErasureError (KernelProgram × State) :=
    match fuel with
    | 0 => .ok (out, current)
    | fuel + 1 =>
      match current.stack.find? (fun entry => match entry.slot with
        | some slot => slots.any (fun declared => declared.id == slot.id) && slot.available
        | none => false) with
      | none => .ok (out, current)
      | some entry => match entry.slot with
        | none => .ok (out, current)
        | some candidate =>
          if candidate.usage == .linear then .error (.linearUnused candidate.name candidate.origin)
          else match focusAtoms candidate.id candidate.origin current.stack with
            | .error e => .error e
            | .ok (focusDepth, focused) =>
                loop fuel { current with stack := focused.drop 1 }
                  (out ++ focusProgram candidate.origin focusDepth ++ atomList .drop candidate.origin)
  loop (state.stack.length + 1) state []

mutual
  private def itemFuel : Item → Nat
    | .quotation body _ | .locals _ body _ => itemsFuel body + 1
    | _ => 1

  private def itemsFuel : List Item → Nat
    | [] => 1
    | item :: rest => itemFuel item + itemsFuel rest + 1
end

mutual
  private def itemNesting : Item → Nat
    | .quotation body _ | .locals _ body _ => itemsNesting body + 1
    | _ => 0

  private def itemsNesting : List Item → Nat
    | [] => 0
    | item :: rest => max (itemNesting item) (itemsNesting rest)
end

/-- The recursion budget for erasing `items`. Closing a quotation over the
locals it uses (`liftCaptures`) adds a prefix and a `locals` block around its
body, once per enclosing quotation level, so the budget grows with nesting as
well as size. It only bounds recursion; erasure never runs it out on a
program the checker could accept without also running out of names. -/
private def erasureDepth (items : List Item) : Nat :=
  (itemsFuel items + 1) * 8 ^ (2 * itemsNesting items + 2)

private def demandCountWithFuel (fuel : Nat) (name : String) (items : List Item) : Nat :=
  match fuel with
  | 0 => 0
  | fuel + 1 => match items with
    | [] => 0
    | .word n _ :: xs => (if n == name then 1 else 0) + demandCountWithFuel fuel name xs
    | .locals names body _ :: xs =>
        (if names.any (fun binding => binding.name == name) then 0
          else demandCountWithFuel fuel name body) + demandCountWithFuel fuel name xs
    -- A use inside a quotation is lifted out to where the quotation is built.
    | .quotation body _ :: xs =>
        demandCountWithFuel fuel name body + demandCountWithFuel fuel name xs
    | _ :: xs => demandCountWithFuel fuel name xs

private def demandCount (name : String) (items : List Item) : Nat :=
  demandCountWithFuel (itemsFuel items) name items

/-- What follows a block, seen from inside it. A name the block binds names
its own local inside it, so a use of that name in the enclosing blocks'
remaining items is of another local: each list is wrapped in a block binding
the same names, which `demandCount` does not look into for them. -/
private def shadowAfter (names : List LocatedName) (span : Span) (after : List (List Item)) :
    List (List Item) :=
  after.map fun items => [.locals names items span]

/-- How many uses of a local remain, counting this one. The rest of the
block that bound it shows every later use. A local of an enclosing block may
also be used after the inner block ends, in `after` (one list per enclosing
block, with the names bound in between hidden by `shadowAfter`), so those
uses are counted too. A `many` local is moved at its last use, and otherwise
copied, with the copy left over dropped when its own block ends. A linear
local with more than one use is refused as copied, wherever the uses are. -/
private def useCount (slots : List Slot) (slot : Slot) (name : String) (rest : List Item)
    (after : List (List Item)) : Nat :=
  if slots.any (fun declared => declared.family == slot.family) then
    1 + demandCount name rest
  else 1 + demandCount name rest + (after.map (demandCount name)).sum

private def demandSpansWithFuel (fuel : Nat) (name : String) (items : List Item) : List Span :=
  match fuel with
  | 0 => []
  | fuel + 1 => match items with
    | [] => []
    | .word n span :: xs =>
        (if n == name then [span] else []) ++ demandSpansWithFuel fuel name xs
    | .locals names body _ :: xs =>
        (if names.any (fun binding => binding.name == name) then []
          else demandSpansWithFuel fuel name body) ++ demandSpansWithFuel fuel name xs
    | .quotation body _ :: xs =>
        demandSpansWithFuel fuel name body ++ demandSpansWithFuel fuel name xs
    | _ :: xs => demandSpansWithFuel fuel name xs

private def demandSpans (name : String) (items : List Item) : List Span :=
  demandSpansWithFuel (itemsFuel items) name items

private def captureScanWithFuel (fuel : Nat) (bound visible : List String)
    (items : List Item) : Option (String × Span) :=
  match fuel with
  | 0 => none
  | fuel + 1 => match items with
    | [] => none
    | .word name span :: xs =>
        if bound.contains name then captureScanWithFuel fuel bound visible xs
        else if visible.contains name then some (name, span)
        else captureScanWithFuel fuel bound visible xs
    -- Names bound inside the scanned items are lifted when their block is
    -- erased, so they may be used from nested quotations too.
    | .quotation body _ :: xs =>
        match captureScanWithFuel fuel bound visible body with
        | some result => some result
        | none => captureScanWithFuel fuel bound visible xs
    | .locals names body _ :: xs =>
        match captureScanWithFuel fuel (names.map (·.name) ++ bound) visible body with
        | some result => some result
        | none => captureScanWithFuel fuel bound visible xs
    | _ :: xs => captureScanWithFuel fuel bound visible xs

/-- The visible locals used in `items` and not shadowed there, first use first. -/
private def freeNamesWithFuel (fuel : Nat) (visible shadow : List String) (items : List Item) :
    List String :=
  match fuel with
  | 0 => []
  | fuel + 1 => items.foldl (fun found item =>
      let more := match item with
        | .word name _ =>
            if visible.contains name && !shadow.contains name then [name] else []
        | .quotation body _ => freeNamesWithFuel fuel visible shadow body
        | .locals names body _ =>
            freeNamesWithFuel fuel visible (names.map LocatedName.name ++ shadow) body
        | _ => []
      found ++ more.filter (fun name => !found.contains name)) []

/-- A quotation body is erased on its own, without the enclosing locals, so a
quotation that uses them is closed over their values where it is built:
`[ s ]` using `x` and `y` becomes `x quote y quote compose [ locals { x y }
{ s } ] compose`. The values are selected like any other use; when the
quotation runs it pushes them and binds them again, so `s` is erased as the
body of an ordinary block. Every name `s` uses is bound there, including uses
in nested quotations and blocks, and the constant prefix has the known effect
`(0, k)`, so running the quotation keeps the tracked stack exact. -/
private def closeQuotation (visible : List String) (fuel : Nat) (span : Span)
    (body : List Item) : List Item :=
  match freeNamesWithFuel fuel visible [] body with
  | [] => [.quotation body span]
  | first :: rest =>
      [.word first span, .atom "quote" span] ++
        rest.flatMap (fun name => [.word name span, .atom "quote" span, .atom "compose" span]) ++
        [.quotation [.locals ((first :: rest).map (fun name => ({ name, span } : LocatedName)))
          body span] span,
         .atom "compose" span]

private def liftCapturesWithFuel (fuel : Nat) (visible : List String) (items : List Item) :
    List Item :=
  match fuel with
  | 0 => items
  | fuel + 1 => items.flatMap fun item => match item with
    | .quotation body span => closeQuotation visible fuel span body
    | other => [other]

private def liftCaptures (visible : List String) (items : List Item) : List Item :=
  liftCapturesWithFuel (itemsFuel items) visible items

private def captureIn (visible : List String) (items : List Item) : Option (String × Span) :=
  captureScanWithFuel (itemsFuel items) [] visible items

private def quotationInferenceFuelWithFuel (fuel : Nat) (env : EffectEnv)
    (items : List Item) : Nat :=
  match fuel with
  | 0 => 1
  | fuel + 1 => match items with
    | [] => 1
    | item :: rest =>
      let itemWidth := match item with
        -- Kernel atoms bypass EffectEnv, but can still demand quotation inputs.
        -- Counting their input arities gives a conservative finite search bound;
        -- the actual erasure attempt and stack-effect checker remain the judges.
        | .atom name _ => match name with
          | "dup" | "drop" | "quote" | "call" => 1
          | "swap" | "dip" | "compose" => 2
          | "if" => 3
          | _ => 0
        | .word name _ => (env.word name).map (·.input.length) |>.getD 0
        | .primitive name _ => (env.primitive name).map (·.input.length) |>.getD 0
        | .quotation body _ => quotationInferenceFuelWithFuel fuel env body
        | .locals names body _ => names.length + quotationInferenceFuelWithFuel fuel env body + 1
        | _ => 0
      itemWidth + quotationInferenceFuelWithFuel fuel env rest

private def quotationInferenceFuel (env : EffectEnv) (items : List Item) : Nat :=
  quotationInferenceFuelWithFuel (itemsFuel items) env items

/- Relational erasure is indexed by the symbolic stack before and after each
   source fragment.  In particular, a local source item relates to a whole
   kernel program, rather than to one atom.  None of these judgements mentions
   the executable `erase` function. -/

/-- A not-yet-used local among the top `count` entries. Those are the values an
operation takes; a local there would be consumed or moved as if it were an
ordinary stack value, which it is not in the body of its block. -/
def hiddenIn (count : Nat) (stack : List StackEntry) : Option Slot :=
  (stack.take count).findSome? fun entry => entry.slot.filter (·.available)

/-- How many top entries an atom takes, including the values a quotation of
known effect takes when the atom runs it. -/
def atomReach (name : String) (stack : List StackEntry) : Nat :=
  let inputs (entry : StackEntry) := (entry.effect.map (·.1)).getD 0
  match name, stack with
  | "call", quotation :: _ => 1 + inputs quotation
  | "dip", quotation :: _ => 2 + inputs quotation
  | "if", falseBranch :: trueBranch :: _ =>
      3 + ((branchEffect trueBranch.effect falseBranch.effect).map (·.1)).getD 0
  | "compose", _ | "swap", _ => 2
  | "dup", _ | "drop", _ | "quote", _ => 1
  | _, _ => 0

/-- What the atom `name` is short of on `state`, where each value missing is
one the word's caller could have given: not for `compose`, which takes two
quotations, nor for `call`, `dip` or `if` until the quotations they run are
on the stack with known effects (a branch effect, for `if`), since until then
a quotation may be what is missing. `call` runs short only of the values a
quotation of known effect on top takes: one of unknown effect runs whatever
is below it. -/
private def atomShortfall (name : String) (state : State) (inBlock : Bool) : Option Shortfall :=
  let short := some (operationShortfall name (atomReach name state.stack) state inBlock)
  match name, state.stack with
  | "call", _ :: _ => short
  | "dip", quotation :: _ => if quotation.effect.isSome then short else none
  | "if", falseBranch :: trueBranch :: _ =>
      if (branchEffect trueBranch.effect falseBranch.effect).isSome then short else none
  | "swap", _ | "dup", _ | "drop", _ | "quote", _ => short
  | _, _ => none

inductive AppliesSignature (signature : Signature) (state : State) : State → Prop where
  | apply
      (enough : signature.input.length ≤ state.stack.length)
      (clear : hiddenIn signature.input.length state.stack = none)
      (compatible : (signature.input.zip (state.stack.take signature.input.length)).any
        (fun (expected, actual) => expected == .many && actual.usage == .linear) = false) :
      AppliesSignature signature state
        { state with
          stack := signature.output.map (fun usage => { usage }) ++
            state.stack.drop signature.input.length
          inexact := state.inexact || !signature.rowPreserving }

inductive BindsLocals (names : List LocatedName) (state : State) : State → List Slot → Prop where
  | bind (enough : names.length ≤ (bindable names.length state.stack).length) :
      BindsLocals names state (enteredLocalState names state) (boundSlots names state)

inductive ResolvesSlot (name : String) (stack : List StackEntry) (slot : Slot) : Prop where
  | resolve {shadow : Slot}
      (firstFamily : firstNamedSlot name stack = some shadow)
      (availableInFamily : availableFamily name shadow.family stack = some slot) :
      ResolvesSlot name stack slot

private def cleanupCandidate (slots : List Slot) (entry : StackEntry) : Bool :=
  match entry.slot with
  | some slot => slots.any (fun declared => declared.id == slot.id) && slot.available
  | none => false

inductive CleansLocals (slots : List Slot) : State → KernelProgram → State → Prop where
  | done {state : State}
      (noCandidate : state.stack.find? (cleanupCandidate slots) = none) :
      CleansLocals slots state [] state
  | discard {state : State} {entry : StackEntry} {candidate : Slot}
      {focusDepth : Nat} {tail : KernelProgram} {focused : List StackEntry} {final : State}
      (nearest : state.stack.find? (cleanupCandidate slots) = some entry)
      (isCandidate : entry.slot = some candidate)
      (many : candidate.usage = .many)
      (focusedBy : FocusRel candidate.id state.stack focusDepth focused)
      (rest : CleansLocals slots { state with stack := focused.drop 1 } tail final) :
      CleansLocals slots state
        (focusProgram candidate.origin focusDepth ++ atomList .drop candidate.origin ++ tail) final

/-- A use copies the local only when a later use still needs it, and makes
one copy at a time. Copying every later use up front made the stack, and the
code that reaches into it, grow with the number of uses. -/
private def demandCopies (slot : Slot) (name : String) (count : Nat) (state : State) : List Slot :=
  List.range (if count > 1 then 1 else 0) |>.map (fun index =>
    Slot.mk (state.nextId + index) name slot.usage slot.origin none slot.family true true slot.effect
      slot.exact slot.lost)

/-- `dup` applied to the value `depth` places below the top, leaving the
values above it where they are: `[dup]`, `[[dup] dip]`, `[[[dup] dip] dip]`... -/
private def dupAtDepth (span : Span) : Nat → KernelProgram
  | 0 => atomList .dup span
  | depth + 1 => [locatedQuotation span (dupAtDepth span depth)] ++ atomList .dip span

/-- Extra copies of a local are made where the local already sits, so values
already selected above it keep their places. -/
private def copyProgram (span : Span) (depth : Nat) (copies : List Slot) : KernelProgram :=
  (List.replicate copies.length (dupAtDepth span depth)).flatten

private def copyEntries (copies : List Slot) : List StackEntry :=
  copies.reverse.map slotEntry

/-- The stack after `copyProgram`: the copies sit at `depth`, above the local. -/
private def spliceCopies (depth : Nat) (copies : List Slot) (stack : List StackEntry) :
    List StackEntry :=
  stack.take depth ++ copyEntries copies ++ stack.drop depth

/-- One use of a local. When the use makes a copy that it then selects, the
copy and the move are one `pick`; otherwise the copies are made in place and
the selected value is moved up. -/
def demandProgram (span : Span) (depth : Nat) (copies : List Slot) (focusDepth : Nat) :
    KernelProgram :=
  if copies.length = 1 ∧ focusDepth = depth then pickProgram span depth
  else (List.replicate copies.length (dupAtDepth span depth)).flatten ++
    focusProgram span focusDepth

/-- The value the use selects: the nearest copy, or the local itself. -/
private def selectedId (slot : Slot) (copies : List Slot) : Nat :=
  (copies.getLast?).map (·.id) |>.getD slot.id

private def demandState (slot : Slot) (state : State) (focused : List StackEntry)
    (copies : List Slot) : State :=
  { state with
    nextId := state.nextId + copies.length
    stack := markUnavailable (selectedId slot copies) (markExpanded slot.id focused) }

inductive DemandCopiesRel (slot : Slot) (name : String) (count : Nat) (state : State) :
    List Slot → Prop where
  | generate :
      DemandCopiesRel slot name count state
        (List.range (if count > 1 then 1 else 0) |>.map (fun index =>
          Slot.mk (state.nextId + index) name slot.usage slot.origin none slot.family true true slot.effect
      slot.exact slot.lost))

inductive DemandStateRel (slot : Slot) (state : State) (focused : List StackEntry)
    (copies : List Slot) : State → Prop where
  | advance : DemandStateRel slot state focused copies
      { state with
        nextId := state.nextId + copies.length
        stack := markUnavailable ((copies.getLast?).map (·.id) |>.getD slot.id)
          (markExpanded slot.id focused) }

/-- One use of a local: copy it in place if a later use still needs it, then
bring the selected value to the top. -/
inductive ExpandsDemand (slot : Slot) (name : String) (span : Span) (count : Nat)
    (state : State) : KernelProgram → State → Prop where
  | expand {copies : List Slot} {depth : Nat} {focusDepth : Nat}
      {focused : List StackEntry} {next : State}
      (copiesRule : DemandCopiesRel slot name count state copies)
      (located : state.stack.findIdx? (isFocusTarget slot.id) = some depth)
      (focusedBy : FocusRel ((copies.getLast?).map (·.id) |>.getD slot.id)
        (state.stack.take depth ++
          copies.reverse.map slotEntry ++
          state.stack.drop depth) focusDepth focused)
      (stateRule : DemandStateRel slot state focused copies next) :
      ExpandsDemand slot name span count state
        (demandProgram span depth copies focusDepth) next

inductive ErasesAtomTo : String → Span → State → KernelProgram → State → Prop where
  | swap {span : Span} {state : State} {a b : StackEntry} {rest : List StackEntry}
      (shape : state.stack = a :: b :: rest) :
      ErasesAtomTo "swap" span state
        (atomList .swap span) { state with stack := b :: a :: rest }
  | dup {span : Span} {state : State} {a : StackEntry} {rest : List StackEntry}
      (shape : state.stack = a :: rest)
      (many : a.usage = .many) :
      ErasesAtomTo "dup" span state
        (atomList .dup span) { state with stack := a :: a :: rest }
  | drop {span : Span} {state : State} {a : StackEntry} {rest : List StackEntry}
      (shape : state.stack = a :: rest)
      (many : a.usage = .many) :
      ErasesAtomTo "drop" span state
        (atomList .drop span) { state with stack := rest }
  | quote {span : Span} {state : State} {a : StackEntry} {rest : List StackEntry}
      (shape : state.stack = a :: rest) :
      ErasesAtomTo "quote" span state
        (atomList .quote span)
        { state with stack := { usage := a.usage, effect := some (0, 1), exact := true } :: rest }
  | dip {span : Span} {state : State} {next : List StackEntry} {exact : Bool}
      (moved : dipMove state.stack = some (next, exact)) :
      ErasesAtomTo "dip" span state (atomList .dip span)
        { state with
          stack := next
          untracked := state.untracked || !exact
          lostAt := lostAfter state exact "dip" span
          inexact := state.inexact || runInexact "dip" state.stack }
  | call {span : Span} {state : State} {next : List StackEntry} {exact : Bool}
      (moved : callMove state.stack = some (next, exact)) :
      ErasesAtomTo "call" span state (atomList .call span)
        { state with
          stack := next
          untracked := state.untracked || !exact
          lostAt := lostAfter state exact "call" span
          inexact := state.inexact || runInexact "call" state.stack }
  | compose {span : Span} {state : State} {next : List StackEntry} {exact : Bool}
      (moved : composeMove state.stack = some (next, exact)) :
      ErasesAtomTo "compose" span state (atomList .compose span)
        { state with
          stack := next
          untracked := state.untracked || !exact
          lostAt := lostAfter state exact "compose" span }
  | ifThenElse {span : Span} {state : State} {next : List StackEntry} {exact : Bool}
      (moved : ifMove state.stack = some (next, exact)) :
      ErasesAtomTo "if" span state (atomList .ifThenElse span)
        { state with
          stack := next
          untracked := state.untracked || !exact
          lostAt := lostAfter state exact "if" span
          inexact := state.inexact || runInexact "if" state.stack }

private def NonWord : Item → Prop
  | .word _ _ => False
  | _ => True

/-- `program` run under the top `count` values: `[ [ program ] dip ] dip`... -/
def dipWrap (span : Span) : Nat → KernelProgram → KernelProgram
  | 0, program => program
  | count + 1, program => [locatedQuotation span (dipWrap span count program)] ++ atomList .dip span

/-- Items that take values from the stack, and so may need to run beneath
unused locals sitting on top of it. -/
def itemSpan : Item → Span
  | .literal _ span | .word _ span | .atom _ span | .primitive _ span
  | .quotation _ span | .locals _ _ span => span

def takesValues : Item → Bool
  | .atom .. | .word .. | .primitive .. => true
  | _ => false

/-- How many top values a call with this signature reaches: its inputs, or
the whole stack when its effect is closed. -/
def signatureReach (stack : List StackEntry) (signature : Signature) : Nat :=
  if signature.closed then stack.length else signature.input.length

/-- How many top values an item reaches. -/
def itemReach (env : EffectEnv) (stack : List StackEntry) : Item → Nat
  | .atom name _ => atomReach name stack
  | .word name _ => ((env.word name).map (signatureReach stack)).getD 0
  | .primitive name _ => ((env.primitive name).map (signatureReach stack)).getD 0
  | _ => 0

abbrev ScopeState := State
abbrev SurfaceItem := Item

/-- What is erased: a list of items, one item, or the rest of a `locals`
block's body. `after` is what follows it in the enclosing blocks, up to the
end of the word or of the quotation it is in, innermost first and one list
per block, so that no item copies what follows it. An enclosing block's local used
here may be used again only there, so it is moved at its last use in
`items`, not copied and dropped later: a call written last in an inner block
is then the word's last action. -/
inductive ErasureSubject where
  | items (items : List SurfaceItem) (visible : List String) (after : List (List SurfaceItem))
  | item (item : SurfaceItem) (visible : List String) (after : List (List SurfaceItem))
  | localBody (items : List SurfaceItem) (slots : List Slot) (visible : List String)
      (after : List (List SurfaceItem))

inductive ErasureRel (env : EffectEnv) :
    ErasureSubject → ScopeState → KernelProgram → ScopeState → Prop where
  | nil {state : ScopeState} {visible : List String} {after : List (List Item)} :
      ErasureRel env (.items [] visible after) state [] state
  | cons {item : Item} {rest : List Item} {state next final : State}
      {visible : List String} {after : List (List Item)} {head tail : KernelProgram}
      (itemRun : ErasureRel env (.item item visible (rest :: after)) state head next)
      (restRun : ErasureRel env (.items rest visible after) next tail final) :
      ErasureRel env (.items (item :: rest) visible after) state (head ++ tail) final
  | literal {literal : Located Literal} {span : Span} {value : Firth.Interpreter.Literal}
      {state : State} {visible : List String} {after : List (List Item)}
      (translated : literalAtom literal.value = some value) :
      ErasureRel env (.item (.literal literal span) visible after) state (atomList (.lit value) span)
        { state with stack := { usage := .many } :: state.stack }
  | word {name : String} {span : Span} {signature : Signature} {state next : State}
      {visible : List String} {after : List (List Item)}
      (resolved : env.word name = some signature)
      (applied : AppliesSignature signature state next) :
      ErasureRel env (.item (.word name span) visible after) state (atomList (.word name) span) next
  | primitive {name : String} {span : Span} {signature : Signature} {state next : State}
      {visible : List String} {after : List (List Item)}
      (resolved : env.primitive name = some signature)
      (applied : AppliesSignature signature state next) :
      ErasureRel env (.item (.primitive name span) visible after) state (atomList (.prim (.ofSurface name)) span) next
  | atom {name : String} {span : Span} {state next : State} {visible : List String} {after : List (List Item)}
      {program : KernelProgram}
      (clear : hiddenIn (atomReach name state.stack) state.stack = none)
      (step : ErasesAtomTo name span state program next) :
      ErasureRel env (.item (.atom name span) visible after) state program next
  /-- An unused local lying among the values the item takes is moved to the
  top first, where the item then runs beneath it. Only a name moves; the
  values keep their order. -/
  | raise {item : Item} {span : Span} {state next : State} {visible : List String} {after : List (List Item)}
      {id : Nat} {focusDepth : Nat} {program : KernelProgram} {focused : List StackEntry}
      (named : state.stack.any (fun entry => hiddenEntry entry && isFocusTarget id entry) = true)
      (focusedBy : FocusRel id state.stack focusDepth focused)
      (itemRun : ErasureRel env (.item item visible after) { state with stack := focused } program next) :
      ErasureRel env (.item item visible after) state (focusProgram span focusDepth ++ program) next
  /-- Unused locals on top are names, not values the item can see: the item
  runs beneath them, and they stay on top. -/
  | beneath {item : Item} {span : Span} {state next : State} {visible : List String} {after : List (List Item)}
      {count : Nat} {program : KernelProgram}
      (leading : count ≤ (state.stack.takeWhile hiddenEntry).length)
      (itemRun : ErasureRel env (.item item visible after)
        { state with stack := state.stack.drop count } program next) :
      ErasureRel env (.item item visible after) state (dipWrap span count program)
        { next with stack := state.stack.take count ++ next.stack }
  | quotation {body : List Item} {span : Span} {state bodyFinal : State}
      {visible : List String} {after : List (List Item)} {program : KernelProgram} {seedCount : Nat}
      (closed : captureIn visible body = none)
      (bodyRun : ErasureRel env (.items body visible [])
        { stack := List.replicate seedCount { usage := .many } } program bodyFinal) :
      ErasureRel env (.item (.quotation body span) visible after) state [locatedQuotation span program]
        { state with stack := { usage := .many, effect := bodyEffect seedCount bodyFinal,
                                exact := !bodyFinal.inexact, lost := bodyLost bodyFinal } ::
          state.stack }
  | locals {names : List LocatedName} {body : List Item} {span : Span}
      {state entered final : State} {visible : List String} {after : List (List Item)} {slots : List Slot}
      {program : KernelProgram}
      (unique : duplicateName names = none)
      (binding : BindsLocals names state entered slots)
      (bodyRun : ErasureRel env
        (.localBody (liftCaptures (names.map (·.name) ++ visible) body) slots
          (names.map (·.name) ++ visible) (shadowAfter names span after)) entered program final) :
      ErasureRel env (.item (.locals names body span) visible after) state program final
  | localDone {state cleaned : State} {slots : List Slot} {visible : List String} {after : List (List Item)}
      {program : KernelProgram}
      (tracked : (!state.untracked || !state.stack.any (cleanupCandidate slots)) = true)
      (cleanup : CleansLocals slots state program cleaned) :
      ErasureRel env (.localBody [] slots visible after) state program
        { cleaned with stack := restoreParents slots cleaned.stack }
  | select {name : String} {span : Span} {rest : List Item} {state next final : State}
      {slots : List Slot} {visible : List String} {after : List (List Item)} {slot : Slot}
      {head tail : KernelProgram}
      (active : (slots.any (fun declared => declared.name == name) || visible.contains name) = true)
      (tracked : state.untracked = false)
      (resolved : ResolvesSlot name state.stack slot)
      (linearOnce : slot.usage = .linear → useCount slots slot name rest after = 1)
      (expanded : ExpandsDemand slot name span (useCount slots slot name rest after)
        state head next)
      (restRun : ErasureRel env (.localBody rest slots visible after) next tail final) :
      ErasureRel env (.localBody (.word name span :: rest) slots visible after)
        state (head ++ tail) final
  | globalWord {name : String} {span : Span} {rest : List Item} {state next final : State}
      {slots : List Slot} {visible : List String} {after : List (List Item)} {head tail : KernelProgram}
      (inactive : (slots.any (fun declared => declared.name == name) || visible.contains name) = false)
      (itemRun : ErasureRel env (.item (.word name span) visible (rest :: after)) state head next)
      (restRun : ErasureRel env (.localBody rest slots visible after) next tail final) :
      ErasureRel env (.localBody (.word name span :: rest) slots visible after)
        state (head ++ tail) final
  | ordinary {item : Item} {rest : List Item} {state next final : State}
      {slots : List Slot} {visible : List String} {after : List (List Item)} {head tail : KernelProgram}
      (nonWord : NonWord item)
      (itemRun : ErasureRel env (.item item visible (rest :: after)) state head next)
      (restRun : ErasureRel env (.localBody rest slots visible after) next tail final) :
      ErasureRel env (.localBody (item :: rest) slots visible after) state (head ++ tail) final

abbrev ErasesToState (env : EffectEnv) (items : List SurfaceItem) (state : ScopeState)
    (visible : List String) (program : KernelProgram) (final : ScopeState) : Prop :=
  ErasureRel env (.items items visible []) state program final

abbrev ErasesItemTo (env : EffectEnv) (item : SurfaceItem) (state : ScopeState)
    (visible : List String) (after : List (List SurfaceItem)) (program : KernelProgram)
    (final : ScopeState) : Prop :=
  ErasureRel env (.item item visible after) state program final

abbrev ErasesLocalBodyTo (env : EffectEnv) (items : List SurfaceItem) (state : ScopeState)
    (slots : List Slot) (visible : List String) (after : List (List SurfaceItem))
    (program : KernelProgram) (final : ScopeState) : Prop :=
  ErasureRel env (.localBody items slots visible after) state program final

inductive ErasesToUnder (env : EffectEnv) (effect : StackEffect) :
    List Item → KernelProgram → Prop where
  | run {body : List Item} {program : KernelProgram} {final : State}
      (bodyRun : ErasesToState env body (initialState effect) [] program final) :
      ErasesToUnder env effect body program

def ErasesTo (body : List SurfaceItem) (program : KernelProgram) : Prop :=
  ∃ env effect, ErasesToUnder env effect body program

private structure ErasureRun (env : EffectEnv) (subject : ErasureSubject)
    (initial : State) where
  program : KernelProgram
  final : State
  evidence : ErasureRel env subject initial program final

private abbrev ItemsRun (env : EffectEnv) (items : List Item) (initial : State)
    (visible : List String) := ErasureRun env (.items items visible []) initial

private abbrev ItemRun (env : EffectEnv) (item : Item) (initial : State)
    (visible : List String) (after : List (List Item)) := ErasureRun env (.item item visible after) initial

private abbrev LocalRun (env : EffectEnv) (items : List Item) (initial : State)
    (slots : List Slot) (visible : List String) (after : List (List Item)) :=
  ErasureRun env (.localBody items slots visible after) initial

private structure CleanupRun (slots : List Slot) (initial : State) where
  program : KernelProgram
  final : State
  evidence : CleansLocals slots initial program final

private structure BindingRun (names : List LocatedName) (initial : State) where
  entered : State
  slots : List Slot
  evidence : BindsLocals names initial entered slots

private structure SlotRun (name : String) (stack : List StackEntry) where
  slot : Slot
  evidence : ResolvesSlot name stack slot

private structure QuotationRun (env : EffectEnv) (body : List Item) (visible : List String) where
  seedCount : Nat
  program : KernelProgram
  final : State
  evidence : ErasesToState env body
    { stack := List.replicate seedCount { usage := .many } } visible program final

private theorem bool_eq_false_of_not_true {value : Bool} (notTrue : ¬value = true) :
    value = false := by
  cases value with
  | false => rfl
  | true => exact False.elim (notTrue rfl)

private theorem focusAtoms_correct (id : Nat) (span : Span) (stack : List StackEntry)
    {depth : Nat} {focused : List StackEntry}
    (success : focusAtoms id span stack = .ok (depth, focused)) :
    FocusRel id stack depth focused := by
  cases runEq : focusAtomsWithProof id span stack with
  | error error =>
      simp only [focusAtoms, runEq, Except.map] at success
      cases success
  | ok run =>
      simp only [focusAtoms, runEq, Except.map] at success
      cases success
      exact run.evidence

private theorem demandCopies_correct (slot : Slot) (name : String) (count : Nat)
    (state : State) :
    DemandCopiesRel slot name count state (demandCopies slot name count state) := by
  rw [demandCopies]
  exact .generate

private theorem demandState_correct (slot : Slot) (state : State)
    (focused : List StackEntry) (copies : List Slot) :
    DemandStateRel slot state focused copies (demandState slot state focused copies) := by
  rw [demandState, selectedId]
  exact .advance

private def applySignatureWithProof (name : String) (span : Span) (signature : Signature)
    (state : State) (written : String) (inBlock : Bool) :
    Except ErasureError { next : State // AppliesSignature signature state next } :=
  if short : state.stack.length < signature.input.length then
    .error (.effectUnderflow name span none
      (some (operationShortfall written signature.input.length state inBlock)))
  else match clearEq : hiddenIn signature.input.length state.stack with
  | some slot => .error (.hiddenLocal slot.name span)
  | none =>
    let bad := (signature.input.zip (state.stack.take signature.input.length)).any
      (fun (expected, actual) => expected == .many && actual.usage == .linear)
    if mismatch : bad = true then .error (.usageMismatch name span)
    else
      let next := { state with
        stack := signature.output.map (fun usage => { usage }) ++
          state.stack.drop signature.input.length
        inexact := state.inexact || !signature.rowPreserving }
      have compatible : bad = false := bool_eq_false_of_not_true mismatch
      .ok ⟨next, .apply (Nat.le_of_not_gt short) clearEq compatible⟩

private def bindLocalsWithProof (names : List LocatedName) (state : State) :
    Except ErasureError (BindingRun names state) :=
  if short : (bindable names.length state.stack).length < names.length then
    .error (.missingStackValue (names.head?.map (·.span) |>.getD emptySpan) (some (shortfall names state)))
  else .ok {
    entered := enteredLocalState names state
    slots := boundSlots names state
    evidence := .bind (Nat.le_of_not_gt short) }

private def resolveSlotWithProof (name : String) (span : Span) (stack : List StackEntry) :
    Except ErasureError (SlotRun name stack) :=
  match firstEq : firstNamedSlot name stack with
  | none => .error (.unboundLocal name span)
  | some shadow => match availableEq : availableFamily name shadow.family stack with
    | some slot => .ok { slot, evidence := .resolve firstEq availableEq }
    | none => if shadow.usage == .linear then .error (.linearUnused name span)
      else .error (.unboundLocal name span)

private def cleanupWithProof (slots : List Slot) (state : State) :
    Except ErasureError (CleanupRun slots state) :=
  let rec loop (fuel : Nat) (current : State) : Except ErasureError (CleanupRun slots current) :=
    match fuel with
    | 0 => .error (.missingStackValue emptySpan none)
    | fuel + 1 => match nearestEq : current.stack.find? (cleanupCandidate slots) with
      | none => .ok { program := [], final := current, evidence := .done nearestEq }
      | some entry => match slotEq : entry.slot with
        | none => .error (.missingStackValue emptySpan none)
        | some candidate => match usageEq : candidate.usage with
          | .linear => .error (.linearUnused candidate.name candidate.origin)
          | .many => match focusEq : focusAtoms candidate.id candidate.origin current.stack with
            | .error error => .error error
            | .ok (focusDepth, focused) =>
              let next := { current with stack := focused.drop 1 }
              match loop fuel next with
              | .error error => .error error
              | .ok tail => .ok {
                  program := focusProgram candidate.origin focusDepth ++
                    atomList .drop candidate.origin ++ tail.program
                  final := tail.final
                  evidence := .discard nearestEq slotEq usageEq
                    (focusAtoms_correct _ _ _ focusEq) tail.evidence }
  termination_by fuel
  loop (state.stack.length + 1) state

private def quotationAttemptsWithProof (seedCounts : List Nat) (env : EffectEnv)
    (body : List Item) (visible : List String) (span : Span)
    (run : (count : Nat) → Except ErasureError (ItemsRun env body
      { stack := List.replicate count { usage := .many } } visible)) :
    Except ErasureError (QuotationRun env body visible) :=
  match seedCounts with
  | [] => .error (.effectUnderflow "quotation" span)
  | seedCount :: rest => match run seedCount with
    | .ok bodyRun => .ok {
        seedCount
        program := bodyRun.program
        final := bodyRun.final
        evidence := bodyRun.evidence }
    | .error (.effectUnderflow _ _ _ _) =>
        quotationAttemptsWithProof rest env body visible span run
    | .error (.missingStackValue _ _) =>
        quotationAttemptsWithProof rest env body visible span run
    | .error error => .error error

private def quotationWithProof (fuel seedCount : Nat) (env : EffectEnv)
    (body : List Item) (visible : List String) (span : Span)
    (run : (count : Nat) → Except ErasureError (ItemsRun env body
      { stack := List.replicate count { usage := .many } } visible)) :
    Except ErasureError (QuotationRun env body visible) :=
  let seedCounts := List.range fuel |>.map (seedCount + ·)
  quotationAttemptsWithProof seedCounts env body visible span run

private def eraseSubjectWithProof (depth : Nat) (env : EffectEnv)
    (subject : ErasureSubject) (state : State) :
    Except ErasureError (ErasureRun env subject state) :=
  match depth with
  | 0 => .error (.effectUnderflow "erasure-depth" emptySpan)
  | depth + 1 => match subject with
    | .items items visible after => match items with
      | [] => .ok { program := [], final := state, evidence := .nil }
      | item :: rest => match eraseSubjectWithProof depth env (.item item visible (rest :: after)) state with
        | .error error => .error error
        | .ok head => match eraseSubjectWithProof depth env (.items rest visible after) head.final with
          | .error error => .error error
          | .ok tail => .ok {
              program := head.program ++ tail.program
              final := tail.final
              evidence := .cons head.evidence tail.evidence }

    | .item item visible after =>
      let count := (state.stack.takeWhile hiddenEntry).length
      if takesValues item && count > 0 then
        match eraseSubjectWithProof depth env (.item item visible after)
            { state with stack := state.stack.drop count } with
        | .error error => .error error
        | .ok inner => .ok {
            program := dipWrap (itemSpan item) count inner.program
            final := { inner.final with stack := state.stack.take count ++ inner.final.stack }
            evidence := .beneath (Nat.le_refl _) inner.evidence }
      else match (if takesValues item then hiddenIn (itemReach env state.stack item) state.stack
          else none) with
      | some slot =>
        if namedEq : state.stack.any (fun entry => hiddenEntry entry && isFocusTarget slot.id entry)
            = true then
          match focusEq : focusAtoms slot.id (itemSpan item) state.stack with
          | .error error => .error error
          | .ok (focusDepth, focused) =>
            match eraseSubjectWithProof depth env (.item item visible after) { state with stack := focused } with
            -- The local was moved out of the way before the `if` ran, so
            -- name the locals it reaches for from the stack before the move.
            | .error (.branchShape span onTrue onFalse _ _) =>
                .error (.branchShape span onTrue onFalse (branchLocals state.stack onTrue onFalse))
            | .error error => .error error
            | .ok inner => .ok {
                program := focusProgram (itemSpan item) focusDepth ++ inner.program
                final := inner.final
                evidence := .raise namedEq (focusAtoms_correct _ _ _ focusEq) inner.evidence }
        else .error (.hiddenLocal slot.name (itemSpan item))
      | none => match item with
      | .literal literal span => match translatedEq : literalAtom literal.value with
        | none => .error (.unsupportedLiteral span)
        | some value => .ok {
            program := atomList (.lit value) span
            final := { state with stack := { usage := .many } :: state.stack }
            evidence := .literal translatedEq }
      | .word name span => match resolvedEq : env.word name with
        | none => .error (.unresolvedEffect name span)
        | some signature => match applySignatureWithProof name span signature state name !visible.isEmpty with
          | .error error => .error error
          | .ok applied => .ok {
              program := atomList (.word name) span
              final := applied.val
              evidence := .word resolvedEq applied.property }
      | .primitive name span => match resolvedEq : env.primitive name with
        | none => .error (.unresolvedEffect name span)
        | some signature => match applySignatureWithProof name span signature state s!"prim {name}" !visible.isEmpty with
          | .error error => .error error
          | .ok applied => .ok {
              program := atomList (.prim (.ofSurface name)) span
              final := applied.val
              evidence := .primitive resolvedEq applied.property }
      | .atom name span => (match clearEq : hiddenIn (atomReach name state.stack) state.stack with
      | some slot => .error (.hiddenLocal slot.name span)
      | none => (match name with
        | "swap" => match stackEq : state.stack with
          | a :: b :: rest => .ok {
              program := atomList .swap span
              final := { state with stack := b :: a :: rest }
              evidence := .atom clearEq (.swap stackEq) }
          | _ => .error (.effectUnderflow name span none (atomShortfall name state !visible.isEmpty))
        | "dup" => match stackEq : state.stack with
          | a :: rest => match usageEq : a.usage with
            | .many => .ok {
                program := atomList .dup span
                final := { state with stack := a :: a :: rest }
                evidence := .atom clearEq (.dup stackEq usageEq) }
            | .linear => .error (.linearCopy name span none)
          | _ => .error (.effectUnderflow name span none (atomShortfall name state !visible.isEmpty))
        | "drop" => match stackEq : state.stack with
          | a :: rest => match usageEq : a.usage with
            | .many => .ok {
                program := atomList .drop span
                final := { state with stack := rest }
                evidence := .atom clearEq (.drop stackEq usageEq) }
            | .linear => match a.slot with
              | some slot => .error (.linearUnused slot.name span)
              | none => .error (.linearCopy name span none)
          | _ => .error (.effectUnderflow name span none (atomShortfall name state !visible.isEmpty))
        | "quote" => match stackEq : state.stack with
          | a :: rest => .ok {
              program := atomList .quote span
              final := { state with stack := { usage := a.usage, effect := some (0, 1), exact := true } :: rest }
              evidence := .atom clearEq (.quote stackEq) }
          | _ => .error (.effectUnderflow name span none (atomShortfall name state !visible.isEmpty))
        | "dip" => match movedEq : dipMove state.stack with
          | some (next, exact) => .ok {
              program := atomList .dip span
              final := { state with
                         stack := next
                         untracked := state.untracked || !exact
                         lostAt := lostAfter state exact "dip" span
                         inexact := state.inexact || runInexact "dip" state.stack }
              evidence := .atom clearEq (.dip movedEq) }
          | none => .error (.effectUnderflow name span none (atomShortfall name state !visible.isEmpty))
        | "call" => match movedEq : callMove state.stack with
          | some (next, exact) => .ok {
              program := atomList .call span
              final := { state with
                         stack := next
                         untracked := state.untracked || !exact
                         lostAt := lostAfter state exact "call" span
                         inexact := state.inexact || runInexact "call" state.stack }
              evidence := .atom clearEq (.call movedEq) }
          | none => .error (.effectUnderflow name span none (atomShortfall name state !visible.isEmpty))
        | "compose" => match movedEq : composeMove state.stack with
          | some (next, exact) => .ok {
              program := atomList .compose span
              final := { state with
                         stack := next
                         untracked := state.untracked || !exact
                         lostAt := lostAfter state exact "compose" span }
              evidence := .atom clearEq (.compose movedEq) }
          | none => .error (.effectUnderflow name span none (atomShortfall name state !visible.isEmpty))
        | "if" => match ifMismatch state.stack with
          | some (onTrue, onFalse) => .error (.branchShape span onTrue onFalse (branchLocals state.stack onTrue onFalse))
          | none => match movedEq : ifMove state.stack with
            | some (next, exact) => .ok {
                program := atomList .ifThenElse span
                final := { state with
                           stack := next
                           untracked := state.untracked || !exact
                           lostAt := lostAfter state exact "if" span
                           inexact := state.inexact || runInexact "if" state.stack }
                evidence := .atom clearEq (.ifThenElse movedEq) }
            | none => .error (.effectUnderflow name span none (atomShortfall name state !visible.isEmpty))
        | _ => .error (.unsupportedAtom name span)))
      | .quotation body quotationSpan => match closedEq : captureIn visible body with
        | some (name, localSpan) => .error (.unsupportedCapture name localSpan)
        | none =>
          match quotationWithProof (quotationInferenceFuel env body) 0 env body visible
              quotationSpan (fun seedCount => eraseSubjectWithProof depth env (.items body visible [])
                { stack := List.replicate seedCount { usage := .many } }) with
          | .error error => .error error
          | .ok bodyRun => .ok {
              program := [locatedQuotation quotationSpan bodyRun.program]
              final := { state with stack :=
                { usage := .many, effect := bodyEffect bodyRun.seedCount bodyRun.final,
                  exact := !bodyRun.final.inexact, lost := bodyLost bodyRun.final } ::
                  state.stack }
              evidence := .quotation closedEq bodyRun.evidence }
      | .locals names body span => match uniqueEq : duplicateName names with
        | some duplicate => .error (.duplicateLocal duplicate.name duplicate.span)
        | none => match bindLocalsWithProof names state with
          | .error error => .error error
          | .ok binding =>
            let nestedVisible := names.map (·.name) ++ visible
            match eraseSubjectWithProof depth env
                (.localBody (liftCaptures nestedVisible body) binding.slots nestedVisible
                  (shadowAfter names span after))
                binding.entered with
            | .error error => .error error
            | .ok bodyRun => .ok {
                program := bodyRun.program
                final := bodyRun.final
                evidence := .locals uniqueEq binding.evidence bodyRun.evidence }

    | .localBody items slots visible after => match items with
      | [] =>
        if trackedEq : (!state.untracked || !state.stack.any (cleanupCandidate slots)) = true then
          match cleanupWithProof slots state with
          | .error error => .error error
          | .ok cleaned => .ok {
              program := cleaned.program
              final := { cleaned.final with stack := restoreParents slots cleaned.final.stack }
              evidence := .localDone trackedEq cleaned.evidence }
        else
          let unused := (slots.find? (fun slot => state.stack.any (fun entry =>
            cleanupCandidate slots entry && (entry.slot.map (·.id) == some slot.id)))).getD
              (slots.head?.getD { id := 0, name := "local", usage := .many, origin := emptySpan })
          .error (.untrackedStack unused.name unused.origin state.lostAt)
      | item :: rest => match item with
        | .word name localSpan =>
          if activeEq : slots.any (fun slot => slot.name == name) || visible.contains name then
            if untrackedEq : state.untracked = true then .error (.untrackedStack name localSpan state.lostAt) else
            have trackedEq : state.untracked = false := by simpa using untrackedEq
            match resolveSlotWithProof name localSpan state.stack with
            | .error error => .error error
            | .ok selected =>
              let count := useCount slots selected.slot name rest after
              let proceed (linearOnce : selected.slot.usage = .linear → count = 1) :=
                let copies := demandCopies selected.slot name count state
                match depthEq : state.stack.findIdx? (isFocusTarget selected.slot.id) with
                | none => .error (.unboundLocal name localSpan)
                | some position =>
                match focusEq : focusAtoms (selectedId selected.slot copies) localSpan
                    (spliceCopies position copies state.stack) with
                | .error error => .error error
                | .ok (focusDepth, focused) =>
                  let next := demandState selected.slot state focused copies
                  match eraseSubjectWithProof depth env (.localBody rest slots visible after) next with
                  | .error error => .error error
                  | .ok tail => .ok {
                      program := demandProgram localSpan position copies focusDepth ++
                        tail.program
                      final := tail.final
                      evidence := by
                        exact .select activeEq trackedEq selected.evidence linearOnce
                          (.expand (demandCopies_correct selected.slot name count state) depthEq
                            (focusAtoms_correct _ _ _ focusEq)
                            (demandState_correct selected.slot state focused copies))
                          tail.evidence }
              match usageEq : selected.slot.usage with
              | .many => proceed (by
                  intro linear
                  have impossible : Usage.many = Usage.linear := usageEq.symm.trans linear
                  cases impossible)
              | .linear =>
                if copied : count > 1 then
                  let useSpan := match demandSpans name (rest ++ after.flatten) with
                    | span :: _ => span
                    | [] => localSpan
                  .error (.linearCopy name useSpan (some localSpan))
                else proceed (by
                  intro _
                  have positive : 0 < count := by
                    dsimp [count, useCount]
                    split <;> omega
                  exact Nat.le_antisymm (Nat.le_of_not_gt copied) positive)
          else match resolvedEq : env.word name with
            | none => .error (.unboundLocal name localSpan)
            | some _ => match eraseSubjectWithProof depth env (.item (.word name localSpan) visible (rest :: after))
                state with
              | .error error => .error error
              | .ok head => match eraseSubjectWithProof depth env (.localBody rest slots visible after)
                  head.final with
                | .error error => .error error
                | .ok tail => .ok {
                    program := head.program ++ tail.program
                    final := tail.final
                    evidence := .globalWord (by
                      let active := slots.any (fun slot => slot.name == name) || visible.contains name
                      have inactive : active = false := by
                        cases value : active with
                        | false => rfl
                        | true => exact False.elim (activeEq value)
                      exact inactive) head.evidence tail.evidence }
        | .literal literal span =>
          match eraseSubjectWithProof depth env (.item (.literal literal span) visible (rest :: after)) state with
          | .error error => .error error
          | .ok head => match eraseSubjectWithProof depth env (.localBody rest slots visible after)
              head.final with
            | .error error => .error error
            | .ok tail => .ok {
                program := head.program ++ tail.program
                final := tail.final
                evidence := .ordinary trivial head.evidence tail.evidence }
        | .atom name span =>
          match eraseSubjectWithProof depth env (.item (.atom name span) visible (rest :: after)) state with
          | .error error => .error error
          | .ok head => match eraseSubjectWithProof depth env (.localBody rest slots visible after)
              head.final with
            | .error error => .error error
            | .ok tail => .ok {
                program := head.program ++ tail.program
                final := tail.final
                evidence := .ordinary trivial head.evidence tail.evidence }
        | .primitive name span =>
          match eraseSubjectWithProof depth env (.item (.primitive name span) visible (rest :: after)) state with
          | .error error => .error error
          | .ok head => match eraseSubjectWithProof depth env (.localBody rest slots visible after)
              head.final with
            | .error error => .error error
            | .ok tail => .ok {
                program := head.program ++ tail.program
                final := tail.final
                evidence := .ordinary trivial head.evidence tail.evidence }
        | .quotation body span =>
          match eraseSubjectWithProof depth env (.item (.quotation body span) visible (rest :: after)) state with
          | .error error => .error error
          | .ok head => match eraseSubjectWithProof depth env (.localBody rest slots visible after)
              head.final with
            | .error error => .error error
            | .ok tail => .ok {
                program := head.program ++ tail.program
                final := tail.final
                evidence := .ordinary trivial head.evidence tail.evidence }
        | .locals names body span =>
          match eraseSubjectWithProof depth env (.item (.locals names body span) visible (rest :: after)) state with
          | .error error => .error error
          | .ok head => match eraseSubjectWithProof depth env (.localBody rest slots visible after)
              head.final with
            | .error error => .error error
              | .ok tail => .ok {
                  program := head.program ++ tail.program
                  final := tail.final
                  evidence := .ordinary trivial head.evidence tail.evidence }
  termination_by structural depth

private def eraseItemsWithProof (depth : Nat) (env : EffectEnv) (items : List Item)
    (state : State) (visible : List String) : Except ErasureError (ItemsRun env items state visible) :=
  eraseSubjectWithProof depth env (.items items visible []) state

private def eraseItemWithProof (depth : Nat) (env : EffectEnv) (item : Item)
    (state : State) (visible : List String) (after : List (List Item)) :
    Except ErasureError (ItemRun env item state visible after) :=
  eraseSubjectWithProof depth env (.item item visible after) state

private def eraseLocalBodyWithProof (depth : Nat) (env : EffectEnv) (items : List Item)
    (state : State) (slots : List Slot) (visible : List String) (after : List (List Item)) :
    Except ErasureError (LocalRun env items state slots visible after) :=
  eraseSubjectWithProof depth env (.localBody items slots visible after) state

private def eraseItems (env : EffectEnv) (items : List Item) (state : State)
    (visible : List String) : Except ErasureError (KernelProgram × State) :=
  eraseItemsWithProof (erasureDepth items) env items state visible |>.map
    (fun run => (run.program, run.final))

private def localDepthWarningsWithFuel (fuel : Nat) (items : List Item) : List LintWarning :=
  match fuel with
  | 0 => []
  | fuel + 1 => match items with
    | [] => []
    | item :: rest =>
      let nested := match item with
        | .quotation body _ => localDepthWarningsWithFuel fuel body
        | .locals _ body _ => localDepthWarningsWithFuel fuel body
        | _ => []
      let current := match item with
        | .locals names _ span => if names.length > 4 then
            [{ code := "LOCAL_DEPTH", span }] else []
        | _ => []
      current ++ nested ++ localDepthWarningsWithFuel fuel rest

private def localDepthWarnings (items : List Item) : List LintWarning :=
  localDepthWarningsWithFuel (itemsFuel items) items

def erase (env : EffectEnv) (effect : StackEffect) (body : List Item) : Except ErasureError ErasureResult :=
  eraseItems env body (initialState effect) [] |>.map (fun (program, _) =>
    { program,
      warnings := localDepthWarnings body ++
        (if longestStructuralRun program > 4 then [{ code := "STACK_JUGGLE", span := effect.span }] else []) })

theorem erase_sound_under (env : EffectEnv) (effect : StackEffect) (body : List Item)
    {result : ErasureResult} (success : erase env effect body = .ok result) :
    ErasesToUnder env effect body result.program := by
  cases runEq : eraseItemsWithProof (erasureDepth body) env body (initialState effect) [] with
  | error error =>
      simp only [erase, eraseItems, runEq, Except.map] at success
      cases success
  | ok run =>
      simp only [erase, eraseItems, runEq, Except.map] at success
      cases success
      exact .run run.evidence

theorem erase_sound (env : EffectEnv) (effect : StackEffect) (body : List Item)
    {result : ErasureResult} (success : erase env effect body = .ok result) :
    ErasesTo body result.program :=
  ⟨env, effect, erase_sound_under env effect body success⟩

end Firth.Elaborator
