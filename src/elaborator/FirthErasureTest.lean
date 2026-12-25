import elaborator.Firth.Erasure

open Firth.Elaborator
open Firth.Interpreter

private def fail {α : Type} (message : String) : IO α := throw <| IO.userError message

private def parsed (source : String) : IO WordDefinition :=
  match parse source with
  | .success { declarations := [.word word], .. } => pure word
  | other => fail s!"expected one word, got {repr other}"

private def join (head : String) : List String → String
  | [] => head
  | next :: rest => join (head ++ "," ++ next) rest

mutual
  def atomShape : Atom → String
    | .dup => "dup"
    | .drop => "drop"
    | .swap => "swap"
    | .pick depth => s!"pick{depth}"
    | .roll depth => s!"roll{depth}"
    | .dip => "dip"
    | .prim name => "prim:" ++ name.render
    | .word name => "word:" ++ name
    | .quotation body => "[" ++ programShape body ++ "]"
    | .lit _ => "lit"
    | .quote => "quote"
    | .call => "call"
    | .compose => "compose"
    | .ifThenElse => "if"
    | .push _ => "push"

  def programShape : Program → String
    | .empty => ""
    | .cons head tail => join (atomShape head) (match programShape tail with | "" => [] | text => [text])
end

private def shapes (program : KernelProgram) : List String :=
  program.map (fun item => atomShape item.atom)

private def atomProgram : List Atom → Program
  | [] => .empty
  | atom :: rest => .cons atom (atomProgram rest)

private def arithmetic : EffectEnv :=
  { primitive := fun name => if name == "+" then some { input := [.many, .many], output := [.many] } else none }

private def usageEnv : EffectEnv :=
  { primitive := fun name => if name == "consume" then some { input := [.many], output := [] } else none }

private def wideEnv : EffectEnv :=
  { primitive := fun name => if name == "wide" then
      some { input := [.many, .many, .many, .many, .many, .many], output := [.many] }
    else none }

private def expectShapes (word : WordDefinition) (expected : List String) : IO Unit :=
  match erase arithmetic word.effect word.body with
  | .ok result =>
      let actual := shapes result.program
      if actual != expected then fail s!"kernel mismatch: {repr actual} != {repr expected}" else pure ()
  | .error error => fail s!"unexpected erasure error: {repr error}"

private def expectKernelAtoms (word : WordDefinition) (expected : List Atom) : IO Unit :=
  match erase arithmetic word.effect word.body with
  | .ok result =>
      let actual := result.program.map (·.atom)
      if actual != expected then fail s!"kernel golden mismatch: {repr actual} != {repr expected}"
      else pure ()
  | .error error => fail s!"unexpected golden erasure error: {repr error}"

private def programAtoms : Program → List Atom
  | .empty => []
  | .cons head tail => head :: programAtoms tail

mutual
  /-- Whether the program calls `name` anywhere, quotations included. -/
  partial def callsWord (name : String) : List Atom → Bool
    | [] => false
    | .word called :: rest => called == name || callsWord name rest
    | .quotation body :: rest => callsWord name (programAtoms body) || callsWord name rest
    | _ :: rest => callsWord name rest

  /-- Whether every call of `name` is a tail call: the last atom of its
  sequence, or last inside the quotation that is the false branch of the
  word's final `if` (`branchesThenIf`). -/
  partial def tailCallsOnly (name : String) : List Atom → Bool
    | [] => true
    | [.word _] => true
    | .word called :: rest => called != name && tailCallsOnly name rest
    | .quotation body :: rest =>
        let inner := programAtoms body
        tailCallsOnly name inner &&
          (!callsWord name inner || branchesThenIf rest) &&
          tailCallsOnly name rest
    | _ :: rest => tailCallsOnly name rest

  /-- What follows the quotation makes it the false branch of a final `if`:
  only the `if`. A quotation that is
  dropped, moved below the top or never reaches an `if` is not accepted, and
  neither is a call in the true branch, which this test does not need. -/
  partial def branchesThenIf : List Atom → Bool
    | [.ifThenElse] => true
    | _ => false
end

private def loopEnv : EffectEnv :=
  { primitive := fun name =>
      if name == "+" || name == "-" || name == "=" then some { input := [.many, .many], output := [.many] }
      else none
    word := fun name =>
      if name == "count" || name == "count-kept" then some { input := [.many, .many], output := [.many] }
      else none }

private def expectErrorAt (word : WordDefinition) (expected : ErasureError → Bool) (span : Span) : IO Unit :=
  match erase arithmetic word.effect word.body with
  | .error error =>
      if expected error then
        let actual := match error with
          | .duplicateLocal _ actual | .unboundLocal _ actual | .unsupportedCapture _ actual
          | .missingStackValue actual _ | .linearCopy _ actual .. | .linearUnused _ actual ..
          | .unresolvedEffect _ actual | .effectUnderflow _ actual _ _ | .unsupportedLiteral actual
          | .unsupportedAtom _ actual | .usageMismatch _ actual
          | .untrackedStack _ actual _ | .hiddenLocal _ actual | .branchShape actual _ _ _ _
          | .linearBranch _ actual .. | .missingCondition actual _ => actual
        if actual == span then pure () else fail s!"span mismatch for {repr error}: {repr actual} != {repr span}"
      else fail s!"wrong error: {repr error}"
  | .ok _ => fail "expected erasure failure"

/-- An `if` with an arm for each number below `levels`, each in the false
branch of the one before, and a last arm. The arm `wrong` is `mistake`. -/
private def chain (levels wrong : Nat) (mistake : String) (named : Bool) : String :=
  let arm (index : Nat) := if index == wrong then mistake else if named then "0" else "drop 0"
  let value := if named then "x" else "dup"
  let body := (List.range levels).foldr (init := arm levels) fun index rest =>
    s!"{value} 1 prim < [ {arm index} ] [ {rest} ] if"
  let body := if named then s!"locals \{ x } \{ {body} }" else body
  s!": chain ( x:Int -- r:Int ) {body} ;"

private def comparing : EffectEnv :=
  { primitive := fun name =>
      if name == "+" || name == "<" then some { input := [.many, .many], output := [.many] } else none }

def main : IO Unit := do
  -- The work of a check: each body's operations, times one more than the most
  -- values on its own stack, those that its last operation leaves included.
  for (body, expected) in
      [ ("1 2 3", 3 * 4), ("[ 1 2 3 ] drop", 2 * 2 + 3 * 4), ("1 [ drop 2 ] call", 3 * 3 + 2 * 2),
        ("[ 1 2 ] drop 1 2 3 4", 6 * 5 + 2 * 3) ] do
    let word ← parsed s!": w ( -- ) {body} ;"
    match erase arithmetic word.effect word.body with
    | .ok result =>
        if result.work != expected then fail s!"work of `{body}`: {result.work}, expected {expected}"
    | .error error => fail s!"`{body}` is refused: {repr error}"
  -- Values that a `locals` block puts on the stack count as any others, whether a use
  -- of a local, a last operation, a call or an `if` does it, and locals that nothing
  -- uses count while they are dropped. The numbers are of the operations written in
  -- the comments.
  let many : EffectEnv := { arithmetic with
    word := fun name => if name == "forty" then some { input := [.many], output := List.replicate 40 .many } else none }
  for (effect, body, expected) in
      [ ("--", "1 locals { x } { x 2 3 }", 3 * 4),  -- 1 2 3
        ("--", "1 locals { x } { x x x x }", 5 * 5),  -- 1 dup pick1 pick2 roll3
        ("--", "1 locals { x } { x forty }", 2 * 41),  -- 1 forty
        ("a:Int b:Int c:Int --", "locals { a b c } { }", 3 * 4),  -- drop drop drop
        -- 7 1 [ forty ] dip
        ("--", "7 1 locals { x } { forty x }", 4 * 42 + 41),
        -- 1 2 3 true [ ] [ ] if, with drop drop drop in each branch.
        ("--", "1 2 3 locals { a b c } { true [ ] [ ] if }", 7 * 5 + 2 * (3 * 5)),
        ("--", "true [ 1 2 3 ] [ 4 5 6 ] if", 4 * 4 + 2 * (3 * 4)),
        ("--", "1 locals { x } { true [ x 2 3 ] [ x 5 6 ] if }", 5 * 4 + 2 * (2 * 4)) ] do
    let word ← parsed s!": w ( {effect} ) {body} ;"
    match erase many word.effect word.body with
    | .ok result =>
        if result.work != expected then
          fail s!"work of `{body}`: {result.work}, expected {expected}: {repr (shapes result.program)}"
    | .error error => fail s!"`{body}` is refused: {repr error}"
  -- A body of uses alone is as much work as the same body of numbers, but for the
  -- operations that give it the local.
  let workIn (before item : String) : IO Nat := do
    let word ← parsed s!": w ( -- ) {before} [ [ {" ".intercalate (List.replicate 300 item)} ] drop ] drop {if before.isEmpty then "" else "}"} ;"
    match erase arithmetic word.effect word.body with
    | .ok result => pure result.work
    | .error error => fail s!"a body of 300 times `{item}` is refused: {repr error}"
  let (uses, numbers) := (← workIn "1 locals { x } {" "x", ← workIn "" "1")
  if numbers < 300 * 301 || uses < numbers || uses > numbers + 1000 then
    fail s!"work of 300 uses: {uses}, of 300 numbers: {numbers}"
  -- Refusing a chain of `if`s takes work in proportion to its square at
  -- most: an `if` inside another tells its own error, and the ones around it
  -- do not try again to tell it, which would double the work at each level.
  for levels in [25, 50] do
    for wrong in [0, levels / 2, levels] do
      for named in [true, false] do
        -- One value too many, none where one is wanted, and an operation with
        -- nothing to take.
        let take := if named then "" else "drop "
        for mistake in [take ++ "1 2", take, take ++ "prim +", take ++ "drop 1"] do
          let source := chain levels wrong mistake named
          let word ← parsed source
          if let .ok _ := erase comparing word.effect word.body then fail s!"accepted: {source}"
          let work := erasedBranches comparing word.effect word.body
          if work > levels * levels + 4 * levels then
            fail s!"{work} `if`s erased to refuse a chain of {levels}: {source}"
  let right ← parsed (chain 50 51 "" true)
  if (erase comparing right.effect right.body).toOption.isNone || erasedBranches comparing right.effect right.body != 50 then
    fail "a right chain is not erased once"

  -- Where neither branch uses a local and one is used after the `if`, the
  -- whole `if` runs below the locals, moved out of its way once, and not each
  -- operation of a branch. Where the branches do little, that is no gain.
  for (source, expected) in [
      (": low ( x:Int c:Bool a:Int -- r:Int ) locals { a } { [ 1 prim + 2 prim + ] [ 3 prim + 4 prim + ] if a prim + } ;",
        ["[lit,prim:int.add,lit,prim:int.add]", "[lit,prim:int.add,lit,prim:int.add]", "roll2", "[if]", "dip",
          "prim:int.add"]),
      (": top ( c:Bool a:Int -- r:Int ) locals { a } { [ 1 ] [ 2 ] if a prim + } ;",
        ["swap", "[lit]", "[lit]", "if", "swap", "prim:int.add"])] do
    expectShapes (← parsed source) expected

  -- With no value below its quotations but the locals of the block, an `if`
  -- has no condition.
  let bare ← parsed ": bare ( a:Int b:Int -- r:Int ) locals { a b } { [ a ] [ b ] if } ;"
  match erase { word := comparing.word, primitive := comparing.primitive } bare.effect bare.body with
  | .error (.effectUnderflow "if" _ ..) | .error (.missingCondition _ ["a", "b"]) => pure ()
  | other => fail s!"an `if` with no condition: {repr (other.toOption.map (shapes ·.program))}"
  -- The first two swaps are the canonical bottom-to-top selections. A mutation
  -- that adds the old leading swap or chooses an older copy changes this list.
  let add ← parsed ": add ( a:Int^many b:Int^many -- r:Int^many ) locals { a b } { a b prim + } ;"
  expectShapes add ["swap", "swap", "prim:int.add"]

  let deepFocus ← parsed ": deep-focus ( a:Int^many b:Int^many c:Int^many -- ) locals { a b c } { a } ;"
  expectShapes deepFocus ["roll2", "swap", "drop", "swap", "drop"]
  let focusSpan := match deepFocus.body with
    | [.locals _ [.word _ span] _] => span
    | _ => panic! "focus fixture changed"
  match erase arithmetic deepFocus.effect deepFocus.body with
  | .ok { program := first :: _, .. } =>
      if first.span == focusSpan then pure () else fail "focus roll lost source provenance"
  | .ok _ => fail "focus fixture emitted no kernel"
  | .error error => fail s!"focus provenance failed: {repr error}"

  -- A use copies the local only while later uses remain, one copy at a time;
  -- the last use moves the local itself.
  let repeated ← parsed ": repeated ( a:Int^many -- ) locals { a } { a a a } ;"
  expectShapes repeated ["dup", "pick1", "roll2"]

  -- A later use of a local that is not on top copies it where it sits, so the
  -- value selected before it keeps its place: a b + b + is a + b + b.
  let reuse ← parsed ": reuse ( a:Int^many b:Int^many -- r:Int^many ) locals { a b } { a b prim + b prim + } ;"
  expectShapes reuse ["swap", "pick1", "prim:int.add", "swap", "prim:int.add"]

  -- A quotation may use a local: the value is quoted and composed in.
  let captured ← parsed ": captured ( a:Int^many -- q:Quote^many ) locals { a } { [ a 1 prim + ] } ;"
  -- The quotation is closed over `a`: `a quote [ locals { a } { a 1 prim + } ] compose`.
  expectShapes captured ["quote", "[lit,prim:int.add]", "compose"]

  let quoted ← parsed ": quoted ( a:Int^many -- q:Quote^many ) locals { a } { [ 1 ] } ;"
  expectShapes quoted ["[lit]", "swap", "drop"]

  -- The inner a binds the 1 and shadows the outer a only inside its block; the
  -- unused inner a is dropped, then the outer a is selected and b cleaned up.
  let shadow ← parsed ": shadow ( a:Int^many b:Int^many -- r:Int^many ) locals { a b } { 1 locals { a } { } a } ;"
  expectShapes shadow ["lit", "drop", "swap", "swap", "drop"]

  -- A block's locals are off the stack for its body, so the inner block finds
  -- no value to bind: it must not silently rename the outer b as a.
  let shadowLinear ← parsed ": shadow-linear ( a:Int^many b:Handle^linear -- ) locals { a b } { locals { a } { a } a } ;"
  let shadowLinearSpan := match shadowLinear.body with
    | [.locals _ [.locals (first :: _) _ _, _] _] => first.span
    | _ => panic! "shadow-linear fixture changed"
  expectErrorAt shadowLinear (fun error => match error with
    | .missingStackValue _ _ => true
    | _ => false) shadowLinearSpan

  -- `swap` exchanges the two values below the block's unused local, so it
  -- runs beneath it; it must not exchange the local with the value below.
  let swapUnder ← parsed ": swap-under ( x:Int^many y:Int^many z:Int^many -- p:Int^many q:Int^many ) locals { a } { swap } ;"
  expectShapes swapUnder ["[swap]", "dip", "drop"]

  -- An unused local lying between the values an operation takes is moved to
  -- the top first, and the operation runs beneath it: `1 prim +` adds to x.
  let interleaved ← parsed ": interleaved ( x:Int^many y:Int^many -- r:Int^many s:Int^many ) locals { a } { 1 prim + a } ;"
  expectShapes interleaved ["lit", "swap", "[prim:int.add]", "dip"]

  let inferred ← parsed ": inferred ( -- ) [ 1 2 prim + ] ;"
  match erase arithmetic inferred.effect inferred.body with
  | .ok { program := [quotation], .. } =>
      if quotation.childSpans.length == 3 && quotation.children.length == 3 then pure ()
      else fail "quotation child provenance was lost"
  | .ok result => fail s!"unexpected inferred quotation: {repr result.program}"
  | .error error => fail s!"quotation inference failed: {repr error}"

  -- A string literal is one `Text` literal of its UTF-8 bytes, written out by
  -- hand: `é` is 195 169, and the escapes are 34 92 10 13 9. A character
  -- literal is the `Int` of its code point: `a` is 97 and `é` is 233.
  let textLiteral ← parsed ": text-literal ( -- ) \"h\u00e9\" ;"
  expectKernelAtoms textLiteral [.lit (.text [104, 195, 169])]
  let escapedText ← parsed ": escaped-text ( -- ) \"\\\"\\\\\\n\\r\\t\" ;"
  expectKernelAtoms escapedText [.lit (.text [34, 92, 10, 13, 9])]
  let emptyText ← parsed ": empty-text ( -- ) \"\" ;"
  expectKernelAtoms emptyText [.lit (.text [])]
  let characters ← parsed ": characters ( -- ) 'a' '\u00e9' ;"
  expectKernelAtoms characters [.lit (.int 97), .lit (.int 233)]
  -- Kernel atoms have no EffectEnv entry. Quotation inference must still
  -- consider their input demand, including cumulative and nested demand.
  let quotedIdentity ← parsed ": quoted-identity ( -- ) [ dup drop ] ;"
  expectKernelAtoms quotedIdentity [.quotation (atomProgram [.dup, .drop])]
  let quotedSwap ← parsed ": quoted-swap ( -- ) [ swap ] ;"
  expectKernelAtoms quotedSwap [.quotation (atomProgram [.swap])]
  let quotedDrops ← parsed ": quoted-drops ( -- ) [ drop drop drop ] ;"
  expectKernelAtoms quotedDrops [.quotation (atomProgram [.drop, .drop, .drop])]
  let nestedIdentity ← parsed ": nested-identity ( -- ) [ [ dup drop ] call ] ;"
  expectKernelAtoms nestedIdentity
    [.quotation (atomProgram [.quotation (atomProgram [.dup, .drop]), .call])]
  -- Explicit source dip must lower to the same kernel atom used by locals.
  -- Its higher-order input/output types are checked in StackEffect, as for call.
  let explicitDip ← parsed ": preserve ( a:Int^many -- a:Int^many ) [ ] dip ;"
  expectKernelAtoms explicitDip [.quotation .empty, .dip]

  -- The exact Except.ok shadowing probe: an inner block can't take the outer
  -- `a` from the stack, and resolution must not fall through to it either.
  let exhaustedShadow ← parsed ": exhausted-shadow ( a:Int^many -- ) locals { a } { locals { a } { a } a } ;"
  match erase arithmetic exhaustedShadow.effect exhaustedShadow.body with
  | .error (.missingStackValue _ _) => pure ()
  | .error error => fail s!"wrong exhausted-shadow error: {repr error}"
  | .ok result => fail s!"exhausted shadow incorrectly succeeded: {repr result}"

  -- Quotation inference must widen from the body shape to the six inputs
  -- required by this single primitive.
  let wide ← parsed ": wide ( -- ) [ prim wide ] ;"
  match erase wideEnv wide.effect wide.body with
  | .ok { program := [quotation], .. } =>
      if shapes [quotation] == ["[prim:wide]"] then pure () else fail "wide quotation shape changed"
  | .ok result => fail s!"unexpected wide quotation: {repr result.program}"
  | .error error => fail s!"wide quotation inference failed: {repr error}"

  -- Fixed kernel goldens transcribed from the normative focus, demand, cleanup,
  -- and quotation rules. None of these expected programs is produced by `erase`.
  expectKernelAtoms add [.swap, .swap, .prim (.int .add)]
  expectKernelAtoms deepFocus [.roll 2, .swap, .drop, .swap, .drop]
  expectKernelAtoms repeated [.dup, .pick 1, .roll 2]
  expectKernelAtoms shadow [.lit (.int 1), .drop, .swap, .swap, .drop]
  expectKernelAtoms inferred
    [.quotation (atomProgram [.lit (.int 1), .lit (.int 2), .prim (.int .add)])]

  -- Nested quotations may use a local: it is lifted out innermost first.
  let nested ← parsed ": nested ( a:Int^many -- q:Quote^many ) locals { a } { [ [ a ] ] } ;"
  match erase arithmetic nested.effect nested.body with
  | .ok _ => pure ()
  | .error error => fail s!"nested capture failed: {repr error}"

  -- A locals block inside a quotation may use an outer local: it is bound as
  -- an extra name of the inner block, pushed (and so lifted) just before it.
  let capture ← parsed ": capture ( a:Int^many -- q:Quote^many ) locals { a } { [ 1 locals { b } { a b prim + } ] } ;"
  match erase arithmetic capture.effect capture.body with
  | .ok _ => pure ()
  | .error error => fail s!"outer local in an inner block of a quotation refused: {repr error}"

  let duplicate ← parsed ": duplicate ( a:Int^many -- ) locals { a a } { a } ;"
  let duplicateSpan := match duplicate.body with
    | [.locals [_, second] _ _] => second.span
    | _ => panic! "duplicate fixture changed"
  expectErrorAt duplicate (fun error => match error with
    | .duplicateLocal name _ => name == "a"
    | _ => false) duplicateSpan

  let unbound ← parsed ": unbound ( a:Int^many -- ) locals { a } { missing } ;"
  let unboundSpan := match unbound.body with
    | [.locals _ [.word _ span] _] => span
    | _ => panic! "unbound fixture changed"
  expectErrorAt unbound (fun error => match error with
    | .unboundLocal name _ => name == "missing"
    | _ => false) unboundSpan

  let linearCopy ← parsed ": lin ( h:Handle^linear -- ) locals { h } { h h } ;"
  let (linearCopyFirst, linearCopySpan) := match linearCopy.body with
    | [.locals _ [.word _ first, .word _ span] _] => (first, span)
    | _ => panic! "linear-copy fixture changed"
  expectErrorAt linearCopy (fun error => match error with
    | .linearCopy name _ (some first) _ => name == "h" && first == linearCopyFirst
    | _ => false) linearCopySpan

  -- A linear local used in an inner block and again after it is used twice
  -- (todo.linear-local-reused-across-blocks): the report is at the second
  -- use and names the first. Counting only the rest of the inner block moved
  -- `h` into it and reported the later `h` as never used.
  let across ← parsed ": across ( h:Handle^linear -- ) locals { h } { 1 locals { k } { h } h } ;"
  let (acrossFirst, acrossSecond) := match across.body with
    | [.locals _ [_, .locals _ [.word _ first] _, .word _ second] _] => (first, second)
    | _ => panic! "across fixture changed"
  expectErrorAt across (fun error => match error with
    | .linearCopy name _ (some first) _ => name == "h" && first == acrossFirst
    | _ => false) acrossSecond
  -- A name bound again by an enclosing block is another local: the inner
  -- `h` is the middle block's, and the outer `h` after it is used once.
  let rebound ← parsed ": rebound ( a:Handle^linear b:Handle^linear -- x:Handle^linear y:Handle^linear ) locals { h b } { b locals { h } { 1 locals { k } { h } } h } ;"
  match erase arithmetic rebound.effect rebound.body with
  | .ok _ => pure ()
  | .error error => fail s!"rebound: expected the outer and middle `h` to be two locals: {repr error}"

  -- A word whose effect has no row takes the whole stack
  -- (todo.closed-effect-under-locals). A local still to be used lies below
  -- its inputs, so the local is lifted above them and the call runs under
  -- `dip`: `h` is then not a top-level atom. With a row, `h` takes only its
  -- inputs and is called where it is written.
  let closedEnv : EffectEnv :=
    { word := fun name => if name == "h" then some { input := [.many, .many], output := [.many], closed := true } else none
      primitive := arithmetic.primitive }
  let openEnv : EffectEnv :=
    { word := fun name => if name == "h" then some { input := [.many, .many], output := [.many] } else none
      primitive := arithmetic.primitive }
  let calledAtTop (program : KernelProgram) : Bool := shapes program |>.contains "word:h"
  let calledUnderDip (program : KernelProgram) : Bool :=
    let atoms := shapes program
    (atoms.zip (atoms.drop 1)).any fun (quoted, next) =>
      quoted.startsWith "[" && (quoted.splitOn "word:h").length > 1 && next == "dip"
  for (label, source) in [
      ("closed call with a later local", ": g ( x:Int n:Int -- r:Int s:Int ) locals { x n } { x 1 h n } ;"),
      ("closed call in an inner block", ": g ( x:Int n:Int -- r:Int s:Int ) locals { x n } { x locals { y } { y 1 h } n } ;")] do
    let word ← parsed source
    match erase closedEnv word.effect word.body with
    | .ok result =>
        unless !calledAtTop result.program && calledUnderDip result.program do
          fail s!"{label}: expected `h` to run under `dip` with the local above it: {repr (shapes result.program)}"
    | .error error => fail s!"{label}: unexpected erasure error: {repr error}"
    match erase openEnv word.effect word.body with
    | .ok result =>
        unless calledAtTop result.program do
          fail s!"{label}: a call with a row should run where it is written: {repr (shapes result.program)}"
    | .error error => fail s!"{label}: unexpected erasure error with a row: {repr error}"
  -- With nothing left below its inputs, a closed call is not moved. The
  -- second is the todo's third program, which `n`'s move at its last use
  -- (#213) already made acceptable.
  for source in [": g ( x:Int n:Int -- r:Int ) locals { x n } { x n h } ;",
      ": g ( x:Int n:Int -- r:Int ) locals { x n } { x locals { y } { y n h } } ;"] do
    let word ← parsed source
    match erase closedEnv word.effect word.body with
    | .ok result =>
        unless calledAtTop result.program do
          fail s!"closed call alone: expected `h` where it is written: {source}: {repr (shapes result.program)}"
    | .error error => fail s!"closed call alone: unexpected erasure error: {source}: {repr error}"

  let linearUnused ← parsed ": unused-h ( h:Handle^linear -- ) locals { h } { } ;"
  let linearBindingSpan := match linearUnused.body with
    | [.locals [binding] _ _] => binding.span
    | _ => panic! "linear-unused fixture changed"
  expectErrorAt linearUnused (fun error => match error with
    | .linearUnused name .. => name == "h"
    | _ => false) linearBindingSpan

  let explicitDrop ← parsed ": explicit-drop ( h:Handle^linear -- ) locals { h } { h drop } ;"
  let dropSpan := match explicitDrop.body with
    | [.locals _ [.word _ _, .atom _ span] _] => span
    | _ => panic! "explicit-drop fixture changed"
  expectErrorAt explicitDrop (fun error => match error with
    | .linearUnused name .. => name == "h"
    | _ => false) dropSpan

  let usage ← parsed ": usage ( h:Handle^linear -- ) locals { h } { h prim consume } ;"
  let usageSpan := match usage.body with
    | [.locals _ [.word _ _, .primitive _ span] _] => span
    | _ => panic! "usage fixture changed"
  match erase usageEnv usage.effect usage.body with
  | .error (.usageMismatch name span) =>
      if name == "consume" && span == usageSpan then pure () else fail "usage mismatch span was incorrect"
  | .error error => fail s!"wrong usage error: {repr error}"
  | .ok _ => fail "linear value was accepted by many input"

  let deep ← parsed ": deep ( a:Int^many b:Int^many c:Int^many d:Int^many e:Int^many -- ) locals { a b c d e } { } ;"
  match erase arithmetic deep.effect deep.body with
  | .ok result => if result.warnings.any (fun warning => warning.code == "LOCAL_DEPTH") then pure () else fail "missing LOCAL_DEPTH warning"
  | .error error => fail s!"depth lint unexpectedly failed: {repr error}"

  let nestedDepth ← parsed ": nested-depth ( -- ) [ locals { a b c d e } { a b c d e } ] ;"
  match erase arithmetic nestedDepth.effect nestedDepth.body with
  | .ok result =>
      if result.warnings.any (fun warning => warning.code == "LOCAL_DEPTH") then pure ()
      else fail "missing nested LOCAL_DEPTH warning"
  | .error error => fail s!"nested depth lint unexpectedly failed: {repr error}"

  -- A self-call that ends a `locals` block nested in the word's own block
  -- is the word's last action: the outer locals are moved into the inner
  -- block, not copied and dropped after it (todo.locals-self-call-not-tail).
  -- `count-kept` reads `n` after the inner block, so its call is not last,
  -- and the same check refuses it: the shape the leftover copy gave `count`.
  let count ← parsed ": count ( n:Int^many acc:Int^many -- r:Int^many ) locals { n acc } { n 0 prim = [ acc ] [ n 1 prim - locals { m } { m acc 1 prim + count } ] if } ;"
  match erase loopEnv count.effect count.body with
  | .ok result =>
      let atoms := result.program.map (·.atom)
      unless callsWord "count" atoms && tailCallsOnly "count" atoms do
        fail s!"the self-call ending a nested locals block is not a tail call: {repr (shapes result.program)}"
  | .error error => fail s!"nested-loop erasure failed: {repr error}"
  let kept ← parsed ": count-kept ( n:Int^many acc:Int^many -- r:Int^many ) locals { n acc } { n 0 prim = [ acc ] [ n 1 prim - locals { m } { m acc 1 prim + count-kept } n drop ] if } ;"
  match erase loopEnv kept.effect kept.body with
  | .ok result =>
      if tailCallsOnly "count-kept" (result.program.map (·.atom)) then
        fail s!"a self-call followed by `n drop` was taken as a tail call: {repr (shapes result.program)}"
  | .error error => fail s!"non-tail loop erasure failed: {repr error}"
  -- Both branches of a literal `if` run where they are written
  -- (`dec.if-in-place`), so each expected body below has no `quote` or
  -- `compose`. They are worked out by hand; the comment gives the stack, top
  -- first, that is left once the condition is taken.
  for (source, expected) in [
      -- `b a`. The true branch has no use for `b` and the false one none for
      -- `a`: each drops it and leaves the other.
      (": one ( a:Int b:Int c:Bool -- r:Int ) locals { a b c } { c [ a ] [ b ] if } ;",
        ["[drop]", "[swap,drop]", "if"]),
      -- `b a`, both used again: `a` stays where it is and is copied.
      (": later ( a:Int b:Int c:Bool -- r:Int ) locals { a b c } { c [ a ] [ 0 ] if b prim + a prim + } ;",
        ["[pick1]", "[lit]", "if", "swap", "prim:int.add", "swap", "prim:int.add"]),
      -- `a v`, where `v` is no local. The true branch takes `v` from under
      -- `a`, and `a` is back on top of what it leaves.
      (": under ( v:Int a:Int c:Bool -- r:Int ) locals { a c } { c [ 1 prim + ] [ ] if a prim + } ;",
        ["[lit,swap,[prim:int.add],dip]", "[]", "if", "prim:int.add"]),
      -- `a v` again. The true branch leaves its result under `a` and the
      -- false one the 5 above it, so the false one ends by moving `a` up.
      (": join ( v:Int a:Int c:Bool -- r:Int ) locals { a c } { c [ 1 prim + ] [ drop 5 ] if a prim + } ;",
        ["[lit,swap,[prim:int.add],dip]", "[[drop],dip,lit,swap]", "if", "prim:int.add"]),
      -- A condition written under a local is brought above it.
      (": low ( c:Bool a:Int -- r:Int ) locals { a } { [ a ] [ 0 ] if } ;",
        ["swap", "[]", "[drop,lit]", "if"])] do
    let word ← parsed source
    match erase arithmetic word.effect word.body with
    | .ok result =>
        let found := shapes result.program
        if found != expected then fail s!"{source}: {repr found} != {repr expected}"
    | .error error => fail s!"{source}: {repr error}"

  -- A linear local is used once on every path: in both branches, or in
  -- neither and then after. One used in one branch alone is refused at the
  -- branch without it, naming where the other uses it.
  for source in [": both ( h:Handle^linear c:Bool -- h:Handle^linear ) locals { h c } { c [ h ] [ h ] if } ;",
      ": after ( h:Handle^linear c:Bool -- h:Handle^linear n:Int ) locals { h c } { h c [ 1 ] [ 2 ] if } ;",
      ": inner ( h:Handle^linear c:Bool d:Bool -- h:Handle^linear ) locals { h c d } { c [ d [ h ] [ h ] if ] [ h ] if } ;"] do
    let word ← parsed source
    match erase arithmetic word.effect word.body with
    | .ok _ => pure ()
    | .error error => fail s!"{source}: {repr error}"
  for (source, inTrue) in [
      (": first ( h:Handle^linear c:Bool -- ) locals { h c } { c [ h ] [ ] if } ;", false),
      (": second ( h:Handle^linear c:Bool -- ) locals { h c } { c [ ] [ h ] if } ;", true)] do
    let word ← parsed source
    let (onTrue, onFalse) := match word.body with
      | [.locals _ [_, .quotation _ one, .quotation _ other, _] _] => (one, other)
      | _ => panic! "one-branch fixture changed"
    expectErrorAt word (fun error => match error with
      | .linearBranch name _ onTrue used _ => name == "h" && onTrue == inTrue && used.start.line == 1
      | _ => false) (if inTrue then onTrue else onFalse)
  let twice ← parsed ": twice ( h:Handle^linear c:Bool -- ) locals { h c } { c [ h ] [ h ] if h } ;"
  match erase arithmetic twice.effect twice.body with
  | .error (.linearCopy "h" _ (some _) _) => pure ()
  | other => fail s!"a linear local used in a branch and after the `if`: {repr (other.toOption.map (shapes ·.program))}"

  -- The check ties the call to the branch the `if` runs (cubic on #213): a
  -- quotation holding the call that is dropped before the `if` is not one.
  let dropped : List Atom :=
    [.quotation (atomProgram [.word "count"]), .drop, .quotation .empty, .quotation .empty, .ifThenElse]
  if tailCallsOnly "count" dropped then
    fail "a self-call in a quotation dropped before the `if` was taken as a tail call"

  IO.println "erasure tests passed"

#print axioms Firth.Elaborator.erase_sound_under
#print axioms Firth.Elaborator.erase_sound
