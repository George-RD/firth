# World state and I/O primitives: the design (work-order line 5, `dec.real-software-direction` section 4)

Synthesised from two independent designs and checked against the checkout at
`e01b0ae` (sources as main `df11e2c`). Nothing was built or run. Line numbers
are from that checkout. Assumptions that could not be checked are in section 9.

Implements `meta/todos/todo.world-io.md`. The eight primitives are the ones
section 4 of the decision lists and section 2 admits ("the primitives it adds
are the ones named in ... section 4 ... and they are admitted as listed"), so
the `Γ` change cites `dec.real-software-direction`; no new decision record is
needed for them (rule 7). Removing `send`/`Handle`/`Bytes` is one of the two
options the todo itself offers.

## 0. Summary of the choices

| Question | Choice |
|---|---|
| Where the state lives in the reference | In the value: `Value.world (state : Firth.World.State)`. `step`, `Config`, S-PRIM unchanged. |
| Where it lives in the Lean target model | Also in the value: `Target.Value.world (state : Firth.World.State)`; the wire encoding stays the single tag byte 5. |
| Where it lives in the VM | Beside the stack, in a `Host`; the stack keeps `Slot::WorldMarker`. `Value` unchanged. |
| Line terminator | `io.read-line` returns the line **with** its `\n` (lossless). |
| Failure reporting | Every I/O primitive returns a flag where it can fail, including `io.arg` (the decision: "results that can fail return a flag"). |
| Faults | Only `ioArgCount`, at a count of 2^63 or more (unreachable), so reference and target agree under `int64Gamma` with no new compiler exception. |
| `send`, `Handle`, `Bytes` | Removed. |
| Compiler theorem | Covers runs holding a world, except a run that quotes one (named exception `WorldCaptureAt`, todo filed) and copy/drop of one (`WorldCopyAt`, proved impossible for typed runs). |
| VM primitive ABI | `PrimitiveBody::{Pure(handler), Io(IoOp)}`; the executor performs I/O in one function with commit-last ordering. |
| Entry | `( w:World -- w:World )` or `( w:World -- w:World status:Int )`, row `ρ` instantiated empty. |

## 1. Verified facts this design depends on

- Reference: `Value.world (id : Nat)` (`src/interpreter/Firth/Interpreter.lean:84`, mutual block `deriving BEq, Repr`); `quotationUsage (.world _) = .linear` (:126); `makeWorldDelta`/`consumeWorldDelta` (:292-297) in `defaultGamma` (:361-364) and absent from `surfacePrimitives` (:370-378); `observeWorld : Stack → List Nat` (:509-524) and `worldState : List Nat` in the oracle and target observations (:502, :593); `ValueTyping.world` (:667). `PrimitiveSpec.delta : Stack → Option Stack` with `faults` (:140-150). `Interpreter.lean` has no imports.
- Linearity: `AValue.world (tag) (payloadId : Nat)` (`Linearity.lean:23`); `taggedLinearTagsValue (.literal _ _) = []`, `(.world tag _) = [tag]` (:96-98); `PrimitiveStackContract.makeWorld/consumeWorld` (:462-465); `PrimitiveTagContract` has `retained/consumed/produced` with `row_tail_retained` (:470-502). `exact_once_of_terminating_empty_residue` (:2003) requires `taggedLinearTags terminal = []`; `initial_tag_survives_or_consumed_at` (:1961) is the general fact. `testPolicy` (`src/interpreter/FirthTest.lean:8-15`) authorises the 23 pure primitives with `consumed = [] ∧ produced = []`, and the two world primitives separately; `literalPrimitiveTagLift` is at FirthTest:1324.
- Progress: `defaultGamma_primitivesWellFormed` (`Progress.lean:334-532`, about 200 lines; world arms at :496-532).
- Target algebra: `Target.Value.world` has no payload (`src/compiler/Firth/Target.lean:40`); `Inhabited Value := ⟨.world⟩` (:60); `canonicalValue (.world) = [5]` (:286), a `partial def` with no theorems about it (only byte tests in `FirthCompilerTest.lean:94-107`, one of them `"world tag" "05"`). `Target.lean` imports only `compiler.Firth.Digest`.
- Target semantics (`TargetSemantics.lean`): `linearValue .world = true` (:66); `Kind` = int/bool/intSeq/boolSeq (:121-126); `Machine` has no world (:280-284); `validate` traps `resourceFault` on dup/drop/pick of a linear value and call/dip of a world (:343-365), `unsupported` for `makeWorld`/`consumeWorld` (:384-385) and for `pushQuote` with linear captures (:339); `terminalStack` strips world markers (:441-444); `quote` builds `.quotation [.pushCapture 0] [v] [false]` without checks (:521-525); `if` with a linear capture in either branch is `resourceFault` (:526-531).
- Simulation: `ValRel` has no world case, quotations only at `.many` (`LoweringCorrect.lean:36-45`); `ValRel.not_linear` (:74) used in the dup/drop/pick/quote cases (`LoweringSimulation.lean:292-343`); `FrameOk.many` (:59-63); `LenOverflowAt` (:158); `InstrOk` (:170-175); `RunOk` (:664-676); `compileWords_correct` (:924-945). The simulation runs under `Firth.Logic.int64Gamma` (`ProgramLogic.lean:397-402`).
- Elaborator: `if` unifies each branch with `.quotation rest output .many` (`src/elaborator/Firth/StackEffect.lean:525-565`), so a branch that captures a linear value is refused (`firth.linearity.usage-mismatch`). This settles both designs' unverified A5: an `if` branch cannot capture the world; the world stays on the stack and each branch takes it from there. `closeQuotation` (`Erasure.lean:895-905`) lowers a quotation that uses locals as `x quote ... compose`, so a world named as a local and used inside a non-`if` quotation (for example one passed to `call`) produces a target `quote` of a world.
- Checker: `worldPrimitiveSchemes = [send : ρ World Handle Bytes -- ρ World]` and `sourceTypes` derived from it (`src/agent/Firth/Agent/ElaboratorDiagnostics.lean:83-105`).
- VM: `PrimitiveDefinition { handler, world: bool, .. }` (`types_core.rs:498-506`); `PrimitiveContext { stack, world: &mut WorldState }` (:403-406); `WorldState { observation, active }` (:304-307); `run_primitive` clones stack and world, runs the handler, then **validates outputs and rolls back on failure** (`validation.rs:195-233`); the VM's `if` refuses a linear branch (`execute_steps.rs:263-279`), matching the target model; `Slot::WorldMarker` (`execute.rs:84`) maps to `Value::World` (`execute_steps.rs:185, 235`); `world_observation` is in the conformance report and the adapter response (`conformance.rs:100,141`, `adapter_response.rs:399`).
- Other `.world` users to update: `ExportLean.lean:78` (renders `(.world {id})`), `Compile.lean:319`, `TargetRun.lean:284, 344, 404`, `FirthReferenceRun.lean`, `FirthVmFixtures.lean`, `KernelMetatheory.lean:183, 236`, `RegistryProgress.lean:46`, `Progress.lean:184`.

## 2. Corrections to the two input designs

1. Design 2 makes `io.arg` a partial primitive that faults out of range. The decision (section 4) and the todo say "a result that can fail returns a flag beside its value". `io.arg` returns a flag here.
2. Design 1's tag lift says literal inputs are "consumed". Literals carry no linear tag (`Linearity.lean:97`); every I/O contract has `consumed = []`, `produced = []`, and the world's tag `retained`. The policy change is just eight more names in the first disjunct of `testPolicy`.
3. Design 2 rejects the machine-held world because "the invariant fails after an interpreter `dup`". It does not: the target traps on a `dup` of a world, so the run leaves the relation there. The real reasons to reject it are in section 4.
4. Design 2 proposes a new decision record for the `Γ` change. Not needed: the decision admits the listed primitives (section 2, "admitted as listed"). The PR cites `dec.real-software-direction`.
5. Both designs leave "a linear world in an `if` branch" unverified. Verified: the elaborator refuses it (section 1). The target and VM both trap `resourceFault` on it too, so there is no divergence for checked programs.
6. Design 1 says the VM's handler post-step is safe because "popping and pushing after the commit cannot fail". Today `run_primitive` also runs `validate_primitive_outputs` after the handler and rolls back on failure (`validation.rs:222-226`). An effect cannot be rolled back, so the I/O path must not run output validation after the host call (section 6).

## 3. The Lean model (`src/interpreter/Firth/World.lean`, new)

No imports. Imported by `Interpreter.lean` and `compiler/Firth/Target.lean`.

```lean
namespace Firth.World

abbrev Bytes := List UInt8        -- must equal the Text literal's payload (A1)

structure FileEntry where
  contents : Option Bytes         -- none: the name exists but cannot be read
  writable : Bool
  deriving BEq, DecidableEq, Repr

structure State where
  stdin  : Bytes                  -- not yet read
  args   : List Bytes             -- after `--`, program name excluded
  files  : List (Bytes × FileEntry)   -- strictly increasing by name (bytewise lexicographic)
  stdout : Bytes                  -- every byte written, in order
  stderr : Bytes
  deriving BEq, DecidableEq, Repr, Inhabited

def bytesLt : Bytes → Bytes → Bool                    -- lexicographic, as Rust `Vec<u8>` Ord
def insertSorted : List (Bytes × FileEntry) → Bytes → FileEntry → List (Bytes × FileEntry)
def validName (n : Bytes) : Bool := !n.isEmpty && !n.contains 0

/-- The next line with its `\n`, or the unterminated rest; and what follows. -/
def splitLine : Bytes → Bytes × Bytes
  | [] => ([], [])
  | b :: r => if b = 10 then ([b], r) else let (l, r') := splitLine r; (b :: l, r')

def State.readLine (w : State) : State × Bytes × Bool :=
  let (l, r) := splitLine w.stdin
  ({ w with stdin := r }, l, !l.isEmpty)           -- ok = false only at end of input
def State.readAll (w : State) : State × Bytes := ({ w with stdin := [] }, w.stdin)
def State.writeOut (w : State) (t : Bytes) : State := { w with stdout := w.stdout ++ t }
def State.writeErr (w : State) (t : Bytes) : State := { w with stderr := w.stderr ++ t }
def State.argCount (w : State) : Option Int :=
  if w.args.length < 2 ^ 63 then some w.args.length else none
def State.arg (w : State) (i : Int) : Bytes × Bool :=
  if 0 ≤ i then (match w.args[i.toNat]? with | some a => (a, true) | none => ([], false))
  else ([], false)
def State.readFile (w : State) (n : Bytes) : Bytes × Bool :=
  if !validName n then ([], false) else
  match (w.files.find? (·.1 == n)).map (·.2) with
  | some ⟨some b, _⟩ => (b, true)
  | _ => ([], false)
def State.writeFile (w : State) (n c : Bytes) : State × Bool :=
  if !validName n then (w, false) else
  match (w.files.find? (·.1 == n)).map (·.2) with
  | some ⟨_, false⟩ => (w, false)
  | _ => ({ w with files := insertSorted w.files n ⟨some c, true⟩ }, true)
end Firth.World
```

Fixed semantic points: a line ends at byte 10 and keeps it; `\r` is an
ordinary byte; an unterminated last line is returned with `ok = true`; end of
input is `("", false)`. A write replaces the whole file. A failed write leaves
the world unchanged. The exit status is not part of the world.

Reference change in `Interpreter.lean`: `| world (state : Firth.World.State)`
(the mutual block's `deriving BEq, Repr` needs `State`'s instances, which it
derives). `quotationUsage (.world _) = .linear` unchanged.
`ValueTyping.world {s} : ValueTyping γ D (.world s) (.base .world .linear)`.

**Why the state is in the value.** S-PRIM is "per δ_π from Γ" and
`delta : Stack → Option Stack`; with the state in the value every I/O
primitive is an ordinary delta, so `step`, `Config`, `Reaches`,
`step_deterministic` (no premise) and everything under `src/proofs` are
untouched. A world in `Config` would change spec section 5's configuration
form, a kernel change under rule 7, and is rejected. The cost: the model can
hold two worlds. Nothing in `Γ` creates one any more (`makeWorld` goes), the
runner supplies one, the VM traps on copy, and `typed_no_world_copy`
(section 5) rules copies out for typed runs.

### Primitives (in `defaultGamma`; κ = 1 each)

Stacks bottom to top; the world is under the arguments (spec section 7); the
flag is on top so `if` can branch on it.

| Surface | Kernel | Effect | Result | faults |
|---|---|---|---|---|
| `io.read-line` | `ioReadLine` | `ρ World -- ρ World line:Text ok:Bool` | line with `\n`; `"" false` at end | no |
| `io.read-all` | `ioReadAll` | `ρ World -- ρ World all:Text` | rest of stdin, `""` at end | no |
| `io.write-out` | `ioWriteOut` | `ρ World t:Text -- ρ World` | | no |
| `io.write-err` | `ioWriteErr` | `ρ World t:Text -- ρ World` | | no |
| `io.arg-count` | `ioArgCount` | `ρ World -- ρ World n:Int` | | **yes**, only at 2^63 or more |
| `io.arg` | `ioArg` | `ρ World i:Int -- ρ World a:Text ok:Bool` | `"" false` if `i < 0` or `i ≥ count` | no |
| `io.read-file` | `ioReadFile` | `ρ World name:Text -- ρ World c:Text ok:Bool` | `"" false` if invalid name, absent or unreadable | no |
| `io.write-file` | `ioWriteFile` | `ρ World name:Text c:Text -- ρ World ok:Bool` | `false`, world unchanged, if invalid name or not writable | no |

```lean
def ioReadLineDelta : Stack → Option Stack
  | .world w :: rest =>
      let (w', l, ok) := w.readLine
      some (.literal (.bool ok) :: .literal (.text l) :: .world w' :: rest)
  | _ => none
def ioWriteFileDelta : Stack → Option Stack
  | .literal (.text c) :: .literal (.text n) :: .world w :: rest =>
      let (w', ok) := w.writeFile n c
      some (.literal (.bool ok) :: .world w' :: rest)
  | _ => none
-- spec entry, e.g.
| "ioReadLine" => some { input := .snoc (.row "ρ") (.base .world .linear),
    output := .snoc (.snoc (.snoc (.row "ρ") (.base .world .linear)) (.base .text .many)) (.base .bool .many),
    delta := ioReadLineDelta }
```

Write each delta as `frame d` with `frame d (args ++ rest) = (d args).map (· ++ rest)`
so that `todo.kernel-typing-row-instantiation` re-proves one `frame` lemma,
not eight arms.

Spec section 7 wording: "the token compiles to nothing" becomes "the token is
a payload-free marker in the target encoding and the VM; its state is the
host's". Spec `Γ` section lists the eight effects.

Cost: one unit per primitive regardless of bytes moved. The PR says so (a 1
GB `io.read-all` costs 1).

## 4. Target model and compiler proof

### Decision: the target value carries the state

```lean
-- compiler/Firth/Target.lean (now imports Firth.World)
  | world (state : Firth.World.State)
instance : Inhabited Value := ⟨.int 0⟩
-- canonicalValue (.world _) = [5]   -- unchanged wire form; the payload is model-only
```

Rejected: Design 1's `Machine.world` with a payload-free marker and a
`SlotRel M W` relation. It mirrors the VM more closely, but every relation
that mentions a value (`ListRel (ValRel M)` on the stack, `ExitRel.dip`'s
saved value, `FramesRel`, `FrameOk.code`'s captures) would be parameterised
by the machine's current world, an invariant `worldSlots m ≤ 1` has to be
proved preserved by every instruction, and a lemma has to re-establish every
frame's relation after each world primitive changes `W`. With the state in
the value, `ValRel.world : ValRel M (.world w) (.world w)` is one constructor,
the eight agreement lemmas are `rfl`-level because both sides call the same
`Firth.World` functions, and the extension to linear captures later
(`todo.compiler-linear-captures`) needs no invariant about world counts. Its
cost: `Target.Value` is the algebra `target-spec.md` section 2 freezes, and it
gains a model-only payload. `isLiteral` refuses a world literal, so no image
holds one and no digest moves; `target-spec.md` section 2 says the payload
exists only in the Lean model. This is the option that will not be redone.

### `TargetSemantics.lean`

- `Kind` gains `world` (and `text` from the text PR); `hasKind .world (.world _) = true`.
- `primitiveInputs`/`primitiveDelta` gain eight entries calling the same
  `Firth.World.State` functions; text crosses as `.bytes ⟨l.toArray⟩` (A1).
  `ioArgCount` returns `none` (`primitiveFault`) when `argCount = none`.
- Delete the `makeWorld/consumeWorld → unsupported` branch (:384-385).
- `terminalStack`: keep `.world s` in the reported stack; any other linear
  value is still `none` (`resourceFault`).
- `quote` is unchanged (no new `unsupported` rule; the model stays faithful
  to the VM, which runs it).
- `start`/`execute` unchanged in signature: the world is a value on the
  initial stack.
- `TargetRun.lean`: accept `{"kind":"world", "state": {...}}` in a world-mode
  request (section 7's JSON); render the final world's state.
- Target Γ version 8 → 9 in `target-spec.md` and the VM.

### Simulation (`LoweringCorrect.lean`, `LoweringSimulation.lean`)

```lean
| world {w : Firth.World.State} : ValRel M (.world w) (.world w)   -- new ValRel case

theorem ValRel.linear_iff (h : ValRel M v t) :
    linearValue t = true ↔ ∃ w, v = .world w ∧ t = .world w        -- replaces not_linear

/-- The interpreter is about to copy or discard a world; the target refuses. -/
def WorldCopyAt (cfg : Config) : Prop :=
  (∃ w S rest, cfg.stack = .world w :: S ∧
     (cfg.program = .cons .dup rest ∨ cfg.program = .cons .drop rest)) ∨
  (∃ n w rest, cfg.program = .cons (.pick n) rest ∧ cfg.stack[n]? = some (.world w))

/-- The interpreter is about to quote a world: a linear quotation `ValRel` does not relate. -/
def WorldCaptureAt (cfg : Config) : Prop :=
  ∃ w S rest, cfg.program = .cons .quote rest ∧ cfg.stack = .world w :: S
```

- `instr_sim`: dup/drop/pick split on `linear_iff`; the world case lands in
  `InstrOk .fault` with new disjunct `WorldCopyAt cfg`. `call`/`dip` of a world:
  target `resourceFault`, interpreter `Stuck` (fits today). `swap`/`roll`:
  generic over `ValRel`, no change. `quote` of a world: new `InstrOk` disjunct
  "escaped": `WorldCaptureAt cfg` (whatever the target does next). `prim`:
  `prim_agree` gains eight `agree_io*` arms. `ExitRel.dip` with a saved world
  uses `ValRel.world`. `FrameOk.many` holds: no capture is linear before an
  escape.
- `RunOk` gains, for every outcome, the disjunct
  `∃ cfg' n k, Reach cfg cfg' n k ∧ WorldCaptureAt cfg'`; `RunOk.prepend` is
  composition of `Reach`. The trapped case gains `WorldCopyAt cfg'`.
- `compileWords_correct` (shape kept; the world is now just a related value):

```lean
(∀ {S stack fuel s m'}, ListRel (ValRel M) S stack →
   execute image target stack fuel = .halted s m' →
   (∃ S' n, Reach ⟨S, word.program⟩ ⟨S', .empty⟩ n m'.cost.kernel ∧ ListRel (ValRel M) S' s) ∨
   (∃ cfg n k, Reach ⟨S, word.program⟩ cfg n k ∧ WorldCaptureAt cfg)) ∧
(∀ {S S' stack N k fuel}, ListRel (ValRel M) S stack →
   Reach ⟨S, word.program⟩ ⟨S', .empty⟩ N k → N ≤ fuel →
   (∃ s m', execute … = .halted s m' ∧ ListRel (ValRel M) S' s ∧ m'.cost.kernel = k) ∨
   (∃ m', execute … = .trapped .callDepthExceeded m') ∨
   (∃ cfg n k', Reach ⟨S, word.program⟩ cfg n k' ∧
      (LenOverflowAt cfg ∨ WorldCopyAt cfg ∨ WorldCaptureAt cfg)))
```

  Because `ValRel.world` relates equal states, the halted direction says the
  target's final world equals the interpreter's: every byte written, the
  unread input and the file map. `ContractTarget.lean:65` is restated to match.

- **Runs outside the theorem:** a run that quotes a world (`WorldCaptureAt`).
  Reachable from checked source when a world is a local used inside a
  non-`if` quotation (`closeQuotation`). File `todo.compiler-linear-captures`
  (linear `ValRel.quotation`, `FrameOk` without `.many`, consumed flags; the
  compiler survey's 400-800-line estimate). The easier option, taking that
  rewrite now, was rejected: it doubles the proof work and risk of this stage;
  the gap is exact and recorded. The guide teaches the stack-threaded idiom
  (the world stays on the stack; branches have type `( w:World -- w:World )`),
  which never quotes the world.

- **Copies ruled out for typed runs** (same PR):

```lean
theorem typed_no_world_copy (hD : DictionaryWellTyped γ D) (hP : PrimitivesPreserve γ D)
    (h0 : TypedConfig γ D cfg₀) (hr : Reaches γ D c cfg₀ cfg n k) : ¬ WorldCopyAt cfg
```

  By preservation, then inversion of `AtomTyping.dup/drop/pick` (usage
  `many`) against `ValueTyping.world` (linear). It applies to elaborated
  programs once `todo.kernel-checked-elaboration` lands; the PR says so.

- **Mutant** (`LoweringSimulationMutants.lean`): `io.write-out` miscompiled as
  `ioWriteErr` fails `ImageRel` (rule 9).

## 5. Theorem list with effort

| Item | File, existing size | Change | Effort |
|---|---|---|---|
| `step_deterministic` | KernelMetatheory | none | 0 |
| `preservation` | KernelMetatheory | none (premise discharged below); `world` arms at :183, :236 adjust to the payload | trivial |
| World canonical form `ValueTyping γ D v (.base .world .linear) → ∃ s, v = .world s` | new | one `cases` | ~10 lines |
| `defaultGamma_primitivesWellFormed` | Progress.lean:334-532, ~200 lines, ~8 per primitive | remove 2 world arms (:496-532), add 8 preserve arms and 7 total arms, using world and text canonical forms | ~200 lines, routine |
| `RegistryProgress` (`int64Gamma`, `adapterGamma`) | RegistryProgress.lean, 226 lines | extend enumeration; `ioArgCount` is in `faults` | ~30 |
| `defaultGamma_faulting_primitives` | Progress.lean:555 | add `ioArgCount` | ~5 |
| `LiteralTypingSound` | Progress:36 | unchanged (no world literal; text from the text PR) | 0 |
| `PrimitiveStackContract` | Linearity.lean:361-465 | delete `makeWorld`/`consumeWorld`; add 8 constructors `.world t s :: args ⇒ results ++ .world t s' :: rest`; `AValue.world (tag) (payload : World.State)` | ~80 |
| Tag lifts | FirthTest.lean:1055-1322 (~270 lines for the world pair, deleted) | generic `worldPrimitiveTagLift` modelled on `literalPrimitiveTagLift` (FirthTest:1324, ~65 lines): world tag retained, nothing consumed or produced; 8 instances | ~130 + 8×20 |
| `testPolicy` | FirthTest:8-15 | 8 names into the first disjunct; drop the world disjuncts | ~5 |
| `finite_trace_at_most_once` | Linearity:1933 | none | 0 |
| **New** `exact_once_of_terminating_world_residue` | Linearity, from `initial_tag_survives_or_consumed_at` (:1961) and at-most-once | if `taggedLinearTags terminal = [w]`, every other initial tag is consumed exactly once and `w` never is. Without it exact-once says nothing about I/O runs (the entry returns the world). | ~40-60 |
| `backward_adequacy` | Linearity:2430 | supplied by the tag lifts | 0 |
| `ProgramLogic` `runs_io*` lemmas (one step of each primitive under `int64Gamma`) | ProgramLogic | new, for proofs about I/O words | ~80 |
| `ValRel.world`, `linear_iff` | LoweringCorrect | replace `not_linear` uses (4 sites) | ~40 |
| `agree_io*` ×8, `prim_agree` arms | LoweringPrimitives.lean (23 lemmas at :118-386) | same functions both sides; text via `ByteArray.data` lemmas (A1) | ~150 |
| `instr_sim`, `RunOk`, `run_sim`, `execute_halted`, `execute_of_reaches`, `execute_trapped` | LoweringSimulation.lean (945 lines; `instr_sim` ~240) | `WorldCopyAt`/`WorldCaptureAt` threading; escape disjunct | ~250-350, medium-high risk |
| `compileWords_correct`, `ContractTarget` | LoweringSimulation:924, ContractTarget:65 | restate | ~40 |
| `typed_no_world_copy` | new | preservation + inversion | ~80-120 |
| `ElaborateAdapter` `gammaTyping_primitive_isSome`, `gammaErasure_primitive_isSome`, `world_schemes_closed`, `worldScheme_isSome` | ElaborateAdapter.lean:158-275 | simplify / delete | about −60 |

Total: about 500 net Lean lines in the kernel stage, 600-750 in the compiler
stage. No `sorry`, `axiom`, `native_decide`.

## 6. VM

### ABI (`types_core.rs`)

```rust
pub enum PrimitiveBody { Pure(PrimitiveHandler), Io(IoOp) }   // replaces `handler` + unread `world: bool`
pub enum IoOp { ReadLine, ReadAll, WriteOut, WriteErr, ArgCount, Arg, ReadFile, WriteFile }
```

Rejected: `Effect(fn(&mut PrimitiveContext, &mut dyn Host))` handlers
(Design 1). They are type-safe too, but commit ordering would be re-done in
eight handlers; with `IoOp` it lives in one function both executors call.

### Host (`src/runtime/vm/src/host.rs`, core + alloc)

```rust
pub enum Stream { Out, Err }
pub enum HostError { Io, OutputClosed, Allocation }
pub trait Host {
    fn read_line(&mut self, out: &mut Vec<u8>) -> Result<bool, HostError>;  // appends incl. '\n'; Ok(false) iff nothing left
    fn read_all(&mut self, out: &mut Vec<u8>) -> Result<(), HostError>;
    fn write(&mut self, stream: Stream, bytes: &[u8]) -> Result<(), HostError>;
    fn arg_count(&self) -> u64;
    fn arg(&self, index: u64) -> Option<&[u8]>;
    fn read_file(&mut self, name: &[u8], out: &mut Vec<u8>) -> Result<bool, HostError>;
    fn write_file(&mut self, name: &[u8], contents: &[u8]) -> Result<bool, HostError>;
    fn finish(&mut self) -> Result<(), HostError>;   // flush; at halt and at every stop
}
pub struct ScriptedHost { stdin: Vec<u8>, pos: usize, args: Vec<Vec<u8>>,
    files: BTreeMap<Vec<u8>, FileEntry>, stdout: Vec<u8>, stderr: Vec<u8>,
    #[cfg(test)] fail_writes_after: Option<usize> }
impl ScriptedHost { pub fn into_state(self) -> WorldStateJson }
#[cfg(feature = "std")] pub struct RealHost { .. }
```

- `ScriptedHost` transcribes `Firth.World` exactly (BTreeMap byte order =
  `bytesLt`; same `valid_name`; `try_reserve` before any change). It never
  returns `HostError` except under `fail_writes_after`.
- `RealHost`: stdin `BufReader<StdinLock>` with `read_until(b'\n')`; stdout
  `BufWriter<StdoutLock>`; stderr unbuffered; flush stdout before a stdin read
  when stdin is a terminal and before every stderr write; names and args as
  bytes via `OsStrExt` on Unix, UTF-8 required elsewhere (a non-UTF-8 name is
  `Ok(false)`, a non-UTF-8 arg a usage error); any `fs::read` error is
  `Ok(false)`; `write_file` writes a temp file in the same directory and
  renames (failure leaves the old contents; mode bits not preserved, said in
  the docs); broken pipe on stdout is `OutputClosed`.
- `no_std`: `host.rs`, `ScriptedHost`, `IoOp` use `alloc` only; `RealHost`
  and the CLI are `cfg(feature = "std")`. CI's no-default-features build
  covers it.

### The I/O step (`run_io(op, &mut Machine, &mut dyn Host)`, shared by both executors)

1. `validate_primitive_inputs` (kinds and usages), as today.
2. Reserve stack room for the outputs (`try_reserve`); failure is
   `allocation-failure`, no effect.
3. Pop the operands; make exactly one host call (the commit).
4. Push results; cannot fail after step 2. **No `validate_primitive_outputs`
   after the commit**: the output shapes are built by `run_io` itself (a debug
   assertion may check them).

A `HostError` stops the run with a new trap code `host-error` (VM-only, like
`allocation-failure`), reporting the stack before the instruction; the effect
is not undone and the trap's documentation says so. Conformance executor:
`Checkpoint.world`, `WorldState`, `make_world`, `consume_world`,
`VmError::WorldFault` and `PrimitiveContext.world` go; its rollback paths run
before step 3. Production executor (A3): add the same `run_io` call; its
`PrimGuard` is not used for `Io`.

Planted tests (rule 9): exhaust `allocation_budget` at step 2 of
`io.write-out` and check scripted stdout unchanged; a mutant that writes
before reserving fails it. `fail_writes_after` exercises `host-error`.

### Entry, reports, CLI

- `execute_world(image, entry, limits, &mut dyn Host)` seeds the stack with one
  `Slot::WorldMarker` only. The JSON-stack entry still refuses a World
  (`adapter_request.rs`).
- `ExecutionReport.world`, `Trap.world` and `TraceEvent.world_observation`
  become `io_ops: u64`; the final state comes from `ScriptedHost::into_state`.
- `vm-run` becomes `firth.vm-run.v2`: request member `world` (scripted
  state, section 7 JSON) selects world mode; response member `world` (final
  state). Marker rendered `{"kind":"world"}` in stacks.
- `firth-vm exec <image> --entry <w> [--fuel N] -- args…` runs the production
  executor with `RealHost` and inherited stdio.
- `kernel.tsv`: the makeWorld/consumeWorld rows go; world rows are rebuilt
  from I/O primitives over scripted worlds by `lake exe firthVmFixtures`.
  `mvp_agent_manifest.toml` hashes by hand (AGENTS.md pitfall).

## 7. `firth run`, `firth test`, JSON

**Entry convention.** World mode when the entry's checked type is exactly
`( ρ w:World^linear -- ρ w:World^linear )` or
`( ρ w:World^linear -- ρ w:World^linear status:Int^many )`, with `ρ`
instantiated empty. Initial stack `[world]`. `--stack` with such an entry is
a usage error. Other entries keep JSON-stack mode.

**`firth run file.firth [--entry main] [-- args…]`** builds the image and
spawns `firth-vm exec` with inherited stdin/stdout/stderr
(`IO.Process.spawn`, `.inherit`). It does not run the Lean executors.

Exit statuses in world mode (open question 1):

| Status | Meaning |
|---|---|
| 0-63 | the program's status (0 when none returned) |
| 64 | usage |
| 65 | refused by checker or compiler |
| 70 | trap (`firth: <code> at <word>@<pc>` on stderr after the program's bytes), or a status outside 0-63 (`firth: exit-status-out-of-range`) |
| 74 | host error |
| 141 | stdout closed (silent) |

**JSON for worlds** (reference runner, `TargetRun`, `vm-run.v2`, cases):

```json
{"stdin": "a b\nc", "args": ["-l"],
 "files": {"in.txt": "x\n", "secret": {"unreadable": true}, "ro.txt": {"contents": "y", "writable": false}},
 "stdout": "", "stderr": ""}
```

Byte strings: a JSON string is UTF-8; other bytes `{"hex": "ff0a"}`; in case
files only, `{"file": "inputs/big.txt"}` relative to the case file. If the
text PR fixes a byte encoding, use it instead (A2).

**Case format** (additive to `firth.cases.v1`):

```json
{"name": "wc: last line unterminated", "entry": "main",
 "world": {"stdin": "a b\nc", "args": [], "files": {}},
 "expect_world": {"stdout": "2\n", "stderr": "", "status": 0, "files": {}, "stdin_rest": ""}}
```

Every member of `expect_world` left out defaults to what an idle program
leaves (empty stdout and stderr, status 0, the input files, all of stdin
unread), so omission never weakens a check. `expect_trap` may accompany
`expect_world` (output before the fault). A world over 1 MiB is refused for
the three-way run unless `"vm_only": true`; a `vm_only` case is still checked
against its hand-written expectation.

## 8. Three-executor agreement

Each scripted case runs on the VM (`ScriptedHost`), `TargetSemantics.execute`
and the reference under `int64Gamma`, from `[.world s₀]`. Compared byte for
byte, whatever the case states: halt or trap and its code; the final stack
with the world replaced by its state (and the status `Int`); kernel cost
(existing trap rule); the whole world (`stdout`, `stderr`, `stdin` left,
`args`, file map). On a trap, the Lean executors' world comes from
`observeWorld : … → List World.State` over stack and residual program (and,
for the target, frames' captures and `dip` saved values); zero or two worlds
is a disagreement. A mismatch with the case is a failed case; a mismatch
between executors is a disagreement (separate exits, as `todo.firth-command`).

Because the reference and target share `Firth.World`, their agreement on I/O
is by construction; the independent checks are the Rust `ScriptedHost`, the
hand-written expectations and the Python oracle below (rule 10).

Differential harness (`src/diffharness/harness.py`): a world generator (stdin
empty, `\n` only, final line with and without newline, CRLF, bytes ≥ 0x80,
NUL, a 4 KiB line; 0-3 args incl. empty; readable, unreadable, read-only,
absent and invalid names), fragments that thread the world on the stack
(read k lines and echo, read-all, arg-count then `io.arg` in and out of
range, read-file of each kind, write-file then read back, write to
read-only), and an independent Python `World` oracle (~100 lines). A case
passes only when all three executors match the oracle and each other.

Planted bugs (rule 9): a `ScriptedHost` that drops the last byte written; a
VM `read_line` that strips `\n` or drops `\r`; a `write_file` that appends; a
reference `splitLine` that loses an unterminated last line (`#guard` cases
fail); a case with a wrong expected stdout byte; the effect-before-reserve
mutant; the miscompile mutant.

## 9. PR stages

Assumed landed first: SMT archive (#265), text values (`todo.text-values`),
production executor (#266), `firth` command (#267). Each stage builds and
passes CI alone; each regenerates pins in the AGENTS.md order.

| # | Stage | Needs | Acceptance checks |
|---|---|---|---|
| **W1** | **World in Γ (Lean kernel).** `Firth/World.lean`; `Value.world state`; `AValue.world` payload; delete `makeWorld`/`consumeWorld` (Lean, the target's `unsupported` branch, the VM registry entries, `kernel.tsv` rows); add the 8 primitives to `defaultGamma` under kernel names only (not in `surfacePrimitives`); all section 5 kernel and linearity rows incl. `exact_once_of_terminating_world_residue` and `runs_io*`; reference JSON codec and `observeWorld : List World.State`; `ExportLean` refuses to render a world value; `#guard` cases with hand-written expected deltas, at least one per primitive incl. end of input, unterminated last line, CR, missing/unreadable file, read-only write, invalid name, arg out of range; spec `Γ` and section 7 text; close or update `dec.gap-firth-language-kernel-open-2-confirm-the-linear-world-token`. | text | `lake build && lake test`; `check_zero_admit.py`; axiom audit; planted `splitLine` mutant fails a `#guard`; pins regenerated (exports, proof manifest if still present, records, `kernel.tsv`). |
| **W2** | **VM host.** `host.rs`, `ScriptedHost`, `RealHost`, `PrimitiveBody`/`IoOp` under kernel names, `run_io` in both executors, `execute_world`, `host-error`, `io_ops` reports, `firth-vm exec`, `vm-run.v2`, `target-spec.md` host section, Γ version 9; Rust tests with hand-written expected worlds per primitive; a pipe-into-`firth-vm exec` integration test; scripted world fixtures from `lake exe firthVmFixtures`. | W1 (fixture rows), production executor | `cargo fmt --check`, clippy `-D warnings`, `cargo test --locked`, no-default-features build; reserve-before-commit planted mutant and dropped-byte host mutant fail. Can run in parallel with W3 once W1 merges. |
| **W3** | **Target model and compiler proof.** `Target.Value.world state`; `TargetSemantics` entries, `Kind.world`, `terminalStack`; `TargetRun` world JSON; `ValRel.world`, `linear_iff`; `WorldCopyAt`/`WorldCaptureAt` through `instr_sim`, `RunOk`, `run_sim`, `execute_*`, `compileWords_correct`, `ContractTarget`; `typed_no_world_copy`; 8 `agree_io*` lemmas; the miscompile mutant; file `todo.compiler-linear-captures`; `target-spec.md` section 2 note on the model-only payload. | W1 | `lake build && lake test`; mutant `¬ImageRel` proved; zero-admit and axiom audit; pins. |
| **W4** | **I/O from source.** `io.*` in `surfacePrimitives`; `World` and `Text` as source types, `sourceTypes = ["Int","Bool","Seq Int","Seq Bool","Text","World"]`, `StackEffect.sourceTypeNames` to match; delete `worldPrimitiveSchemes`, `send`, `Handle`, `Bytes`, the `targetPrimitive` refusal arm, and the `ElaborateAdapter` theorems' world branches; port the linear-branch diagnostic tests (`ElaboratorDiagnosticsTest` ~:3020-3046, ~:3289-3310) to `io.write-out` over `World^linear` and the hint at ~:1914; `FirthParserTest` :170-237 to `World`/`Text`; replace `refused/send.firth` with `refused/drop-world.firth` (`firth.linearity.unconsumed-resource`) and `refused/dup-world.firth` (`firth.linearity.copy`), and update `src/agent/cli-fixtures/planted.cases.json`; world mode in the reference runner, `firth run` and `firth test`; examples `echo`, `line-count`, `file-copy` with hand-written cases; docs (`syntax.md` :349, :425, :561-569; agent guide :118-143, :361, :428-434; getting-started; examples README) with the stack-threaded idiom; roadmap "Deliberately not next" and `dec.usable-language-milestones`. The PR states that the S7 inputs changed. | W1, W2, W3, `firth` command | `firth test` on every example passes on all three executors; wrong-byte case fails; refused examples refused with the named codes; `check_programs.py`; agent manifest hashes. |
| **W5** | **Differential worlds.** Generator, Python oracle, planted shared bugs in `test_diffharness.py`. | W4 | harness runs replayable seeds; planted shared bug caught by the oracle. |

W3 and W4 may merge as one PR if the reviewer prefers, since I/O is reachable
from source only in W4.

## 10. Risks and fallbacks

1. **`instr_sim`/`RunOk` threading overruns (W3).** Fallback: state the
   theorem for runs whose configurations never hold a world (exception
   `HoldsWorldAt`), file the extension as a todo (the todo permits stating the
   uncovered runs), keep three-way tests. Bounded: W1, W2, W4 do not depend on
   the strong form. Second fallback for only the quote case: Design 1's model
   rule "`quote` of a linear value traps `unsupported`" (precedent: `pushQuote`
   at TargetSemantics:339), which removes the escape disjunct from direction 1
   at the price of the model diverging from the VM there.
2. **Uncovered quote case is common in practice** (world as a local inside a
   `call`ed quotation). Fallback: the guide's idiom avoids it; the agent
   guide says so; `todo.compiler-linear-captures` is ordered before R6
   programs are claimed proved.
3. **Text representation.** If Text is `ByteArray`, `World.Bytes` follows and
   the agreement lemmas go through `.data.toList` lemmas. Decide before W1.
4. **Collision with first-class data** (structured `Prim` keys, `Value`,
   `Literal`) and **row instantiation** (re-proves the 8 progress arms).
   Fallback: one owner of `Interpreter.lean` at a time (rule 16); the `frame`
   lemma makes the row redo mechanical; the 8 primitives become nullary
   structured keys if those land first.
5. **Effects that cannot be rolled back.** Commit-last plus terminal
   `host-error`; no output validation after the commit.
6. **Real host versus model** (aliasing, symlinks, concurrent change, partial
   writes). Temp-file-and-rename; agreement claimed only on scripted worlds;
   the real host is a TCB entry in `specs/tcb-boundary.toml`.
7. **Quadratic `++` and `List UInt8` memory in the Lean executors.** 1 MiB
   cap and `vm_only` cases; if `firth test` slows, store output as a reversed
   chunk list (only `World.lean` and the observation change).
8. **Exit-status collision with the `firth` command's 1-5.** Fallback: if
   declined, world mode passes the status through unchanged and failures
   are told apart only by the `firth:` stderr line.

## 11. Assumptions not verified

- **A1.** The text PR adds `Literal.text (bytes : List UInt8)` (or an easy
  coercion), `BaseType.text`, `ValRel.text`, lowers to `Target.Value.bytes` /
  VM `Value::Bytes` (already `many`), and a VM `PrimitiveType::Text`.
- **A2.** The text PR may fix a JSON encoding for non-UTF-8 bytes; if so the
  world JSON reuses it, else `{"hex": …}`.
- **A3.** The production executor (#266) shares `PrimitiveRegistry` and
  `Value` and can take `&mut dyn Host` at its entry.
- **A4.** The `firth` command (#267) runs the VM as a subprocess, uses
  `firth.cases.v1`, exits 0-5 and 64, and has an "unsupported/not comparable"
  class in `Compare.lean`.
- **A5.** The elaborator's `locals` erasure moves a linear local with `roll`
  rather than `pick` on its last use, so a world local does not trip
  `WorldCopyAt` in compiled code (`if` was verified; `locals` was not).
- **A6.** The SMT archive removes `governedProofModules`; if not, W1 and W3
  also regenerate the proof-module manifest.
- **A7.** `std::io::IsTerminal` is available on the pinned Rust.
- **A8.** Effort figures are by analogy with the cited proofs; nothing was
  built.

## 12. Open questions for the coordinator

1. Exit statuses in world mode: program 0-63 with sysexits for `firth`'s own
   failures (chosen here, unambiguous), or 0-255 pass-through with failures
   distinguished only on stderr? Either way, should stack mode in the `firth`
   command (#267) move to the same scheme?
2. W3 and W4 as one PR or two?
3. Accept `Target.Value.world` gaining a model-only payload (a `target-spec.md`
   section 2 wording change, no wire change)?
4. Priority of `todo.compiler-linear-captures` relative to the R6 programs.
