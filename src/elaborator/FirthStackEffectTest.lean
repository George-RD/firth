import elaborator.Firth.StackEffect

open Firth.Elaborator
open Firth.Elaborator.StackEffect
open Firth.Interpreter

private def fail (message : String) : IO α := throw <| IO.userError message

private def point (offset : Nat) : Position :=
  { offset, line := 1, column := offset + 1 }

private def span (start stop : Nat) : Span :=
  { start := point start, stop := point stop }

private def located (offset : Nat) (atom : Atom) (childSpans : List Span := [])
    (children : KernelProgram := []) : LocatedKernel :=
  { span := span offset (offset + 1), atom, childSpans, children }

private def stack (tail : AStack) (values : List AType) : AStack :=
  values.foldl AStack.snoc tail

private def rigid (name : String := "ρ") : AStack := .row (.rigid name)
private def intType : AType := .con "Int" [] .many
private def boolType : AType := .con "Bool" [] .many
private def handleType : AType := .con "Handle" [] .linear

private def scheme (input output : List AType) : Scheme :=
  { rowVariables := ["ρ"], input := stack rigid input, output := stack rigid output }

private def exactScheme (input output : List AType) : Scheme :=
  { rowVariables := [], input := stack .empty input, output := stack .empty output }

private def primitives : String → Option Scheme
  | "add" => some (scheme [intType, intType] [intType])
  | "not" => some (scheme [boolType] [boolType])
  | "open" => some (scheme [] [handleType])
  | "close" => some (scheme [handleType] [])
  | "consumeWorld" => some (scheme [.con "World" [] .linear] [])
  | _ => none

private def env : Env := { literal := defaultLiteralType, primitive := primitives }

private def expectEq [BEq α] [Repr α] (actual expected : α) (message : String) : IO Unit :=
  if actual == expected then pure () else fail s!"{message}\nactual: {repr actual}\nexpected: {repr expected}"

private def expectEffect (name : String) (program : KernelProgram) (expected : Effect)
    (env : Env := env) : IO Unit :=
  match infer env program with
  | .ok actual => expectEq actual expected name
  | .error diagnostic => fail s!"{name}: unexpected diagnostic {repr diagnostic}"

private def expectFailure (name code : String) (expectedOffset : Nat)
    (result : Except Diagnostic α) : IO Unit :=
  match result with
  | .ok _ => fail s!"{name}: expected {code}"
  | .error diagnostic => do
      expectEq diagnostic.code code s!"{name}: code"
      expectEq diagnostic.primary.start.offset expectedOffset s!"{name}: primary span"

private def expectFailureState (name code : String) (expectedOffset : Nat)
    (expectedState : AStack) (result : Except Diagnostic α) : IO Unit :=
  match result with
  | .ok _ => fail s!"{name}: expected {code}"
  | .error diagnostic => do
      expectEq diagnostic.code code s!"{name}: code"
      expectEq diagnostic.primary.start.offset expectedOffset s!"{name}: primary span"
      expectEq diagnostic.state expectedState s!"{name}: pre-atom stack"

private def expectTopQuotationUsage (name : String) (program : KernelProgram)
    (expected : AUsage) : IO Unit :=
  match infer env program with
  | .ok { output := .snoc _ (.quotation _ _ actual), .. } =>
      expectEq actual expected name
  | .ok effect => fail s!"{name}: expected a quotation output, got {repr effect}"
  | .error diagnostic => fail s!"{name}: unexpected diagnostic {repr diagnostic}"

private def expectCheckSuccess (name : String) (declared : Scheme)
    (program : KernelProgram) : IO Unit :=
  match check env declared program (span 90 91) with
  | .ok _ => pure ()
  | .error diagnostic => fail s!"{name}: unexpected diagnostic {repr diagnostic}"

private def parserWord (source : String) : IO WordDefinition :=
  match parse source with
  | .success { declarations := [.word word], .. } => pure word
  | .success _ => fail s!"expected one word: {source}"
  | .failure errors => fail s!"parse failed: {repr errors}"

private def erased (effects : EffectEnv) (word : WordDefinition) : IO KernelProgram :=
  match erase effects word.effect word.body with
  | .ok result => pure result.program
  | .error error => fail s!"erasure failed: {repr error}"

private def declaration (source : String) (effects : EffectEnv) : IO Definition := do
  let word ← parserWord source
  pure { name := word.name, declared := word.effect, program := ← erased effects word, span := word.span }

private def seqInt : AType := .con "Seq" [.con "Int" [] .many] .many
private def seqBool : AType := .con "Seq" [.con "Bool" [] .many] .many

/-- What `unknownType` reports for a one-word source under `table`: the
subject, the reason and the byte offsets of the report, or `none`. -/
private def unknownReport (table : String → Option TypeInfo) (source : String) :
    IO (Option (String × UnknownReason × Nat × Nat)) := do
  let word ← parserWord source
  pure ((unknownType { typeInfo := some table } word.effect).map fun diagnostic =>
    (diagnostic.subject.getD "", diagnostic.unknownReason.getD .unknownName,
      diagnostic.primary.start.offset, diagnostic.primary.stop.offset))

/-- Types are trees (`todo.type-expression-trees`). Every expected value
here is written out by hand. -/
private def runTypeTreeTests : IO Unit := do
  -- `Seq Int` and `Seq Bool` mean what they meant as names: each is its own
  -- type, and one is not the other.
  expectCheckSuccess "Seq Int is Seq Int" (exactScheme [seqInt] [seqInt]) []
  expectCheckSuccess "Seq Bool is Seq Bool" (exactScheme [seqBool] [seqBool]) []
  match check env (exactScheme [seqInt] [seqBool]) [] (span 60 61) with
  | .error diagnostic => do
      expectEq diagnostic.code "firth.type.declared-effect-mismatch" "Seq Int is not Seq Bool: code"
      expectEq diagnostic.expected (some (stack .empty [seqBool])) "Seq Int is not Seq Bool: expected"
      expectEq diagnostic.actual (some (stack .empty [seqInt])) "Seq Int is not Seq Bool: actual"
  | .ok _ => fail "Seq Int is not Seq Bool: accepted"
  -- When the arguments and the usage both differ, the arguments are
  -- reported, as when `Seq Int^linear` and `Seq Bool` were names that
  -- differed: the type, not its usage.
  let linearSeqInt : AType := .con "Seq" [intType] .linear
  match check env (exactScheme [linearSeqInt] [seqBool]) [] (span 60 61) with
  | .error diagnostic => do
      expectEq diagnostic.code "firth.type.declared-effect-mismatch" "Seq Int^linear is not Seq Bool: code"
      expectEq diagnostic.expected (some (stack .empty [seqBool])) "Seq Int^linear is not Seq Bool: expected"
      expectEq diagnostic.actual (some (stack .empty [linearSeqInt])) "Seq Int^linear is not Seq Bool: actual"
  | .ok _ => fail "Seq Int^linear is not Seq Bool: accepted"
  -- A `Seq` with no argument is not `Seq Int`: the arities differ.
  match check env (exactScheme [.con "Seq" [] .many] [seqInt]) [] (span 60 61) with
  | .error diagnostic =>
      expectEq diagnostic.code "firth.type.declared-effect-mismatch" "Seq is not Seq Int: code"
  | .ok _ => fail "Seq is not Seq Int: accepted"
  let seqEnv : Env := {
    literal := defaultLiteralType
    primitive := fun
      | "sumInts" => some (scheme [seqInt] [intType])
      | "sumBools" => some (scheme [seqBool] [intType])
      | _ => none }
  let summed : Effect := { input := .row (.mvar 0), output := stack (.row (.mvar 0)) [intType] }
  expectEffect "a Seq Int literal handed to a Seq Int primitive"
    [located 0 (.lit (.intSeq [1, 2])), located 2 (.prim (.named "sumInts"))] summed seqEnv
  expectFailure "a Seq Bool literal handed to a Seq Int primitive" "firth.type.primitive-input-mismatch" 2
    (infer seqEnv [located 0 (.lit (.boolSeq [true])), located 2 (.prim (.named "sumInts"))])
  -- An argument that disagrees is reported as the whole types disagreeing.
  match infer seqEnv [located 0 (.quotation (.cons (.lit (.intSeq [1])) .empty)) [span 1 2],
      located 4 (.quotation (.cons (.prim (.named "sumBools")) .empty)) [span 5 6], located 8 .compose] with
  | .error diagnostic => do
      expectEq diagnostic.code "firth.type.quotation-compose-mismatch" "an argument mismatch: code"
      expectEq diagnostic.expected (some (stack .empty [seqInt])) "an argument mismatch: expected"
      expectEq diagnostic.actual (some (stack .empty [seqBool])) "an argument mismatch: actual"
  | .ok _ => fail "an argument mismatch: accepted"
  -- The whole value's usage is still compared once the arguments agree.
  expectFailure "a linear Seq Int dropped" "firth.linearity.usage-mismatch" 3
    (check env (exactScheme [.con "Seq" [intType] .linear] []) [located 3 .drop] (span 60 61))

  -- The representation holds `Seq (Seq Int)`: with no table, the effect
  -- converts to the nested tree.
  let nested ← parserWord ": w ( x:Seq (Seq Int)^linear -- ) drop ;"
  match schemeOfEffect nested.effect with
  | .ok scheme =>
      expectEq scheme.input
        (stack .empty [.con "Seq" [.con "Seq" [.con "Int" [] .many] .many] .linear])
        "Seq (Seq Int) as a tree"
  | .error diagnostic => fail s!"Seq (Seq Int) as a tree: {repr diagnostic}"

  -- The table of source types refuses a type the language does not have
  -- yet, at the whole type, with the existing code and a reason.
  let expectUnknown (source : String) (expected : Option (String × UnknownReason × Nat × Nat))
      (table : String → Option TypeInfo := sourceTypeTable) : IO Unit := do
    let got ← unknownReport table source
    unless got == expected do
      fail s!"unknown type in {source}: got {repr got}, expected {repr expected}"
  expectUnknown ": w ( x:Seq (Seq Int) -- ) drop ;" (some ("Seq (Seq Int)", .notAdmitted, 8, 21))
  expectUnknown ": w ( x:Seq Text -- ) drop ;" (some ("Seq Text", .notAdmitted, 8, 16))
  expectUnknown ": w ( x:Seq Foo{true} -- ) drop ;" (some ("Seq Foo", .notAdmitted, 8, 21))
  expectUnknown ": w ( x:Option Int -- ) drop ;" (some ("Option Int", .unknownName, 8, 18))
  expectUnknown ": w ( x:Unit -- ) drop ;" (some ("Unit", .unknownName, 8, 12))
  expectUnknown ": w ( x:Seq^many -- ) drop ;" (some ("Seq", .bareSeq, 8, 16))
  expectUnknown ": w ( x:Seq Int Bool -- ) drop ;" (some ("Seq Int Bool", .wrongArity 1, 8, 20))
  expectUnknown ": w ( -- y:Seq (Seq Int) ) ;" (some ("Seq (Seq Int)", .notAdmitted, 11, 24))
  expectUnknown ": w ( a:Seq Int b:Seq Bool c:Text d:World^linear -- ) ;" none
  expectUnknown ": w ( h:Handle^linear -- ) drop ;" (some ("Handle", .unknownName, 8, 21))
  -- A part below the whole type is reported at its own span: under a table
  -- whose `Seq` takes any one argument, the unknown argument is the subject.
  let anySeq : String → Option TypeInfo := fun name =>
    if name == "Seq" then some { arity := 1 } else sourceTypeTable name
  expectUnknown ": w ( x:Seq Foo -- ) drop ;" (some ("Foo", .unknownName, 12, 15)) anySeq
  expectUnknown ": w ( x:Seq (Seq Foo) -- ) drop ;" (some ("Foo", .unknownName, 17, 20)) anySeq
  expectUnknown ": w ( x:Seq (Seq Int) -- ) drop ;" none anySeq

  -- The spelling a word type and a request have for a type.
  expectEq (canonicalType seqInt) (some "Seq(Int)") "the spelling of Seq Int"
  expectEq (canonicalType (.con "World" [] .linear)) (some "World") "the spelling of World"
  expectEq (canonicalType (.con "Pair" [.con "Item" [] .many, .con "Seq" [seqBool] .many] .many))
    (some "@Pair(@Item,Seq(Seq(Bool)))") "the spelling of a declared type"
  expectEq (canonicalType (.con "Int" [seqInt] .many)) none "Int takes no argument"
  expectEq (canonicalType (.quotation .empty .empty .many)) none "a quotation has no spelling"
  -- The name `Repr` prints, which only a type that was once a name has.
  expectEq seqBool.legacyName? (some "Seq Bool") "the old name of Seq Bool"
  expectEq (AType.con "Seq" [seqInt] .many).legacyName? none "Seq (Seq Int) had no name"
  expectEq (renderType seqInt) "Seq Int" "Seq Int rendered"
  expectEq (renderType (.con "Seq" [seqBool] .linear)) "Seq (Seq Bool)^linear" "Seq (Seq Bool) rendered"

  -- `sameShown` is what a report means by one type: it tells apart exactly
  -- the types a reader sees written differently. The pairs marked `true` but
  -- unequal are the ones a plain `==` (the planted bug) gets wrong.
  let quotationOver (row : Row) (output : AType) : AType :=
    .quotation (stack (.row row) [intType]) (stack (.row row) [output]) .many
  let shownPairs : List (AType × AType × Bool) := [
    (seqInt, seqInt, true), (seqInt, seqBool, false), (seqInt, intType, false),
    (intType, .con "Int" [] (.mvar 3), true), (intType, .con "Int" [] .linear, false),
    (.con "Seq" [seqInt] .many, seqInt, false),
    (.con "Seq" [seqInt] .many, .con "Seq" [seqBool] .many, false),
    (.mvar 1 .many, .mvar 1 (.mvar 4), true), (.mvar 1 .many, .mvar 2 .many, true),
    (quotationOver (.mvar 1) intType, quotationOver (.mvar 2) intType, true),
    (quotationOver (.mvar 1) intType, quotationOver (.mvar 1) boolType, false),
    (quotationOver (.rigid "ρ") intType, quotationOver (.rigid "σ") intType, false),
    (quotationOver (.rigid "ρ") intType, quotationOver (.mvar 1) intType, false)]
  for (left, right, same) in shownPairs do
    expectEq (left.sameShown right) same s!"{renderType left} and {renderType right} read the same"
    expectEq (right.sameShown left) same s!"{renderType right} and {renderType left} read the same"
    expectEq (renderType left == renderType right) same s!"{renderType left} and {renderType right} as written"
  expectEq (shownPairs.countP fun (left, right, same) => same && left != right) 4
    "pairs only `sameShown` takes as one"

  -- `lean_repr`, the text S7 authors see, prints a type with a legacy name
  -- as the old `base` constructor did, line breaks included. Written out
  -- from what main printed before trees (a diagnostic's `lean_repr`).
  let legacy : AStack := stack (.row (.rigid "ρ")) [seqInt, boolType, .con "World" [] .linear]
  expectEq s!"{repr legacy}"
    ("Firth.Elaborator.StackEffect.AStack.snoc\n" ++
     "  (Firth.Elaborator.StackEffect.AStack.snoc\n" ++
     "    (Firth.Elaborator.StackEffect.AStack.snoc\n" ++
     "      (Firth.Elaborator.StackEffect.AStack.row (Firth.Elaborator.StackEffect.Row.rigid \"ρ\"))\n" ++
     "      (Firth.Elaborator.StackEffect.AType.base \"Seq Int\" (Firth.Elaborator.StackEffect.AUsage.many)))\n" ++
     "    (Firth.Elaborator.StackEffect.AType.base \"Bool\" (Firth.Elaborator.StackEffect.AUsage.many)))\n" ++
     "  (Firth.Elaborator.StackEffect.AType.base \"World\" (Firth.Elaborator.StackEffect.AUsage.linear))")
    "lean_repr of legacy types"
  expectEq s!"{repr (stack .empty [seqInt])}"
    ("Firth.Elaborator.StackEffect.AStack.snoc\n" ++
     "  (Firth.Elaborator.StackEffect.AStack.empty)\n" ++
     "  (Firth.Elaborator.StackEffect.AType.base \"Seq Int\" (Firth.Elaborator.StackEffect.AUsage.many))")
    "lean_repr of an empty stack below Seq Int"
  -- A type with no legacy name prints as the tree it is.
  let treeRepr := s!"{repr (stack .empty [.con "Seq" [seqInt] .many])}"
  unless (treeRepr.splitOn "Firth.Elaborator.StackEffect.AType.con").length == 2 &&
      (treeRepr.splitOn "AType.base \"Seq Int\"").length == 2 do
    fail s!"lean_repr of Seq (Seq Int): {treeRepr}"

def runStackEffectTests : IO Unit := do
  expectEffect "literal golden" [located 0 (.lit (.int 7))]
    { input := .row (.mvar 0), output := stack (.row (.mvar 0)) [intType] }

  expectEffect "dup golden" [located 0 .dup]
    { input := stack (.row (.mvar 1)) [.mvar 0 .many],
      output := stack (.row (.mvar 1)) [.mvar 0 .many, .mvar 0 .many] }

  expectEffect "effect composition golden"
    [located 0 (.lit (.int 1)), located 1 (.lit (.int 2)), located 2 (.prim (.named "add"))]
    { input := .row (.mvar 0), output := stack (.row (.mvar 0)) [intType] }

  expectCheckSuccess "swap" (scheme [intType, boolType] [boolType, intType])
    [located 0 .swap]
  expectCheckSuccess "drop many" (scheme [intType] []) [located 0 .drop]

  let quoteInt := .cons (.lit (.int 1)) .empty
  expectCheckSuccess "call" (scheme [] [intType])
    [located 0 (.quotation quoteInt) [span 1 2], located 3 .call]
  expectCheckSuccess "dip" (scheme [] [intType, intType])
    [located 0 (.lit (.int 9)), located 2 (.quotation quoteInt) [span 3 4], located 5 .dip]
  let quoteBool := .cons (.lit (.bool true)) .empty
  expectCheckSuccess "compose and call" (scheme [] [intType, boolType])
    [located 0 (.quotation quoteInt) [span 1 2],
      located 3 (.quotation quoteBool) [span 4 5], located 6 .compose, located 7 .call]
  expectCheckSuccess "if" (scheme [] [intType])
    [located 0 (.lit (.bool true)), located 2 (.quotation quoteInt) [span 3 4],
      located 5 (.quotation quoteInt) [span 6 7], located 8 .ifThenElse]
  expectCheckSuccess "administrative push" (scheme [] [])
    [located 0 (.push (.world default)), located 1 (.prim (.named "consumeWorld"))]
  expectCheckSuccess "linear quotation call" (scheme [handleType] [handleType])
    [located 0 .quote, located 1 .call]

  let quoteScheme : Scheme := {
    rowVariables := ["ρ", "σ"]
    input := stack (.row (.rigid "ρ")) [handleType]
    output := stack (.row (.rigid "ρ"))
      [.quotation (.row (.rigid "σ")) (stack (.row (.rigid "σ")) [handleType]) .linear] }
  expectCheckSuccess "quote transfers linear usage" quoteScheme [located 0 .quote]

  let quoteBody := .cons (.lit (.int 1)) .empty
  expectEffect "quotation golden" [located 0 (.quotation quoteBody) [span 1 2]]
    { input := .row (.mvar 0),
      output := stack (.row (.mvar 0))
        [.quotation (.row (.mvar 1)) (stack (.row (.mvar 1)) [intType]) .many] }

  let polyEnv : Env := {
    literal := defaultLiteralType
    word := fun name => if name == "id" then some (scheme [] []) else none
    primitive := primitives }
  match infer polyEnv [located 0 (.lit (.int 3)), located 1 (.word "id")] with
  | .ok effect => do
      let expected : Effect :=
        { input := .row (.mvar 0), output := stack (.row (.mvar 0)) [intType] }
      expectEq effect expected "prenex row instantiation"
  | .error diagnostic => fail s!"prenex row instantiation: {repr diagnostic}"

  expectFailure "unknown word" "firth.name.unknown-word" 9
    (infer env [located 9 (.word "missing")])
  expectFailure "non-quotation call" "firth.type.expected-quotation" 4
    (infer env [located 0 (.lit (.int 1)), located 4 .call])
  expectFailure "occurs check" "firth.type.occurs-check" 5
    (infer env [located 0 .dup, located 5 .call])

  let oneIntState := stack .empty [intType]
  let oneIntInput := exactScheme [intType] []
  expectFailureState "swap underflow keeps pre-atom stack" "firth.type.stack-underflow" 7
    oneIntState (check env oneIntInput [located 7 .swap] (span 70 71))
  expectFailureState "dip underflow keeps pre-atom stack" "firth.type.stack-underflow" 8
    oneIntState (check env oneIntInput [located 8 .dip] (span 70 71))
  expectFailureState "compose underflow keeps pre-atom stack" "firth.type.stack-underflow" 9
    oneIntState (check env oneIntInput [located 9 .compose] (span 70 71))
  expectFailureState "if underflow keeps pre-atom stack" "firth.type.stack-underflow" 10
    oneIntState (check env oneIntInput [located 10 .ifThenElse] (span 70 71))

  let badNested := .cons (.lit (.int 1)) (.cons .call .empty)
  expectFailure "nested quotation span" "firth.type.expected-quotation" 22
    (infer env [located 20 (.quotation badNested) [span 21 22, span 22 23]])
  let inconsistentChildren := located 23 (.quotation .empty) []
    [located 24 (.lit (.int 1))]
  expectFailure "provenance cannot change quotation semantics"
    "firth.elaboration.provenance-mismatch" 23
    (infer env [inconsistentChildren, located 25 .call])

  let noLiterals : Env := { primitive := primitives }
  expectFailure "literal requires Gamma" "firth.type.unknown-literal" 31
    (infer noLiterals [located 31 (.lit (.int 1))])
  expectFailure "pushed literal requires Gamma" "firth.type.unknown-literal" 32
    (infer noLiterals [located 32 (.push (.literal (.int 1)))])
  let linearLiterals : Env := {
    literal := fun _ => some handleType
    primitive := primitives }
  expectFailure "literal must be many" "firth.linearity.literal-not-many" 33
    (infer linearLiterals [located 33 (.lit (.int 1))])

  let forgedCapture := .cons (.push (.world default)) .empty
  expectFailure "pushed quotation usage is checked"
    "firth.linearity.invalid-quotation-usage" 34
    (infer env [located 34 (.push (.quotation forgedCapture .many)), located 35 .drop])

  let linearInput := scheme [handleType] []
  expectFailure "linear duplication" "firth.linearity.usage-mismatch" 11
    (check env linearInput [located 11 .dup, located 12 (.prim (.named "close"))] (span 20 21))
  expectFailure "linear discard" "firth.linearity.usage-mismatch" 13
    (check env linearInput [located 13 .drop] (span 20 21))
  expectFailure "literal cannot satisfy linear output" "firth.type.declared-effect-mismatch" 30
    (check env (exactScheme [] [handleType]) [located 0 (.lit (.int 1))] (span 30 31))
  match check env (exactScheme [] [handleType]) [located 0 (.lit (.int 1))] (span 30 31) with
  | .error { expected := some expected, actual := some actual, .. } => do
      expectEq expected (stack .empty [handleType]) "declared mismatch expected stack"
      expectEq actual (stack .empty [intType]) "declared mismatch actual stack"
  | .error diagnostic => fail s!"declared mismatch omitted expected/actual stacks: {repr diagnostic}"
  | .ok _ => fail "declared mismatch unexpectedly accepted"

  let capturedLinear := .cons (.push (.world default)) .empty
  expectFailure "quotation capture is linear" "firth.linearity.usage-mismatch" 7
    (infer env [located 0 (.quotation capturedLinear) [span 1 2], located 7 .drop])

  let manyQuotation := Program.empty
  expectTopQuotationUsage "compose usage linear meet many"
    [located 50 (.quotation capturedLinear), located 51 (.quotation manyQuotation),
      located 52 .compose]
    .linear
  expectTopQuotationUsage "compose usage many meet linear"
    [located 53 (.quotation manyQuotation), located 54 (.quotation capturedLinear),
      located 55 .compose]
    .linear
  expectTopQuotationUsage "compose usage linear meet linear"
    [located 56 (.quotation capturedLinear), located 57 (.quotation capturedLinear),
      located 58 .compose]
    .linear
  expectFailure "compose usage meet remains linear" "firth.linearity.usage-mismatch" 62
    (infer env [located 59 (.quotation capturedLinear), located 60 (.quotation manyQuotation),
      located 61 .compose, located 62 .drop])

  let trueLinear := [located 0 .quote, located 2 (.quotation .empty), located 4 .ifThenElse]
  expectFailure "if rejects linear branch" "firth.linearity.usage-mismatch" 4
    (check env (scheme [boolType, handleType] []) trueLinear (span 20 21))

  let intQuote := .cons (.lit (.int 1)) .empty
  let boolQuote := .cons (.lit (.bool true)) .empty
  expectFailure "if branch effect mismatch" "firth.type.branch-mismatch" 8
    (infer env [located 0 (.lit (.bool true)), located 2 (.quotation intQuote) [span 3 4],
      located 5 (.quotation boolQuote) [span 6 7], located 8 .ifThenElse])

  let notQuote := .cons (.prim (.bool .not)) .empty
  expectFailure "compose middle mismatch" "firth.type.quotation-compose-mismatch" 8
    (infer env [located 0 (.quotation intQuote) [span 1 2],
      located 4 (.quotation notQuote) [span 5 6], located 8 .compose])

  match typedHole env rigid [located 0 (.lit (.int 4)), located 2 (.lit (.bool true))] (span 9 9) with
  | .error diagnostic => fail s!"typed hole failed: {repr diagnostic}"
  | .ok hole => do
      expectEq hole.span (span 9 9) "typed hole span"
      expectEq hole.state (stack rigid [intType, boolType]) "typed hole exact state"

  match typedHole env (.row (.mvar 0)) [located 40 .dup] (span 41 41) with
  | .error diagnostic => fail s!"typed hole freshness collision: {repr diagnostic}"
  | .ok hole =>
      expectEq hole.state
        (stack (.row (.mvar 1)) [.mvar 0 .many, .mvar 0 .many])
        "typed hole reserves caller metavariables"

  let effects : EffectEnv := {
    primitive := fun name => if name == "+" then some { input := [.many, .many], output := [.many] }
      else none }
  let increment ← declaration
    ": inc (forall ρ; ρ n:Int -- ρ n:Int) 1 prim + ;" effects
  match schemeOfEffect increment.declared with
  | .error diagnostic => fail s!"surface signature conversion failed: {repr diagnostic}"
  | .ok declared =>
      let checkEnv : Env := {
        literal := defaultLiteralType
        primitive := fun name => if name == "+" then some (scheme [intType, intType] [intType]) else none }
      match check checkEnv declared increment.program increment.declared.span with
      | .ok _ => pure ()
      | .error diagnostic => fail s!"parse-erasure-check integration failed: {repr diagnostic}"

  let invalidRows ← parserWord ": bad (forall ρ; x:Int ρ -- ρ) ;"
  match invalidRows.effect.input with
  | _ :: .row _ rowSpan :: _ =>
      expectFailure "row must be the stack tail" "firth.type.invalid-signature"
        rowSpan.start.offset (schemeOfEffect invalidRows.effect)
  | _ => fail "invalid-row fixture did not preserve the misplaced row"

  let universalIdentity : Scheme := {
    rowVariables := ["ρ"]
    input := .row (.rigid "ρ")
    output := .row (.rigid "ρ") }
  expectFailure "declared row is universal" "firth.type.stack-underflow" 42
    (check env universalIdentity [located 42 .drop, located 43 (.lit (.int 1))] (span 44 45))
  let distinctRows : Scheme := {
    rowVariables := ["ρ", "σ"]
    input := .row (.rigid "ρ")
    output := .row (.rigid "σ") }
  expectFailure "distinct declared rows stay rigid" "firth.type.declared-effect-mismatch" 46
    (check env distinctRows [] (span 46 47))

  let nestedSource := ": nested (forall ρ; ρ -- ρ) [ [ 1 call ] ] drop ;"
  let nestedWord ← parserWord nestedSource
  let nestedProgram ← erased {} nestedWord
  let innerCallSpan := match nestedWord.body with
    | [.quotation [.quotation [_, .atom "call" callSpan] _] _, .atom "drop" _] => callSpan
    | _ => panic! "deep quotation fixture changed"
  expectFailure "deep quotation keeps atom span" "firth.type.expected-quotation"
    innerCallSpan.start.offset (infer env nestedProgram)

  let loop ← declaration ": loop (forall ρ; ρ -- ρ) loop ;"
    { word := fun name => if name == "loop" then some { input := [], output := [] } else none }
  match checkDictionary env [loop] with
  | .ok [{ name := "loop", .. }] => pure ()
  | .ok checked => fail s!"recursive dictionary shape: {repr checked}"
  | .error diagnostic => fail s!"recursive dictionary rejected: {repr diagnostic}"

  let recursiveEffects : EffectEnv := {
    word := fun name => if name == "left" || name == "right" then some { input := [], output := [] }
      else none }
  let left ← declaration ": left (forall ρ; ρ -- ρ) right ;" recursiveEffects
  let right ← declaration ": right (forall ρ; ρ -- ρ) left ;" recursiveEffects
  match checkDictionary env [left, right] with
  | .ok [_, _] => pure ()
  | .ok checked => fail s!"mutual recursion shape: {repr checked}"
  | .error diagnostic => fail s!"mutual recursion rejected: {repr diagnostic}"

  let duplicateFirst := { left with name := "duplicate", span := span 10 11 }
  let duplicateSecond := { right with name := "duplicate", span := span 20 21 }
  expectFailure "duplicate blames later definition" "firth.name.duplicate-word" 20
    (checkDictionary env [duplicateFirst, duplicateSecond])

  let badLoop ← declaration ": loop (forall ρ; ρ -- ρ) 1 loop ;"
    { word := fun name => if name == "loop" then some { input := [], output := [] } else none }
  match badLoop.program with
  | _ :: _ :: _ =>
      expectFailure "recursive declared mismatch" "firth.type.declared-effect-mismatch"
        badLoop.declared.span.start.offset (checkDictionary env [badLoop])
  | _ => fail "recursive mismatch fixture did not erase to two atoms"

  runTypeTreeTests
  IO.println "stack-effect tests passed"

def main : IO Unit := runStackEffectTests
