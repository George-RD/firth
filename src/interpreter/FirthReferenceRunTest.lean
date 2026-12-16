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

private def request (program stack : String) (fuel : Nat := 8) : String :=
  "{\"request_id\":\"request-1\",\"checked_kernel\":{\"checking_state\":\"checked\",\"proof_state\":\"available\",\"gamma_version\":\"0.9\",\"program\":"
    ++ program ++ "},\"initial_stack\":" ++ stack ++ ",\"dictionary\":{},\"gamma_version\":\"0.9\",\"fuel\":"
    ++ toString fuel ++ "}"

private def validRequest (program : String) (fuel : Nat := 8) : String :=
  request program "[]" fuel

def main : IO Unit := do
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
    (request "[{\"kind\":\"prim\",\"name\":\"+\"}]"
      "[{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":2}},{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":3}}]")
    "\"value\":5"
  expectContains "subtraction goes below zero"
    (request "[{\"kind\":\"prim\",\"name\":\"-\"}]"
      "[{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":3}},{\"kind\":\"literal\",\"literal\":{\"type\":\"int\",\"value\":5}}]")
    "\"value\":-2"
  expectContains "negative literal executes"
    (validRequest "[{\"kind\":\"lit\",\"value\":{\"type\":\"int\",\"value\":-7}}]")
    "\"value\":-7"
  expectError "the old nat literal type is refused"
    (validRequest "[{\"kind\":\"lit\",\"value\":{\"type\":\"nat\",\"value\":7}}]")
  expectError "internal primitive name rejected"
    (validRequest "[{\"kind\":\"prim\",\"name\":\"addInt\"}]")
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
  expectError "malformed JSON" "{"
  expectError "unchecked kernel"
    "{\"request_id\":\"request-1\",\"checked_kernel\":{\"checking_state\":\"unchecked\",\"proof_state\":\"available\",\"gamma_version\":\"0.9\",\"program\":[]},\"initial_stack\":[],\"dictionary\":{},\"gamma_version\":\"0.9\",\"fuel\":1}"
  expectError "unsupported Gamma"
    "{\"request_id\":\"request-1\",\"checked_kernel\":{\"checking_state\":\"checked\",\"proof_state\":\"available\",\"gamma_version\":\"0.10\",\"program\":[]},\"initial_stack\":[],\"dictionary\":{},\"gamma_version\":\"0.10\",\"fuel\":1}"

end Firth.ReferenceRunTest

def main (_args : List String) : IO Unit := Firth.ReferenceRunTest.main
