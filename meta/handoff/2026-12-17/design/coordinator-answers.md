# Coordinator's answers to the three designs' open questions

Status: ACCEPTED by the coordinating session on 16 December 2026, after the
skeptic and checker pass (workflow ww320g284; full result in
`attack-result.txt`). Each answer is recorded in a decision record in the PR
that implements it, approved under the delegation and citing
`dec.real-software-direction`. Answers marked (held) survived the attack
unchanged; the others carry the checker's corrected text. Version numbers are
never fixed here: each PR that changes the registry takes the next number
from main when it merges (text, #268, takes 9).

Naming: the I/O stages are IO-1 to IO-5 (world.md's W1-W5 stages) and the
elaborator's declaration PRs D1 to D4. Answer ids K, W and E refer only to
the answers below.


## Kernel and data (data.md)

K1. (held) (QUOTE) changes too. In the Lean rule the quotation's frame becomes any
    stack type (`quote {stack frame : StackType} {type : ValueType}`), and the
    spec's "where Σ' is a fresh row" becomes "for any Σ'". Section 3 of the
    direction decision said "No other typing rule changes"; that sentence is
    amended. Reason: with (WORD) instantiating rows, substitution fails at
    `quote` (a word `w : ρ·τ → ρ·τ` with body `quote call`, called at
    `ρ := ρ·Int`), so preservation would be false, not just unproved; and
    `5 1 quote call` has no derivation today. Recorded in a new decision
    `dec.kernel-row-instantiation`, approved under the delegation, in the same
    PR as the rules and the re-proved theorems (PR-1).

K2. (WORD) and (PRIM) take an unrestricted row substitution `σ : String →
    StackType`, with the equations as premises (`∃ entry σ, D name = some
    entry ∧ entry.type.input.subst σ = input ∧ …`). `LiteralTypingSound` is
    weakened to the one fact progress uses (`literalType l = some .bool → ∃ b,
    l = .bool b`), and `PrimitivesPreserve` and `PrimitivesTotal` gain σ.
    Preservation, progress, determinism and the linearity theorems are re-
    proved with no sorry. Because σ is unrestricted, (WORD) instantiates every
    row of the entry's signature, not only ρ⃗. `word_rule_closed` shows this
    is the spec's rule on closed signatures (every free row in
    `rowVariables`). Section 3 of the direction decision keeps (WORD) as the
    spec has it, so PR-1 amends the spec's (WORD) to say this, and
    `dec.kernel-row-instantiation` records it alongside (QUOTE) (rule 7).
    Restricting σ to ρ⃗ was rejected. Without a closedness condition on the
    dictionary it breaks the substitution lemma for any entry with a free row
    (`w0 : ρ → ρ·Int` with `rowVariables = []`, used by `v : ∀ρ. ρ → ρ·Int`
    and called at `ρ := ρ·Bool`), and `AtomTyping` does not check
    `rowVariables` today. PR-1's tests include a σ that puts a linear World
    beneath the arguments, and a recursive word called at a deeper stack.

K3. Section 7 of the direction decision (checked reference registry, checked
    `len`, literal range refusal, the allocator 2^63 precondition and the S5
    sentence) is owned by `todo.language-11-arithmetic-comparison`, which the
    roadmap lists as open and independent. The design's claim that no todo
    carries it is wrong. Under rule 16 it starts only once the text PR (#268)
    has merged, because until then #268 owns `Int64Checked`, `int64Delta`,
    `RegistryProgress.lean`, the reference runner's gamma version and
    `LoweringPrimitives.lean`/`LoweringSimulation.lean`. It is serialised with
    PR-1 (and W1) on `RegistryProgress.lean`, one owner at a time, and it
    lands before PR-4. It bumps the Gamma version past the text PR's 9
    ("0.9"). No fallback `checked : Bool` flag is built.

K4. (held) Node `unpack` is not a primitive. The primitives over declared values are
    the ones `todo.first-class-data` names: construct, case index, field get
    and field put. `R.unpack` is lowered by the elaborator to `get`s.

K5. Every target primitive is renamed to the uniform family spelling (`addInt`
    becomes `int.add`, `intSeqAt` becomes `seq.at[Int]`). Kernel JSON programs
    and `src/exports` carry the canonical keys (data.md §3.4). The registry
    moves to the next version after those on main when PR-4 lands (the text PR
    takes 9 and the section 7 change bumps it again), not to a fixed 9.
    Exports, records and `kernel.tsv` are regenerated. PR-4 also makes these
    edits by hand and costs them: the VM primitive table and `types_core.rs`
    signatures; the production executor's name-keyed `prim_guard`/`PrimGuard`
    dispatch, made family-keyed because `seq.at[T]` has no fixed element
    width; its fuzz generator, benchmark programs and tests; the conformance,
    reference-conformance and tail-call tests; the registry table in `target-
    spec.md`; `FirthVmFixtures.lean`; and the hand-written kernel JSON in
    `tools/loop/check_compiler_admission.py` and
    `tools/loop/test_diffharness.py`. Rejected: keeping legacy names for
    scalars (two lexical schemes in two parsers for ever).

K6. One canonical type spelling, defined once in `Data.lean`: `T ::= Int |
    Bool | Unit | Text | Seq(T) | @N` and `N ::= Name | Name(T,…,T)`, with no
    spaces. Primitive keys and declared-type instances use T. Generic word
    instances use `A ::= T | World` for type arguments and `^many | ^linear`
    for usage arguments: `g[A,…,A,U,…,U]`. World is kept out of T so that
    `Seq(World)` cannot be spelt. Handle and Bytes get no spelling, because W4
    removes them. Parsers in Lean and Rust split arguments by bracket depth.
    The planted refusals include `seq.at[ Int]`, and the `#guard` round trips
    include `node.get[Pair(Int,Seq(Text)),0,1]` and an instance name with a
    usage argument.

K7. R4 (constant-time update of a value held once) is delivered by PR-5, whose
    VM `Data` values use `Arc`/`make_mut` and which closes `todo.seq-read-
    without-copy`, or by a named line-6 PR if one is opened first. The
    design's reason ('a local erases to PICK') is partly wrong: the last use
    of a local is already a move (Erasure.lean:824, :1031-1034). The remaining
    copies come from `len`/`at` consuming the sequence and from a local
    captured into both `if` branches, and with shared values they become
    reference-count bumps. `if` drops the untaken branch before running the
    other, and the executor moves a capture at its last use, so no erasure
    change is expected. #266's copied-bytes counter is redefined to count
    bytes cloned by copy-on-write (`make_mut` on a shared value). A planted
    case, an update to a shared sequence, must count non-zero. The evidence is
    that counter on the compiled sieve and sort at several sizes, plus the
    timing at several sizes that `todo.seq-read-without-copy` and R4 ask for.
    If the counter shows a copy the VM cannot remove, the erasure change
    belongs to the elaborator line and is filed then.

K8. `seq.empty` has no operand to read its element type from. The explicit
    form `prim seq.empty[T]` is always accepted. A `[` written directly after
    the primitive name, with no space, opens a type argument written in source
    type syntax. The parser rule and its whitespace sensitivity (as with `<=`)
    are stated in the syntax spec and the agent guide. Bare `prim seq.empty`
    is accepted when T is determined once the enclosing word has been checked
    (post-check resolution, C1), or when T is a type variable of the enclosing
    generic word (fixed at monomorphisation). Otherwise it is refused with a
    diagnostic that says to write `prim seq.empty[T]`.

K9. `ProofRecords.allowedGammas` stays name-based. PR-4 removes `adapterGamma`
    from it and keeps `int64Gamma` (= `standardGamma []`). The first proof
    record over a program with declarations makes the audit derive the
    registry from the export. The contract's gamma must be `standardGamma
    <export>.decls`, where `<export>.decls` is the declarations constant the
    exporter writes beside `<export>.dictionary`. That PR includes a planted
    record under a different `ds`, which the audit refuses.

K10. (held) `BaseType := data DataType | world`, so `Seq World` cannot be written;
    `Literal` nested with a hand-written `DecidableEq`; target gets one
    appended value constructor `data` at tag 6; VM data uses `Arc`, with
    iterative drop, equality, encoding and JSON. As designed.


## World I/O (world.md)

W1. One exit-status table for the `firth` command and for `firth-vm exec`. In
    world mode `firth run` returns the exit status of `firth-vm exec`, and a
    `firth build` image also runs under it. 0 success (world mode: the program
    returned 0 or no status); 1-63 world mode only, the status the program
    returned; 64 usage (bad arguments, a malformed case file, and an entry
    whose checked output type holds a quotation, refused before the run once
    effects can name quotation types; until then such a run is 69, as decided
    in #267); 65 refused by the checker or the compiler; 66 `firth test`: a
    case failed; 67 `firth test`: the executors disagree; 69 tool failure,
    including a panic in `firth-vm`, which its entry catches instead of
    leaving Rust's 101; 70 trapped, or a status outside 0-63; 74 world mode:
    host error, including an allocation failure in the real host; 141 standard
    output was closed, in every mode; 128+n passed through when `firth` or the
    VM is killed by signal n (for example 137 from the OOM killer). `firth
    test` reports the highest of 69, 67, 66 that applies. PR #267 already uses
    this table (a166d6b). Before it merges, its entry point catches every IO
    error: a broken pipe on stdout gives 141, any other error 69, and a
    failure to print the message is ignored. It also flushes stdout explicitly
    before exit, so status 1 and silently lost output never come from the
    tool, and its help stops calling 141 world-only. `firth-vm exec`
    implements the same table (today `firth-vm` exits 1 and 2). The real host
    grows buffers with `try_reserve` rather than `read_until`, which aborts
    when allocation fails. It reports `OutOfMemory` from `fs::read` as a host
    error, not as a false flag. 66 and 67 do not carry their sysexits
    meanings, and the docs say that a program cannot return 64 or above (that
    gives 70). Rejected: 0-255 pass-through with failures told apart only on
    standard error; two schemes in one command.

W2. (held) `Target.Value.world` gains a state payload that exists only in the Lean
    model; the wire encoding stays the single tag byte. Accepted;
    `target-spec.md` says so.

W3. `io.read-line` keeps the trailing newline; `io.arg` returns a flag; eight
    primitives at κ = 1, which section 2 admits as listed. Removed: `send` and
    the checker's `Handle` and `Bytes` source types, the option todo.world-io
    offers. The target algebra's `bytes` value, frozen by target-spec section
    2, is not part of this removal. Removing `makeWorld` and `consumeWorld`
    from `defaultGamma` and the VM registry is a Γ change that section 2 does
    not admit ('The primitives Γ already has stay'). It is recorded in a
    decision approved under the delegation, citing dec.real-software-direction
    and amending that sentence, in the PR that removes them (IO-1). The real
    host latches end of input, also after `io.read-all`, so a terminal does
    not read again after Ctrl-D. World JSON gives `files` as an array of
    entries whose `name` is a byte string (a UTF-8 string or `{"hex": …}`).
    Every reachable state then renders, including a file written under a non-
    UTF-8 name. `firth run` passes program arguments as UTF-8 only, because
    Lean replaces invalid argv bytes with U+FFFD and `IO.Process.spawn` takes
    `String` arguments. A direct `firth-vm exec` passes bytes. The docs and
    `specs/tcb-boundary.toml` say so.

W4. (held) IO-3 (target model and compiler proof) and IO-4 (surface, runner, examples)
    are separate PRs.

W5. The compiler theorem does not cover a run that quotes a world
    (`WorldCaptureAt`). In this step the World is the only linear base value,
    so every linear value is the World or a quotation that captured it. Every
    run that passes a linear argument to a usage-generic `^linear` parameter
    (E2) is therefore outside the theorem too. `todo.compiler-linear-captures`
    is filed in the compiler-proof stage (IO-3). It lands before any claim
    that an R6 program, or a linear instance of a `^linear` word, is covered
    by the compiler theorem. Until then, R7's text, the E2 decision record and
    any such claim state the gap. If the `HoldsWorldAt` fallback of world.md
    risk 1 is taken, the uncovered set becomes every run that holds a world,
    and this answer is reopened.


## Elaborator (elab.md)

E1. For the word's own input and output items, a quotation type with no
    written row takes the word's row for an input. For an output it takes a
    fresh row variable quantified at the word, one per item. A quotation type
    nested inside another quotation type with no written row takes the row of
    the quotation type that encloses it. A decision record approved under the
    delegation amends section 5 of the direction decision and the first
    criterion of todo.quotation-typed-parameters; E3 cites it. Reason: with
    the word's row, `xs 5 make-adder map` is refused. Cost: a word that
    returns a closure built from its input callbacks (compose2, twice) must
    write its rows under either rule. Under this rule it is refused at its
    declaration, with a diagnostic that says to write `σ`, rather than at
    every use. Kernel-checkability of these closures needs K1 (PR-1), as it
    already does for the closures `closeQuotation` builds today. That matters
    from work-order line 11.

E2. A `^linear` quotation parameter is usage-generic: its usage is a parameter
    of the word, instantiated at each call site to `many` or `linear` and
    monomorphised like a type argument. A word with n such parameters has at
    most 2^n usage instances per type instantiation, all counted toward the
    instance cap. In the body it is used exactly once on every path, because
    the kernel cannot drop a linear value. Existing rules enforce this, and
    each message names the parameter. Erasure's `firth.linearity.copy` and
    `firth.linearity.unconsumed-resource` cover a parameter used as a named
    local. The type checker's `usage-mismatch`, `branch-mismatch` and
    `declared-effect-mismatch` cover a path that drops, leaves or copies it on
    the stack, and an `if` branch that captures it. The kernel's two usages
    are unchanged. Every linear argument in this step is a quotation that
    captured the World, so until todo.compiler-linear-captures lands a linear
    instance runs only outside compileWords_correct. The decision record says
    so. The two instances share a body digest, so proof records name the
    instance. The todo's 'at most once' is restated as 'exactly once on every
    path' in the same PR, citing the record.

E3. todo.quotation-typed-parameters closes only when every criterion in it is
    met as written, or as restated by the decision records of E1 (row
    defaults) and E2 (usage-generic `^linear`, exactly once on every path). If
    a `^linear` parameter accepts only linear arguments until C2, the todo
    stays open until C2.

E4. `Resolve.lean` is built by C1. Of the data design's PR-7, only the bare
    family spellings resolved from types (`prim seq.at`, `eq`, and `seq.empty`
    from the expected type) move to the elaborator line after C1. `Seq T`
    source types and the explicit instance spellings (`prim seq.at[T]`, `prim
    seq.empty[T]`) need no resolution: they need the prim-operand lexer to
    accept brackets and PR-4's key parser. They land once A1 and PR-5 are in,
    without waiting for C1.

E5. (held) `lean_repr` in diagnostic envelopes is replaced by a rendered field in a
    separate, later PR, with the documents rewrite (work-order line 10). A1
    keeps `lean_repr` byte-identical.

E6. Type variables are one capital letter plus digits. That form is reserved,
    so a declared type may not use it (`firth.type.reserved-type-name`); this
    amends the naming rules of dec.typed-records-and-variants, and the record
    says so. Instance names are `g[` args `]`, where an argument is K6's
    canonical type, `World`, or `^many`/`^linear`. The alternative is to
    refuse World as a type argument; the record chooses, and states the
    grammar it uses. `Handle` and `Bytes` leave the elaborator's type tables
    when IO-4 removes them. One program-wide monomorphisation pass; the
    rewritten program is re-checked. A re-check failure that does not map to
    `type-argument-copied` is reported with its own internal code naming the
    instance. The polymorphic-recursion check runs on each file's templates
    when that file is checked, not only on instances reached from roots. The
    cap is 4096 instances. A program whose image would exceed the VM's
    admission bounds (4096 words, 1 MiB) is refused at compile time with a
    diagnostic, not left to VM admission. The export manifest can name
    instances to build, so proof records can bind library instances such as
    `stdlib.map[Int]`. `match` uses the syntax of dec.typed-records-and-
    variants and desugars to `caseOf` tests; `R.unpack` is expanded inline.


## Order of work

#265 first. PR-1, the section 7 change and A1 start only after the text PR
(#268) has merged, which by the plan comes after #266 and #267. #268 changes
Interpreter, KernelMetatheory, Progress, RegistryProgress, Linearity,
FirthTest, ProgramLogic, FirthReferenceRun, LoweringPrimitives,
LoweringSimulation, StackEffect and Erasure and the kernel spec, and #267
changes ElaboratorDiagnostics.lean, which A1 also edits (rule 16; elab.md's A1
row already needs text). Then A1 (elaborator) and PR-1 (kernel row
instantiation, with `dec.kernel-row-instantiation`) run in parallel, since
their files are disjoint. src/interpreter has one owner at a time. PR-1, the
section 7 change and W1 all edit RegistryProgress.lean, and PR-1, W1 and PR-4
also edit Interpreter.lean, Progress.lean, Linearity.lean and FirthTest.lean.
So these run one after another in an order the coordinator assigns, and both
PR-1 and the section 7 change land before PR-4. The World line and PR-4 are
serialised. They share Interpreter.lean, Linearity.lean
(PrimitiveStackContract), FirthTest.lean (testPolicy and tag lifts),
TargetSemantics.lean and the VM primitive table (W1), and Target.lean,
LoweringPrimitives.lean, LoweringSimulation.lean and the production executor
(W2 and W3). Whichever lands second carries the eight I/O operations as
`PrimKey`s. A2, B1, B2 and C1 follow A1 on the elaborator, and PR-7 follows C1
(E4).


## Further settled points (contradictions and gaps the checker confirmed)

- kernel-data CONTRA-1 (skeptic_right): As in K6's corrected text. Type
  arguments in instance names use `A ::= T | World`, and usage arguments use
  `^many | ^linear`: `g[A,…,A,U,…,U]`. Primitive keys and declared-type
  instances use T alone. Handle and Bytes get no spelling, because W4 removes
  them.
- kernel-data CONTRA-2 (skeptic_right): world.md's assumption A1 is wrong and
  is corrected before W3. Text in the target is `.primitiveValue textTag
  (textBytes l)` (tag 4), and in the VM it is `PrimitiveValue { tag: TEXT_TAG
  }`, not `.bytes`/`Value::Bytes`. PR-5 then moves it to `.data (.text _)` at
  tag 6. W3's eight `agree_io` lemmas and W2's host text conversion go through
  a single text accessor (one Lean function and one Rust function), so the
  representation change is in one place. Whichever of W3 and PR-5 lands second
  updates that accessor and the lemmas that rest on it.
- kernel-data CONTRA-3 (skeptic_partly_right): E6 as designed, except for
  Handle and Bytes. A1's type table keeps them only while they exist.
  Whichever of A1/C2 and W4 lands second removes them from `sourceTypeTable`,
  NULLARY and `sourceTypeNames`. Type arguments are data types or World, and
  Handle and Bytes are never admitted as type arguments.
- kernel-data CONTRA-4 (skeptic_right): The copied-bytes counter is redefined
  for shared values: it counts bytes cloned by copy-on-write (`make_mut` on a
  value whose count is above one). A planted test updates a shared sequence
  and must see a non-zero count. R4's evidence is that counter at several
  sizes on the compiled sieve and sort, plus the timing at several sizes.
- kernel-data CONTRA-5 (skeptic_right): A1 starts after #265 and the text PR
  (#268) have merged (and #267, which also changes
  ElaboratorDiagnostics.lean).
- kernel-data CONTRA-6 (skeptic_right): The section 7 change starts after #268
  has merged and is serialised with PR-1 (and W1) on RegistryProgress.lean,
  one owner at a time. Both land before PR-4.
- kernel-data CONTRA-7 (skeptic_right): PR-4 moves the registry to the next
  version after those on main when it lands. Text takes 9 and the section 7
  change bumps it again, so PR-4 and PR-5 each take the next free number, not
  9 and 10.
- kernel-data MISS-1 (skeptic_right): PR-1, the section 7 change and A1 start
  after #268 has merged. A start before that needs an explicit hand-over of
  the shared files from #268's author, recorded on both PRs.
- kernel-data MISS-2 (skeptic_right): As in K2's corrected text. PR-1 amends
  the spec's (WORD) to instantiate every row of the signature (the spec's ρ⃗
  rule on closed signatures, `word_rule_closed`), and `dec.kernel-row-
  instantiation` records it with (QUOTE).
- kernel-data MISS-3 (skeptic_right): PR-4 makes the production executor's
  undo-guard dispatch family-keyed (from `PrimKey` and the element type, not
  the name string) and updates its fuzz generator, benchmark programs and
  tests. Its cost estimate includes them.
- kernel-data MISS-4 (skeptic_partly_right): Kernel JSON programs carry
  canonical keys after PR-4, as data.md §3.4 already decides. PR-4 updates the
  hand-written kernel requests in `tools/loop/check_compiler_admission.py` and
  `tools/loop/test_diffharness.py` and counts them in its cost.
- kernel-data MISS-5 (skeptic_right): As in K9's corrected text: the
  contract's gamma must be `standardGamma <export>.decls`, bound like the
  dictionary, with a planted record under a different `ds` that the audit
  refuses.
- kernel-data MISS-6 (skeptic_right): As in K7's corrected text. The counter
  counts copy-on-write clones and has a planted shared-update case. The
  evidence also includes the timing at several sizes, and no criterion is
  dropped.
- kernel-data MISS-7 (skeptic_right): As in K8's corrected text. A `[` written
  directly after the primitive name opens a type argument written in source
  type syntax, and the rule and its whitespace sensitivity are documented.
- kernel-data MISS-8 (skeptic_partly_right): The native-stack overflow on
  deeply nested quotations stays in `todo.vm-production-executor`, which stays
  open. K10's iterative traversals cover data values only. A named line-6
  follow-up owns it: a run-time nesting budget, or iterative export, drop and
  rendering of quotations, with the `quote word:q` repro as its planted case.
- kernel-data MISS-9 (skeptic_right): `PrimKey.world` carries whatever world
  primitives are on main when PR-4 lands. If W1 is first, that is the eight
  I/O operations, with no make or consume. If PR-4 is first, it is `make |
  consume`, and W1 replaces them with the eight operations as keys.
- kernel-data MISS-10 (skeptic_right): If the S1-gap probe lands before PR-1,
  PR-1 replaces its no-derivation theorems (`inc_not_typed_with_extra_below`,
  `inc_config_with_extra_below_untyped`, `addInt_not_typed_with_extra_below`,
  `int64_plus_not_typed_with_extra_below`, `one_two_three_add_untyped`) with
  the positive derivations in the same PR, and PR-2 cites them.
- kernel-data MISS-11 (skeptic_right): Lean probes need about 8 GB of virtual
  address space in this container. Under `ulimit -v 4000000` Lean aborts with
  'failed to create thread'. `ulimit -v 8000000` with `lake env lean`
  (optionally `--threads=1`) works.
- world-elab CONTRA-1 (skeptic_right): E1 is recorded in a decision approved
  under the delegation, which restates the todo's first criterion (outputs,
  and nested quotation types). E3 lets the todo close on its criteria as
  written or as restated by the E1 and E2 records.
- world-elab CONTRA-2 (skeptic_right): The instance-name grammar is K6's `T`
  extended with `World` and `^many|^linear` (or World is refused as a type
  argument), chosen in the E6 record. K6's `T` stays the spelling of data
  types in primitive and declared-type keys.
- world-elab CONTRA-3 (skeptic_right): Γ/registry version numbers are not
  fixed in the designs. Each PR that changes the registry takes the next
  number from `main` when it merges. Text (#268) already takes 9, so K5/PR-4,
  IO-1, IO-2 and PR-5 take 10 onwards, in merge order.
- world-elab CONTRA-4 (skeptic_right): Whichever of PR-4 and IO-1 lands second
  reconciles them. If IO-1 is first, PR-4's `WorldOp` holds the eight I/O
  operations and no make/consume. If PR-4 is first, IO-1 deletes
  `WorldOp.make`/`consume`, their contracts and their key spellings, and adds
  the eight. Both PRs say so.
- world-elab CONTRA-5 (skeptic_right): As in W1's final text: 141 means
  standard output was closed in every mode. PR #267's entry point catches
  every IO error and flushes stdout explicitly, and its help text is changed
  to match.
- world-elab CONTRA-6 (skeptic_right): As in W3's final text: removing
  makeWorld/consumeWorld is recorded in a decision approved under the
  delegation, which amends section 2's 'The primitives Γ already has stay', in
  the PR that removes them.
- world-elab MISS-1 (skeptic_right): `firth-vm exec` implements W1's table in
  Rust (IO-2), including 141, 74, 70 and the program's 0-63. `firth run`
  passes its status through. Usage errors of `exec` are 64, not 2.
- world-elab MISS-2 (skeptic_right): PR #267's `main` wraps the whole command:
  it flushes stdout explicitly, maps a broken pipe to 141 and any other IO
  error to 69, and ignores a failure to print its own message. Children
  inherit an ignored SIGPIPE, so the VM must treat EPIPE as an error, which
  Rust does anyway.
- world-elab MISS-3 (skeptic_partly_right): W1 lists 128+n as passed through.
  The real host reads lines with bounded reads and `try_reserve`, not
  `read_until`. It maps `OutOfMemory` from `fs::read`/`read_to_end` to
  `HostError::Allocation` (74), not to a false flag. `firth-vm` never uses
  println!/eprintln! on a stream it does not check, and catches a panic as 69
  rather than exiting 101.
- world-elab MISS-4 (skeptic_right): `firth run` passes program arguments as
  UTF-8 only; invalid bytes arrive as U+FFFD. `args : List Bytes` and
  RealHost's OsStrExt handling apply to a direct `firth-vm exec`. The docs and
  tcb-boundary say so.
- world-elab MISS-5 (skeptic_right): World JSON gives `files` as an array of
  `{"name": <byte string>, "contents"|"unreadable"|"writable": …}` entries,
  sorted by name bytewise, in requests, responses and case files.
- world-elab MISS-6 (skeptic_right): RealHost records end of input the first
  time a read returns nothing, and every later `io.read-line`/`io.read-all`
  returns end of input without reading.
- world-elab MISS-7 (skeptic_right): Covered by the W5 and E2 final texts: no
  claim that a linear instance or an R6 program is covered by the compiler
  theorem before todo.compiler-linear-captures lands. The E2 record names the
  interim refusal of world capture as the rejected easier option, with its
  cost.
- world-elab MISS-8 (skeptic_right): C2 extends the export manifest (and
  update_proof_records.py) so that an entry can name instances to build, such
  as `stdlib.map[Int]`. Proof records over generic library words then bind
  instance digests.
- world-elab MISS-9 (skeptic_right): A program whose image would exceed the
  VM's admission bounds (4096 words, 1 MiB, 4096 instructions per body) is
  refused at compile time with a diagnostic naming the bound, until section 6
  makes those bounds parameters.
- world-elab MISS-10 (skeptic_right): The polymorphic-recursion check runs
  over every template's sites when its file is checked. The program-wide pass
  keeps the memo and the cap.
- world-elab MISS-11 (skeptic_right): Records and PRs call the I/O stages IO-1
  to IO-5 and the elaborator's declaration PRs D1 to D4. Answer ids W1-W5 and
  E1-E6 refer only to the answers.
- world-elab MISS-12 (skeptic_partly_right): W1's table lists, under 64, an
  entry whose checked output type holds a quotation, refused before the run
  once effects can name quotation types. Until then the after-run check stays
  and reports 69.
- world-elab MISS-13 (skeptic_right): As in E4's final text.
- world-elab MISS-14 (skeptic_right): As in E1's and E3's final texts.

## Checker notes to act on

- Diagnostic code clash: data.md PR-7's `firth.type.ambiguous-primitive` and
  elab.md C1's `firth.type.undetermined-type-argument` describe the same
  failure once E4 moves PR-7 onto Resolve.lean. C1 picks one code and PR-7
  uses it.
- A `^linear` parameter or the World used as a named local inside an `if`
  branch is captured by closeQuotation, so the branch becomes linear and the
  if rule refuses it. In source, 'exactly once on every path' can be written
  for `if` only in stack-threaded form; the E2 docs teach that (inferred from
  Erasure.lean:895-905, not yet probed end to end).
- Rust's println! to a closed pipe panics (exit 101) on 1.93 and 1.97; firth-
  vm must not use unchecked println!/eprintln!.
