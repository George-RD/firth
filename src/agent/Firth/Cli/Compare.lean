import Lean.Data.Json
import agent.Firth.Agent.DataJson
import agent.Firth.Cli.Print

/-!
The agreement checks `firth test` applies to the four executors of one case:
the VM's production executor, which `firth run` uses, its conformance executor,
the Lean target semantics (`firthTargetRun`'s model) and the Lean reference
interpreter (`dec.firth-test-executors`).

`decide` compares how the four ended, and is what every case is judged by.
`classify` also compares the traces of two of them step by step, for
`firth test --trace`: the reference interpreter's and the conformance
executor's (`compareTraces`). The production executor and the target semantics
keep no trace; the target semantics is compared on its result, trap and costs
(`compareTargetSemantics`), as without `--trace`. `classify` reproduces, on the same JSON observations, what the Python gate compares
(`tools/loop/mvp_agent_gate.py`): `compare_target_semantics` for the VM
against the target semantics, and `compare` with `compare_traces` and
`without_faulting_step` for the reference against the VM. The checks, their
order and their tolerances are the gate's; each function below names the gate
function it ports. Three things differ in how a failure is classified, and
two in what is compared:

* The gate is told in advance whether a run must trap (`expected_trap`). Here
  the executors are compared first and the expectation afterwards, so when
  both the VM and the reference trap with the same code, that code is the one
  `compare` is given. When they stop differently that is a disagreement.
* A run whose result the comparison cannot represent (the target semantics
  answering `unsupported`, or a quotation in a final stack once the VM agrees
  with the target semantics and stops as the reference does) is reported as
  unsupported rather than as a disagreement, since no executor is shown wrong.
* Fuel exhaustion is inconclusive, as in the gate, when every executor ran
  out.
  Unlike the gate, it is also inconclusive when only the reference ran out,
  having spent the whole budget and charged no more than the VM's kernel
  cost, while the VM and the target semantics agree
  (`referenceAloneExhausted`): the reference spends fuel on administrative
  steps the VM does not count. Any other partial exhaustion is a
  disagreement.
* A trace counts as cut off at the 4096-event limit only when the VM charged
  more instructions (`cost.steps`) than it recorded (`traceTruncated`). So a
  fault on exactly the 4096th step, the last event the VM keeps, is compared
  in full, where the gate's `without_faulting_step` refuses any trace of 4096
  events.
* For a fault after the trace limit, which neither can compare in full, the
  VM's and the reference's stacks at the fault are still compared here, and
  a difference is a disagreement; the gate stops at the trace.

The manifest `[comparison]` contract check of `compare` is not ported: it
guards the Python gate's manifest, and here the comparison is fixed in code.
-/

namespace Firth.Cli.Compare

open Lean

/-- The largest fuel budget the conformance executor (`firth_vm::MAX_FUEL`) and
the target semantics accept. -/
def maxFuel : Nat := 1000000

/-- The largest fuel budget of a case. The reference and the production executor
have no limit of their own. -/
def maxCaseFuel : Nat := 1000000000

/-- The most frames the conformance executor (`firth_vm::MAX_CALL_DEPTH`) and
the target semantics (`TargetSemantics.maxCallDepth`) hold. -/
def maxCallDepth : Nat := 256

/-- The default fuel budget, as the gate's `FUEL`. -/
def defaultFuel : Nat := 100000

/-- Both hosts record at most this many trace events (`MAX_TRACE_EVENTS`). -/
def maxTraceEvents : Nat := 4096

def portableIntMin : Int := -9223372036854775808
def portableIntMax : Int := 9223372036854775807

def traceAgreed : String := "agreed"
def traceUnsupported : String := "unsupported-quotation-values"
def tracePrefixAgreed : String := "agreed-prefix"

private def fail (message : String) : Except String α := .error message

/-- The member `key` of an object, or `none`. -/
def member (value : Json) (key : String) : Option Json :=
  match value with
  | .obj values => values.get? key
  | _ => none

/-- The member names of an object. -/
def memberNames (value : Json) : List String :=
  match value with
  | .obj values => values.toList.map (·.1)
  | _ => []

/-- Whether an object has exactly the members `names`. -/
def hasExactly (value : Json) (names : List String) : Bool :=
  match value with
  | .obj _ =>
      let own := memberNames value
      own.length == names.length && names.all own.contains
  | _ => false

/-- A JSON integer, as Python's `type(x) is int`: no fraction, no exponent. -/
def asInt? : Json → Option Int
  | .num n => if n.exponent == 0 then some n.mantissa else none
  | _ => none

/-- A JSON array's items. -/
def asArray? : Json → Option (List Json)
  | .arr items => some items.toList
  | _ => none

/-- A JSON string. -/
def asStr? : Json → Option String
  | .str value => some value
  | _ => none

/-- Python's `json.dumps(value, sort_keys=True)` in spirit: a canonical
compact form for messages and for type-exact comparison. -/
def canonical (value : Json) : String := value.compress

private def nonNegative? (value : Option Json) : Option Nat :=
  match value.bind asInt? with
  | some n => if n ≥ 0 then some n.toNat else none
  | none => none

/-- Port of `validate_portable_stack`: every value is a literal of type int,
bool, unit, seq-int, seq-bool, text, seq or node with a well-formed payload.
`decls` are the types the program declares. A text payload
must be in its one portable form (`Firth.Agent.textJson`): a string, or
`{"bytes": [...]}` only for bytes that are not UTF-8, so equal texts compare
equal as JSON. With `worlds`, for a run over a world, a `World` is accepted
too, in the form without its state: the states are compared apart
(`compareWorlds`). -/
def validatePortableStack (stack : Json) (label : String) (ranges : Bool := true)
    (worlds : Bool := false) (decls : Interpreter.Decls := []) : Except String Unit := do
  let some items := asArray? stack | fail s!"{label}: stack is not an array"
  for (value, index) in items.zipIdx do
    let field := s!"{label} stack[{index}]"
    let some kind := member value "kind" | fail s!"{field}: malformed result value"
    if worlds && kind == .str "world" then
      if !hasExactly value ["kind"] then fail s!"{field}: malformed world marker"
      continue
    if kind == .str "quotation" then
      if (member value "literal").isSome then fail s!"{field}: malformed quotation: it has a `literal`"
      fail s!"{field}: unsupported quotation result; body/capture equivalence is not implemented"
    if kind != .str "literal" then
      fail s!"{field}: unsupported result value kind {startOf kind}"
    if !hasExactly value ["kind", "literal"] then fail s!"{field}: malformed result value envelope"
    let some literal := member value "literal" | fail s!"{field}: malformed result literal"
    let some (.str literalType) := member literal "type" | fail s!"{field}: malformed result literal"
    if ["unit", "seq", "node"].contains literalType then
      -- The one form of `Firth.Agent.literalJson`, so equal values compare
      -- equal as JSON.
      Firth.Agent.checkLiteral decls field ranges literal
      continue
    if !["int", "bool", "seq-int", "seq-bool", "text"].contains literalType then
      fail s!"{field}: unsupported result literal type {literalType}"
    if !hasExactly literal ["type", "value"] then fail s!"{field}: malformed result literal envelope"
    let payload := (member literal "value").getD .null
    let inRange (item : Json) : Bool := match asInt? item with
      | some n => !ranges || (portableIntMin ≤ n && n ≤ portableIntMax)
      | none => false
    match literalType with
    | "int" =>
        if !inRange payload then fail s!"{field}: integer payload must be a signed 64-bit integer"
    | "seq-int" =>
        match payload with
        | .arr xs => if !xs.all inRange then
            fail s!"{field}: Seq Int payload must be an array of signed 64-bit integers"
        | _ => fail s!"{field}: Seq Int payload must be an array of signed 64-bit integers"
    | "seq-bool" =>
        match payload with
        | .arr xs => if !xs.all (fun x => x matches .bool _) then
            fail s!"{field}: Seq Bool payload must be an array of booleans"
        | _ => fail s!"{field}: Seq Bool payload must be an array of booleans"
    | "text" =>
        let canonicalText := match Firth.Agent.checkTextJson field payload with
          | .ok ownForm => ownForm
          | .error _ => false
        if !canonicalText then
          fail s!"{field}: Text payload must be a UTF-8 string, or \{\"bytes\": [...]} for bytes that are not UTF-8"
    | _ =>
        if !(payload matches .bool _) then fail s!"{field}: Boolean payload must be true or false"

/-- Whether a value of a stack is a quotation, which is shown as a marker and not checked
further. With a `literal` it is none: that would be shown, unchecked, in its place. -/
def isQuotation (value : Json) : Bool :=
  member value "kind" == some (.str "quotation") && (member value "literal").isNone

/-- The terminal stack of an executor's answer, as `validatePortableStack`
reads it, except that a quotation is left alone: a trap stack may hold one, and
the comparison decides what to do with it. An integer outside the portable range
is well-formed here: an executor that computes one disagrees with the others,
and the comparison reports that. A malformed value is for the caller
to report as a tool failure, not for the comparison to call a disagreement. -/
def validateTerminalStack (stack : Json) (label : String) (worlds : Bool := false)
    (decls : Interpreter.Decls := []) : Except String Unit := do
  let some items := asArray? stack | fail s!"{label}: stack is not an array"
  for (value, index) in items.zipIdx do
    if !isQuotation value then
      validatePortableStack (.arr #[value]) s!"{label} (terminal stack value {index})" (ranges := false)
        (worlds := worlds) (decls := decls)

/-- Port of `validate_pure_world`: neither host lists a world state. -/
def validatePureWorld (reference target : Json) (name : String) : Except String Unit := do
  let pure (world : Json) : Bool :=
    hasExactly world ["states"] && member world "states" == some (.arr #[])
  if !pure reference || !pure target then
    fail s!"{name}: effectful or malformed world observations are not supported by the portable comparison"

/-- A value as a message shows it, cut when it is long. -/
def shortly (value : Json) : String :=
  let text := value.compress
  if text.length ≤ 240 then text
  else s!"{text.take 240}... ({text.length} characters)"

/-- The first member in which two world states differ, with both values. -/
def worldDifference (left right : Json) : Option (String × Json × Json) :=
  ["stdout", "stderr", "files", "stdin", "args"].findSome? fun key =>
    let l := (member left key).getD .null
    let r := (member right key).getD .null
    if l == r then none else some (key, l, r)

/-- The worlds of a run over a world: each executor still holds exactly one,
and all of them have the same state, byte for byte: what was written, the
files, the unread input and the arguments. A run without a world must report
none. Returns the state, or `null` for a run without one. -/
def compareWorlds (observations : List (String × Json)) (name : String) (worlds : Bool) :
    Except String Json := do
  let mut first : Option (String × Json) := none
  for (side, observation) in observations do
    let world := (member observation "world_observation").getD .null
    let some states := (member world "states").bind asArray?
      | fail s!"{name}: malformed world observation from the {side}"
    if !hasExactly world ["states"] then fail s!"{name}: malformed world observation from the {side}"
    match worlds, states with
    | false, [] => pure ()
    | false, _ => fail s!"{name}: the {side} shows a world in a run that was given none"
    | true, [state] =>
        match first with
        | none => first := some (side, state)
        | some (other, expected) =>
            if state != expected then
              match worldDifference expected state with
              | some (key, l, r) =>
                  fail s!"{name}: the world's {key} differs: {other} {shortly l}, {side} {shortly r}"
              | none => fail s!"{name}: the world differs: {other} {shortly expected}, {side} {shortly state}"
    | true, _ => fail s!"{name}: the {side} ended with {states.length} worlds, not one"
  pure ((first.map (·.2)).getD .null)

def referenceEventFields : List String := ["index", "stack", "cost"]
def targetEventFields : List String :=
  ["index", "word", "pc", "stack", "cost", "kernel_cost", "image_version", "frames"]

/-- Whether a stack holds a quotation, as `holds_quotation`. -/
def holdsQuotation (stack : Json) : Bool :=
  ((asArray? stack).getD []).any fun value => member value "kind" == some (.str "quotation")

/-- Port of `validate_trace`. -/
def validateTrace (trace : Option Json) (fields charges : List String) (label : String) :
    Except String (List Json) := do
  let some events := trace.bind asArray? | fail s!"{label}: trace is not an array"
  for (event, index) in events.zipIdx do
    let field := s!"{label} trace[{index}]"
    if !hasExactly event fields then fail s!"{field}: malformed trace event"
    if (member event "index").bind asInt? != some (Int.ofNat index) then
      fail s!"{field}: event index does not match its position"
    for key in charges do
      if (nonNegative? (member event key)).isNone then
        fail s!"{field}: {key} must be a non-negative integer"
    if ((member event "stack").bind asArray?).isNone then fail s!"{field}: stack is not an array"
    if fields.contains "kernel_cost" then
      if (nonNegative? (member event "kernel_cost")).getD 0 > (nonNegative? (member event "cost")).getD 0 then
        fail s!"{field}: kernel charge exceeds the target charge"
  pure events

private def charge (event : Json) (key : String) : Nat := (nonNegative? (member event key)).getD 0

/-- Whether a VM trace was cut at the trace limit, so its faulting event is
not in it. The VM records one event for each instruction it charges until it
holds `maxTraceEvents`, so the trace was cut when the VM charged more
instructions (`cost.steps`) than it holds events. A trace of exactly
`maxTraceEvents` events whose last is the faulting instruction is whole. -/
def traceTruncated (observation : Json) : Bool :=
  match (member observation "trace").bind asArray? with
  | some events =>
      let steps := ((member ((member observation "cost").getD .null) "steps").bind asInt?).getD 0
      events.length ≥ maxTraceEvents && steps > events.length
  | none => false

/-- Port of `compare_traces`: the two traces projected onto kernel-charged
steps must have the same length (or, when either reached the trace limit, are
cut to their common length), the same per-event charges, and, when no
projected stack holds a quotation, equal stacks. Returns the trace label. -/
def compareTraces (reference target : Json) (name : String)
    (referenceCut targetCut : Bool) (worlds : Bool := false)
    (decls : Interpreter.Decls := []) : Except String String := do
  let referenceTrace ← validateTrace (member reference "trace") referenceEventFields ["cost"]
    s!"{name}: reference"
  let targetTrace ← validateTrace (member target "trace") targetEventFields ["cost", "kernel_cost"]
    s!"{name}: target"
  let mut left := referenceTrace.filter (charge · "cost" > 0)
  let mut right := targetTrace.filter (charge · "kernel_cost" > 0)
  let truncated := referenceCut || targetCut
  if truncated then
    let common := min left.length right.length
    left := left.take common
    right := right.take common
  else if left.length != right.length then
    fail s!"{name}: kernel-charged trace lengths differ: reference {left.length} against target {right.length}"
  let place (event : Json) : String :=
    s!"{canonical ((member event "word").getD .null)}@{canonical ((member event "pc").getD .null)}"
  for ((l, r), index) in (left.zip right).zipIdx do
    if charge l "cost" != charge r "kernel_cost" then
      fail s!"{name}: trace event {index} charges {charge l "cost"} against the VM kernel charge {charge r "kernel_cost"} at {place r}"
  if (left ++ right).any (fun event => holdsQuotation ((member event "stack").getD .null)) then
    return traceUnsupported
  for ((l, r), index) in (left.zip right).zipIdx do
    let ls := (member l "stack").getD .null
    let rs := (member r "stack").getD .null
    validatePortableStack ls s!"{name}: reference trace[{index}]" (worlds := worlds) (decls := decls)
    validatePortableStack rs s!"{name}: target trace[{index}]" (worlds := worlds) (decls := decls)
    if ls != rs then
      fail s!"{name}: trace event {index} stack {canonical ls} against {canonical rs} at {place r}"
  pure (if truncated then tracePrefixAgreed else traceAgreed)

/-- Port of `without_faulting_step`: the VM observation at a trap, less the
event and the charges of the instruction that faulted. -/
def withoutFaultingStep (target : Json) (name : String) : Except String Json := do
  let some trace := (member target "trace").bind asArray?
    | fail s!"{name}: target trace does not end at the faulting instruction"
  if trace.isEmpty || trace.length > maxTraceEvents || traceTruncated target then
    fail s!"{name}: target trace does not end at the faulting instruction"
  let _ ← validateTrace (some (.arr trace.toArray)) targetEventFields ["cost", "kernel_cost"]
    s!"{name}: target"
  let last := trace.getLast!
  let cost := (member target "cost").getD .null
  let some lastCost := (member last "cost").bind asInt?
    | fail s!"{name}: target trap event or cost report is malformed"
  let some lastKernel := (member last "kernel_cost").bind asInt?
    | fail s!"{name}: target trap event or cost report is malformed"
  let some total := (member cost "total").bind asInt?
    | fail s!"{name}: target trap event or cost report is malformed"
  let some kernel := (member cost "kernel").bind asInt?
    | fail s!"{name}: target trap event or cost report is malformed"
  if lastKernel ≤ 0 then fail s!"{name}: the target's faulting instruction has no kernel charge"
  let cost := cost.setObjVal! "total" (Json.num (JsonNumber.fromInt (total - lastCost)))
  let cost := cost.setObjVal! "kernel" (Json.num (JsonNumber.fromInt (kernel - lastKernel)))
  pure ((target.setObjVal! "trace" (.arr trace.dropLast.toArray)).setObjVal! "cost" cost)

private def statusOf (observation : Json) : Option Json := member observation "status"
private def trapOf (observation : Json) : Json := (member observation "trap").getD .null

/-- Port of `compare`: terminal status, trap, final stack, kernel cost, worlds
and the bounded traces of the reference against the VM. With
`expectedTrap`, both must have trapped with it. Returns the trace label. -/
def compare (reference target : Json) (name : String) (fuel : Nat)
    (expectedTrap : Option String := none) (worlds : Bool := false)
    (decls : Interpreter.Decls := []) : Except String String := do
  if let some trap := expectedTrap then
    if trap.isEmpty || trap == "fuel-exhausted" then
      fail s!"{name}: {trap} cannot be an expected trap"
  if fuel > maxFuel then fail s!"{name}: fuel must be an integer from 0 to {maxFuel}"
  for (side, observation) in [("reference", reference), ("target", target)] do
    if !(observation matches .obj _) then fail s!"{name}: {side} observation is not an object"
  let exhausted (observation : Json) : Bool :=
    statusOf observation == some (.str "trap") && trapOf observation == .str "fuel-exhausted"
  if exhausted reference && exhausted target then
    fail s!"{name}: both hosts exhausted the budget, which is inconclusive, not agreement"
  for (side, observation) in [("reference", reference), ("target", target)] do
    let required := ["status", "trap", "stack", "trace", "cost", "world_observation"]
    if !required.all (memberNames observation).contains then
      fail s!"{name}: {side} observation is incomplete"
    match expectedTrap with
    | some trap =>
        if statusOf observation != some (.str "trap") || trapOf observation != .str trap then
          fail s!"{name}: {side} did not trap with {trap}: {canonical ((statusOf observation).getD .null)} {canonical (trapOf observation)}"
    | none =>
        if statusOf observation != some (.str "success") || trapOf observation != .null then
          fail s!"{name}: {side} did not terminate successfully: {canonical (trapOf observation)}"
    validatePortableStack ((member observation "stack").getD .null) s!"{name}: {side}" (worlds := worlds) (decls := decls)
  if statusOf reference != statusOf target then
    fail s!"{name}: status {canonical ((statusOf reference).getD .null)} against {canonical ((statusOf target).getD .null)}"
  if trapOf reference != trapOf target then
    fail s!"{name}: trap {canonical (trapOf reference)} against {canonical (trapOf target)}"
  let referenceStack := (member reference "stack").getD .null
  let targetStack := (member target "stack").getD .null
  if referenceStack != targetStack then
    fail s!"{name}: residual stack {canonical referenceStack} against {canonical targetStack}"
  for (side, observation) in [("reference", reference), ("target", target)] do
    let some trace := (member observation "trace").bind asArray?
      | fail s!"{name}: {side} trace is not an array"
    if trace.length > min fuel maxTraceEvents then
      fail s!"{name}: {side} trace is not bounded by the fuel budget and the trace limit"
  -- Whether a side's trace omitted events, judged on its own report before the
  -- VM's faulting event is taken off: a trace of exactly `maxTraceEvents`
  -- events that charged no more is whole and is compared in full.
  let referenceCut := traceTruncated reference
  let targetCut := traceTruncated target
  let target ← if expectedTrap.isSome then withoutFaultingStep target name else pure target
  let referenceCost := (member reference "cost").getD .null
  let targetCost := (member target "cost").getD .null
  if !(referenceCost matches .obj _) || !(targetCost matches .obj _) then
    fail s!"{name}: a cost report is not an object"
  for (side, report, keys) in [("reference", referenceCost, ["total", "steps"]),
      ("target", targetCost, ["total", "kernel", "steps"])] do
    if keys.any (fun key => (nonNegative? (member report key)).isNone) then
      fail s!"{name}: {side} cost report is malformed"
  let referenceTotal := charge referenceCost "total"
  let targetKernel := charge targetCost "kernel"
  if targetKernel > charge targetCost "total" then fail s!"{name}: kernel cost exceeds target total"
  if referenceTotal != targetKernel then
    fail s!"{name}: cost {referenceTotal} against {targetKernel} (target kernel cost)"
  if !worlds then
    validatePureWorld ((member reference "world_observation").getD .null)
      ((member target "world_observation").getD .null) name
  compareTraces reference target name referenceCut targetCut worlds decls

/-- Port of `compare_target_semantics`: the VM and the Lean target semantics
must agree exactly on status, stack (which neither shows where a budget ended a run
without a trace), cost (`steps`, `total`, `kernel`), the
implied word-entry charge, and the trap and its subcode. A semantics run that
ended `unsupported` never agrees. With `exhausted`, runs that ran out of fuel
are compared too. -/
def compareTargetSemantics (vm semantics : Json) (name : String) (exhausted : Bool := false) :
    Except String Unit := do
  let label := s!"{name} target semantics"
  if statusOf semantics == some (.str "unsupported") then
    fail s!"{label}: unsupported by the Lean semantics (trap {canonical (trapOf semantics)}); the VM reported status {canonical ((statusOf vm).getD .null)}, so there is no agreement to check"
  if statusOf semantics != some (.str "success") && statusOf semantics != some (.str "trap") then
    fail s!"{label}: status {canonical ((statusOf semantics).getD .null)} is neither success nor trap"
  if !exhausted && (trapOf vm == .str "fuel-exhausted" || trapOf semantics == .str "fuel-exhausted") then
    fail s!"{label}: a run exhausted its fuel (VM trap {canonical (trapOf vm)}, Lean trap {canonical (trapOf semantics)}), so the comparison is inconclusive"
  if statusOf vm != statusOf semantics then
    fail s!"{label}: status differs: VM {canonical ((statusOf vm).getD .null)}, Lean {canonical ((statusOf semantics).getD .null)}"
  let (vmStack, leanStack) ← match member vm "stack", member semantics "stack" with
    | some .null, some .null => pure ([], [])
    | some (.arr vmStack), some (.arr leanStack) => pure (vmStack.toList, leanStack.toList)
    | _, _ => fail s!"{label}: stack is not an array on both sides"
  for index in List.range (max vmStack.length leanStack.length) do
    let left := (vmStack[index]?.map canonical).getD "<absent>"
    let right := (leanStack[index]?.map canonical).getD "<absent>"
    if left != right then
      fail s!"{label}: stack[{index}] (bottom is 0) differs: VM {left}, Lean {right}"
  let vmCost := (member vm "cost").getD .null
  let leanCost := (member semantics "cost").getD .null
  if !(vmCost matches .obj _) || !(leanCost matches .obj _) then
    fail s!"{label}: cost is not an object on both sides"
  for key in ["steps", "total", "kernel"] do
    let left := (member vmCost key).bind asInt?
    let right := (member leanCost key).bind asInt?
    match left, right with
    | some l, some r => if l != r then fail s!"{label}: cost.{key} differs: VM {l}, Lean {r}"
    | _, _ => fail s!"{label}: cost.{key} is not an integer on both sides"
  let steps := ((member leanCost "steps").bind asInt?).getD 0
  if (member leanCost "instructions").bind asInt? != some steps then
    fail s!"{label}: Lean cost.instructions is not its cost.steps {steps}"
  let implied := ((member vmCost "total").bind asInt?).getD 0 - ((member vmCost "steps").bind asInt?).getD 0
  if (member leanCost "word_entries").bind asInt? != some implied then
    fail s!"{label}: cost.word_entries differs: VM implies {implied}, Lean {canonical ((member leanCost "word_entries").getD .null)}"
  match (member leanCost "primitives").bind asInt? with
  | some p => if p < 0 || p > steps then
      fail s!"{label}: Lean cost.primitives {p} is not within its steps"
  | none => fail s!"{label}: Lean cost.primitives is not within its steps"
  for key in ["trap", "trap_subcode"] do
    match member vm key, member semantics key with
    | some l, some r =>
        if l != r then fail s!"{label}: {key} differs: VM {canonical l}, Lean {canonical r}"
    | l, _ =>
        fail s!"{label}: {key} is missing: VM {if l.isSome then "has" else "lacks"} it, Lean {if (member semantics key).isSome then "has" else "lacks"} it"

/-! ## Classifying three observations -/

/-- A limit that only the conformance executor and the target semantics have. -/
inductive Limit where
  | frames
  | steps
  deriving BEq, Inhabited

def Limit.show : Limit → String
  | .frames => s!"{maxCallDepth} frames"
  | .steps => s!"{maxFuel} steps"

/-- What the executors agreed on. `stack` is the final (or trapping) stack
as the VM reported it, already validated as portable values. -/
structure Agreement where
  /-- `none` for a run that finished, the trap code for one that trapped. -/
  trap : Option String
  stack : Json
  /-- How the traces compared, where they were. -/
  traceComparison : Option String
  kernelCost : Nat
  vmCost : Nat
  /-- The state the world was left in, or `null` for a run without one. -/
  world : Json
  /-- The limit at which the conformance executor and the target semantics
  stopped, if they did. Then only the other two agreed. -/
  limit : Option Limit := none
  deriving Inhabited

/-- How the observations of one case relate. -/
inductive Verdict where
  /-- They agree. -/
  | agreed (agreement : Agreement)
  /-- The fuel ran out, so nothing can be concluded; never agreement. The
  message says why. -/
  | exhausted (message : String)
  /-- The executors differ; the message names the first difference. -/
  | disagreed (message : String)
  /-- The comparison cannot represent this run, so nobody is shown wrong. -/
  | unsupported (message : String)

private def exhaustedRun (observation : Json) : Bool :=
  statusOf observation == some (.str "trap") && trapOf observation == .str "fuel-exhausted"

/-- Whether only the reference interpreter ran out of fuel, while the VM and
the target semantics both stopped without running out. The units differ: the
reference spends one unit of fuel on every step, zero-charge administrative
pushes included, and the VM and the target semantics one per VM instruction,
so a budget can be enough for them and not for the reference (factorial of 5
needs 75 VM steps and 80 reference steps). `classify` calls this inconclusive
only when the VM and the target semantics agree with each other.

It is that asymmetry only if the reference spent the whole budget
(`cost.steps` is the fuel) and had charged no more than the VM's whole run
did when it stopped. The reference's charged cost is its `cost.total`, which
`compare` matches against the VM's kernel cost (`cost.kernel`), not the VM's
`cost.total`, which also counts the VM's own administrative instructions. A
reference that had already charged more than the VM's whole run has done
something the VM did not, which is a disagreement however much fuel there
was.

The bound is necessary for the asymmetry, not sufficient: a reference that
went wrong while charging less than the VM's kernel cost is still called
inconclusive. On a VM trap the VM's kernel cost includes the faulting
instruction, which the reference never charges, so a tighter bound (less
that instruction's kernel charge) is also sound there; it is not applied. -/
def referenceAloneExhausted (vm target reference : Json) (fuel : Nat) : Bool :=
  exhaustedRun reference && !exhaustedRun vm && !exhaustedRun target &&
    (((member reference "cost").bind (member · "steps")).bind asInt? == some (Int.ofNat fuel)) &&
    (match ((member reference "cost").bind (member · "total")).bind asInt?,
        ((member vm "cost").bind (member · "kernel")).bind asInt? with
     | some charged, some kernel => 0 ≤ charged && charged ≤ kernel
     | _, _ => false)

/-- On a trap, whether the VM's last trace event, the faulting instruction,
holds the VM's final stack. No other executor reports that event (the
reference has none for a step with no successor, and the target semantics
reports no trace), so `compare` drops it; this keeps it consistent with the
VM's own answer. -/
def faultingEventMatches (vm : Json) : Bool :=
  match ((member vm "trace").bind asArray?).bind (·.getLast?) with
  | some event => member event "stack" == member vm "stack"
  | none => false

/-- Classifies the observations of one case. `vm` and `reference` are the
`firth.observation.v1` responses, `target` the target semantics response.

In order: a target semantics answer of `unsupported` cannot be compared. A run
in which every executor ran out of fuel is inconclusive. So is a run in which
only the reference ran out (`referenceAloneExhausted`: it spent the whole
budget, having charged no more than the VM's kernel cost) while the VM and the
target semantics agree with each other; if they do not, it is a
disagreement, as is any other partial exhaustion. Then
`compareTargetSemantics` (VM against the target semantics, quotations
included, compared canonically) and the VM's status and trap against the
reference's must agree. Only then is a run the comparison cannot judge
reported as unsupported: a quotation in a final stack, since the reference
and the VM have no shared quotation form, or a fault after the VM's trace
reached its 4096-event limit, since the faulting event, whose charges the
comparison takes off the VM's cost, is then not in the trace; there the VM's
and the reference's stacks at the fault are still compared, and a difference
is a disagreement. Otherwise `compare` decides.

`worlds` says that the run was given a world. Then the three must have left it
in the same state (`compareWorlds`), whatever the run ended with; that is
checked as soon as they stopped the same way. -/
def classify (vm target reference : Json) (name : String) (fuel : Nat)
    (worlds : Bool := false) (decls : Interpreter.Decls := []) : Verdict :=
  if statusOf target == some (.str "unsupported") then
    .unsupported s!"{name}: the Lean target semantics does not support this run (trap {canonical (trapOf target)})"
  else if [vm, target, reference].all exhaustedRun then
    .exhausted s!"every executor ran out of fuel ({fuel} steps), which is inconclusive; raise the case's `fuel`"
  else if referenceAloneExhausted vm target reference fuel then
    match compareTargetSemantics vm target name with
    | .error message => .disagreed message
    | .ok () => .exhausted s!"the reference interpreter ran out of fuel ({fuel} steps) where the VM and the target semantics, which agree, did not: the reference spends fuel on administrative steps the VM does not count, so this is inconclusive; raise the case's `fuel`"
  else if [vm, target, reference].any exhaustedRun then
    .disagreed s!"{name}: only some executors exhausted the fuel budget"
  else
    match compareTargetSemantics vm target name with
    | .error message => .disagreed message
    | .ok () =>
        if statusOf vm != statusOf reference || trapOf vm != trapOf reference then
          .disagreed s!"{name}: the VM stopped with {canonical ((statusOf vm).getD .null)} {canonical (trapOf vm)}, the reference with {canonical ((statusOf reference).getD .null)} {canonical (trapOf reference)}"
        else match compareWorlds [("VM", vm), ("target semantics", target), ("reference", reference)]
            name worlds with
        | .error message => .disagreed message
        | .ok world =>
        if [vm, reference].any (fun observation => holdsQuotation ((member observation "stack").getD .null)) then
          .unsupported s!"{name}: a final stack holds a quotation; body/capture equivalence is not implemented"
        else if statusOf vm == some (.str "trap") && traceTruncated vm then
          -- The costs cannot be compared, but the stacks at the fault can.
          let vmStack := (member vm "stack").getD .null
          let referenceStack := (member reference "stack").getD .null
          (match validatePortableStack vmStack s!"{name}: VM" (worlds := worlds) (decls := decls),
              validatePortableStack referenceStack s!"{name}: reference" (worlds := worlds) (decls := decls) with
          | .error message, _ | _, .error message => .disagreed message
          | .ok (), .ok () =>
              if vmStack != referenceStack then
                .disagreed s!"{name}: residual stack {canonical referenceStack} against {canonical vmStack}"
              else .unsupported s!"{name}: the run faulted after the VM's trace reached its {maxTraceEvents}-event limit, so the faulting instruction's charges cannot be taken off the VM's cost and the costs cannot be compared")
        else if statusOf vm == some (.str "trap") && !faultingEventMatches vm then
          .disagreed s!"{name}: the VM's faulting trace event holds a different stack from its final stack"
        else
          let trap := asStr? (trapOf vm)
          match compare reference vm name fuel trap worlds decls with
          | .error message => .disagreed message
          | .ok label =>
              let cost := (member vm "cost").getD .null
              .agreed { trap, stack := (member vm "stack").getD (.arr #[]), traceComparison := some label,
                        kernelCost := charge cost "kernel", vmCost := charge cost "total", world }

/-! ## Deciding a case by four observations -/

/-- The production answer in the other executors' terms: a stop at the step
limit is a run out of fuel. -/
def productionObservation (production : Json) : Json :=
  if statusOf production == some (.str "limit") && member production "limit" == some (.str "step-limit") then
    production.setObjVal! "status" (.str "trap") |>.setObjVal! "trap" (.str "fuel-exhausted")
  else production

private def costOf (observation : Json) (key : String) : Option Int :=
  ((member observation "cost").bind (member · key)).bind asInt?

/-- The limit of its own at which the conformance executor or the target
semantics stopped, by what its answer shows and not by the fault's name alone:
`maxCallDepth` frames held, or `maxFuel` steps taken. `frames` is how many frames
the answer shows. -/
def limitOf (observation : Json) (frames : Option Int) : Option Limit :=
  if statusOf observation != some (.str "trap") then none
  else if trapOf observation == .str "fuel-exhausted" && costOf observation "steps" == some (Int.ofNat maxFuel) then
    some .steps
  else if trapOf observation == .str "resource-fault" &&
      member observation "trap_subcode" == some (.str "call-depth-exceeded") &&
      frames == some (Int.ofNat maxCallDepth) then some .frames
  else none

/-- The conformance executor against the production executor, which are two
executors of one machine: the status, the fault, the stack, the costs and the
world must be the same. The conformance executor shows no stack where the fuel ran
out in a run without a trace. -/
def compareProduction (vm production : Json) (name : String) : Except String Unit := do
  for (key, shown) in [("status", "status"), ("trap", "fault"), ("stack", "final stack"), ("cost", "cost"),
      ("world_observation", "world")] do
    let left := (member vm key).getD .null
    let right := (member production key).getD .null
    if left != right && !(key == "stack" && left == .null && exhaustedRun vm) then
      fail s!"{name}: the {shown} differs: conformance executor {shortly left}, production executor {shortly right}"
  let subcode := (member production "trap_subcode").getD .null
  if !exhaustedRun vm && (member vm "trap_subcode").getD .null != subcode then
    fail s!"{name}: the fault's subcode differs: conformance executor {canonical ((member vm "trap_subcode").getD .null)}, production executor {canonical subcode}"

/-- Decides a case that ran on all four executors (`dec.firth-test-executors`).

The reference and the production executor give the verdict: they must agree on
the status, the fault, the final stack, the cost and the world. The conformance
executor (`vm`) and the target semantics are one machine with one set of limits,
so they must agree with each other, whatever they ended with. They must agree
with the production executor too, unless they stopped at a limit that only they
have (`limitOf`) and the production executor went at least as far.

`fuel` is the case's; the limited two are given at most `maxFuel` of it. No trace
is read. As in `classify`, a run that ran out of fuel is inconclusive, also when
only the reference did (`referenceAloneExhausted`). -/
def decide (vm target production reference : Json) (name : String) (fuel : Nat)
    (worlds : Bool := false) (decls : Interpreter.Decls := []) : Verdict :=
  if statusOf target == some (.str "unsupported") then
    .unsupported s!"{name}: the Lean target semantics does not support this run (trap {canonical (trapOf target)})"
  else
  let production := productionObservation production
  if statusOf production == some (.str "limit") then
    .unsupported s!"{name}: the production executor stopped at its {((member production "limit").bind asStr?).getD "limit"}, so there is no result to judge"
  else
  let frames := match (member vm "live_frames").bind asInt? with
    | some frames => some frames
    | none => ((member vm "frames").bind asArray?).map (Int.ofNat ·.length)
  let limit := limitOf vm frames
  let limit := if limit == limitOf target ((member target "live_frames").bind asInt?) then limit else none
  -- Where the case gives no more than `maxFuel`, running out of it is no limit
  -- of theirs.
  let limit := if limit == some .steps && fuel ≤ maxFuel then none else limit
  let steps := (costOf production "steps").getD 0
  let limited : Except String Unit := do
    compareTargetSemantics vm target name (exhausted := exhaustedRun vm && exhaustedRun target)
    let _ ← compareWorlds [("conformance executor", vm), ("target semantics", target)] name worlds
    match limit with
    | none => compareProduction vm production name
    | some limit =>
        -- A run that ends on the last step of the budget has not run out.
        let reached := (costOf vm "steps").getD 0
        if steps < reached || (limit == .steps && steps == reached && statusOf production == some (.str "success")) then
          fail s!"{name}: the conformance executor and the target semantics stopped at their limit of {limit.show} after {reached} steps, and the production executor ended after {steps}"
  match limited with
  | .error message => .disagreed message
  | .ok () =>
  if exhaustedRun production && exhaustedRun reference then
    .exhausted (match limit with
      | none => s!"every executor ran out of fuel ({fuel} steps), which is inconclusive; raise the case's `fuel`"
      | some _ => s!"the reference and the production executor ran out of fuel ({fuel} steps), which is inconclusive; raise the case's `fuel`")
  else if referenceAloneExhausted production production reference fuel then
    .exhausted s!"the reference interpreter ran out of fuel ({fuel} steps) where the VM, which agrees with the target semantics, did not: the reference spends fuel on administrative steps the VM does not count, so this is inconclusive; raise the case's `fuel`"
  else if exhaustedRun production || exhaustedRun reference then
    .disagreed s!"{name}: only some executors exhausted the fuel budget"
  else if statusOf production != statusOf reference || trapOf production != trapOf reference then
    .disagreed s!"{name}: the production executor stopped with {canonical ((statusOf production).getD .null)} {canonical (trapOf production)}, the reference with {canonical ((statusOf reference).getD .null)} {canonical (trapOf reference)}"
  else match compareWorlds [("production executor", production), ("reference", reference)] name worlds with
  | .error message => .disagreed message
  | .ok world =>
  let stackOf (observation : Json) : Json := (member observation "stack").getD .null
  if [production, reference].any (fun observation => holdsQuotation (stackOf observation)) then
    .unsupported s!"{name}: a final stack holds a quotation; body/capture equivalence is not implemented"
  else
  let judged : Except String Unit := do
    for (side, observation) in [("production executor", production), ("reference", reference)] do
      validatePortableStack (stackOf observation) s!"{name}: {side}" (worlds := worlds) (decls := decls)
    if stackOf reference != stackOf production then
      fail s!"{name}: final stack: reference {shortly (stackOf reference)}, production executor {shortly (stackOf production)}"
    -- The reference charges the steps it takes, and an instruction that
    -- faults is not one.
    let fault := ((member production "fault_kernel_cost").bind asInt?).getD 0
    let kernel := (costOf production "kernel").getD 0
    if costOf reference "total" != some (kernel - fault) then
      fail s!"{name}: cost: reference {(costOf reference "total").getD 0}, production executor {kernel - fault} (its kernel cost less that of the instruction that faulted)"
  match judged with
  | .error message => .disagreed message
  | .ok () =>
      .agreed { trap := asStr? (trapOf production), stack := stackOf production, traceComparison := none,
                kernelCost := ((costOf production "kernel").getD 0).toNat,
                vmCost := ((costOf production "total").getD 0).toNat, world, limit }

/-! ## Integer number tokens -/

/-- Refuses JSON text holding a number token with a fraction or an exponent
(`1.0`, `2e0`), outside strings. Python's `json` decoder, which the gate
uses, reads such a token as a float, which is never a portable integer; Lean's
`Json.parse` would read `2e0` as the integer 2. So every executor answer, case
file and `--stack` value is checked with this before it is parsed. -/
def integerNumbersOnly (text : ByteArray) : Except String Unit :=
  -- A fold over the bytes, not over a list or a text of them, which would be a copy of
  -- the answer. All that is looked for is ASCII, and no byte of another character is.
  -- State: in a string, after a backslash in one, in a number, refused.
  let step : Bool × Bool × Bool × Bool → UInt8 → Bool × Bool × Bool × Bool :=
    fun (inString, escaped, inNumber, refused) byte =>
      let c := Char.ofNat byte.toNat
      if refused then (inString, escaped, inNumber, true)
      else if inString then
        if escaped then (true, false, false, false)
        else if c == '\\' then (true, true, false, false)
        else if c == '"' then (false, false, false, false)
        else (true, false, false, false)
      else if c == '"' then (true, false, false, false)
      else if c.isDigit || c == '-' then (false, false, true, false)
      else if inNumber && (c == '.' || c == 'e' || c == 'E' || c == '+') then (false, false, false, true)
      else (false, false, false, false)
  if (text.foldl step (false, false, false, false)).2.2.2 then
    .error "a number has a fraction or an exponent; only integers are accepted"
  else .ok ()

end Firth.Cli.Compare
