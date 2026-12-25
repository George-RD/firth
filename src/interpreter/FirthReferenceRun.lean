import Firth.Primitives
import Firth.ReferenceLoop
import compiler.Firth.KernelStart
import compiler.Firth.WordTypeJson
import agent.Firth.Agent.JsonMembers
import agent.Firth.Agent.DataJson
import agent.Firth.Agent.WorldJson
import Lean.Data.Json

namespace Firth.ReferenceRun
open Lean
open Firth.Interpreter
open Firth.Compiler

private def err (s : String) : Except String α := .error s
private def field (name : String) : List (String × Json) → Option Json
  | [] => none
  | (key, value) :: rest => if key == name then some value else field name rest
private def fields (context : String) : Json → Except String (List (String × Json))
  | .obj values =>
      let values := values.toList
      let rec unique : List (String × Json) → Bool
        | [] => true
        | (key, _) :: rest => !rest.any (fun (other, _) => key == other) && unique rest
      if unique values then pure values else err s!"{context}: duplicate field"
  | _ => err s!"{context}: expected object"
private def object (context : String) (value : Json) (allowed required : List String) :
    Except String (List (String × Json)) := do
  let values ← fields context value
  if values.any (fun (key, _) => !allowed.any (· == key)) then err s!"{context}: unknown field"
  else if required.any (fun key => (field key values).isNone) then err s!"{context}: missing field"
  else pure values
private def exactMembers (context : String) (values : List (String × Json))
    (allowed required : List String) : Except String Unit :=
  if values.any (fun (key, _) => !allowed.any (· == key)) then err s!"{context}: unknown field"
  else if required.any (fun key => (field key values).isNone) then err s!"{context}: missing field"
  else pure ()
private def required (context name : String) (values : List (String × Json)) : Except String Json :=
  match field name values with | some value => pure value | none => err s!"{context}: missing {name}"
private def str (context : String) : Json → Except String String
  | .str value => pure value | _ => err s!"{context}: expected string"
private def nat (context : String) : Json → Except String Nat
  | value => match value.getNat? with | .ok value => pure value | .error _ => err s!"{context}: expected nat"
private def integer (context : String) : Json → Except String Int
  | value => match value.getInt? with | .ok value => pure value | .error _ => err s!"{context}: expected int"
private def bool (context : String) : Json → Except String Bool
  | .bool value => pure value | _ => err s!"{context}: expected bool"
private def array (context : String) : Json → Except String (List Json)
  | .arr values => pure values.toList | _ => err s!"{context}: expected array"
private def nonempty (context value : String) : Except String String :=
  if value.isEmpty then err s!"{context}: empty string" else pure value
private def reqStr (context name : String) (values : List (String × Json)) : Except String String := do
  str s!"{context}.{name}" (← required context name values)
private def reqNat (context name : String) (values : List (String × Json)) : Except String Nat := do
  nat s!"{context}.{name}" (← required context name values)
private def usage : Json → Except String Usage
  | .str "many" => pure .many | .str "linear" => pure .linear | _ => err "invalid usage"

private def literal (decls : Decls) (value : Json) : Except String Literal :=
  Firth.Agent.decodeLiteral decls "literal" value

mutual
  /-- Decodes the canonical JSON encoding of a kernel program.

  This is public so the compile adapter can decode a checked-kernel record
  with exactly the decoder the reference interpreter uses. Two adapters that
  disagreed about which programs are well formed would make a differential
  comparison meaningless. Integers are not range-checked here: the compiler
  refuses an out-of-range literal itself, naming the word that holds it
  (`firth.compile.unsupported-literal`), and the runner refuses one in
  `decodeRequest`. `decls` are the types the program declares. -/
  partial def decodeProgram (decls : Decls) (value : Json) : Except String Program := do
    let items ← array "program" value
    let rec go : List Json → Except String Program
      | [] => pure .empty
      | item :: rest => .cons <$> decodeAtom decls item <*> go rest
    go items
  private partial def decodeValue (decls : Decls) (input : Json) : Except String Value := do
    let values ← object "value" input ["kind", "literal", "body", "usage", "state"] ["kind"]
    let kind ← reqStr "value" "kind" values
    let allowed := if kind == "literal" then ["kind", "literal"]
      else if kind == "quotation" then ["kind", "body", "usage"]
      else if kind == "world" then ["kind", "state"] else ["kind"]
    let _ ← exactMembers "value" values allowed allowed
    match kind with
    | "literal" => .literal <$> literal decls (← required "value" "literal" values)
    | "quotation" => .quotation <$> decodeProgram decls (← required "value" "body" values) <*> usage (← required "value" "usage" values)
    | "world" => .world <$> Firth.Agent.decodeWorldJson "value.state" (← required "value" "state" values)
    | _ => err s!"unsupported value kind {kind}"
  private partial def decodeAtom (decls : Decls) (input : Json) : Except String Atom := do
    let values ← object "atom" input ["kind", "value", "body", "name", "depth"] ["kind"]
    let kind ← reqStr "atom" "kind" values
    let allowed := if kind == "lit" || kind == "push" then ["kind", "value"]
      else if kind == "quotation" then ["kind", "body"]
      else if kind == "word" || kind == "prim" then ["kind", "name"]
      else if kind == "pick" || kind == "roll" then ["kind", "depth"] else ["kind"]
    let _ ← exactMembers "atom" values allowed allowed
    match kind with
    | "lit" => .lit <$> literal decls (← required "atom" "value" values)
    | "push" => .push <$> decodeValue decls (← required "atom" "value" values)
    | "quotation" => .quotation <$> decodeProgram decls (← required "atom" "body" values)
    | "dup" => pure .dup | "drop" => pure .drop | "swap" => pure .swap | "dip" => pure .dip
    | "call" => pure .call | "compose" => pure .compose | "quote" => pure .quote | "if" => pure .ifThenElse
    | "pick" => .pick <$> reqNat "atom" "depth" values
    | "roll" => .roll <$> reqNat "atom" "depth" values
    | "word" => .word <$> (nonempty "atom.name" =<< reqStr "atom" "name" values)
    | "prim" => (.prim ∘ PrimKey.ofSpelling) <$> (nonempty "atom.name" =<< reqStr "atom" "name" values)
    | _ => err s!"unsupported atom kind {kind}"
end

/-- A decoded request. -/
structure Request where
  requestId : String
  /-- The word that runs, and every word of the dictionary at its declared type.
  None for a request that says `"typing": null`, which nothing is known of: it
  runs whatever its types. -/
  typing : Option (String × List KernelTyping.Word)
  program : Program
  stack : Stack
  dictionary : Dictionary
  /-- The types the program declares. It runs under `standardGamma decls`. -/
  decls : Decls
  fuel : Nat
  /-- Whether the answer has a trace. It has, unless the request says
  `"trace": false`. -/
  traced : Bool

private def marker (context : String) (values : List (String × Json)) : Except String Unit := do
  if (← reqStr context "checking_state" values) != "checked" then err s!"{context}: checking unavailable"
  if (← reqStr context "proof_state" values) != "available" then err s!"{context}: proof unavailable"

/-- The type every dictionary entry carries in an export and in a run with no
`typing`. `step` and `run` never read an entry's type, only its body
(`step_bodies`). -/
def adapterWordType : WordType :=
  { rowVariables := ["ρ"], input := .row "ρ", output := .row "ρ" }

private def decodeDictionary (decls : Decls) (value : Json) : Except String (Dictionary × List (String × Program)) := do
  let entries ← fields "dictionary" value
  let rec go : List (String × Json) → Except String (List (String × WordEntry))

    | [] => pure []
    | (name, entryJson) :: rest => do
        let context := s!"dictionary.{name}"
        let values ← object context entryJson ["checking_state", "proof_state", "program"]
          ["checking_state", "proof_state", "program"]
        marker context values
        let body ← decodeProgram decls (← required context "program" values)
        let tail ← go rest
        pure ((name, { type := adapterWordType, body := body }) :: tail)
  let entries ← go entries
  let dictionary : Dictionary := fun name => entries.find? (fun (entry, _) => entry == name) |>.map (·.2)
  pure (dictionary, entries.map fun (name, entry) => (name, entry.body))

/-- Refuses a literal holding an integer outside the signed 64-bit range, as the
target does (the compiler's `firth.compile.unsupported-literal` and the target
request check in `TargetRun.lean`), so no run starts from a value no VM run can
hold (`dec.int64-arithmetic`). One that nests too deep is refused as every host
does. -/
private def validateLiteral (context : String) (literal : Literal) : Except String Unit := do
  if let some error := Firth.Agent.tooDeep? context literal then err error
  match literal.firstOutOfRange with
  | none => pure ()
  | some value => err s!"literal {value}: integer outside the signed 64-bit range"

/- What `decodeRequest` requires of every program and value it runs, at any
quotation depth: words and primitives exist, integers are in range, and no
literal nests too deep. -/
mutual
  private partial def validateProgram (gamma : Gamma) (dictionary : Dictionary) : Program → Except String Unit
    | .empty => pure ()
    | .cons head tail => do
        validateAtom gamma dictionary head
        validateProgram gamma dictionary tail
  private partial def validateValue (gamma : Gamma) (dictionary : Dictionary) (context : String) : Value → Except String Unit
    | .literal value => validateLiteral context value
    | .world _ => pure ()
    | .quotation body _ => validateProgram gamma dictionary body
  private partial def validateAtom (gamma : Gamma) (dictionary : Dictionary) : Atom → Except String Unit
    | .lit value => validateLiteral "literal" value
    | .push value => validateValue gamma dictionary "literal" value
    | .quotation body => validateProgram gamma dictionary body
    | .word name => if dictionary name |>.isSome then pure () else err s!"unknown dictionary word {name}"
    | .prim name => if gamma.primitive name |>.isSome then pure () else err s!"unknown primitive {name.render}"
    | _ => pure ()
end

/-- The member `typing`: `null`, or the word that runs and the elaborator's
`erased_word_types`, which has to give every word of the dictionary a type. The
word's body has to be the program the request runs. -/
private def decodeTyping (program : Program) (bodies : List (String × Program)) (value : Json) :
    Except String (Option (String × List KernelTyping.Word)) := do
  if value.isNull then return none
  let values ← object "request.typing" value ["entry", "word_types"] ["entry", "word_types"]
  let entry ← reqStr "request.typing" "entry" values
  let types ← (← array "request.typing.word_types" (← required "request.typing" "word_types" values)).mapM
    WordTypeJson.decodeErasedType
  if types.length != bodies.length then err "request.typing.word_types does not cover the dictionary"
  let words ← bodies.mapM fun (name, body) => match types.lookup name with
    | some scheme => pure (name, scheme, body)
    | none => err s!"request.typing.word_types is missing {name}"
  match bodies.lookup entry with
  | none => err s!"request.typing.entry: unknown dictionary word {entry}"
  | some body =>
      if body != program then err s!"request.typing.entry: the program is not the body of {entry}"
  pure (some (entry, words))

/-- Decodes a run request. The runner executes under `standardGamma` of
the types the request declares, which is `Firth.Logic.int64Gamma` when it declares
none (`Firth/Primitives.lean`): every primitive whose result can leave the signed
64-bit range faults there, as the VM's does, and every integer literal and
starting value outside that range is refused (`validateLiteral`). Gamma 0.10 is the first
version run this way; a request for an earlier version, whose integers were
unbounded, is refused rather than run differently. -/
def decodeRequest (value : Json) : Except String Request := do
  let values ← object "request" value
    ["request_id", "checked_kernel", "initial_stack", "dictionary", "typing", "gamma_version", "fuel", "types", "trace"]
    ["request_id", "checked_kernel", "initial_stack", "dictionary", "typing", "gamma_version", "fuel"]
  let requestId ← nonempty "request_id" =<< reqStr "request" "request_id" values
  let version ← reqStr "request" "gamma_version" values
  if version != "0.15" then err "unsupported gamma version"
  let decls ← Firth.Agent.decodeTypesOf "request" (field "types" values)
  let gamma := standardGamma decls
  let kernel ← object "checked_kernel" (← required "request" "checked_kernel" values)
    ["checking_state", "proof_state", "gamma_version", "program"]
    ["checking_state", "proof_state", "gamma_version", "program"]
  marker "checked_kernel" kernel
  if (← reqStr "checked_kernel" "gamma_version" kernel) != version then err "gamma version mismatch"
  let body ← decodeProgram decls (← required "checked_kernel" "program" kernel)
  let jsonStack ← array "initial_stack" (← required "request" "initial_stack" values)
  let rec stack : List Json → Except String Stack
    | [] => pure []
    | item :: rest => .cons <$> decodeValue decls item <*> stack rest
  let decodedStack ← stack jsonStack
  let initialStack := decodedStack.reverse
  let (dictionary, bodies) ← decodeDictionary decls (← required "request" "dictionary" values)
  let dictionaryBodies := bodies.map (·.2)
  let rec validateStack : Stack → Except String Unit
    | [] => pure ()
    | value :: rest => do
        validateValue gamma dictionary "request.initial_stack" value
        validateStack rest
  validateStack initialStack
  -- A program that is run twice, or a word, would copy a World in its body.
  if !(observeWorldProgram body ++ dictionaryBodies.flatMap observeWorldProgram).isEmpty then
    err "a World can be on the starting stack only"
  -- A quotation states its own usage, so one stated `many` could be copied with
  -- the World in it. The target takes no starting quotation at all.
  if initialStack.any fun value => match value with
      | .quotation body _ => !(observeWorldProgram body).isEmpty
      | _ => false then
    err "a World cannot be inside a starting quotation"
  if (observeWorld initialStack).length > 1 then err "a run has at most one World"
  validateProgram gamma dictionary body
  for dictionaryBody in dictionaryBodies do
    validateProgram gamma dictionary dictionaryBody
  let typing ← decodeTyping body bodies (← required "request" "typing" values)
  let fuel ← reqNat "request" "fuel" values
  let traced ← match field "trace" values with
    | none => pure true
    | some (.bool traced) => pure traced
    | some _ => err "request.trace: expected boolean"
  pure { requestId, typing, program := body, stack := initialStack, dictionary, decls, fuel, traced }

/-- What runs: a dictionary and the configuration it starts from. -/
structure Start where
  dictionary : Dictionary
  config : Config

/-- What a request runs. One with `typing` runs only what the kernel's rules
type: every word at its declared type, and the entry on the starting stack
(`KernelTyping.checkRun`). -/
def startOf (request : Request) : Except String Start :=
  match request.typing with
  | none => pure { dictionary := request.dictionary, config := { stack := request.stack, program := request.program } }
  | some (entry, words) =>
      match KernelTyping.checkRun request.decls words entry request.stack with
      | .error (.words error) => err s!"request.typing: {(KernelTyping.StartError.words error).message}"
      | .error error => err s!"request.initial_stack: {error.message}"
      | .ok typed => match typed.dictionary entry with
          | some word => pure { dictionary := typed.dictionary, config := { stack := request.stack, program := word.body } }
          | none => err s!"unknown dictionary word {entry}"

/-- Runs a request from its start. -/
def Start.run (start : Start) (request : Request) : Execution :=
  execute (standardGamma request.decls) start.dictionary request.traced request.fuel start.config

/-- Type safety of the runner: a request with `typing` runs the dictionary with the
types it declares, from a stack that fits the entry's declared input, and the run
ends with a stack of the entry's declared output at the same instance (`Fits`), or
at a fault of a primitive declared partial, or when its fuel is spent
(`SafeExecution`). Nothing is assumed of the request. -/
theorem startOf_safe {request : Request} {typing : String × List KernelTyping.Word} {start : Start}
    (typed : request.typing = some typing) (accepted : startOf request = .ok start) :
    ∃ (entries : Entries) (word : WordEntry) (output : StackType),
      typing.2.mapM KernelTyping.entryOf = some entries ∧ start.dictionary = entries.dictionary ∧
      start.dictionary typing.1 = some word ∧
      DictionaryWellTyped (standardGamma request.decls) start.dictionary ∧
      KernelTyping.Fits (standardGamma request.decls) start.dictionary word.type request.stack output ∧
      SafeExecution (standardGamma request.decls) start.dictionary start.dictionary output request.fuel
        (start.run request) := by
  obtain ⟨entry, words⟩ := typing
  simp only [startOf, typed] at accepted
  split at accepted
  · cases accepted
  · cases accepted
  · rename_i checked
    obtain ⟨wellTyped, mapped, word, output, known, fits, here⟩ := KernelTyping.checkRun_sound checked
    rw [known] at accepted
    cases accepted
    exact ⟨_, word, output, mapped, rfl, known, wellTyped, fits, execute_safe wellTyped rfl here request.traced request.fuel⟩

private def quote (value : String) : String := (Json.str value).compress
private def obj (values : List (String × String)) : String := "{" ++ String.intercalate "," (values.map fun (key, value) => quote key ++ ":" ++ value) ++ "}"
private def arr (values : List String) : String := "[" ++ String.intercalate "," values ++ "]"
private def number (value : Nat) : String := toString value
mutual
  /- Each of these writes at the end of `out`. A text made for each value and put
  into that of the value around it would be copied once for every quotation
  around it, and those nest as deep as a run makes them. -/
  private def writeProgram (decls : Decls) : Program → String → String
    | .empty, out => out ++ "[]"
    | .cons head tail, out => writeAtoms decls tail (writeAtom decls head (out ++ "[")) ++ "]"
  private def writeAtoms (decls : Decls) : Program → String → String
    | .empty, out => out | .cons head tail, out => writeAtoms decls tail (writeAtom decls head (out ++ ","))
  private def writeAtom (decls : Decls) : Atom → String → String
    | .lit value, out => out ++ obj [("kind", quote "lit"), ("value", (Firth.Agent.literalJson decls value).compress)]
    | .push value, out => writeValue decls value (out ++ "{\"kind\":\"push\",\"value\":") ++ "}"
    | .quotation body, out => writeProgram decls body (out ++ "{\"kind\":\"quotation\",\"body\":") ++ "}"
    | .dup, out => out ++ obj [("kind", quote "dup")] | .drop, out => out ++ obj [("kind", quote "drop")]
    | .swap, out => out ++ obj [("kind", quote "swap")]
    | .pick depth, out => out ++ obj [("kind", quote "pick"), ("depth", number depth)]
    | .roll depth, out => out ++ obj [("kind", quote "roll"), ("depth", number depth)]
    | .dip, out => out ++ obj [("kind", quote "dip")] | .call, out => out ++ obj [("kind", quote "call")]
    | .compose, out => out ++ obj [("kind", quote "compose")] | .quote, out => out ++ obj [("kind", quote "quote")]
    | .ifThenElse, out => out ++ obj [("kind", quote "if")]
    | .word name, out => out ++ obj [("kind", quote "word"), ("name", quote name)]
    | .prim key, out => out ++ obj [("kind", quote "prim"), ("name", quote key.render)]
  private def writeValue (decls : Decls) : Value → String → String
    | .literal value, out =>
        out ++ obj [("kind", quote "literal"), ("literal", (Firth.Agent.literalJson decls value).compress)]
    | .quotation body usage, out => writeProgram decls body (out ++ "{\"kind\":\"quotation\",\"body\":") ++
        (match usage with | .many => ",\"usage\":\"many\"}" | .linear => ",\"usage\":\"linear\"}")
    | .world state, out => out ++ obj [("kind", quote "world"), ("state", (Firth.Agent.worldJson state).compress)]
end
private def valueJson (decls : Decls) (value : Value) : String := writeValue decls value ""
private def stackJson (decls : Decls) (stack : Stack) : String :=
  arr (stack.reverse.map (valueJson decls))
/-- A value as a trace event shows it. A quotation is without its body and a
`World` without its state, since an event is written for every step and would
repeat them each time. No reader of a trace compares a quotation's body, and
the final stack and `world_observation` give both whole. A literal is whole:
the comparison with the VM's trace reads it. -/
private def traceValueJson (decls : Decls) : Value → String
  | .literal value => valueJson decls (.literal value)
  | .quotation _ _ => obj [("kind", quote "quotation")]
  | .world _ => obj [("kind", quote "world")]
private def traceJson (decls : Decls) (trace : List TraceEntry) : String :=
  arr ((trace.zip (List.range trace.length)).map (fun item =>
    let traceEntry := item.1
    let index := item.2
    obj [("index", number index), ("stack", arr (traceEntry.stack.reverse.map (traceValueJson decls))),
      ("cost", number traceEntry.cost)]))
/-- The state of every World the configuration still holds, on the stack or
captured. A run holds at most the one it started with. -/
private def worldObservationJson (config : Config) : String :=
  obj [("states", arr ((observeWorld config.stack ++ observeWorldProgram config.program).map
    fun state => (Firth.Agent.worldJson state).compress))]
mutual
  /-- What is left of `left` bytes after a value is written out, or `none` if
  it takes more (`Firth.Agent.boundedResponse`). Its literals and the names in
  its program count whole, and the rest as less than it is written with. -/
  private partial def takeValue (decls : Decls) (left : Nat) (value : Value) : Option Nat := do
    match value with
    | .literal literal => Firth.Agent.takeStackLiteral decls literal left
    | .quotation body _ => takeProgram decls (← Firth.Agent.takeBytes 14 left) body
    | .world _ => Firth.Agent.takeBytes 14 left

  private partial def takeProgram (decls : Decls) (left : Nat) : Program → Option Nat
    | .empty => some left
    | .cons atom rest => do
        let left ← Firth.Agent.takeBytes 13 left
        let left ← match atom with
          | .lit literal => Firth.Agent.takeLiteral decls literal left
          | .push value => takeValue decls left value
          | .quotation body => takeProgram decls left body
          | .word name => Firth.Agent.takeBytes name.utf8ByteSize left
          | .prim key => Firth.Agent.takeBytes key.render.utf8ByteSize left
          | _ => pure left
        takeProgram decls left rest
end

/-- The same for all the values of an answer: the last stack, and that of each
step, where a quotation has no body. -/
private def takeExecution (decls : Decls) (execution : Execution) (left : Nat) : Option Nat := do
  let left ← execution.config.stack.foldlM (takeValue decls) left
  execution.trace.foldlM (init := left) fun left entry =>
    entry.stack.foldlM (init := left) fun left value => match value with
      | .literal _ => takeValue decls left value
      | _ => Firth.Agent.takeBytes 14 left

private def output (request : Request) (execution : Execution) : String := obj [
  ("request_id", quote request.requestId), ("status", quote execution.status),
  ("stack", stackJson request.decls execution.config.stack), ("trace", if request.traced then traceJson request.decls execution.trace else "null"),
  ("cost", obj [("steps", number execution.steps), ("total", number execution.cost)]),
  ("trap", match execution.trap with | none => "null" | some value => quote value),
  ("world_observation", worldObservationJson execution.config)]

private def validateJsonMembers (input : String) : Except String Unit :=
  match Firth.Agent.rejectDuplicateMembers input with
  | .ok () => pure ()
  | .error .duplicate => err "duplicate JSON field"
  | .error .malformed => err "malformed JSON"

/-- Request bytes in, response bytes out, at most `maxResponse` of them. -/
def runRequest (input : String) (maxResponse : Nat := Firth.Agent.maxResponseBytes) : Except String String := do
  validateJsonMembers input
  let json ← match Json.parse input with | .ok value => pure value | .error error => err s!"malformed JSON: {error}"
  let request ← decodeRequest json
  let execution := (← startOf request).run request
  Firth.Agent.boundedResponse maxResponse (takeExecution request.decls execution) fun _ => output request execution

def main (args : List String) : IO Unit := do
  if !args.isEmpty then throw <| IO.userError "firthReferenceRun accepts stdin JSON only"
  let input ← (← IO.getStdin).readToEnd
  match runRequest input with
  | .ok value => IO.println value
  | .error error => IO.eprintln (Json.mkObj (Firth.Agent.errorMembers error)).compress; throw <| IO.userError error

end Firth.ReferenceRun
