import elaborator.Firth.Pipeline
import agent.Firth.Agent.ElaborateAdapter
import compiler.Firth.Target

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

/-- A word that leaves a quotation. It is not written where it is used, so it is not
written again there (`dec.quotation-copies`). -/
private def makers : String :=
  ": adder (forall ρ; ρ n:Int -- ρ f:[ x:Int -- y:Int ]) locals { n } { [ n prim + ] } ;\n"

/-- The first report's code, and the parameter and reason it names. -/
private def refusal (source : String) : IO (String × Option String × List String) :=
  match elaborateWith agentConfig (prelude ++ makers ++ source) with
  | .failure (.stackEffect diagnostic :: _) =>
      pure (diagnostic.code, (diagnostic.callback.bind (·.parameter)).or (diagnostic.twoStacks.map (·.held)),
        diagnostic.linearQuotations)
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
          ("erasure untracked", some "x", [])),
        -- One local, run on the word's own stack and then returned, to run on
        -- any. A word made it, so it has no text to write again: directly, from inside a quotation, and left by one branch.
        (": a (forall ρ; ρ x:Int -- ρ r:Int h:[ x:Int -- y:Int ]) 1 adder locals { x q } { x q call q } ;",
          ("firth.type.quotation-two-stacks", some "q", [])),
        (": a (forall ρ; ρ x:Int -- ρ r:Int h:[ x:Int -- y:Int ]) 1 adder locals { x q } { x [ q call ] call q } ;",
          ("firth.type.quotation-two-stacks", some "q", [])),
        (": a (forall ρ; ρ x:Int -- ρ r:Int h:[ x:Int -- y:Int ]) 1 adder locals { x q } { x q call true [ q ] [ q ] if } ;",
          ("firth.type.quotation-two-stacks", some "q", [])),
        -- With another local that a quotation of its own at one use would make
        -- lie above another stack.
        (": a (forall ρ; ρ x:Int -- ρ r:Int h:[ x:Int -- y:Int ]) 1 adder 2 adder locals { x q p } { x q call p call p call q } ;",
          ("firth.type.quotation-two-stacks", some "q", [])),
        -- Three uses, two of which agree: the local is still the reason.
        (": a (forall ρ; ρ x:Int -- ρ r:Int h:[ x:Int -- y:Int ]) 1 adder locals { x q } { x q call q call q } ;",
          ("firth.type.quotation-two-stacks", some "q", [])),
        -- A fault that is not the stack's keeps its own report: the first use
        -- gives an `Int`, the second a `Text`.
        (": a (forall ρ; ρ x:Int t:Text -- ρ) true [ [ drop ] ] [ [ drop ] ] if locals { x t q } { x q call t q call } ;",
          ("firth.type.quotation-input-mismatch", none, [])),
        -- Beside an output of a type that nothing in the body decides, which is
        -- no wrong value.
        ("variant Option T { some:T none }\n: a (forall ρ; ρ x:Int -- ρ y:Int o:Option Int h:[ a:Int -- b:Int ]) 1 adder locals { x q } { x q call Option.none q } ;",
          ("firth.type.quotation-two-stacks", some "q", [])),
        -- A type that nothing decides is reported once every stack fits, so no
        -- two uses are to blame: without `Option.none drop` this is accepted.
        ("variant Option T { some:T none }\n: a (forall ρ; ρ -- ρ) [ ] locals { q } { 8 q call Option.none drop [ q call ] locals { r } { r call r call } drop } ;",
          ("firth.type.undetermined-type-argument", none, [])),
        -- Nor where a copy makes every stack fit: that type is the mistake left, though it
        -- lies before the two uses. In the text of the quotation it is not reported, as
        -- the one use may decide it and the other not.
        ("variant Option T { some:T none }\n: a (forall ρ; ρ x:Int -- ρ r:Int h:[ x:Int -- y:Int ]) Option.none drop [ 1 prim + ] locals { x q } { x q call q } ;",
          ("firth.type.undetermined-type-argument", none, [])),
        ("variant Option T { some:T none }\n: int (forall ρ; ρ o:Option Int -- ρ) drop ;\n" ++
          ": a (forall ρ; ρ -- ρ) [ drop Option.none ] locals { q } { 1 q call int \"a\" q call drop } ;",
          ("firth.type.quotation-input-mismatch", none, [])),
        -- Two of three uses returned, all returned and none run, two locals,
        -- and two uses in one arm of an `if`.
        (": a (forall ρ; ρ x:Int -- ρ r:Int h:[ x:Int -- y:Int ] g:[ x:Int -- y:Int ]) 1 adder locals { x q } { x q call q q } ;",
          ("firth.type.quotation-two-stacks", some "q", [])),
        (": a (forall ρ; ρ -- ρ h:[ x:Int -- y:Int ] g:[ x:Int -- y:Int ]) 1 adder locals { q } { q q } ;",
          ("firth.type.quotation-two-stacks", some "q", [])),
        (": a (forall ρ; ρ x:Int -- ρ r:Int h:[ x:Int -- y:Int ] g:[ x:Int -- y:Int ]) 1 adder 2 adder locals { x q p } { x q call p call q p } ;",
          ("firth.type.quotation-two-stacks", some "p", [])),
        (": a (forall ρ; ρ b:Bool -- ρ r:Int h:[ x:Int -- y:Int ]) 1 adder locals { b q } { b [ 4 q ] [ 0 q call q ] if } ;",
          ("firth.type.quotation-two-stacks", some "q", [])),
        -- One that leaves a quotation which is run each time: what it leaves
        -- would need two stacks, and no local holds that.
        (": a (forall ρ; ρ -- ρ r:Int s:Int) true [ [ adder ] ] [ [ adder ] ] if locals { q } { 1 5 q call call 2 6 q call call } ;",
          ("firth.type.occurs-check", none, [])),
        -- A wrong value at the first of two uses, and too few values, are
        -- reported as with one use.
        (": a (forall ρ; ρ t:Text -- ρ r:Int s:Int) [ 1 prim + ] locals { t q } { t q call 2 q call } ;",
          ("firth.type.quotation-input-mismatch", none, [])),
        (": a (forall ρ; ρ w:World^linear -- ρ w:World^linear) [ prim io.write-out ] locals { w say } { w 5 say call \"b\" say call } ;",
          ("firth.type.quotation-input-mismatch", none, [])),
        -- One that needs an `Int` below its input, where a `Bool` lies.
        (": a (forall ρ; ρ k:Bool v:Int -- ρ k:Bool v:Int) [ [ 1 prim + ] dip ] locals { k v q } { k v q apply q apply } ;",
          ("firth.type.callback-mismatch", some "f", [])),
        -- One that captured a linear quotation is not copied, however its
        -- uses would be run.
        (": a (forall ρ; ρ x:Int g:[ x:Int -- y:Int ]^linear -- ρ r:Int) locals { x g } { [ g call ] locals { q } { x q call q call } } ;",
          ("firth.linearity.usage-mismatch", none, ["g"])),
        -- Nor is its text written again: at the second use, where a quotation in it
        -- captured the linear one, and with a linear value that is not one.
        (": a (forall ρ; ρ x:Int g:[ x:Int -- y:Int ]^linear -- ρ r:Int h:[ x:Int -- y:Int ]) locals { x g } { [ g call ] locals { q } { x q call q } } ;",
          ("firth.linearity.usage-mismatch", none, ["g"])),
        (": a (forall ρ; ρ x:Int g:[ x:Int -- y:Int ]^linear -- ρ r:Int h:[ x:Int -- y:Int ]) locals { x g } { [ [ g call ] call ] locals { q } { x q call q } } ;",
          ("firth.linearity.usage-mismatch", none, ["g"])),
        (": a (forall ρ; ρ w:World^linear -- ρ w:World^linear h:[ -- w:World^linear ]) locals { w } { [ w ] locals { q } { q call q } } ;",
          ("firth.linearity.usage-mismatch", none, [])),
        -- With another that is written again before it.
        (": a (forall ρ; ρ g:[ x:Int -- y:Int ]^linear -- ρ r:Int) locals { g } { [ drop ] [ g call ] locals { q r } { 1 q call \"a\" q call 1 r call 2 r call prim + } } ;",
          ("firth.linearity.usage-mismatch", none, ["g"])),
        -- Text that uses a local out of scope at the use can't be written there, nor
        -- is there one text where an `if` chose.
        (": a (forall ρ; ρ x:Int -- ρ r:Int h:[ x:Int -- y:Int ]) 5 locals { n } { [ n prim + ] } locals { x q } { x q call q } ;",
          ("firth.type.quotation-two-stacks", some "q", [])),
        (": a (forall ρ; ρ x:Int -- ρ r:Int h:[ x:Int -- y:Int ]) true [ [ 1 prim + ] ] [ [ 2 prim * ] ] if locals { x q } { x q call q } ;",
          ("firth.type.quotation-two-stacks", some "q", [])) ] do
    expectEq (← refusal source) expected s!"refusal of {source}"
  -- The same `if`, with the linear quotation used once in each branch.
  match elaborateWith agentConfig ": a (forall ρ; ρ g:[ x:Int -- y:Int ]^linear b:Bool -- ρ y:Int) [ 1 swap call ] [ 2 swap call ] if ;" with
  | .success _ => pure ()
  | result => fail s!"a linear quotation used once on each path was refused: {repr result}"

/-! ## Running -/

private def int (value : Int) : Value := .literal (.int value)

/-- Adds 1 to an `Int`: two steps, each of cost 1. -/
private def increment : Value :=
  .quotation (.cons (.lit (.int 1)) (.cons (.prim (.int .add)) .empty)) .many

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
          match run (standardGamma []) (entries.lookup ·) defaultCosts 10000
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

/-- A quotation written in a word, or returned to it, and used more than once.
A use that would need another stack than the one before makes every use run on
the stack around the binding, with what lies above it moved as in
`runCostTests`. A use that does not costs what it did. -/
private def runReuseCostTests : IO Unit := do
  -- Used once, so nothing is moved: the quotation (1), two `swap`s, the call
  -- and its body (3), and the last `+` (2).
  expectEq (← runWord ": f (forall ρ; ρ x:Int -- ρ y:Int) [ 1 prim + ] locals { x q } { x q call 1 prim + } ;"
      [int 9, int 5]) ([int 9, int 7], 8, 8) "a quotation used once"
  -- Twice, on what the first left. The quotation (1), `x` and a copy of `q` up
  -- (3), the first call with `q` moved out of its way and back, 3 + 3, and the
  -- second with nothing in its way (3). The value put back has no cost.
  expectEq (← runWord ": f (forall ρ; ρ x:Int -- ρ y:Int) [ 1 prim + ] locals { x q } { x q call q call } ;"
      [int 9, int 5]) ([int 9, int 7], 13, 12) "a quotation used twice"
  -- One a word returned. 5 to make it: 3, the call, and `quote`, a quotation
  -- and `compose`. The first use 3 to bring `1` and `q` up, 3 for the call and
  -- its body, 3 to move `q`. The second 3, 3, 3, and a `swap` to put the
  -- first result back below the second.
  expectEq (← runWord (": adder (forall ρ; ρ n:Int -- ρ f:[ x:Int -- y:Int ]) locals { n } { [ n prim + ] } ;\n" ++
      ": f (forall ρ; ρ -- ρ a:Int b:Int) 3 adder locals { q } { 1 q call 2 q call } ;")
      [int 9]) ([int 9, int 4, int 5], 24, 20) "a returned quotation used twice"
  -- In a block inside a quotation: the 13 steps above, without `x` or what is
  -- below it in the word. The quotation around them runs where it is and pays
  -- nothing for the 7 below its input: 7, `swap`, itself, `call`, `+`.
  expectEq (← runWord ": f (forall ρ; ρ x:Int -- ρ y:Int) locals { x } { 7 x [ [ 1 prim + ] locals { v q } { v q call q call } ] call prim + } ;"
      [int 9, int 5]) ([int 9, int 14], 18, 17) "a block inside a quotation"
  -- A quotation of the word captured and used twice inside the other: to take
  -- it in, 7 and its capture (1 + 1 + 2 + 3), `call`, `q` out and a copy (3),
  -- the first use 3 + 3, the second 3, and `+`. The quotation around them pays
  -- nothing for the 7.
  expectEq (← runWord ": f (forall ρ; ρ x:Int -- ρ y:Int) [ 1 prim + ] locals { x q } { 7 x [ q call q call ] call prim + } ;"
      [int 9, int 5]) ([int 9, int 14], 21, 19) "a captured quotation"
  -- With a parameter in the place of `q` the quotation around it does run on
  -- the caller's stack, so the 7 is moved out of its way and back: 4 more, and
  -- 1 less for the quotation that is not made here, and one `roll` more.
  expectEq (← runWord ": f (forall ρ; ρ x:Int g:[ x:Int -- y:Int ] -- ρ y:Int) locals { x g } { 7 x [ g call g call ] call prim + } ;"
      [int 9, int 5, increment]) ([int 9, int 14], 25, 22) "a captured parameter"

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
          [int 9, int 5, .quotation (.cons (.lit (.int 6)) (.cons (.prim (.cmp .lt)) .empty)) .many], [int 9, int 1]),
        ("ρ x:Int p:[ x:Int -- b:Bool ] -- ρ r:Int", "locals { x p } { 0 x p [ drop 1 prim + ] when }",
          [int 9, int 7, .quotation (.cons (.lit (.int 6)) (.cons (.prim (.cmp .lt)) .empty)) .many], [int 9, int 0]) ] do
    let source := s!"{prelude}: f (forall ρ; {effect}) {body} ;"
    expectEq (← runWord source stack).1 expected s!"result of {body}"

/-- Quotations that another quotation leaves are run like any other. -/
private def runLeftTests : IO Unit := do
  let prelude :=
    ": with (forall ρ; ρ x:Int r:[ x:Int -- q:[ x:Int -- y:Int ] ] -- ρ y:Int) locals { x r } { x 6 r call call } ;\n" ++
    ": hof (forall ρ; ρ x:Int f:[ x:Int -- y:Int ] k:[ x:Int g:[ x:Int -- y:Int ] -- y:Int ] -- ρ r:Int) call ;\n" ++
    ": mk (forall ρ; ρ f:[ x:Int -- y:Int ] -- ρ h:[ ρ x:Int -- ρ y:Int ]) ;\n" ++
    ": adder2 (forall ρ; ρ n:Int -- ρ h:[ x:Int -- g:[ y:Int -- z:Int ] ]) locals { n } { [ locals { x } { [ x prim + n prim + ] } ] } ;\n"
  let double : Value := .quotation (.cons (.lit (.int 2)) (.cons (.prim (.int .mul)) .empty)) .many
  let makes : Value := .quotation (.cons (.quotation (.cons (.lit (.int 1)) (.cons (.prim (.int .add)) .empty))) .empty) .many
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

/-- Programs that run one quotation on two stacks, each with a result worked
out by hand. All were refused before a local's uses could share a stack. -/
private def runReuseTests : IO Unit := do
  let one := "ρ x:Int -- ρ r:Int"
  let two := "ρ x:Int -- ρ a:Int b:Int"
  let choice := "ρ c:Bool x:Int -- ρ a:Int b:Int"
  let bool (value : Bool) : Value := .literal (.bool value)
  let double : Value := .quotation (.cons (.lit (.int 2)) (.cons (.prim (.int .mul)) .empty)) .many
  for (effect, body, stack, expected) in
      -- Two results, in the order they were left: 5 + 1, then 5 * 2.
      [ (two, "[ 1 prim + ] locals { x q } { x q call x 4 prim + q call }", [int 9, int 5], [int 9, int 6, int 10]),
        -- Three uses with a value of the word below: 7 - (5 + 3).
        (one, "[ 1 prim + ] locals { x q } { 7 x q call q call q call prim - }", [int 9, int 5], [int 9, int (-1)]),
        -- Given to a word twice: 10 - ((5 + 1) + 1).
        (one, "[ 1 prim + ] locals { x q } { 10 x q apply q apply prim - }", [int 9, int 5], [int 9, int 3]),
        -- Under `dip`, below the 100: 5 + 1, then + 1, and 100 - 7 - 1.
        (one, "[ 1 prim + ] locals { x q } { x 100 q dip locals { h } { q call h swap prim - 1 prim - } }", [int 9, int 5], [int 9, int 92]),
        -- One that swaps its input with the one below it, twice: 10 - 5.
        ("ρ x:Int y:Int -- ρ r:Int", "[ locals { k v } { v k } ] locals { x y q } { x y q apply q apply prim - }", [int 9, int 10, int 5], [int 9, int 5]),
        -- Ten locals that all need it, parked together: twice 5 + i for i from
        -- 1 to 10, so 2 * (50 + 55).
        (one, "[ 1 prim + ] [ 2 prim + ] [ 3 prim + ] [ 4 prim + ] [ 5 prim + ] " ++
          "[ 6 prim + ] [ 7 prim + ] [ 8 prim + ] [ 9 prim + ] [ 10 prim + ] " ++
          "locals { x a b c d e f g h i j } { 0 x a call x a call prim + prim + x b call x b call prim + prim + " ++
          "x c call x c call prim + prim + x d call x d call prim + prim + x e call x e call prim + prim + " ++
          "x f call x f call prim + prim + x g call x g call prim + prim + x h call x h call prim + prim + " ++
          "x i call x i call prim + prim + x j call x j call prim + prim + }", [int 9, int 5], [int 9, int 210]),
        -- Two locals, each used twice: ((5 + 1) * 2 + 1) * 2.
        (one, "[ 1 prim + ] [ 2 prim * ] locals { x q r } { x q call r call q call r call }", [int 9, int 5], [int 9, int 26]),
        -- One that runs another, and both used again: (5 + 1) * 2 = 12,
        -- 12 + 1 = 13, (13 + 1) * 2 = 28.
        (one, "[ 1 prim + ] locals { x q } { [ q call 2 prim * ] locals { r } { x r call q call r call } }", [int 9, int 5], [int 9, int 28]),
        -- Nested blocks that name it again: 5 + 1 and 6 + 1, then 6 - 7.
        (one, "[ 1 prim + ] locals { x q } { x q call locals { y } { q locals { r } { y y r call } } prim - }", [int 9, int 5], [int 9, int (-1)]),
        -- One that shadows it: 5 * 2 * 2, and then the outer adds 1.
        (one, "[ 1 prim + ] locals { x q } { [ 2 prim * ] locals { q } { x q call q call } q call }", [int 9, int 5], [int 9, int 21]),
        -- Used before an `if` and in one of its branches, in the other not.
        (choice, "[ 1 prim + ] locals { c x q } { x q call c [ x 10 prim * q call ] [ 0 ] if }", [int 9, bool true, int 5], [int 9, int 6, int 51]),
        (choice, "[ 1 prim + ] locals { c x q } { x q call c [ x 10 prim * q call ] [ 0 ] if }", [int 9, bool false, int 5], [int 9, int 6, int 0]),
        -- Twice in each branch, at different depths, and once after.
        (choice, "[ 1 prim + ] locals { c x q } { c [ x q call q call ] [ 3 x q call q call prim - ] if 1 q call }",
          [int 9, bool true, int 5], [int 9, int 7, int 2]),
        (choice, "[ 1 prim + ] locals { c x q } { c [ x q call q call ] [ 3 x q call q call prim - ] if 1 q call }",
          [int 9, bool false, int 5], [int 9, int (-4), int 2]),
        -- A linear quotation used once between the two uses: (5 + 1) * 2 + 1.
        ("ρ x:Int g:[ x:Int -- y:Int ]^linear -- ρ r:Int",
          "[ 1 prim + ] locals { x g q } { x q call g call q call }", [int 9, int 5, double], [int 9, int 13]),
        -- One that captured a linear quotation is used once, beside one used
        -- twice: ((5 + 1) * 2 + 1) + 1.
        ("ρ x:Int g:[ x:Int -- y:Int ]^linear -- ρ r:Int",
          "[ 1 prim + ] locals { x g q } { [ g call q call ] locals { h } { x q call h call q call } }", [int 9, int 5, double], [int 9, int 14]) ] do
    let source := s!"{prelude}: f (forall ρ; {effect}) {body} ;"
    expectEq (← runWord source stack).1 expected s!"result of {body}"

/-- Quotations that are written again at a use, each with a result worked out by hand.
All were refused before (`dec.quotation-copies`). `f` runs what `g` returns.
`examples/programs/copied-quotation.firth` has more, on sequences and data. -/
private def runCopyTests : IO Unit := do
  let defs := prelude ++ makers
  let h := "h:[ x:Int -- y:Int ]"
  let i := "i:[ x:Int -- y:Int ]"
  let used := "locals { r h } { r 7 h call }"
  let both := "locals { h i } { 5 h call 7 i call }"
  for (effect, body, output, main, stack, expected) in
      -- Run and then returned: 5 + 1, and 7 + 1. So from inside a quotation, before an
      -- `if`, and in one of its branches.
      [ (s!"ρ x:Int -- ρ r:Int {h}", "[ 1 prim + ] locals { x q } { x q call q }", "a:Int b:Int", used, [int 5], [int 6, int 8]),
        (s!"ρ x:Int -- ρ r:Int {h}", "[ 1 prim + ] locals { x q } { x [ q call ] call q }", "a:Int b:Int", used, [int 5], [int 6, int 8]),
        (s!"ρ x:Int -- ρ r:Int {h}", "[ 1 prim + ] locals { x q } { x q call true [ q ] [ q ] if }", "a:Int b:Int", used, [int 5], [int 6, int 8]),
        (s!"ρ b:Bool -- ρ r:Int {h}", "[ 1 prim + ] locals { b q } { b [ 4 q ] [ 0 q call q ] if }", "a:Int b:Int", used,
          [.literal (.bool false)], [int 1, int 8]),
        -- Beside others: ((5 + 1) * 2) * 2 + 1.
        (s!"ρ x:Int -- ρ r:Int {h}", "[ 1 prim + ] [ 2 prim * ] locals { x q p } { x q call p call p call q call q }",
          "a:Int b:Int", used, [int 5], [int 25, int 8]),
        -- Returned twice, and three times: 5 + 1 and 7 + 1, and 9 + 1.
        (s!"ρ -- ρ {h} {i}", "[ 1 prim + ] locals { q } { q q }", "a:Int b:Int", both, [], [int 6, int 8]),
        (s!"ρ -- ρ {h} {i} j:[ x:Int -- y:Int ]", "[ 1 prim + ] locals { q } { q q q }", "a:Int b:Int c:Int",
          "locals { h i j } { 5 h call 7 i call 9 j call }", [], [int 6, int 8, int 10]),
        -- One that uses a local: 5 + 3 and 7 + 3. A block between that names another
        -- value `n` does not change which one it is: 40 is dropped.
        (s!"ρ n:Int -- ρ r:Int {h}", "locals { n } { [ n prim + ] locals { q } { 5 q call q } }", "a:Int b:Int", used, [int 3], [int 8, int 10]),
        (s!"ρ n:Int -- ρ r:Int {h}", "locals { n } { [ n prim + ] locals { q } { 5 q call 40 locals { n } { n drop q } } }",
          "a:Int b:Int", used, [int 3], [int 8, int 10]),
        -- One in the text of another: 5 + 1 + 1 and 7 + 1 + 1.
        (s!"ρ -- ρ {h} {i}", "[ 1 prim + ] locals { q } { [ q call q call ] locals { r } { r r } }", "a:Int b:Int", both, [], [int 7, int 9]),
        -- One written, and one that a word returned, which is run on one stack: 5 + 2 + 1,
        -- 7 + 1, and 1 + 2 in between.
        (s!"ρ x:Int -- ρ r:Int {h}", "2 adder [ 1 prim + ] locals { x p q } { x p call q call 1 p call drop q }",
          "a:Int b:Int", used, [int 5], [int 8, int 8]),
        -- One that needs it only after a copy: (1 + 2) + (3 + 2).
        ("ρ -- ρ r:Int", "[ drop ] 2 adder locals { q p } { 1 q call \"a\" q call 1 p call 3 p call prim + }", "a:Int", "", [], [int 8]),
        -- What it leaves is run on two stacks: 1 + 5 and 2 + 6.
        ("ρ -- ρ r:Int s:Int", "[ adder ] locals { q } { 1 5 q call call 2 6 q call call }", "a:Int b:Int", "", [], [int 6, int 8]),
        -- Two types of value: 5 + 5 and `true and true`. Then two of what it leaves.
        ("ρ -- ρ r:Int s:Bool", "[ dup ] locals { q } { 5 q call prim + true q call prim and }", "a:Int b:Bool", "", [],
          [int 10, .literal (.bool true)]),
        ("ρ x:Int t:Text -- ρ", "[ dup drop drop ] locals { x t q } { x q call t q call }", "a:Int", "3", [int 5, .literal (.text [97])], [int 3]) ] do
    let input := (effect.splitOn " -- ").headD ""
    let source := s!"{defs}: g (forall ρ; {effect}) {body} ;\n: f (forall ρ; {input} -- ρ {output}) g {main} ;"
    expectEq (← runWord source (int 100 :: stack)).1 (int 100 :: expected) s!"result of {body}"
  -- A quotation whose results alone differ in type. The first use decides the type of
  -- the one in the local.
  let words := ": ints (forall ρ; ρ xs:Seq Int -- ρ) drop ;\n: texts (forall ρ; ρ xs:Seq Text -- ρ) drop ;\n" ++
    ": f (forall ρ; ρ -- ρ) [ prim seq.empty ] locals { q } "
  -- The third use of the second word shares it. A copy there would have a type that
  -- nothing decides.
  for uses in ["{ q call ints q call texts } ;", "{ q call ints q call texts q call drop } ;"] do
    match elaborateWith agentConfig (words ++ uses) with
    | .success .. => pure ()
    | result => fail s!"{uses} was refused: {(repr result).pretty.take 400}"
  -- The first use is now the last one of `q`, and moves it. The quotation (1), `x` and
  -- `q` up (2), the call and its body (3), and the copy (1). With `q` moved out of the
  -- way as well this would be more.
  expectEq (← runWord s!": f (forall ρ; ρ x:Int -- ρ r:Int {h}) [ 1 prim + ] locals \{ x q } \{ x q call q } ;"
      [int 9, int 5]) ([int 9, int 6, increment], 7, 7) "a quotation run and returned"
  -- A mistake after the copy is reported where it is written, by its written name, and
  -- the text of a copy is warned of once.
  let wrong := s!": f (forall ρ; ρ x:Int -- ρ r:Int {h}) [ 1 prim + ] locals \{ x q } \{ x q call q x call } ;"
  match elaborateWith agentConfig wrong with
  | .failure [.stackEffect found] =>
      expectEq (found.code, found.primary.start.offset) ("firth.type.expected-quotation", wrong.utf8ByteSize - "call } ;".utf8ByteSize)
        "a mistake after a copy"
  | result => fail s!"unexpected result for {wrong}: {repr result}"
  let warned := s!": f (forall ρ; ρ -- ρ {h} {i}) [ 1 2 3 4 5 locals \{ a b c d e } \{ a b prim + c prim + d prim + e prim + prim + } ] locals \{ q } \{ q q } ;"
  match elaborateWith agentConfig warned with
  | .success program =>
      expectEq (program.words.flatMap (·.warnings.map (·.code))) ["LOCAL_DEPTH"] "warnings of a word with a copy"
  | result => fail s!"{warned} was refused: {repr result}"

/-- Where a word would be too large with its copies, and that the way out which the
report gives is one. -/
private def runCopySizeTests : IO Unit := do
  let fault (source : String) : IO (String × Option CopyFault) :=
    match elaborateWith agentConfig source with
    | .failure [.stackEffect found] => pure (found.code, found.copyFault)
    | result => fail s!"unexpected result: {(repr result).pretty.take 400}"
  let times (count : Nat) (text : String) := " ".intercalate (List.replicate count text)
  -- `x` is one operation, `1 prim +` two, and the quotation itself one more. The block
  -- is none.
  let body (count : Nat) := s!"locals \{ x } \{ x {times count "1 prim +"} }"
  let word (text : String) := s!": f (forall ρ; ρ x:Int -- ρ r:Int h:[ x:Int -- y:Int ]) [ {text} ] locals \{ x q } \{ x q call q } ;"
  match elaborateWith agentConfig (word (body 499)) with
  | .success .. => pure ()
  | result => fail s!"1000 operations are refused: {(repr result).pretty.take 400}"
  expectEq (← fault (word (s!"locals \{ y } \{ y } {body 499}")))
    ("firth.type.quotation-copies", some { held := "q", bound := .operations 1001 1000 }) "1001 operations"
  -- A quotation that uses a local. The hint: its text in a word of its own, that takes
  -- the local, and `[ n name ]` in its place. 5 + 500 + 2, and 7 + 502.
  let uses (text before main : String) := before ++
    s!": g (forall ρ; ρ n:Int -- ρ r:Int h:[ x:Int -- y:Int ]) locals \{ n } \{ [ {text} ] locals \{ q } \{ 5 q call q } } ;\n" ++ main
  let main := ": f (forall ρ; ρ n:Int -- ρ a:Int b:Int) g locals { r h } { r 7 h call } ;"
  let text := s!"{times 500 "1 prim +"} n prim +"
  expectEq (← fault (uses text "" ""))
    ("firth.type.quotation-copies", some { held := "q", bound := .operations 1003 1000, captures := ["n"] }) "a large quotation that uses a local"
  expectEq (← runWord (uses "n name" s!": name (forall ρ; ρ x:Int n:Int -- ρ y:Int) locals \{ n } \{ {text} } ;\n" main) [int 9, int 2]).1
    [int 9, int 507, int 509] "the way out"
  -- Each level holds two copies of the one before, so the text doubles.
  let doubling (levels : Nat) :=
    let inner := (List.range levels).map fun level => s!"[ q{level} call q{level} call ] locals \{ q{level + 1} } \{ "
    s!": f (forall ρ; ρ -- ρ h:[ x:Int -- y:Int ] i:[ x:Int -- y:Int ]) [ 1 prim + ] locals \{ q0 } \{ " ++
      "".intercalate inner ++ s!"q{levels} q{levels} " ++ times (levels + 1) "}" ++ " ;"
  match elaborateWith agentConfig (doubling 5) with
  | .success .. => pure ()
  | result => fail s!"five levels are refused: {(repr result).pretty.take 400}"
  match ← fault (doubling 8) with
  | ("firth.type.quotation-copies", some { bound := .operations _ 1000, .. }) => pure ()
  | found => fail s!"eight levels: {repr found}"
  -- `p` has no text to copy, so the 40 values below its second use are moved away, each
  -- one quotation deeper. The compiler takes 32, so this is refused here, by the local.
  let below (count : Nat) (make : String) := makers ++
    ": f (forall ρ; ρ x:Int -- ρ h:[ x:Int -- y:Int ] i:[ x:Int -- y:Int ]) " ++
    s!"{make} [ 1 prim + ] locals \{ x p q } \{ x p call drop {times count "1"} x p call drop {times count "drop"} q q } ;"
  match ← fault (below 40 "1 adder") with
  | ("firth.type.quotation-copies", some { held := "q", bound := .nesting depth 32, .. }) =>
      if depth ≤ 32 then fail s!"nested only {depth} deep"
  | found => fail s!"40 values in the way: {repr found}"
  -- With `p` written here too, nothing need be moved.
  for source in [below 40 "[ 2 prim + ]", below 20 "1 adder"] do
    match elaborateWith agentConfig source with
    | .success .. => pure ()
    | result => fail s!"a word that is not too deep is refused: {(repr result).pretty.take 400}"
  expectEq maxBodyOperations Firth.Compiler.Target.maxInstructions "the longest body"

/-- Random words that use the quotations they hold in every way, each accepted, with the
results worked out beside the source as it is made. Most need a copy. -/
private def runRandomCopyTests : IO Unit := do
  let next (seed bound : Nat) : Nat × Nat :=
    let seed := (seed * 1103515245 + 12345) % 2147483648
    (seed / 65536 % bound, seed)
  let mut seed := 7
  for _ in List.range 120 do
    let mut texts : List (String × (Int → Int)) := []
    let (count, after) := next seed 4
    seed := after
    for _ in List.range (count + 1) do
      let (kind, after) := next seed 3
      let (digit, after) := next after 9
      seed := after
      let number := Int.ofNat digit + 1
      texts := texts ++ [match kind with
        | 0 => (s!"[ {number} prim + ]", (· + number))
        | 1 => (s!"[ {number} prim * ]", (· * number))
        | _ => (s!"[ n prim + ]", (· + 100))]
    let mut uses : List String := []
    let mut outputs : List String := []
    let mut ends : List String := []
    let mut results : List Value := []
    let (length, after) := next seed 6
    seed := after
    for index in List.range (length + 2) do
      let (which, after) := next seed texts.length
      let (way, after) := next after 8
      let (digit, after) := next after 10
      seed := after
      let run := (texts[which]!).2
      let input := Int.ofNat digit
      let (use, returned) := match way with
        | 0 | 1 => (s!"{digit} q{which} call", false)
        | 2 => (s!"{digit} q{which} apply", false)
        | 3 => (s!"[ {digit} q{which} call ] call", false)
        | 4 => (s!"true [ {digit} q{which} call ] [ 0 ] if", false)
        | 5 => (s!"[ q{which} call ]", true)
        | _ => (s!"q{which}", true)
      uses := uses ++ [use]
      outputs := outputs ++ [s!"o{index}:" ++ if returned then "[ x:Int -- y:Int ]" else "Int"]
      ends := ends ++ [if returned then s!"10 o{index} call" else s!"o{index}"]
      results := results ++ [int (run (if returned then 10 else input))]
    let join := " ".intercalate
    let names := (List.range (length + 2)).map (s!"o{·}")
    let source := prelude ++ s!": g (forall ρ; ρ n:Int -- ρ {join outputs}) locals \{ n } \{ {join (texts.map (·.1))} " ++
      s!"locals \{ {join ((List.range texts.length).map (s!"q{·}"))} } \{ {join uses} } } ;\n" ++
      s!": f (forall ρ; ρ n:Int -- ρ {join (names.map (s!"{·}:Int"))}) g locals \{ {join names} } \{ {join ends} } ;"
    expectEq (← runWord source [int 9, int 100]).1 (int 9 :: results) s!"result of {source}"

/-- Words that only one choice, or few, of the locals to run on one stack makes
acceptable. The order in which the block names them decides nothing. -/
private def runParkingChoiceTests : IO Unit := do
  let words := prelude ++
    ": adder (forall ρ; ρ n:Int -- ρ f:[ x:Int -- y:Int ]) locals { n } { [ n prim + ] } ;\n" ++
    ": rowi (forall ρ; ρ f:[ ρ i:Int x:Int -- ρ i:Int y:Int ] -- ρ) drop ;\n" ++
    ": row2 (forall ρ; ρ h:Int f:[ ρ h:Int x:Int -- ρ h:Int y:Int ] -- ρ h:Int) drop ;\n"
  let empty : Value := .quotation .empty .many
  let run (locals_ : List (String × String)) (body : String) : IO Unit := do
    let source := s!"{words}: f (forall ρ; ρ x:Int -- ρ r:Int s:[ ρ a:Int -- ρ b:Int ]) " ++
      s!"{" ".intercalate (locals_.map (·.2))} locals \{ x {" ".intercalate (locals_.map (·.1))} } \{ {body} } ;"
    -- Both leave `x` and the quotation that does nothing.
    expectEq (← runWord source [int 9, int 5]).1 [int 9, int 5, empty] s!"result of {source}"
  -- `q` ran above `k` and is returned at the word's row, beside a sequence
  -- whose type only the output says. `examples/programs/cases.json` runs it
  -- (`beside-empty`).
  let undecided := ": g (forall ρ; ρ k:Int x:Int -- ρ s:Seq Int h:[ ρ a:Int -- ρ b:Int ]) " ++
    "[ 1 prim + ] locals { q } { q call drop drop prim seq.empty q } ;"
  match elaborateWith agentConfig undecided with
  | .success _ => pure ()
  | .failure diagnostics => throw (IO.userError s!"{undecided} was refused: {repr diagnostics}")
  -- `wants` runs `q` above a `Text`, and the `call` finds a `Bool` there. Both
  -- are known and differ, but the `Text` lies below what `q` takes: once both uses
  -- run on the stack of the quotation around them, the `Bool` is moved away, so
  -- the search must not end at this report. 5 + 1.
  let wants := ": wants (forall ρ ρ1; ρ f:[ ρ1 t:Text x:Int -- ρ1 t:Text y:Int ] -- ρ) drop ;\n" ++
    ": f (forall ρ; ρ x:Int -- ρ r:Int) \"a\" swap " ++
    "[ [ 1 prim + ] locals { x q } { q wants true x q call swap drop } ] call swap drop ;"
  expectEq (← runWord wants [int 9, int 5]).1 [int 9, int 6] s!"result of {wants}"
  -- `a` and `b` have to run on the word's stack, and `i`, which `rowi` and the
  -- last use take at other rows, must not.
  let one := [("a", "[ 1 prim + ]"), ("i", "[ ]"), ("b", "[ 1 prim + ]")]
  let other := [("q0", "2 adder"), ("q1", "[ ]"), ("q2", "[ ]"), ("q3", "[ 1 prim + ]")]
  let rec orders : List (String × String) → List (List (String × String))
    | [] => [[]]
    | first :: rest => (orders rest).flatMap fun order =>
        (List.range (order.length + 1)).map fun at_ => order.take at_ ++ [first] ++ order.drop at_
  for order in orders one do
    run order "a i compose rowi x b call i apply drop x i"
  for order in orders other do
    run order "x q2 call [ locals { a } { a q3 call q1 call } ] call drop x x q0 dip drop drop 4 q0 row2 drop x q1"

/-- A word that holds `count` quotations. With the uses of `once` for each and
then for each again, then `ending`. -/
private def holding (count : Nat) (output : String) (once : String → String) (ending : String) : String :=
  let names := (List.range count).map fun index => s!"q{index}"
  let uses := " ".intercalate ((names ++ names).map once)
  s!": a (forall ρ; ρ x:Int t:Text -- ρ {output}) " ++
    s!"{" ".intercalate (names.map fun _ => "[ 1 prim + ]")} locals \{ x t {" ".intercalate names} } \{ {uses} {ending} } ;"

/-- Where the search ends (`searchLimit`). A word whose search is stopped has the
first report of the checker, says so, and names no pair of uses. -/
private def runSearchLimitTests : IO Unit := do
  let report (source : String) : IO (String × Bool × Option String) :=
    match elaborateWith agentConfig source with
    | .failure (.stackEffect found :: _) =>
        pure (found.code, found.searchStopped, found.twoStacks.map (·.held))
    | result => fail s!"unexpected result for {source}: {repr result}"
  -- Each use is in a quotation, and `q0` is returned too. With few held the two
  -- uses are found.
  -- The report is at the match, names no arm, and says no more than is known.
  let atMatch (reason : MatchReason) (source label : String) : IO Unit :=
    match elaborateWith agentConfig source with
    | .failure (.matched _ fault :: _) =>
        expectEq (fault.type, fault.arm, fault.reason, fault.code) ("Shape", none, reason, "firth.type.match-arm-mismatch") label
    | result => fail s!"{label}: unexpected result: {(repr result).pretty.take 400}"
  let captured (count : Nat) := makers ++
    (holding count "h:[ x:Int -- y:Int ]" (s!"x [ {·} call ] call drop") "q0").replace "[ 1 prim + ]" "1 adder"
  expectEq (← report (captured 6)) ("firth.type.quotation-two-stacks", false, some "q0")
    "six held quotations, one returned"
  expectEq (← report (captured 64)) ("firth.type.occurs-check", true, none)
    "64 held quotations, one returned"
  let accepted (source label : String) : IO Unit :=
    match elaborateWith agentConfig source with
    | .success .. => pure ()
    | result => fail s!"{label} is refused: {(repr result).pretty.take 400}"
  let times (count : Nat) (text : String) := " ".intercalate (List.replicate count text)
  let apply := ": apI (forall ρ; ρ x:Int f:[ a:Int -- b:Int ] -- ρ y:Int) call ;\n" ++
    ": apRow (forall ρ; ρ x:Int f:[ ρ a:Int -- ρ b:Int ] -- ρ y:Int) call ;\n"
  let deep (count : Nat) := s!"[ 1 {times count "1"} {times count "prim +"} ] call"
  -- Branches that leave an `Int` and a `Text` are wrong on every stack, so the
  -- search ends there. The limit leaves room for one check, which gets there.
  expectEq (← report (holding 9 "r:Int" (s!"x {·} call drop") s!"{deep 1900} {deep 1900} drop drop true [ 1 ] [ t ] if"))
    ("firth.type.branch-mismatch", false, none) "9 held quotations and two unlike branches"
  -- It fits the limit only if no check is made that the choice of the locals to
  -- park does not need.
  accepted (apply ++ ": a (forall ρ; ρ -- ρ o:Int p:Int q:Int r:Int) [ 1 prim + ] [ 1 prim + ] locals { q0 q1 } " ++
    "{ true [ true [ 2 q0 call 8 q1 call ] [ 7 q1 apRow 0 q0 call ] if ] [ 4 8 q0 apI ] if " ++
    s!"{deep 1200} {deep 1200} } ;") "a word that fits the limit"
  -- The checks for copies take from the limit too. `p` has no text, so none helps.
  let mixed (count : Nat) := makers ++ ": a (forall ρ; ρ x:Int -- ρ r:Int h:[ x:Int -- y:Int ]) " ++
    "1 adder [ 1 prim + ] locals { x p q } { 0 x q call q call drop drop x p call p " ++ s!"{deep count} {deep count} drop drop } ;"
  expectEq (← report (mixed 5)) ("firth.type.quotation-two-stacks", false, some "p") "copies that do not help"
  expectEq (← report (mixed 600)).2.1 true "copies past the limit"
  -- The same values count alike at the end of a `locals` block.
  let big := s!": big (forall ρ; ρ -- ρ {" ".intercalate ((List.range 1000).map (s!"o{·}:Int"))}) {times 1000 "1"} ;\n"
  let held := (List.range 8).map (s!"q{·}")
  for (last, label) in [("0 drop big", "a last call"), ("0 locals { z } { big }", "a last call in a block")] do
    let source := big ++ s!": a (forall ρ; ρ x:Int -- ρ r:Int) {times 8 "[ 1 prim + ]"} locals \{ x {" ".intercalate held} } \{ 0 " ++
      " ".intercalate (held.map fun name => s!"x {name} call x {name} call prim + prim +") ++
      s!" [ {times 1750 "1 drop"} {last} ] drop } ;"
    expectEq (← report source) ("firth.type.occurs-check", true, none) label
  -- A match that is right is not blamed where the search stops. Only `b` and `c`
  -- need it: each arm alone is accepted, and so is each beside `a`.
  let chosen (count : Nat) := "variant Shape { a b c }\n" ++ apply ++
    ": a (forall ρ; ρ o:Shape -- ρ a:Int b:Int c:Int d:Int) [ 1 prim + ] [ 1 prim + ] locals { o q0 q1 } " ++
    "{ o Shape match { a [ 1 2 ] b [ 7 q0 call 8 q1 call ] c [ 7 q1 apRow 0 q0 call ] } " ++
    s!"{deep count} {deep count} } ;"
  accepted (chosen 5) "a match that needs the search"
  atMatch .searchStopped (chosen 1900) "a match, and a search that stops"
  -- Checking the arms of a match alone takes more than an edit may.
  let names := (List.range 34).map fun index => s!"q{index}"
  match elaborateWith agentConfig (s!"variant Shape \{ a b c }\n: a (forall ρ; ρ x:Int o:Shape -- ρ r:Int s:Int) " ++
      s!"{times 34 "[ 1 prim + ]"} locals \{ x o {" ".intercalate names} } \{ 0 " ++
      " ".intercalate (names.map fun name => s!"x [ {name} call ] call x [ {name} call ] call prim + prim +") ++
      " o Shape match { a [ 1 ] b [ \"t\" ] c [ 2 ] } } ;") with
  | .failure (.matched _ { arm := some "b", .. } :: _) => pure ()
  | result => fail s!"the arm `b` is not named: {(repr result).pretty.take 400}"
  -- The limit is reached while the arms are compared, so nothing is known of them
  -- and none is named: not `c`, which is right, nor `b`, which is right in the
  -- second. The report is of the match, as the word has no `if`.
  for (held, count, arms) in
      [ (4, 900, s!"b [ {deep 900} drop \"t\" ] c [ \"t\" ]"), (4, 850, s!"b [ \"t\" ] c [ {deep 850} drop \"t\" ]"),
        (2, 1300, s!"b [ {deep 1300} drop \"t\" ] c [ \"t\" ]") ] do
    let names := (List.range held).map (s!"q{·}")
    atMatch .notCompared ("variant Shape { a b c }\n: a (forall ρ; ρ x:Int o:Shape -- ρ r:Int s:Text) " ++
        s!"{times held "[ 1 prim + ]"} locals \{ x o {" ".intercalate names} } \{ 0 " ++
        " ".intercalate (names.map fun name => s!"x {name} call x {name} call prim + prim +") ++
        s!" o Shape match \{ a [ {deep count} ] {arms} } } ;") s!"arms that are not all compared: {held} held, {count}"

/-- The programs that the hint for a quotation taking too few values gives
when it is applied word for word, each with its result. -/
private def runShortQuotationHintTests : IO Unit := do
  let prelude :=
    ": with (forall ρ; ρ x:Int r:[ x:Int -- q:[ x:Int -- y:Int ] ] -- ρ y:Int) locals { x r } { x 6 r call call } ;\n"
  let double : Value := .quotation (.cons (.lit (.int 2)) (.cons (.prim (.int .mul)) .empty)) .many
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
  runReuseCostTests
  runResultTests
  runReachTests
  runLeftTests
  runReuseTests
  runCopyTests
  runCopySizeTests
  runRandomCopyTests
  runParkingChoiceTests
  runSearchLimitTests
  runShortQuotationHintTests
  runWarningTests
  IO.println "quotation tests passed"
