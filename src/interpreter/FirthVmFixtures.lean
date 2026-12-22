import Firth
import agent.Firth.Agent.WorldJson

namespace Firth.Interpreter

def one (atom : Atom) : Program := .cons atom .empty

/-- Lowercase hexadecimal, two digits a byte, as the VM's `render_hex`. -/
def renderHex (bytes : List UInt8) : String :=
  let digit (value : Nat) : Char :=
    if value < 10 then Char.ofNat ('0'.toNat + value) else Char.ofNat ('a'.toNat + value - 10)
  String.ofList (bytes.flatMap fun byte => [digit (byte.toNat / 16), digit (byte.toNat % 16)])

/-- The eight little-endian two's-complement bytes of an `i64`. Only for a
value inside the `i64` range; `renderValue` checks that first. -/
def int64Bytes (value : Int) : List UInt8 :=
  let word := (value % (2 ^ 64 : Int)).toNat
  (List.range 8).map fun index => UInt8.ofNat ((word / 256 ^ index) % 256)

/-- Values in the VM's conformance grammar (`target-spec.md` §4): a sequence
or a text is the registry value it is lowered to, `primitive:TAG:HEX`, with
tag 2 for `Seq Int`, 3 for `Seq Bool` and 4 for `Text`. -/
def renderValue : Value → String
  | .literal (.int value) => s!"{value}"
  | .literal (.bool value) => if value then "true" else "false"
  | .literal .unit => "unit"
  | .literal (.intSeq values) =>
      -- A reference element outside `i64` has no target encoding. It is
      -- rendered as a token no VM value matches, so that row disagrees
      -- rather than comparing against a wrapped value.
      if values.all fun value => -(2 ^ 63 : Int) ≤ value ∧ value < 2 ^ 63 then
        s!"primitive:2:{renderHex (values.flatMap int64Bytes)}"
      else "seq-int-outside-i64"
  | .literal (.boolSeq values) =>
      s!"primitive:3:{renderHex (values.map fun value => if value then 1 else 0)}"
  | .literal (.text bytes) => s!"primitive:4:{renderHex bytes}"
  | .quotation _ usage => if usage == .many then "quotation-many" else "quotation-linear"
  | .world _ => "world"

/- Hand-written checks of the `i64` guard. 2^63 - 1 is the bytes 7f ff .. ff,
little-endian, and -2^63 is 80 00 .. 00; one past either end has no
encoding. -/
#guard renderValue (.literal (.intSeq [2 ^ 63])) == "seq-int-outside-i64"
#guard renderValue (.literal (.intSeq [-(2 ^ 63) - 1])) == "seq-int-outside-i64"
#guard renderValue (.literal (.intSeq [1, 2 ^ 63])) == "seq-int-outside-i64"
#guard renderValue (.literal (.intSeq [2 ^ 63 - 1])) == "primitive:2:ffffffffffffff7f"
#guard renderValue (.literal (.intSeq [-(2 ^ 63)])) == "primitive:2:0000000000000080"
#guard renderValue (.literal (.intSeq [1, -1])) ==
  "primitive:2:0100000000000000ffffffffffffffff"

def renderStack (stack : Stack) : String :=
  String.intercalate "," (stack.reverse.map renderValue)

mutual
def renderAtom : Atom → String
  | .lit (.int value) => s!"pushi:{value}"
  | .lit (.bool value) => s!"pushb:{value}"
  | .lit .unit => "pushu"
  | .lit (.intSeq values) => s!"pushv:{renderValue (.literal (.intSeq values))}"
  | .lit (.boolSeq values) => s!"pushv:{renderValue (.literal (.boolSeq values))}"
  | .lit (.text bytes) => s!"pushv:{renderValue (.literal (.text bytes))}"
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
  match run standardGamma dictionaryValue defaultCosts 64 config with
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
  match run standardGamma emptyDictionary defaultCosts 64 config with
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
