import Firth
import agent.Firth.Agent.WorldJson
import compiler.Firth.Target

namespace Firth.Interpreter

def one (atom : Atom) : Program := .cons atom .empty

/-- Lowercase hexadecimal, two digits a byte, as the VM's `render_hex`. -/
def renderHex (bytes : List UInt8) : String :=
  let digit (value : Nat) : Char :=
    if value < 10 then Char.ofNat ('0'.toNat + value) else Char.ofNat ('a'.toNat + value - 10)
  String.ofList (bytes.flatMap fun byte => [digit (byte.toNat / 16), digit (byte.toNat % 16)])

/-- Values in the VM's conformance grammar (`target-spec.md` §4): a data value
that is not an integer or a boolean is `text:HEX` for a text's bytes, and
otherwise `data:HEX`, its canonical encoding without the tag. An integer the
target cannot hold is encoded all the same, as bytes no VM value has, so the
VM's test fails on such a row. -/
def renderValue : Value → String
  | .literal (.int value) => s!"{value}"
  | .literal (.bool value) => if value then "true" else "false"
  | .literal (.text bytes) => s!"text:{renderHex bytes}"
  | .literal literal =>
      let bytes := Firth.Compiler.Target.putData
        (Firth.Compiler.Target.putType .empty literal.dataType) literal
      s!"data:{renderHex bytes.data.toList}"
  | .quotation _ usage => if usage == .many then "quotation-many" else "quotation-linear"
  | .world _ => "world"

/- Hand-written checks of the encoding (`target-spec.md` §2): the type, then
the value. A type is 0 for `Int`, 1 for `Bool`, 2 for `Unit`, 3 for `Text`,
and 4 and the element type for a sequence; an integer is zigzag and then
seven bits a byte, low bits first; a text and a sequence begin with a
length. -/
#guard renderValue (.literal .unit) == "data:0200"
#guard renderValue (.literal (.text [104, 105])) == "text:6869"
#guard renderValue (.literal (.intSeq [])) == "data:040000"
#guard renderValue (.literal (.intSeq [1, -1, 64])) == "data:04000302018001"
#guard renderValue (.literal (.boolSeq [true, false])) == "data:0401020100"
#guard renderValue (.literal (.seq .text [.text [97], .text []])) == "data:040302016100"
#guard renderValue (.literal (.seq (.seq .int) [.intSeq [1], .intSeq []])) == "data:04040002010200"
-- 2^63 - 1 is the last value of nine full groups and a 1; 2^63 needs a 2 there.
#guard renderValue (.literal (.intSeq [2 ^ 63 - 1])) == "data:040001feffffffffffffffff01"
#guard renderValue (.literal (.intSeq [2 ^ 63])) == "data:04000180808080808080808002"

def renderStack (stack : Stack) : String :=
  String.intercalate "," (stack.reverse.map renderValue)

mutual
def renderAtom : Atom → String
  | .lit (.int value) => s!"pushi:{value}"
  | .lit (.bool value) => s!"pushb:{value}"
  | .lit literal => s!"pushv:{renderValue (.literal literal)}"
  | .push value => s!"pushv:{renderValue value}"
  | .quotation body => s!"pushq:[{renderProgram body}]"
  | .dup => "dup"
  | .drop => "drop"
  | .swap => "swap"
  | .pick depth => s!"pick:{depth}"
  | .roll depth => s!"roll:{depth}"
  | .dip => "dip"
  | .call => "call"
  | .compose => "compose"
  | .quote => "quote"
  | .ifThenElse => "if"
  | .word name => s!"word:{name}"
  | .prim primitive => s!"prim:{repr primitive.render}"

def renderProgram : Program → String
  | .empty => ""
  | .cons head tail =>
      let rest := renderProgram tail
      if rest.isEmpty then renderAtom head else s!"{renderAtom head},{rest}"
end

def renderResidualFrame (config : Config) : String :=
  if config.program == .empty then "-" else "main@0"

def emit (name dictionary targetCost : String) (dictionaryValue : Dictionary) (config : Config) : IO Unit := do
  let initial := renderStack config.stack
  let code := renderProgram config.program
  match run (standardGamma []) dictionaryValue defaultCosts 64 config with
  | .terminal final _ cost =>
      IO.println s!"{name}|{initial}|{dictionary}|{code}|terminal|{renderStack final.stack}|{cost}|-|{targetCost}"
  | .stuck stuck _ cost =>
      IO.println s!"{name}|{initial}|{dictionary}|{code}|stuck|{renderStack stuck.stack}|{cost}|{renderResidualFrame stuck}|{targetCost}"
  | .outOfFuel last _ cost =>
      IO.println s!"{name}|{initial}|{dictionary}|{code}|fuel|{renderStack last.stack}|{cost}|-|{targetCost}"

/-- A row for a program: it starts with `world` alone on the stack, and two
more fields give the state of the world it starts from and of the one it
leaves, as `worldJson` writes them. A `|` separates the fields of a row, so
one inside the JSON, where it can only be in a string, is written `\u007c`. -/
def emitWorld (name targetCost : String) (world : Firth.World.State) (program : Program) :
    IO Unit := do
  let config : Config := { stack := [.world world], program }
  let json (state : Firth.World.State) :=
    (Firth.Agent.worldJson state).compress.replace "|" "\\u007c"
  match run (standardGamma []) emptyDictionary defaultCosts 64 config with
  | .terminal final _ cost =>
      let [left] := observeWorld final.stack
        | throw <| IO.userError s!"{name}: the run left no world, or several"
      IO.println <| "|".intercalate [name, renderStack config.stack, "-", renderProgram program,
        "terminal", renderStack final.stack, toString cost, "-", targetCost, json world, json left]
  | _ => throw <| IO.userError s!"{name}: the run did not end"

def wordDictionary : Dictionary := fun name =>
  if name == "one" then
    some { type := { rowVariables := ["ρ"], input := .row "ρ", output := .snoc (.row "ρ") (.base .int .many) }, body := one (.lit (.int 1)) }
  else none

def imageDictionary (value : Nat) : Dictionary := fun name =>
  if name == "value" then
    some { type := { rowVariables := ["ρ"], input := .row "ρ", output := .snoc (.row "ρ") (.base .int .many) }, body := one (.lit (.int value)) }
  else none

def main : IO Unit := do
  emit "dup" "-" "1" emptyDictionary
    { stack := [.literal (.int 7)], program := one .dup }
  emit "drop" "-" "1" emptyDictionary
    { stack := [.literal (.int 7)], program := one .drop }
  emit "drop-fault" "-" "0" emptyDictionary
    { stack := [], program := one .drop }
  emit "swap" "-" "1" emptyDictionary
    { stack := [.literal (.int 2), .literal (.int 1)], program := one .swap }
  emit "pick" "-" "1" emptyDictionary
    { stack := [.literal (.int 3), .literal (.int 2), .literal (.int 1)], program := one (.pick 2) }
  emit "pick-fault" "-" "0" emptyDictionary
    { stack := [.literal (.int 1)], program := one (.pick 1) }
  emit "roll" "-" "1" emptyDictionary
    { stack := [.literal (.int 3), .literal (.int 2), .literal (.int 1)], program := one (.roll 2) }
  emit "roll-fault" "-" "0" emptyDictionary
    { stack := [.literal (.int 1)], program := one (.roll 1) }
  emit "dip" "-" "4" emptyDictionary
    { stack := [], program := .cons (.lit (.int 4))
        (.cons (.quotation (one (.lit (.int 5)))) (one .dip)) }
  emit "call" "-" "3" emptyDictionary
    { stack := [], program := .cons (.quotation (one (.lit (.int 9)))) (one .call) }
  emit "compose" "-" "6" emptyDictionary
    { stack := [], program := .cons (.quotation (one (.lit (.int 1))))
        (.cons (.quotation (one (.lit (.int 2))))
          (.cons .compose (one .call))) }
  emit "quote" "-" "1" emptyDictionary
    { stack := [.literal (.int 7)], program := one .quote }
  emit "if-true" "-" "5" emptyDictionary
    { stack := [], program := .cons (.lit (.bool true))
        (.cons (.quotation (one (.lit (.int 1))))
          (.cons (.quotation (one (.lit (.int 2)))) (one .ifThenElse))) }
  emit "if-false" "-" "5" emptyDictionary
    { stack := [], program := .cons (.lit (.bool false))
        (.cons (.quotation (one (.lit (.int 1))))
          (.cons (.quotation (one (.lit (.int 2)))) (one .ifThenElse))) }
  emit "word" "one=pushi:1" "3" wordDictionary
    { stack := [], program := one (.word "one") }
  emit "dictionary-before-redefinition" "value=pushi:1" "3" (imageDictionary 1)
    { stack := [], program := one (.word "value") }
  emit "dictionary-after-redefinition" "value=pushi:2" "3" (imageDictionary 2)
    { stack := [], program := one (.word "value") }
  emit "int.add" "-" "3" emptyDictionary
    { stack := [], program := .cons (.lit (.int 3))
        (.cons (.lit (.int 4)) (one (.prim (.int .add)))) }
  -- `héllo` in UTF-8, and each text primitive once. Each instruction costs
  -- one target unit. There are no fault rows: this format renders a stuck
  -- frame only as `main@0` and has no kernel cost for a charged fault, so a
  -- primitive fault cannot be stated in it exactly. The faults are checked in
  -- `FirthLogicTest`, the target semantics tests and the VM's own tests.
  let hello : List UInt8 := [104, 195, 169, 108, 108, 111]
  emit "text-len" "-" "2" emptyDictionary
    { stack := [], program := .cons (.lit (.text hello)) (one (.prim (.text .len))) }
  emit "text-at" "-" "3" emptyDictionary
    { stack := [], program := .cons (.lit (.text hello)) (.cons (.lit (.int 2))
        (one (.prim (.text .at)))) }
  emit "text-slice" "-" "4" emptyDictionary
    { stack := [], program := .cons (.lit (.text hello)) (.cons (.lit (.int 1))
        (.cons (.lit (.int 3)) (one (.prim (.text .slice))))) }
  emit "text-concat" "-" "3" emptyDictionary
    { stack := [], program := .cons (.lit (.text [104, 105])) (.cons (.lit (.text [33]))
        (one (.prim (.text .concat)))) }
  emit "text-eq" "-" "3" emptyDictionary
    { stack := [], program := .cons (.lit (.text [97])) (.cons (.lit (.text [97]))
        (one (.prim (.eq .text)))) }
  emit "text-lt" "-" "3" emptyDictionary
    { stack := [], program := .cons (.lit (.text [127])) (.cons (.lit (.text [128]))
        (one (.prim (.text .lt)))) }
  emit "text-to-bytes" "-" "2" emptyDictionary
    { stack := [], program := .cons (.lit (.text [0, 255])) (one (.prim (.text .toBytes))) }
  emit "text-from-bytes" "-" "2" emptyDictionary
    { stack := [], program := .cons (.lit (.intSeq [104, 105])) (one (.prim (.text .fromBytes))) }
  -- Each operation of a sequence at five element types, on operands pushed as
  -- literals, and equality at the types it was added for. The third
  -- field is a sequence's items and the fourth is one item more.
  let onLiterals (key : PrimKey) (operands : List Literal) : Program :=
    operands.foldr (fun literal rest => .cons (.lit literal) rest) (one (.prim key))
  let families : List (String × DataType × List Literal × Literal) :=
    [("int", .int, [.int 7, .int (-8), .int 9], .int (2 ^ 63 - 1)),
     ("bool", .bool, [.bool true, .bool true, .bool false], .bool false),
     ("unit", .unit, [.unit, .unit, .unit], .unit),
     ("text", .text, [.text hello, .text [], .text [255]], .text [0]),
     ("seq-int", .seq .int, [.intSeq [1, 2], .intSeq [], .intSeq [-(2 ^ 63)]], .intSeq [3])]
  for (name, element, items, other) in families do
    let sequence := Literal.seq element items
    let row (op : String) (key : PrimKey) (operands : List Literal) :=
      emit s!"seq-{op}-{name}" "-" s!"{operands.length + 1}" emptyDictionary
        { stack := [], program := onLiterals key operands }
    row "empty" (.seq .empty element) []
    row "len" (.seq .len element) [sequence]
    row "at" (.seq .at element) [sequence, .int 0]
    row "set" (.seq .set element) [sequence, .int 1, other]
    row "push" (.seq .push element) [sequence, other]
    row "slice" (.seq .slice element) [sequence, .int 1, .int 3]
    row "slice-empty" (.seq .slice element) [sequence, .int 3, .int 3]
    row "concat" (.seq .concat element) [sequence, .seq element [other]]
    row "eq" (.eq (.seq element)) [sequence, sequence]
    row "eq-not" (.eq (.seq element)) [sequence, .seq element [other]]
  emit "eq-bool" "-" "3" emptyDictionary
    { stack := [], program := onLiterals (.eq .bool) [.bool true, .bool false] }
  emit "eq-unit" "-" "3" emptyDictionary
    { stack := [], program := onLiterals (.eq .unit) [.unit, .unit] }
  -- A row is taken out of a kept sequence and changed: the sequence still has
  -- the old one. `[[1, 2], [3]] dup 0 seq.at[Seq(Int)] 0 9 seq.set[Int]`
  emit "seq-set-taken-element" "-" "7" emptyDictionary
    { stack := [], program :=
        .cons (.lit (.seq (.seq .int) [.intSeq [1, 2], .intSeq [3]])) <| .cons .dup <|
        .cons (.lit (.int 0)) <| .cons (.prim (.seq .at (.seq .int))) <|
        .cons (.lit (.int 0)) <| .cons (.lit (.int 9)) <| one (.prim (.seq .set .int)) }
  -- The same row is put in a sequence twice and then changed on the stack:
  -- `[1] seq.empty[Seq(Int)] pick 1 push pick 1 push swap 5 seq.push[Int]`
  emit "seq-push-shared-element" "-" "9" emptyDictionary
    { stack := [], program :=
        .cons (.lit (.intSeq [1])) <| .cons (.prim (.seq .empty (.seq .int))) <|
        .cons (.pick 1) <| .cons (.prim (.seq .push (.seq .int))) <|
        .cons (.pick 1) <| .cons (.prim (.seq .push (.seq .int))) <|
        .cons .swap <| .cons (.lit (.int 5)) <| one (.prim (.seq .push .int)) }
  -- Each I/O primitive, on a world with something of everything, and the
  -- outcomes a flag reports. There are no fault rows, as above.
  let b (text : String) : Firth.World.Bytes := text.toUTF8.data.toList
  let world : Firth.World.State :=
    { stdin := b "a b\r\n\nlast"
      args := [b "-l", [255]]
      files := [(b "in.txt", { contents := some (b "x\ny"), writable := true }),
        (b "ro.txt", { contents := some (b "keep"), writable := false }),
        (b "secret", { contents := none, writable := true })]
      stdout := b "out", stderr := b "err" }
  let text (value : String) : Atom := .lit (.text (b value))
  emitWorld "io-read-line" "1" world (one (.prim (.io .readLine)))
  emitWorld "io-read-line-last" "1" { world with stdin := b "last" } (one (.prim (.io .readLine)))
  emitWorld "io-read-line-end" "1" { world with stdin := [] } (one (.prim (.io .readLine)))
  emitWorld "io-read-all" "1" { world with stdin := [97, 10, 255, 0] } (one (.prim (.io .readAll)))
  emitWorld "io-write-out" "2" world (.cons (text "é\n") (one (.prim (.io .writeOut))))
  emitWorld "io-write-bar" "2" { world with stdin := b "a|b" }
    (.cons (text "|") (one (.prim (.io .writeOut))))
  emitWorld "io-write-err" "2" world (.cons (.lit (.text [255])) (one (.prim (.io .writeErr))))
  emitWorld "io-arg-count" "1" world (one (.prim (.io .argCount)))
  emitWorld "io-arg" "2" world (.cons (.lit (.int 1)) (one (.prim (.io .arg))))
  emitWorld "io-arg-past-end" "2" world (.cons (.lit (.int 2)) (one (.prim (.io .arg))))
  emitWorld "io-arg-negative" "2" world (.cons (.lit (.int (-1))) (one (.prim (.io .arg))))
  emitWorld "io-read-file" "2" world (.cons (text "ro.txt") (one (.prim (.io .readFile))))
  emitWorld "io-read-file-absent" "2" world (.cons (text "none") (one (.prim (.io .readFile))))
  emitWorld "io-read-file-unreadable" "2" world (.cons (text "secret") (one (.prim (.io .readFile))))
  emitWorld "io-write-file" "3" world
    (.cons (text "in.txt") (.cons (text "new") (one (.prim (.io .writeFile)))))
  emitWorld "io-write-file-new" "3" world
    (.cons (text "log") (.cons (text "new") (one (.prim (.io .writeFile)))))
  emitWorld "io-write-file-read-only" "3" world
    (.cons (text "ro.txt") (.cons (text "new") (one (.prim (.io .writeFile)))))
  emitWorld "io-write-file-no-name" "3" world
    (.cons (text "") (.cons (text "new") (one (.prim (.io .writeFile)))))
  -- `quote call io.read-line drop [ "> " io.write-out ] dip io.write-out`: the
  -- `World` moves through a capture and is used below a value `dip` holds.
  -- The target charges the `PUSH_CAPTURE` that gives the `World` back, one
  -- unit more than the kernel (`target-spec.md` §5).
  emitWorld "io-copy-line" "10" world
    (.cons .quote (.cons .call (.cons (.prim (.io .readLine)) (.cons .drop
      (.cons (.quotation (.cons (text "> ") (one (.prim (.io .writeOut)))))
        (.cons .dip (one (.prim (.io .writeOut)))))))))

end Firth.Interpreter

def main : IO Unit := Firth.Interpreter.main
