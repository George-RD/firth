import elaborator.Firth.Parser
import elaborator.Firth.Types
import Firth.Primitives
import Std.Data.HashMap

namespace Firth.Elaborator

open Firth.Interpreter
open Firth.Elaborator.StackEffect (AType DeclaredValue)

structure LocatedKernel where
  span : Span
  atom : Atom
  childSpans : List Span := []
  children : List LocatedKernel := []
  deriving Repr, BEq

abbrev KernelProgram := List LocatedKernel

/-- What erasure reads from a declared quotation type: how many values the
quotation takes and leaves above its row. -/
structure QuotationShape where
  consumes : Nat
  produces : Nat
  /-- Whether the quotation keeps the stack below its inputs: one row, the
  same on both sides. -/
  exact : Bool
  /-- Whether that stack is the one below the inputs of the word that
  declares the type (its input row, or nothing for a word with no row). The
  word then has to run the quotation on exactly that stack. -/
  anchored : Bool
  /-- Whether that stack is the one the enclosing quotation type runs on, and
  not the word's: `g` in `h:[ ρ1 x:Int -- ρ1 g:[ ρ1 y:Int -- ρ1 z:Int ] ]`. -/
  tied : Bool := false
  /-- Whether it must be used exactly once (`^linear`). -/
  linear : Bool := false
  /-- The rows its two sides name. -/
  rows : Option String × Option String := (none, none)
  /-- The shapes of the quotations among the values it leaves, top first. -/
  leaves : List (Option QuotationShape) := []
  deriving Repr, BEq

mutual
/-- The shape of a quotation type of usage `usage`, written in a word whose
input row is `row`, inside a quotation type that runs on `enclosing`, if inside one. -/
def shapeOfTree (row enclosing : Option String) (usage : Usage) : TypeTree → Option QuotationShape
  | .quotation input output _ =>
      let values (items : List TypeItem) := items.countP fun
        | .value .. => true
        | .row .. => false
      let below := (TypeTree.rowOf input).map (·.1)
      some { consumes := values input, produces := values output
             exact := below == (TypeTree.rowOf output).map (·.1)
             anchored := below == row
             tied := below.isSome && below == enclosing && below != row
             linear := usage == .linear
             rows := (below, (TypeTree.rowOf output).map (·.1))
             leaves := (shapesOfItems row below output).reverse }
  | _ => none

def shapesOfItems (row enclosing : Option String) : List TypeItem → List (Option QuotationShape)
  | [] => []
  | .row .. :: rest => shapesOfItems row enclosing rest
  | .value _ type usage _ :: rest => shapeOfTree row enclosing usage type :: shapesOfItems row enclosing rest
end

/-- The shape of a stack item that is a quotation, in a word whose input row
is `row`. -/
def shapeOfItem (row : Option String) : StackItem → Option QuotationShape
  | .value _ type _ => shapeOfTree row none type.usage type.tree
  | _ => none

/-- How many values a quotation of this shape takes and leaves, when it
leaves the stack below them as it was. -/
def QuotationShape.effect (shape : QuotationShape) : Option (Nat × Nat) :=
  if shape.exact then some (shape.consumes, shape.produces) else none

structure Signature where
  input : List Usage := []
  output : List Usage := []
  /-- For each input and output that is a quotation, what its declared type
  says, top first like `input` and `output`; either list may be shorter. -/
  inputShapes : List (Option QuotationShape) := []
  outputShapes : List (Option QuotationShape) := []
  /-- For each input and output whose type is a type variable, that variable;
  either list may be shorter. The usage in `input` or `output` is then `many`,
  which such an input is not held to: a linear value may stand for it, and
  whether the word may be used at its type is the type checker's to say. -/
  inputVariables : List (Option String) := []
  outputVariables : List (Option String) := []
  /-- Whether the effect keeps the rest of the stack, as `ρ ... -- ρ ...`
  does. One that does not, like `ρ -- ρ2`, can leave a stack of any depth,
  so its input and output counts do not give the depth it leaves
  (`depthChange`). -/
  rowPreserving : Bool := true
  /-- The rows of its input and of its output. -/
  rows : Option String × Option String := (none, none)
  /-- Whether a word with this effect can return. One whose output row is in
  none of its inputs, as in `ρ -- ρ2`, cannot: it would leave a stack of every
  depth. What follows a call of it is never run. -/
  returns : Bool := true
  /-- Whether the effect's input has no row, as `( a b -- r )`: the word
  then takes the whole stack, so no unused local may lie below its inputs. -/
  closed : Bool := false
  deriving Repr, BEq

structure EffectEnv where
  word : String → Option Signature := fun _ => none
  primitive : String → Option Signature := fun _ => none
  /-- The locals to park, by the name that binds each: the quotation such a
  local holds runs only on the stack its block's body runs on
  (`boundSlots`). The pipeline names one here when the type checker found that
  its uses would otherwise need two stacks. -/
  parked : List LocatedName := []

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
  /-- What it declares that it takes, bottom to top: a word's inputs
  (`xs:Seq Int`) or a primitive's. Empty for a stack atom, which takes values
  of any type. -/
  inputs : List DeclaredValue := []
  count : Nat
  /-- The branch's own values it found, bottom to top. -/
  own : List String := []
  /-- Their types, where the walk knows them: a literal's, a local's or
  input's declared type, a word's or primitive's declared output type. -/
  ownTypes : List (Option AType) := []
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
  scope : List (String × Option AType) := []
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
  locals : List (String × Option AType) := []
  type : Option AType := none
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

/-- What checking a word again with an edit came to. Diagnostics only. -/
inductive AfterEdit where
  /-- The word is accepted. -/
  | checks
  /-- The word's next error, as a line and column of the edited source. -/
  | nextError (line column : Nat)
  /-- The check stopped at its limit: the word may be right or not. -/
  | undecided
  deriving Repr, BEq

/-- An edit for a refused `if`: the source from `start` to `stop`,
`written`, becomes `replacement`. `after` is what checking the word with the
edit came to. Diagnostics only. -/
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
  after : AfterEdit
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
the pieces of source that pushed each value, reordered. `after` is what
checking the word with the edit came to. Diagnostics only. -/
structure CallEdit where
  start : Nat
  stop : Nat
  /-- The line `start` is on, and its column when `written` is found more
  than once on the lines the edit spans, as for `BranchEdit`. -/
  line : Nat
  column : Option Nat := none
  written : String
  replacement : String
  after : AfterEdit
  /-- The words whose declared effects checking the edit read. -/
  consulted : List String := []
  /-- For an operation handed fewer values than it takes, the locals the
  edit writes for the inputs missing, bottom to top; empty when the edit
  moves values written after the operation instead. -/
  pushedLocals : List String := []
  /-- Those of `pushedLocals` written just after the operation that the edit
  moves into place, rather than writing them again. -/
  movedLocals : List String := []
  /-- When `pushedLocals` is empty, the values the edit moves, as written. -/
  movedValues : List String := []
  /-- How far checking the edited word got: the stage that refused it
  (`PipelineDiagnostic.stage`) and where in the source as written, as a byte
  offset (the end of the text replaced when that is inside the edit), or
  `none` when it then checks. Where `after` is `undecided`, it says nothing. -/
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
  or a primitive's. -/
  inputs : List DeclaredValue := []
  /-- The values it gets, bottom to top. -/
  values : List String := []
  /-- Their types, where the walk knows them. -/
  types : List (Option AType) := []
  /-- The byte offset where the source that pushed them starts, when each
  value was pushed by its own piece of source. -/
  valuesStart : Option Nat := none
  /-- How many of the values it takes are not on the stack as the body is
  written: `values` is then empty, and `present` names the ones that are,
  bottom to top, with their types in `types`. -/
  missing : Nat := 0
  present : List String := []
  /-- The locals in scope where it is written. -/
  locals : List String := []
  /-- Their types, where the walk knows them. -/
  localTypes : List (String × AType) := []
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
  assignment : List (DeclaredValue × List String) := []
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

/-- `quotation` in the linear reports: the value is a `^linear` quotation
parameter. -/
inductive ErasureError where
  | duplicateLocal (name : String) (span : Span)
  | unboundLocal (name : String) (span : Span)
  | unsupportedCapture (name : String) (span : Span)
  /-- No value where one is needed. `short` is filled where a `locals` block
  names more values than the body can see. -/
  | missingStackValue (span : Span) (short : Option Shortfall)
  /-- A linear local used again at `span`; `first` is its use before, when
  there was one. -/
  | linearCopy (name : String) (span : Span) (first : Option Span) (quotation : Bool := false)
  /-- `dropped`: a `drop` discards it at `span`. -/
  | linearUnused (name : String) (span : Span) (quotation : Bool := false) (dropped : Bool := false)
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
  /-- A linear local that one branch of an `if` uses and the other, at `span`,
  does not, though each path has to use it once. `onTrue` when the true branch
  is the one that does not; `used` is where the other uses it. -/
  | linearBranch (name : String) (span : Span) (onTrue : Bool) (used : Span) (quotation : Bool := false)
  /-- An `if` in a block, after two quotations, with nothing below them but
  the block's `locals` that are not used yet: its condition is missing. -/
  | missingCondition (span : Span) (locals : List String)
  deriving Repr, BEq

/-- A word that a local's name hides: the local, the word's key, the file it
is imported from, if it is, and the line of its definition, or of the stack
effect of an imported one. -/
structure HiddenWord where
  localName : String
  word : String
  source : Option String := none
  line : Nat
  deriving Repr, BEq

structure LintWarning where
  code : String
  span : Span
  hides : Option HiddenWord := none
  deriving Repr, BEq

/-- A local that may be used many times and that no declared type ties to the
caller's stack, and the values the quotation it holds takes and leaves, where
that is known exactly. -/
structure HeldLocal where
  binding : LocatedName
  effect : Option (Nat × Nat)
  deriving Repr, BEq

structure ErasureResult where
  program : KernelProgram
  warnings : List LintWarning := []
  /-- The locals the body binds, those of its quotations included, in the order
  they were met. -/
  held : List HeldLocal := []
  /-- Those of them whose quotation is run on stacks that differ in their depth
  or in where they hold quotations, so that it would need two (`noteRuns`). A
  hint only, which the type checker confirms or not. -/
  split : List LocatedName := []
  /-- The work of checking the program (`workOf`). -/
  work : Nat := 0
  deriving Repr, BEq

/-- What is known of a value that a quotation leaves: what `StackEntry` says
of it. -/
structure Carried where
  usage : Usage
  effect : Option (Nat × Nat) := none
  exact : Bool := false
  lost : Option LostTrack := none
  anchored : Bool := false
  leaves : List Carried := []
  home : Option Nat := none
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
  /-- Whether the local holds an anchored quotation: see
  `StackEntry.anchored`. -/
  anchored : Bool := false
  /-- See `StackEntry.parameter`. -/
  parameter : Option String := none
  /-- See `StackEntry.leaves`. -/
  leaves : List Carried := []
  /-- See `StackEntry.home`. -/
  home : Option Nat := none
  deriving Repr, BEq

structure StackEntry where
  slot : Option Slot := none
  usage : Usage
  /-- For a quotation built in this body: how many values it consumes and
  produces, as inferred when it was erased. -/
  effect : Option (Nat × Nat) := none
  /-- Whether `effect` is the depth change the quotation really makes. It is
  not known to be where its body runs a word that never returns, which counts
  as one that leaves its stack alone: then it is that change when the
  quotation returns at all. -/
  exact : Bool := false
  /-- For a quotation built in this body whose effect is unknown because
  erasing its body lost track of the stack: where that happened. -/
  lost : Option LostTrack := none
  /-- Whether this entry stands for the row of a word's stack effect: the
  caller's values below the word's declared inputs, which the body does not
  know. An anchored quotation runs with this entry next below its inputs. -/
  row : Bool := false
  /-- Whether this is a quotation that runs only on the caller's own stack:
  one the word declares at its input row, one that runs or passes on such a
  quotation, or one a word returned at its own row. The working values
  between its inputs and the caller's stack are moved out of its way when it
  runs (`ErasureRel.anchored`). One marked so that would run anywhere loses
  only the steps that takes. -/
  anchored : Bool := false
  /-- For a quotation with an `effect`: what is known of the values it leaves,
  top first, so that a quotation among them can be run like any other. It may
  be shorter than their number; nothing is known of the rest. -/
  leaves : List Carried := []
  /-- The declared name of the input this is, when it is a `^linear`
  quotation. Diagnostics only. -/
  parameter : Option String := none
  /-- For an anchored quotation that is one only because a local holding it was
  parked: how many quotations out from this body the body is whose stack it
  runs on, 0 for this one. A quotation around that body need not run on its
  own caller's stack for it. `none` for one that a declared type anchors. -/
  home : Option Nat := none
  deriving Repr, BEq

structure State where
  stack : List StackEntry
  nextId : Nat := 0
  /-- Set once a quotation of unknown stack effect has run: from then on the
  tracked stack may not match the real one, so no local may be located. -/
  untracked : Bool := false
  /-- The atom that set `untracked`, for the diagnostic. -/
  lostAt : Option LostTrack := none
  /-- Set once a word has run, directly or inside a quotation, that may never
  return or that leaves a stack of unknown depth (`depthSure`): from then on
  a quotation built here has no exact effect, and two branches of an `if` may
  differ in the depth they seem to leave. -/
  inexact : Bool := false
  /-- Set once an anchored quotation has run, or been passed to a word that
  runs it on its caller's stack: a quotation with this body is anchored. -/
  anchoredRan : Bool := false
  /-- With `anchoredRan`: the farthest `StackEntry.home` of those run, when each
  has one. One whose home is this body does not set `anchoredRan`. -/
  ranHome : Option Nat := none
  /-- Whether this is the body of a quotation, tried with as many values below
  as it turns out to need: one that reaches for more is tried again. -/
  inQuotation : Bool := false
  /-- The names each enclosing `locals` block of this body binds, by the
  block's family, innermost first: such a name means that block's local even
  once the local has been used and moved. -/
  scopes : List (Nat × List String) := []
  deriving Repr, BEq

/-- The stack entry of a local: it carries what is known about the quotation
the local holds (effect, exactness and where it lost track). -/
def slotEntry (slot : Slot) : StackEntry :=
  { slot := some slot, usage := slot.usage, effect := slot.effect, exact := slot.exact,
    lost := slot.lost, anchored := slot.anchored, parameter := slot.parameter
    leaves := slot.leaves, home := slot.home }

/-- What the entry says of its value. -/
def StackEntry.carried (entry : StackEntry) : Carried :=
  { usage := entry.usage, effect := entry.effect, exact := entry.exact, lost := entry.lost
    anchored := entry.anchored, leaves := entry.leaves, home := entry.home }

/-- The stack entry of a value a quotation leaves. -/
def Carried.entry (value : Carried) : StackEntry :=
  { usage := value.usage, effect := value.effect, exact := value.exact, lost := value.lost
    anchored := value.anchored, leaves := value.leaves, home := value.home }

/-- Whether one of `values`, or a value one of them leaves, is an anchored
quotation. -/
def holdsAnchored : List Carried → Bool
  | [] => false
  | ⟨_, _, _, _, anchored, leaves, _⟩ :: rest => anchored || holdsAnchored leaves || holdsAnchored rest

/-- The homes of the anchored quotations among `values` and the values they
leave (`StackEntry.home`). -/
def homesOf : List Carried → List (Option Nat)
  | [] => []
  | ⟨_, _, _, _, anchored, leaves, home⟩ :: rest =>
      (if anchored then [home] else []) ++ homesOf leaves ++ homesOf rest

/-- What is known of `values` once `move` has changed the homes of the
anchored quotations among them and the values they leave. -/
def rehome (move : Nat → Nat) : List Carried → List Carried
  | [] => []
  | ⟨usage, effect, exact, lost, anchored, leaves, home⟩ :: rest =>
      ⟨usage, effect, exact, lost, anchored, rehome move leaves, home.map move⟩ :: rehome move rest

/-- The home of what runs anchored quotations with these homes: the farthest,
and `none` when one of them has none. -/
def farthest : List (Option Nat) → Option Nat
  | [] => some 0
  | home :: rest => home.bind fun home => (farthest rest).map (max home)

/-- Those of `homes` that are not the stack of the body at hand. -/
def outside (homes : List (Option Nat)) : List (Option Nat) :=
  homes.filter (· != some 0)

/-- The most values that one of `values`, or a quotation one of them leaves,
takes. -/
def deepestTake : List Carried → Nat
  | [] => 0
  | ⟨_, effect, _, _, _, leaves, _⟩ :: rest =>
      max (effect.elim 0 (·.1)) (max (deepestTake leaves) (deepestTake rest))

/-- What a declared type says of the values it stands for, given their
shapes. A quotation takes the `extra` values its row starts with too; nothing
is known of its effect without them. One at the word's row is anchored.

One tied to the enclosing quotation runs on the stack that one is run on.
Where that one was returned by a word (`free`) it runs on any stack: both are
then taken to run on the caller's. -/
def declaredValues (extra : Option String → Option Nat) (free : Bool) :
    List (Option QuotationShape) → List Carried
  | [] => []
  | none :: rest => { usage := .many } :: declaredValues extra free rest
  | some ⟨consumes, produces, exact, anchored, tied, linear, rows, leaves⟩ :: rest =>
      let effect := if !exact then none
        else (extra rows.1).map fun extra => (consumes + extra, produces + extra)
      let runsWithInner := leaves.any fun shape => (shape.map (·.tied)).getD false
      { usage := if linear then .linear else .many, effect, exact
        anchored := anchored || (free && (tied || runsWithInner))
        leaves := declaredValues extra free leaves } :: declaredValues extra free rest

def located (span : Span) (atom : Atom) : LocatedKernel := { span, atom }

def emptySpan : Span :=
  { start := { offset := 0, line := 1, column := 1 }, stop := { offset := 0, line := 1, column := 1 } }

private instance : Inhabited ErasureError := ⟨.missingStackValue emptySpan none⟩

def toProgram : KernelProgram → Program
  | [] => .empty
  | x :: xs => .cons x.atom (toProgram xs)

def locatedQuotation (span : Span) (program : KernelProgram) : LocatedKernel :=
  { span, atom := .quotation (toProgram program), childSpans := program.map (·.span), children := program }

def atomList (atom : Atom) (span : Span) : KernelProgram := [located span atom]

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
    | none => if first.usage == .linear then .error (.linearUnused name span first.parameter.isSome)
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
private def applyEffect (effect : Nat × Nat) (leaves : List Carried) (stack : List StackEntry) :
    Option (List StackEntry) :=
  if stack.length < effect.1 then none
  else some ((List.range effect.2).map (fun index =>
      leaves[index]?.elim { usage := .many } Carried.entry) ++
    stack.drop effect.1)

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
private def runKnown (effect : Option (Nat × Nat)) (leaves : List Carried) (stack whole : List StackEntry)
    (wrap : List StackEntry → List StackEntry) : Option (List StackEntry × Bool) :=
  match effect with
  | some effect => (applyEffect effect leaves stack).map (fun next => (wrap next, true))
  | none => some (whole, false)

private def callMove : List StackEntry → Option (List StackEntry × Bool)
  | quotation :: rest => runKnown quotation.effect quotation.leaves rest (quotation :: rest) id
  | [] => none

private def dipMove : List StackEntry → Option (List StackEntry × Bool)
  | quotation :: preserved :: rest =>
      runKnown quotation.effect quotation.leaves rest (quotation :: preserved :: rest) (preserved :: ·)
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

/-- The home of a quotation made of those given, each with whether it is
anchored. -/
def joinHomes (parts : List (Bool × Option Nat)) : Option Nat :=
  if parts.any (·.1) then farthest ((parts.filter (·.1)).map (·.2)) else none

mutual
  /-- What is known of a value that two branches both leave: what they agree
  on. Two quotations with the same effect run alike. The result is anchored
  when one is: the type checker gives both one type, so where one runs only on
  the caller's stack, the value does, and a mark too many costs only steps
  (`StackEntry.anchored`). The same holds of each quotation they leave. -/
  private def joinValues : Carried → Carried → Carried
    | ⟨usage, effect, exact, _, anchored, leaves, home⟩,
        ⟨usage', effect', exact', _, anchored', leaves', home'⟩ =>
        let usage := if usage == .linear || usage' == .linear then .linear else .many
        if effect.isSome && effect == effect' && exact && exact' then
          { usage, effect, exact := true, anchored := anchored || anchored'
            leaves := joinLeaves leaves leaves'
            home := joinHomes [(anchored, home), (anchored', home')] }
        else { usage }

  /-- `joinValues` of the values two quotations leave, top first, as far down
  as something is known of both. -/
  private def joinLeaves : List Carried → List Carried → List Carried
    | value :: rest, value' :: rest' => joinValues value value' :: joinLeaves rest rest'
    | _, _ => []
end

/-- What is known of the values an `if` leaves on `rest`. A branch that takes
fewer values than the other leaves the ones between as they were. -/
private def branchLeaves (rest : List StackEntry) (onTrue onFalse : StackEntry) : List Carried :=
  match branchEffect onTrue.effect onFalse.effect with
  | some (_, left) =>
      let after (branch : StackEntry) : List Carried :=
        ((branch.effect.bind (applyEffect · branch.leaves rest)).getD []).map (·.carried)
      ((after onTrue).zip (after onFalse)).take left |>.map fun (a, b) => joinValues a b
  | none => []

private def ifMove : List StackEntry → Option (List StackEntry × Bool)
  | falseBranch :: trueBranch :: condition :: rest =>
      runKnown (branchEffect trueBranch.effect falseBranch.effect)
        (branchLeaves rest trueBranch falseBranch) rest
        (falseBranch :: trueBranch :: condition :: rest) id
  | _ => none

/-- The effect a quotation body records, unless running it lost track of the stack. -/
def bodyEffect (seedCount : Nat) (final : State) : Option (Nat × Nat) :=
  if final.untracked then none else some (seedCount, final.stack.length)

/-- Where a quotation body lost track of the stack, if it did. -/
def bodyLost (final : State) : Option LostTrack :=
  if final.untracked then final.lostAt else none

private def composeEffect : Option (Nat × Nat) → Option (Nat × Nat) → Option (Nat × Nat)
  | some (i₁, o₁), some (i₂, o₂) => some (i₁ + (i₂ - o₁), o₂ + (o₁ - i₂))
  | _, _ => none

/-- The homes of the anchored quotations the atom `name` runs, but for those
that run on the stack of the body at hand. -/
private def runHomes (name : String) (stack : List StackEntry) : List (Option Nat) :=
  let run : List StackEntry := match name, stack with
    | "call", quotation :: _ | "dip", quotation :: _ => [quotation]
    | "if", falseBranch :: trueBranch :: _ => [falseBranch, trueBranch]
    | _, _ => []
  outside ((run.filter (·.anchored)).map (·.home))

/-- `State.ranHome` once quotations with these homes have run too. -/
def State.homeAfter (state : State) (homes : List (Option Nat)) : Option Nat :=
  joinHomes ((state.anchoredRan, state.ranHome) :: homes.map (true, ·))

/-- What is known of the values the quotation `[ first second ]` leaves: the
second's, and below them those of the first's that the second does not take. -/
private def composeLeaves (first second : StackEntry) : List Carried :=
  match second.effect with
  | some (takes, leaves) =>
      if !first.exact || !second.exact || first.effect.isNone then [] else
      (List.range leaves).map (fun index => (second.leaves[index]?).getD { usage := .many }) ++
        first.leaves.drop takes
  | none => []

private def composeMove : List StackEntry → Option (List StackEntry × Bool)
  | second :: first :: rest =>
      some ({ usage := .many, effect := composeEffect first.effect second.effect,
              exact := first.exact && second.exact,
              lost := first.lost <|> second.lost
              anchored := first.anchored || second.anchored
              leaves := composeLeaves first second
              home := joinHomes [(first.anchored, first.home), (second.anchored, second.home)] } :: rest, true)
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

private def literalAtom : Firth.Elaborator.Literal → Option Firth.Interpreter.Literal := dataLiteral

/-- The effect of a quotation given for an input of `shape`, when it is known
and changes the depth of the stack as `shape` declares, where `shape` says by
how much. The type checker refuses one that changes it by another number of
values. -/
def fittingEffect (shape : QuotationShape) (entry : StackEntry) : Option (Nat × Nat) :=
  entry.effect.filter fun (takes, leaves) =>
    entry.exact && (!shape.exact || takes + shape.produces == leaves + shape.consumes)

/-- The quotations on `stack` that a word takes at its own row, with the
shapes it declares and how far below the top each lies. -/
def rowArguments (signature : Signature) (stack : List StackEntry) :
    List (QuotationShape × StackEntry × Nat) :=
  (signature.inputShapes.zip stack).zipIdx.filterMap fun ((shape, entry), position) =>
    (shape.filter (·.anchored)).map (·, entry, position)

/-- A quotation a word is given, or one that such a quotation leaves: what its
declared type says, and what is known of the value. -/
structure GivenQuotation where
  shape : QuotationShape
  entry : StackEntry

/-- The quotations among values of these shapes, and those that they leave. -/
def givenQuotations : List (Option QuotationShape) → List Carried → List GivenQuotation
  | [], _ => []
  | none :: shapes, values => givenQuotations shapes (values.drop 1)
  | some ⟨consumes, produces, exact, anchored, tied, linear, rows, leaves⟩ :: shapes, values =>
      let entry := values.head?.elim { usage := .many } Carried.entry
      { shape := ⟨consumes, produces, exact, anchored, tied, linear, rows, leaves⟩, entry } ::
        givenQuotations leaves (if entry.exact then entry.leaves else []) ++
        givenQuotations shapes (values.drop 1)

/-- The quotations a word called on `stack` is given. -/
def Signature.given (signature : Signature) (stack : List StackEntry) : List GivenQuotation :=
  givenQuotations signature.inputShapes ((stack.take signature.inputShapes.length).map (·.carried))

/-- A word has only the stacks it was called on and those that its quotations
leave, as it cannot look into a row. These are the rows it can have from a
stack at the row `base`, each with how many more values than `base` it stands
for; `none` when that is not known. A quotation of type `[ ρ a -- ρ2 ]` that
takes 1 value and leaves 3 makes `ρ2` 3 values more than `ρ`.

The flag is off where the quotation that leads there may never return
(`StackEntry.exact`). It is right about the row if it returns. So it is asked
only about a row that no other quotation leads to: another may return where it
does not, with another number of values. -/
def rowHeights (base : Option String) (given : List GivenQuotation) :
    List (Option String × Option (Int × Bool)) :=
  (List.range given.length).foldl (init := [(base, some (0, true))]) fun known _ =>
    given.foldl (init := known) fun known { shape, entry } =>
      match known.lookup shape.rows.1, known.lookup shape.rows.2 with
      | none, _ | _, some (some _) => known
      | some height, reached =>
          let alone := (given.filter (·.shape.rows.2 == shape.rows.2)).length == 1
          let found := do
            let (height, sure) ← height
            let (takes, leaves) ← entry.effect
            if (sure && entry.exact) || alone then
              some (height + shape.consumes - takes + leaves - shape.produces, sure && entry.exact)
            else none
          if found.isNone && reached.isSome then known else (shape.rows.2, found) :: known

/-- How many values of the row `base` the quotations a word is given can reach
when the word runs them: the most that one of them takes beyond those that lie
above that row when it runs, which are the values its type declares and the
ones by which its row is more than `base`. `none` when what one takes is not
known: it can reach any of them. One that may never return takes what its
effect says while it runs, where that fits the declared type. -/
def rowReach (base : Option String) (given : List GivenQuotation) : Option Nat :=
  let heights := rowHeights base given
  given.foldl (init := some 0) fun most { shape, entry } =>
    match heights.lookup shape.rows.1 with
    | none => most
    | some height => do
        let (height, _) ← height
        let (takes, leaves) ← entry.effect
        if shape.exact && takes + shape.produces != leaves + shape.consumes then
          -- The type checker refuses it, unless it never returns.
          if entry.exact then most else none
        else pure (max (← most) (takes - shape.consumes - height).toNat)

/-- `rowReach` of the row a word is called on: the values on `stack`, next
below its inputs, that its quotations can reach. -/
def rowExtra (signature : Signature) (stack : List StackEntry) : Option Nat :=
  rowReach signature.rows.1 (signature.given stack)

/-- How many values more a call of a word leaves of the stack below its inputs
than it found there, when that is known. A word that never returns leaves
none, and is taken to leave them all. -/
def depthChange (signature : Signature) (stack : List StackEntry) : Option Int :=
  if signature.rowPreserving || !signature.returns then some 0
  else ((rowHeights signature.rows.1 (signature.given stack)).lookup signature.rows.2).join.map (·.1)

/-- Whether `depthChange` is known without asking whether the call returns. -/
def depthSure (signature : Signature) (stack : List StackEntry) : Bool :=
  signature.rowPreserving || (signature.returns &&
    ((rowHeights signature.rows.1 (signature.given stack)).lookup signature.rows.2).join.any (·.2))

/-- `rowExtra`, passing over quotations of unknown effect. -/
def knownRowExtra (signature : Signature) (stack : List StackEntry) : Nat :=
  (rowArguments signature stack).foldl (init := 0) fun most (shape, entry, _) =>
    max most ((fittingEffect shape entry).elim 0 fun effect => effect.1 - shape.consumes)

/-- Whether a word given a quotation on `stack` is given an anchored one at
its own row, or one that leaves an anchored one there. -/
def anchoredArgument (signature : Signature) (stack : List StackEntry) : Bool :=
  (rowArguments signature stack).any fun (_, entry, _) => entry.anchored || holdsAnchored entry.leaves

/-- The homes of those quotations, but for the ones that run on the stack of
the body at hand. -/
def argumentHomes (signature : Signature) (stack : List StackEntry) : List (Option Nat) :=
  outside (homesOf ((rowArguments signature stack).map fun (_, entry, _) => entry.carried))

/-- Whether a word returns a quotation at its own row, or one that leaves
such a quotation. -/
def anchoredOutput (signature : Signature) : Bool :=
  holdsAnchored (declaredValues (fun _ => some 0) false signature.outputShapes)

/-- How many values on `stack`, next below its inputs, a word's row starts
with before the caller's own stack, for a word that has to be called there:
one given an anchored quotation at its own row, or one that returns a
quotation at that row, which could not run anywhere else. `none` for any
other word, and for one that only returns such a quotation when what one
given to it takes is not known. A word given an anchored one has to be called
there whatever another one takes; the type checker refuses it if that is more. -/
def rowValues (signature : Signature) (stack : List StackEntry) : Option Nat :=
  if anchoredArgument signature stack then some (knownRowExtra signature stack)
  else if anchoredOutput signature then rowExtra signature stack
  else none

/-- The usage of an output declared as `declared`. Where its type is a variable,
`output`, it is the usage of the value given for that type. -/
def outputUsage (signature : Signature) (stack : List StackEntry) (declared : Usage)
    (output : Option String) : Usage :=
  match output with
  | none => declared
  | some name =>
      if (signature.inputVariables.zip stack).any fun (given, entry) =>
        given == some name && entry.usage == .linear then .linear else declared

/-- The entries a word leaves for its outputs when it is called on `stack`,
top first. A quotation among them has the effect its type declares. One at
the word's own row is anchored, and takes what that row starts with too. One
at another row runs on any stack, as the call chooses that row, unless a
quotation given to the word names it too: then it may be made of that one, and
takes as far below its inputs as that one does. -/
def outputEntries (signature : Signature) (stack : List StackEntry) : List StackEntry :=
  let extra (row : Option String) :=
    if row == signature.rows.1 then rowValues signature stack else rowReach row (signature.given stack)
  -- Arrays, as a word may leave many values.
  let known := (declaredValues extra true signature.outputShapes).toArray
  let variables := signature.outputVariables.toArray
  signature.output.zipIdx.map fun (usage, index) =>
    { (known[index]?.elim { usage } Carried.entry : StackEntry) with
        usage := outputUsage signature stack usage (variables[index]?).join }

private def initialState (effect : StackEffect) : State :=
  let row := rowOfItems effect.input
  { stack := effect.input.reverse.map fun item => match item with
    | .row _ _ => { usage := .many, row := true }
    | .value name type _ => match declaredValues (fun _ => some 0) false [shapeOfItem row item] with
      | value :: _ => { value.entry with
          usage := type.usage
          parameter := if type.usage == .linear && (shapeOfItem row item).isSome then some name else none }
      | [] => { usage := type.usage } }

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

/-- The locals a block binds on `state`. Each holds what is known of its
value, and one in `marked` a quotation that is run only on the stack this body
runs on. Which are marked is free: the type checker holds of the program
made, and a mark only chooses the program. One anchored already stays as it
is. -/
private def boundSlots (marked : List String) (names : List LocatedName) (state : State) : List Slot :=
  let top := bindable names.length state.stack
  let slots : List Slot := (names.zip top.reverse).map (fun (name, entry) =>
    let parked := !entry.anchored && marked.contains name.name
    { id := 0, name := name.name, usage := entry.usage, origin := name.span,
      family := state.nextId,
      restoredId := entry.slot.map (·.id), effect := entry.effect, exact := entry.exact,
      lost := entry.lost, anchored := entry.anchored || parked, parameter := entry.parameter
      leaves := entry.leaves, home := if parked then some 0 else entry.home })
  slots.zip (List.range slots.length) |>.map (fun (slot, index) =>
    { slot with id := state.nextId + index })

/-- A block names values where they sit, so binding emits no code. -/
private def enteredLocalState (marked : List String) (names : List LocatedName) (state : State) : State :=
  let slots := boundSlots marked names state
  let named := slots.reverse.map slotEntry
  { state with
    stack := nameInPlace named state.stack
    nextId := state.nextId + names.length
    scopes := (state.nextId, names.map (·.name)) :: state.scopes }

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

/-- The state after a block that bound `slots`. -/
def leftBlock (slots : List Slot) (state : State) : State :=
  { state with
    stack := restoreParents slots state.stack
    scopes := state.scopes.filter fun (family, _) => !slots.any (·.family == family) }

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
          if candidate.usage == .linear then .error (.linearUnused candidate.name candidate.origin candidate.parameter.isSome)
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

/-- An `if` of two literal quotations, `[ onTrue ] [ onFalse ] if`. -/
structure Branches where
  onTrue : List Item
  onFalse : List Item
  trueSpan : Span
  falseSpan : Span
  span : Span

/-- Where the branches start. The `if`s that stand for one `match` have one
span, so an `if`'s own does not tell it from the others. -/
def Branches.place (branches : Branches) : Nat × Nat :=
  (branches.trueSpan.start.offset, branches.falseSpan.start.offset)

/-- The `if` of two literal quotations that `items` starts with, and what
follows it. -/
def literalIf : List Item → Option (Branches × List Item)
  | .quotation onTrue trueSpan :: .quotation onFalse falseSpan :: .atom "if" span :: rest =>
      some ({ onTrue, onFalse, trueSpan, falseSpan, span }, rest)
  | _ => none

/-- The branches of a literal `if` are left as they are: they run where they
are written, on the stack the locals are on (`ErasureRel.branches`). -/
private def liftCapturesWithFuel (fuel : Nat) (visible : List String) (items : List Item) :
    List Item :=
  match fuel with
  | 0 => items
  | fuel + 1 => match items with
    | [] => []
    | item :: rest => match literalIf (item :: rest) with
      | some (branches, rest) =>
          [.quotation branches.onTrue branches.trueSpan, .quotation branches.onFalse branches.falseSpan,
            .atom "if" branches.span] ++ liftCapturesWithFuel fuel visible rest
      | none => (match item with
          | .quotation body span => closeQuotation visible fuel span body
          | other => [other]) ++ liftCapturesWithFuel fuel visible rest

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

/-- The most values a quotation given by the declared outputs of the words
`items` calls takes. -/
private def outputDepth (fuel : Nat) (env : EffectEnv) (items : List Item) : Nat :=
  match fuel with
  | 0 => 0
  | fuel + 1 => items.foldl (init := 0) fun most item => max most (match item with
    | .word name _ => (env.word name).elim 0 fun signature =>
        deepestTake (declaredValues (fun _ => some 0) true signature.outputShapes)
    | .quotation body _ | .locals _ body _ => outputDepth fuel env body
    | _ => 0)

/-- How many values of unknown kind a quotation with this body is tried
with. The quotations it is given (`known`) or that its words return can take
their inputs from the stack each time an item runs one. -/
private def quotationInferenceFuel (env : EffectEnv) (known : List StackEntry)
    (items : List Item) : Nat :=
  let deepest := max (deepestTake (known.map (·.carried)))
    (outputDepth (itemsFuel items) env items)
  quotationInferenceFuelWithFuel (itemsFuel items) env items + deepest * itemsFuel items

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

/-- How many top values a call with this signature reaches: its inputs and
the values below them that its quotations can reach (`rowExtra`), or the whole
stack when its effect is closed, or what they reach or how many values it
leaves is not known. The unused locals are then all above what it changes. -/
def signatureReach (stack : List StackEntry) (signature : Signature) : Nat :=
  if signature.closed || (depthChange signature stack).isNone then stack.length else
  match rowExtra signature stack with
  | some extra => signature.input.length + extra
  | none => stack.length

/-- What is known of the values on `stack` after a call with this signature:
its outputs, and below them the rest of the stack. A quotation given to it may
have replaced the values it reaches by others of the same types, so of those
only the usage is still known, or by more or fewer values (`depthChange`). When
those come from the one quotation the word was given, they are what that one
leaves. No unused local is among the values reached. Where the depth is not
known, the values from the top down to the last of them are still counted
right: the stack may only hold more or fewer below. -/
def calledStack (signature : Signature) (stack : List StackEntry) : List StackEntry :=
  let count := signature.input.length
  let reached := (stack.drop count).take (signatureReach stack signature - count)
  let replaced := match depthChange signature stack with
    | none | some 0 => reached.map fun entry =>
        if entry.row || hiddenEntry entry then entry
        else { slot := entry.slot, usage := entry.usage, parameter := entry.parameter }
    | some change =>
        let made : List StackEntry := match signature.given stack with
          | [{ shape, entry }] =>
              let (takes, leaves) := entry.effect.getD (0, 0)
              ((applyEffect (takes, leaves) entry.leaves
                (List.replicate (max takes (shape.consumes + reached.length)) { usage := .many })).getD []).drop
                  shape.produces
          | _ => List.replicate (reached.length + change).toNat { usage := .many }
        made ++ reached.filter (·.row)
  outputEntries signature stack ++ replaced ++ stack.drop (max count (signatureReach stack signature))

/-- Whether, after a call in a quotation's body, how many values that body
takes or leaves is not known: a quotation given to the word has an unknown
effect. -/
def losesDepth (signature : Signature) (state : State) : Bool :=
  state.inQuotation && ((depthChange signature state.stack).isNone ||
    (!signature.closed && (rowExtra signature state.stack).isNone))

/-- Whether an input takes a value of this usage. A `^linear` quotation given
for one that may be used many times is left to the type checker, which names
the input, and so is a value given for a type variable. -/
def misusesInput (signature : Signature) (stack : List StackEntry) : Bool :=
  (signature.input.zip (stack.take signature.input.length)).zipIdx.any
    fun ((expected, actual), position) => expected == .many && actual.usage == .linear &&
      (signature.inputShapes[position]?).join.isNone && (signature.inputVariables[position]?).join.isNone

inductive AppliesSignature (name : String) (span : Span) (signature : Signature) (state : State) :
    State → Prop where
  | apply
      (enough : signature.input.length ≤ state.stack.length)
      (clear : hiddenIn (signatureReach state.stack signature) state.stack = none)
      (compatible : misusesInput signature state.stack = false) :
      AppliesSignature name span signature state
        { state with
          stack := calledStack signature state.stack
          untracked := state.untracked || losesDepth signature state
          lostAt := if state.untracked || !losesDepth signature state then state.lostAt
            else some { atom := name, span }
          inexact := state.inexact || !depthSure signature state.stack
          anchoredRan := state.anchoredRan || !(argumentHomes signature state.stack).isEmpty ||
            anchoredOutput signature
          ranHome := if anchoredOutput signature then none
            else state.homeAfter (argumentHomes signature state.stack) }

/-- Binding, with any of the names marked (`boundSlots`). -/
inductive BindsLocals (names : List LocatedName) (state : State) : State → List Slot → Prop where
  | bind {marked : List String} (enough : names.length ≤ (bindable names.length state.stack).length) :
      BindsLocals names state (enteredLocalState marked names state) (boundSlots marked names state)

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
      slot.exact slot.lost slot.anchored slot.parameter slot.leaves slot.home)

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
            slot.exact slot.lost slot.anchored slot.parameter slot.leaves slot.home))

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

/-- `program` run under the top `count` values: `[ [ program ] dip ] dip`... -/
def dipWrap (span : Span) : Nat → KernelProgram → KernelProgram
  | 0, program => program
  | count + 1, program => [locatedQuotation span (dipWrap span count program)] ++ atomList .dip span

/-- Moves the `count` values below the top `reach` ones to the top, in the
same order. -/
def parkProgram (span : Span) (reach count : Nat) : KernelProgram :=
  (List.replicate count (focusProgram span (reach + count - 1))).flatten

/-- Moves the `results` values below the top `count` ones back to the top,
in the same order. -/
def restoreProgram (span : Span) (count results : Nat) : KernelProgram :=
  parkProgram span count results

/-- An item run with `count` values moved out from between its inputs and
the caller's stack. When only unused locals were moved they stay on top:
they are names, not values the body can see. -/
def anchoredProgram (span : Span) (reach count results : Nat) (values : Bool)
    (program : KernelProgram) : KernelProgram :=
  parkProgram span reach count ++ dipWrap span count program ++
    (if values then restoreProgram span count results else [])

/-- Turns the quotation on top, which takes and leaves `effect`, into one that
runs it beneath the `extra` values lying next below those it takes. -/
def deepenProgram (span : Span) (effect : Nat × Nat) (extra : Nat) : KernelProgram :=
  atomList .quote span ++
    [locatedQuotation span
      (anchoredProgram span (1 + effect.1) extra effect.2 true (atomList .call span))] ++
    atomList .compose span

/-- `compose`, where one of the two quotations is anchored. What it leaves
runs on the caller's stack, but one of them then runs with values of the
other's between its inputs and that stack: the second with those the first
leaves and it does not take, or the first with those the second takes and it
does not leave. An anchored one is first wrapped in a quotation that moves
them out of its way. -/
def composeProgram (span : Span) (stack : List StackEntry) : KernelProgram :=
  let plain := atomList .compose span
  match stack with
  | second :: first :: _ =>
      if !first.exact || !second.exact then plain else
      match first.effect, second.effect with
      | some firstEffect, some secondEffect =>
          if second.anchored && secondEffect.1 < firstEffect.2 then
            deepenProgram span secondEffect (firstEffect.2 - secondEffect.1) ++ plain
          else if first.anchored && firstEffect.2 < secondEffect.1 then
            atomList .swap span ++ deepenProgram span firstEffect (secondEffect.1 - firstEffect.2) ++
              atomList .swap span ++ plain
          else plain
      | _, _ => plain
  | _ => plain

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
        { state with stack := { usage := a.usage, effect := some (0, 1), exact := true
                                leaves := [a.carried] } :: rest }
  | dip {span : Span} {state : State} {next : List StackEntry} {exact : Bool}
      (moved : dipMove state.stack = some (next, exact)) :
      ErasesAtomTo "dip" span state (atomList .dip span)
        { state with
          stack := next
          untracked := state.untracked || !exact
          lostAt := lostAfter state exact "dip" span
          inexact := state.inexact || runInexact "dip" state.stack
          anchoredRan := state.anchoredRan || !(runHomes "dip" state.stack).isEmpty
          ranHome := state.homeAfter (runHomes "dip" state.stack) }
  | call {span : Span} {state : State} {next : List StackEntry} {exact : Bool}
      (moved : callMove state.stack = some (next, exact)) :
      ErasesAtomTo "call" span state (atomList .call span)
        { state with
          stack := next
          untracked := state.untracked || !exact
          lostAt := lostAfter state exact "call" span
          inexact := state.inexact || runInexact "call" state.stack
          anchoredRan := state.anchoredRan || !(runHomes "call" state.stack).isEmpty
          ranHome := state.homeAfter (runHomes "call" state.stack) }
  | compose {span : Span} {state : State} {next : List StackEntry} {exact : Bool}
      (moved : composeMove state.stack = some (next, exact)) :
      ErasesAtomTo "compose" span state (composeProgram span state.stack)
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
          inexact := state.inexact || runInexact "if" state.stack
          anchoredRan := state.anchoredRan || !(runHomes "if" state.stack).isEmpty
          ranHome := state.homeAfter (runHomes "if" state.stack) }

private def NonWord : Item → Prop
  | .word _ _ => False
  | _ => True

/-- Items that take values from the stack, and so may need to run beneath
unused locals sitting on top of it. -/
def itemSpan : Item → Span
  | .literal _ span | .word _ span | .atom _ span | .primitive _ span
  | .quotation _ span | .locals _ _ span | .matchOn _ _ _ span => span

def takesValues : Item → Bool
  | .atom .. | .word .. | .primitive .. => true
  | _ => false

/-- How many top values an item reaches. -/
def itemReach (env : EffectEnv) (stack : List StackEntry) : Item → Nat
  | .atom name _ => atomReach name stack
  | .word name _ => ((env.word name).map (signatureReach stack)).getD 0
  | .primitive name _ => ((env.primitive name).map (signatureReach stack)).getD 0
  | _ => 0

/-- How many top values an item reaches when it runs an anchored quotation,
or calls a word on the caller's own stack (`rowValues`): that stack has to
lie next below them. `none` when it does neither, or when what the quotation
takes is not known exactly. -/
def anchoredReach (env : EffectEnv) (stack : List StackEntry) : Item → Option Nat
  | .atom "call" _ => match stack with
      | quotation :: _ =>
          if quotation.anchored && quotation.exact then quotation.effect.map (1 + ·.1) else none
      | _ => none
  | .atom "dip" _ => match stack with
      | quotation :: _ :: _ =>
          if quotation.anchored && quotation.exact then quotation.effect.map (2 + ·.1) else none
      | _ => none
  | .atom "if" _ => match stack with
      | falseBranch :: trueBranch :: _ =>
          if (falseBranch.anchored || trueBranch.anchored) && falseBranch.exact && trueBranch.exact
          then (branchEffect trueBranch.effect falseBranch.effect).map (3 + ·.1) else none
      | _ => none
  | .word name _ => (env.word name).bind (wordReach stack)
  | .primitive name _ => (env.primitive name).bind (wordReach stack)
  | _ => none
where
  wordReach (stack : List StackEntry) (signature : Signature) : Option Nat :=
    if signature.closed || !signature.returns || (depthChange signature stack).isNone then none else
    (rowValues signature stack).map (signature.input.length + ·)

/-- An anchored quotation the item runs, or gives to a word, that takes fewer
values than the stack it will run on has above the caller's: the other branch
of an `if` takes more, the word declares that it gives it more, or another
quotation given to the word reaches further. How far below the top it lies,
what it takes and leaves, and how many values are in its way. -/
def shallowQuotation (env : EffectEnv) (stack : List StackEntry) :
    Item → Option (Nat × (Nat × Nat) × Nat)
  | .atom "if" _ => match stack with
      | falseBranch :: trueBranch :: _ =>
          if !falseBranch.exact || !trueBranch.exact then none else
          (branchEffect trueBranch.effect falseBranch.effect).bind fun (deepest, _) =>
            [falseBranch, trueBranch].zipIdx.findSome? fun (branch, position) =>
              shallow branch position deepest
      | _ => none
  | .word name _ => (env.word name).bind (inCall stack)
  | .primitive name _ => (env.primitive name).bind (inCall stack)
  | _ => none
where
  shallow (entry : StackEntry) (position deepest : Nat) : Option (Nat × (Nat × Nat) × Nat) :=
    (entry.effect.filter fun effect => entry.anchored && effect.1 < deepest).map
      fun effect => (position, effect, deepest - effect.1)
  inCall (stack : List StackEntry) (signature : Signature) : Option (Nat × (Nat × Nat) × Nat) :=
    if signature.closed || !signature.returns || (depthChange signature stack).isNone then none else
    (rowArguments signature stack).findSome? fun (shape, entry, position) =>
      (fittingEffect shape entry).bind fun _ =>
        shallow entry position (shape.consumes + knownRowExtra signature stack)

/-- The quotation `position` places down after `deepenProgram`: it takes
`extra` values more, and leaves them as they were. Those a branch of an `if`
takes are on the stack below the condition, so what is known of them is known
of the values it leaves. -/
def deepenedStack (item : Item) (stack : List StackEntry) (position extra : Nat) : List StackEntry :=
  stack.modify position fun entry =>
    match entry.effect with
    | none => entry
    | some (takes, leaves) =>
        let own := (List.range leaves).map fun index => (entry.leaves[index]?).getD { usage := .many }
        let kept := match item with
          | .atom "if" _ => ((stack.drop (3 + takes)).take extra).map (·.carried)
          | _ => []
        { entry with effect := some (takes + extra, leaves + extra), leaves := own ++ kept }

/-- `anchoredReach`, with how many values lie between what the item reaches
and the caller's stack, when there are any. Within a quotation's body, the
caller's stack is the one the quotation runs on. -/
def anchoredGap (env : EffectEnv) (stack : List StackEntry) (item : Item) : Option (Nat × Nat) :=
  (anchoredReach env stack item).bind fun reach =>
    let caller := (stack.findIdx? (·.row)).getD stack.length
    if reach < caller then some (reach, caller - reach) else none

/-- Whether the values moved are not all unused locals. -/
def movedValues (reach count : Nat) (stack : List StackEntry) : Bool :=
  ((stack.drop reach).take count).any (!hiddenEntry ·)

/-- How many values the item left above the caller's stack. -/
def anchoredResults (reach count : Nat) (state next : State) : Nat :=
  next.stack.length - (state.stack.length - reach - count)

/-- The state after `anchoredProgram`. -/
def anchoredState (reach count : Nat) (state next : State) : State :=
  let moved := (state.stack.drop reach).take count
  let results := anchoredResults reach count state next
  { next with stack :=
      if movedValues reach count state.stack then
        next.stack.take results ++ moved ++ next.stack.drop results
      else moved ++ next.stack }

/-- The values a closure (`closeQuotation`) pushes for its body, top first,
when `stack` holds the quotation that pushes them: its block then knows what
each local holds, such as the effect of a quotation. Empty for any other
quotation. A closure's names have the span of the quotation itself, which no
name written in a source has. -/
def closureSeeds (body : List Item) (span : Span) (stack : List StackEntry) : List StackEntry :=
  match body, stack with
  | [.locals names _ blockSpan], pushing :: _ =>
      if blockSpan == span && names.all (·.span == span) && pushing.exact &&
          pushing.effect == some (0, names.length) && pushing.leaves.length == names.length then
        -- They run on the stacks they ran on, one body further out.
        (rehome (· + 1) pushing.leaves).map Carried.entry
      else []
  | _, _ => []

/-- What is known of a quotation whose body, erased on `seeds` values, ended
in `final`. One that leaves a quotation tied to the stack it runs on itself
is anchored with it, so that both run on one stack. -/
def quotationEntry (seeds : Nat) (final : State) : StackEntry :=
  let left := final.stack.map (·.carried)
  let tied := (homesOf left).contains (some 0)
  { usage := .many, effect := bodyEffect seeds final, exact := !final.inexact
    lost := bodyLost final, anchored := final.anchoredRan || tied
    leaves := if final.untracked || final.inexact then [] else rehome (· - 1) left
    home := joinHomes [(final.anchoredRan, final.ranHome.map (· - 1)), (tied, some 0)] }

/-! ## `if` in place

Both branches of `[ a ] [ b ] if` are erased from the stack that is left once
the condition is taken, so a branch uses the locals where they are. A branch
starts by dropping the locals that neither it nor the code after the `if`
uses, and both must leave the locals still to be used in the same places. -/

/-- The unused locals of `stack` that neither `items` nor what follows them,
`after`, uses. A local whose name an inner block binds again can be named only
after that block, and is kept. -/
private def deadLocals (state : State) (items : List Item) (after : List (List Item)) : List Slot :=
  state.stack.filterMap fun entry => entry.slot.filter fun slot =>
    slot.available &&
      !state.scopes.any (fun (family, names) => family > slot.family && names.contains slot.name) &&
      demandCount slot.name items == 0 && after.all (demandCount slot.name · == 0)

/-- The state a branch starts in: the condition, which lies `depth` places
down, is taken. -/
def branchState (depth nextId : Nat) (state : State) : State :=
  { state with stack := state.stack.eraseIdx depth, nextId }

/-- Moves the value `depth` places down to the top. -/
def rollEntry (stack : List StackEntry) (depth : Nat) : List StackEntry :=
  match stack[depth]? with
  | some entry => entry :: stack.eraseIdx depth
  | none => stack

def rollEntries (moves : List Nat) (stack : List StackEntry) : List StackEntry :=
  moves.foldl rollEntry stack

def rollProgram (span : Span) (moves : List Nat) : KernelProgram :=
  moves.flatMap (focusProgram span)

/-- What `program` costs on a path that is as long as it can be, where `side`
says which of the quotations at two places is run. A quotation is taken to be
run once wherever it is written, and of two written one after the other, the
branches of an `if`, one is. Calls cost one: what they run is the same
wherever they are written. -/
private def pathCostWithFuel (fuel : Nat) (side : Span × Span → Option Bool) (program : KernelProgram) : Nat :=
  match fuel with
  | 0 => 0
  | fuel + 1 => match program with
    | [] => 0
    | [last] => match last.atom with
        | .quotation _ => 1 + pathCostWithFuel fuel side last.children
        | _ => 1
    | first :: second :: rest => match first.atom, second.atom with
        | .quotation _, .quotation _ =>
            let onTrue := pathCostWithFuel fuel side first.children
            let onFalse := pathCostWithFuel fuel side second.children
            let branch := match side (first.span, second.span) with
              | some true => onTrue
              | some false => onFalse
              | none => max onTrue onFalse
            2 + branch + pathCostWithFuel fuel side rest
        | .quotation _, _ =>
            1 + pathCostWithFuel fuel side first.children + pathCostWithFuel fuel side (second :: rest)
        | _, _ => 1 + pathCostWithFuel fuel side (second :: rest)

private partial def kernelSize (program : KernelProgram) : Nat :=
  program.foldl (init := 1) fun size item => size + 1 + kernelSize item.children

/-- Whether neither way through the `if` with these branches costs more in
`one` than in `other`. -/
private def costsNoMore (branches : Branches) (one other : KernelProgram) : Bool :=
  [true, false].all fun branch =>
    let cost (program : KernelProgram) := pathCostWithFuel (kernelSize program)
      (fun place => if place == (branches.trueSpan, branches.falseSpan) then some branch else none) program
    cost one ≤ cost other

/-- What is where on `stack`: a local still to be used by its identity, and
any other value by its place among those the body can see. -/
private def stackLayout (stack : List StackEntry) : List (Bool × Nat) :=
  (stack.foldl (init := (([] : List (Bool × Nat)), 0)) fun (found, seen) entry =>
    match entry.slot.filter (·.available) with
    | some slot => ((true, slot.id) :: found, seen)
    | none => ((false, seen) :: found, seen + 1)).1.reverse

/-- The fewest moves to the top that turn the layout `current` into `wanted`.
What is not moved keeps its order below what is, so the values left alone are
the longest end of `wanted` that is already in that order. -/
private def movesBetween (current wanted : List (Bool × Nat)) : List Nat :=
  let moved := ((List.range (wanted.length + 1)).find? fun count =>
    (wanted.drop count).isSublist current).getD wanted.length
  ((wanted.take moved).reverse.foldl (init := (([] : List Nat), current)) fun (moves, layout) place =>
    match layout.idxOf? place with
    | some depth => (depth :: moves, place :: layout.eraseIdx depth)
    | none => (moves, layout)).1.reverse

/-- The moves at the end of the true and of the false branch that leave the
locals in the same places: in one branch only, the one that needs fewer. -/
private def joinMoves (onTrue onFalse : List StackEntry) : List Nat × List Nat :=
  let (first, second) := (stackLayout onTrue, stackLayout onFalse)
  if first == second then ([], []) else
  let (inTrue, inFalse) := (movesBetween first second, movesBetween second first)
  if inFalse.length ≤ inTrue.length then ([], inFalse) else (inTrue, [])

/-- What is known of the stack two branches leave, when each leaves as many
values as the other and the same unused locals in the same places. -/
private def joinStacks : List StackEntry → List StackEntry → Option (List StackEntry)
  | [], [] => some []
  | first :: rest, second :: rest' =>
      let joined := match hiddenEntry first, hiddenEntry second with
        | true, true => if first.slot.map Slot.id == second.slot.map Slot.id then some first else none
        | false, false =>
            if first == second then some first
            else some { (joinValues first.carried second.carried).entry with row := first.row && second.row }
        | _, _ => none
      joined.bind fun entry => (joinStacks rest rest').map (entry :: ·)
  | _, _ => none

/-- The state after an `if` whose branches ended in `onTrue` and `onFalse`,
where `stack` is what both leave. -/
def joinedState (state onTrue onFalse : State) (stack : List StackEntry) : State :=
  { state with
    stack, nextId := onFalse.nextId
    inexact := onTrue.inexact || onFalse.inexact
    anchoredRan := onTrue.anchoredRan || onFalse.anchoredRan
    ranHome := joinHomes [(onTrue.anchoredRan, onTrue.ranHome), (onFalse.anchoredRan, onFalse.ranHome)] }

/-- Whether the stack after an `if` is not known: a branch ran a quotation of
unknown effect, or one with a word that may change the depth ran and the two
leave different numbers of values. -/
def losesBranches (onTrue onFalse : State) : Bool :=
  onTrue.untracked || onFalse.untracked ||
    (onTrue.stack.length != onFalse.stack.length && (onTrue.inexact || onFalse.inexact))

/-- The state after such an `if`, as after a `call` of unknown effect: the
stack as it was with the quotations and the condition, less the locals that
nothing after it uses, and no local may be located from here on. -/
private def lostState (state : State) (span : Span) (after : List (List Item)) (depth : Nat)
    (onTrue onFalse : State) : State :=
  let start := branchState depth state.nextId state
  let dead := deadLocals start [] after
  { joinedState state onTrue onFalse
      (List.replicate 3 { usage := .many } ++ start.stack.filter fun entry => !cleanupCandidate dead entry) with
    untracked := true
    lostAt := ((if onTrue.untracked then onTrue.lostAt else none) <|>
      (if onFalse.untracked then onFalse.lostAt else none)) <|> some { atom := "if", span } }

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
  /-- An `if` with its two literal quotations. -/
  | branches (branches : Branches) (visible : List String) (after : List (List SurfaceItem))

inductive ErasureRel (env : EffectEnv) :
    ErasureSubject → ScopeState → KernelProgram → ScopeState → Prop where
  | nil {state : ScopeState} {visible : List String} {after : List (List Item)} :
      ErasureRel env (.items [] visible after) state [] state
  | cons {item : Item} {rest : List Item} {state next final : State}
      {visible : List String} {after : List (List Item)} {head tail : KernelProgram}
      (itemRun : ErasureRel env (.item item visible (rest :: after)) state head next)
      (restRun : ErasureRel env (.items rest visible after) next tail final) :
      ErasureRel env (.items (item :: rest) visible after) state (head ++ tail) final
  | itemsIf {items rest : List Item} {branches : Branches} {state next final : State}
      {visible : List String} {after : List (List Item)} {head tail : KernelProgram}
      (found : literalIf items = some (branches, rest))
      (ifRun : ErasureRel env (.branches branches visible (rest :: after)) state head next)
      (restRun : ErasureRel env (.items rest visible after) next tail final) :
      ErasureRel env (.items items visible after) state (head ++ tail) final
  | literal {literal : Located Literal} {span : Span} {value : Firth.Interpreter.Literal}
      {state : State} {visible : List String} {after : List (List Item)}
      (translated : literalAtom literal.value = some value) :
      ErasureRel env (.item (.literal literal span) visible after) state (atomList (.lit value) span)
        { state with stack := { usage := .many } :: state.stack }
  | word {name : String} {span : Span} {signature : Signature} {state next : State}
      {visible : List String} {after : List (List Item)}
      (resolved : env.word name = some signature)
      (applied : AppliesSignature name span signature state next) :
      ErasureRel env (.item (.word name span) visible after) state (atomList (.word name) span) next
  | primitive {name : String} {span : Span} {signature : Signature} {state next : State}
      {visible : List String} {after : List (List Item)}
      (resolved : env.primitive name = some signature)
      (applied : AppliesSignature name span signature state next) :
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
  /-- An anchored quotation runs on the caller's own stack, so the values
  the body has put between that stack and what the item takes (`count` of
  them, unused locals included) are moved to the top, where the item runs
  beneath them, and what it leaves is put back above them. -/
  | anchored {item : Item} {span : Span} {state next : State} {visible : List String}
      {after : List (List Item)} {reach count : Nat} {program : KernelProgram}
      (gap : anchoredGap env state.stack item = some (reach, count))
      (itemRun : ErasureRel env (.item item visible after)
        { state with stack := state.stack.take reach ++ state.stack.drop (reach + count) }
        program next) :
      ErasureRel env (.item item visible after) state
        (anchoredProgram span reach count (anchoredResults reach count state next)
          (movedValues reach count state.stack) program)
        (anchoredState reach count state next)
  /-- An anchored quotation the item runs or passes on, that takes fewer
  values than will lie above the caller's stack when it runs, is first wrapped
  in one that runs it beneath them (`shallowQuotation`). -/
  | deepened {item : Item} {span : Span} {state next : State} {visible : List String}
      {after : List (List Item)} {position extra : Nat} {effect : Nat × Nat} {program : KernelProgram}
      (found : shallowQuotation env state.stack item = some (position, effect, extra))
      (itemRun : ErasureRel env (.item item visible after)
        { state with stack := deepenedStack item state.stack position extra } program next) :
      ErasureRel env (.item item visible after) state
        (dipWrap span position (deepenProgram span effect extra) ++ program) next
  /-- `seeds` is the stack the body is taken to start on: values of unknown
  kind, or the values a closure pushes for its body (`closureSeeds`). -/
  | quotation {body : List Item} {span : Span} {state bodyFinal : State}
      {visible : List String} {after : List (List Item)} {program : KernelProgram}
      {seeds : List StackEntry}
      (closed : captureIn visible body = none)
      (bodyRun : ErasureRel env (.items body visible []) { stack := seeds, inQuotation := true } program bodyFinal) :
      ErasureRel env (.item (.quotation body span) visible after) state [locatedQuotation span program]
        { state with stack := quotationEntry seeds.length bodyFinal :: state.stack }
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
        (leftBlock slots cleaned)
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
  | bodyIf {items rest : List Item} {branches : Branches} {state next final : State}
      {slots : List Slot} {visible : List String} {after : List (List Item)} {head tail : KernelProgram}
      (found : literalIf items = some (branches, rest))
      (ifRun : ErasureRel env (.branches branches visible (rest :: after)) state head next)
      (restRun : ErasureRel env (.localBody rest slots visible after) next tail final) :
      ErasureRel env (.localBody items slots visible after) state (head ++ tail) final
  /-- The condition, the first value the body can see, is brought above any
  unused locals on top of it. Each branch is then erased from the stack below
  it, as the rest of a block that binds nothing: it drops the locals nothing
  uses from here on, runs, and moves the locals still to be used where the
  other branch has them. Neither quotation captures anything. -/
  | branches {branches : Branches} {visible : List String} {after : List (List Item)}
      {state trueStart trueFinal falseStart falseFinal : State} {depth : Nat} {condition : StackEntry}
      {trueDrops trueProgram falseDrops falseProgram : KernelProgram} {trueMoves falseMoves : List Nat}
      {stack : List StackEntry}
      (tracked : state.untracked = false)
      (tested : state.stack[depth]? = some condition)
      (above : (state.stack.take depth).all hiddenEntry = true)
      (trueClean : CleansLocals (deadLocals (branchState depth state.nextId state) branches.onTrue after)
        (branchState depth state.nextId state) trueDrops trueStart)
      (trueRun : ErasureRel env (.localBody (liftCaptures visible branches.onTrue) [] visible after)
        trueStart trueProgram trueFinal)
      (falseClean : CleansLocals (deadLocals (branchState depth trueFinal.nextId state) branches.onFalse after)
        (branchState depth trueFinal.nextId state) falseDrops falseStart)
      (falseRun : ErasureRel env (.localBody (liftCaptures visible branches.onFalse) [] visible after)
        falseStart falseProgram falseFinal)
      (exact : losesBranches trueFinal falseFinal = false)
      (joined : joinStacks (rollEntries trueMoves trueFinal.stack) (rollEntries falseMoves falseFinal.stack)
        = some stack) :
      ErasureRel env (.branches branches visible after) state
        (focusProgram branches.span depth ++
          [locatedQuotation branches.trueSpan
              (trueDrops ++ trueProgram ++ rollProgram branches.span trueMoves),
            locatedQuotation branches.falseSpan
              (falseDrops ++ falseProgram ++ rollProgram branches.span falseMoves)] ++
          atomList .ifThenElse branches.span)
        (joinedState state trueFinal falseFinal stack)
  /-- The same, where the stack after the `if` is not known. No local is used
  from there on, so none has to be in the same place in both. -/
  | branchesLost {branches : Branches} {visible : List String} {after : List (List Item)}
      {state trueStart trueFinal falseStart falseFinal : State} {depth : Nat} {condition : StackEntry}
      {trueDrops trueProgram falseDrops falseProgram : KernelProgram}
      (tracked : state.untracked = false)
      (tested : state.stack[depth]? = some condition)
      (above : (state.stack.take depth).all hiddenEntry = true)
      (trueClean : CleansLocals (deadLocals (branchState depth state.nextId state) branches.onTrue after)
        (branchState depth state.nextId state) trueDrops trueStart)
      (trueRun : ErasureRel env (.localBody (liftCaptures visible branches.onTrue) [] visible after)
        trueStart trueProgram trueFinal)
      (falseClean : CleansLocals (deadLocals (branchState depth trueFinal.nextId state) branches.onFalse after)
        (branchState depth trueFinal.nextId state) falseDrops falseStart)
      (falseRun : ErasureRel env (.localBody (liftCaptures visible branches.onFalse) [] visible after)
        falseStart falseProgram falseFinal)
      (lost : losesBranches trueFinal falseFinal = true) :
      ErasureRel env (.branches branches visible after) state
        (focusProgram branches.span depth ++
          [locatedQuotation branches.trueSpan (trueDrops ++ trueProgram),
            locatedQuotation branches.falseSpan (falseDrops ++ falseProgram)] ++
          atomList .ifThenElse branches.span)
        (lostState state branches.span after depth trueFinal falseFinal)
  /-- The branches as two quotations of their own, and then `if`. This is for
  an `if` where the stack is no longer known, before it or in a branch: then no
  local can be found, and each branch is erased from a stack of its own. -/
  | branchesApart {branches : Branches} {visible : List String} {after : List (List Item)}
      {state built final : State} {head tail : KernelProgram}
      (builtRun : ErasureRel env (.localBody (liftCaptures visible
          [.quotation branches.onTrue branches.trueSpan, .quotation branches.onFalse branches.falseSpan])
        [] visible ([.atom "if" branches.span] :: after)) state head built)
      (ifRun : ErasureRel env (.item (.atom "if" branches.span) visible after) built tail final) :
      ErasureRel env (.branches branches visible after) state (head ++ tail) final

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
  seeds : List StackEntry
  program : KernelProgram
  final : State
  evidence : ErasesToState env body { stack := seeds, inQuotation := true } visible program final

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
    Except ErasureError { next : State // AppliesSignature name span signature state next } :=
  if short : state.stack.length < signature.input.length then
    .error (.effectUnderflow name span none
      (some (operationShortfall written signature.input.length state inBlock)))
  else if state.inQuotation && state.stack.length < signatureReach state.stack signature then
    .error (.effectUnderflow name span)
  else match clearEq : hiddenIn (signatureReach state.stack signature) state.stack with
  | some slot => .error (.hiddenLocal slot.name span)
  | none =>
    if mismatch : misusesInput signature state.stack = true then .error (.usageMismatch name span)
    else .ok ⟨_, .apply (Nat.le_of_not_gt short) clearEq (bool_eq_false_of_not_true mismatch)⟩

private def bindLocalsWithProof (marked : List String) (names : List LocatedName) (state : State) :
    Except ErasureError (BindingRun names state) :=
  if short : (bindable names.length state.stack).length < names.length then
    .error (.missingStackValue (names.head?.map (·.span) |>.getD emptySpan) (some (shortfall names state)))
  else .ok {
    entered := enteredLocalState marked names state
    slots := boundSlots marked names state
    evidence := .bind (Nat.le_of_not_gt short) }

private def resolveSlotWithProof (name : String) (span : Span) (stack : List StackEntry) :
    Except ErasureError (SlotRun name stack) :=
  match firstEq : firstNamedSlot name stack with
  | none => .error (.unboundLocal name span)
  | some shadow => match availableEq : availableFamily name shadow.family stack with
    | some slot => .ok { slot, evidence := .resolve firstEq availableEq }
    | none => if shadow.usage == .linear then .error (.linearUnused name span shadow.parameter.isSome)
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
          | .linear => .error (.linearUnused candidate.name candidate.origin candidate.parameter.isSome)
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

/-- A quotation that has been erased: where it is, its body, the locals
around it and the entries it was given at the top of its stack. What it needs
below those depends on nothing else. -/
private structure QuotationKey where
  body : List Item
  visible : List String
  known : List StackEntry
  deriving BEq

/-- A local by its name and where it is bound. -/
private abbrev LocatedNameKey := String × Nat × Nat

private def LocatedName.key (name : LocatedName) : LocatedNameKey :=
  (name.name, name.span.start.offset, name.span.stop.offset)

/-- What erasure keeps of what it has tried in a word. -/
private structure Tried where
  /-- How many values of unknown kind each quotation needed, by where it starts
  and ends: `none` when no number was enough. -/
  needed : Std.HashMap (Nat × Nat) (List (QuotationKey × Option Nat)) := {}
  /-- By where it is: whether an `if` none of whose branches uses a local is
  erased as two quotations of their own (`cheaperApart`). -/
  apart : Std.HashMap (Nat × Nat) Bool := {}
  /-- How often a refused `if` was erased again as two quotations of their
  own, by where it is. -/
  again : Std.HashMap (Nat × Nat) Nat := {}
  /-- How many `if`s were erased, each time one was: the work done. -/
  branches : Nat := 0
  /-- `ErasureResult.held`, the last met first. -/
  held : List HeldLocal := []
  /-- For each place that runs a held quotation at the row of the body it is in:
  the local, and the effect of each value of that body below what the quotation
  takes. A quotation may be erased more than once: the last time counts. -/
  runs : Std.HashMap (LocatedNameKey × Nat) (List (Option (Nat × Nat))) := {}
  /-- The most values seen so far on the stack of the body being erased. -/
  peak : Nat := 0
  /-- The same for each quotation written and each branch of an `if`, and for each
  item that runs in quotations of its own, below values moved out of its way, by
  where it starts and ends. One erased more than once counts at its deepest. -/
  peaks : Std.HashMap (Nat × Nat) Nat := {}

/-- Erasure keeps what it learns about a quotation after an attempt around it
fails: each attempt erases the quotations inside again, so without that the
work would multiply at each level of nesting. -/
private abbrev EraseM := ExceptT ErasureError (StateM Tried)

/-- What `action` came to, an error included. -/
private def outcome (action : EraseM α) : EraseM (Except ErasureError α) :=
  ExceptT.mk (Except.ok <$> action.run)

private abbrev QuotationAttempt (env : EffectEnv) (body : List Item) (visible : List String) :=
  (seeds : List StackEntry) → EraseM (ItemsRun env body { stack := seeds, inQuotation := true } visible)

private def quotationAttemptWithProof {env : EffectEnv} {body : List Item} {visible : List String}
    (known : List StackEntry) (run : QuotationAttempt env body visible) (seedCount : Nat) :
    EraseM (QuotationRun env body visible) := do
  let bodyRun ← run (known ++ List.replicate seedCount { usage := .many })
  pure {
    seeds := known ++ List.replicate seedCount { usage := .many }
    program := bodyRun.program
    final := bodyRun.final
    evidence := bodyRun.evidence }

/-- The first of `seedCounts` that is enough, and the body erased with it. -/
private def quotationAttemptsWithProof {env : EffectEnv} {body : List Item} {visible : List String}
    (span : Span) (known : List StackEntry) (run : QuotationAttempt env body visible) :
    List Nat → EraseM (Nat × QuotationRun env body visible)
  | [] => throw (.effectUnderflow "quotation" span)
  | seedCount :: rest => do
      match ← outcome (quotationAttemptWithProof known run seedCount) with
      | .ok bodyRun => pure (seedCount, bodyRun)
      | .error (.effectUnderflow ..) | .error (.missingStackValue ..) =>
          quotationAttemptsWithProof span known run rest
      | .error error => throw error

/-- Erases a quotation's body on `known`, with as many values of unknown
kind below as it turns out to need: the least number that is enough, which is
looked for once. -/
private def quotationWithProof {env : EffectEnv} {body : List Item} {visible : List String}
    (fuel : Nat) (span : Span) (known : List StackEntry) (run : QuotationAttempt env body visible) :
    EraseM (QuotationRun env body visible) := do
  let place := (span.start.offset, span.stop.offset)
  let key : QuotationKey := { body, visible, known }
  let found := ((← get).needed.get? place).getD []
  let remember (needed : Option Nat) : EraseM Unit :=
    modify fun tried => { tried with
      needed := tried.needed.insert place ((key, needed) :: (tried.needed.get? place).getD []) }
  match found.lookup key with
  | some (some seedCount) => quotationAttemptWithProof known run seedCount
  | some none => throw (.effectUnderflow "quotation" span)
  | none =>
      match ← outcome (quotationAttemptsWithProof span known run (List.range fuel)) with
      | .ok (seedCount, bodyRun) => do
          remember (some seedCount)
          pure bodyRun
      | .error error => do
          if error == .effectUnderflow "quotation" span then remember none
          throw error

/-- Drops the locals that nothing uses once this branch of an `if` runs. A
linear one has to be used on every path. -/
private def startBranch (branches : Branches) (onTrue : Bool) (after : List (List Item)) (state : State) :
    EraseM (CleanupRun (deadLocals state (if onTrue then branches.onTrue else branches.onFalse) after) state) :=
  let (span, other) := if onTrue then (branches.trueSpan, branches.onFalse) else (branches.falseSpan, branches.onTrue)
  let dead := deadLocals state (if onTrue then branches.onTrue else branches.onFalse) after
  match dead.findSome? fun slot =>
      if slot.usage == .linear then (demandSpans slot.name other).head?.map (slot, ·) else none with
  | some (slot, used) => throw (.linearBranch slot.name span onTrue used slot.parameter.isSome)
  | none => match cleanupWithProof dead state with
    | .error error => throw error
    | .ok run => pure run

/-- The report of an `if` whose branches leave different stacks, by what each
leaves of the stack it starts on. -/
private def branchesApartError (branches : Branches) (position : Nat) (state onTrue onFalse : State) :
    ErasureError :=
  let values (stack : List StackEntry) := (stack.filter (!hiddenEntry ·)).length
  let start := values (state.stack.eraseIdx position)
  .branchShape branches.span (start, values onTrue.stack) (start, values onFalse.stack)

/-- Whether an error in a branch erased in place may be better told by the
branches of the `if` at `span` as quotations of their own. In a quotation,
running out of values only means that its body is tried again with more. An
`if` inside a branch has told its own error already, so the ones around it pass
that on: telling it again at each level would double the work each time. -/
private def explainedApart (span : Span) (state : State) : ErasureError → Bool
  | .branchShape place .. => place == span
  | .effectUnderflow .. | .missingStackValue .. => !state.inQuotation
  | _ => false

/-- How often one `if` that is refused is erased again to tell its error. Once
is enough for nearly every program. The limit keeps the work in proportion to
the size of the word, whatever is nested in what. -/
private def againLimit : Nat := 4

/-- Whether the `if` with these branches may be erased again to tell its
error, counting this time. -/
private def tellAgain (branches : Branches) : EraseM Bool := do
  let times := ((← get).again.get? branches.place).getD 0
  if times ≥ againLimit then pure false else
  modify fun tried => { tried with again := tried.again.insert branches.place (times + 1) }
  pure true

/-- Whether the branches use none of the locals on the stack, and something
after the `if` uses one: then the whole `if` may run below those locals, moved
out of its way once, where each operation in a branch would move them. With
nothing left to use, the locals are dropped first, and a call at the end of a
branch stays the word's last action. -/
private def mayRunBelow (branches : Branches) (after : List (List Item)) (state : State) : Bool :=
  let names := state.stack.filterMap fun entry => (entry.slot.filter (·.available)).map (·.name)
  names.any (fun name => after.any (demandCount name · > 0)) &&
    names.all fun name => demandCount name branches.onTrue == 0 && demandCount name branches.onFalse == 0

/-- Whether the `if` with these branches, erased in place to `inPlace`, is better erased
as `apart`: as much is known after it, and one way through it costs less. -/
private def cheaperApart {env : EffectEnv} {subject : ErasureSubject} {state : State}
    (branches : Branches) (after : List (List Item)) (inPlace apart : ErasureRun env subject state) : Bool :=
  -- Where the unused locals lie among the values may differ, and one that
  -- nothing uses any more may be dropped here or at the end of its block.
  let known (run : ErasureRun env subject state) :=
    let (locals, values) := run.final.stack.partition hiddenEntry
    (locals.filter fun (entry : StackEntry) => entry.slot.any fun (slot : Slot) =>
      after.any (demandCount slot.name · > 0), values)
  !apart.final.untracked && known apart == known inPlace &&
    apart.final.inexact == inPlace.final.inexact && apart.final.anchoredRan == inPlace.final.anchoredRan &&
    apart.final.ranHome == inPlace.final.ranHome &&
    !costsNoMore branches inPlace.program apart.program

/-- Those of `names` that `env` parks. -/
private def parkedNames (env : EffectEnv) (names : List LocatedName) : List String :=
  (names.filter env.parked.contains).map (·.name)

/-- Keeps what a block binds for `ErasureResult.held`. A quotation's body may
be erased more than once. -/
private def noteHeld (names : List LocatedName) (slots : List Slot) : EraseM Unit :=
  modify fun tried => { tried with
    held := (names.zip slots).foldl (init := tried.held) fun held (binding, slot) =>
      let local_ : HeldLocal := { binding, effect := if slot.exact then slot.effect else none }
      let declared := slot.anchored && slot.home != some 0
      if slot.usage == .linear || declared || held.contains local_ then held else local_ :: held }

/-- The held quotations that `item` runs on the stack below what it takes, and
the values that stack starts with. -/
private def runsOf (env : EffectEnv) (stack : List StackEntry) : Item → List (StackEntry × List StackEntry)
  | .atom "call" _ => run 1 (stack.take 1)
  | .atom "dip" _ => run 2 (stack.take 1)
  | .atom "if" _ => run 3 (stack.take 2)
  | .word name _ => (env.word name).elim [] inCall
  | .primitive name _ => (env.primitive name).elim [] inCall
  | _ => []
where
  run (taken : Nat) (entries : List StackEntry) : List (StackEntry × List StackEntry) :=
    entries.filterMap fun entry => entry.effect.map fun effect => (entry, stack.drop (taken + effect.1))
  inCall (signature : Signature) : List (StackEntry × List StackEntry) :=
    (rowArguments signature stack).filterMap fun (shape, entry, _) =>
      if entry.effect == some (shape.consumes, shape.produces) then
        some (entry, stack.drop signature.input.length)
      else none

/-- The work of checking a program: for its own body and for that of each quotation
in it, the operations there times the most values on the stack of that body and one
more, as most operations look at the whole stack. `peak` is that of the body, and
`peaks` has those of the quotations. One that erasure made is found by the item it
is for. If nothing is kept of it, it counts as the body around it does. -/
private partial def workOf (peaks : Std.HashMap (Nat × Nat) Nat) (peak : Nat) (program : KernelProgram) : Nat :=
  program.foldl (init := program.length * (peak + 1)) fun work item =>
    work + workOf peaks (peaks.getD (item.span.start.offset, item.span.stop.offset) peak) item.children

/-- Keeps how many values there are in `state`, for `ErasureResult.work`. -/
private def noteDepth (state : State) : EraseM Unit :=
  modify fun tried => { tried with peak := max tried.peak state.stack.length }

/-- Notes the values that a subject starts on and those it ends with. -/
private def counted {env : EffectEnv} {subject : ErasureSubject} {state : State}
    (erasing : EraseM (ErasureRun env subject state)) : EraseM (ErasureRun env subject state) := do
  noteDepth state
  let run ← erasing
  noteDepth run.final
  pure run

/-- Erases what runs in a quotation of its own at `span`: the body of one written, a
branch, or an item below values moved out of its way. Its values are counted apart
from those of the body around it. -/
private def inBody (span : Span) (action : EraseM α) : EraseM α := do
  let around := (← get).peak
  modify ({ · with peak := 0 })
  let result ← outcome action
  modify fun tried =>
    let place := (span.start.offset, span.stop.offset)
    { tried with peak := around, peaks := tried.peaks.insert place (max (tried.peaks.getD place 0) tried.peak) }
  match result with
  | .ok found => pure found
  | .error error => throw error

/-- Keeps the runs of held quotations for `ErasureResult.split`. -/
private def noteRuns (env : EffectEnv) (state : State) (item : Item) : EraseM Unit :=
  if state.untracked || state.inexact then pure () else
  match (runsOf env state.stack item).filterMap fun (entry, below) => entry.slot.bind fun slot =>
      if entry.exact && !entry.anchored then some (LocatedName.key ⟨slot.name, slot.origin⟩, below.map (·.effect)) else none with
  | [] => pure ()
  | runs => modify fun tried => { tried with
      runs := runs.foldl (init := tried.runs) fun kept (local_, below) =>
        kept.insert (local_, (itemSpan item).start.offset) below }

/-- `ErasureResult.split`. -/
private def Tried.split (tried : Tried) : List LocatedName :=
  let runs := tried.runs.toList
  (tried.held.map (·.binding)).filter fun binding =>
    match runs.filterMap fun ((local_, _), below) => if local_ == binding.key then some below else none with
    | [] => false
    | first :: rest => rest.any (· != first)

/-- Erasure of `subject` on `state`. Every stack that a body comes to is the one a
subject starts on or the one it ends with, as what follows an operation is a
subject too. So the work is counted here and at no operation. -/
private def eraseSubjectWithProof (depth : Nat) (env : EffectEnv)
    (subject : ErasureSubject) (state : State) :
    EraseM (ErasureRun env subject state) :=
  match depth with
  | 0 => throw (.effectUnderflow "erasure-depth" emptySpan)
  | depth + 1 =>
    counted (match subject with
    | .items items visible after => match items with
      | [] => pure { program := [], final := state, evidence := .nil }
      | item :: rest => match foundEq : literalIf (item :: rest) with
        | some (branches, rest) =>
          eraseSubjectWithProof depth env (.branches branches visible (rest :: after)) state >>= fun head =>
          eraseSubjectWithProof depth env (.items rest visible after) head.final >>= fun tail => pure {
              program := head.program ++ tail.program
              final := tail.final
              evidence := .itemsIf foundEq head.evidence tail.evidence }
        | none =>
          eraseSubjectWithProof depth env (.item item visible (rest :: after)) state >>= fun head =>
          eraseSubjectWithProof depth env (.items rest visible after) head.final >>= fun tail => pure {
              program := head.program ++ tail.program
              final := tail.final
              evidence := .cons head.evidence tail.evidence }

    | .item item visible after =>
      let count := (state.stack.takeWhile hiddenEntry).length
      if takesValues item && count > 0 then
        inBody (itemSpan item) (eraseSubjectWithProof depth env (.item item visible after)
            { state with stack := state.stack.drop count }) >>= fun inner => pure {
            program := dipWrap (itemSpan item) count inner.program
            final := { inner.final with stack := state.stack.take count ++ inner.final.stack }
            evidence := .beneath (Nat.le_refl _) inner.evidence }
      else match (if takesValues item then
            hiddenIn (max (itemReach env state.stack item)
              ((anchoredReach env state.stack item).getD 0)) state.stack
          else none) with
      | some slot =>
        if namedEq : state.stack.any (fun entry => hiddenEntry entry && isFocusTarget slot.id entry)
            = true then
          match focusEq : focusAtoms slot.id (itemSpan item) state.stack with
          | .error error => throw error
          | .ok (focusDepth, focused) =>
            tryCatch (eraseSubjectWithProof depth env (.item item visible after) { state with stack := focused }) (fun
            -- The local was moved out of the way before the `if` ran, so
            -- name the locals it reaches for from the stack before the move.
            | .branchShape span onTrue onFalse _ _ =>
                throw (.branchShape span onTrue onFalse (branchLocals state.stack onTrue onFalse))
            | error => throw error) >>= fun inner => pure {
                program := focusProgram (itemSpan item) focusDepth ++ inner.program
                final := inner.final
                evidence := .raise namedEq (focusAtoms_correct _ _ _ focusEq) inner.evidence }
        else throw (.hiddenLocal slot.name (itemSpan item))
      | none => match shallowEq : shallowQuotation env state.stack item with
      | some (position, effect, extra) =>
        eraseSubjectWithProof depth env (.item item visible after)
            { state with stack := deepenedStack item state.stack position extra } >>= fun inner => pure {
            program := dipWrap (itemSpan item) position (deepenProgram (itemSpan item) effect extra) ++
              inner.program
            final := inner.final
            evidence := .deepened shallowEq inner.evidence }
      | none => match gapEq : anchoredGap env state.stack item with
      | some (reach, count) =>
        inBody (itemSpan item) (eraseSubjectWithProof depth env (.item item visible after)
            { state with
              stack := state.stack.take reach ++ state.stack.drop (reach + count) }) >>= fun inner => pure {
            program := anchoredProgram (itemSpan item) reach count
              (anchoredResults reach count state inner.final)
              (movedValues reach count state.stack) inner.program
            final := anchoredState reach count state inner.final
            evidence := .anchored gapEq inner.evidence }
      | none => noteRuns env state item >>= fun _ => match item with
      | .literal literal span => match translatedEq : literalAtom literal.value with
        | none => throw (.unsupportedLiteral span)
        | some value => pure {
            program := atomList (.lit value) span
            final := { state with stack := { usage := .many } :: state.stack }
            evidence := .literal translatedEq }
      | .word name span => match resolvedEq : env.word name with
        | none => throw (.unresolvedEffect name span)
        | some signature => match applySignatureWithProof name span signature state name !visible.isEmpty with
          | .error error => throw error
          | .ok applied => pure {
              program := atomList (.word name) span
              final := applied.val
              evidence := .word resolvedEq applied.property }
      | .primitive name span => match resolvedEq : env.primitive name with
        | none => throw (.unresolvedEffect name span)
        | some signature => match applySignatureWithProof name span signature state s!"prim {name}" !visible.isEmpty with
          | .error error => throw error
          | .ok applied => pure {
              program := atomList (.prim (.ofSurface name)) span
              final := applied.val
              evidence := .primitive resolvedEq applied.property }
      | .atom name span => (match clearEq : hiddenIn (atomReach name state.stack) state.stack with
      | some slot => throw (.hiddenLocal slot.name span)
      | none => (match name with
        | "swap" => match stackEq : state.stack with
          | a :: b :: rest => pure {
              program := atomList .swap span
              final := { state with stack := b :: a :: rest }
              evidence := .atom clearEq (.swap stackEq) }
          | _ => throw (.effectUnderflow name span none (atomShortfall name state !visible.isEmpty))
        | "dup" => match stackEq : state.stack with
          | a :: rest => match usageEq : a.usage with
            | .many => pure {
                program := atomList .dup span
                final := { state with stack := a :: a :: rest }
                evidence := .atom clearEq (.dup stackEq usageEq) }
            | .linear => throw (.linearCopy (a.parameter.getD name) span none a.parameter.isSome)
          | _ => throw (.effectUnderflow name span none (atomShortfall name state !visible.isEmpty))
        | "drop" => match stackEq : state.stack with
          | a :: rest => match usageEq : a.usage with
            | .many => pure {
                program := atomList .drop span
                final := { state with stack := rest }
                evidence := .atom clearEq (.drop stackEq usageEq) }
            | .linear => match (a.slot.map (·.name)).or a.parameter with
              | some held => throw (.linearUnused held span a.parameter.isSome true)
              | none => throw (.linearCopy name span none)
          | _ => throw (.effectUnderflow name span none (atomShortfall name state !visible.isEmpty))
        | "quote" => match stackEq : state.stack with
          | a :: rest => pure {
              program := atomList .quote span
              final := { state with stack := { usage := a.usage, effect := some (0, 1), exact := true
                                               leaves := [a.carried] } :: rest }
              evidence := .atom clearEq (.quote stackEq) }
          | _ => throw (.effectUnderflow name span none (atomShortfall name state !visible.isEmpty))
        | "dip" => match movedEq : dipMove state.stack with
          | some (next, exact) => pure {
              program := atomList .dip span
              final := { state with
                         stack := next
                         untracked := state.untracked || !exact
                         lostAt := lostAfter state exact "dip" span
                         inexact := state.inexact || runInexact "dip" state.stack
                         anchoredRan := state.anchoredRan || !(runHomes "dip" state.stack).isEmpty
                         ranHome := state.homeAfter (runHomes "dip" state.stack) }
              evidence := .atom clearEq (.dip movedEq) }
          | none => throw (.effectUnderflow name span none (atomShortfall name state !visible.isEmpty))
        | "call" => match movedEq : callMove state.stack with
          | some (next, exact) => pure {
              program := atomList .call span
              final := { state with
                         stack := next
                         untracked := state.untracked || !exact
                         lostAt := lostAfter state exact "call" span
                         inexact := state.inexact || runInexact "call" state.stack
                         anchoredRan := state.anchoredRan || !(runHomes "call" state.stack).isEmpty
                         ranHome := state.homeAfter (runHomes "call" state.stack) }
              evidence := .atom clearEq (.call movedEq) }
          | none => throw (.effectUnderflow name span none (atomShortfall name state !visible.isEmpty))
        | "compose" => match movedEq : composeMove state.stack with
          | some (next, exact) => pure {
              program := composeProgram span state.stack
              final := { state with
                         stack := next
                         untracked := state.untracked || !exact
                         lostAt := lostAfter state exact "compose" span }
              evidence := .atom clearEq (.compose movedEq) }
          | none => throw (.effectUnderflow name span none (atomShortfall name state !visible.isEmpty))
        | "if" => match ifMismatch state.stack with
          | some (onTrue, onFalse) => throw (.branchShape span onTrue onFalse (branchLocals state.stack onTrue onFalse))
          | none => match movedEq : ifMove state.stack with
            | some (next, exact) => pure {
                program := atomList .ifThenElse span
                final := { state with
                           stack := next
                           untracked := state.untracked || !exact
                           lostAt := lostAfter state exact "if" span
                           inexact := state.inexact || runInexact "if" state.stack
                           anchoredRan := state.anchoredRan || !(runHomes "if" state.stack).isEmpty
                           ranHome := state.homeAfter (runHomes "if" state.stack) }
                evidence := .atom clearEq (.ifThenElse movedEq) }
            | none => throw (.effectUnderflow name span none (atomShortfall name state !visible.isEmpty))
        | _ => throw (.unsupportedAtom name span)))
      | .quotation body quotationSpan => match closedEq : captureIn visible body with
        | some (name, localSpan) => throw (.unsupportedCapture name localSpan)
        | none =>
          let known := closureSeeds body quotationSpan state.stack
          quotationWithProof (quotationInferenceFuel env known body) quotationSpan known
              (fun seeds => inBody quotationSpan (eraseSubjectWithProof depth env (.items body visible [])
                { stack := seeds, inQuotation := true })) >>= fun bodyRun => pure {
              program := [locatedQuotation quotationSpan bodyRun.program]
              final := { state with
                stack := quotationEntry bodyRun.seeds.length bodyRun.final :: state.stack }
              evidence := .quotation closedEq bodyRun.evidence }
      | .locals names body span => match uniqueEq : duplicateName names with
        | some duplicate => throw (.duplicateLocal duplicate.name duplicate.span)
        | none => match bindLocalsWithProof (parkedNames env names) names state with
          | .error error => throw error
          | .ok binding =>
            let nestedVisible := names.map (·.name) ++ visible
            noteHeld names binding.slots >>= fun _ =>
            eraseSubjectWithProof depth env
                (.localBody (liftCaptures nestedVisible body) binding.slots nestedVisible
                  (shadowAfter names span after))
                binding.entered >>= fun bodyRun => pure {
                program := bodyRun.program
                final := bodyRun.final
                evidence := .locals uniqueEq binding.evidence bodyRun.evidence }
      -- Name resolution wrote every match as the kernel's `if`s.
      | .matchOn _ _ _ span => throw (.unsupportedAtom "match" span)

    | .localBody items slots visible after => match items with
      | [] =>
        if trackedEq : (!state.untracked || !state.stack.any (cleanupCandidate slots)) = true then
          match cleanupWithProof slots state with
          | .error error => throw error
          | .ok cleaned => pure {
              program := cleaned.program
              final := leftBlock slots cleaned.final
              evidence := .localDone trackedEq cleaned.evidence }
        else
          let unused := (slots.find? (fun slot => state.stack.any (fun entry =>
            cleanupCandidate slots entry && (entry.slot.map (·.id) == some slot.id)))).getD
              (slots.head?.getD { id := 0, name := "local", usage := .many, origin := emptySpan })
          throw (.untrackedStack unused.name unused.origin state.lostAt)
      | item :: rest => match foundEq : literalIf (item :: rest) with
        | some (branches, rest) =>
          eraseSubjectWithProof depth env (.branches branches visible (rest :: after)) state >>= fun head =>
          eraseSubjectWithProof depth env (.localBody rest slots visible after) head.final >>= fun tail => pure {
              program := head.program ++ tail.program
              final := tail.final
              evidence := .bodyIf foundEq head.evidence tail.evidence }
        | none => match item with
        | .matchOn _ _ _ span => throw (.unsupportedAtom "match" span)
        | .word name localSpan =>
          if activeEq : slots.any (fun slot => slot.name == name) || visible.contains name then
            if untrackedEq : state.untracked = true then throw (.untrackedStack name localSpan state.lostAt) else
            have trackedEq : state.untracked = false := by simpa using untrackedEq
            match resolveSlotWithProof name localSpan state.stack with
            | .error error => throw error
            | .ok selected =>
              let count := useCount slots selected.slot name rest after
              let proceed (linearOnce : selected.slot.usage = .linear → count = 1) :=
                let copies := demandCopies selected.slot name count state
                match depthEq : state.stack.findIdx? (isFocusTarget selected.slot.id) with
                | none => throw (.unboundLocal name localSpan)
                | some position =>
                match focusEq : focusAtoms (selectedId selected.slot copies) localSpan
                    (spliceCopies position copies state.stack) with
                | .error error => throw error
                | .ok (focusDepth, focused) =>
                  let next := demandState selected.slot state focused copies
                  eraseSubjectWithProof depth env (.localBody rest slots visible after) next >>= fun tail => pure {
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
                  throw (.linearCopy name useSpan (some localSpan) selected.slot.parameter.isSome)
                else proceed (by
                  intro _
                  have positive : 0 < count := by
                    dsimp [count, useCount]
                    split <;> omega
                  exact Nat.le_antisymm (Nat.le_of_not_gt copied) positive)
          else match resolvedEq : env.word name with
            | none => throw (.unboundLocal name localSpan)
            | some _ => eraseSubjectWithProof depth env (.item (.word name localSpan) visible (rest :: after))
                state >>= fun head =>
              eraseSubjectWithProof depth env (.localBody rest slots visible after)
                  head.final >>= fun tail => pure {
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
          eraseSubjectWithProof depth env (.item (.literal literal span) visible (rest :: after)) state >>= fun head =>
          eraseSubjectWithProof depth env (.localBody rest slots visible after)
              head.final >>= fun tail => pure {
                program := head.program ++ tail.program
                final := tail.final
                evidence := .ordinary trivial head.evidence tail.evidence }
        | .atom name span =>
          eraseSubjectWithProof depth env (.item (.atom name span) visible (rest :: after)) state >>= fun head =>
          eraseSubjectWithProof depth env (.localBody rest slots visible after)
              head.final >>= fun tail => pure {
                program := head.program ++ tail.program
                final := tail.final
                evidence := .ordinary trivial head.evidence tail.evidence }
        | .primitive name span =>
          eraseSubjectWithProof depth env (.item (.primitive name span) visible (rest :: after)) state >>= fun head =>
          eraseSubjectWithProof depth env (.localBody rest slots visible after)
              head.final >>= fun tail => pure {
                program := head.program ++ tail.program
                final := tail.final
                evidence := .ordinary trivial head.evidence tail.evidence }
        | .quotation body span =>
          eraseSubjectWithProof depth env (.item (.quotation body span) visible (rest :: after)) state >>= fun head =>
          eraseSubjectWithProof depth env (.localBody rest slots visible after)
              head.final >>= fun tail => pure {
                program := head.program ++ tail.program
                final := tail.final
                evidence := .ordinary trivial head.evidence tail.evidence }
        | .locals names body span =>
          eraseSubjectWithProof depth env (.item (.locals names body span) visible (rest :: after)) state >>= fun head =>
          eraseSubjectWithProof depth env (.localBody rest slots visible after)
              head.final >>= fun tail => pure {
                  program := head.program ++ tail.program
                  final := tail.final
                  evidence := .ordinary trivial head.evidence tail.evidence }

    | .branches branches visible after =>
      let apart : EraseM (ErasureRun env (.branches branches visible after) state) :=
        eraseSubjectWithProof depth env (.localBody (liftCaptures visible
            [.quotation branches.onTrue branches.trueSpan, .quotation branches.onFalse branches.falseSpan])
          [] visible ([.atom "if" branches.span] :: after)) state >>= fun built =>
        eraseSubjectWithProof depth env (.item (.atom "if" branches.span) visible after)
            built.final >>= fun final => pure {
          program := built.program ++ final.program
          final := final.final
          evidence := .branchesApart built.evidence final.evidence }
      if untrackedEq : state.untracked = true then apart else
      have trackedEq : state.untracked = false := by simpa using untrackedEq
      let inPlace : EraseM (ErasureRun env (.branches branches visible after) state) :=
        let position := (state.stack.takeWhile hiddenEntry).length
        match testedEq : state.stack[position]? with
        | none => throw (.effectUnderflow "if" branches.span)
        | some _ =>
        if aboveEq : (state.stack.take position).all hiddenEntry = true then
          startBranch branches true after (branchState position state.nextId state) >>= fun trueStart =>
          -- The locals that `startBranch` drops are on its stack at first.
          inBody branches.trueSpan (noteDepth state >>= fun _ => eraseSubjectWithProof depth env
              (.localBody (liftCaptures visible branches.onTrue) [] visible after) trueStart.final) >>= fun onTrue =>
          startBranch branches false after (branchState position onTrue.final.nextId state) >>= fun falseStart =>
          inBody branches.falseSpan (noteDepth state >>= fun _ => eraseSubjectWithProof depth env
              (.localBody (liftCaptures visible branches.onFalse) [] visible after) falseStart.final) >>= fun onFalse =>
          match lostEq : losesBranches onTrue.final onFalse.final with
          | true => pure {
              program := focusProgram branches.span position ++
                [locatedQuotation branches.trueSpan (trueStart.program ++ onTrue.program),
                  locatedQuotation branches.falseSpan (falseStart.program ++ onFalse.program)] ++
                atomList .ifThenElse branches.span
              final := lostState state branches.span after position onTrue.final onFalse.final
              evidence := .branchesLost trackedEq testedEq aboveEq trueStart.evidence onTrue.evidence
                falseStart.evidence onFalse.evidence lostEq }
          | false =>
            let moves := joinMoves onTrue.final.stack onFalse.final.stack
            match joinedEq : joinStacks (rollEntries moves.1 onTrue.final.stack)
                (rollEntries moves.2 onFalse.final.stack) with
            | none => throw (branchesApartError branches position state onTrue.final onFalse.final)
            | some stack => pure {
                program := focusProgram branches.span position ++
                  [locatedQuotation branches.trueSpan
                      (trueStart.program ++ onTrue.program ++ rollProgram branches.span moves.1),
                    locatedQuotation branches.falseSpan
                      (falseStart.program ++ onFalse.program ++ rollProgram branches.span moves.2)] ++
                  atomList .ifThenElse branches.span
                final := joinedState state onTrue.final onFalse.final stack
                evidence := .branches trackedEq testedEq aboveEq trueStart.evidence onTrue.evidence
                  falseStart.evidence onFalse.evidence lostEq joinedEq }
        else throw (.effectUnderflow "if" branches.span)
      let told : EraseM (ErasureRun env (.branches branches visible after) state) :=
        outcome inPlace >>= fun
        | .ok run =>
          -- Told last: a mistake in a branch has a report of its own.
          let locals := state.stack.takeWhile hiddenEntry
          if !locals.isEmpty && state.stack[locals.length]?.any (·.row) then
            throw (.missingCondition branches.span (locals.filterMap (·.slot.map (·.name))).reverse)
          else pure run
        | .error error =>
          -- What the branches take and leave is worded from the branches as
          -- quotations of their own. That never makes a program accepted
          -- whose stack is known.
          if !explainedApart branches.span state error then throw error else
          tellAgain branches >>= fun again => if !again then throw error else
          outcome apart >>= fun
            | .ok run => if run.final.untracked then pure run else throw error
            | .error other =>
                throw (match other with
                  | .branchShape .. | .effectUnderflow .. | .missingStackValue .. => other
                  | _ => error)
      modify (fun tried => { tried with branches := tried.branches + 1 }) >>= fun _ =>
      if !mayRunBelow branches after state then told else
      let place := branches.place
      let decide (below : Bool) : EraseM Unit :=
        modify fun tried => { tried with apart := tried.apart.insert place below }
      -- Which way is cheaper is found once: finding it again for each `if`
      -- around this one would double the work each time.
      get >>= fun tried => match tried.apart.get? place with
        | some false => told
        | some true => outcome apart >>= fun
            | .ok run => if run.final.untracked then decide false >>= fun _ => told else pure run
            | .error _ => decide false >>= fun _ => told
        | none => told >>= fun run => outcome apart >>= fun
            | .ok other =>
                let below := cheaperApart branches after run other
                decide below >>= fun _ => pure (if below then other else run)
            | .error _ => decide false >>= fun _ => pure run)
  termination_by structural depth

private def eraseItemsWithProof (depth : Nat) (env : EffectEnv) (items : List Item)
    (state : State) (visible : List String) : EraseM (ItemsRun env items state visible) :=
  eraseSubjectWithProof depth env (.items items visible []) state

private def eraseItemWithProof (depth : Nat) (env : EffectEnv) (item : Item)
    (state : State) (visible : List String) (after : List (List Item)) :
    EraseM (ItemRun env item state visible after) :=
  eraseSubjectWithProof depth env (.item item visible after) state

private def eraseLocalBodyWithProof (depth : Nat) (env : EffectEnv) (items : List Item)
    (state : State) (slots : List Slot) (visible : List String) (after : List (List Item)) :
    EraseM (LocalRun env items state slots visible after) :=
  eraseSubjectWithProof depth env (.localBody items slots visible after) state

private def eraseItems (env : EffectEnv) (items : List Item) (state : State)
    (visible : List String) : Except ErasureError (KernelProgram × List HeldLocal × List LocatedName × Nat) :=
  let ran := (eraseItemsWithProof (erasureDepth items) env items state visible).run.run {}
  ran.1.map (fun run => (run.program, ran.2.held.reverse, ran.2.split.reverse, workOf ran.2.peaks ran.2.peak run.program))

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

/-- The most stack operations written one after another in the body, outside
its quotations. A use of a local is none: how erasure moves the value is not
the author's to change. -/
private def longestStructuralRun (items : List Item) : Nat :=
  let rec go (fuel : Nat) (items : List Item) (run best : Nat) : Nat × Nat :=
    match fuel, items with
    | 0, _ | _, [] => (run, max run best)
    | fuel + 1, item :: rest => match item with
      | .atom "dup" _ | .atom "drop" _ | .atom "swap" _ | .atom "dip" _ => go fuel rest (run + 1) best
      | .locals _ body _ =>
          let (run, best) := go fuel body run best
          go fuel rest run best
      | _ => go fuel rest 0 (max run best)
  (go (itemsFuel items) items 0 0).2

def erase (env : EffectEnv) (effect : StackEffect) (body : List Item) : Except ErasureError ErasureResult :=
  eraseItems env body (initialState effect) [] |>.map (fun (program, held, split, work) =>
    { program, held, split, work,
      warnings := localDepthWarnings body ++
        (if longestStructuralRun body > 4 then [{ code := "STACK_JUGGLE", span := effect.span }] else []) })

/-- How many times erasing `body` erased an `if`, whether or not it was
refused: what the tests hold to the size of the word. -/
def erasedBranches (env : EffectEnv) (effect : StackEffect) (body : List Item) : Nat :=
  ((eraseItemsWithProof (erasureDepth body) env body (initialState effect) []).run.run {}).2.branches

theorem erase_sound_under (env : EffectEnv) (effect : StackEffect) (body : List Item)
    {result : ErasureResult} (success : erase env effect body = .ok result) :
    ErasesToUnder env effect body result.program := by
  cases runEq : ((eraseItemsWithProof (erasureDepth body) env body (initialState effect) []).run.run {}).1 with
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
