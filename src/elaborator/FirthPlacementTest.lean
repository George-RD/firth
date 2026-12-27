import elaborator.Firth.Pipeline
import elaborator.Firth.PlacementCheck
import agent.Firth.Agent.ElaborateAdapter

/-! The check of where erased locals lie, on erased programs written by hand.

Each case has the source of a word, what it does on one stack, worked out by
hand, and erased programs for it: a right one, and wrong ones with the reason
that the check has to give. The wrong ones show something only where nothing
else would tell, so the test asserts of each that the type checker accepts it
and that it does something else. Several are what the compiler once made. -/

open Firth.Elaborator
open Firth.Elaborator.StackEffect
open Firth.Interpreter
open Firth.Agent

private def fail (message : String) : IO α := throw <| IO.userError message

private def config : PipelineConfig :=
  { erasureEnv := Elaborate.gammaErasure, typingEnv := Elaborate.gammaTyping }

private def int (value : Int) : Value := .literal (.int value)

private def text (text : String) : Value := .literal (.text text.toUTF8.toList)

/-- The `World` once `written` is on standard output. -/
private def world (written : String) : Value :=
  .world { stdin := [], args := [], files := [], stdout := .ofBytes written.toUTF8.toList, stderr := .ofBytes [] }

/-- `[ 1 prim + ]`, as a value. -/
private def increment : Value :=
  .quotation (.cons (.lit (.int 1)) (.cons (.prim (.ofSurface "+")) .empty)) .many

/-! ## Erased programs, written out

An erased program is written as its atoms, `roll2` for `roll 2`. An atom has the
place of the next item of the source that is written like it. One that erasure
put in has the place of another item, given after `@`: `swap@i` is at the first
`i`, `swap@i@2` at the second, `drop@{i}` where `i` is bound and `quote@[` at the
first quotation. `[@i swap ]` is a quotation at `i`. -/

/-- The items of a body in the order of the source, each by its text. -/
private partial def places : List Item → List (String × Span) := List.flatMap fun
  | .literal literal span => match dataLiteral literal.value with
      | some (.int value) => [(toString value, span)]
      | some (.bool value) => [(toString value, span)]
      | _ => [("", span)]
  | .word name span | .atom name span | .primitive name span => [(name, span)]
  | .quotation body span => ("[", span) :: places body
  | .locals names body _ => names.map (fun name => ("{" ++ name.name ++ "}", name.span)) ++ places body
  | .matchOn .. => []

private def atomOf (text : String) : Atom :=
  let numbered (mark : String) := if text.startsWith mark then (text.drop mark.length).toNat? else none
  match text, numbered "roll", numbered "pick", text.toInt? with
  | _, some depth, _, _ => .roll depth
  | _, _, some depth, _ => .pick depth
  | _, _, _, some value => .lit (.int value)
  | "true", _, _, _ => .lit (.bool true)
  | "false", _, _, _ => .lit (.bool false)
  | "dup", _, _, _ => .dup
  | "drop", _, _, _ => .drop
  | "swap", _, _, _ => .swap
  | "quote", _, _, _ => .quote
  | "compose", _, _, _ => .compose
  | "call", _, _, _ => .call
  | "dip", _, _, _ => .dip
  | "if", _, _, _ => .ifThenElse
  | _, _, _, _ => if ["+", "-", "<", "io.write-out"].contains text then .prim (.ofSurface text) else .word text

/-- Reads atoms up to a `]` or the end. `used` counts the items of each text that
have their atom. -/
private partial def readErased (items : List (String × Span)) (tokens : List String)
    (used : List String) : Except String (KernelProgram × List String × List String) := do
  let token :: rest := tokens | return ([], [], used)
  if token == "]" then return ([], rest, used)
  let (text, place, count, used) := match token.splitOn "@" with
    | [text, place, count] => (text, place, count.toNat?.getD 1, used)
    | [text, place] => (text, place, 1, used)
    | _ => (token, token, used.count token + 1, token :: used)
  let some span := (items.filter (·.1 == place))[count - 1]?.map (·.2)
    | throw s!"the source has no {place} number {count}, for {token}"
  let (atom, rest, used) ← if text == "[" then do
      let (body, rest, used) ← readErased items rest used
      pure (locatedQuotation span body, rest, used)
    else pure (located span (atomOf text), rest, used)
  let (program, rest, used) ← readErased items rest used
  pure (atom :: program, rest, used)

/-! ## The words -/

private def library : String :=
  "variant Shape { round flat }\n" ++
  ": inc (forall ρ; ρ x:Int -- ρ y:Int) 1 prim + ;\n" ++
  ": ap (forall ρ ρ2; ρ f:[ ρ -- ρ2 ] -- ρ2) call ;\n" ++
  ": less (forall ρ ρ2; ρ f:[ ρ -- ρ2 z:Int ] -- ρ2) call drop ;\n" ++
  ": chain (forall ρ ρ2 ρ3; ρ f:[ ρ -- ρ2 ] g:[ ρ2 -- ρ3 ] -- ρ3) swap dip call ;\n" ++
  ": both (forall ρ; ρ f:[ ρ -- ρ ] g:[ ρ -- ρ ] -- ρ) locals { f g } { f call g call } ;\n" ++
  ": flip (forall ρ T U; ρ x:T y:U -- ρ y:U x:T) swap ;\n" ++
  ": stop (forall ρ ρ2; ρ -- ρ2) stop ;\n" ++
  ": with (forall ρ ρ2; ρ f:[ ρ -- ρ2 ] g:[ ρ2 -- ρ2 ] -- ρ2 h:[ ρ2 -- ρ2 ]) swap dip ;\n" ++
  ": keep (forall ρ ρ2 ρ3; ρ f:[ ρ2 -- ρ3 ] -- ρ g:[ ρ2 -- ρ3 ]) ;\n" ++
  ": tie (forall ρ ρ2 ρ3 ρ4; ρ f:[ ρ2 -- ρ3 ] g:[ ρ2 -- ρ4 ] -- ρ) drop drop ;\n" ++
  ": runner (forall ρ ρ2; ρ -- ρ h:[ ρ2 k:[ ρ2 -- ρ2 ] -- ρ2 ]) [ call ] ;\n"

private structure Case where
  /-- What the word's effect binds, and its values. -/
  binds : String := "ρ"
  takes : String
  leaves : String
  /-- The row that its values are left on. -/
  onto : String := "ρ"
  body : String
  stack : List Value
  /-- What the source means on `stack`: what it leaves, or `none` where a
  primitive has to fault. -/
  answer : Option (List Value)
  right : List String
  /-- Wrong programs, each with the start of the reason to refuse it. -/
  wrong : List (String × String)

private def cases : List Case := [
  -- 1. A use finds its own binding: the 2 and not the 9.
  { takes := "i:Int", leaves := "r:Int s:Int", body := "locals { i } { 9 [ 8 ] ap locals { a b } { i b } }"
    stack := [int 2], answer := some [int 2, int 8]
    right := ["9 [ 8 ] ap roll2@i swap@b roll2@{a} drop@{a}"]
    wrong := [("9 [ 8 ] ap swap@i swap@b roll2@{a} drop@{a}", "the use of i reads another place")] },
  { takes := "i:Int", leaves := "r:Int s:Int", body := "locals { i } { 9 i prim - i }"
    stack := [int 2], answer := some [int 7, int 2]
    right := ["9 pick1@i - swap@i@2"]
    wrong := [("9 dup@i - swap@i@2", "the use of i reads another place")] },
  { takes := "a:Int b:Int", leaves := "r:Int", body := "locals { a b } { [ a b prim - ] call }"
    stack := [int 9, int 2], answer := some [int 7]
    right := ["swap@[ quote@[ swap@[ quote@[ compose@[ [ swap@a swap@b - ] compose@[ call"]
    wrong := [("swap@[ quote@[ swap@[ quote@[ compose@[ [ swap@a - ] compose@[ call",
      "the use of b reads another place")] },
  -- The `World`, held by a local, moves to where it is used. This writes `b`.
  { takes := "a:Text b:Text w:World^linear", leaves := "a:Text w:World^linear"
    body := "locals { b w } { w b prim io.write-out }"
    stack := [text "a", text "b", world ""], answer := some [text "a", world "b"]
    right := ["swap@b io.write-out"]
    wrong := [("roll2@b io.write-out", "the use of b reads another place")] },
  -- An operation takes no local: `swap`, a generic word, a quotation for which any type will do,
  -- a word that drops what its quotation leaves (the local for the 5), and a
  -- quotation that a word returned.
  { takes := "a:Int b:Int i:Int", leaves := "r:Int s:Int t:Int", body := "locals { i } { swap i }"
    stack := [int 1, int 2, int 3], answer := some [int 2, int 1, int 3]
    right := ["[@swap swap ] dip@swap"]
    wrong := [("swap swap@i", "it reaches local i")] },
  { binds := "ρ T", takes := "a:T b:T i:T", leaves := "r:T s:T t:T", body := "locals { i } { flip i }"
    stack := [int 1, int 2, int 3], answer := some [int 2, int 1, int 3]
    right := ["[@flip flip ] dip@flip"]
    wrong := [("flip swap@i", "it reaches local i")] },
  { takes := "a:Int b:Int i:Int", leaves := "r:Int s:Int t:Int", body := "locals { i } { [ swap ] call i }"
    stack := [int 1, int 2, int 3], answer := some [int 2, int 1, int 3]
    right := ["[ swap ] swap@call [@call call ] dip@call"]
    wrong := [("[ swap ] call swap@i", "it reaches local i")] },
  { takes := "a:Int b:Int i:Int", leaves := "r:Int s:Int", body := "locals { i } { [ ] less i }"
    stack := [int 4, int 5, int 2], answer := some [int 4, int 2]
    right := ["[ ] swap@less [@less less ] dip@less"]
    wrong := [("[ ] less", "it reaches local i")] },
  { takes := "a:Int i:Int", leaves := "r:Int s:Int", body := "locals { i } { [ 1 prim + ] runner call i }"
    stack := [int 4, int 2], answer := some [int 5, int 2]
    right := ["[ 1 + ] runner roll2@call [@call call ] dip@call"]
    wrong := [("[ 1 + ] runner call", "it reaches local i")] },
  -- What a quotation takes before it stops counts too, though the other one that
  -- the `if` chooses from takes nothing: this one adds 1 to the largest `Int`.
  { takes := "a:Int b:Int i:Int c:Bool", leaves := "r:Int s:Int t:Int"
    body := "locals { i c } { c [ [ prim + stop ] ] [ [ ] ] if ap i }"
    stack := [int 9223372036854775807, int 1, int (-5), .literal (.bool true)], answer := none
    right := ["[ [ + stop ] ] [ [ ] ] if swap@ap [@ap ap ] dip@ap"]
    wrong := [("[ [ + stop ] ] [ [ ] ] if ap", "it reaches local i")] },
  { takes := "a:Int b:Int i:Int c:Bool", leaves := "r:Int s:Int t:Int"
    body := "locals { i c } { c [ prim + stop ] [ ] locals { f g } { [ f g if ] } ap i }"
    stack := [int 9223372036854775807, int 1, int (-5), .literal (.bool true)], answer := none
    right := []
    wrong := [("[ + stop ] [ ] swap@[@3 quote@[@3 swap@[@3 quote@[@3 compose@[@3 [ swap@f swap@g if ] compose@[@3 ap",
      "it reaches local i")] },
  -- A quotation that runs again within its own run: `x` is 7 and then 5, and one
  -- run may not find the other's. It leaves the 5 on the stack, or hands the
  -- stack with it to a quotation that it was given.
  { takes := "", leaves := "r:Int"
    body := "[ locals { f x c } { c [ f call ] [ ] if x } ] locals { a } { [ [ stop ] 5 false a call drop ] 7 true a call }"
    stack := [], answer := some [int 7]
    right := []
    wrong := [("[ [ drop@{x} call ] [ swap@{f} drop@{f} ] if dup@x ] dup@[@4 quote@[@4 " ++
      "[ [ stop ] 5 false roll3@a call drop ] compose@[@4 7 true roll3@a@2 call swap@{x} drop@{x}",
      "local x is in the type of a value from outside")] },
  { takes := "", leaves := "r:Int"
    body := "[ locals { f g c x } { c [ f call drop ] [ ] if x g call } ] " ++
      "locals { a } { [ [ stop ] [ ] false 5 a call ] [ ] true 7 a call }"
    stack := [], answer := some [int 7]
    right := []
    wrong := [("[ swap@c [ drop@{x} swap@f swap@call [@call call ] dip@call " ++
      "[@drop drop ] dip@drop ] [ roll2@{f} drop@{f} swap@if ] if pick1@x swap@g call ] dup@[@4 quote@[@4 " ++
      "[ [ stop ] [ ] false 5 roll4@a call ] compose@[@4 [ ] true 7 roll4@a@2 call swap@{x} drop@{x}",
      "local x is in the type of a value from outside")] },
  -- But one that a word returned may run with `x` below, where it fits any stack.
  { takes := "", leaves := "r:Int", body := "[ ] keep locals { h } { 7 [ locals { x } { h call x } ] call }"
    stack := [], answer := some [int 7]
    right := ["[ ] keep 7 swap@[@2 quote@[@2 [ call ] compose@[@2 call"], wrong := [] },
  { takes := "", leaves := "r:Int", body := "[ [ ] ] call locals { h } { 7 [ locals { x } { h call x } ] call }"
    stack := [], answer := some [int 7]
    right := ["[ [ ] ] call 7 swap@[@3 quote@[@3 [ call ] compose@[@3 call"], wrong := [] },
  -- These reach nothing, though a word returned one of the quotations.
  { takes := "i:Int c:Bool", leaves := "r:Int s:Int"
    body := "locals { i c } { 5 c [ [ ] ] [ [ ] [ ] with ] if ap i }"
    stack := [int 4, .literal (.bool false)], answer := some [int 5, int 4]
    right := ["5 swap@c [ [ ] ] [ [ ] [ ] with ] if ap swap@i"], wrong := [] },
  { takes := "i:Int", leaves := "r:Int s:Int", body := "locals { i } { 5 [ [ ] [ ] with ] ap ap i }"
    stack := [int 4], answer := some [int 5, int 4]
    right := ["5 [ [ ] [ ] with ] ap ap swap@i"], wrong := [] },
  { takes := "a:Int b:Int c:Int", leaves := "r:Int s:Int t:Int"
    body := "locals { a b c } { [ true [ ] [ stop 75 ] if ] ap c a b }"
    stack := [int 1, int 2, int 3], answer := some [int 3, int 1, int 2]
    right := ["[ true [ ] [ stop 75 ] if ] ap roll2@a roll2@b"], wrong := [] },
  -- Nor does it matter that a branch that stops has no stack to agree on.
  { takes := "a:Int b:Int i:Int c:Bool", leaves := "r:Int s:Int t:Int"
    body := "locals { i c } { c [ prim + stop ] [ ] if i }"
    stack := [int 9223372036854775807, int 1, int (-5), .literal (.bool true)], answer := none
    right := ["[ [@+ + ] dip@+ [@stop stop ] dip@stop ] [ ] if"]
    wrong := [("[ + stop ] [ ] if", "it reaches local i")] },
  -- What follows the call that stops is not run, and what comes before it is.
  { takes := "x:Int y:Int b:Int c:Int", leaves := "r:Int s:Int t:Int"
    body := "locals { b c } { c true [ drop drop ] [ stop drop drop ] if b c }"
    stack := [int 1, int 2, int 3, int 4], answer := some [int 1, int 3, int 4]
    right := ["dup@c true [ drop [@drop@2 [@drop@2 drop ] dip@drop@2 ] dip@drop@2 ] " ++
      "[ stop drop [@drop@4 [@drop@4 drop ] dip@drop@4 ] dip@drop@4 ] if swap@b swap@c@2"]
    wrong := [] },
  { takes := "a:Int b:Int i:Int c:Bool", leaves := "r:Int s:Int t:Int"
    body := "locals { i c } { c [ prim + stop drop ] [ ] if i }"
    stack := [int 9223372036854775807, int 1, int (-5), .literal (.bool true)], answer := none
    right := ["[ + stop drop ] [ ] roll3@if [@if if ] dip@if"]
    wrong := [("[ + stop drop ] [ ] if", "it reaches local i")] },
  -- The same in the word itself, where what follows may be erasure's drop of `i`.
  { takes := "a:Int b:Int i:Int", leaves := "r:Int", body := "locals { i } { prim + stop i }"
    stack := [int 9223372036854775807, int 1, int (-5)], answer := none
    right := ["[@+ + ] dip@+ stop"]
    wrong := [("+ stop", "it reaches local i")] },
  { takes := "a:Int b:Int i:Int", leaves := "r:Int", body := "locals { i } { prim + [ stop ] call }"
    stack := [int 9223372036854775807, int 1, int (-5)], answer := none
    right := ["[@+ + ] dip@+ [ stop ] call drop@{i}"]
    wrong := [("+ [ stop ] call drop@{i}", "it reaches local i")] },
  -- 2. The moves at the end of a branch take the local past the 1 and the 2, and
  -- leave those in their order.
  { takes := "d:Int", leaves := "r:Int s:Int t:Int", body := "locals { d } { d 19 prim < [ 1 2 ] [ 3 4 ] if d }"
    stack := [int 5], answer := some [int 1, int 2, int 5]
    right := ["dup@d 19 < [ 1 2 roll2@if ] [ 3 4 roll2@if ] if", "dup@d 19 < [ 1 2 ] [ 3 4 ] if roll2@d@2"]
    wrong := [("dup@d 19 < [ 1 2 swap@if roll2@if ] [ 3 4 roll2@if ] if",
      "the values are left in another order")] },
  -- 3. An operation beneath values that are put aside reaches only what is below
  -- them. `both` runs `[ prim + 3 ]`, which takes the 8 put aside.
  -- There is no right program to give: the type checker gives the copies of `q`
  -- one type, and they run on two stacks.
  { takes := "", leaves := "r:Int s:Int t:Int"
    body := "[ 1 prim + ] locals { q } { [ [ 730 ] [ call ] call ] ap 7 q call 5 q [ [ prim + 3 ] [ call ] call ] both }"
    stack := [], answer := some [int 730, int 14, int 3]
    right := []
    wrong := [("[ 1 + ] [ [ 730 ] [ call ] call ] swap@ap [@ap ap ] dip@ap 7 pick1@q roll2@call@3 " ++
      "[@call@3 call ] dip@call@3 5 swap@q@2 [ [ + 3 ] [ call ] call ] " ++
      "roll3@both [@both both ] dip@both swap@both",
      "it reaches the values below those put aside for it")] },
  -- No local is misread here. `call` runs `prim +` on 10 and 30 for 20 and 30.
  { takes := "a:Int b:Int q:[ ρ x:Int -- ρ y:Int ]", leaves := "a:Int b:Int q:[ ρ x:Int -- ρ y:Int ] r:Int s:Int"
    body := "[ [ 10 20 30 [ prim + ] 0 ] [ call ] call ] call drop call"
    stack := [int 1, int 2, increment], answer := some [int 1, int 2, increment, int 10, int 50]
    right := ["[ [ 10 20 30 [ + ] 0 ] [ call ] call ] call drop call"]
    wrong := [("[ [ 10 20 30 [ + ] 0 ] [ call ] call ] call drop roll2@call@4 [@call@4 call ] dip@call@4 swap@call@4",
      "it reaches the values below those put aside for it")] },
  -- The values put aside, and what is left, go back in their order.
  { takes := "", leaves := "r:Int s:Int t:Int", body := "1 2 3 inc", stack := [], answer := some [int 1, int 2, int 4]
    right := ["1 2 3 inc", "1 2 3 roll2@inc roll2@inc [@inc [@inc inc ] dip@inc ] dip@inc roll2@inc"]
    wrong := [
      ("1 2 3 roll2@inc swap@inc [@inc [@inc inc ] dip@inc ] dip@inc roll2@inc", "values were not put aside as one"),
      ("1 2 3 roll2@inc roll2@inc [@inc [@inc inc ] dip@inc ] dip@inc swap@inc", "what it left was not put back")] },
  -- In a quotation, a value it is given may reach what lies below the 5.
  { takes := "a:Int", leaves := "r:Int s:Int", body := "[ 1 prim + ] [ locals { f } { 5 f call } ] call"
    stack := [int 1], answer := some [int 1, int 6]
    right := ["[ 1 + ] [ 5 swap@f call ] call"]
    wrong := [("[ 1 + ] [ 5 swap@f swap@call [@call call ] dip@call ] call", "a value given to the quotation is tied")] },
  { takes := "a:Int", leaves := "r:Int s:Int"
    body := "[ 1 prim + ] [ 2 prim + ] [ locals { f g } { f call 5 g call } ] call"
    stack := [int 1], answer := some [int 2, int 7]
    right := ["[ 1 + ] [ 2 + ] [ swap@f swap@call [@call call ] dip@call 5 swap@g call ] call"]
    wrong := [("[ 1 + ] [ 2 + ] [ swap@f swap@call [@call call ] dip@call 5 swap@g " ++
      "swap@call@2 [@call@2 call ] dip@call@2 ] call", "a value given to the quotation is tied")] },
  { takes := "a:Int", leaves := "r:Int s:Int t:Int", body := "[ 1 prim + ] [ locals { f } { 5 6 f call } ] call"
    stack := [int 1], answer := some [int 1, int 5, int 7]
    right := ["[ 1 + ] [ 5 6 roll2@f call ] call"]
    wrong := [("[ 1 + ] [ 5 6 roll2@f swap@call [@call call ] dip@call ] call",
      "a value given to the quotation is tied")] },
  -- So may one that is tied to it by a quotation from outside, which `h` is.
  { takes := "a:Int", leaves := "r:Int s:Int"
    body := "[ ] keep locals { h } { [ 1 prim + ] [ locals { f } { h call 5 f call } ] call }"
    stack := [int 10], answer := some [int 10, int 6]
    right := ["[ ] keep [ 1 + ] swap@[@3 quote@[@3 [ call 5 swap@f call ] compose@[@3 call"]
    wrong := [("[ ] keep [ 1 + ] swap@[@3 quote@[@3 [ swap@call [@call call ] dip@call " ++
      "5 swap@f swap@call@2 [@call@2 call ] dip@call@2 ] compose@[@3 call", "a value given to the quotation is tied")] },
  { takes := "a:Int", leaves := "r:Int s:Int"
    body := "[ ] keep locals { h } { [ 1 prim + ] [ locals { f } { 5 f h tie f call } ] call }"
    stack := [int 10], answer := some [int 10, int 6]
    right := []
    wrong := [("[ ] keep [ 1 + ] swap@[@3 quote@[@3 [ 5 pick2@f roll2@h tie " ++
      "swap@f@2 swap@call [@call call ] dip@call ] compose@[@3 call", "a value given to the quotation is tied")] },
  { takes := "a:Int", leaves := "r:Int s:Int t:Int"
    body := "[ 7 ] [ ] compose locals { h } { [ 1 prim + 7 ] [ locals { f } { true [ f ] [ h ] if drop 5 f call } ] call }"
    stack := [int 10], answer := some [int 10, int 6, int 7]
    right := []
    wrong := [("[ 7 ] [ ] compose [ 1 + 7 ] swap@[@4 quote@[@4 [ true [ drop@[@4 dup@f ] [ ] if drop " ++
      "5 swap@f@2 swap@call [@call call ] dip@call swap@call ] compose@[@4 call",
      "a value given to the quotation is tied")] },
  -- The same through a quotation that takes it along.
  { takes := "a:Int", leaves := "r:Int s:Int"
    body := "[ 1 prim + ] [ locals { f } { [ f call ] locals { q } { 5 q call } } ] call"
    stack := [int 1], answer := some [int 1, int 6]
    right := ["[ 1 + ] [ quote@[@3 [ call ] compose@[@3 5 swap@q call ] call"]
    wrong := [("[ 1 + ] [ quote@[@3 [ call ] compose@[@3 5 swap@q swap@call@2 [@call@2 call ] dip@call@2 ] call",
      "a value given to the quotation is tied")] },
  { takes := "a:Int", leaves := "r:Int s:Int", body := "[ 1 prim + ] [ locals { f } { [ 5 f call ] call } ] call"
    stack := [int 1], answer := some [int 1, int 6]
    right := ["[ 1 + ] [ quote@[@3 [ 5 swap@f call ] compose@[@3 call ] call"]
    wrong := [("[ 1 + ] [ quote@[@3 [ 5 swap@f swap@call [@call call ] dip@call ] compose@[@3 call ] call",
      "a value given to the quotation is tied")] },
  -- Or it may leave more than its type tells: a 7 or a 1 that belongs above the 5.
  { takes := "h:[ ρ -- ρ ]", leaves := "r:Int s:Int"
    body := "locals { h } { [ 7 ] [ locals { f } { h call 5 f call } ] call }"
    stack := [.quotation .empty .many], answer := some [int 5, int 7]
    right := []
    wrong := [("[ 7 ] swap@[@2 quote@[@2 [ swap@call [@call call ] dip@call " ++
      "5 swap@f swap@call@2 [@call@2 call ] dip@call@2 ] compose@[@2 call", "a value given to the quotation is tied")] },
  { takes := "h:[ ρ -- ρ ]", leaves := "r:Int"
    body := "locals { h } { [ 7 ] [ locals { f } { h call 5 f call prim - } ] call }"
    stack := [.quotation .empty .many], answer := some [int (-2)]
    right := []
    wrong := [("[ 7 ] swap@[@2 quote@[@2 [ swap@call [@call call ] dip@call " ++
      "5 swap@f swap@call@2 [@call@2 call ] dip@call@2 - ] compose@[@2 call", "values were put aside above other values")] },
  { takes := "h:[ ρ -- ρ ]", leaves := "r:Int s:Int"
    body := "locals { h } { [ 1 ] [ locals { f } { f h tie 5 f call } ] call }"
    stack := [.quotation .empty .many], answer := some [int 5, int 1]
    right := []
    wrong := [("[ 1 ] swap@[@2 quote@[@2 [ pick1@f swap@h tie 5 swap@f@2 swap@call [@call call ] dip@call ] compose@[@2 call",
      "a value given to the quotation is tied")] },
  { takes := "a:Int", leaves := "r:Int s:Int t:Int"
    body := "[ 7 ] [ ] compose locals { h } { [ 1 prim + ] [ locals { f } { 5 h call f call } ] call }"
    stack := [int 10], answer := some [int 10, int 5, int 8]
    right := []
    wrong := ["roll2@call@2 roll2@call@2 [@call@2 [@call@2 call ] dip@call@2 ] dip@call@2",
        "roll2@call@2 [@call@2 call ] dip@call@2",
        "roll3@call@2 roll3@call@2 [@call@2 [@call@2 call ] dip@call@2 ] dip@call@2"].map fun framed =>
      (s!"[ 7 ] [ ] compose [ 1 + ] swap@[@4 quote@[@4 [ 5 swap@h call roll2@f {framed} ] compose@[@4 call",
        "a value given to the quotation is tied") },
  -- What a quotation reaches does not count where the word is given it at the
  -- caller's stack. At another nothing says what it means above the 5.
  { takes := "h:[ ρ -- ρ ]", leaves := "r:Int", body := "locals { h } { 5 h call }"
    stack := [int 1, increment], answer := some [int 2, int 5]
    right := ["5 swap@h swap@call [@call call ] dip@call"], wrong := [] },
  { binds := "ρ ρ2 ρ3", takes := "g:[ ρ -- ρ2 ] h:[ ρ2 -- ρ3 ]", leaves := "r:Int", onto := "ρ3"
    body := "locals { g h } { g call 5 h call }"
    stack := [.quotation (.cons (.lit (.int 10)) .empty) .many, increment], answer := some [int 10, int 6]
    right := []
    wrong := [("swap@g swap@call [@call call ] dip@call 5 swap@h swap@call@2 [@call@2 call ] dip@call@2",
      "values were put aside above a stack that is not the caller's")] },
  -- 4. Both branches leave the locals where the code after them looks.
  { takes := "d:Int", leaves := "r:Int s:Int t:Int", body := "locals { d } { d 19 prim < [ 1 2 ] [ 3 4 ] if d }"
    stack := [int 50], answer := some [int 3, int 4, int 50]
    right := []
    wrong := [("dup@d 19 < [ 1 2 roll2@if ] [ 3 4 roll2@if swap@if ] if", "it reaches local d")] },
  { takes := "a:Int b:Int", leaves := "r:Int s:Int", body := "locals { a b } { a 19 prim < [ ] [ ] if a b }"
    stack := [int 50, int 7], answer := some [int 50, int 7]
    right := ["pick1@a 19 < [ ] [ ] if swap@a@2 swap@b"]
    wrong := [("pick1@a 19 < [ ] [ swap@if ] if swap@a@2 swap@b", "one local lies where another is taken")] },
  -- A branch that never returns has no stack to agree on. One that leaves a stack
  -- known by a quotation it was given has: where `f` leaves the 5, `d` is on top.
  { takes := "x:Int y:Int z:Int", leaves := "r:Int s:Int t:Int u:Int"
    body := "locals { x y z } { true [ z ] [ stop ] if x y z }"
    stack := [int 1, int 2, int 3], answer := some [int 3, int 1, int 2, int 3]
    right := ["true [ dup@z ] [ [@stop [@stop [@stop stop ] dip@stop ] dip@stop ] dip@stop ] if roll3@x roll3@y roll3@z@2"]
    wrong := [] },
  { takes := "", leaves := "r:Int s:Int"
    body := "[ 5 ] 3 true [ locals { f d c } { c [ f call ] [ 7 ] if d } ] call"
    stack := [], answer := some [int 5, int 3]
    right := ["[ 5 ] 3 true [ [ swap@f swap@call [@call call ] dip@call ] " ++
      "[ swap@{f} drop@{f} 7 swap@if ] if ] call"]
    wrong := [("[ 5 ] 3 true [ [ swap@f swap@call [@call call ] dip@call ] " ++
      "[ swap@{f} drop@{f} 7 ] if swap@d ] call", "it reaches local d")] },
  -- One branch leaves a stack of unknown depth, in both orders.
  { takes := "d:Int", leaves := "r:Int s:Int t:Int"
    body := "locals { d } { d 19 prim < [ 1 2 ] [ [ 5 ] [ [ 7 ] ] chain ap ] if d }"
    stack := [int 50], answer := some [int 5, int 7, int 50]
    right := ["dup@d 19 < [ 1 2 roll2@if ] [ [ 5 ] [ [ 7 ] ] roll2@chain [@chain chain ] dip@chain [@ap ap ] dip@ap ] if"]
    wrong := [("dup@d 19 < [ 1 2 ] [ [ 5 ] [ [ 7 ] ] chain roll2@ap [@ap ap ] dip@ap ] if roll2@d@2",
      "it reaches local d")] },
  { takes := "d:Int", leaves := "r:Int s:Int t:Int"
    body := "locals { d } { d 19 prim < [ [ 5 ] [ [ 7 ] ] chain ap ] [ 1 2 ] if d }"
    stack := [int 5], answer := some [int 5, int 7, int 5]
    right := ["dup@d 19 < [ [ 5 ] [ [ 7 ] ] roll2@chain [@chain chain ] dip@chain [@ap ap ] dip@ap ] [ 1 2 roll2@if ] if"]
    wrong := [("dup@d 19 < [ [ 5 ] [ [ 7 ] ] chain roll2@ap [@ap ap ] dip@ap ] [ 1 2 ] if roll2@d@2",
      "it reaches local d")] },
  -- The same with the arms of a `match`, which means an `if`.
  { takes := "d:Int", leaves := "r:Int s:Int t:Int"
    body := "locals { d } { Shape.flat Shape match { round [ 1 2 ] flat [ [ 5 ] [ [ 7 ] ] chain ap ] } d }"
    stack := [int 50], answer := some [int 5, int 7, int 50]
    right := ["Shape.flat dup Shape#case 1 < [ drop 1 2 roll2@if ] " ++
      "[ drop [ 5 ] [ [ 7 ] ] roll2@chain [@chain chain ] dip@chain [@ap ap ] dip@ap ] if"]
    wrong := [("Shape.flat dup Shape#case 1 < [ drop 1 2 ] " ++
      "[ drop [ 5 ] [ [ 7 ] ] chain roll2@ap [@ap ap ] dip@ap ] if roll2@d", "it reaches local d")] },
  -- The moves before an `if` keep the 1 and the 2 in their order.
  { takes := "c:Bool", leaves := "r:Int", body := "locals { c } { 1 2 c [ ] [ ] if prim - }"
    stack := [.literal (.bool true)], answer := some [int (-1)]
    right := ["1 2 roll2@c [ ] [ ] if -"]
    wrong := [("1 2 roll2@c swap@if roll2@if roll2@if [ ] [ ] if -", "the values are left in another order")] },
  -- What is left at the end is what the source leaves, and no local.
  { takes := "a:Int i:Int", leaves := "r:Int s:Int", body := "locals { i } { inc }"
    stack := [int 1, int 2], answer := some [int 2]
    right := []
    wrong := [("[@inc inc ] dip@inc", "it reaches local i")] },
  -- A stack that the word is given a name for is known, though not what is on it.
  { binds := "ρ ρ2", takes := "f:[ ρ -- ρ2 ] i:Int", leaves := "r:Int", onto := "ρ2"
    body := "locals { f i } { f ap 5 i prim - }"
    stack := [.quotation .empty .many, int 2], answer := some [int 3]
    right := ["swap@f swap@ap [@ap ap ] dip@ap 5 swap@i -"]
    wrong := [("swap@f swap@ap [@ap ap ] dip@ap 5 -", "the use of i reads another place")] },
  -- 5. Each item has its code, and all code its item.
  { takes := "", leaves := "r:Int", body := "1 2 prim - 3 prim +", stack := [], answer := some [int 2]
    right := ["1 2 - 3 +"]
    wrong := [
      ("1 2 +@- 3 +", "the erased code is not that of the item"),
      ("1 2 -", "the item has no erased code"),
      ("1 2 - 3 + 1@+ +@+", "erased code is left over")] }] ++
  -- 4. A call that returns is not taken for one that never does, however little the
  -- type of what it runs says of the stack: what follows it is checked.
  [ "[ ] keep call",
    "[ [ ] ] call call",
    "[ ] [ ] with call",
    "[ [ ] keep ] call call",
    "[ ] keep [ ] compose call",
    "[ ] keep dup tie",
    "1 2 < [ [ ] ] [ [ stop ] ] if call",
    "1 2 < [ ] keep [ stop ] keep if",
    "1 2 < [ ] [ stop ] if" ].map fun run =>
  { takes := "i:Int", leaves := "r:Int"
    body := s!"locals \{ i } \{ {run.replace "<" "prim <"} 5 i prim - }"
    stack := [int 2], answer := some [int 3]
    right := [s!"{run} 5 swap@i -"]
    wrong := [(s!"{run} 5 -", "the use of i reads another place")] }

/-! ## Which case guards which rule

The check has no switches, so this was found by hand on 2026-12-27: with the line
named here taken out of `PlacementCheck.lean`, or made laxer as said, the wrong
program beside it is passed. Do the same after a change to a rule.

| in | line | program passed without it |
|---|---|---|
| `use` | the local found is the one named | `9 dup@i - swap@i@2` |
| `value` | an operation takes no local | `swap swap@i` |
| `unify` | an unknown type is no local's (let it stand for one) | `[ swap ] call swap@i` |
| `quotation` | `namesNoLocal` | `[ [ drop@{x} call ] .. ] if dup@x ] dup@[@4 ..` |
| `unify` | one local is not another | `pick1@a 19 < [ ] [ swap@if ] if swap@a@2 swap@b` |
| `move` | `ordered` | `dup@d 19 < [ 1 2 swap@if roll2@if ] ..` |
| `unify` | `lower` | `[ 1 + ] [ 5 swap@f swap@call ..` |
| `copyAbove` | the level | `[ 1 + ] [ quote@[@3 [ call ] compose@[@3 5 swap@q swap@call@2 ..` |
| `operation` | `bare row` | `[ [ 10 20 30 [ + ] 0 ] [ call ] call ] call drop roll2@call@4 ..` |
| `operation` | `bare below` | `[ 7 ] swap@[@2 quote@[@2 [ ..` |
| `bare` | the row is the caller's | `swap@g swap@call [@call call ] dip@call 5 swap@h ..` |
| `operation` | the values put aside are moved as one | `1 2 3 roll2@inc swap@inc ..` |
| `operation` | what is left is put back above them | `.. dip@inc swap@inc` |
| `quotation` | no value given is tied to a frame's row | `[ 1 + ] [ 5 swap@f swap@call ..` |
| `quotation` | a row of the body around goes to that body | `[ 1 + ] [ quote@[@3 [ 5 swap@f swap@call ..` |
| `quotation` | a frame's row has no values | `[ 7 ] swap@[@2 quote@[@2 [ .. - ] compose@[@2 call` |
| `readBranches` | the moves before the `if` are ordered | `1 2 roll2@c swap@if roll2@if roll2@if ..` |
| `readBranches` | `join` | `dup@d 19 < [ 1 2 roll2@if ] [ 3 4 roll2@if swap@if ] if` |
| `returnsTo` | the level (say no of every unknown row) | `[ 5 ] 3 true [ .. ] [ swap@{f} drop@{f} 7 ] if swap@d ..` |
| `take` | the atom is that of the item | `1 2 +@- 3 +` |
| `within` | no code is left | `1 2 - 3 + 1@+ +@+` |
| `returnsTo` | a named row is known (say no of one that is not the caller's) | `swap@f swap@ap [@ap ap ] dip@ap 5 -` |
| `misplaced` | the stack at the end is the declared one | `[@inc inc ] dip@inc` |
| `step` | the limit | the last word that `runCompilerTest` wants refused |

These let no wrong program through that is known, and stay for another reason.
`unify` refuses a type that would hold itself: without that the check may not end.
`leaveLevel` keeps a row that one frame left from being taken for the own row of
the next, which would then not be looked at. `readClosure` asks of the values that a
quotation takes with it what `quotation` asks of those that it is given. And
`quotation` asks of every row whether a value given is tied to it, not only of the
body's own: `[ 7 ] [ ] compose [ 1 + 7 ] ..` was passed where it did not, but is
refused since `make` has each use of a value choose its type anew. `carriesBodies`
refuses a program whose places are not those of its code, which the reader above
cannot write.
-/

/-! ## Damage -/

/-- Each way to do one of these to an erased program, or to a quotation in it: a
move or copy from one place deeper or less deep, or left out, or made twice; two
atoms exchanged; an operation run beneath one or two values that lay under up to
two others, with up to two results brought back; and a frame taken off. -/
private partial def damaged : KernelProgram → List KernelProgram
  | [] => []
  | one :: rest =>
      let span := one.span
      let roll : Nat → Atom | 0 => .dup | 1 => .swap | depth => .roll depth
      let pick : Nat → Atom | 0 => .dup | depth => .pick depth
      let elsewhere := (match one.atom with
        | .swap => [roll 0, roll 2]
        | .roll depth => [roll (depth - 1), roll (depth + 1)]
        | .dup => [pick 1]
        | .pick depth => [pick (depth - 1), pick (depth + 1)]
        | _ => []).map fun atom => located span atom :: rest
      let times := match one.atom with
        | .swap | .roll _ | .dup | .pick _ | .drop | .dip => [rest, one :: one :: rest]
        | _ => []
      let exchanged := match rest with
        | next :: rest => [next :: one :: rest]
        | [] => []
      let framed := match one.atom with
        | .lit _ | .quotation _ => []
        | _ => [1, 2].flatMap fun aside => [0, 1, 2].flatMap fun taken => [0, 1, 2].map fun left =>
            let rolls (depth count : Nat) := (List.replicate count (focusProgram span depth)).flatten
            rolls (taken + aside - 1) aside ++ dipWrap span aside [one] ++ rolls (aside + left - 1) left ++ rest
      let unframed := match one, rest with
        | { atom := .quotation _, children, .. }, { atom := .dip, .. } :: rest => [children ++ rest]
        | _, _ => []
      let inside := match one.atom with
        | .quotation _ => (damaged one.children).map (locatedQuotation span · :: rest)
        | _ => []
      elsewhere ++ times ++ exchanged ++ framed ++ unframed ++ inside ++ (damaged rest).map (one :: ·)

/-- Checks one case. Returns how many of the right programs' damaged ones the type
checker accepts though they do something else, all of which have to be refused,
and what is wrong. -/
private def runCase (types : List DeclaredType) (typing : Env) (dictionary : Dictionary) (one : Case) : IO (Nat × List String) := do
  let source := s!"variant Shape \{ round flat }\n: t (forall {one.binds}; ρ {one.takes} -- {one.onto} {one.leaves}) {one.body} ;"
  let .success file := parse source | fail s!"{source} was not parsed"
  let .ok [word] := resolveNames file.declarations (fun name => (typing.word name).isSome)
    | fail s!"the names of {source} were not resolved"
  let .ok (body, _) := writeMatches types word.body | fail s!"a match of {source} was not written out"
  let .ok scheme := schemeIn typing word.effect | fail s!"{source} has no scheme"
  let erased (text : String) : IO KernelProgram := do
    match readErased (places body) (text.splitOn " ") [] with
    | .ok (program, [], _) => pure program
    | .ok (_, rest, _) => fail s!"{text}: {rest} is left"
    | .error reason => fail s!"{text}: {reason}"
  let means (program : KernelProgram) : Bool :=
    match run (standardGamma []) dictionary defaultCosts 1000
        { stack := one.stack.reverse, program := toProgram program } with
    | .terminal config _ _ => one.answer == some config.stack.reverse
    | .stuck .. => one.answer == none
    | .outOfFuel .. => false
  let typed (program : KernelProgram) := StackEffect.check typing scheme program word.effect.span
  let typeChecks (text : String) (program : KernelProgram) : IO Unit :=
    match typed program with
    | .ok _ => pure ()
    | .error diagnostic => fail s!"{text} is refused by the type checker: {diagnostic.code}"
  let check (program : KernelProgram) :=
    PlacementCheck.misplaced typing scheme body program word.effect.span
  let mut wrong := 0
  let mut faults : List String := []
  for text in one.right do
    let program ← erased text
    typeChecks text program
    unless means program do fail s!"{text}, taken to be right, does not do what {one.body} means"
    if let some refusal := check program then
      faults := faults ++ [s!"{text}, which is right, was refused: {refusal.reason}"]
    let mut passed := 0
    for program in damaged program do
      if (typed program).toOption.isSome && !means program then
        wrong := wrong + 1
        if (check program).isNone then passed := passed + 1
    if passed > 0 then faults := faults ++ [s!"{text}, damaged so that it is wrong, was passed in {passed} ways"]
  for (text, reason) in one.wrong do
    let program ← erased text
    typeChecks text program
    if means program then fail s!"{text}, taken to be wrong, does what {one.body} means"
    match check program with
    | none => faults := faults ++ [s!"{text}, which is wrong for {one.body}, was passed"]
    | some refusal => unless refusal.reason.startsWith reason do
        faults := faults ++ [s!"{text} was refused as `{refusal.reason}`, not `{reason}`"]
  pure (wrong, faults)

/-- The compiler makes the check. Both words here are right and refused: `q` fits
only the stack that still has the 5, and in the second the two quotations agree
only on one with the values of `a` and `i` below the 9. Then the ways out that
the report gives. -/
private def runCompilerTest : IO Unit := do
  let refused := library ++ ": w (forall ρ; ρ -- ρ r:Int) 5 [ ] [ ] with locals { d q } { q call d } ;"
  match elaborateWith config refused with
  | .failure [.misplaced "w" { name := some "d", span, .. }] =>
      let text := String.ofList (((refused.splitOn "\n").getLastD "").toList.drop (span.start.column - 1) |>.take 4)
      unless text == "call" do fail s!"the report is at `{text}`, not at the `call`"
  | .failure reports => fail s!"the word was refused otherwise: {repr reports}"
  | .success _ => fail "the word was not refused as misplaced"
  -- Right words of the kinds that the report names, each refused, with what it says
  -- to write in place of it.
  let words := library ++
    ": prep (forall ρ ρ2; ρ f:[ ρ x:Int -- ρ2 ] -- ρ g:[ ρ -- ρ2 ]) [ 7 ] swap compose ;\n" ++
    ": tee (forall ρ ρ2; ρ f:[ ρ -- ρ2 ] -- ρ2 g:[ ρ -- ρ2 ]) locals { f } { f ap f } ;\n" ++
    ": calls (forall ρ; ρ -- ρ) " ++ String.join (List.replicate 1000 "[ ] call ") ++ ";\n"
  let many := String.join (List.replicate 2000 "[ ] ")
  for (effect, right, others) in [
      ("ρ; ρ -- ρ r:Int", "5 [ ] [ ] with locals { d q } { q call d }",
        ["5 [ ] [ ] with call", "5 locals { d } { [ ] call d }"]),
      ("ρ; ρ a:Int i:Int -- ρ a:Int i:Int",
        "locals { i } { 9 2 1 prim < [ [ drop ] prep ] [ [ locals { p q } { p q } ] ] if drop drop i }",
        ["locals { i } { 9 2 1 prim < [ [ 7 drop ] ] [ [ locals { p q } { p q } ] ] if drop drop i }"]),
      ("ρ; ρ a:Int -- ρ a:Int", "[ 1 prim + ] [ call [ ] tee ap ] call",
        ["[ 1 prim + ] [ locals { f } { f ap [ ] tee ap } ] call"]),
      ("ρ; ρ a:Int -- ρ a:Int", "[ 1 prim + ] [ [ ] tee ap ap ] call",
        ["[ 1 prim + ] [ locals { f } { [ ] tee ap f ap } ] call"]),
      ("ρ; ρ a:Int -- ρ r:Int", "[ locals { x } { [ stop ] call x } ] call",
        ["[ locals { x } { x drop [ stop ] call } ] call"]),
      ("ρ; ρ a:Int -- ρ", "[ locals { x } { [ stop ] call } ] call",
        ["[ locals { x } { x drop [ stop ] call } ] call"]),
      ("ρ; ρ -- ρ", many ++ String.join (List.replicate 1000 "[ ] call ") ++ "stop", [many ++ "calls stop"])] do
    let compiled (body : String) := elaborateWith config s!"{words}: w (forall {effect}) {body} ;"
    match compiled right with
    | .failure [.misplaced "w" _] => pure ()
    | .failure reports => fail s!"{right.take 100} was refused otherwise: {(toString (repr reports)).take 1000}"
    | .success _ => fail s!"{right.take 100} was not refused as misplaced"
    for other in others do
      if let .failure reports := compiled other then
        fail s!"{other.take 100} was refused: {(toString (repr reports)).take 1000}"
  -- What follows a call that never returns is not checked in the word itself, nor
  -- in a `locals` block of it, erasure's drop of a local included.
  for body in ["5 locals { d } { [ stop ] call d }", "5 6 locals { d e } { e [ drop stop ] call }",
      "5 true locals { d c } { c [ stop ] [ d drop stop ] if d }"] do
    if let .failure reports := elaborateWith config s!"{library}: w (forall ρ; ρ -- ρ r:Int) {body} ;" then
      fail s!"{body} was refused: {repr reports}"

def main : IO Unit := do
  let .success program := elaborateWith config library | fail "the library was refused"
  let generated := program.types.flatMap generatedWords
  let typing : Env := { config.typingEnv with
    word := fun name => match program.words.find? (·.name == name), generated.find? (·.name == name) with
      | some word, _ => some word.scheme
      | _, some word => (schemeOfEffect word.effect).toOption
      | _, _ => none }
  let dictionary : Dictionary := fun name =>
    let body : Option Firth.Interpreter.Program := match name with
      -- A `Shape` is the number of its case here.
      | "Shape.flat" => some (.cons (.lit (.int 1)) .empty)
      | "Shape#case" => some .empty
      | _ => (program.words.find? (·.name == name)).map (toProgram ·.program)
    body.map ({ type := { rowVariables := ["ρ"], input := .row "ρ", output := .row "ρ" }, body := · })
  let results ← cases.mapM (runCase program.types typing dictionary)
  let faults := results.flatMap (·.2)
  unless faults.isEmpty do fail ("\n".intercalate faults)
  let wrong := (results.map (·.1)).sum
  runCompilerTest
  IO.println s!"placement: {(cases.map (·.wrong.length)).sum} wrong programs refused, {(cases.map (·.right.length)).sum} right ones passed, {wrong} damaged ones refused"
