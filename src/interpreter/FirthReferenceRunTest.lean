import FirthReferenceRun

namespace Firth.ReferenceRunTest

open Firth.ReferenceRun

private def fail (message : String) : IO Unit := throw <| IO.userError message

private def expectContains (name input needle : String) : IO Unit := do
  match runRequest input with
  | .ok output =>
      if output.contains needle then pure ()
      else fail s!"{name}: missing {needle}\n{output}"
  | .error error => fail s!"{name}: unexpected error {error}"

private def expectError (name input : String) : IO Unit := do
  match runRequest input with
  | .ok output => fail s!"{name}: accepted invalid request\n{output}"
  | .error _ => pure ()

private def expectRefused (name input needle : String) : IO Unit := do
  match runRequest input with
  | .ok output => fail s!"{name}: accepted invalid request\n{output}"
  | .error error =>
      if error.contains needle then pure () else fail s!"{name}: refused for another reason: {error}"

private def request (program stack : String) (fuel : Nat := 8) : String :=
  "{\"request_id\":\"request-1\",\"checked_kernel\":{\"checking_state\":\"checked\",\"proof_state\":\"available\",\"gamma_version\":\"0.15\",\"program\":"
    ++ program ++ "},\"initial_stack\":" ++ stack ++ ",\"dictionary\":{},\"typing\":null,\"gamma_version\":\"0.15\",\"fuel\":"
    ++ toString fuel ++ "}"

private def validRequest (program : String) (fuel : Nat := 8) : String :=
  request program "[]" fuel

/-- A request whose dictionary holds one word `w` with the given body. -/
private def dictionaryRequest (program body : String) : String :=
  (validRequest program).replace "\"dictionary\":{}"
    ("\"dictionary\":{\"w\":{\"checking_state\":\"checked\",\"proof_state\":\"available\",\"program\":" ++
      body ++ "}}")

/-- 10,000 writes of 20 bytes to each stream: 24 ms when this was written, and 38
seconds when a write copied all the output before it. The limit leaves room for
a busy machine and still tells the two apart. -/
private def outputCost : IO Unit := do
  let line := "a line of 20 bytes.\n".toUTF8.toList
  let writes (operation : Firth.Interpreter.IoOp)
      (start : Firth.Interpreter.Stack) : Option Firth.Interpreter.Stack :=
    (List.range 10000).foldl (fun stack _ => stack.bind fun s =>
      (Firth.Interpreter.standardPrimitive [] (.io operation)).bind (·.delta (.literal (.text line) :: s))) (some start)
  let before ← IO.monoMsNow
  let some [.world world] := writes .writeOut
      [.world { stdin := [], args := [], files := [], stdout := .ofBytes [], stderr := .ofBytes [] }]
        >>= writes .writeErr
    | fail "a write did not leave the World"
  let elapsed := (← IO.monoMsNow) - before
  if elapsed ≥ 5000 then fail s!"10,000 writes to each stream took {elapsed} ms"
  let expected := String.join (List.replicate 10000 "a line of 20 bytes.\n")
  let state := (Firth.Agent.worldJson world)
  if state != Lean.Json.mkObj [("args", .arr #[]), ("files", .arr #[]), ("stdin", .str ""),
      ("stdout", .str expected), ("stderr", .str expected)] then
    fail "the bytes written are not the ones observed"

/-- A request to run `main`, declared `Int -- Int`, on `stack`. -/
private def typedRequest (body stack : String) : String :=
  let word := "{\"checking_state\":\"checked\",\"proof_state\":\"available\",\"program\":" ++ body ++ "}"
  let side := "{\"row\":null,\"items\":[{\"kind\":\"base\",\"name\":\"Int\",\"usage\":\"many\"}]}"
  ((request body stack).replace "\"dictionary\":{}" ("\"dictionary\":{\"main\":" ++ word ++ "}")).replace
    "\"typing\":null" ("\"typing\":{\"entry\":\"main\",\"word_types\":[{\"word\":\"main\",\"type\":{" ++
      "\"row_variables\":[],\"input\":" ++ side ++ ",\"output\":" ++ side ++ "}}]}")

/-- A run with `typing` starts only if the kernel's rules type its words and its
starting stack. Planted: each ill typed request again without `typing`, the
runner before this check, which starts it. -/
private def typedStarts : IO Unit := do
  let literal (type value : String) := "{\"kind\":\"literal\",\"literal\":{\"type\":\"" ++ type ++ "\",\"value\":" ++ value ++ "}}"
  let int := literal "int" "3"
  let bool := literal "bool" "true"
  let double := "[{\"kind\":\"dup\"},{\"kind\":\"prim\",\"name\":\"int.add\"}]"
  let six := "\"status\":\"success\",\"stack\":[" ++ literal "int" "6" ++ "]"
  expectContains "a typed start" (typedRequest double s!"[{int}]") six
  -- The declared input is at the top; the kernel lets any values lie below it.
  expectContains "a typed start with a value below" (typedRequest double s!"[{bool},{int}]") "\"status\":\"success\""
  let untyped (text : String) :=
    match text.splitOn "\"typing\":", text.splitOn "\"gamma_version\":\"0.15\",\"fuel\"" with
    | first :: _, parts => first ++ "\"typing\":null,\"gamma_version\":\"0.15\",\"fuel\"" ++ parts.getLast!
    | [], _ => text
  -- The empty body would keep the `Bool` and end well: only the types refuse it.
  for (name, body, stack, found, planted) in [
      ("a Bool for an Int", double, s!"[{bool}]", "ρ Bool^many", "\"trap\":\"primitive-fault\""),
      ("a Bool that the body never looks at", "[]", s!"[{bool}]", "ρ Bool^many", "\"status\":\"success\""),
      ("no value", "[]", "[]", "ρ", "\"status\":\"success\""),
      ("the Int under a Bool", double, s!"[{int},{bool}]", "ρ Int^many Bool^many", "\"trap\":\"primitive-fault\"")] do
    expectRefused s!"start: {name}" (typedRequest body stack)
      s!"request.initial_stack: the starting stack is `{found}`, but `main` takes `(no row) Int^many`"
    expectContains s!"start: {name}, not typed" (untyped (typedRequest body stack)) planted
  expectRefused "start: words that are not typed" (typedRequest "[{\"kind\":\"drop\"}]" s!"[{int}]")
    "request.typing: `main`"
  expectRefused "start: a program that is not the entry's" ((typedRequest double s!"[{int}]").replace
      ("\"gamma_version\":\"0.15\",\"program\":" ++ double) "\"gamma_version\":\"0.15\",\"program\":[]")
    "request.typing.entry: the program is not the body of main"
  expectRefused "start: a word with no type" ((typedRequest double s!"[{int}]").replace "\"word\":\"main\"" "\"word\":\"other\"")
    "request.typing.word_types is missing main"
  expectRefused "start: an entry that is no word" ((typedRequest double s!"[{int}]").replace "\"entry\":\"main\"" "\"entry\":\"other\"")
    "request.typing.entry: unknown dictionary word other"
  expectRefused "a request that does not say whether it is typed" ((typedRequest double s!"[{int}]").replace "\"typing\"" "\"typed\"")
    "request"

def main : IO Unit := do
  typedStarts
  expectContains "literal execution" (validRequest "[{\"kind\":\"lit\",\"value\":{\"type\":\"int\",\"value\":7}}]")
    "\"status\":\"success\""
  expectContains "literal stack" (validRequest "[{\"kind\":\"lit\",\"value\":{\"type\":\"int\",\"value\":7}}]")
    "\"value\":7"
  expectContains "quotation execution"
    (validRequest "[{\"kind\":\"quotation\",\"body\":[{\"kind\":\"lit\",\"value\":{\"type\":\"int\",\"value\":9}}]},{\"kind\":\"call\"}]")
    "\"steps\":3"
  expectError "unknown word rejected"
    (validRequest "[{\"kind\":\"word\",\"name\":\"missing\"}]")
  expectError "unknown primitive rejected"
    (validRequest "[{\"kind\":\"prim\",\"name\":\"missing\"}]")
  expectError "invalid initial stack quotation rejected"
    (request "[]" "[{\"kind\":\"quotation\",\"body\":[{\"kind\":\"word\",\"name\":\"missing\"}]}]")
  expectContains "declared plus primitive executes"
    (request "[{\"kind\":\"prim\",\"name\":\"int.add\"}]"
      "[{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":2}},{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":3}}]")
    "\"value\":5"
  expectContains "subtraction goes below zero"
    (request "[{\"kind\":\"prim\",\"name\":\"int.sub\"}]"
      "[{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":3}},{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":5}}]")
    "\"value\":-2"
  expectContains "negative literal executes"
    (validRequest "[{\"kind\":\"lit\",\"value\":{\"type\":\"int\",\"value\":-7}}]")
    "\"value\":-7"
  expectError "the old nat literal type is refused"
    (validRequest "[{\"kind\":\"lit\",\"value\":{\"type\":\"nat\",\"value\":7}}]")
  -- A primitive goes by its key's spelling: not by its source name, nor by
  -- the name it had before keys, nor by a key `Γ` does not have.
  for name in ["+", "addInt", "int.Add", "node.case[Missing]", "seq-int.at"] do
    expectError s!"primitive {name} rejected"
      (validRequest ("[{\"kind\":\"prim\",\"name\":\"" ++ name ++ "\"}]"))
  -- Values of a declared type, with the member `types` that declares it.
  let types := "[{\"name\":\"Shape\",\"cases\":[{\"name\":\"dot\",\"fields\":[]}," ++
    "{\"name\":\"box\",\"fields\":[{\"name\":\"w\",\"type\":\"Int\"},{\"name\":\"in\",\"type\":\"@Shape\"}]}]}]"
  let withTypes (input : String) := input.replace "\"dictionary\"" ("\"types\":" ++ types ++ ",\"dictionary\"")
  let shape (value : String) := "[{\"kind\":\"literal\",\"literal\":{\"type\":\"node\",\"name\":\"Shape\",\"value\":" ++ value ++ "}}]"
  let box := "{\"box\":{\"w\":3,\"in\":{\"dot\":{}}}}"
  for (key, value, needle) in
      [("node.get[Shape,1,0]", box, "\"stack\":[{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":3}}]"),
       ("node.case[Shape]", box, "\"stack\":[{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":1}}]"),
       ("node.get[Shape,1,1]", box, "\"value\":{\"dot\":{}}"),
       ("node.get[Shape,1,0]", "{\"dot\":{}}", "\"trap\":\"primitive-fault\"")] do
    expectContains s!"{key} of {value}"
      (withTypes (request ("[{\"kind\":\"prim\",\"name\":\"" ++ key ++ "\"}]") (shape value))) needle
  for (name, value, reason) in
      [("an unknown case", "{\"disc\":{}}", "has no case disc"),
       ("two cases", "{\"dot\":{},\"box\":{\"w\":3,\"in\":{\"dot\":{}}}}", "expected an object with one case"),
       ("a missing field", "{\"box\":{\"w\":3}}", "missing field in"),
       ("an extra field", "{\"dot\":{\"w\":3}}", "has no field w"),
       ("a field of another type", "{\"box\":{\"w\":true,\"in\":{\"dot\":{}}}}", "expected an integer")] do
    expectRefused s!"a value with {name}" (withTypes (request "[]" (shape value))) reason
  expectRefused "a value of a type that is not declared" (request "[]" (shape box)) "unknown type Shape"
  expectContains "bottom-to-top initial stack"
    (request "[{\"kind\":\"drop\"}]"
      "[{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":1}},{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":2}}]")
    "\"value\":1"
  expectError "tag-inapplicable field rejected"
    (validRequest "[{\"kind\":\"dup\",\"name\":\"unexpected\"}]")
  -- Texts, written out by hand: "h\u00e9" is the bytes 104 195 169, so its
  -- length is 3; the bytes 255 0 are not UTF-8 and come back as a byte list.
  expectContains "text literal round trip"
    (validRequest "[{\"kind\":\"lit\",\"value\":{\"type\":\"text\",\"value\":\"h\u00e9\"}}]")
    "{\"type\":\"text\",\"value\":\"h\u00e9\"}"
  expectContains "text input as bytes, length in bytes"
    (request "[{\"kind\":\"prim\",\"name\":\"text.len\"}]"
      "[{\"kind\":\"literal\",\"literal\":{\"type\":\"text\",\"value\":{\"bytes\":[104,195,169]}}}]")
    "{\"type\":\"int\",\"value\":3}"
  expectContains "bytes that are not UTF-8 stay a byte list"
    (validRequest "[{\"kind\":\"lit\",\"value\":{\"type\":\"text\",\"value\":{\"bytes\":[255,0]}}}]")
    "{\"type\":\"text\",\"value\":{\"bytes\":[255,0]}}"
  expectError "a text byte of 256 is refused"
    (validRequest "[{\"kind\":\"lit\",\"value\":{\"type\":\"text\",\"value\":{\"bytes\":[104,256]}}}]")
  -- A JSON `\u` escape of a UTF-16 surrogate: a lone high, a lone low, and a
  -- high followed by a character that is not an escaped low surrogate name no
  -- character and are refused. The pair `\ud83d\ude00` is U+1F600, whose
  -- UTF-8 bytes are 240 159 152 128 (F0 9F 98 80), written out by hand.
  expectError "a lone high surrogate escape is refused"
    (validRequest "[{\"kind\":\"lit\",\"value\":{\"type\":\"text\",\"value\":\"\\ud800\"}}]")
  expectError "a lone low surrogate escape is refused"
    (validRequest "[{\"kind\":\"lit\",\"value\":{\"type\":\"text\",\"value\":\"\\udc00\"}}]")
  expectError "a high surrogate escape before a letter is refused"
    (validRequest "[{\"kind\":\"lit\",\"value\":{\"type\":\"text\",\"value\":\"\\ud800A\"}}]")
  expectContains "an escaped surrogate pair is the four bytes of its character"
    (validRequest
      ("[{\"kind\":\"lit\",\"value\":{\"type\":\"text\",\"value\":\"\\ud83d\\ude00\"}}," ++
        "{\"kind\":\"prim\",\"name\":\"text.to-bytes\"}]"))
    "[240,159,152,128]"
  -- A number has one spelling, as the Rust host reads it: no exponent or
  -- fraction, even where Lean's decoder would read it as an integer, for an
  -- int value and for a text byte alike. A plain integer, and `-0`, which
  -- Rust reads as 0, stay accepted.
  for number in ["1e0", "1E0", "1.0", "01"] do
    expectError s!"the int value {number} is refused"
      (validRequest ("[{\"kind\":\"lit\",\"value\":{\"type\":\"int\",\"value\":" ++ number ++ "}}]"))
    expectError s!"the text byte {number} is refused"
      (validRequest ("[{\"kind\":\"lit\",\"value\":{\"type\":\"text\",\"value\":{\"bytes\":[" ++
        number ++ "]}}}]"))
  expectContains "a plain integer byte is accepted"
    (request "[{\"kind\":\"prim\",\"name\":\"text.to-bytes\"}]"
      "[{\"kind\":\"literal\",\"literal\":{\"type\":\"text\",\"value\":{\"bytes\":[1,200]}}}]")
    "[1,200]"
  expectContains "minus zero is the int 0"
    (validRequest "[{\"kind\":\"lit\",\"value\":{\"type\":\"int\",\"value\":-0}}]")
    "{\"type\":\"int\",\"value\":0}"
  expectContains "fuel trap"
    (validRequest "[{\"kind\":\"lit\",\"value\":{\"type\":\"int\",\"value\":7}}]" 0)
    "\"trap\":\"fuel-exhausted\""
  -- A step that faults needs fuel like any other: a budget spent just before
  -- it is `fuel-exhausted`, with the same stack and cost, and one more unit
  -- reaches the fault. A finished program needs no fuel.
  for (name, atoms, before, code) in [
      ("an overflow", "{\"kind\":\"lit\",\"value\":{\"type\":\"int\",\"value\":9223372036854775807}},{\"kind\":\"lit\",\"value\":{\"type\":\"int\",\"value\":1}},{\"kind\":\"prim\",\"name\":\"int.add\"}", 2, "primitive-fault"),
      ("a zero divisor", "{\"kind\":\"lit\",\"value\":{\"type\":\"int\",\"value\":7}},{\"kind\":\"lit\",\"value\":{\"type\":\"int\",\"value\":0}},{\"kind\":\"prim\",\"name\":\"int.div\"}", 2, "primitive-fault"),
      ("a stack underflow", "{\"kind\":\"drop\"}", 0, "stack-fault")] do
    for (fuel, trap) in [(before, "fuel-exhausted"), (before + 1, code)] do
      expectContains s!"{name} on {fuel} steps" (validRequest ("[" ++ atoms ++ "]") fuel)
        s!"\"cost\":\{\"steps\":{before},\"total\":{before}},\"trap\":\"{trap}\""
  expectContains "a finished program needs no fuel" (validRequest "[]" 0) "\"status\":\"success\""
  expectError "malformed JSON" "{"
  expectError "unchecked kernel"
    "{\"request_id\":\"request-1\",\"checked_kernel\":{\"checking_state\":\"unchecked\",\"proof_state\":\"available\",\"gamma_version\":\"0.15\",\"program\":[]},\"initial_stack\":[],\"dictionary\":{},\"typing\":null,\"gamma_version\":\"0.15\",\"fuel\":1}"
  -- Gamma 0.9 ran on unbounded integers; a request for it is refused rather
  -- than run under the checked registry (`dec.int64-arithmetic`). So is one for
  -- any other registry than this one, older or newer.
  for version in ["0.9", "0.10", "0.11", "0.12", "0.13", "0.14", "0.16"] do
    expectRefused s!"unsupported Gamma {version}"
      ("{\"request_id\":\"request-1\",\"checked_kernel\":{\"checking_state\":\"checked\",\"proof_state\":\"available\",\"gamma_version\":\"" ++
        version ++ "\",\"program\":[]},\"initial_stack\":[],\"dictionary\":{},\"typing\":null,\"gamma_version\":\"" ++
        version ++ "\",\"fuel\":1}")
      "unsupported gamma version"
  -- The runner executes under `int64Gamma` (`dec.int64-arithmetic`). Each
  -- expected result is written by hand from that decision: an arithmetic
  -- result or a length outside -2^63 .. 2^63 - 1 is a primitive fault, the
  -- configuration stops before the faulting step with its operands on the
  -- stack, and each literal costs 1, the faulting primitive nothing.
  let max := "9223372036854775807"
  let min := "-9223372036854775808"
  let lit (value : String) := "{\"kind\":\"lit\",\"value\":{\"type\":\"int\",\"value\":" ++ value ++ "}}"
  let int (value : String) := "{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":" ++ value ++ "}}"
  let prim (name : String) := "{\"kind\":\"prim\",\"name\":\"" ++ name ++ "\"}"
  for (name, left, right) in [("int.add", max, "1"), ("int.sub", min, "1"),
      ("int.mul", "4294967296", "2147483648"), ("int.mul", min, "-1"), ("int.div", min, "-1")] do
    let output := validRequest ("[" ++ lit left ++ "," ++ lit right ++ "," ++ prim name ++ "]")
    expectContains s!"{left} {right} {name} traps" output
      ("\"status\":\"trap\",\"stack\":[" ++ int left ++ "," ++ int right ++ "]")
    expectContains s!"{left} {right} {name} stops before the faulting step" output
      "\"cost\":{\"steps\":2,\"total\":2},\"trap\":\"primitive-fault\""
  expectContains "the largest sum still runs"
    (validRequest ("[" ++ lit "9223372036854775806" ++ "," ++ lit "1" ++ "," ++ prim "int.add" ++ "]"))
    ("\"status\":\"success\",\"stack\":[" ++ int max ++ "]")
  expectContains "the smallest product still runs"
    (validRequest ("[" ++ lit "-4294967296" ++ "," ++ lit "2147483648" ++ "," ++ prim "int.mul" ++ "]"))
    ("\"status\":\"success\",\"stack\":[" ++ int min ++ "]")
  expectContains "the trap leaves values below the operands in place"
    (request ("[" ++ lit "1" ++ "," ++ prim "int.add" ++ "]") ("[" ++ int "5" ++ "," ++ int max ++ "]"))
    ("\"status\":\"trap\",\"stack\":[" ++ int "5" ++ "," ++ int max ++ "," ++ int "1" ++ "]")
  expectContains "a sequence length is an Int"
    (request (prim "seq.len[Int]" |> fun atom => "[" ++ atom ++ "]")
      "[{\"kind\":\"literal\",\"literal\":{\"type\":\"seq-int\",\"value\":[7,8,9]}}]")
    ("\"status\":\"success\",\"stack\":[" ++ int "3" ++ "]")
  expectContains "a Boolean sequence length is an Int"
    (request ("[" ++ prim "seq.len[Bool]" ++ "]")
      "[{\"kind\":\"literal\",\"literal\":{\"type\":\"seq-bool\",\"value\":[true,false]}}]")
    ("\"status\":\"success\",\"stack\":[" ++ int "2" ++ "]")
  -- Integer literals and starting values outside the range are refused, as
  -- the compiler and the target request check refuse them; the bounds
  -- themselves are accepted.
  let outside := "integer outside the signed 64-bit range"
  for value in ["9223372036854775808", "-9223372036854775809", "18446744073709551616"] do
    expectRefused s!"the literal {value} is refused" (validRequest ("[" ++ lit value ++ "]")) outside
    expectRefused s!"the starting value {value} is refused" (request "[]" ("[" ++ int value ++ "]"))
      outside
    expectRefused s!"the sequence literal element {value} is refused"
      (validRequest ("[{\"kind\":\"lit\",\"value\":{\"type\":\"seq-int\",\"value\":[1," ++
        value ++ "]}}]")) outside
    expectRefused s!"the starting sequence element {value} is refused"
      (request "[]" ("[{\"kind\":\"literal\",\"literal\":{\"type\":\"seq-int\",\"value\":[" ++
        value ++ "]}}]")) outside
    expectRefused s!"a starting quotation holding {value} is refused"
      (request "[]" ("[{\"kind\":\"quotation\",\"body\":[" ++ lit value ++ "],\"usage\":\"many\"}]"))
      outside
    -- The same check reaches every depth: nested quotations, a pushed value and
    -- the dictionary's bodies.
    let seq := "{\"kind\":\"lit\",\"value\":{\"type\":\"seq-int\",\"value\":[1," ++ value ++ "]}}"
    let quoted (atom : String) := "{\"kind\":\"quotation\",\"body\":[" ++ atom ++ "]}"
    for (shape, atom) in [("literal", lit value), ("sequence literal", seq)] do
      expectRefused s!"the {shape} {value} in a nested quotation is refused"
        (validRequest ("[" ++ quoted (quoted atom) ++ "]")) outside
      for (place, body) in [("", atom), (" quotation", quoted atom)] do
        expectRefused s!"the {shape} {value} in a dictionary body{place} is refused"
          (dictionaryRequest "[]" ("[" ++ body ++ "]")) outside
    expectRefused s!"the pushed value {value} is refused"
      (validRequest ("[{\"kind\":\"push\",\"value\":" ++ int value ++ "}]")) outside
    -- The decoder the compiler shares is not the runner's check: it must leave
    -- the literal for `firth.compile.unsupported-literal` to report.
    match Lean.Json.parse ("[" ++ lit value ++ "," ++ quoted seq ++ "]") >>= decodeProgram [] with
    | .ok _ => pure ()
    | .error error => fail s!"decodeProgram refuses {value}: {error}"
  expectContains "an in-range dictionary body is accepted"
    (dictionaryRequest "[{\"kind\":\"word\",\"name\":\"w\"}]" ("[" ++ lit max ++ "]"))
    ("\"status\":\"success\",\"stack\":[" ++ int max ++ "]")
  for value in [max, min] do
    expectContains s!"the literal {value} runs" (validRequest ("[" ++ lit value ++ "]"))
      ("\"status\":\"success\",\"stack\":[" ++ int value ++ "]")
    expectContains s!"the starting value {value} runs" (request "[]" ("[" ++ int value ++ "]"))
      ("\"status\":\"success\",\"stack\":[" ++ int value ++ "]")
  -- A World carries the state of the outside. Its JSON form comes back with
  -- the members in this order, and the run's observation lists the state of
  -- the World it left. Members, file names and file entries that do not fit
  -- are refused.
  let state (args files : String) : String :=
    "{\"args\":" ++ args ++ ",\"files\":" ++ files ++
      ",\"stderr\":\"\",\"stdin\":\"a\\nb\",\"stdout\":\"\"}"
  let world (state : String) : String := "{\"kind\":\"world\",\"state\":" ++ state ++ "}"
  let files := "[{\"contents\":\"x\",\"name\":\"a\"}," ++
    "{\"contents\":{\"bytes\":[255]},\"name\":\"b\",\"writable\":false}," ++
    "{\"name\":{\"bytes\":[200]},\"unreadable\":true}]"
  let full := state "[\"-l\",{\"bytes\":[254]}]" files
  expectContains "a World's state comes back whole" (request "[]" ("[" ++ world full ++ "]"))
    ("\"stack\":[" ++ world full ++ "]")
  expectContains "the observation is the state" (request "[]" ("[" ++ world full ++ "]"))
    ("\"world_observation\":{\"states\":[" ++ full ++ "]}")
  expectContains "a run without a World observes none" (validRequest "[]")
    "\"world_observation\":{\"states\":[]}"
  expectContains "a World moves through a quotation"
    (request "[{\"kind\":\"quote\"},{\"kind\":\"call\"}]" ("[" ++ world full ++ "]"))
    ("\"stack\":[" ++ world full ++ "]")
  let refuse (name state needle : String) : IO Unit :=
    expectRefused name (request "[]" ("[" ++ world state ++ "]")) needle
  refuse "files out of order" (state "[]" ("[{\"contents\":\"\",\"name\":\"b\"}," ++
    "{\"contents\":\"\",\"name\":\"a\"}]")) "strictly increasing"
  refuse "one name twice" (state "[]" ("[{\"contents\":\"\",\"name\":\"a\"}," ++
    "{\"contents\":\"\",\"name\":\"a\"}]")) "strictly increasing"
  refuse "an empty file name" (state "[]" "[{\"contents\":\"\",\"name\":\"\"}]") "not empty"
  refuse "a file name holding a zero byte"
    (state "[]" "[{\"contents\":\"\",\"name\":\"a\\u0000\"}]") "no zero byte"
  refuse "a file with neither contents nor unreadable" (state "[]" "[{\"name\":\"a\"}]")
    "exactly one of"
  refuse "a file with both" (state "[]"
    "[{\"contents\":\"\",\"name\":\"a\",\"unreadable\":true}]") "exactly one of"
  refuse "an unknown file member" (state "[]"
    "[{\"contents\":\"\",\"name\":\"a\",\"mode\":7}]") "unknown member mode"
  refuse "a missing member" "{\"args\":[],\"files\":[],\"stderr\":\"\",\"stdin\":\"\"}"
    "missing member stdout"
  expectRefused "the old World form is refused" (request "[]" "[{\"kind\":\"world\",\"id\":0}]")
    "value: unknown field"
  let empty := state "[]" "[]"
  expectRefused "two Worlds" (request "[]" ("[" ++ world empty ++ "," ++ world empty ++ "]"))
    "at most one World"
  expectRefused "a World in the program"
    (request ("[{\"kind\":\"push\",\"value\":" ++ world empty ++ "}]") "[]")
    "on the starting stack only"
  -- The runner does not type-check, and `drop` removes any value: only a
  -- well-typed program is sure to keep its World (`dec.world-primitives`).
  expectContains "an ill-typed drop loses the World"
    (request "[{\"kind\":\"drop\"}]" ("[" ++ world empty ++ "]"))
    "\"cost\":{\"steps\":1,\"total\":1},\"trap\":null,\"world_observation\":{\"states\":[]}}"
  -- A starting quotation states its own usage. Were one that holds a World
  -- accepted as `many`, `dup` would leave the run with two Worlds. It is
  -- refused at any depth, and as `linear` too: the VM and the target semantics
  -- take no starting quotation at all.
  let push (value : String) := "{\"kind\":\"push\",\"value\":" ++ value ++ "}"
  let starting (usage atom : String) :=
    "{\"kind\":\"quotation\",\"body\":[" ++ atom ++ "],\"usage\":\"" ++ usage ++ "\"}"
  for usage in ["many", "linear"] do
    for (place, atom) in [("", push (world empty)),
        (" in an inner quotation", "{\"kind\":\"quotation\",\"body\":[" ++ push (world empty) ++ "]}"),
        (" in a pushed quotation", push (starting usage (push (world empty))))] do
      expectRefused s!"a World{place} in a starting quotation stated {usage}"
        (request "[{\"kind\":\"dup\"}]" ("[" ++ starting usage atom ++ "]"))
        "inside a starting quotation"
  -- A type nobody declared has no value, and an empty sequence of it has no
  -- item that would show it.
  for (element, value) in [("@R", "[]"), ("Seq(@R)", "[[]]")] do
    let absent := "{\"type\":\"seq\",\"element\":\"" ++ element ++ "\",\"value\":" ++ value ++ "}"
    expectRefused s!"a starting sequence of {element}"
      (request "[{\"kind\":\"drop\"}]" ("[{\"kind\":\"literal\",\"literal\":" ++ absent ++ "}]"))
      s!"literal.element: {element} has a type that is not declared"
    expectRefused s!"a literal sequence of {element}"
      (validRequest ("[{\"kind\":\"lit\",\"value\":" ++ absent ++ "}]"))
      s!"literal.element: {element} has a type that is not declared"
  expectContains "a starting quotation without a World is accepted"
    (request "[{\"kind\":\"call\"}]" ("[" ++ starting "many" (lit "7") ++ "]"))
    ("\"status\":\"success\",\"stack\":[" ++ int "7" ++ "]")

  -- A trace event shows a World without its state and a quotation without its
  -- body, and has no residual program; the final stack is whole. By hand: with
  -- the World on the stack, `[7]` is pushed and dropped.
  expectContains "a trace event repeats no state, body or program"
    (request ("[{\"kind\":\"quotation\",\"body\":[" ++ lit "7" ++ "]},{\"kind\":\"drop\"}]")
      ("[" ++ world empty ++ "]"))
    ("\"stack\":[" ++ world empty ++ "],\"trace\":[" ++
      "{\"index\":0,\"stack\":[{\"kind\":\"world\"}],\"cost\":1}," ++
      "{\"index\":1,\"stack\":[{\"kind\":\"world\"},{\"kind\":\"quotation\"}],\"cost\":1}]")
  outputCost

end Firth.ReferenceRunTest

def main (_args : List String) : IO Unit := Firth.ReferenceRunTest.main
