import elaborator.Firth.Pipeline
import agent.Firth.Agent.ElaborateAdapter

/-! Quotation types in stack effects: how they are read, which programs that
use them are refused and with what report, and what a word does and costs when
it runs a quotation it was given. Expected stacks, steps and costs are worked
out by hand in the comments, not taken from a run. -/

open Firth.Elaborator
open Firth.Elaborator.StackEffect
open Firth.Interpreter
open Firth.Agent

private def fail (message : String) : IO α := throw <| IO.userError message

private def expectEq [BEq α] [Repr α] (actual expected : α) (message : String) : IO Unit :=
  if actual == expected then pure ()
  else fail s!"{message}\nactual: {repr actual}\nexpected: {repr expected}"

/-- The configuration `firth check` elaborates with. -/
private def agentConfig : PipelineConfig :=
  { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }

/-! ## Reading -/

/-- A type with the row each quotation type runs on, written or filled in. -/
private partial def rows : TypeTree → String
  | .quotation input output _ =>
      let side (items : List TypeItem) := " ".intercalate (items.map fun
        | .row name _ written => if written then name else s!"({name})"
        | .value name type usage _ =>
            s!"{name}:{rows type}{if usage == .linear then "^linear" else ""}")
      s!"[{side input} -- {side output}]"
  | .app head _ args _ => s!"{head}({" ".intercalate (args.map rows)})"
  | .name written _ => written

private def expectTypes (effect : String) (expected implicit : List String) : IO Unit := do
  match parse s!": f {effect} ;" with
  | .success { declarations := [.word word], .. } =>
      expectEq ((word.effect.input ++ word.effect.output).filterMap fun
        | .value _ type _ => some (rows type.tree)
        | .row _ _ => none) expected s!"types of {effect}"
      expectEq word.effect.implicitRows implicit s!"rows added to {effect}"
  | result => fail s!"{effect} was not read: {repr result}"

private def runReadingTests : IO Unit := do
  -- An input with no row takes the word's row; an output takes a row of its
  -- own, one for each, bound at the word (`dec.quotation-parameter-rows`).
  expectTypes "(forall ρ; ρ f:[ x:Int -- y:Int ] -- ρ g:[ x:Int -- y:Int ] h:[ x:Bool -- y:Int ])"
    ["[(ρ) x:Int -- (ρ) y:Int]", "[(ρ1) x:Int -- (ρ1) y:Int]", "[(ρ2) x:Bool -- (ρ2) y:Int]"]
    ["ρ1", "ρ2"]
  -- The row added is not one the word already binds.
  expectTypes "(forall ρ1; ρ1 -- ρ1 g:[ x:Int -- y:Int ])" ["[(ρ2) x:Int -- (ρ2) y:Int]"] ["ρ2"]
  -- A row written out is kept, in an output too.
  expectTypes "(forall ρ; ρ -- ρ g:[ ρ x:Int -- ρ y:Int ])" ["[ρ x:Int -- ρ y:Int]"] []
  -- One inside another runs on the row of the one around it.
  expectTypes "(forall ρ; ρ -- ρ g:[ k:[ x:Int -- y:Int ] -- y:Int ])"
    ["[(ρ1) k:[(ρ1) x:Int -- (ρ1) y:Int] -- (ρ1) y:Int]"] ["ρ1"]
  -- In a word with no row an input runs on the empty stack.
  expectTypes "(f:[ x:Int -- y:Int ] -- r:Int)" ["[x:Int -- y:Int]", "Int"] []
  -- Usages of the quotation's items and of the quotation, and a type that
  -- needs parentheses inside the brackets.
  expectTypes "(forall ρ; ρ f:[ x:Seq (Seq Int) w:World^linear -- w:World^linear ]^linear -- ρ)"
    ["[(ρ) x:Seq(Seq(Int)) w:World^linear -- (ρ) w:World^linear]"] []
  match parse ": f (forall ρ; ρ f:[ x:Int -- ]^linear g:[ x:Int -- ] -- ρ) ;" with
  | .success { declarations := [.word word], .. } =>
      expectEq (word.effect.input.filterMap fun
        | .value _ type _ => some type.usage
        | .row _ _ => none) [.linear, .many] "the usage after the brackets is the quotation's"
  | result => fail s!"usages were not read: {repr result}"
  -- Every refusal, with the bytes it points at. `ρ` is two bytes.
  for (source, code, start, stop) in
      [ (": f ( f:[ x:Int -- y:Int -- ) ;", "firth.syntax.unterminated-quotation-type", 8, 9),
        (": f ( f:[ x:Int ] -- ) ;", "firth.syntax.unterminated-quotation-type", 8, 9),
        (": f ( f:[ r:Int{ p } -- ] -- ) ;", "firth.syntax.refinement-in-quotation-type", 15, 16),
        (": f ( f:[ ρ x:Int -- ρ ] -- ) ;", "firth.syntax.unbound-row", 10, 12),
        (": f (forall ρ; ρ f:[ x:Int ρ -- ρ ] -- ρ) ;", "firth.syntax.misplaced-quotation-row", 29, 31),
        (": f (forall ρ; ρ f:[ ρ x:Int -- ] -- ρ) ;", "firth.syntax.one-sided-quotation-row", 21, 36),
        (": f (forall ρ; ρ f:[ x:Int -- ρ ] -- ρ) ;", "firth.syntax.one-sided-quotation-row", 21, 36),
        (": f (forall ρ ρ2; ρ f:[ x:Int -- ] -- ρ2) ;", "firth.syntax.ambiguous-quotation-row", 25, 37),
        (": f ( [ x:Int -- ] -- ) ;", "firth.syntax.unnamed-stack-item", 6, 18) ] do
    match parse source with
    | .failure (error :: _) =>
        expectEq (error.code, error.primary.start.offset, error.primary.stop.offset)
          (code, start, stop) s!"refusal of {source}"
    | result => fail s!"{source} was not refused: {repr result}"

/-! ## Refusals -/

private def prelude : String :=
  ": each (forall ρ; ρ xs:Seq Int f:[ x:Int -- ] -- ρ) locals { xs f } { xs 0 prim seq-int.at f call } ;\n" ++
  ": apply (forall ρ; ρ x:Int f:[ x:Int -- y:Int ] -- ρ y:Int) call ;\n" ++
  ": once (forall ρ; ρ x:Int f:[ x:Int -- y:Int ]^linear -- ρ y:Int) call ;\n"

/-- The first report's code, and the parameter and reason it names. -/
private def refusal (source : String) : IO (String × Option String × List String) :=
  match elaborateWith agentConfig (prelude ++ source) with
  | .failure (.stackEffect diagnostic :: _) =>
      pure (diagnostic.code, diagnostic.callback.bind (·.parameter), diagnostic.linearQuotations)
  | .failure (.erasure _ (.linearCopy name ..) :: _) => pure ("erasure copy", some name, [])
  | .failure (.erasure _ (.linearUnused name ..) :: _) => pure ("erasure unused", some name, [])
  | .failure (.erasure _ (.untrackedStack name _ _) :: _) => pure ("erasure untracked", some name, [])
  | result => fail s!"unexpected result for {source}: {repr result}"

private def runRefusalTests : IO Unit := do
  for (source, expected) in
      -- The wrong number of values taken, or left.
      [ (": a (forall ρ; ρ a:Int b:Int -- ρ r:Int) [ prim + ] apply ;",
          ("firth.type.callback-mismatch", some "f", [])),
        (": a (forall ρ; ρ xs:Seq Int -- ρ) [ ] each ;",
          ("firth.type.callback-mismatch", some "f", [])),
        -- The right number, another type.
        (": a (forall ρ; ρ x:Int -- ρ r:Int) [ 0 prim < ] apply ;",
          ("firth.type.callback-mismatch", some "f", [])),
        -- The value below the word's inputs replaced by one of another type.
        (": a (forall ρ; ρ b:Bool xs:Seq Int -- ρ r:Int) [ drop drop 1 ] each ;",
          ("firth.type.callback-changes-stack", some "f", [])),
        -- A quotation that captured a linear value, where one that may be
        -- used many times is declared. (The reverse is accepted:
        -- `FirthGenericTest`.)
        (": a (forall ρ; ρ g:[ x:Int -- y:Int ]^linear -- ρ r:Int) locals { g } { 1 [ g call ] apply } ;",
          ("firth.linearity.callback-captures-linear", some "f", ["g"])),
        -- The word's own linear quotation, given for such an input.
        (": a (forall ρ; ρ x:Int g:[ x:Int -- y:Int ]^linear -- ρ r:Int) apply ;",
          ("firth.linearity.callback-captures-linear", some "f", ["g"])),
        (": a (forall ρ; ρ x:Int g:[ x:Int -- y:Int ]^linear -- ρ r:Int) locals { x g } { x g apply } ;",
          ("firth.linearity.callback-captures-linear", some "f", ["g"])),
        -- A linear quotation used twice, or not at all, as a local.
        (": a (forall ρ; ρ g:[ x:Int -- y:Int ]^linear -- ρ r:Int) locals { g } { 1 g call g call } ;",
          ("erasure copy", some "g", [])),
        (": a (forall ρ; ρ g:[ x:Int -- y:Int ]^linear -- ρ r:Int) locals { g } { 1 } ;",
          ("erasure unused", some "g", [])),
        -- And on the stack: copied, dropped, and left by one branch.
        (": a (forall ρ; ρ g:[ x:Int -- y:Int ]^linear -- ρ r:Int) dup 1 swap call swap 2 swap call prim + ;",
          ("erasure copy", some "g", [])),
        (": a (forall ρ; ρ g:[ x:Int -- y:Int ]^linear -- ρ r:Int) drop 1 ;",
          ("erasure unused", some "g", [])),
        (": a (forall ρ; ρ g:[ x:Int -- y:Int ]^linear b:Bool -- ρ r:Int) [ 1 swap call ] [ 2 ] if ;",
          ("firth.type.branch-mismatch", none, ["g"])),
        -- An output that runs a quotation the word was given, with no row.
        (": a (forall ρ; ρ f:[ x:Int -- y:Int ] g:[ x:Int -- y:Int ] -- ρ h:[ x:Int -- y:Int ]) compose ;",
          ("firth.type.declared-effect-mismatch", none, [])),
        -- Two callbacks: the report names the one that does not fit.
        (": two (forall ρ; ρ x:Int first:[ x:Int -- y:Int ] second:[ x:Int -- b:Bool ] -- ρ) drop drop drop ;\n" ++
          ": a (forall ρ; ρ x:Int -- ρ) [ 0 prim < ] [ 0 prim < ] two ;",
          ("firth.type.callback-mismatch", some "first", [])),
        (": two (forall ρ; ρ x:Int first:[ x:Int -- y:Int ] second:[ x:Int -- b:Bool ] -- ρ) drop drop drop ;\n" ++
          ": a (forall ρ; ρ x:Int -- ρ) [ 1 prim + ] [ 1 prim + ] two ;",
          ("firth.type.callback-mismatch", some "second", [])),
        -- One that needs a `Bool` below its input, and leaves it there.
        (": same (forall ρ1; ρ1 b:Bool g:[ ρ1 b:Bool x:Int -- ρ1 b:Bool y:Int ] -- ρ1 g:[ ρ1 b:Bool x:Int -- ρ1 b:Bool y:Int ]) swap drop ;\n" ++
          ": a (forall ρ; ρ -- ρ r:Int) true [ 1 prim + ] same 5 swap apply ;",
          ("firth.type.callback-mismatch", some "f", [])),
        -- Branches that leave quotations of different effects.
        (": a (forall ρ; ρ x:Int b:Bool -- ρ r:Int) locals { x b } { 1 b [ [ 2 ] ] [ [ dup ] ] if call prim + x prim + } ;",
          ("erasure untracked", some "x", [])),
        -- One of them was on the stack below the `if` and passes through.
        (": a (forall ρ; ρ x:Int g:[ x:Int -- y:Int ] c:Bool -- ρ r:Int) locals { x g c } { [ 5 ] c [ 1 g call drop ] [ drop [ drop ] ] if call x prim + } ;",
          ("erasure untracked", some "x", [])),
        -- They differ only in the quotation that the ones left leave.
        (": a (forall ρ; ρ x:Int c:Bool f:[ x:Int -- y:Int ] -- ρ r:Int) locals { x c f } { 7 x c [ [ f ] ] [ [ [ drop ] ] ] if call call prim - x prim + } ;",
          ("erasure untracked", some "x", [])) ] do
    expectEq (← refusal source) expected s!"refusal of {source}"
  -- The same `if`, with the linear quotation used once in each branch.
  match elaborateWith agentConfig ": a (forall ρ; ρ g:[ x:Int -- y:Int ]^linear b:Bool -- ρ y:Int) [ 1 swap call ] [ 2 swap call ] if ;" with
  | .success _ => pure ()
  | result => fail s!"a linear quotation used once on each path was refused: {repr result}"

/-! ## Running -/

/-- The kernel's primitives under their surface names, as elaboration gives
them. -/
private def surfaceGamma : Gamma :=
  { defaultGamma with primitive := fun name => (kernelPrimitive name).bind defaultGamma.primitive }

private def int (value : Int) : Value := .literal (.int value)

/-- Adds 1 to an `Int`: two steps, each of cost 1. -/
private def increment : Value :=
  .quotation (.cons (.lit (.int 1)) (.cons (.prim "+") .empty)) .many

/-- Runs the body of the word `f` in `source` on `stack`, given bottom first.
Returns the final stack bottom first, the steps and the cost. -/
private def runWord (source : String) (stack : List Value) : IO (List Value × Nat × Nat) := do
  match elaborateWith agentConfig source with
  | .success program =>
      let entries := program.words.map fun word =>
        (word.name, ({ type := { rowVariables := ["ρ"], input := .row "ρ", output := .row "ρ" }
                       body := toProgram word.program } : WordEntry))
      match program.words.find? (·.name == "f") with
      | some word =>
          match run surfaceGamma (entries.lookup ·) defaultCosts 10000
              { stack := stack.reverse, program := toProgram word.program } with
          | .terminal final steps cost => pure (final.stack.reverse, steps, cost)
          | result => fail s!"{source} did not finish: {repr result}"
      | none => fail s!"no word f in {source}"
  | .failure diagnostics => fail s!"{source} was refused: {repr diagnostics}"

/-- `4k + r` steps and `3k + r` cost for the moves around one call, where `k`
values are moved and `r` results are put back
(`examples/programs/README.md`, `anchoredProgram_default_cost`). -/
private def runCostTests : IO Unit := do
  -- Nothing to move: `call`, then the two steps of `increment`.
  expectEq (← runWord ": f (forall ρ; ρ x:Int f:[ x:Int -- y:Int ] -- ρ y:Int) call ;"
      [int 9, int 5, increment]) ([int 9, int 6], 3, 3) "a call with nothing to move"
  -- One working value `a` below the input. 3 + 4*1 + 1, 3 + 3*1 + 1.
  expectEq (← runWord ": f (forall ρ; ρ a:Int x:Int f:[ x:Int -- y:Int ] -- ρ a:Int y:Int) call ;"
      [int 9, int 7, int 5, increment]) ([int 9, int 7, int 6], 8, 7) "one value moved"
  -- Three working values. 3 + 4*3 + 1, 3 + 3*3 + 1.
  expectEq (← runWord ": f (forall ρ; ρ a:Int b:Int c:Int x:Int f:[ x:Int -- y:Int ] -- ρ a:Int b:Int c:Int y:Int) call ;"
      [int 9, int 1, int 2, int 3, int 5, increment])
    ([int 9, int 1, int 2, int 3, int 6], 16, 13) "three values moved"
  -- One local, used after the call. `x` and then `f` are brought to the top
  -- (2); the call and its body take 3; moving `a` takes 4, cost 3, and it is
  -- on top already when it is used, so nothing is put back.
  expectEq (← runWord ": f (forall ρ; ρ x:Int f:[ x:Int -- y:Int ] a:Int -- ρ y:Int a:Int) locals { x f a } { x f call a } ;"
      [int 9, int 5, increment, int 1]) ([int 9, int 6, int 1], 9, 8) "one local moved"
  -- Three locals. 2 to bring `x` and `f` up, 3 for the call and its body,
  -- 4*3 (cost 3*3) for the moves, and 3 to bring `a`, `b` and `c` up again,
  -- each from under the two others.
  expectEq (← runWord ": f (forall ρ; ρ x:Int f:[ x:Int -- y:Int ] a:Int b:Int c:Int -- ρ y:Int a:Int b:Int c:Int) locals { x f a b c } { x f call a b c } ;"
      [int 9, int 5, increment, int 1, int 2, int 3])
    ([int 9, int 6, int 1, int 2, int 3], 20, 17) "three locals moved"

/-- Each way of running a quotation with values in its way leaves the right
values: calls, `dip`, `if`, `compose`, inside another quotation, and through
other words. -/
private def runResultTests : IO Unit := do
  let stack := [int 100, int 10, int 3, increment]
  let effect := "(forall ρ; ρ a:Int x:Int f:[ x:Int -- y:Int ] -- ρ r:Int)"
  for (body, expected) in
      -- 3 + 1 = 4 and 10 + 1 = 11; 4 - 11.
      [ ("locals { a x f } { x f call a f call prim - }", -7),
        -- 7 stays below: 7 - ((3 + 1) + 1) = 2, then 2 * 10.
        ("locals { a x f } { 7 x f call f call prim - a prim * }", 20),
        -- `f` under `dip`: 3 + 1 = 4 below 10; 4 - 10.
        ("locals { a x f } { x a f dip prim - }", -6),
        -- The branch taken: 20 - (10 + 1) = 9.
        ("locals { a x f } { 20 x 5 prim < [ a f call ] [ x f call ] if prim - }", 9),
        -- 5 and 6 are left by the first quotation and `f` takes the 6:
        -- 5 - 7 = -2, then -2 + 10.
        ("locals { a x f } { [ 5 6 ] f compose call prim - a prim + }", 8),
        -- `f` leaves 4 and the second quotation takes the 10 below it too:
        -- 10 - 4 = 6, then 6 * 3.
        ("locals { a x f } { a x f [ prim - ] compose call x prim * }", 18),
        -- Inside another quotation, with 2 below: 2 - (10 + 1) = -9, + 3.
        ("locals { a x f } { 2 [ a f call ] call prim - x prim + }", -6),
        -- A quotation that runs `f` and uses a local, given to a word that
        -- has its own value in the way: 50 - ((3 + 1) * 10) = 10.
        ("locals { a x f } { x [ f call a prim * ] below }", 10),
        -- `f` composed with itself by a word, and the result run with a
        -- value below it: 10 - (3 + 1 + 1) = 5.
        ("locals { a x f } { a x f f then call prim - }", 5),
        -- A returned quotation runs on any stack: 10 - (3 + 40) = -33.
        ("locals { a x f } { a x 40 adder call prim - }", -33) ] do
    let source := s!": f {effect} {body} ;\n" ++
      ": below (forall ρ; ρ x:Int f:[ x:Int -- y:Int ] -- ρ r:Int) locals { x f } { 50 x f call prim - } ;\n" ++
      ": then (forall ρ; ρ f:[ x:Int -- y:Int ] g:[ x:Int -- y:Int ] -- ρ h:[ ρ x:Int -- ρ y:Int ]) compose ;\n" ++
      ": adder (forall ρ; ρ n:Int -- ρ f:[ x:Int -- y:Int ]) locals { n } { [ n prim + ] } ;"
    expectEq (← runWord source stack).1 [int 100, int expected] s!"result of {body}"

/-- Quotations that take fewer or more values than another one they meet, or
than the word they are given to declares, each run where the caller's stack
is. -/
private def runReachTests : IO Unit := do
  let prelude :=
    ": apply (forall ρ; ρ x:Int f:[ x:Int -- y:Int ] -- ρ y:Int) call ;\n" ++
    ": both (forall ρ; ρ x:Int f:[ x:Int -- y:Int ] g:[ x:Int -- y:Int ] -- ρ y:Int z:Int) locals { x f g } { x f call x g call } ;\n" ++
    ": when (forall ρ; ρ x:Int p:[ x:Int -- b:Bool ] act:[ x:Int -- ] -- ρ) locals { x p act } { x p call [ x act call ] [ ] if } ;\n"
  let f := "f:[ x:Int -- y:Int ]"
  for (effect, body, stack, expected) in
      -- Branches of different reach: one takes no value and runs `f`, the
      -- other takes the 5 under the condition. 3 + 1 above the 5, or a copy.
      [ (s!"ρ a:Int {f} c:Bool -- ρ r:Int s:Int", "locals { a f c } { a c [ 3 f call ] [ dup ] if }",
          [int 9, int 5, increment, .literal (.bool true)], [int 9, int 5, int 4]),
        (s!"ρ a:Int {f} c:Bool -- ρ r:Int s:Int", "locals { a f c } { a c [ 3 f call ] [ dup ] if }",
          [int 9, int 5, increment, .literal (.bool false)], [int 9, int 5, int 5]),
        -- The same two the other way round.
        (s!"ρ a:Int {f} c:Bool -- ρ r:Int s:Int", "locals { a f c } { a c [ dup ] [ 3 f call ] if }",
          [int 9, int 5, increment, .literal (.bool false)], [int 9, int 5, int 4]),
        -- One takes two values, and the one that runs `f` takes one of them:
        -- 7 and 5 + 1, or 7 - 5 and 1.
        (s!"ρ a:Int {f} c:Bool -- ρ r:Int s:Int", "locals { a f c } { 7 a c [ f call ] [ prim - 1 ] if }",
          [int 9, int 5, increment, .literal (.bool true)], [int 9, int 7, int 6]),
        (s!"ρ a:Int {f} c:Bool -- ρ r:Int s:Int", "locals { a f c } { 7 a c [ f call ] [ prim - 1 ] if }",
          [int 9, int 5, increment, .literal (.bool false)], [int 9, int 2, int 1]),
        -- A quotation given to a word that declares a value it does not take:
        -- 2 + 1 is computed and dropped, and the 5 is left as it was.
        (s!"ρ a:Int {f} -- ρ r:Int", "locals { a f } { a [ 2 f call drop ] apply }",
          [int 9, int 5, increment], [int 9, int 5]),
        -- One that takes more than declared: the 7 becomes 8 and the 3 is
        -- returned, with nothing, or an unused local, lying between.
        ("ρ -- ρ r:Int s:Int u:Int", "7 1 locals { a } { 3 [ swap 1 prim + swap ] apply a }",
          [int 9], [int 9, int 8, int 3, int 1]),
        ("ρ -- ρ r:Int s:Int u:Int", "7 1 locals { a } { [ 3 [ swap 1 prim + swap ] apply ] call a }",
          [int 9], [int 9, int 8, int 3, int 1]),
        -- Two given together. The one that takes the 7 too makes it 8; `f`
        -- takes only the 2 and leaves 3.
        (s!"ρ {f} -- ρ k:Int r:Int s:Int", "locals { f } { 7 2 f [ swap 1 prim + swap ] both }",
          [int 9, increment], [int 9, int 8, int 3, int 2]),
        (s!"ρ {f} -- ρ k:Int r:Int s:Int", "locals { f } { 7 2 [ swap 1 prim + swap ] f both }",
          [int 9, increment], [int 9, int 8, int 2, int 3]),
        -- `[ drop 1 prim + ]` counts in the 0 below the value it is given,
        -- when `p` holds of it: 5 < 6, and not 7 < 6.
        ("ρ x:Int p:[ x:Int -- b:Bool ] -- ρ r:Int", "locals { x p } { 0 x p [ drop 1 prim + ] when }",
          [int 9, int 5, .quotation (.cons (.lit (.int 6)) (.cons (.prim "<") .empty)) .many], [int 9, int 1]),
        ("ρ x:Int p:[ x:Int -- b:Bool ] -- ρ r:Int", "locals { x p } { 0 x p [ drop 1 prim + ] when }",
          [int 9, int 7, .quotation (.cons (.lit (.int 6)) (.cons (.prim "<") .empty)) .many], [int 9, int 0]) ] do
    let source := s!"{prelude}: f (forall ρ; {effect}) {body} ;"
    expectEq (← runWord source stack).1 expected s!"result of {body}"

/-- Quotations that another quotation leaves are run like any other. -/
private def runLeftTests : IO Unit := do
  let prelude :=
    ": with (forall ρ; ρ x:Int r:[ x:Int -- q:[ x:Int -- y:Int ] ] -- ρ y:Int) locals { x r } { x 6 r call call } ;\n" ++
    ": hof (forall ρ; ρ x:Int f:[ x:Int -- y:Int ] k:[ x:Int g:[ x:Int -- y:Int ] -- y:Int ] -- ρ r:Int) call ;\n" ++
    ": mk (forall ρ; ρ f:[ x:Int -- y:Int ] -- ρ h:[ ρ x:Int -- ρ y:Int ]) ;\n" ++
    ": adder2 (forall ρ; ρ n:Int -- ρ h:[ x:Int -- g:[ y:Int -- z:Int ] ]) locals { n } { [ locals { x } { [ x prim + n prim + ] } ] } ;\n"
  let double : Value := .quotation (.cons (.lit (.int 2)) (.cons (.prim "*") .empty)) .many
  let makes : Value := .quotation (.cons (.quotation (.cons (.lit (.int 1)) (.cons (.prim "+") .empty))) .empty) .many
  let one := "ρ x:Int f:[ x:Int -- y:Int ] -- ρ y:Int"
  let maker := "ρ f:[ -- g:[ x:Int -- y:Int ] ] -- ρ r:Int"
  let linear := "ρ f:[ -- g:[ x:Int -- y:Int ]^linear ] -- ρ r:Int"
  let passed := "ρ x:Int g:[ x:Int -- y:Int ] c:Bool -- ρ r:Int"
  let choice := "ρ x:Int c:Bool f:[ x:Int -- y:Int ] g:[ x:Int -- y:Int ] -- ρ r:Int"
  for (effect, body, stack, expected) in
      -- A closure over `f`, made by a quotation given to `with`:
      -- (5 + 6) * 2 = 22, then + 5.
      [ (one, "locals { x f } { x [ locals { n } { [ n prim + f call ] } ] with x prim + }",
          [int 9, int 5, double], [int 9, int 27]),
        -- `f` itself, returned: 7 - 5 * 2.
        (one, "locals { x f } { 7 x [ drop f ] with prim - }", [int 9, int 5, double], [int 9, int (-3)]),
        -- One that a parameter returns, as a local and on the stack:
        -- 7 + (1 + 1).
        (maker, "locals { f } { f call locals { g } { 7 1 g call prim + } }", [int 9, makes], [int 9, int 9]),
        (maker, "locals { f } { 7 f call 1 swap call prim + }", [int 9, makes], [int 9, int 9]),
        -- Chosen by an `if`: 7 - (5 + 1) and 7 - 5 * 2.
        (choice, "locals { x c f g } { 7 x c [ f ] [ g ] if call prim - }",
          [int 9, int 5, .literal (.bool false), double, increment], [int 9, int 1]),
        (choice, "locals { x c f g } { 7 x c [ f ] [ g ] if call prim - }",
          [int 9, int 5, .literal (.bool true), double, increment], [int 9, int (-3)]),
        -- As a local, with another used after it: 5 * 2 + 5.
        (choice, "locals { x c f g } { c [ f ] [ g ] if locals { h } { x h call x prim + } }",
          [int 9, int 5, .literal (.bool true), double, increment], [int 9, int 15]),
        -- One branch leaves a quotation written there: 7 - (5 - 1).
        (choice, "locals { x c f g } { 7 x c [ f ] [ [ 1 prim - ] ] if call prim - }",
          [int 9, int 5, .literal (.bool false), double, increment], [int 9, int 3]),
        -- One on the stack below the `if` passes through the branch that runs
        -- `g` and is replaced in the other: 5 + 7 and 6 + 7.
        (passed, "locals { x g c } { [ 5 ] c [ 1 g call drop ] [ drop [ 6 ] ] if call x prim + }",
          [int 9, int 7, double, .literal (.bool true)], [int 9, int 12]),
        (passed, "locals { x g c } { [ 5 ] c [ 1 g call drop ] [ drop [ 6 ] ] if call x prim + }",
          [int 9, int 7, double, .literal (.bool false)], [int 9, int 13]),
        -- Two of different effects, and one below what the branch leaves:
        -- 5 - (3 + 1) + 7 and 5 - (4 + 2) + 7.
        (passed, "locals { x g c } { 5 [ 1 prim + ] [ 3 ] c [ 1 g call drop ] [ drop drop [ 2 prim + ] [ 4 ] ] if call swap call prim - x prim + }",
          [int 9, int 7, double, .literal (.bool true)], [int 9, int 8]),
        (passed, "locals { x g c } { 5 [ 1 prim + ] [ 3 ] c [ 1 g call drop ] [ drop drop [ 2 prim + ] [ 4 ] ] if call swap call prim - x prim + }",
          [int 9, int 7, double, .literal (.bool false)], [int 9, int 6]),
        (passed, "locals { x g c } { 5 [ 1 prim + ] c [ 1 g call drop [ 3 ] ] [ drop [ 2 prim + ] [ 4 ] ] if call swap call prim - x prim + }",
          [int 9, int 7, double, .literal (.bool true)], [int 9, int 8]),
        (passed, "locals { x g c } { 5 [ 1 prim + ] c [ 1 g call drop [ 3 ] ] [ drop [ 2 prim + ] [ 4 ] ] if call swap call prim - x prim + }",
          [int 9, int 7, double, .literal (.bool false)], [int 9, int 6]),
        -- One below a value that branch does take.
        (passed, "locals { x g c } { [ 5 ] 4 c [ drop 1 g call drop ] [ drop drop [ 6 ] ] if call x prim + }",
          [int 9, int 7, double, .literal (.bool true)], [int 9, int 12]),
        (passed, "locals { x g c } { [ 5 ] 4 c [ drop 1 g call drop ] [ drop drop [ 6 ] ] if call x prim + }",
          [int 9, int 7, double, .literal (.bool false)], [int 9, int 13]),
        -- A quotation that leaves one, chosen by an `if`, where only the inner
        -- one says which stack it runs on: 7 - 5 * 2 and 7 - (5 + 1).
        (passed, "locals { x g c } { 7 x c [ [ g ] ] [ [ [ 1 prim + ] ] ] if call call prim - }",
          [int 9, int 5, double, .literal (.bool true)], [int 9, int (-3)]),
        (passed, "locals { x g c } { 7 x c [ [ g ] ] [ [ [ 1 prim + ] ] ] if call call prim - }",
          [int 9, int 5, double, .literal (.bool false)], [int 9, int 1]),
        -- One level more, and a local used after: 7 - 5 * 2 + 5 and
        -- 7 - (5 + 1) + 5.
        (passed, "locals { x g c } { 7 x c [ [ [ g ] ] ] [ [ [ [ 1 prim + ] ] ] ] if call call call prim - x prim + }",
          [int 9, int 5, double, .literal (.bool true)], [int 9, int 2]),
        (passed, "locals { x g c } { 7 x c [ [ [ g ] ] ] [ [ [ [ 1 prim + ] ] ] ] if call call call prim - x prim + }",
          [int 9, int 5, double, .literal (.bool false)], [int 9, int 6]),
        -- Two left, of different effects: 5 - (7 * 2 + 1) and 5 - (7 + 1 + 2).
        (passed, "locals { x g c } { x 7 c [ [ [ 1 prim + ] g ] ] [ [ [ 2 prim + ] [ 1 prim + ] ] ] if call swap locals { q } { call q call prim - } }",
          [int 9, int 5, double, .literal (.bool true)], [int 9, int (-10)]),
        (passed, "locals { x g c } { x 7 c [ [ [ 1 prim + ] g ] ] [ [ [ 2 prim + ] [ 1 prim + ] ] ] if call swap locals { q } { call q call prim - } }",
          [int 9, int 5, double, .literal (.bool false)], [int 9, int (-5)]),
        -- Given to a word with a quotation that runs what it is given:
        -- 7 - 5 * 2.
        (one, "locals { x f } { 7 x f [ call ] hof prim - }", [int 9, int 5, double], [int 9, int (-3)]),
        -- Returned at the row of a quotation's body: 5 - (7 - (3 + 1)).
        ("ρ x:Int -- ρ r:Int", "7 [ [ 1 prim + ] mk ] call 3 swap call prim - prim -", [int 9, int 5], [int 9, int 2]),
        -- What `compose` makes leaves what the second leaves, and what the
        -- first leaves below what the second takes: 7 - 5 * 2.
        (one, "locals { x f } { 7 x [ f 1 ] [ drop ] compose call call prim - }", [int 9, int 5, double], [int 9, int (-3)]),
        -- One left that names the value it does not use, and leaves it.
        (one, "locals { x f } { x [ drop [ locals { y } { x f call drop y } ] ] with }", [int 9, int 5, double], [int 9, int 5]),
        -- One returned that takes a value more than its type says: it raises
        -- the 5 below its input to 6, with a local above both. 6 - (3 + 7).
        ("ρ x:Int -- ρ r:Int", "locals { x } { 5 [ swap 1 prim + swap ] mk locals { q } { x drop 3 q call x prim + prim - } }",
          [int 9, int 7], [int 9, int (-4)]),
        -- A linear one that a parameter returns, used once: as a local, after
        -- an `if`, and captured. 1 + 1, 5 + (1 + 1) and (3 + 1) + 1.
        (linear, "locals { f } { f call locals { q } { 1 q call } }", [int 9, makes], [int 9, int 2]),
        (linear, "locals { f } { true [ f call ] [ f call ] if locals { q } { 5 1 q call prim + } }",
          [int 9, makes], [int 9, int 7]),
        (linear, "locals { f } { f call locals { q } { 3 [ 1 prim + q call ] } call }", [int 9, makes], [int 9, int 5]),
        -- A returned quotation that returns one: 100 - (10 + 7 + 3).
        ("ρ x:Int -- ρ r:Int", "7 3 adder2 call 10 swap call prim -", [int 9, int 100], [int 9, int 80]) ] do
    let source := s!"{prelude}: f (forall ρ; {effect}) {body} ;"
    expectEq (← runWord source stack).1 expected s!"result of {body}"

/-- The programs that the hint for a quotation taking too few values gives
when it is applied word for word, each with its result. -/
private def runShortQuotationHintTests : IO Unit := do
  let prelude :=
    ": with (forall ρ; ρ x:Int r:[ x:Int -- q:[ x:Int -- y:Int ] ] -- ρ y:Int) locals { x r } { x 6 r call call } ;\n"
  let double : Value := .quotation (.cons (.lit (.int 2)) (.cons (.prim "*") .empty)) .many
  let effect := "ρ c:Bool f:[ x:Int -- y:Int ] -- ρ b:Bool r:Int"
  let bool (value : Bool) : Value := .literal (.bool value)
  for (effect, before, after, stack, expected) in
      -- `with` runs the quotation on its own `x`: 5.
      [ ("ρ b:Int f:[ x:Int -- y:Int ] -- ρ y:Int", "locals { b f } { b [ drop [ b f call drop ] ] with }",
          "locals { b f } { b [ drop [ locals { x } { x b f call drop } ] ] with }",
          [int 9, int 5, double], [int 9, int 5]),
        -- One that has an input of its own, above the one it lacks.
        (effect, "locals { c f } { true 4 c [ [ f call ] ] [ [ swap prim not swap ] ] if call }",
          "locals { c f } { true 4 c [ [ locals { x y } { x y f call } ] ] [ [ swap prim not swap ] ] if call }",
          [int 9, bool true, double], [int 9, bool true, int 8]),
        (effect, "locals { c f } { true 4 c [ [ f call ] ] [ [ swap prim not swap ] ] if call }",
          "locals { c f } { true 4 c [ [ locals { x y } { x y f call } ] ] [ [ swap prim not swap ] ] if call }",
          [int 9, bool false, double], [int 9, bool false, int 4]) ] do
    let source (body : String) := s!"{prelude}: f (forall ρ; {effect}) {body} ;"
    match elaborateWith agentConfig (source before) with
    | .success .. => fail s!"accepted without the hint: {before}"
    | _ => pure ()
    expectEq (← runWord (source after) stack).1 expected s!"result of {after}"

/-- The stack-operations warning counts what the author wrote. -/
private def runWarningTests : IO Unit := do
  for (body, expected) in
      -- One stack operation at most in a row, and many moves once erased.
      [ ("locals { a b f } { a f call b f call prim + a prim + b prim + }", []),
        ("locals { a b f } { a b swap swap swap swap swap f call prim + }", ["STACK_JUGGLE"]),
        -- Five values bound by one block, and moved for each use.
        ("7 8 locals { a b f c d } { a b prim + c prim + d prim + a prim - b prim - f call }", ["LOCAL_DEPTH"]),
        -- A run goes on into a block and past its end.
        ("locals { a b f } { a b swap swap swap locals { c } { dup drop c prim + } }", ["STACK_JUGGLE"]),
        ("locals { a b f } { a b locals { c } { c swap swap swap } swap swap prim + }", ["STACK_JUGGLE"]),
        -- Four are allowed, and a word between them starts again.
        ("locals { a b f } { a b swap swap swap swap f call prim + }", []) ] do
    match elaborateWith agentConfig s!": w (forall ρ; ρ a:Int b:Int f:[ x:Int -- y:Int ] -- ρ r:Int) {body} ;" with
    | .success program =>
        expectEq (program.words.flatMap (·.warnings.map (·.code))) expected s!"warnings of {body}"
    | result => fail s!"{body} was refused: {repr result}"

def main : IO Unit := do
  runReadingTests
  runRefusalTests
  runCostTests
  runResultTests
  runReachTests
  runLeftTests
  runShortQuotationHintTests
  runWarningTests
  IO.println "quotation tests passed"
