import compiler.Firth.TargetSemantics

/-! Examples for `TargetSemantics.lean`, with expected results worked out by
hand from `src/runtime/vm/target-spec.md` §4 and §5, not from the code under
test. Each one fails the build if the semantics disagrees.

Costs are written `total/kernel`: one unit per instruction and per word entry,
kernel cost 0 for `PUSH_CAPTURE` and word entries. -/

namespace Firth.Compiler.TargetSemanticsExamples
open Firth.Compiler.Target Firth.Compiler.TargetSemantics

/-- An item is shown without its type; a sequence says its own. -/
partial def renderData : Firth.Interpreter.Literal → String
  | .int value => toString value
  | .bool value => toString value
  | .unit => "unit"
  | .text bytes => s!"text{bytes}"
  | .seq element items => s!"{element.render}{items.map renderData}"
  | .node type case fields => s!"{type}.{case}[{", ".intercalate (fields.map renderData)}]"

def render : Value → String
  | .int value => toString value
  | .bool value => toString value
  | .world _ => "world"
  | .quotation .. => "quotation"
  | .data literal => renderData literal
  | .primitiveValue tag bytes => s!"primitive{tag}:{bytes.size}"
  | .bytes bytes => s!"bytes:{bytes.size}"

/-- A run's result: status, stack bottom to top, cost `total/kernel`. -/
def summary : Outcome → String
  | .halted stack machine =>
      s!"halted {stack.reverse.map render} {machine.cost.total}/{machine.cost.kernel}"
  | .trapped trap machine =>
      s!"{trap.code}{if trap.subcode.isEmpty then "" else "/" ++ trap.subcode} " ++
        s!"{machine.stack.reverse.map render} {machine.cost.total}/{machine.cost.kernel}"
  | .outOfBound _ => "out-of-bound"

/-- A text literal with these bytes. -/
def txt (bytes : List UInt8) : Value := .data (.text bytes)

def word (name : String) (code : List Instruction) : WordEntry :=
  { name, erasedWordType := "", code, kernelEvidenceDigest := .empty,
    refinementEvidenceDigest := .empty, generation := 0 }

/-- Runs `code` as the word `main` beside `words`, on `stack` (bottom to top). -/
def runMain (code : List Instruction) (stack : List Value := []) (fuel : Nat := 100000)
    (words : List WordEntry := []) : String :=
  summary (execute [] (word "main" code :: words) "main" stack.reverse fuel)

-- `2 3 +`: three instructions.
#guard runMain [.pushLiteral (.int 2), .pushLiteral (.int 3), .prim (.int .add)] == "halted [5] 3/3"

-- Out of fuel before the third instruction: it is not charged.
#guard runMain [.pushLiteral (.int 2), .pushLiteral (.int 3), .prim (.int .add)] (fuel := 2) ==
  "fuel-exhausted [2, 3] 2/2"

-- A failed validation is not charged.
#guard runMain [.drop] == "stack-fault [] 0/0"
#guard runMain [.pushLiteral (.int 1), .call] == "type-fault [1] 1/1"

-- A primitive fault after validation keeps its charge and leaves the operands.
#guard runMain [.pushLiteral (.int (2 ^ 62)), .dup, .prim (.int .add)] ==
  "primitive-fault [4611686018427387904, 4611686018427387904] 3/3"
#guard runMain [.pushLiteral (.int 7), .pushLiteral (.int 0), .prim (.int .div)] ==
  "primitive-fault [7, 0] 3/3"

#guard runMain [.prim (.named "noSuchPrimitive")] == "unknown-primitive [] 0/0"

-- An unknown word is charged as an instruction but not as an entry.
#guard runMain [.callWord "absent"] == "unknown-word [] 1/1"

-- `1 2 [10 +] dip`: the quotation runs below the protected 2.
#guard runMain [.pushLiteral (.int 1), .pushLiteral (.int 2),
    .pushQuote [.pushLiteral (.int 10), .prim (.int .add)] [] [], .dip] == "halted [11, 2] 6/6"

-- `7 quote call`: the capture is pushed back at kernel cost 0.
#guard runMain [.pushLiteral (.int 7), .quote, .call] == "halted [7] 4/3"

-- `1 quote 2 quote compose call`: the right half's capture index is rebased.
#guard runMain [.pushLiteral (.int 1), .quote, .pushLiteral (.int 2), .quote, .compose, .call] ==
  "halted [1, 2] 8/6"

-- `true [1] [2] if` and `false [1] [2] if`.
#guard runMain [.pushLiteral (.bool true), .pushQuote [.pushLiteral (.int 1)] [] [],
    .pushQuote [.pushLiteral (.int 2)] [] [], .ifThenElse] == "halted [1] 5/5"
#guard runMain [.pushLiteral (.bool false), .pushQuote [.pushLiteral (.int 1)] [] [],
    .pushQuote [.pushLiteral (.int 2)] [] [], .ifThenElse] == "halted [2] 5/5"

-- Sequences: `seq-int.empty 5 push 0 at`, and an index past the end.
#guard runMain [.prim (.seq .empty .int), .pushLiteral (.int 5), .prim (.seq .push .int),
    .pushLiteral (.int 0), .prim (.seq .at .int)] == "halted [5] 5/5"
#guard runMain [.prim (.seq .empty .int), .pushLiteral (.int 0), .prim (.seq .at .int)] ==
  "primitive-fault [Int[], 0] 3/3"

-- Texts. `héllo` is the six UTF-8 bytes 104 195 169 108 108 111.
/-! Sequences at any element type: a sequence of texts and one of sequences. -/

/-- A `Seq Text` literal, each text given by its bytes. -/
def txts (items : List (List UInt8)) : Value := .data (.seq .text (items.map .text))
/-- A `Seq Seq Int` literal. -/
def rows (items : List (List Int)) : Value := .data (.seq (.seq .int) (items.map .intSeq))

#guard runMain [.prim (.seq .empty .text), .pushLiteral (txt [104, 105]), .prim (.seq .push .text),
    .dup, .pushLiteral (.int 0), .prim (.seq .at .text)] ==
  "halted [Text[text[104, 105]], text[104, 105]] 6/6"
-- The row taken out and changed; the sequence it came from is as it was.
#guard runMain [.pushLiteral (rows [[1, 2], [3]]), .dup, .pushLiteral (.int 0),
    .prim (.seq .at (.seq .int)), .pushLiteral (.int 0), .pushLiteral (.int 9),
    .prim (.seq .set .int)] == "halted [Seq(Int)[Int[1, 2], Int[3]], Int[9, 2]] 7/7"
#guard runMain [.pushLiteral (txts [[97], [98], [99]]), .pushLiteral (.int 1), .pushLiteral (.int 3),
    .prim (.seq .slice .text)] == "halted [Text[text[98], text[99]]] 4/4"
#guard runMain [.pushLiteral (txts [[97]]), .pushLiteral (.int 0), .pushLiteral (.int 2),
    .prim (.seq .slice .text)] == "primitive-fault [Text[text[97]], 0, 2] 4/4"
#guard runMain [.pushLiteral (rows [[1]]), .pushLiteral (rows [[], [2]]),
    .prim (.seq .concat (.seq .int))] == "halted [Seq(Int)[Int[1], Int[], Int[2]]] 3/3"
#guard runMain [.pushLiteral (rows [[1], [2]]), .pushLiteral (rows [[1], [3]]),
    .prim (.eq (.seq (.seq .int)))] == "halted [false] 3/3"
#guard runMain [.pushLiteral (.data .unit), .dup, .prim (.eq .unit)] == "halted [true] 3/3"
-- An empty sequence has one type.
#guard runMain [.prim (.seq .empty .text), .prim (.seq .len .int)] == "type-fault [Text[]] 1/1"
-- A type nobody declared has no family.
#guard runMain [.prim (.seq .empty (.named "Request"))] == "unknown-primitive [] 0/0"
-- A literal with an item of another type is no literal.
#guard !isLiteral [] (.data (.seq .text [.int 1])) && !isLiteral [] (.data (.seq .int [.int (2 ^ 63)])) &&
  !isLiteral [] (.data (.int 1)) && isLiteral [] (txts [[97]])

-- Each text primitive costs one unit, whatever the length.
#guard runMain [.pushLiteral (txt [104, 195, 169, 108, 108, 111]), .prim (.text .len)] ==
  "halted [6] 2/2"
#guard runMain [.pushLiteral (txt [104, 195, 169]), .pushLiteral (.int 2), .prim (.text .at)] ==
  "halted [169] 3/3"
#guard runMain [.pushLiteral (txt [104, 195, 169]), .pushLiteral (.int 3), .prim (.text .at)] ==
  "primitive-fault [text[104, 195, 169], 3] 3/3"
#guard runMain [.pushLiteral (txt [104, 195, 169]), .pushLiteral (.int (-1)), .prim (.text .at)] ==
  "primitive-fault [text[104, 195, 169], -1] 3/3"
#guard runMain [.pushLiteral (txt [104, 195, 169, 108]), .pushLiteral (.int 1),
    .pushLiteral (.int 3), .prim (.text .slice)] == "halted [text[195, 169]] 4/4"
#guard runMain [.pushLiteral (txt [104, 195]), .pushLiteral (.int 2),
    .pushLiteral (.int 2), .prim (.text .slice)] == "halted [text[]] 4/4"
#guard runMain [.pushLiteral (txt [104, 195]), .pushLiteral (.int 2),
    .pushLiteral (.int 1), .prim (.text .slice)] == "primitive-fault [text[104, 195], 2, 1] 4/4"
#guard runMain [.pushLiteral (txt [104, 195]), .pushLiteral (.int 0),
    .pushLiteral (.int 3), .prim (.text .slice)] == "primitive-fault [text[104, 195], 0, 3] 4/4"
#guard runMain [.pushLiteral (txt [104, 105]), .pushLiteral (txt [33]), .prim (.text .concat)] ==
  "halted [text[104, 105, 33]] 3/3"
#guard runMain [.pushLiteral (txt [97]), .pushLiteral (txt [97]), .prim (.eq .text)] ==
  "halted [true] 3/3"
#guard runMain [.pushLiteral (txt [97]), .pushLiteral (txt [97, 0]), .prim (.eq .text)] ==
  "halted [false] 3/3"
-- 127 comes before 128 (bytes are unsigned), and a proper prefix comes first.
#guard runMain [.pushLiteral (txt [127]), .pushLiteral (txt [128]), .prim (.text .lt)] ==
  "halted [true] 3/3"
#guard runMain [.pushLiteral (txt [128]), .pushLiteral (txt [127]), .prim (.text .lt)] ==
  "halted [false] 3/3"
#guard runMain [.pushLiteral (txt [97]), .pushLiteral (txt [97, 0]), .prim (.text .lt)] ==
  "halted [true] 3/3"
#guard runMain [.pushLiteral (txt [97, 0]), .pushLiteral (txt [97]), .prim (.text .lt)] ==
  "halted [false] 3/3"
-- `to-bytes` gives the bytes as a `Seq Int`; `from-bytes` faults on 256.
#guard runMain [.pushLiteral (txt [0, 255]), .prim (.text .toBytes)] == "halted [Int[0, 255]] 2/2"
#guard runMain [.pushLiteral (txt [0, 255]), .prim (.text .toBytes), .prim (.text .fromBytes)] ==
  "halted [text[0, 255]] 3/3"
#guard runMain [.prim (.seq .empty .int), .pushLiteral (.int 256), .prim (.seq .push .int),
    .prim (.text .fromBytes)] == "primitive-fault [Int[256]] 4/4"
#guard runMain [.prim (.seq .empty .int), .pushLiteral (.int (-1)), .prim (.seq .push .int),
    .prim (.text .fromBytes)] == "primitive-fault [Int[-1]] 4/4"
-- A text primitive given another kind of value is a type fault, not charged.
#guard runMain [.pushLiteral (.int 1), .prim (.text .len)] == "type-fault [1] 1/1"

/-! ### The outside world

Text in these is ASCII: `a` is 97, `b` 98, `c` 99, newline 10, `\r` 13. -/

/-- Input `a\n`, `b\r\n`, `c` with no newline; arguments `x` and the empty
text; a file `a` holding `hi`, a read-only file `b`, an unreadable `d`. -/
def outside : Firth.World.State :=
  { stdin := [97, 10, 98, 13, 10, 99]
    args := [[120], []]
    files := [([97], { contents := some [104, 105], writable := true }),
      ([98], { contents := some [111], writable := false }),
      ([100], { contents := none, writable := true })]
    stdout := .ofBytes [], stderr := .ofBytes [] }

def stateAfter : Outcome → List Firth.World.State
  | .halted stack _ => stackWorlds stack
  | .trapped _ machine => machineWorlds machine
  | .outOfBound _ => []

/-- Runs `code` over `world`, and states the summary and every state left. -/
def runOver (code : List Instruction) (world : Firth.World.State := outside) (fuel : Nat := 1000) :
    String × List Firth.World.State :=
  let outcome := execute [] [word "main" code] "main" [.world world] fuel
  (summary outcome, stateAfter outcome)

-- One line, its newline kept, and what is left unread.
#guard runOver [.prim (.io .readLine)] ==
  ("halted [world, text[97, 10], true] 1/1", [{ outside with stdin := [98, 13, 10, 99] }])
-- `\r` is an ordinary byte, and the last line needs no newline. Reading on at
-- the end of input gives the empty text and `false`, and faults nothing.
#guard runOver [.prim (.io .readLine)] { outside with stdin := [98, 13, 10, 99] } ==
  ("halted [world, text[98, 13, 10], true] 1/1", [{ outside with stdin := [99] }])
#guard runOver [.prim (.io .readLine)] { outside with stdin := [99] } ==
  ("halted [world, text[99], true] 1/1", [{ outside with stdin := [] }])
#guard runOver [.prim (.io .readLine)] { outside with stdin := [] } ==
  ("halted [world, text[], false] 1/1", [{ outside with stdin := [] }])
#guard runOver [.prim (.io .readLine)] { outside with stdin := [10] } ==
  ("halted [world, text[10], true] 1/1", [{ outside with stdin := [] }])
#guard runOver [.prim (.io .readAll)] ==
  ("halted [world, text[97, 10, 98, 13, 10, 99]] 1/1", [{ outside with stdin := [] }])

-- Writes append, each to its own stream.
#guard runOver [.pushLiteral (txt [97]), .prim (.io .writeOut), .pushLiteral (txt [98]),
    .prim (.io .writeErr), .pushLiteral (txt [99]), .prim (.io .writeOut)] ==
  ("halted [world] 6/6", [{ outside with stdout := .ofBytes [97, 99], stderr := .ofBytes [98] }])

-- Two arguments; an index outside 0 and 1 gives `false`, not a fault.
#guard runOver [.prim (.io .argCount)] == ("halted [world, 2] 1/1", [outside])
#guard runOver [.pushLiteral (.int 0), .prim (.io .arg)] ==
  ("halted [world, text[120], true] 2/2", [outside])
#guard runOver [.pushLiteral (.int 1), .prim (.io .arg)] ==
  ("halted [world, text[], true] 2/2", [outside])
#guard runOver [.pushLiteral (.int 2), .prim (.io .arg)] ==
  ("halted [world, text[], false] 2/2", [outside])
#guard runOver [.pushLiteral (.int (-1)), .prim (.io .arg)] ==
  ("halted [world, text[], false] 2/2", [outside])

-- Reading a file: there, unreadable, absent, and a name with a zero byte.
#guard runOver [.pushLiteral (txt [97]), .prim (.io .readFile)] ==
  ("halted [world, text[104, 105], true] 2/2", [outside])
#guard runOver [.pushLiteral (txt [100]), .prim (.io .readFile)] ==
  ("halted [world, text[], false] 2/2", [outside])
#guard runOver [.pushLiteral (txt [101]), .prim (.io .readFile)] ==
  ("halted [world, text[], false] 2/2", [outside])
#guard runOver [.pushLiteral (txt [97, 0]), .prim (.io .readFile)] ==
  ("halted [world, text[], false] 2/2", [outside])

-- Writing a file takes the name, then the contents. It creates `c` between `b`
-- and `d`; a read-only file and an empty name change nothing.
#guard runOver [.pushLiteral (txt [99]), .pushLiteral (txt [33]), .prim (.io .writeFile)] ==
  ("halted [world, true] 3/3", [{ outside with
    files := [([97], { contents := some [104, 105], writable := true }),
      ([98], { contents := some [111], writable := false }),
      ([99], { contents := some [33], writable := true }),
      ([100], { contents := none, writable := true })] }])
#guard runOver [.pushLiteral (txt [98]), .pushLiteral (txt [33]), .prim (.io .writeFile)] ==
  ("halted [world, false] 3/3", [outside])
#guard runOver [.pushLiteral (txt []), .pushLiteral (txt [33]), .prim (.io .writeFile)] ==
  ("halted [world, false] 3/3", [outside])

-- An operand of another kind, or in the `World`'s place, is a type fault, not
-- charged. The effects before a fault stay.
#guard runOver [.pushLiteral (.int 1), .prim (.io .writeOut)] ==
  ("type-fault [world, 1] 1/1", [outside])
#guard runOver [.pushLiteral (txt [97]), .prim (.io .writeOut), .drop] ==
  ("resource-fault [world] 2/2", [{ outside with stdout := .ofBytes [97] }])
#guard runMain [.prim (.io .readLine)] == "stack-fault [] 0/0"
#guard runMain [.pushLiteral (.int 1), .prim (.io .readLine)] == "type-fault [1] 1/1"

-- `[…] dip` runs above a protected `World`, and gives it back.
#guard runOver [.pushLiteral (.int 5), .swap, .pushQuote [.pushLiteral (.int 1), .prim (.int .add)] [] [],
    .dip] == ("halted [6, world] 6/6", [outside])
-- A run that stops inside the `dip` still holds it: `[0 div] dip` over 7 faults.
#guard runOver [.pushLiteral (.int 7), .swap, .pushQuote [.pushLiteral (.int 0), .prim (.int .div)] [] [],
    .dip] == ("primitive-fault [7, 0] 6/6", [outside])

-- A `World` is neither copied nor discarded, not even by `pick`.
#guard runOver [.dup] == ("resource-fault [world] 0/0", [outside])
#guard runOver [.drop] == ("resource-fault [world] 0/0", [outside])
#guard runOver [.pick 0] == ("resource-fault [world] 0/0", [outside])

-- A `World` threaded through `quote call` is moved, not copied, and handed
-- back on the final stack.
#guard runOver [.quote, .call] == ("halted [world] 3/2", [outside])
-- Duplicating the quotation that owns it is a resource fault, not charged.
#guard runOver [.quote, .dup] == ("resource-fault [quotation] 1/1", [outside])
-- Any other linear value left at the end is a resource fault.
#guard runOver [.quote] == ("resource-fault [quotation] 1/1", [outside])
-- An `if` whose branch captured it faults with both branches taken, and the
-- machine still holds it: `true swap quote [] if`, then the other branch.
#guard runOver [.pushLiteral (.bool true), .swap, .quote, .pushQuote [] [] [], .ifThenElse] ==
  ("resource-fault [] 5/5", [outside])
#guard runOver [.pushLiteral (.bool true), .swap, .quote, .pushQuote [] [] [], .swap,
    .ifThenElse] == ("resource-fault [] 6/6", [outside])

/-- Writes `a`, then goes `levels` calls deep, none of them last, and runs
`bottom` there on the `World` alone. The machine is in `levels + 1` frames. -/
def runDeep (bottom : List Instruction) (levels : Int) : String × List Firth.World.State :=
  let sink := word "sink" [.dup, .pushLiteral (.int 0), .prim (.eq .int),
    .pushQuote (.drop :: bottom) [] [],
    .pushQuote [.pushLiteral (.int 1), .prim (.int .sub), .callWord "sink",
      .pushLiteral (.int 0), .drop] [] [], .ifThenElse]
  let main := word "main" [.pushLiteral (txt [97]), .prim (.io .writeOut),
    .pushLiteral (.int levels), .callWord "sink"]
  let outcome := execute [] [main, sink] "main" [.world outside] 100000
  (summary outcome, stateAfter outcome)

-- `[] dip` over the `World`. `main` costs 5/4 with its entry, each level
-- 10/9 and the bottom 9/9, and a level that returns 2/2 more. At 254 levels
-- the quotation gets the last frame, 256: 5 + 2540 + 9 + 508 in total.
#guard runDeep [.pushQuote [] [] [], .dip] 254 ==
  ("halted [world] 3062/2807", [{ outside with stdout := .ofBytes [97] }])
-- At 255 it is refused one. The `World` `dip` took is on no stack, and the
-- machine still holds it, with what was written: 5 + 2550 + 9.
#guard runDeep [.pushQuote [] [] [], .dip] 255 ==
  ("resource-fault/call-depth-exceeded [] 2564/2308", [{ outside with stdout := .ofBytes [97] }])
-- The same where `call` took a quotation that captured it.
#guard runDeep [.quote, .call] 255 ==
  ("resource-fault/call-depth-exceeded [] 2564/2308", [{ outside with stdout := .ofBytes [97] }])

/-- `down ( n -- )`: `dup 0 = [drop] [1 - down] if`. Both the `if` and the
recursive call are last in their code, so they are tail transfers. -/
def down : WordEntry :=
  word "down" [.dup, .pushLiteral (.int 0), .prim (.eq .int), .pushQuote [.drop] [] [],
    .pushQuote [.pushLiteral (.int 1), .prim (.int .sub), .callWord "down"] [] [], .ifThenElse]

-- Each of 1000 rounds runs 6 + 3 instructions and one entry (10/9), the last
-- runs 6 + 1 (7/7), and the frame stack never grows, so the depth bound of
-- 256 is never reached.
#guard summary (execute [] [down] "down" [.int 1000] 100000) == "halted [] 10007/9007"
-- Fuel counts instructions only: 9007 are needed.
#guard summary (execute [] [down] "down" [.int 1000] 9007) == "halted [] 10007/9007"
#guard (summary (execute [] [down] "down" [.int 1000] 9006)).startsWith "fuel-exhausted"

/-- `deep ( n -- n )`: `dup 0 = [drop 0] [1 - deep 1 +] if`. The recursive
call is not last, so every level keeps a frame. -/
def deep : WordEntry :=
  word "deep" [.dup, .pushLiteral (.int 0), .prim (.eq .int),
    .pushQuote [.drop, .pushLiteral (.int 0)] [] [],
    .pushQuote [.pushLiteral (.int 1), .prim (.int .sub), .callWord "deep",
      .pushLiteral (.int 1), .prim (.int .add)] [] [], .ifThenElse]

-- Level k runs with k + 1 frames live and enters another only while n - k > 0,
-- so the bound of 256 frames admits n = 255 and refuses n = 256. A level that
-- recurses costs 6 + 3 instructions and one entry (10/9) and, on return,
-- `1 +` (2/2); the base level costs 6 + 2 (8/8). For n = 255 that is
-- 255 * 12 + 8 = 3068 in total and 255 * 11 + 8 = 2813 kernel.
#guard summary (execute [] [deep] "deep" [.int 255] 100000) == "halted [255] 3068/2813"
-- For n = 256, levels 0 to 254 enter (2550/2295) and level 255 is charged its
-- nine instructions but not the entry it is refused, with `0` on the stack.
#guard summary (execute [] [deep] "deep" [.int 256] 100000) ==
  "resource-fault/call-depth-exceeded [0] 2559/2304"

end Firth.Compiler.TargetSemanticsExamples
