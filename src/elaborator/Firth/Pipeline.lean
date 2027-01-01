import elaborator.Firth.Parser
import elaborator.Firth.Names
import elaborator.Firth.Erasure
import elaborator.Firth.StackEffect
import elaborator.Firth.PlacementCheck
import elaborator.Firth.Account
import elaborator.Firth.Declarations
import Std.Data.HashMap

namespace Firth.Elaborator

open Firth.Elaborator.StackEffect

structure CheckedWord where
  name : String
  scheme : Scheme
  program : KernelProgram
  warnings : List LintWarning := []
  /-- The calls of generic words and primitives in `program`, which still
  names them as the source does until `monomorphise` names their instances. -/
  sites : List Site := []
  /-- For a generic word, its type variables that must stand for types whose
  values may be copied, and where it copies or drops one. -/
  needs : List Need := []
  /-- The word's stack effect in the source. -/
  boundary : Span := emptySpan
  deriving Repr, BEq

/-- The checked words of a file. As `elaborateWith` leaves it, `words` holds
the generic words too, each checked once for every type; `monomorphise` moves
those to `generic` and puts their instances in their place. `types` are the
types the file declares, and `instances`, which `monomorphise` fills, each of
those at each choice of arguments the program reaches. -/
structure CheckedProgram where
  words : List CheckedWord
  generic : List CheckedWord := []
  types : List DeclaredType := []
  instances : Firth.Interpreter.Decls := []
  /-- Every name the file declares, with what it is (`ownNames`): a generic word
  too, and no instance of one. -/
  names : List (String × NameKind) := []
  deriving Repr, BEq

inductive PipelineDiagnostic where
  | parse (error : ParseError)
  | erasure (word : String) (error : ErasureError)
  | stackEffect (diagnostic : StackEffect.Diagnostic)
  /-- A `match` in `word` that the checker refused. -/
  | matched (word : String) (fault : MatchFault)
  /-- `word` is accepted as it was erased, but it is not clear that its values
  are where the source means them (`PlacementCheck.lean`). -/
  | misplaced (word : String) (refusal : PlacementCheck.Refusal)
  /-- `word` was not type-checked: at `span` it calls `callee`, whose
  declared effect is not a type scheme, so there is nothing to check the
  call against. -/
  | unchecked (word callee : String) (span : Span)
  /-- `inner`, a report in `word` that depends on the declared effects of
  `callees`, words it calls that have errors of their own. The edit its hint
  offers was checked against the effects of `edits` too, other such words
  the report itself does not depend on. -/
  | assumes (word : String) (callees edits : List String) (inner : PipelineDiagnostic)
  deriving Repr, BEq

/-- A word of a directly imported file: its canonical key, its declared
effect, whether that file exports it, and that file's path. The file was
checked, so the word's body has that effect. -/
structure ImportedWord where
  name : String
  effect : StackEffect
  exported : Bool
  source : String

/-- What a file's direct imports give it: their words, and their types with
those these are made of. -/
structure ImportedNames where
  words : List ImportedWord := []
  types : List ImportedType := []
  /-- False for a file that does not parse, when a file it imports cannot be
  read either. -/
  known : Bool := true

structure PipelineConfig where
  erasureEnv : EffectEnv := {}
  typingEnv : Env := { literal := defaultLiteralType, typeInfo := some sourceTypeTable }
  requestId : String := "firth.elaborator"
  sourcePath : String := "<source>"
  /-- Whether two reports read the same. A caller that renders reports
  compares what it renders, so that a difference no reader sees does not
  count. -/
  sameReport : PipelineDiagnostic → PipelineDiagnostic → Bool := (· == ·)
  /-- Whether a hint's edit is applied and checked before it is offered
  (`withCallAccount`, `checkLocalsEdits`). -/
  checkEdits : Bool := true
  /-- The words and types of the files this file imports directly
  (`dec.multi-file-imports`). The declared effects of the exported words join
  the environments; the rest only let a reference to one be reported as not
  exported. -/
  imported : ImportedNames := {}
  /-- The declared types the file can hold, its own and those of its imports,
  and the words they generate. Filled by `elaborateWith`. -/
  types : List DeclaredType := []
  generated : List WordDefinition := []

inductive ElaborationResult where
  | success (program : CheckedProgram)
  | failure (diagnostics : List PipelineDiagnostic)
  deriving Repr, BEq

private def signatureUsages : List StackItem → List Usage
  | [] => []
  | .row _ _ :: rest => signatureUsages rest
  | .value _ type _ :: rest => type.usage :: signatureUsages rest

private def signatureRows : List StackItem → List String
  | [] => []
  | .row name _ :: rest => name :: signatureRows rest
  | .value .. :: rest => signatureRows rest

private def signatureOfEffect (effect : StackEffect) : Signature :=
  -- Surface effects are bottom-to-top; erasure states and signatures are top-first.
  let shapes (items : List StackItem) := (items.filter fun
    | .value .. => true
    | .row .. => false).reverse.map (shapeOfItem (rowOfItems effect.input))
  let variables (items : List StackItem) := items.reverse.filterMap fun
    | .value _ { tree := .name written _, .. } _ =>
        some (if isTypeVariable written then some written else none)
    | .value .. => some none
    | .row .. => none
  { input := signatureUsages effect.input.reverse
    output := signatureUsages effect.output.reverse
    inputShapes := shapes effect.input
    outputShapes := shapes effect.output
    inputVariables := variables effect.input
    outputVariables := variables effect.output
    rowPreserving := signatureRows effect.input == signatureRows effect.output
    rows := (rowOfItems effect.input, rowOfItems effect.output)
    closed := (signatureRows effect.input).isEmpty }

private def lookupSignature (name : String) : List (String × Signature) → Option Signature
  | [] => none
  | (candidate, signature) :: rest =>
      if candidate == name then some signature else lookupSignature name rest

private def makeErasureEnv (config : PipelineConfig)
    (words : List WordDefinition) : EffectEnv :=
  let localSignatures :=
    words.map (fun word => (word.name, signatureOfEffect word.effect))
  { config.erasureEnv with
    word := fun name =>
      match lookupSignature name localSignatures with
      | some signature => some signature
      | none => config.erasureEnv.word name }

/-- Name resolution for a file of this program: the words the environments
define outside the program stay external, and the imported words are
candidates as `resolveEach` says, so a word an import does not export is
never resolved through the environment. -/
private def resolveFile (config : PipelineConfig) (declarations : List Declaration) :
    Except ParseError (List (WordDefinition × Option ParseError) × Option ParseError) := do
  let (words, stop) ← resolveEach declarations
    (fun name => (config.erasureEnv.word name).isSome && !config.imported.words.any (·.name == name) &&
      !config.generated.any (·.name == name))
    (config.imported.words.map fun word => { name := word.name, exported := word.exported, source := word.source })
    config.imported.types
  -- Each `match` is written as the `if`s it means before anything else reads
  -- the body.
  pure (words.map fun
    | (word, none) => match writeMatches config.types word.body with
        | .ok (body, matches_) => ({ word with body, matches_ }, none)
        | .error error => (word, some error)
    | refused => refused, stop)

/-- `config` with the types the file declares, `own`, and those its imports
bring; and with the declared effects of the words its imports export, and of
the operations the types generate, in its environments, for erasure and for
typing. -/
private def withDeclarations (config : PipelineConfig) (own : List DeclaredType) : PipelineConfig :=
  let types := own ++ config.imported.types.map (·.type)
  let generated := types.flatMap generatedWords
  let effects := (config.imported.words.filter (·.exported)).map (fun word => (word.name, word.effect)) ++
    generated.map fun word => (word.name, word.effect)
  let known : Std.HashMap String (Signature × Option Scheme) := effects.foldl (init := {})
    fun known (name, effect) =>
      if known.contains name then known
      else known.insert name (signatureOfEffect effect, (schemeOfEffect effect).toOption)
  { config with
    types, generated
    erasureEnv := { config.erasureEnv with
      word := fun name =>
        match known.get? name with
        | some (signature, _) => some signature
        | none => config.erasureEnv.word name }
    typingEnv := { config.typingEnv with
      typeInfo := config.typingEnv.typeInfo.map (typeTable · types)
      word := fun name =>
        match known.get? name with
        | some (_, scheme) => scheme
        | none => config.typingEnv.word name } }

/-- Source refinement annotations are not checked: nothing translates them
into obligations (PRD goal G4 is open). Reject them before erasure can discard
the predicates, so that an annotation is never read as checked. -/
private def unsupportedSourceRefinements (word : WordDefinition) : List PipelineDiagnostic :=
  (word.effect.input ++ word.effect.output).flatMap fun item =>
    match item with
    | .row .. => []
    | .value _ type _ =>
        type.refinements.map fun refinement =>
          .parse { code := "firth.refinement.unsupported-source"
                   primary := refinement.span, actual := some word.name, cause := .validation }

/-- A refused `if` recounted from the source, value by value, so its
diagnostic can name the operation and the values responsible. Diagnostics
only: it never changes what is accepted. -/
private def accountFor (config : PipelineConfig) (source : String)
    (words : List WordDefinition) (span : Span) : Option IfAccount :=
  Account.ofIf {
    words := words ++ config.generated
    primitive := fun name => (config.typingEnv.primitive name).bind Account.primitiveShape
    external := fun name => (config.erasureEnv.word name).bind fun signature =>
      if !signature.rowPreserving then none else some
      (signature.input.length, signature.output.length)
    source
    target := span.start.offset } span

private def withAccount (config : PipelineConfig) (source : String)
    (words : List WordDefinition) : PipelineDiagnostic → PipelineDiagnostic
  | .erasure word (.branchShape span onTrue onFalse locals _) =>
      .erasure word (.branchShape span onTrue onFalse locals (accountFor config source words span))
  | .stackEffect diagnostic =>
      if diagnostic.code == "firth.type.branch-mismatch" then
        .stackEffect { diagnostic with ifAccount := accountFor config source words diagnostic.primary }
      else .stackEffect diagnostic
  | other => other

/-- Where in the source an erasure report is. -/
def erasureSpan : ErasureError → Span
  | .duplicateLocal _ span | .unboundLocal _ span | .unsupportedCapture _ span
  | .missingStackValue span _ | .linearCopy _ span .. | .linearUnused _ span ..
  | .unresolvedEffect _ span | .effectUnderflow _ span _ _ | .usageMismatch _ span
  | .unsupportedLiteral span | .unsupportedAtom _ span | .untrackedStack _ span _
  | .branchShape span .. | .hiddenLocal _ span | .linearBranch _ span ..
  | .missingCondition span _ => span

/-- Where in the source a report is. -/
def PipelineDiagnostic.span? : PipelineDiagnostic → Option Span
  | .parse error => some error.primary
  | .erasure _ error => some (erasureSpan error)
  | .stackEffect diagnostic => some diagnostic.primary
  | .matched _ fault => some fault.primary
  | .misplaced _ refusal => some refusal.span
  | .unchecked _ _ span => some span
  | .assumes _ _ _ inner => inner.span?

/-- The stage that made a report, in the order the stages run: names and
`locals` order, erasure, typing, the places of the values. -/
private def PipelineDiagnostic.stage : PipelineDiagnostic → Nat
  | .parse _ | .unchecked .. => 0
  | .erasure .. => 1
  | .stackEffect _ => 2
  | .matched _ fault => match fault.reason with
      | .depth .. => 1
      | _ => 2
  | .misplaced .. => 3
  | .assumes _ _ _ inner => inner.stage

/-- The end of the `locals` block that binds the name at `span`, if one in
`items` does. -/
private def bindingBlockEnd (span : Span) : List Item → Option Nat
  | [] => none
  | .locals names body block :: rest =>
      if names.any (·.span == span) then some block.stop.offset
      else (bindingBlockEnd span body).orElse fun _ => bindingBlockEnd span rest
  | .quotation body _ :: rest => (bindingBlockEnd span body).orElse fun _ => bindingBlockEnd span rest
  | _ :: rest => bindingBlockEnd span rest

/-- How far checking got in its stage when it made a report, as a source
offset: a stage checks a word's body in order, and a construct once it has
checked what is inside it, so most reports are made where they end. Two are
placed before the point they are made at. The comparison with the declared
effect is at the signature but comes after the body, and a `locals` name left
on the stack is found where its block ends. -/
private def PipelineDiagnostic.reached (word : WordDefinition) : PipelineDiagnostic → Nat
  | .stackEffect diagnostic =>
      if diagnostic.code == "firth.type.declared-effect-mismatch" then word.span.stop.offset
      else diagnostic.primary.stop.offset
  | .erasure _ (.linearUnused _ span ..) | .erasure _ (.untrackedStack _ span _) =>
      (bindingBlockEnd span word.body).getD span.stop.offset
  | .assumes _ _ _ inner => inner.reached word
  | other => (other.span?.map (·.stop.offset)).getD 0

/-- The words whose declared effects were read to check the edit a report's
hint offers: a misordered `locals` block (`checkLocalsEdits`), whose hint
says either that the edit fixes the word or that the body was written for the
names as they are, a call handed its values out of order
(`withCallAccount`), a refused `if` (`branchEdit`), a condition written
after its quotations (`conditionEdit`), or an operation handed fewer values
than it takes (`shortEdit`). -/
private def PipelineDiagnostic.editConsulted : PipelineDiagnostic → List String
  | .parse error => (error.localsBlocks.flatMap (·.consulted)).eraseDups
  | .stackEffect diagnostic =>
      ((diagnostic.callAccount.bind (·.edit)).map (·.consulted)).getD [] ++
        ((diagnostic.ifAccount.bind (·.edit)).map (·.consulted)).getD [] ++
        ((diagnostic.conditionEdit.map (·.consulted)).getD [])
  | .erasure _ (.branchShape _ _ _ _ (some account)) => ((account.edit.map (·.consulted)).getD [])
  | .erasure _ (.effectUnderflow _ _ (some account) _) => ((account.edit.map (·.consulted)).getD [])
  | .assumes _ _ _ inner => inner.editConsulted
  | _ => []

/-- Where the two branches of the `if` at `span` are in the source, or the `if`
itself when it is not written after two quotations. -/
private partial def branchSpans (span : Span) : List Item → Option (Span × Span)
  | .quotation onTrue first :: .quotation onFalse second :: .atom name place :: rest =>
      if place == span then some (first, second) else
      (branchSpans span onTrue).orElse fun _ => (branchSpans span onFalse).orElse fun _ =>
        branchSpans span (.atom name place :: rest)
  | .quotation body _ :: rest | .locals _ body _ :: rest =>
      (branchSpans span body).orElse fun _ => branchSpans span rest
  | .atom _ place :: rest => if place == span then some (place, place) else branchSpans span rest
  | _ :: rest => branchSpans span rest
  | [] => none

/-- A checker error in a word whose body, followed as written, hands an
earlier word or primitive a value it does not take (`Account.firstMisfed`),
or one inside the reported span: reported at that operation instead. The checker infers a quotation's input
from what its body does, so there such a mistake can surface later, at an
operation the author did not get wrong, with inferred types, which read `_`.
Only when the walk knows the type of every value the operation gets, or the
operation is handed fewer values than it takes (`Account.firstMisfed`),
which is reported as such, with the values it gets. It never changes what
is accepted: the checker refused the word either way. -/
private def withFirstMisfed (config : PipelineConfig) (source : String)
    (words : List WordDefinition) (diagnostic : StackEffect.Diagnostic) : StackEffect.Diagnostic :=
  let found : Option StackEffect.Diagnostic := do
    -- A refused `if` has its own account (`Account.ofIf`), which names an
    -- operation in a branch handed the wrong values, and says which of them
    -- come from below the `if`.
    -- Two are no part of that account: one before both branches, which gave
    -- them the values they are refused for, and one in a branch handed only
    -- values the branch pushed, which is wrong whatever is below the `if`.
    let isIf := diagnostic.code == "firth.type.branch-mismatch"
    if isIf && diagnostic.branchInput.isNone then none else
    let name ← diagnostic.word
    let word ← words.find? fun (word : WordDefinition) => word.name == name
    let account ← Account.firstMisfed {
      words := words ++ config.generated
      primitive := fun name => (config.typingEnv.primitive name).bind Account.primitiveShape
      external := fun name => (config.erasureEnv.word name).bind fun signature =>
        if !signature.rowPreserving then none else some
        (signature.input.length, signature.output.length)
      source
      target := 0 } word
    -- Earlier in the source than the reported operation, or inside it, as
    -- in the quotation whose `compose` erasure reports. A `dip` or `compose`
    -- reported where a word or primitive is written is one erasure wrote.
    -- The reported operation itself, handed fewer values than it takes, is
    -- reported as such too: typing reports it as a mismatch against the
    -- values the word was given, which it only has because the word's own
    -- input stack is open.
    if (account.span.start.offset == diagnostic.primary.start.offset &&
          !(diagnostic.subject == some "dip" || diagnostic.subject == some "compose") &&
          account.missing == 0) ||
        account.span.start.offset ≥ diagnostic.primary.stop.offset then none else
    let ownFault (branch : Span) := account.missing == 0 && branch.contains account.span &&
      account.valuesStart.any (branch.start.offset ≤ ·)
    if isIf && !(branchSpans diagnostic.primary word.body).any (fun (onTrue, onFalse) =>
        account.span.stop.offset ≤ onTrue.start.offset || ownFault onTrue || ownFault onFalse) then none else
    let subject := ((account.operation.drop 1).dropEnd 1).toString
    let stack (types : List AType) : AStack := types.foldl AStack.snoc (.row (.mvar 0))
    if account.missing > 0 then
      let state := stack (account.types.map (·.getD (.mvar 0 .many)))
      pure { diagnostic.movedTo "firth.type.stack-underflow" account.span state subject with
             callAccount := some account } else
    let primitive := account.operation.startsWith "`prim "
    let wanted := account.inputs.map (·.type)
    if let some fault := Account.quotationFault account then
      let got ← account.types.mapM id
      pure { diagnostic.movedTo fault.reason.code account.span (stack got) subject with
        expected := some (stack wanted), actual := some (stack got), callback := some fault } else
    let got ← account.types.mapM fun (type : Option AType) => type.filter (·.isKnown)
    if !wanted.all (·.isKnown) then none else
    let code := if primitive then "firth.type.primitive-input-mismatch" else "firth.type.word-input-mismatch"
    pure { diagnostic.movedTo code account.span (stack got) subject with
      expected := some (stack wanted), actual := some (stack got) }
  found.getD diagnostic

/-- An erasure report as the author should see it. Erasure knows a value's
usage and not its type, so it accepts a Text where the `World` is wanted, takes
the result for the `World`, and refuses a later call that is right, as the
second write in `prim io.read-all dup prim io.write-out prim io.write-out`.
Such a report is placed at the first call handed a value it does not take
(`withFirstMisfed`), as the checker reports the same mistake with an `Int`. -/
private def fromErasure (config : PipelineConfig) (source : String)
    (words : List WordDefinition) (word : WordDefinition) (error : ErasureError) : PipelineDiagnostic :=
  match error with
  | .usageMismatch name span =>
      let code := "firth.linearity.usage-mismatch"
      let found := withFirstMisfed config source words
        { code, primary := span, state := .row (.mvar 0), subject := some name, word := some word.name }
      if found.code == code then .erasure word.name error else .stackEffect found
  | _ => .erasure word.name error

/-- The dictionary words a body calls, where, outside the `locals` that
shadow them. -/
private partial def calledWords (bound : List String) : List Item → List (String × Span)
  | [] => []
  | .word name span :: rest =>
      (if bound.contains name then [] else [(name, span)]) ++ calledWords bound rest
  | .quotation items _ :: rest => calledWords bound items ++ calledWords bound rest
  | .locals names items _ :: rest =>
      calledWords (names.map (·.name) ++ bound) items ++ calledWords bound rest
  | _ :: rest => calledWords bound rest

/-- The spans of the uses of the local that `binding` binds, in source order. -/
private partial def usesOf (binding : LocatedName) (bound : Bool) : List Item → List Span
  | [] => []
  | .word name span :: rest =>
      (if bound && name == binding.name then [span] else []) ++ usesOf binding bound rest
  | .quotation items _ :: rest => usesOf binding bound items ++ usesOf binding bound rest
  | .locals names items _ :: rest =>
      let inside := names.contains binding || (bound && !names.any (·.name == binding.name))
      usesOf binding inside items ++ usesOf binding bound rest
  | _ :: rest => usesOf binding bound rest

/-- Whether a report may come only from a quotation that would need two
stacks: another mistake at the same place says more. -/
private def aboutStacks (diagnostic : StackEffect.Diagnostic) : Bool :=
  diagnostic.code == "firth.type.occurs-check" ||
    diagnostic.callback.any fun fault => fault.reason matches .elsewhere

/-- Whether a report comes from the values an operation is given, or a word or
the two branches of an `if` leave, whichever stacks quotations run on: two of
them are of different types, both fully known, and neither is a quotation's. A
quotation's input is not looked at, nor a branch that cannot run where it is:
the type that differs there may be of a value below what the quotation takes,
which says only that it ran on another stack before. -/
private def aboutValues (diagnostic : StackEffect.Diagnostic) : Bool :=
  let rec differ : AStack → AStack → Bool
    | .snoc one left, .snoc other right => (match left, right with
        | .quotation .., _ | _, .quotation .. | .mvar .., _ | _, .mvar .. => false
        | _, _ => left.isKnown && right.isKnown && left != right) || differ one other
    | _, _ => false
  ["firth.type.primitive-input-mismatch", "firth.type.word-input-mismatch",
    "firth.type.declared-effect-mismatch", "firth.type.branch-mismatch"].contains diagnostic.code &&
    diagnostic.branchInput.isNone && ((diagnostic.expected.bind fun one => diagnostic.actual.map (differ one)).getD false)

/-- Whether `result` got further than the report `than` on `word`. -/
private def getsPast (word : WordDefinition) (than : StackEffect.Diagnostic) :
    Except StackEffect.Diagnostic α → Bool
  | .ok _ => true
  | .error found => (PipelineDiagnostic.stackEffect found).reached word >
      (PipelineDiagnostic.stackEffect than).reached word

/-- The locals among `held` that hold a quotation of known effect and are used
before byte `reached`, with their uses. Those used more than once come first,
and among these the one used last before `reached`. Erasure binds a local again
in each quotation that captures it: such a binding is at its first use there,
and has no uses here. -/
private def heldBefore (word : WordDefinition) (reached : Nat) (held : List HeldLocal) :
    List (HeldLocal × List Span) :=
  let used := (held.filter (·.effect.isSome)).eraseDups.filterMap fun local_ =>
    let uses := usesOf local_.binding false word.body
    let last := if uses.isEmpty then some local_.binding.span else
      (uses.filter (·.start.offset < reached)).getLast?
    last.bind fun last => if last.start.offset < reached then some (last.start.offset, local_, uses) else none
  let sorted := (used.mergeSort fun one other => one.1 ≥ other.1).map (·.2)
  sorted.filter (·.2.length != 1) ++ sorted.filter (·.2.length == 1)

/-- The key of the word below, which no source can name. -/
private def renewName (takes leaves : Nat) : String := s!" renew {takes} {leaves}"

/-- That word: it takes a quotation that takes and leaves so many values, and
gives back one alike that runs on any stack. It is only checked, never made
part of a program. -/
private def renewWord (takes leaves : Nat) : Option WordDefinition :=
  let types (name : String) (count : Nat) := (List.range count).map fun index => s!"{name}{index}"
  let values (names : List String) := " ".intercalate (names.map fun name => s!"{name.toLower}:{name}")
  let (taken, left) := (types "A" takes, types "B" leaves)
  let quotation (row : String) := s!"[ {row} {values taken} -- {row} {values left} ]"
  let source := s!": renew (forall ρ ρ1 ρ2 {" ".intercalate (taken ++ left)}; ρ held:{quotation "ρ1"} -- ρ own:{quotation "ρ2"}) ;"
  match parse source with
  | .success file => (collectWords file.declarations).head?.map ({ · with name := renewName takes leaves })
  | .failure _ => none

/-- `items` with the word named beside it after each use of a local at one of `uses`. -/
private partial def renewedAt (uses : List (Span × String)) (items : List Item) : List Item :=
  items.flatMap fun
    | .word name span => match uses.lookup span with
        | some renew => [.word name span, .word renew span]
        | none => [.word name span]
    | .quotation body span => [.quotation (renewedAt uses body) span]
    | .locals names body span => [.locals names (renewedAt uses body) span]
    | item => [item]

/-- The uses of the locals `known`, each with the word that gives it a
quotation of its own. -/
private def renewedUses (known : List (HeldLocal × List Span)) : List (Span × String) :=
  known.flatMap fun (local_, uses) => match local_.effect with
    | some (takes, leaves) => uses.map (·, renewName takes leaves)
    | none => []

/-- `env` and `typing` with the words `renewedUses known` names. -/
private def withRenewWords (env : EffectEnv) (typing : Env) (known : List (HeldLocal × List Span)) :
    EffectEnv × Env :=
  let words : List (String × Signature × Scheme) := ((known.filterMap (·.1.effect)).eraseDups).filterMap fun (takes, leaves) => do
    let renew ← renewWord takes leaves
    pure (renew.name, signatureOfEffect renew.effect, ← (schemeOfEffect renew.effect).toOption)
  ({ env with word := fun name => ((words.lookup name).map fun (found : Signature × Scheme) => found.1).or (env.word name) },
   { typing with word := fun name => ((words.lookup name).map fun (found : Signature × Scheme) => found.2).or (typing.word name) })

/-- The work (`ErasureResult.work`) that the search for a word's stacks may do, over all the
programs it checks. It is counted and not timed, so a word is accepted or refused
alike everywhere. The first check of the word is not counted. -/
def searchLimit : Nat := 20000000

/-- That for a word with an edit made only to say in a report what it does. -/
private def editSearchLimit : Nat := searchLimit / 10

/-- A search with the work it may still do, or `none` once it had to stop. -/
private abbrev SearchM := StateM (Option Nat)

/-- Whether `erased` may be checked, whose work is then taken from what is left. -/
private def spend (erased : ErasureResult) : SearchM Bool := modifyGet fun
  | none => (false, none)
  | some left =>
      if erased.work ≤ left then (true, some (left - erased.work)) else (false, none)

/-- What `settle` found: the last choice that got further, or the first where
the search stopped, what the checker said of the first, and the work left for
`twoStacks`, `none` where the search stopped. -/
private structure Settled (α : Type) where
  env : EffectEnv
  erased : ErasureResult
  result : Except StackEffect.Diagnostic α
  first : Option StackEffect.Diagnostic
  left : Option Nat

/-- A word erased and checked. A value on the stack has one type, so a
quotation in a local has one row, while two uses of the local can lie on two
stacks. A word the checker accepts as it is erased first is left so. Where it
refuses the word, the locals that hold a quotation of known effect are parked
(`EffectEnv.parked`): first, together, those that erasure saw run on two
stacks (`ErasureResult.split`), when they are more than eight and that gets the
check further. Then the first of these that gets the check further is
gone on from: one more of them, one captured by several quotations in all of
them, all of them, all that are parked but one, all of them but one. Those used
nearest before the report come first (`heldBefore`), so the order in which a
block names its locals decides nothing. A report at the same place gets
further when it is no longer one that two stacks can cause (`aboutStacks`).
No other choice helps against a report about values (`aboutValues`), and of a
kind of choice only the nearest eight are tried. Where there are more than
four, and neither the nearest one nor parking all helps, nor a quotation of
its own at every use, no more are tried. A word is searched once more with
each call that returns a quotation at a row of its caller's stack made on that
stack (`Signature.atHome`), where that gets it accepted, and else once more
with each quotation that leaves one tied to its stack run where it stands
(`EffectEnv.tiedInPlace`), and so each word that returns one at its row, and
the one it returns (`Signature.inPlace`). Not every choice is tried, so a word that only
another one makes acceptable is refused. The search stops before a check that
would take it past `limit`, and the word is then refused with its first
report. -/
private def settle (limit : Nat) (env : EffectEnv) (typing : Env) (word : WordDefinition)
    (check : Env → ErasureResult → Except StackEffect.Diagnostic α) :
    Except ErasureError (Settled α) := do
  let attempt (env : EffectEnv) (parked : List LocatedName) :
      SearchM (Option (EffectEnv × ErasureResult × Except StackEffect.Diagnostic α)) := do
    if (← get).isNone then pure none else
    let env := { env with parked }
    match erase env word.effect word.body with
    | .error _ => pure none
    | .ok erased => pure (if ← spend erased then some (env, erased, check typing erased) else none)
  let rec go (fuel : Nat) (current : EffectEnv × ErasureResult × Except StackEffect.Diagnostic α) :
      SearchM (EffectEnv × ErasureResult × Except StackEffect.Diagnostic α) := do
    match fuel, current.2.2 with
    | 0, _ | _, .ok _ => pure current
    | fuel + 1, .error diagnostic =>
        if aboutValues diagnostic then pure current else
        let reached := (PipelineDiagnostic.stackEffect diagnostic).reached word
        let near := heldBefore word reached current.2.1.held
        let known := near.map (·.1.binding)
        let parked := current.1.parked
        let free := known.filter (!parked.contains ·)
        let all := free ++ parked
        let without (parked : List LocatedName) :=
          ((known.filter parked.contains).take 8).map fun one => parked.filter (· != one)
        -- The bindings of one local in the quotations that capture it.
        let captured := ((near.filter (·.2.isEmpty)).map (·.1.binding)).filter free.contains
        let together := (captured.map (·.name)).eraseDups.filterMap fun name =>
          let same := captured.filter (·.name == name)
          if same.length > 1 && same.length < free.length then some (same ++ parked) else none
        let one := (free.take 8).map (· :: parked)
        let every := if free.length > 1 then [all] else []
        let rest := one.drop 1 ++ together.take 8 ++ every ++
          without parked ++ (if free.isEmpty then [] else without all)
        -- Whether two stacks can be to blame. With few locals it is not asked.
        -- What is reported once all is typed, as a type nothing decides, is
        -- past the report wherever it lies.
        let blamed : SearchM Bool := do
          if near.length ≤ 4 then pure true else
          let (env, typing) := withRenewWords env typing near
          match erase env word.effect (renewedAt (renewedUses near) word.body) with
          | .error _ => pure true
          | .ok erased =>
              if !(← spend erased) then pure false else
              let found := check typing erased
              pure (getsPast word diagnostic found ||
                (found matches .error { code := "firth.type.undetermined-type-argument", .. }))
        let further (tries : List (List LocatedName)) := tries.findSomeM? fun parked => do
          pure <| (← attempt current.1 parked).bind fun found =>
            let clearer := match found.2.2 with
              | .ok _ => true
              | .error other => aboutStacks diagnostic && !aboutStacks other &&
                  (PipelineDiagnostic.stackEffect other).reached word == reached
            if clearer || getsPast word diagnostic found.2.2 then some found else none
        match ← further (one.take 1) with
        | some found => go fuel found
        | none =>
            if near.isEmpty then pure current else
            -- Lazy, as `||` runs both and an unneeded check would count.
            if !(← blamed <||> Option.isSome <$> further every) then pure current else
            match ← further rest with
            | some found => go fuel found
            | none => pure current
  let env := { env with parked := [] }
  let erased ← erase env word.effect word.body
  let first := (env, erased, check typing erased)
  let searchFrom (first : EffectEnv × ErasureResult × Except StackEffect.Diagnostic α) := do
    let start ← match first.2.2 with
      | .ok _ => pure first
      | .error diagnostic =>
          if aboutValues diagnostic || first.2.1.split.length ≤ 8 then pure first else
          pure (((← attempt first.1 first.2.1.split).filter fun found =>
            getsPast word diagnostic found.2.2).getD first)
    go (4 * (first.2.1.held.length + 1)) start
  let search : SearchM (EffectEnv × ErasureResult × Except StackEffect.Diagnostic α) := do
    let found ← searchFrom first
    -- Whether a word called returns a quotation at a row of its caller's
    -- stack, for those that are called on that stack first or are not.
    let returning (home : Bool) := (calledWords [] word.body).any fun (name, _) =>
      (env.word name).any fun signature => anchoredOutput { signature with atHome := true } &&
        (signature.rowPreserving && anchoredOutput signature) == home
    let accepted (env : EffectEnv) := do
      let some other ← attempt env [] | pure none
      let other ← searchFrom other
      pure (if other.2.2.toOption.isSome then some other else none)
    if found.2.2.toOption.isSome then pure found else
    let moved ← if returning false then
        accepted { env with word := fun name => (env.word name).map ({ · with atHome := true }) }
      else pure none
    if let some moved := moved then pure moved else
    -- Only a parked local, or a word that returns a quotation at such a row,
    -- ties one to the stack of a body.
    if first.2.1.held.isEmpty && !returning true && !returning false then pure found else
    -- It gets half of what is left, so that work remains for the report.
    let some left ← get | pure found
    set (some (left / 2))
    let inPlace ← accepted { env with
      tiedInPlace := true, word := fun name => (env.word name).map ({ · with inPlace := true }) }
    let unused := (← get).getD 0
    set (some (left - left / 2 + unused))
    pure (inPlace.getD found)
  let (found, left) := search.run (some limit)
  let (env, erased, result) := if left.isNone then first else found
  pure { env, erased, result, left, first := match first.2.2 with | .ok _ => none | .error found => some found }

/-- The report for a word refused with `diagnostic`, when it is refused
because two uses of a local need the quotation it holds to run on two stacks.
That is checked, not guessed. With a quotation of its own at every use of the
held locals, or of one of them, checking gets past the report. It does not
once two uses of one local share its quotation again, wherever that local is
parked. Only quotations of known effect are looked at, and only the
locals and uses nearest before the report, so that the tries do not grow with
the word: where they do not show it, the checker's own report stands. What it finds
once the search had to stop is not to be used. -/
private def twoStacks (env : EffectEnv) (typing : Env) (word : WordDefinition) (held : List HeldLocal)
    (check : Env → ErasureResult → Except StackEffect.Diagnostic α)
    (diagnostic : StackEffect.Diagnostic) : SearchM (Option StackEffect.Diagnostic) := do
  let reached := (PipelineDiagnostic.stackEffect diagnostic).reached word
  -- A type argument that nothing decides is reported once every stack fits.
  let settled := aboutValues diagnostic || diagnostic.code == "firth.type.undetermined-type-argument"
  let near := if settled then [] else heldBefore word reached held
  let known := near.filter (·.2.length > 1)
  if known.isEmpty then pure none else
  let (env, typing) := withRenewWords env typing known
  let past (parked : List LocatedName) (uses : List (Span × String)) : SearchM Bool := do
    if (← get).isNone then pure false else
    match erase { env with parked } word.effect (renewedAt uses word.body) with
    | .error _ => pure false
    | .ok erased => pure ((← spend erased) && getsPast word diagnostic (check typing erased))
  -- With a quotation of its own at each use no local need be parked.
  let some each ← (known :: (if known.length > 1 then (known.take 4).map ([·]) else [])).findM? fun each =>
    past (if each.length == known.length then [] else env.parked) (renewedUses each) | pure none
  let others (local_ : HeldLocal) := if each.length == known.length then [] else
    env.parked.filter (· != local_.binding)
  -- Whether the report comes back once the uses `shared` of `local_` are of one quotation.
  let clash (local_ : HeldLocal) (shared : List Span) : SearchM Bool := do
    let uses := (renewedUses each).filter fun (span, _) => !shared.contains span
    for parked in [others local_, local_.binding :: others local_, near.map (·.1.binding)] do
      if ← past parked uses then return false
    return true
  (each.take 8).findSomeM? fun (local_, uses) => do
    if !(← clash local_ uses) then pure none else
    -- The first use that clashes with one before it, by halving.
    let rec first (fuel low high : Nat) : SearchM Nat := do
      match fuel with
      | 0 => pure high
      | fuel + 1 => if low + 1 ≥ high then pure high else
          let middle := (low + high) / 2
          if ← clash local_ (uses.take middle) then first fuel low middle else first fuel middle high
    let count ← first uses.length 1 uses.length
    let some here := uses[count - 1]? | pure none
    let some other ← ((uses.take (count - 1)).reverse.take 8).findM? fun other => clash local_ [other, here]
      | pure none
    -- Nor does any choice of the quotations that capture it to park it in help.
    let captured := ((near.filter fun (one, uses) => uses.isEmpty && one.binding.name == local_.binding.name).map
      (·.1.binding)).take 4
    let choices := captured.foldl (init := [[], [local_.binding]]) fun sets one => sets ++ sets.map (one :: ·)
    let shared := (renewedUses each).filter fun (span, _) => span != here && span != other
    if ← choices.anyM fun parked => past (parked ++ others local_) shared then pure none else
    -- What the checker says of the call it was at is not about these two uses.
    -- The stacks shown stay those of the checker's report: no others are known.
    let moved := diagnostic.movedTo "firth.type.quotation-two-stacks" here diagnostic.state local_.binding.name
    pure <| some { moved with
      expected := diagnostic.expected, actual := diagnostic.actual, word := some word.name
      twoStacks := some { held := local_.binding.name, other } }

/-- What checking a word within a limit came to. A search that stopped is no
answer, so it is neither of the others. -/
private inductive Outcome where
  /-- The word is typed. `misplaced` is what the check of where its values lie
  refuses, made only when it is asked for: it says nothing of what the author
  meant, so what compares words does without it. -/
  | accepted (misplaced : Thunk (Option PlacementCheck.Refusal))
  | refused (error : PipelineDiagnostic)
  /-- The search stopped, so the word may be right or not. `first` is the
  report it began from, if there was work left for one check. -/
  | undecided (first : Option PipelineDiagnostic)

/-- The first error erasure or the type checker finds in `word` among
`words`, as it is found. The other words are
given by their declared effects only, so an error of theirs is never charged
to `word`. One whose declared effect is no type scheme is left out of typing:
its own report says so, and collecting the schemes would otherwise fail on it
before `word` is checked. It takes what its search does from the work that is left. -/
private def firstErrorWithin (config : PipelineConfig) (words : List WordDefinition)
    (word : WordDefinition) : SearchM Outcome := do
  let some limit ← get | pure (.undecided none)
  let others := words.filter (·.name != word.name)
  let typed := others.filter fun other => (schemeIn config.typingEnv other.effect).toOption.isSome
  let check (typing : Env) (erased : ErasureResult) : Except StackEffect.Diagnostic Unit :=
    let definitions : List StackEffect.Definition :=
      { name := word.name, declared := word.effect, program := erased.program, span := word.span } ::
        typed.map fun other => { name := other.name, declared := other.effect, program := [], span := other.span }
    match checkDictionary typing definitions with
    | .ok _ => .ok ()
    -- The word is checked first, so an error charged to another word
    -- means it passed.
    | .error diagnostic =>
        if diagnostic.word.isSome && diagnostic.word != some word.name then .ok () else .error diagnostic
  match settle limit (makeErasureEnv config (word :: others)) config.typingEnv word check with
  | .error error => pure (.refused (.erasure word.name error))
  | .ok { erased, result, left, .. } =>
      set left
      pure <| match result with
        | .ok () => .accepted <| Thunk.mk fun _ => do
            let typing : Env := { config.typingEnv with
              word := fun name => match (word :: typed).find? (·.name == name) with
                | some other => (schemeIn config.typingEnv other.effect).toOption
                | none => config.typingEnv.word name }
            let declared ← typing.word word.name
            PlacementCheck.misplaced typing declared word.body erased.program word.effect.span
        | .error diagnostic =>
            let found := .stackEffect diagnostic
            if left.isNone then .undecided (some found) else .refused found

/-- `firstErrorWithin` the limit for an edit. -/
private def firstErrorAlone (config : PipelineConfig) (words : List WordDefinition)
    (word : WordDefinition) : Outcome :=
  (firstErrorWithin config words word).run' (some editSearchLimit)

/-- Where in the source the author would see `error` in `word` among `words`. -/
private def seenAt (config : PipelineConfig) (source : String) (words : List WordDefinition)
    (word : WordDefinition) (error : PipelineDiagnostic) : Nat :=
  let words := word :: words.filter (·.name != word.name)
  match error with
  | .stackEffect diagnostic => (withFirstMisfed config source words diagnostic).primary.start.offset
  | .erasure _ error =>
      ((fromErasure config source words word error).span?.map (·.start.offset)).getD 0
  | other => (other.span?.map (·.start.offset)).getD 0

/-- The words whose declared effects checking `word` among `words` read.
Typing runs only on a body erasure got through, and erasure reads the effect
of every call it gets to, so these are the calls erasure read. A call is read
when erasing without that word's effect comes out otherwise: a report is not
always placed where erasure stopped (a linear local used twice is found at its
first use and reported at its second), so the report's place cannot say. -/
private def consultedWords (config : PipelineConfig) (words : List WordDefinition)
    (word : WordDefinition) : List String :=
  let env := makeErasureEnv config (word :: words.filter (·.name != word.name))
  let erased := erase env word.effect word.body
  let read (name : String) : Bool :=
    match erased, erase { env with word := fun other => if other == name then none else env.word other }
        word.effect word.body with
    | .error error, .error without => error != without
    | _, _ => true
  ((calledWords [] word.body).map (·.1)).eraseDups.filter fun name => name != word.name && read name

/-- The text of `source` from byte `start` to byte `stop`. -/
private def bytesText (source : String) (start stop : Nat) : String :=
  (String.fromUTF8? (source.toUTF8.extract start stop)).getD ""

/-- The line and column of byte `offset` in `source`, counting from 1. -/
private def lineColumn (source : String) (offset : Nat) : Nat × Nat :=
  (bytesText source 0 offset).foldl (fun (line, column) c =>
    if c == '\n' then (line + 1, 1) else (line, column + 1)) (1, 1)

/-- What a hint may say of the word `word` of the source `edited`, which an edit
made, by the `outcome` of its check: that, and an error with its place. `none` where the edit is
not to be named: `past` tells whether an error at a place is one that is only
met once what was refused is passed. A word that is typed has passed it, and its
values may still not be confirmed to lie where the source means them: that is
then its next error, and `none` stands for the error, as for a word that
checks. A search that stopped has passed what lies before the report it began
from, and says nothing of what comes after. -/
private def afterEdit (config : PipelineConfig) (edited : String) (words : List WordDefinition)
    (word : WordDefinition) (outcome : Outcome) (past : PipelineDiagnostic → Nat → Bool) :
    Option (AfterEdit × Option (PipelineDiagnostic × Nat)) :=
  match outcome with
  | .accepted misplaced => some <| match misplaced.get with
      | none => (.checks, none)
      | some refusal =>
          let offset := seenAt config edited words word (.misplaced word.name refusal)
          let (line, column) := lineColumn edited offset
          (.nextError line column, none)
  | .refused error =>
      let offset := seenAt config edited words word error
      let (line, column) := lineColumn edited offset
      if past error offset then some (.nextError line column, some (error, offset)) else none
  | .undecided first =>
      let passed := first.any fun error => past error (seenAt config edited words word error)
      if passed then some (.undecided, none) else none

/-- What a piece of source text is inside of, for `collapsed`. -/
private inductive Within where
  | code | string | line | block

/-- `text` with each run of white space as one space, and whether it holds a
`\` comment. A string or character literal is kept as it is written, since
the spaces in it are its value. The literals and comments are the lexer's
(`Parser.lex`). -/
private def collapsed (text : String) : String × Bool :=
  let put (c : Char) (out : List Char) (gap : Bool) : List Char :=
    if gap && !out.isEmpty then c :: ' ' :: out else c :: out
  let rec go : Within → List Char → List Char → Bool → Bool → List Char × Bool
    | _, [], out, _, line => (out, line)
    | .string, '\\' :: c :: rest, out, _, line => go .string rest (c :: '\\' :: out) false line
    | .string, c :: rest, out, _, line => go (if c == '"' then .code else .string) rest (c :: out) false line
    | .code, '\'' :: c :: '\'' :: rest, out, gap, line =>
        go .code rest ('\'' :: c :: put '\'' out gap) false line
    | .code, '(' :: '*' :: rest, out, gap, line => go .block rest ('*' :: put '(' out gap) false line
    | .code, '"' :: rest, out, gap, line => go .string rest (put '"' out gap) false line
    | .code, '\\' :: rest, out, gap, _ => go .line rest (put '\\' out gap) false true
    | .block, '*' :: ')' :: rest, out, gap, line => go .code rest (')' :: put '*' out gap) false line
    | .line, '\n' :: rest, out, _, line => go .code rest out true line
    | within, c :: rest, out, gap, line =>
        if c.isWhitespace then go within rest out true line
        else go within rest (put c out gap) false line
  let (out, line) := go .code text.toList [] false false
  (String.ofList out.reverse, line)

private def collapseSpace (text : String) : String := (collapsed text).1

/-- Whether an edit's text can stand on one line. After a `\` comment the
rest of the line would be part of the comment. -/
private def oneLine (replacement : String) : Bool := !(collapsed replacement).2

/-- Where an edit from byte `start` to byte `stop` of `source` is, for a hint
that says "in place of `written` on line L": the line, and the column too
when `written`, as whole items, is found more than once on the lines the
edit spans, as `candidate 1 prim + n collect-primes` is in both branches of
`[ result candidate prim seq-int.push candidate 1 prim + n collect-primes ]
[ candidate 1 prim + n collect-primes ] if`. -/
private def editPlace (source : String) (start stop : Nat) (written : String) : Nat × Option Nat :=
  let (line, column) := lineColumn source start
  let lastLine := (lineColumn source stop).1
  let lines := ((source.splitOn "\n").drop (line - 1)).take (lastLine + 1 - line)
  let items (text : String) := ((collapseSpace text).splitOn " ").filter (!·.isEmpty)
  let text := items ("\n".intercalate lines)
  let wanted := items written
  let found := (List.range (text.length + 1)).countP fun i =>
    !wanted.isEmpty && (text.drop i).take wanted.length == wanted
  (line, if found > 1 then some column else none)

/-- Where the values `got` (bottom to top) go so that their types are
`wanted`: for each input, a value of its type, first one the source names
by the input's own name (the local `xs` or the input `xs` for an input
`xs`), then among the others the first not yet placed. Also, for each input,
the texts that could fill it: one where that is certain, several where
values of its type pushed by different source are left to fill inputs of
that type and nothing tells which is which. `none` when the types are not
all plain types or do not fit. -/
private def reordering (wanted got : List AType) (names labels texts : List String) :
    Option (List Nat × List (List String)) :=
  do
    if !(wanted ++ got).all (·.isKnown) then none else
    let sameType (value input : Nat) : Bool :=
      match got[value]?, wanted[input]? with
      | some value, some input => value.sameShown input
      | _, _ => false
    if wanted.length != got.length || texts.length != got.length then none else
    let indices := List.range got.length
    let named (input : Nat) (value : Nat) : Bool :=
      match names[input]? with
      | some name => labels[value]? == some s!"`{name}`" || labels[value]? == some s!"the input `{name}`"
      | none => false
    -- Inputs whose value the source names, first come first.
    let byName : List (Option Nat) := (List.range wanted.length).foldl (init := []) fun placed input =>
      let taken := placed.filterMap id
      placed ++ [indices.find? fun value =>
        !taken.contains value && sameType value input && named input value]
    let reserved := byName.filterMap id
    let order ← (List.range wanted.length).foldlM (init := ([] : List Nat)) fun order input => do
      match byName[input]? with
      | some (some value) => pure (order ++ [value])
      | _ =>
          let value ← indices.find? fun value =>
            !order.contains value && !reserved.contains value && sameType value input
          pure (order ++ [value])
    let choices := (List.range wanted.length).map fun input =>
      match byName[input]? with
      | some (some value) => texts[value]?.toList
      | _ =>
          let open_ := indices.filter fun value =>
            !reserved.contains value && sameType value input
          let distinct := (open_.filterMap (texts[·]?)).eraseDups
          if distinct.length ≤ 1 then ((order[input]?).bind (texts[·]?)).toList else distinct
    pure (order, choices)

/-- A word or primitive the checker refused because the values it was handed
are not the ones it takes, recounted from the source: the values it gets by
their sources and, when they were pushed one after another just before it
but in an order its input types do not allow, an edit that pushes them in
the order those types give. The edit is applied to the source and the word
checked again: it is kept only when the word then checks, or is refused only
later in the source than the operation, and the diagnostic says which. It
never changes what is accepted. -/
private def withCallAccount (config : PipelineConfig) (source : String)
    (words : List WordDefinition) : PipelineDiagnostic → PipelineDiagnostic
  | .stackEffect diagnostic =>
      if diagnostic.code != "firth.type.word-input-mismatch" &&
          diagnostic.code != "firth.type.primitive-input-mismatch" then .stackEffect diagnostic else
      let account := Account.ofCall {
        words := words ++ config.generated
        primitive := fun name => (config.typingEnv.primitive name).bind Account.primitiveShape
        external := fun name => (config.erasureEnv.word name).bind fun signature =>
          if !signature.rowPreserving then none else some
          (signature.input.length, signature.output.length)
        source
        target := diagnostic.primary.start.offset } diagnostic.primary
      let plan : Option (List Nat × List (List String)) := do
        let account ← account
        let ranges ← account.pieces
        let wanted := (stackValues (← diagnostic.expected)).1
        let present := (stackValues (← diagnostic.actual)).1
        if present.length < wanted.length then none else
        -- Inside a quotation the checker may not know a value's type yet
        -- (`_`) where the walk does, from the local or input it is.
        let got := (present.drop (present.length - wanted.length)).zip account.types |>.map fun
          | (type, walked) =>
              if type.isKnown then type else (walked.filter (·.isKnown)).getD type
        let names := account.inputs.map fun input => input.name.getD ""
        reordering wanted got names account.values (ranges.map fun (a, b) => collapseSpace (bytesText source a b))
      let edit : Option CallEdit := do
        if !config.checkEdits then none else
        let account ← account
        let ranges ← account.pieces
        let (order, choices) ← plan
        if order == List.range order.length || choices.any (·.length > 1) then none else
        -- The edit replaces everything from the first piece as written up to
        -- the operation, `swap`s included, with the pieces in order.
        let start ← (ranges.map (·.1)).min?
        -- Up to the last item before the operation: the space after it,
        -- line breaks included, stays as written, as it does when the
        -- author makes the edit, so the next error's line is the one the
        -- author will see.
        let stop := start + (bytesText source start diagnostic.primary.start.offset).trimAsciiEnd.toString.utf8ByteSize
        -- On one line, a `\` comment there would take in what follows it.
        if !oneLine (bytesText source start stop) then none else
        let texts ← order.mapM fun i => ranges[i]?.map fun (a, b) => bytesText source a b
        let replacement := " ".intercalate (texts.map collapseSpace)
        let edited := bytesText source 0 start ++ replacement ++ bytesText source stop source.utf8ByteSize
        let shift : Int := (replacement.utf8ByteSize : Int) - ((stop - start : Nat) : Int)
        let name ← diagnostic.word
        let file ← match parse edited with
          | .success file => some file
          | .failure _ => none
        -- Other words keep whatever errors they have: only this one must
        -- resolve.
        let (resolved, _) ← (resolveFile config file.declarations).toOption
        let editedWords := resolved.map (·.1)
        let word ← (resolved.find? fun (word, error) => word.name == name && error.isNone).map (·.1)
        let operation := ((diagnostic.primary.start.offset : Int) + shift).toNat
        let (after, _) ← afterEdit config edited editedWords word (firstErrorAlone config editedWords word) fun _ offset => offset > operation
        let written := collapseSpace (bytesText source start stop)
        let (line, column) := editPlace source start stop written
        pure { start, stop, line, column, written, replacement, after
               consulted := consultedWords config editedWords word }
      -- Where the types and names leave the order open, the message says
      -- what is certain instead of choosing.
      let assignment := match edit, plan with
        | none, some (order, choices) =>
            if choices.any (·.length > 1) && order != List.range order.length then
              ((account.map (·.inputs)).getD []).zip choices
            else []
        | _, _ => []
      .stackEffect { diagnostic with callAccount := account.map ({ · with edit, assignment }) }
  | other => other

/-- The items written after the one at `span`, in the list of items it is
written in, searching quotations and `locals` blocks. -/
private partial def itemsAfter (span : Span) : List Item → Option (List Item)
  | [] => none
  | item :: rest =>
      let here := match item with
        | .word _ at_ | .primitive _ at_ => at_ == span
        | _ => false
      if here then some rest else
      let inner := match item with
        | .quotation items _ | .locals _ items _ => itemsAfter span items
        | _ => none
      match inner with
      | some found => some found
      | none => itemsAfter span rest

/-- A call edit applied to `source`, replacing bytes `start` to `stop` with
`replacement`, in which the operation starts `operationAt` bytes in: kept
only when `word` then checks, or is refused only later in the source than
the operation, and saying which. One whose check stopped is kept where it got
past the operation. With `comparing`, for a caller that compares many edits, it is
always kept, and one that types the word is said to check whether or not its values
are confirmed to lie where the source means them: the caller checks the edit that
it states once more without. -/
private def checkCallEdit (config : PipelineConfig) (source : String) (word : WordDefinition)
    (start stop : Nat) (replacement : String) (operationAt : Nat) (comparing : Bool := false) :
    Option CallEdit := do
  if !oneLine replacement then none else
  let edited := bytesText source 0 start ++ replacement ++ bytesText source stop source.utf8ByteSize
  let file ← match parse edited with
    | .success file => some file
    | .failure _ => none
  let (resolved, _) ← (resolveFile config file.declarations).toOption
  let editedWords := resolved.map (·.1)
  let editedWord ← (resolved.find? fun (candidate, error) => candidate.name == word.name && error.isNone).map (·.1)
  let operation := start + operationAt
  let outcome := firstErrorAlone config editedWords editedWord
  let (after, error) ← match comparing, outcome with
    | true, .undecided _ => some (.undecided, none)
    | true, .accepted _ => some (.checks, none)
    | _, _ => afterEdit config edited editedWords editedWord outcome fun _ offset => offset > operation
  -- Where that error is in the source as written: past the edit, the same
  -- item; inside it, the end of the text replaced.
  let reached := error.map fun (error, offset) =>
    (error.stage, if offset ≥ start + replacement.utf8ByteSize then offset - (start + replacement.utf8ByteSize) + stop else stop)
  let written := collapseSpace (bytesText source start stop)
  let (line, column) := editPlace source start stop written
  pure { start, stop, line, column, written, replacement, after, reached
         consulted := consultedWords config editedWords editedWord }

/-- The items of a body with quotations and `locals` blocks opened, each with
its span and the locals bound around it. -/
private partial def leafItems (bound : List String) : List Item → List (Item × Span × List String)
  | [] => []
  | .matchOn .. :: rest => leafItems bound rest
  | .quotation inner _ :: rest => leafItems bound inner ++ leafItems bound rest
  | .locals names inner _ :: rest =>
      leafItems (names.map (·.name) ++ bound) inner ++ leafItems bound rest
  | item@(.literal _ span) :: rest => (item, span, bound) :: leafItems bound rest
  | item@(.word _ span) :: rest => (item, span, bound) :: leafItems bound rest
  | item@(.atom _ span) :: rest => (item, span, bound) :: leafItems bound rest
  | item@(.primitive _ span) :: rest => (item, span, bound) :: leafItems bound rest

/-- Every item of a body, at every depth, with its span: quotations and
`locals` blocks as well as the items inside them. -/
private partial def everyItem : List Item → List (Item × Span)
  | [] => []
  | item@(.matchOn _ _ _ span) :: rest => (item, span) :: everyItem rest
  | item@(.quotation inner span) :: rest => (item, span) :: everyItem inner ++ everyItem rest
  | item@(.locals _ inner span) :: rest => (item, span) :: everyItem inner ++ everyItem rest
  | item@(.literal _ span) :: rest => (item, span) :: everyItem rest
  | item@(.word _ span) :: rest => (item, span) :: everyItem rest
  | item@(.atom _ span) :: rest => (item, span) :: everyItem rest
  | item@(.primitive _ span) :: rest => (item, span) :: everyItem rest

mutual
/-- An item without its spans: two edited bodies with the same shapes are
the same program, whatever their spacing and comments. -/
private partial def itemShape : Item → String
  | .literal literal _ => s!"{repr literal.value}"
  | .word name _ => s!"w {name}"
  | .atom name _ => s!"a {name}"
  | .primitive name _ => s!"p {name}"
  | .quotation inner _ => "[ " ++ " ".intercalate (inner.map itemShape) ++ " ]"
  | .locals names inner _ =>
      "locals { " ++ " ".intercalate (names.map (·.name)) ++ " } { " ++ " ".intercalate (inner.map itemShape) ++ " }"
  | .matchOn type arms _ _ => s!"m {type.name} \{ " ++ " ".intercalate (arms.map armShape) ++ " }"

private partial def armShape (arm : MatchArm (List Item)) : String :=
  arm.caseName.name ++ " [ " ++ " ".intercalate (arm.body.map itemShape) ++ " ]"
end

/-- The definition that starts at byte `start`, in a vocabulary or not. -/
private partial def wordAt (start : Nat) : List Declaration → Option WordDefinition
  | [] => none
  | .word definition :: rest =>
      if definition.span.start.offset == start then some definition else wordAt start rest
  | .vocabulary _ inner _ :: rest => (wordAt start inner).orElse fun _ => wordAt start rest
  | _ :: rest => wordAt start rest

/-- Whether the item starting at `candidate` and the one starting at
`operation` are in the same list of items with no quotation or `locals`
block between them: in the same run of items, told from the parse, so a
sequence literal `{ 1 }` between them is no bracket. -/
private partial def sameRun (candidate operation : Nat) (items : List Item) : Bool :=
  let starts := items.map (itemSpan · |>.start.offset)
  if starts.contains candidate && starts.contains operation then
    !items.any fun item =>
      let span := itemSpan item
      span.start.offset > candidate && span.start.offset < operation &&
        match item with
        | .quotation _ _ | .locals _ _ _ => true
        | _ => false
  else items.any fun
    | .quotation inner _ | .locals _ inner _ => sameRun candidate operation inner
    | _ => false

/-- The most items written before an operation that `extraValueEdit`
removes in turn, each removal a check of the whole source. -/
def extraValueBudget : Nat := 256

/-- The most that `extraValueEdit` checks for one report, counted as the
items it removes in turn times the bytes of the source each check reads:
the search for one word costs no more than this, however long the file. -/
def extraValueCost : Nat := 2 ^ 21

/-- For a word or primitive handed values it does not take, where no other
edit was found: the edit that removes one value written before it, in the
same run of items, as the extra `m` in `m e m m e 16 prim div dlt undo4`
for `undo4 ( m:Seq Int e:Int d:Int -- ... )`. Every item written before the
operation, at any depth and of any kind (a word, a primitive, a quotation, a
value inside brackets), is removed in turn and the word checked again
(`checkCallEdit`). An edit is named only when in exactly one edited source
the word is typed, so removing either of two adjacent `m`s, which leaves one
text, counts once, and only when that removal is of a local or a literal
in the same run of items as the operation (`sameRun`). It never changes what is
accepted. -/
private def extraValueEdit (config : PipelineConfig) (source : String) (word : WordDefinition)
    (operation : Span) : Option CallEdit :=
  if !config.checkEdits then none else
  let opStart := operation.start.offset
  let locals := (leafItems [] word.body).filterMap fun (item, span, bound) =>
    match item with
    | .word name _ => if bound.contains name then some span.start.offset else none
    | _ => none
  -- Each removal that lets the word check. Each is a check of the whole
  -- source, so past `extraValueBudget` items before the operation, or
  -- `extraValueCost` in all, the search is not made and no removal is named.
  let before := (everyItem word.body).filter fun (_, span) => span.stop.offset ≤ opStart
  if before.length > extraValueBudget || before.length * source.utf8ByteSize > extraValueCost then none else
  let removals := before.filterMap fun (item, span) =>
    (checkCallEdit config source word span.start.offset span.stop.offset "" (opStart - span.stop.offset)
      (comparing := true)).map (·, item, span)
  -- That a removal is the only one is not known where another was not decided.
  if removals.any (·.1.after == .undecided) then none else
  let checking := removals.filterMap fun (edit, item, span) =>
    let start := span.start.offset
    let stop := span.stop.offset
    -- Only a removal after which the word checks: one that gets past the
    -- operation to a later error is not shown to be the fix.
    if edit.after != .checks then none else
    -- Compared as items: removing either of two `i`s with a comment or
    -- more space between them leaves the same program.
    let edited := bytesText source 0 start ++ bytesText source stop source.utf8ByteSize
    let shape : Option String := match parse edited with
      | .success file => (wordAt word.span.start.offset file.declarations).map fun definition =>
          " ".intercalate (definition.body.map itemShape)
      | .failure _ => none
    shape.map fun shape => (shape, item, span)
  match (checking.map (·.1)).eraseDups with
  | [_] =>
      -- Named only as a local or a literal in the same run of items as the
      -- operation (`sameRun`): no quotation or `locals` block between them.
      -- Named as written, so only a value written on one line.
      let named := checking.filter fun (_, item, span) =>
        let value := match item with
          | .literal _ _ => true
          | .word _ _ => locals.contains span.start.offset
          | _ => false
        value && sameRun span.start.offset opStart word.body &&
          !(bytesText source span.start.offset span.stop.offset).contains '\n'
      named.getLast?.bind fun (_, _, span) =>
        let start := span.start.offset
        let removed := bytesText source start span.stop.offset
        let (line, column) := lineColumn source start
        -- The items from the value to the operation: in the same run, so
        -- none is a quotation or `locals` block.
        let run := (everyItem word.body).filterMap fun (_, item) =>
          if item.start.offset ≥ start && item.stop.offset ≤ opStart then some item else none
        let last := (run.map (·.stop.offset)).foldl max span.stop.offset
        -- Written out in place, as for a reordering, only when that text is
        -- exactly those items with one space between them: no line break,
        -- comment or wider space, so both texts in the hint are as written. Otherwise the value alone.
        let text := bytesText source start last
        let alone := collapseSpace text != text ||
          text != " ".intercalate (run.map fun item => bytesText source item.start.offset item.stop.offset)
        let stop := if alone then span.stop.offset else last
        let replacement := collapseSpace (bytesText source span.stop.offset stop)
        -- The same items as the removal that is typed, so this is typed too.
        (checkCallEdit config source word start stop replacement
            (replacement.utf8ByteSize + (opStart - stop))).map fun edit =>
          { edit with removed := some (removed, line, column) }
  | _ => none

/-- `extraValueEdit` for a word or primitive the checker refused because the
values it was handed are not the ones it takes, when `withCallAccount`
found no reordering and the order is not open. A value missing needs no
guard: removing a value leaves the operation one value fewer, so the word
cannot then check. -/
private def withExtraValue (config : PipelineConfig) (source : String) (word : WordDefinition) :
    PipelineDiagnostic → PipelineDiagnostic
  | .stackEffect diagnostic =>
      if diagnostic.code != "firth.type.word-input-mismatch" &&
          diagnostic.code != "firth.type.primitive-input-mismatch" then .stackEffect diagnostic else
      match diagnostic.callAccount with
      | some account =>
          -- Where the order is open (values of one type that could fill
          -- several inputs), a removal that checks may still leave a value
          -- in the wrong input, as removing the second `xs` in
          -- `xs k xs k 0 count-loop` gives `k` for the start index.
          if account.edit.isSome || !account.assignment.isEmpty then .stackEffect diagnostic else
          match extraValueEdit config source word diagnostic.primary with
          | some edit => .stackEffect { diagnostic with callAccount := some { account with edit := some edit } }
          | none => .stackEffect diagnostic
      | none => .stackEffect diagnostic
  | other => other

/-- For an operation handed fewer values than it takes (`CallAccount.missing`),
the edit that moves the values written just after it to before it, when
there are exactly as many of those as it is missing and each is for the
input it would fill: a local of that input's name, or a literal of its type.
`0 0 sum-helper xs` becomes `0 0 xs sum-helper` when `sum-helper`'s last
input is `xs`. A primitive's inputs have no names, so for a primitive which
value is missing is not certain, and there is no edit. The edit is applied
and the word checked again: it is kept only when the word then checks, or is
refused only later in the source than the operation, and says which. -/
private def shortEdit (config : PipelineConfig) (source : String) (word : WordDefinition)
    (account : CallAccount) : Option CallEdit := do
  if !config.checkEdits || account.missing == 0 || account.operation.startsWith "`prim " then none else
  let after ← itemsAfter account.span word.body
  let moved := after.take account.missing
  if moved.length != account.missing then none else
  -- They are for its top inputs, in order.
  let inputs := account.inputs.drop (account.inputs.length - account.missing)
  let spans ← (moved.zip inputs).mapM fun
    -- The recheck below does not always reach the type checker: when
    -- erasure fails later in the edited word, typing never runs, so a literal
    -- of another type would pass it. Its type is compared here.
    | (.literal literal at_, input) =>
        if Account.literalType literal.value == some input.type then some at_ else none
    | (.word name at_, input) =>
        if account.locals.contains name && some name == input.name then some at_ else none
    | _ => none
  let last ← spans.getLast?
  let start := account.span.start.offset
  let stop := last.stop.offset
  let movedText := collapseSpace (bytesText source (← spans.head?).start.offset stop)
  let operationText := collapseSpace (bytesText source start account.span.stop.offset)
  let values := spans.map fun at_ => collapseSpace (bytesText source at_.start.offset at_.stop.offset)
  (checkCallEdit config source word start stop (movedText ++ " " ++ operationText)
    (movedText.utf8ByteSize + 1)).map ({ · with movedValues := values })

/-- For a word handed fewer values than it takes, where no value written
after it is for the inputs missing (`shortEdit`): the edit that writes, for
each input missing, the local of its name and type, in that input's place
among the values present. `seq 0 contains-loop` becomes
`seq 0 val contains-loop` when `contains-loop` takes
`seq:Seq Int idx:Int val:Int` and `val` is an Int local. Every value
present must have a known type, and the values present must fill the other
inputs, in order and with their types, in one way alone, where each input
left is named like a local of its type. A value present that stands for a
local named like another input is not for this one. The recheck below does
not always reach the type checker (a later erasure error stops it first),
so the types are compared here. A primitive's inputs have no names, so for
a primitive there is no edit. -/
private def unpushedEdit (config : PipelineConfig) (source : String) (word : WordDefinition)
    (account : CallAccount) : Option CallEdit := do
  if !config.checkEdits || account.missing == 0 || account.operation.startsWith "`prim " then none else
  let present := account.present.length
  if account.types.length != present || account.presentSources.length != present then none else
  let types ← account.types.mapM id
  let inputs := account.inputs.map fun input => (input.name.getD "", input.type)
  let inputNames := inputs.map (·.1)
  if inputs.length != present + account.missing || inputNames.eraseDups.length != inputNames.length then none else
  -- A local named like an input whose type the walk does not know could be
  -- the one for that input, and the ways counted below would not include
  -- it: no edit, so that one way is one way of all.
  if inputNames.any fun name => account.locals.contains name && (account.localTypes.lookup name).isNone then none else
  -- The ways to fill the inputs, bottom to top: for each input the index
  -- of the value present for it, or `none` where the local of its name is
  -- written. Only whether there is exactly one matters, so each suffix of
  -- the inputs keeps, for each count of values left, how many ways there
  -- are (counted up to 2) and one of them: the work grows with inputs times
  -- values, where listing every way would grow with their binomial.
  let values := ((List.range present).zip (types.zip account.presentSources)).toArray
  let fits (name : String) (type : AType) (j : Nat) : Bool := match values[j]? with
    | some (_, valueType, stands) =>
        let forOther := match stands with
          | some local_ => inputNames.contains local_ && local_ != name
          | none => false
        valueType == type && !forOther
    | none => false
  let last : Array (Nat × List (Option Nat)) :=
    (Array.range (present + 1)).map fun j => if j == present then (1, []) else (0, [])
  let table := inputs.foldr (init := last) fun (name, type) next =>
    (Array.range (present + 1)).map fun j =>
      let (filledCount, filledPlan) := if fits name type j
        then (next.getD (j + 1) (0, [])) else (0, [])
      let (writtenCount, writtenPlan) := if account.localTypes.lookup name == some type
        then next.getD j (0, []) else (0, [])
      (min 2 (filledCount + writtenCount),
       if filledCount > 0 then some j :: filledPlan else none :: writtenPlan)
  let plan ← match table[0]? with
    | some (1, plan) => some plan
    | _ => none
  let names := (plan.zip inputNames).filterMap fun (value, name) => if value.isNone then some name else none
  let operationStart := account.span.start.offset
  let operationText := collapseSpace (bytesText source operationStart account.span.stop.offset)
  -- With every local after the values present, they are written just
  -- before the operation; otherwise each value present must have its own
  -- piece of source, one after another up to the operation.
  let namesLast := (plan.dropWhile (·.isSome)).all (·.isNone)
  let (start, texts) ← match account.presentPieces with
    | some ranges =>
        let texts ← (plan.zip inputNames).mapM fun
          | (some j, _) => ranges[j]?.map fun (a, b) => collapseSpace (bytesText source a b)
          | (none, name) => some name
        pure (((ranges.head?).map (·.1)).getD operationStart, texts)
    | none => if namesLast then some (operationStart, names) else none
  let prefix_ := " ".intercalate texts
  let replacement := prefix_ ++ " " ++ operationText
  let added := (checkCallEdit config source word start account.span.stop.offset
    replacement (prefix_.utf8ByteSize + 1)).map ({ · with pushedLocals := names })
  -- Where those locals are written just after the operation, in that
  -- order, as in `pos 1 prim + insert-sorted value`, the author may have
  -- meant them for it: written once more, the ones after it are left over.
  -- Or one may be meant for what follows: `5 g m prim +` may mean `m` for
  -- `+`. So each of them is either moved into place or written again.
  let after := ((itemsAfter account.span word.body).getD []).take names.length
  let spans := after.filterMap fun
    | .word _ at_ => some at_
    | _ => none
  if names.isEmpty || spans.length != names.length then added else
  let stop := ((spans.getLast?).map (·.stop.offset)).getD account.span.stop.offset
  -- Only those locals are written there, in that order: another word would
  -- be dropped, and so would a comment between.
  if collapseSpace (bytesText source account.span.stop.offset stop) != " ".intercalate names then added else
  -- Every choice is checked, for up to four locals, and one is stated only
  -- when checking gets further with it than with every other: to a later
  -- stage, or in the same stage further in the source as written. A later
  -- stage counts first, since where one stage stops in the source says
  -- nothing about where another would. When the furthest is shared, nothing
  -- tells the choices apart, so none is stated.
  if names.length > 4 then none else
  let moves := (List.range (2 ^ names.length - 1)).filterMap fun index =>
    let mask := index + 1
    let movedLocals := (names.zipIdx.filter fun (_, at_) => (mask >>> at_) % 2 == 1).map (·.1)
    let kept := (names.zipIdx.filter fun (_, at_) => (mask >>> at_) % 2 == 0).map (·.1)
    (checkCallEdit config source word start stop (replacement ++ String.join (kept.map (" " ++ ·)))
      (prefix_.utf8ByteSize + 1) (comparing := true)).map ({ · with pushedLocals := names, movedLocals })
  let written := checkCallEdit config source word start account.span.stop.offset
    replacement (prefix_.utf8ByteSize + 1) (comparing := true)
  let choices := (written.map ({ · with pushedLocals := names })).toList ++ moves
  -- How far one got is not known where its check stopped.
  if choices.any (·.after == .undecided) then none else
  let rank (edit : CallEdit) : Nat × Nat := match edit.reached with
    | none => (100, 0)
    | some reached => reached
  let further (x y : Nat × Nat) : Bool := x.1 > y.1 || x.1 == y.1 && x.2 > y.2
  let best := choices.foldl (fun best edit => match best with
    | none => some edit
    | some other => if further (rank edit) (rank other) then some edit else best) none
  best.bind fun edit =>
    if (choices.filter fun other => rank other == rank edit).length != 1 then none else
    (checkCallEdit config source word start edit.stop edit.replacement (prefix_.utf8ByteSize + 1)).map
      ({ · with pushedLocals := names, movedLocals := edit.movedLocals })

/-- The edit for an operation handed fewer values than it takes: the values
written after it moved before it (`shortEdit`), or else the locals of the
inputs missing written (`unpushedEdit`). -/
private def shortOrUnpushed (config : PipelineConfig) (source : String) (word : WordDefinition)
    (account : CallAccount) : Option CallEdit :=
  (shortEdit config source word account).orElse fun _ => unpushedEdit config source word account

/-- An operation handed fewer values than it takes, with `shortOrUnpushed`: as
the checker reports it once `withFirstMisfed` found it, or as erasure
reports it, with the values it gets (`Account.ofShortCall`). It never
changes what is accepted. -/
private def withShortCall (config : PipelineConfig) (source : String)
    (words : List WordDefinition) (word : WordDefinition) : PipelineDiagnostic → PipelineDiagnostic
  | .stackEffect diagnostic =>
      match diagnostic.callAccount.filter (·.missing > 0) with
      | some account =>
          .stackEffect { diagnostic with callAccount := some { account with edit := shortOrUnpushed config source word account } }
      | none => .stackEffect diagnostic
  | .erasure name (.effectUnderflow operation span none short) =>
      let account := Account.ofShortCall {
        words := words ++ config.generated
        primitive := fun name => (config.typingEnv.primitive name).bind Account.primitiveShape
        external := fun name => (config.erasureEnv.word name).bind fun signature =>
          if !signature.rowPreserving then none else some
          (signature.input.length, signature.output.length)
        source
        target := span.start.offset } span
      .erasure name (.effectUnderflow operation span
        (account.map fun account => { account with edit := shortOrUnpushed config source word account }) short)
  | other => other

/-- Whether a refused `if` at byte `ifStart` is shown checked when, after an
edit, the word's next error is at byte `offset`, found by typing when
`typing` and by erasure otherwise. Erasure and typing each check the body
from the start, so an error after the `if` means that stage got past it. A
type error before it, as a misordered `prim seq-int.at` in source the edit
left as it was, shows the `if` got past erasure, when erasure refused it
(`byErasure`): typing runs only on a body erasure got through. Anything else
at or before the `if` may have stopped the check short of it. -/
def editGetsPast (byErasure typing : Bool) (ifStart offset : Nat) : Bool :=
  offset > ifStart || (offset < ifStart && byErasure && typing)

/-- The edit applied to `source` and `word` checked again: what that came to.
`none` when the check does not show the edit gets past
the refused `if` at `ifStart`: the next error is at the `if` or anywhere
before it that checking reaches first, or the edited source does not parse
or resolve. `byErasure` says the `if` was refused by erasure: then a type
error anywhere comes after it, as typing runs only on a body erasure got
through. Also the words whose effects the check read. -/
private def checkBranchEdit (config : PipelineConfig) (source wordName : String) (byErasure : Bool)
    (ifStart start stop : Nat) (replacement : String) :
    Option (AfterEdit × List String) := do
  if !oneLine replacement then none else
  let edited := bytesText source 0 start ++ replacement ++ bytesText source stop source.utf8ByteSize
  let shift : Int := (replacement.utf8ByteSize : Int) - ((stop - start : Nat) : Int)
  let file ← match parse edited with
    | .success file => some file
    | .failure _ => none
  let (resolved, _) ← (resolveFile config file.declarations).toOption
  let editedWords := resolved.map (·.1)
  let word ← (resolved.find? fun (word, error) => word.name == wordName && error.isNone).map (·.1)
  let at_ := ((ifStart : Int) + shift).toNat
  let (after, _) ← afterEdit config edited editedWords word (firstErrorAlone config editedWords word) fun error offset =>
    let typing := match error with
      | .stackEffect _ => true
      | _ => false
    editGetsPast byErasure typing at_ offset
  pure (after, consultedWords config editedWords word)

/-- For a refused `if` whose longer branch leaves `k` values more than the
other, just below the results of a call: when each of those values is a new value
of a different local (computed from it by an operation handed exactly one
local of its type, where that makes a new value of it, or chosen by an `if`
whose paths both stand for it), and
the call was then handed each of those locals once more, as in
`result prim seq-int.push xs idx 1 prim - result rev-iter`, the edit that
binds the new values to the locals' names for the call:
`prim seq-int.push locals { result } { xs idx 1 prim - result rev-iter }`.
Each local must be
handed to the call as it is, and appear just once between the values and
the call, whose source must close every bracket it opens, so the new block
holds the call and nothing else changes. -/
private def staleEdit (config : PipelineConfig) (source : String)
    (wordName : String) (byErasure : Bool) (ifSpan : Span) (account : IfAccount) : Option BranchEdit := do
  let net (branch : BranchAccount) : Int :=
    (branch.leaves.length : Int) - ((branch.took.length + branch.missing : Nat) : Int)
  let (longer, count) ← if net account.onTrue > net account.onFalse
    then some (account.onTrue, (net account.onTrue - net account.onFalse).toNat)
    else if net account.onFalse > net account.onTrue
    then some (account.onFalse, (net account.onFalse - net account.onTrue).toNat) else none
  -- The values left behind are the lowest the longer branch leaves, and
  -- the call pushed the value just above them.
  let call ← (longer.resultOf[count]?).join
  let names ← (longer.stands.take count).mapM id
  if names.length != count || names.eraseDups.length != count then none else
  -- The operation that pushed the top value, or the `if` that chose it.
  -- Just after it, the values left behind are the top `count`: a value
  -- between two of them would be left behind too.
  let (start, middle) ← match longer.made[count - 1]? with
    | some (some made) => some (made.span.start.offset, made.span.stop.offset)
    | _ => do
        let (_, middle) ← (longer.origins[count - 1]?).join
        if middle ≥ 2 && bytesText source (middle - 2) middle == "if" then some (middle - 2, middle) else none
  let callStart := call.span.start.offset
  let stop := call.span.stop.offset
  if middle > callStart then none else
  if !names.all fun name => (call.locals.filter (·.1 == name)).length == 1 then none else
  let between := collapseSpace (bytesText source middle callStart)
  let tokens := (between.splitOn " ").filter (!·.isEmpty)
  if !names.all (tokens.count · == 1) then none else
  -- Every bracket opened between them is closed there, and none closed
  -- that was opened before.
  let balanced := tokens.foldl (init := some (0 : Nat)) fun depth token =>
    depth.bind fun depth =>
      if token == "[" || token == "{" then some (depth + 1)
      else if token == "]" || token == "}" then (if depth == 0 then none else some (depth - 1))
      else some depth
  if balanced != some 0 then none else
  let replacement := s!"{collapseSpace (bytesText source start middle)} locals \{ {" ".intercalate names} } \{ {between} {collapseSpace (bytesText source callStart stop)} }"
  let (after, consulted) ← checkBranchEdit config source wordName byErasure ifSpan.start.offset start stop replacement
  let written := collapseSpace (bytesText source start stop)
  let (line, column) := editPlace source start stop written
  pure { fix := .stale names (longer.leaves.take count) call.operation, start, stop, line, column
         written, replacement, after, consulted }

/-- For a refused `if` with a branch whose first operation short of values,
a word, takes them only from where there are none, as in
`candidate 1 prim + n collect-primes` for
`collect-primes ( result:Seq Int candidate:Int n:Int -- ... )` inside
`locals { result candidate n }`: the edit that pushes the word's inputs in
its order, writing each input the branch did not push as the local of its
name and type, `result candidate 1 prim + n collect-primes`. Which input a
pushed value is for is told by the local it stands for (`candidate` for
`candidate 1 prim +`) when every pushed value stands for a different input;
otherwise by types, when the pushed values are the last inputs or the first
in one way alone and none stands for another input. -/
private def missingEdit (config : PipelineConfig) (source : String)
    (wordName : String) (byErasure : Bool) (ifSpan : Span) (account : IfAccount) : Option BranchEdit := do
  let reach ← (account.onTrue.reach.filter (·.missing > 0)) <|> (account.onFalse.reach.filter (·.missing > 0))
  let span ← reach.span
  let pushed := reach.own.length
  if !reach.below.isEmpty || reach.missing + pushed != reach.count || pushed == 0 then none else
  if reach.inputs.length != reach.count then none else
  let lacking := reach.missing
  let inputNames := reach.inputs.map fun input => input.name.getD ""
  let inputTypes := reach.inputs.map (·.type)
  let inputs := inputNames.zip inputTypes
  -- The local of an input's name and type, in scope.
  let named (name : String) (type : AType) : Option (Option Nat × String) :=
    if reach.scope.lookup name == some (some type) then some (none, name) else none
  -- For each input, the pushed value for it (by its index, bottom to top)
  -- or the local to write.
  let byName : Option (List (Option Nat × String)) := do
    let sources ← reach.ownSources.mapM id
    -- Each input is filled once: an effect naming two inputs alike, as
    -- `x:Int x:Int`, would have one pushed value fill both.
    if sources.eraseDups.length != sources.length || !sources.all inputNames.contains
        || inputNames.eraseDups.length != inputNames.length then none else
    inputs.mapM fun (name, type) =>
      match sources.idxOf? name with
      | some j => if reach.ownTypes[j]? == some (some type) then some (some j, name) else none
      | none => named name type
  let byType : Option (List (Option Nat × String)) := do
    let asLast := reach.ownTypes == (inputTypes.drop lacking).map some
    let asFirst := reach.ownTypes == (inputTypes.take pushed).map some
    if asLast == asFirst then none else
    let order : List (Option Nat) := if asLast
      then List.replicate lacking none ++ (List.range pushed).map some
      else (List.range pushed).map some ++ List.replicate lacking none
    -- A pushed value that stands for a local named like another input, as
    -- a new `result` computed from `result` does, was meant for that
    -- input: the types alone would place it wrong.
    let misplaced := (order.zip inputNames).any fun (value, name) =>
      match value.bind (reach.ownSources[·]?) |>.join with
      | some source => inputNames.contains source && source != name
      | none => false
    if misplaced then none else
    (order.zip inputs).mapM fun (value, name, type) =>
      match value with
      | some j => some (some j, name)
      | none => named name type
  let plan ← byName <|> byType
  let names := plan.filterMap fun (value, name) => if value.isNone then some name else none
  let pieces := plan.filterMap (·.1)
  let reordered := pieces != List.range pushed
  -- Without reordering, the locals go before the pushed values or just
  -- before the word; otherwise every pushed value must have its own piece
  -- of source, one after another up to the word.
  let namesFirst := (plan.take lacking).all (·.1.isNone)
  let namesLast := (plan.drop pushed).all (·.1.isNone)
  let (start, texts) ← if !reordered && namesFirst then do
      let first ← (reach.ownOrigins[0]?).join
      pure (first.1, names ++ [collapseSpace (bytesText source first.1 span.start.offset)])
    else if !reordered && namesLast then
      -- From the first pushed value where the walk knows it, so the text
      -- replaced is more than the word's name.
      match (reach.ownOrigins[0]?).join with
      | some first => pure (first.1, [collapseSpace (bytesText source first.1 span.start.offset)] ++ names)
      | none => pure (span.start.offset, names)
    else do
      let ranges ← reach.ownOrigins.mapM id
      let ends := ranges.map (·.2)
      let starts := (ranges.drop 1).map (·.1) ++ [span.start.offset]
      if !(ends.zip starts).all (fun (a, b) => a ≤ b && (bytesText source a b).all Char.isWhitespace) then none else
      let first ← ranges.head?
      let texts ← plan.mapM fun (value, name) => match value with
        | some j => ranges[j]?.map fun (a, b) => collapseSpace (bytesText source a b)
        | none => some name
      pure (first.1, texts)
  let stop := span.stop.offset
  let replacement := " ".intercalate (texts ++ [collapseSpace (bytesText source span.start.offset stop)])
  let (after, consulted) ← checkBranchEdit config source wordName byErasure ifSpan.start.offset start stop replacement
  let written := collapseSpace (bytesText source start stop)
  let (line, column) := editPlace source start stop written
  pure { fix := .missing names reordered, start, stop, line, column
         written, replacement, after, consulted }

/-- The edit for a refused `if`, when one is found and gets past it: a value
left behind, then inputs lacking. -/
private def branchEdit (config : PipelineConfig) (source wordName : String) (byErasure : Bool)
    (ifSpan : Span) (account : IfAccount) : Option BranchEdit :=
  if !config.checkEdits then none else
  (staleEdit config source wordName byErasure ifSpan account).orElse fun _ =>
    missingEdit config source wordName byErasure ifSpan account

/-- A refused `if` with its account, and the edit `branchEdit` finds for it. -/
private def withBranchEdit (config : PipelineConfig) (source : String) :
    PipelineDiagnostic → PipelineDiagnostic
  | .erasure word (.branchShape span onTrue onFalse locals (some account)) =>
      let account := { account with edit := branchEdit config source word true span account }
      .erasure word (.branchShape span onTrue onFalse locals (some account))
  | .stackEffect diagnostic =>
      match diagnostic.ifAccount, diagnostic.word with
      | some account, some word =>
          let account := { account with edit := branchEdit config source word false diagnostic.primary account }
          .stackEffect { diagnostic with ifAccount := some account }
      | _, _ => .stackEffect diagnostic
  | other => other

/-- The whitespace-separated items of `source` from byte `start` to byte
`stop`, each with the bytes it spans. -/
private def itemsIn (source : String) (start stop : Nat) : List (String × Nat × Nat) :=
  let text := bytesText source start stop
  let (items, current, _) := text.foldl (init := (([] : List (String × Nat × Nat)), (none : Option (String × Nat)), start))
    fun (items, current, offset) c =>
      let next := offset + c.utf8Size
      if c.isWhitespace then
        match current with
        | some (item, from_) => (items ++ [(item, from_, offset)], none, next)
        | none => (items, none, next)
      else
        match current with
        | some (item, from_) => (items, some (item.push c, from_), next)
        | none => (items, some (String.singleton c, offset), next)
  match current with
  | some (item, from_) => items ++ [(item, from_, stop)]
  | none => items

/-- Whether a run of items, as written, takes a value from below where it
starts: `some false` when every item's arity is known and none reaches
below, `some true` when one does, `none` when an item's arity is not known
(a higher-order atom, or an effect that does not keep the rest of the
stack). A local or a literal pushes one value. -/
private def takesBelow (env : EffectEnv) (run : List (Item × Span × List String)) : Option Bool := do
  let arity : Item × Span × List String → Option (Nat × Nat)
    | (.literal _ _, _, _) => some (0, 1)
    | (.word name _, _, bound) =>
        if bound.contains name then some (0, 1)
        else (env.word name).bind fun signature =>
          if signature.rowPreserving then some (signature.input.length, signature.output.length) else none
    | (.primitive name _, _, _) => (env.primitive name).bind fun signature =>
        if signature.rowPreserving then some (signature.input.length, signature.output.length) else none
    | (.atom "dup" _, _, _) => some (1, 2)
    | (.atom "drop" _, _, _) => some (1, 0)
    | (.atom "swap" _, _, _) => some (2, 2)
    | _ => none
  let (below, _) ← run.foldlM (init := (false, 0)) fun (below, depth) item => do
    let (takes, gives) ← arity item
    pure (below || takes > depth, depth - takes + gives)
  pure below

/-- For an error at `offset` in `word` that lies in the condition of an `if`
written after its two quotations, `[ a ] [ b ] x 0 prim < if`, or at that
`if`: the edit that writes the condition first,
`x 0 prim < [ a ] [ b ] if`. The condition is the items between the second
quotation and the `if`, with no bracket, comment or `;` among them. The
edit is kept only when the edited word then checks, or its next error is
after the `if`. When the error is at the `if`, the checker accepted the
condition on top of the quotations, so it may act on them, as `swap` in
`[ a ] [ b ] swap x if` exchanges them: moved first, it would act on other
values, and the edit could check with another meaning. So then the edit is
kept only when the condition, as written, takes nothing from below where
it starts. -/
private def conditionEdit (config : PipelineConfig) (source : String) (words : List WordDefinition)
    (word : WordDefinition) (offset : Nat) : Option CallEdit := do
  if !config.checkEdits then none else
  let items := (itemsIn source word.span.start.offset word.span.stop.offset).toArray
  let opener (close : Nat) : Option Nat :=
    let rec go (i depth : Nat) (fuel : Nat) : Option Nat :=
      match fuel with
      | 0 => none
      | fuel + 1 =>
        let text := (items[i]?.map (·.1)).getD ""
        let depth := if text == "]" then depth + 1 else if text == "[" then depth - 1 else depth
        if text == "[" && depth == 0 then some i
        else if i == 0 then none else go (i - 1) depth fuel
    go close 0 (close + 1)
  let found := (List.range items.size).findSome? fun k => do
    let (text, _, ifStop) ← items[k]?
    if text != "if" then none else
    -- The condition: items back from the `if` to the second quotation.
    let condition := ((List.range k).reverse.takeWhile fun i =>
      let t := (items[i]?.map (·.1)).getD ""
      !(t.any fun c => c == '[' || c == ']' || c == '{' || c == '}' || c == '\\' || c == '(' || c == ';'))
    let first ← condition.getLast?
    if condition.isEmpty then none else
    let close2 := first - 1
    if first == 0 || (items[close2]?.map (·.1)) != some "]" then none else
    let open2 ← opener close2
    if open2 == 0 || (items[open2 - 1]?.map (·.1)) != some "]" then none else
    let open1 ← opener (open2 - 1)
    let (_, conditionStart, _) ← items[first]?
    if offset < conditionStart || offset ≥ ifStop then none else
    let (_, ifStart, _) ← items[k]?
    let (_, _, conditionStop) ← items[k - 1]?
    if offset ≥ ifStart then
      let run := (leafItems [] word.body).filter fun (_, span, _) =>
        span.start.offset ≥ conditionStart && span.stop.offset ≤ conditionStop
      if takesBelow (makeErasureEnv config words) run != some false then none
    let (_, start, _) ← items[open1]?
    let (_, _, quotationsStop) ← items[close2]?
    some (start, ifStop, collapseSpace (bytesText source conditionStart conditionStop),
      collapseSpace (bytesText source start quotationsStop))
  let (start, stop, conditionText, quotations) ← found
  let replacement := s!"{conditionText} {quotations} if"
  if !oneLine replacement then none else
  let edited := bytesText source 0 start ++ replacement ++ bytesText source stop source.utf8ByteSize
  let file ← match parse edited with
    | .success file => some file
    | .failure _ => none
  let (resolved, _) ← (resolveFile config file.declarations).toOption
  let editedWords := resolved.map (·.1)
  let edited_ ← (resolved.find? fun (w, error) => w.name == word.name && error.isNone).map (·.1)
  let ifStart := start + replacement.utf8ByteSize - 2
  let (after, _) ← afterEdit config edited editedWords edited_ (firstErrorAlone config editedWords edited_) fun error offset =>
    let typing := match error with
      | .stackEffect _ => true
      | _ => false
    editGetsPast false typing ifStart offset
  let written := collapseSpace (bytesText source start stop)
  let (line, column) := editPlace source start stop written
  pure { start, stop, line, column, written, replacement, after
         consulted := consultedWords config editedWords edited_ }

/-- A type error with the condition-first edit `conditionEdit` finds, when no
reordering edit was found for it. -/
private def withConditionEdit (config : PipelineConfig) (source : String) (words : List WordDefinition)
    (word : WordDefinition) :
    PipelineDiagnostic → PipelineDiagnostic
  | .stackEffect diagnostic =>
      if (diagnostic.callAccount.bind (·.edit)).isSome then .stackEffect diagnostic else
      .stackEffect { diagnostic with
        conditionEdit := conditionEdit config source words word diagnostic.primary.start.offset }
  | other => other

/-- A misordered `locals` refusal whose suggested edits have been applied and
checked. A block is marked `checked` when its word, edited as the diagnostic
would say, is accepted, or is refused no earlier in the source than the word
as written: most answers carry more than one mistake, and the edit then got
past the first. It is marked `undecided` when one of these checks stopped at its
limit. An edit that turns an accepted word into a refused one, or
brings a refusal earlier, is not stated. -/
private def checkLocalsEdits (config : PipelineConfig) (source : String) (words : List WordDefinition)
    (error : ParseError) : ParseError :=
  { error with localsBlocks := error.localsBlocks.map fun block =>
      match words.find? (·.name == block.word) with
      | some word =>
          if !config.checkEdits then { block with checked := false } else
          let edited := applyLocalsBlock word block
          -- A name the edit renames, one that claims no input by its label,
          -- is given the input left over, whatever it held as written. When
          -- that changes its type, only typing can show the body still
          -- fits, so the edit is not stated when an erasure error in the
          -- edited word keeps typing from running. A name the stack effect
          -- declares holds the input of that name, which is the edit's point.
          let inputs := word.effect.input.filterMap fun
            | .value _ type _ => some (typeOfTree type.tree .many)
            | .row _ _ => none
          let first := inputs.length - block.block.length
          let editedType (name : String) : Option AType :=
            let binder := (block.renames.lookup name).getD name
            (block.block.idxOf? binder).bind fun j => inputs[first + j]?
          let typesKept := block.pairs.all fun (name, _, type) =>
            (block.renames.lookup name).isNone || editedType name == some type
          -- `none` where a check stopped, so that nothing is known.
          let fits : Option Bool := match firstErrorAlone config words edited with
            | .accepted _ => some true
            | .undecided _ => none
            | .refused error =>
                let typed := !(error matches .erasure ..)
                match firstErrorAlone config words word with
                | .accepted _ => some false
                | .undecided _ => none
                | .refused before => some ((typesKept || typed) &&
                    seenAt config source words edited error ≥ seenAt config source words word before)
          { block with
            checked := fits == some true && !block.rebound
            undecided := fits.isNone && !block.rebound
            consulted := if block.rebound then [] else
              (consultedWords config words edited ++ consultedWords config words word).eraseDups }
      | none => block }

/-- Whether `error` is only of a type that nothing in the word says. -/
private def undetermined : ErasureError ⊕ StackEffect.Diagnostic → Bool
  | .inr diagnostic => diagnostic.code == "firth.type.undetermined-type-argument"
  | .inl _ => false

/-- What a report about `error` in `word` is at, when `error` is at the `if`s
that a `match` of `word` was written as: a fault of the match, or an error
inside one of its arms, which the arm has on the stack the match gives it.

Where such an error is found says little of whose it is, since the `if`s are
checked from the inside out. So each arm is checked in the match's place, in
the order of the source, and the first that fails by itself is at fault. An arm
that only lacks a type, as `none [ Option.none ]` may when nothing after the
match says it, is not: the other arms give it one. When none fails, the arms are
compared, and the first that is not like most of them is. All these checks take
from the work that is left, and once it is spent the report is of the match, and names no arm (`MatchReason.notCompared`). -/
private partial def matchError (config : PipelineConfig) (source : String) (words : List WordDefinition)
    (word : WordDefinition) (error : ErasureError ⊕ StackEffect.Diagnostic) :
    SearchM (Option (MatchFault ⊕ (ErasureError ⊕ StackEffect.Diagnostic))) := do
  let value := match error with
    | .inl error => matchValueFault word.matches_ error
    | .inr diagnostic => matchValueTypeFault word.matches_ diagnostic
  if let some fault := value then return some (.inl fault)
  let some info := matchAt word.matches_ (placeOf error) | return none
  -- A check that had to stop says nothing of its arms, so it ends this.
  let named : ExceptT Unit SearchM (Option (MatchFault ⊕ (ErasureError ⊕ StackEffect.Diagnostic))) := do
    let arms := ((info.arms.zip info.bodies).map fun ((name, span), items) => (name, span, items)).mergeSort
      fun (_, left, _) (_, right, _) => left.start.offset ≤ right.start.offset
    let checked (items : List Item) :
        ExceptT Unit SearchM (WordDefinition × Option (ErasureError ⊕ StackEffect.Diagnostic)) := do
      let word := { word with body := replaceMatch info items word.body }
      match ← firstErrorWithin config words word with
      | .undecided _ => throw ()
      | .refused (.erasure _ error) => pure (word, some (.inl error))
      | .refused (.stackEffect diagnostic) => pure (word, some (.inr diagnostic))
      | .accepted _ | .refused _ => pure (word, none)
    let results ← arms.mapM fun (name, span, items) => do
      let (alone, inside) ← checked items
      pure (name, span, alone, inside.filter fun inside => undetermined error || !undetermined inside)
    for (name, span, alone, inside) in results do
      let some inside := inside | continue
      let at_ := placeOf inside
      if !span.contains at_ || at_ == span || info.bodySpans.contains at_ then continue
      return some <| (← matchError config source words alone inside).getD <| match underflow? inside with
        | some operation => .inl { type := info.type, arm := some name, primary := at_, reason := .short operation }
        | none => .inr inside
    -- In a quotation the types of what an arm is given may be known only where
    -- the quotation runs, and an arm that is wrong for them fails there. It is
    -- at fault when another arm does not.
    let later := if results.all (·.2.2.2.isSome) then none else results.findSome? fun (_, span, result) =>
      match result with
      | (alone, some (.inr diagnostic)) =>
          let moved := withFirstMisfed config source (alone :: words.filter (·.name != alone.name))
            { diagnostic with word := some alone.name }
          if span.contains moved.primary && moved.primary != span && !info.bodySpans.contains moved.primary &&
              !word.matches_.any (·.keyword == moved.primary) then some moved else none
      | _ => none
    if let some found := later then return some (.inr (.inr found))
    let compared (one other : String × Span × List Item) :
        ExceptT Unit SearchM (Option (ErasureError ⊕ StackEffect.Diagnostic)) := do
      let span := one.2.1
      let (_, error) ← checked [.literal { span, value := .boolean true } span, .quotation one.2.2 span,
        .quotation other.2.2 other.2.1, .atom "if" info.span]
      -- The other places are the arms, where one does not use a local.
      pure <| error.filter fun error => placeOf error == info.span || placeOf error == span || placeOf error == other.2.1
    -- The arms in groups that agree, each with its first arm, and what was found of
    -- an arm that is unlike the first of a group.
    let mut groups : List (List (String × Span × List Item)) := []
    let mut unlike : List ((String × String) × (ErasureError ⊕ StackEffect.Diagnostic)) := []
    for arm in arms do
      let mut like := none
      for (group, index) in groups.zipIdx do
        let some first := group.head? | continue
        match ← compared arm first with
        | none => like := some index; break
        | some error => unlike := ((arm.1, first.1), error) :: unlike
      groups := match like with
        | some index => groups.modify index (· ++ [arm])
        | none => groups ++ [[arm]]
    let most := groups.foldl (init := []) fun most group => if group.length > most.length then group else most
    let odd := arms.find? fun (name, _) => !most.any (·.1 == name)
    let some (arm, first) := odd.bind fun arm => most.head?.map (arm, ·)
      | return some (.inl { type := info.type, primary := info.keyword, reason := .unlike })
    let error ← match unlike.lookup (arm.1, first.1) with
      | some error => pure (some error)
      | none => compared arm first
    pure <| error.map fun error => .inl {
      type := info.type, arm := some arm.1, primary := arm.2.1, reason := armsReason (most.map (·.1)) error }
  match ← named.run with
  | .ok found => pure found
  -- A type that nothing says is no fault of the arms, and its report speaks of no `if`.
  | .error () => if undetermined error then pure none else
      pure (some (.inl { type := info.type, primary := info.keyword, reason := .notCompared }))
where
  placeOf : ErasureError ⊕ StackEffect.Diagnostic → Span
    | .inl error => erasureSpan error
    | .inr diagnostic => diagnostic.primary
  /-- The operation of an error that says it has no value to take, when there
  is none at all where it is. -/
  underflow? : ErasureError ⊕ StackEffect.Diagnostic → Option String
    | .inl (.effectUnderflow name _ _ (some short)) => if short.present == short.hidden then some name else none
    | .inr diagnostic =>
        if diagnostic.code == "firth.type.stack-underflow" && (stackValues diagnostic.state).1.isEmpty then
          diagnostic.subject else none
    | _ => none

/-- How deep quotations may nest in a compiled word: `Target.maxNesting`,
which the compiler checks and `FirthDataTest` holds this to. -/
def maxQuotationNesting : Nat := 32

/-- The innermost match around the first quotation of `program` that is
nested deeper than that. -/
private def matchTooDeep (matches_ : List MatchInfo) (program : KernelProgram) : Option MatchFault := do
  let rec tooDeep (left : Nat) (program : KernelProgram) : Option Span := program.findSome? fun item =>
    match item.atom, left with
    | .quotation _, 0 => some item.span
    | .quotation _, left + 1 => tooDeep left item.children
    | _, _ => none
  if matches_.isEmpty then none else
  let span ← tooDeep maxQuotationNesting program
  let around := matches_.filter (·.span.contains span)
  let info ← around.foldl (init := none) fun inner info => match inner with
    | some inner => if inner.span.contains info.span then some info else some inner
    | none => some info
  some { type := info.type, primary := info.keyword, reason := .nesting }

/-- Whether a report says that a check stopped at its limit, so that the word
may be right, or its fault may be another. -/
private def PipelineDiagnostic.stoppedShort : PipelineDiagnostic → Bool
  | .stackEffect diagnostic => diagnostic.searchStopped
  | .matched _ fault => fault.reason == .notCompared || fault.reason == .searchStopped
  | .assumes _ _ _ inner => inner.stoppedShort
  | _ => false

/-- What checking one word came to. -/
private inductive WordOutcome where
  | checked (word : CheckedWord)
  /-- The word's first error. -/
  | refused (diagnostics : List PipelineDiagnostic)
  /-- Not type-checked: it calls a word whose declared effect is not a type
  scheme, so there is nothing to check its call against. -/
  | skipped (callee : String) (span : Span)

/-- A refused type in `word`'s stack effect names `word`, so the report can
say whose effect it is in. Other refusals of the effect are left as they are. -/
private def namedUnknownType (word : WordDefinition) (diagnostic : StackEffect.Diagnostic) :
    StackEffect.Diagnostic :=
  if ["firth.type.unknown-type", "firth.type.unbound-type-variable",
      "firth.type.undetermined-type-variable", "firth.type.type-size"].contains diagnostic.code then { diagnostic with word := some word.name }
  else diagnostic

/-- One word, stage by stage, as the whole-program pipeline would check it:
the declared types, names, the `locals` order, source refinements (refused),
erasure, the declared effect, typing and where the values lie. A word that calls a word whose effect is refused is
skipped before erasure, unless its own effect is refused too. The other words are trusted to have their declared
effects, whatever their bodies do, so an error in one word is never charged
to another. `words` are all the file's words, resolved where they could be.
`nameTwoStacks` is off where only the place and the kind of a report count. -/
private def checkWord (config : PipelineConfig) (source : String)
    (words written : List WordDefinition) (env : EffectEnv) (typing : Env)
    (unusable : List String) (word : WordDefinition) (resolution : Option ParseError)
    (nameTwoStacks : Bool := true) : WordOutcome :=
  -- A type the effect declares that is not one is the effect's first
  -- error, before a name in the body that does not resolve, its
  -- refinements, the body's `locals` or anything that counts or checks
  -- values of that type.
  -- One that resolution refused, as a name of two types, comes before it.
  match resolution.filter fun error => word.effect.span.start.offset ≤ error.primary.start.offset &&
      error.primary.stop.offset ≤ word.effect.span.stop.offset with
  | some error => .refused [.parse error]
  | none =>
  match unknownType typing word.effect with
  | some diagnostic => .refused [.stackEffect (namedUnknownType word diagnostic)]
  | none =>
  match declaredSuffix config.types word.effect with
  | some error => .refused [.parse error]
  | none =>
  match resolution with
  | some error => .refused [.parse error]
  | none =>
  match checkInputLocals [word] (written.filter (·.name == word.name)) with
  | .error error => .refused [.parse (checkLocalsEdits config source words error)]
  | .ok () =>
  match unsupportedSourceRefinements word with
  | diagnostic :: _ => .refused [diagnostic]
  | [] =>
  -- Before erasure: erasing a call to a word whose effect is refused reads
  -- that effect's shape all the same, and an underflow it finds there says
  -- nothing about this word. The word's own effect is its own error.
  match (calledWords [] word.body).find? (unusable.contains ·.1), schemeIn typing word.effect with
  | some _, .error diagnostic => .refused [.stackEffect (namedUnknownType word diagnostic)]
  | some (callee, span), .ok _ => .skipped callee span
  | none, _ =>
  let declared := schemeIn typing word.effect
  let check (typing : Env) (erased : ErasureResult) : Except StackEffect.Diagnostic Checked := do
    checkSites typing (← declared) erased.program word.effect.span
  match settle searchLimit env typing word check with
  | .error error =>
      match (matchError config source words word (.inl error)).run' (some searchLimit) with
      | some (.inl fault) => .refused [.matched word.name fault]
      | some (.inr (.inr diagnostic)) => mistyped diagnostic
      | some (.inr (.inl error)) | none =>
          uncounted error
  | .ok { env, erased, result, left, first } =>
  match declared with
  | .error diagnostic => .refused [.stackEffect (namedUnknownType word diagnostic)]
  | .ok declared =>
  match result with
  | .error diagnostic =>
      -- What the first check says of a match may be only that the search is needed.
      if left.isNone then stopped (first.getD diagnostic) else
      let diagnostic := { diagnostic with word := some word.name }
      match (matchError config source words word (.inr diagnostic)).run' (some searchLimit) with
      | some (.inl fault) => .refused [.matched word.name fault]
      | some (.inr (.inr diagnostic)) => mistyped diagnostic
      | some (.inr (.inl error)) => uncounted error
      | none =>
        let (named, left) := if nameTwoStacks then
            (twoStacks env typing word erased.held check diagnostic).run left
          else (none, left)
        match named, left with
        | some diagnostic, some _ => .refused [.stackEffect diagnostic]
        | _, some _ => mistyped diagnostic
        | _, none => stopped (first.getD diagnostic)
  | .ok found =>
      if let some fault := matchTooDeep word.matches_ erased.program then .refused [.matched word.name fault] else
      -- Once, on the program that is kept: a refusal here is not an answer to
      -- the search, which may not look for a program that this check passes.
      if let some refusal := PlacementCheck.misplaced typing declared word.body erased.program word.effect.span then
        .refused [.misplaced word.name refusal] else
      .checked
        { name := word.name
          scheme := declared
          program := erased.program
          warnings := erased.warnings
          sites := found.sites
          needs := found.needs
          boundary := word.effect.span }
where
  -- The search had to stop. Where the values alone show a mistake it is that
  -- which is reported. Else no edit is tried, as each would search again.
  stopped (diagnostic : StackEffect.Diagnostic) : WordOutcome :=
    let diagnostic := { diagnostic with word := some word.name }
    if aboutValues diagnostic || (withFirstMisfed config source words diagnostic).code != diagnostic.code then
      mistyped diagnostic
    -- The author wrote no `if` where a match is.
    else match if undetermined (.inr diagnostic) then none else matchAt word.matches_ diagnostic.primary with
      | some info => .refused [.matched word.name { type := info.type, primary := info.keyword, reason := .searchStopped }]
      | none => .refused [.stackEffect { diagnostic with searchStopped := true }]
  uncounted (error : ErasureError) : WordOutcome := explained (fromErasure config source words word error)
  mistyped (diagnostic : StackEffect.Diagnostic) : WordOutcome :=
    explained (.stackEffect (withFirstMisfed config source words { diagnostic with word := some word.name }))
  explained (diagnostic : PipelineDiagnostic) : WordOutcome :=
    -- The first operation given a wrong value may be the test of a match.
    let value := match diagnostic with
      | .stackEffect diagnostic => matchValueTypeFault word.matches_ diagnostic
      | _ => none
    if let some fault := value then .refused [.matched word.name fault] else
    .refused [withShortCall config source words word (withConditionEdit config source words word
      (withExtraValue config source word (withCallAccount config source words
        (withBranchEdit config source (withAccount config source words diagnostic)))))]

/-- A warning for each local that hides a word of the file or of its imports,
with the word that binds it. -/
private def hiddenWords (config : PipelineConfig) (written : List WordDefinition)
    (declarations : List Declaration) : List (String × LintWarning) :=
  let imported := config.imported.words.filter (·.exported)
  (localsHidingWords (written.map (·.name) ++ imported.map (·.name)) declarations).filterMap
    fun (word, bound, key) =>
      let hides : Option HiddenWord := match written.find? (·.name == key) with
        | some hidden => some { localName := bound.name, word := key, line := hidden.span.start.line }
        | none => (imported.find? (·.name == key)).map fun hidden =>
            { localName := bound.name, word := key, source := some hidden.source
              line := hidden.effect.span.start.line }
      hides.map fun hides => (word, { code := "LOCAL_HIDES_WORD", span := bound.span, hides := some hides })

/-- The generic words of a file that call themselves, directly or through
others, at a type that grows each time: a report at each call on such a path
that passes on neither a type variable as it is nor a type with none. Every
other path comes back to a finite number of instances. All a generic word's
callers are in its own file or in files that import it, and imports have no
cycles, so each file can be checked alone. -/
private def growingCalls (words : List CheckedWord) : List PipelineDiagnostic :=
  let generic := words.filter (·.scheme.isGeneric)
  let calls (name : String) : List String :=
    ((generic.find? (·.name == name)).map fun word =>
      (word.sites.map (·.callee)).eraseDups.filter fun callee => generic.any (·.name == callee)).getD []
  let rec reach (fuel : Nat) (seen frontier : List String) : List String :=
    match fuel, frontier with
    | 0, _ | _, [] => seen
    | fuel + 1, _ =>
        let next := (frontier.flatMap calls).eraseDups.filter (!seen.contains ·)
        reach fuel (seen ++ next) next
  generic.flatMap fun word => word.sites.filterMap fun site => do
    let (name, type) ← site.types.find? fun (_, type) => type.hasVariable && !(type matches .var _)
    if !(site.callee == word.name ||
        (reach generic.length [] [site.callee]).contains word.name) then none else
    some (.stackEffect { code := TypeArgumentReason.growing.code, primary := site.span, state := .empty
                         subject := some site.callee, word := some word.name
                         typeArgument := some { callee := site.callee, typeVariable := name, type := some type
                                                reason := .growing } })

/-- The environments the words are checked in: each word's declared effect,
for erasure and for typing, and the words whose effect is no type scheme. -/
private def environments (config : PipelineConfig) (declared : List WordDefinition) :
    EffectEnv × Env × List String :=
  let schemes := declared.map fun word => (word.name, (schemeIn config.typingEnv word.effect).toOption)
  let typing : Env := { config.typingEnv with
    word := fun name =>
      match schemes.find? (·.1 == name) with
      | some entry => entry.2
      | none => config.typingEnv.word name }
  (makeErasureEnv config declared, typing, (schemes.filter (·.2.isNone)).map (·.1))

/-- Stack effects unlike each other and unlike most declared ones: none,
one that takes an Int, one that leaves a Bool, and one that takes three Ints
and leaves a Seq Int. A report that stays the same whichever of them a callee
has does not depend on the callee's effect. -/
private def probeEffects : List StackEffect :=
  match parse (String.intercalate "\n" [
      ": p ( forall ρ; ρ -- ρ ) ;",
      ": p ( forall ρ; ρ x:Int -- ρ ) ;",
      ": p ( forall ρ; ρ -- ρ y:Bool ) ;",
      ": p ( forall ρ; ρ a:Int b:Int c:Int -- ρ r:Seq Int ) ;"]) with
  | .success file => (collectWords file.declarations).map (·.effect)
  | .failure _ => []

/-- `effect` with the same inputs and outputs, of other types: an Int
becomes a Bool, and any other type an Int. First every value changes, then
the outputs only, then each value alone, since fixing a word's effect often
changes only some of its types. A report
that changes under one depends on the types the callee declares, not only on
how many values it takes and leaves. -/
private def swappedTypes (effect : StackEffect) : List StackEffect :=
  let swap : StackItem → StackItem
    | .value name type span =>
        let swapped : TypeTree := match type.tree with
          | .name "Int" at_ => .name "Bool" at_
          | other => .name "Int" other.span
        .value name { type with tree := swapped, refinements := [] } span
    | row => row
  let swapWhere (pick : Nat → Bool) : StackEffect :=
    let over (first : Nat) (items : List StackItem) : List StackItem :=
      ((List.range items.length).zip items).map fun (index, item) =>
        if pick (first + index) then swap item else item
    { effect with input := over 0 effect.input, output := over effect.input.length effect.output }
  let count := effect.input.length + effect.output.length
  ([swapWhere (fun _ => true), swapWhere (· ≥ effect.input.length)] ++
      (List.range count).map fun position => swapWhere (· == position)).eraseDups.filter
    (· != effect)

/-- Whether `word`, resolved without an error, gets through the stages of
`checkWord`, and what is left of `limit`, the work it may do. None when that
is not enough, or when it calls a word whose effect is not known. For trying
many bodies: `checkWord` also makes the report of a refusal, which costs more. -/
private def typeChecks (written : WordDefinition) (env : EffectEnv) (typing : Env)
    (unusable : List String) (word : WordDefinition) (limit : Nat) : Option (Bool × Nat) :=
  if (checkInputLocals [word] [written]) matches .error _ then some (false, limit) else
  if !(unsupportedSourceRefinements word).isEmpty then some (false, limit) else
  if (calledWords [] word.body).any (unusable.contains ·.1) then none else
  match schemeIn typing word.effect with
  | .error _ => some (false, limit)
  | .ok declared =>
  match erase env word.effect word.body with
  | .error _ =>
      let (peak, work) := refusedWork env word.effect word.body
      if env.most.any (peak > ·) || limit < work then none else some (false, limit - work)
  | .ok erased =>
  -- What takes more than is left is not checked. The types on a stack have a
  -- few parts each.
  if limit < erased.work then none else
  match settle limit env { typing with most := some (Brackets.mostParts * (erased.work + 1)) } word fun typing erased =>
      checkSites typing declared erased.program word.effect.span with
  | .error _ | .ok { result := .error { code := "firth.type.check-limit", .. }, .. } => none
  | .ok { erased, result, left, .. } => do
      -- The first check is not in what `settle` counts.
      let left ← left
      if left < erased.work then none else
      let fits := result matches .ok _ && (matchTooDeep word.matches_ erased.program).isNone &&
        (PlacementCheck.misplaced typing declared word.body erased.program word.effect.span).isNone
      some (fits, left - erased.work)

/-- The bracket search in a file, which reads its other declarations once and
says nothing of them. None when one of them has an error, or names anything
that is not known: the word may then end elsewhere. -/
private structure BracketSearch where
  config : PipelineConfig
  broken : BrokenWord
  declarations : List Declaration
  /-- The last part of each name a word may be called by. -/
  known : Std.HashSet String

private def bracketSearch (config : PipelineConfig) (broken : BrokenWord) : Option BracketSearch := do
  let declarations ← broken.declarations
  if !config.imported.known then none else
  let (own, misnamed) := resolveTypes declarations config.imported.types
  let config := withDeclarations config own
  if !misnamed.isEmpty || !(checkTypes (config.typingEnv.typeInfo.getD fun _ => none) config.types own).isEmpty ||
      !(checkExports declarations config.imported.types).isEmpty then none else
  let names := (collectWords declarations).map (·.name) ++ config.imported.words.map (·.name) ++
    config.generated.map (·.name)
  pure { config, broken, declarations, known := .ofList (names.map fun name => ((name.splitOn ".").getLast?).getD name) }

/-- Those of `bodies`, each given with what it is, with which the word
type-checks. None when `work` does not suffice for all. The names of them all
are resolved together with those of the file, as those of words that stand
where the broken one does. -/
private def BracketSearch.fitting (search : BracketSearch) (source : String) (bodies : List (α × List Item))
    (work : Nat) : Option (List α) := do
  let config := search.config
  -- The work of looking up one name: a unit for each `use`, and for each
  -- eight of the words it may be. One that no word has is not looked up.
  let lookup := (search.declarations.map fun
    | .use _ => 1
    | .vocabulary _ inside _ => inside.countP (· matches .use _)
    | _ => 0).sum + search.known.size / 8
  let mut left := work
  let mut tries : Array (α × List Item) := #[]
  for (one, body) in bodies do
    let called := (calledWords [] body).map (·.1)
    if called.all fun name => search.known.contains (((name.splitOn ".").getLast?).getD name) ||
        (config.erasureEnv.word name).isSome then
      let cost := called.length * lookup + search.known.size
      if left < cost then none
      left := left - cost
      tries := tries.push (one, body)
  let here (word : WordDefinition) : Bool := word.span.start == search.broken.start
  -- No word can have a name with a `#`.
  let rec placed : List Declaration → List Declaration
    | [] => []
    | .word word :: rest => (if here word then
        .word word :: tries.toList.zipIdx.map fun ((_, body), i) => .word { word with name := s!"{word.name}#{i}", body }
      else [.word word]) ++ placed rest
    | .vocabulary name inside span :: rest => .vocabulary name (placed inside) span :: placed rest
    | other :: rest => other :: placed rest
  let (resolved, none) ← (resolveFile config (placed search.declarations)).toOption | none
  let (tried, others) := resolved.partition (·.1.name.contains '#')
  if others.any (·.2.isSome) then none else
  let declared := others.map (·.1)
  let broken ← declared.find? here
  let (env, typing, unusable) := environments config declared
  let env := { env with most := some Brackets.mostValues }
  -- The words that lead back to the broken one: whether the types they pass on
  -- grow without end (`growingCalls`) is not asked of them here.
  let callers : Std.HashMap String (List String) := declared.foldl (init := {}) fun callers word =>
    (calledWords [] word.body).foldl (init := callers) fun callers (name, _) =>
      callers.insert name (word.name :: callers.getD name [])
  let mut back : Std.HashSet String := {}
  let mut wanted := [broken.name]
  while !wanted.isEmpty do
    let next := (wanted.flatMap (callers.getD · [])).filter (!back.contains ·)
    back := back.insertMany next
    wanted := next.eraseDups
  let mut found : Array α := #[]
  for ((one, body), (word, error)) in tries.zip tried.toArray do
    if error.isSome then continue
    let word := { word with name := broken.name }
    let written := { word with body }
    let (fits, rest) ← typeChecks written env typing unusable word left
    let spent := left - rest
    left := rest
    if !fits then continue
    -- `checkWord` does that work once more.
    if left < spent then none
    left := left - spent
    let .checked checked := checkWord { config with checkEdits := false } source declared [written] env typing unusable
      word none (nameTwoStacks := false) | continue
    if checked.scheme.isGeneric && checked.sites.any fun site => back.contains site.callee && site.types.any (·.2.hasVariable) then none
    if (growingCalls [checked]).isEmpty then found := found.push one
  pure found.toList

/-- The error of a word whose brackets do not close, with those that are open
and the single changes that close them with which the word type-checks. None is
suggested when it is not known what the rest of the file declares, or when
there is too much to try. -/
private def withBrackets (config : PipelineConfig) (source : String) (error : ParseError) : ParseError := Id.run do
  if !["firth.syntax.invalid-item", "firth.syntax.malformed-match", "firth.syntax.definition-ended-early",
      "firth.syntax.unexpected-eof"].contains error.code then error else
  let some broken := brokenWord source error | error
  let tokens := broken.body
  let some (stop, «open») := Brackets.stopOf tokens | error
  -- Where the parser stopped for another reason, the brackets are not it.
  let same := match tokens[stop]? with
    | some token => token.span == error.primary
    | none => (tokens.back?).any (·.span.stop.offset ≤ error.primary.start.offset)
  if !same then error else
  let report (outcome : Brackets.Outcome) : ParseError :=
    { error with brackets := some { word := broken.name, «open», outcome } }
  let search := if config.checkEdits then bracketSearch config broken else none
  if «open».isEmpty && stop == tokens.size then
    let ended := tokens.push { kind := .symbol ";", span := (tokens.back?.map (·.span)).getD error.primary }
    let fits := (search.bind fun search => do
      search.fitting source [((), ← parseBody ended)] Brackets.limit).any (!·.isEmpty)
    report (Brackets.unended tokens fits) else
  let some search := search | report .untried
  let some (edits, left) := Brackets.closingEdits tokens Brackets.limit search.known.contains | report .untried
  -- Reading them is work too.
  let characters := ((tokens.back?.map (·.span.stop.offset)).getD 0) - ((tokens[0]?.map (·.span.start.offset)).getD 0)
  let reading := edits.length * (tokens.size + characters / 8)
  if left < reading then report .untried else
  let bodies := edits.filterMap fun edit => (parseBody (edit.apply tokens)).map (edit, ·)
  match search.fitting source bodies (left - reading) with
  | none => report .untried
  | some [] => report .noneFits
  | some [edit] => report (.likely (Brackets.repairOf tokens edit) true)
  | some several =>
      if !Brackets.indents tokens then report .several else
      let faults := several.map fun edit => (edit, Brackets.layoutFaults tokens edit)
      let least := ((faults.map (·.2)).min?).getD 0
      match faults.filter (·.2 == least) with
      | [(edit, _)] => report (.likely (Brackets.repairOf tokens edit) false)
      | _ => report .several

/-- Elaborate a file. A parse error, a duplicate name or a bad `use` refuses
the file there. Otherwise every word is checked on its own (`checkWord`), and
the file is refused with each refused word's first error, in source order:
one error per word, so a mistake is reported where it is made and not again
at every later operation it upsets. A word that calls one whose declared
effect is no type scheme is not type-checked, and is reported as unchecked. -/
def elaborateWith (config : PipelineConfig) (source : String) : ElaborationResult :=
  match parse source with
  | .failure errors => .failure (errors.map (.parse ∘ withBrackets config source))
  | .success file =>
      let (own, misnamed) := resolveTypes file.declarations config.imported.types
      let config := withDeclarations config own
      let listing := withExports
        (config.imported.words.map fun word => { name := word.name, exported := word.exported, source := word.source })
        config.imported.types
      -- A declaration that is no type is reported before any word is
      -- checked: what a word does with its values depends on it.
      let refusedTypes := if !misnamed.isEmpty then misnamed.map listing else
        checkTypes (config.typingEnv.typeInfo.getD fun _ => none) config.types own
      match resolveFile config file.declarations with
      | .error error => .failure [.parse error]
      | .ok (resolved, stop) =>
          if !refusedTypes.isEmpty then .failure (refusedTypes.map PipelineDiagnostic.parse) else
          let words := resolved.map (·.1)
          let written := collectWords file.declarations
          -- Every word's declared effect, those after a bad `use` included:
          -- a word before it may call one declared after it, and only the
          -- words before it are checked. The accounts of a report walk the
          -- called words too.
          let declared := words ++ written.filter fun word => !words.any (·.name == word.name)
          let (env, typing, unusable) := environments config declared
          let outcomes := resolved.map fun (word, resolution) =>
            checkWord config source declared written env typing unusable word resolution
          let refused := (resolved.zip outcomes).filterMap fun ((word, _), outcome) =>
            match outcome with
            | .refused _ => some word.name
            | _ => none
          -- A report depends on the effect of a called word with an error of
          -- its own when, made without checking edits and with that callee
          -- given one of the probe effects, or its own effect with other
          -- types, checking gets at least as far as this report and finds
          -- something else: the word is accepted, or is refused with other
          -- reports, one of them from a later stage or from this stage no
          -- earlier in the order it checks (`reached`). A report made before
          -- this one only hides it, and says nothing about it. Apart from
          -- that, a hint whose edit was checked was checked against the
          -- effect of each such word called before that check stopped.
          let unedited := { config with checkEdits := false }
          -- The environments are the file's, with a probed callee's entry
          -- replaced, so that each probe costs one word's check.
          let recheck (declared : List WordDefinition) (probed : Option WordDefinition)
              (word : WordDefinition) (resolution : Option ParseError) : WordOutcome :=
            let (probeEnv, probeTyping, probeUnusable) := match probed with
              | none => (env, typing, unusable)
              | some callee =>
                  let (one, oneTyping, oneUnusable) := environments unedited [callee]
                  ({ env with word := fun name => if name == callee.name then one.word name else env.word name },
                   { typing with word := fun name =>
                      if name == callee.name then oneTyping.word name else typing.word name },
                   unusable.filter (· != callee.name) ++ oneUnusable)
            checkWord unedited source declared written probeEnv probeTyping probeUnusable word resolution
              (nameTwoStacks := false)
          let changes (word : WordDefinition) (outcome : WordOutcome)
              (diagnostic : PipelineDiagnostic) : Bool :=
            match outcome with
            | .refused diagnostics =>
                !diagnostics.any (config.sameReport · diagnostic) && diagnostics.any fun other =>
                  other.stage > diagnostic.stage ||
                  other.stage == diagnostic.stage &&
                    -- A check that stopped shows only that it got past what lies before its report.
                    (if other.stoppedShort then other.reached word > diagnostic.reached word
                      else other.reached word ≥ diagnostic.reached word)
            | .checked _ => true
            | .skipped .. => false
          -- For each report, as made without checking edits, whether it
          -- depends on `callee`, starting from `marks`. The probes stop once
          -- every report is shown to depend on it.
          let dependsOn (word : WordDefinition) (resolution : Option ParseError)
              (bases : List PipelineDiagnostic) (marks : List Bool) (callee : String) : List Bool :=
            let own := ((declared.find? (·.name == callee)).map (swappedTypes ·.effect)).getD []
            (probeEffects ++ own).foldl (init := marks) fun marks effect =>
              if marks.all id then marks else
              let declared := declared.map fun other =>
                if other.name == callee then { other with effect } else other
              let outcome := recheck declared (declared.find? (·.name == callee)) word resolution
              (marks.zip bases).map fun (mark, base) => mark || changes word outcome base
          -- A word left unchecked says so, so that no one reads its
          -- silence as a pass. A report that depends on the effect of a word
          -- with an error of its own says so too: fixing that word's effect
          -- can change it.
          let errors : List PipelineDiagnostic := (resolved.zip outcomes).flatMap
            fun ((word, resolution), outcome) => match outcome with
              | .refused diagnostics =>
                  let callees := ((calledWords [] word.body).map (·.1)).eraseDups.filter
                    fun callee => callee != word.name && refused.contains callee
                  if callees.isEmpty then diagnostics else
                  let bases := match recheck declared none word resolution with
                    | .refused unchecked => (List.range diagnostics.length).zip diagnostics |>.map
                        fun (index, diagnostic) => unchecked.getD index diagnostic
                    | _ => diagnostics
                  let probes := callees.map fun callee =>
                    (callee, dependsOn word resolution bases (bases.map fun _ => false) callee)
                  (List.range diagnostics.length).zip diagnostics |>.map fun (index, diagnostic) =>
                    let named := probes.filterMap fun (callee, marks) =>
                      if marks.getD index false then some callee else none
                    let edits := callees.filter fun callee =>
                      diagnostic.editConsulted.contains callee && !named.contains callee
                    if named.isEmpty && edits.isEmpty then diagnostic
                    else .assumes word.name named edits diagnostic
              | .skipped callee span => [.unchecked word.name callee span]
              | .checked _ => []
          let growing := growingCalls (outcomes.filterMap fun
            | .checked word => some word
            | _ => none)
          let tail := growing ++ (stop.map PipelineDiagnostic.parse).toList ++
            (checkExports file.declarations config.imported.types).map (.parse ∘ listing)
          if !(errors ++ tail).isEmpty then .failure (errors ++ tail)
          -- A file may do no more than export the types it imports.
          else if words.isEmpty && own.isEmpty && !file.declarations.any (· matches .export ..) then
            .failure [.parse { code := "firth.elaboration.empty-program"
                               primary := file.span, cause := .validation }]
          else
            let hidden := hiddenWords config written file.declarations
            let generic := outcomes.filterMap fun
              | .checked word => if word.scheme.isGeneric then some word.name else none
              | _ => none
            let words := outcomes.filterMap fun
              | .checked word => some { word with warnings := word.warnings ++
                  (hidden.filter (·.1 == word.name)).map (·.2) }
              | _ => none
            let names := (ownNames file.declarations).map fun name =>
              (name.key, if name.kind == .word && generic.contains name.key then .generic else name.kind)
            .success { words, types := own, names }

def elaborate (source : String) : ElaborationResult := elaborateWith {} source

end Firth.Elaborator
