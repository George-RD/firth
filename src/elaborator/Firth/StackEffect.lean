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
  deriving Repr, BEq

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
  | wrongArity
  /-- The constructor does not take these arguments, as `Seq` takes only
  `Int` and `Bool`. -/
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
  /-- It can be used any number of times, and the word takes one that
  captured a linear value (`^linear`). -/
  | unrestricted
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
  | .unrestricted => "firth.linearity.callback-not-linear"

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
  /-- The rows of the word's outputs that are quotations and name none. -/
  implicitRows : List String := []
  deriving Repr, BEq, Nonempty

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

private structure InferState where
  nextRow : Nat := 0
  nextType : Nat := 0
  nextUsage : Nat := 0
  rows : List (Nat × AStack) := []
  types : List (Nat × AType) := []
  usages : List (Nat × AUsage) := []
  deriving Nonempty

private abbrev InferM := StateT InferState (Except Diagnostic)

private def lookupNat (id : Nat) : List (Nat × α) → Option α
  | [] => none
  | (key, value) :: rest => if key == id then some value else lookupNat id rest

mutual
  private partial def resolveUsage (state : InferState) : AUsage → AUsage
    | .many => .many
    | .linear => .linear
    | .mvar id => match lookupNat id state.usages with
      | none => .mvar id
      | some usage => resolveUsage state usage
    | .meet left right =>
        match resolveUsage state left, resolveUsage state right with
        | .many, .many => .many
        | .linear, _ | _, .linear => .linear
        | left, right => if left == right then left else .meet left right

  private partial def resolveType (state : InferState) : AType → AType
    | .con name args usage => .con name (args.map (resolveType state)) (resolveUsage state usage)
    | .quotation input output usage =>
        .quotation (resolveStack state input) (resolveStack state output)
          (resolveUsage state usage)
    | .mvar id usage => match lookupNat id state.types with
      | none => .mvar id (resolveUsage state usage)
      | some type => resolveType state type

  private partial def resolveStack (state : InferState) : AStack → AStack
    | .empty => .empty
    | .row (.rigid name) => .row (.rigid name)
    | .row (.mvar id) => match lookupNat id state.rows with
      | none => .row (.mvar id)
      | some stack => resolveStack state stack
    | .snoc rest value => .snoc (resolveStack state rest) (resolveType state value)
end

mutual
  private partial def rowOccursInUsage (_id : Nat) (_usage : AUsage) : Bool := false

  private partial def rowOccursInType (id : Nat) : AType → Bool
    | .con _ args usage => args.any (rowOccursInType id) || rowOccursInUsage id usage
    | .quotation input output usage =>
        rowOccursInStack id input || rowOccursInStack id output || rowOccursInUsage id usage
    | .mvar _ usage => rowOccursInUsage id usage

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

  private partial def typeOccursInStack (id : Nat) : AStack → Bool
    | .empty | .row _ => false
    | .snoc rest value => typeOccursInStack id rest || typeOccursInType id value
end

private def failAt (code : String) (span : Span) (current : AStack)
    (expected actual : Option AStack := none) : InferM α := fun state =>
  .error {
    code
    primary := span
    state := resolveStack state current
    expected := expected.map (resolveStack state)
    actual := actual.map (resolveStack state) }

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
  | .many | .linear => false
  | .mvar other => id == other
  | .meet left right => usageOccurs id left || usageOccurs id right

private partial def unifyUsage (span : Span) (current : AStack)
    (expected actual : AUsage) : InferM Unit := do
  let state ← get
  let expected := resolveUsage state expected
  let actual := resolveUsage state actual
  match expected, actual with
  | .many, .many | .linear, .linear => pure ()
  | .mvar left, .mvar right =>
      if left == right then pure ()
      else set { state with usages := (left, actual) :: state.usages }
  | .mvar id, usage | usage, .mvar id =>
      if usageOccurs id usage then failAt "firth.type.occurs-check" span current
      else set { state with usages := (id, usage) :: state.usages }
  | .meet left right, usage =>
      match resolveUsage state (.meet left right) with
      | .meet _ _ =>
          if usage == .linear then pure ()
          else do unifyUsage span current left .many; unifyUsage span current right .many
      | reduced => unifyUsage span current reduced usage
  | usage, .meet left right => unifyUsage span current (.meet left right) usage
  | _, _ => failAt "firth.linearity.usage-mismatch" span current

mutual
  private partial def unifyType (code : String) (span : Span) (current : AStack)
      (expected actual : AType) : InferM Unit := do
    let state ← get
    let expected := resolveType state expected
    let actual := resolveType state actual
    match expected, actual with
    | .mvar left leftUsage, .mvar right rightUsage =>
        if left == right then unifyUsage span current leftUsage rightUsage
        else do
          unifyUsage span current leftUsage rightUsage
          let updated ← get
          set { updated with types := (left, actual) :: updated.types }
    | .mvar id usage, type | type, .mvar id usage =>
        if typeOccursInType id type then
          failAt "firth.type.occurs-check" span current
            (some (.snoc .empty expected)) (some (.snoc .empty actual))
        else do
          unifyUsage span current usage type.usage
          let updated ← get
          set { updated with types := (id, type) :: updated.types }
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
            unifyType code span current expectedArg actualArg) fun _ => whole
          unifyUsage span current expectedUsage actualUsage
    | .quotation expectedInput expectedOutput expectedUsage,
        .quotation actualInput actualOutput actualUsage => do
        unifyUsage span current expectedUsage actualUsage
        unifyStack code span current expectedInput actualInput
        unifyStack code span current expectedOutput actualOutput
    | _, _ => failAt code span current (some (.snoc .empty expected)) (some (.snoc .empty actual))

  private partial def unifyStack (code : String) (span : Span) (current : AStack)
      (expected actual : AStack) : InferM Unit := do
    let state ← get
    let expected := resolveStack state expected
    let actual := resolveStack state actual
    match expected, actual with
    | .empty, .empty => pure ()
    | .row (.rigid left), .row (.rigid right) =>
        if left == right then pure () else failAt code span current (some expected) (some actual)
    | .row (.mvar left), .row (.mvar right) =>
        if left == right then pure ()
        else set { state with rows := (left, actual) :: state.rows }
    | .row (.mvar id), stack | stack, .row (.mvar id) =>
        if rowOccursInStack id stack then
          failAt "firth.type.occurs-check" span current (some expected) (some actual)
        else set { state with rows := (id, stack) :: state.rows }
    | .snoc expectedRest expectedValue, .snoc actualRest actualValue => do
        unifyStack code span current expectedRest actualRest
        unifyType code span current expectedValue actualValue
    | _, _ => failAt code span current (some expected) (some actual)
end

private def requireMany (span : Span) (current : AStack) (type : AType) : InferM Unit :=
  unifyUsage span current type.usage .many

private def push (stack : AStack) (type : AType) : AStack := .snoc stack type

private def pop (code : String) (span : Span) (diagnosticState source : AStack) :
    InferM (AStack × AType) := do
  let rest ← freshRow
  let value ← freshType
  unifyStack code span diagnosticState (.snoc rest value) source
  let state ← get
  pure (resolveStack state rest, resolveType state value)

/-- Pop `count` values, top first. -/
private def popMany (span : Span) (diagnosticState : AStack) :
    Nat → AStack → InferM (AStack × List AType)
  | 0, source => pure (source, [])
  | count + 1, source => do
      let (rest, value) ← pop "firth.type.stack-underflow" span diagnosticState source
      let (rest, values) ← popMany span diagnosticState count rest
      pure (rest, value :: values)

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
      .quotation actualInput actualOutput actualUsage =>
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
        if resolveUsage state actualUsage == .linear then .captures else .unrestricted
      else
        if takes.length + given.2.length != leaves.length + given.1.length then .arity
        else
          let pairs := takes.reverse.zip given.1.reverse ++ leaves.reverse.zip given.2.reverse
          (if unifies (pairs.forM fun (expected, actual) =>
            unifyType "" span .empty expected actual) then
            (if given.1.length ≤ takes.length then .elsewhere
            else if (stackValues actualInput).2 == (stackValues actualOutput).2 &&
                ((given.1.zip given.2).take (given.1.length - takes.length)).all fun (taken, left) => taken.sameShown left then .reads
            else .below) else .types)
  | _, _, _ => none

/-- The quotation at fault when a word that takes `expected` is refused on
`current`: the values that are not quotations are unified first, which fixes
the word's row, and then each quotation is tried on its own, the top one
first. `none` when something other than a quotation is at fault. -/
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
  for ((value, currentValue), position) in pairs.zipIdx do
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

private def surfacePrimitiveName (name : String) : String :=
  match surfacePrimitives.find? (·.2 == name) with
  | some (surface, _) => s!"prim {surface}"
  | none => s!"prim {name}"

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

/-- The surface spelling of a kernel atom, for diagnostics. -/
def atomName : Atom → String
  | .lit (.int value) => toString value
  | .lit (.bool value) => if value then "true" else "false"
  | .lit .unit => "unit"
  | .lit (.intSeq values) => "{ " ++ String.intercalate " " (values.map toString) ++ " }"
  | .lit (.boolSeq values) =>
      "{ " ++ String.intercalate " " (values.map fun value => if value then "true" else "false") ++ " }"
  | .lit (.text bytes) => match String.fromUTF8? ⟨bytes.toArray⟩ with
      | some text => "\"" ++ escapeText text ++ "\""
      | none => s!"a text of {bytes.length} bytes"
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
  | .prim name => surfacePrimitiveName name

mutual
  private partial def replaceRigid (rows : List (String × AStack)) : AStack → AStack
    | .empty => .empty
    | .row (.mvar id) => .row (.mvar id)
    | .row (.rigid name) => match rows.find? (fun row => row.1 == name) with
      | some (_, stack) => stack
      | none => .row (.rigid name)
    | .snoc rest value => .snoc (replaceRigid rows rest) (replaceRigidType rows value)

  private partial def replaceRigidType (rows : List (String × AStack)) : AType → AType
    | .con name args usage => .con name (args.map (replaceRigidType rows)) usage
    | .quotation input output usage =>
        .quotation (replaceRigid rows input) (replaceRigid rows output) usage
    | .mvar id usage => .mvar id usage
end

private def allocateRows : List String → InferM (List (String × AStack))
  | [] => pure []
  | name :: rest => do
      let row ← freshRow
      let tail ← allocateRows rest
      pure ((name, row) :: tail)

private def instantiate (scheme : Scheme) : InferM Effect := do
  let rows ← allocateRows scheme.rowVariables
  pure { input := replaceRigid rows scheme.input, output := replaceRigid rows scheme.output }

def defaultLiteralType : Firth.Interpreter.Literal → Option AType
  | .int _ => some .int
  | .bool _ => some .bool
  | .unit => some (.con "Unit" [] .many)
  | .intSeq _ => some (.seq .int)
  | .boolSeq _ => some (.seq .bool)
  | .text _ => some .text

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

/-- The operations erasure runs beneath the top value (`dipWrap`): a
quotation and the `dip` that runs it, both at the span of the source item.
No source gives a quotation and a `dip` one span. -/
private def beneathTop : KernelProgram → Option (KernelProgram × KernelProgram)
  | { atom := .quotation body, span, children, .. } :: { atom := .dip, span := dipSpan, .. } :: rest =>
      if span == dipSpan && !children.isEmpty && stripLocations children == body then
        some (children, rest)
      else none
  | _ => none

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
      let children ← if located.children.isEmpty then
        pure (locateProgram span located.childSpans body)
      else if stripLocations located.children == body then pure located.children
      else failAt "firth.elaboration.provenance-mismatch" span current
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
      let runsOn (onTrueBranch : Bool) (branch : AType) (output : AStack) : InferM Unit := do
        let before ← get
        match (unifyType "firth.type.branch-mismatch" span current
            (.quotation rest output .many) branch).run before with
        | .ok ((), after) => set after
        | .error error => match resolveType before branch with
          | .quotation input _ _ =>
              -- A linearity error stays as it is; any other failure here (including
              -- an occurs check on the shared row) means the stacks differ.
              if error.code == "firth.linearity.usage-mismatch" then throw error else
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
          -- As above: only a linearity error is reported as it is. Branches
          -- that leave different depths over the same row fail the occurs
          -- check, and that is a branch mismatch too.
          if error.code == "firth.linearity.usage-mismatch" then throw error else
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
          let effect ← instantiate scheme
          let before ← get
          tryCatch (unifyWhole "firth.type.word-input-mismatch" span current effect.input current)
            fun diagnostic =>
              match ((callbackFault span scheme.inputNames effect.input
                  (resolveStack before current)).run before).toOption with
              | some (some fault, _) =>
                  throw { diagnostic with code := fault.reason.code, callback := some fault }
              | _ => throw diagnostic
          let state ← get
          pure (resolveStack state effect.output)
  | .prim name => match env.primitive name with
      | none => failAt "firth.name.unknown-primitive" span current
      | some scheme => do
          let effect ← instantiate scheme
          unifyWhole "firth.type.primitive-input-mismatch" span current effect.input current
          let state ← get
          pure (resolveStack state effect.output)

private partial def inferSequence (env : Env) : KernelProgram → AStack → InferM (AStack × AStack)
  | [], input => pure (input, input)
  | item :: rest, input => do
      let (next, rest) ← match beneathTop (item :: rest) with
        | some (moved, rest) =>
            -- Checked where it runs, not as a quotation on its own first, so
            -- an error in it is reported against the values it is given.
            let (below, preserved) ← pop "firth.type.stack-underflow" item.span input input
            let (_, output) ← inferSequence env moved below
            let state ← get
            pure (push (resolveStack state output) (resolveType state preserved), rest)
        | none =>
            let next ← tryCatch (inferAtom env item input) fun diagnostic =>
              throw (if diagnostic.subject.isSome then diagnostic
                else { diagnostic with subject := some (atomName item.atom) })
            pure (next, rest)
      match rest with
      | [] => pure (input, next)
      | _ =>
          let (_, output) ← inferSequence env rest next
          pure (input, output)
end

private def runEffect (action : InferM Effect) : Except Diagnostic Effect := do
  let (effect, state) ← action.run {}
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

/-- A declared effect that uses no row, with a row below its inputs and
outputs, as the author would write it, and the row's name. The row is the
first one the effect binds, else `ρ`, bound with `forall`. -/
def withRowText (effect : StackEffect) : Option (String × String) := do
  let row := (effect.rowBinders.head?.map (·.name)).getD "ρ"
  let binders := if effect.rowBinders.isEmpty then row
    else " ".intercalate (effect.rowBinders.map (·.name))
  let item : StackItem → Option String
    | .row _ _ => none
    | .value name type _ =>
        if !type.refinements.isEmpty then none else
        let usage := match type.usage with | .many => "^many" | .linear => "^linear"
        some ((if name.isEmpty then "" else name ++ ":") ++ type.name ++ usage)
  let input ← effect.input.mapM item
  let output ← effect.output.mapM item
  let side (items : List String) := " ".intercalate (row :: items)
  pure (s!"(forall {binders}; {side input} -- {side output})", row)

private def checkOnce (env : Env) (scheme : Scheme) (program : KernelProgram)
    (boundary : Span) : Except Diagnostic Effect :=
  runEffect do
    let declared : Effect := { input := scheme.input, output := scheme.output }
    let (_, actual) ← inferSequence env program declared.input
    unifyWhole "firth.type.declared-effect-mismatch" boundary actual declared.output actual
    pure declared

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

def check (env : Env) (scheme : Scheme) (program : KernelProgram)
    (boundary : Span) : Except Diagnostic Effect :=
  (checkOnce env scheme program boundary).mapError fun diagnostic =>
    let linearQuotations := (scheme.inputNames.zip (stackValues scheme.input).1.reverse).filterMap
      fun (name, type) => match type with
        | .quotation _ _ .linear => some name
        | _ => none
    let shown := [some diagnostic.state, diagnostic.expected, diagnostic.actual].filterMap id
    let shownLinear := shown.any fun stack => (stackValues stack).1.any fun
      | .quotation _ _ .linear => true
      | _ => false
    { diagnostic with
      closedCall := closedCallFor env scheme program boundary diagnostic
      linearQuotations := if shownLinear then linearQuotations else []
      implicitRows := scheme.implicitRows }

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
    pure { rowVariables := names, input, output, inputNames, implicitRows := effect.implicitRows }

/-- The types a source stack effect may declare (`dec.source-type-names`),
written as the source writes them: `Int`, `Bool`, `Seq Int`, `Seq Bool` and
`Text`, which literals and primitives give, and `World`, `Handle` and
`Bytes`, which the world primitives thread. For display; `sourceTypeTable`
is what the checker reads. The agent's `sourceTypes` derives the same list
from the primitives' schemes, and its tests check that both this list and
the table agree with it. -/
def sourceTypeNames : List String :=
  ["Int", "Bool", "Seq Int", "Seq Bool", "Text", "World", "Handle", "Bytes"]

/-- The type constructors a source stack effect may write, which give
exactly the types `sourceTypeNames` lists: `Int`, `Bool`, `Text`, `World`,
`Handle` and `Bytes`, which take no arguments, and `Seq`, which takes one,
`Int` or `Bool`. The kernel's `Unit` is not one (`dec.source-type-names`). -/
def sourceTypeTable : String → Option TypeInfo
  | "Int" | "Bool" | "Text" | "World" | "Handle" | "Bytes" => some { arity := 0 }
  | "Seq" => some {
      arity := 1
      admits := fun
        | [.con "Int" [] _] | [.con "Bool" [] _] => true
        | _ => false }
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
          some (tree, if args.isEmpty && head == "Seq" then .bareSeq else .wrongArity)
        else if !info.admits (args.map (typeOfTree · .many)) then some (tree, .notAdmitted)
        else args.findSome? (unknownPart table)
  match tree with
  | .name head _ => applied head []
  | .app head _ args _ => applied head args
  | .quotation input output _ => (input ++ output).findSome? fun
      | .row .. => none
      | .value _ type _ _ => unknownPart table type

/-- The first declared type in `effect` that `env` does not know, as a
`firth.type.unknown-type` diagnostic at the part of it that is not known,
written as the source writes it as the subject. When that part is the whole
type, the report covers the usage and refinement written after it too. -/
def unknownType (env : Env) (effect : StackEffect) : Option Diagnostic :=
  match env.typeInfo with
  | none => none
  | some table => (effect.input ++ effect.output).findSome? fun item =>
      match item with
      | .value _ type _ => (unknownPart table type.tree).map fun (part, reason) =>
          { code := "firth.type.unknown-type"
            primary := if part == type.tree then type.span else part.span
            state := .empty
            subject := some part.render
            unknownReason := some reason }
      | .row _ _ => none

/-- `schemeOfEffect`, once every type the effect declares is one `env`
knows. -/
def schemeIn (env : Env) (effect : StackEffect) : Except Diagnostic Scheme :=
  match unknownType env effect with
  | some diagnostic => .error diagnostic
  | none => schemeOfEffect effect

private def usageCeiling : AUsage → Nat
  | .many | .linear => 0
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
