---
id: dec.real-software-direction
nodes: [firth.governance, firth.language.kernel, firth.language.types, firth.language.surface, firth.toolchain.elaborator, firth.toolchain.compiler, firth.toolchain.interpreter, firth.runtime.vm, firth.ecosystem.stdlib]
status: accepted
related: [dec.agent-development-rules, dec.kernel-spec-freeze, dec.typed-records-and-variants, dec.type-system-specification, dec.source-type-names, dec.int64-arithmetic, dec.usable-language-milestones, dec.host-languages, dec.core-stdlib-vocabulary, dec.loop-freeze]
date: 2026-12-15
---
# Real software: first-class data, effects, generic words, a real runtime and one command

## Context

On 9 December 2026 the maintainer wrote, for this repository:

> You coordinate, use opus/sonnet subagents depending on task, and haiku as
> librarian. The codebase is yours, run on auto, organise as you see fit,
> that makes sense for you. Merge as you go. You are not limited by prior
> art/prior decisions. This codebase is by AI for AI, so don't wait for my
> approvals. Get firth ready to create real software.

That delegates, inside this repository, what `AGENTS.md` had reserved for the
maintainer: kernel and `Γ` changes, acceptance criteria, and superseding
earlier decisions. This record is the first decision taken under it. It was
approved by the coordinating agent under that delegation. The maintainer can
reverse any part of it.

A survey of `main` at df11e2c (9 to 15 December 2026, eight read-only
reports, each citing files and lines) found the following. Each is the reason
for one part of the decision.

1. **Values.** A Firth data value is an `Int`, a `Bool`, a `Seq Int` or a
   `Seq Bool` (`Literal` and `BaseType` in
   `src/interpreter/Firth/Interpreter.lean`; the definitions also have a
   unit, which no source program can produce, and the world, and a
   quotation is a value too). There is no text, no record, no nested
   sequence. Text and character literals parse and are then refused
   (`firth.elaboration.unsupported-literal`).
2. **Effects.** A program's only input and output is a JSON stack given to
   `tools/loop/firth_run.py`. `prim send` type-checks and is refused by the
   compiler. The `World` token cannot be reached from source.
3. **Runtime.** The Rust VM was built as a conformance oracle. Measured on a
   release build: about 3 million kernel steps a second on scalar loops, and
   per-step cost that grows with the bytes on the stack because every step
   copies the stack, so summing a 4,000-element sequence runs at 0.36 million
   steps a second and a 20,000-element sum does not finish in a minute.
   Fuel is capped at 1,000,000 steps and non-tail recursion at 256 frames.
   The Lean reference interpreter is as fast as the VM on scalar loops.
4. **Authors.** In the scored S7 run of 11 October 2026 Sonnet passed 35 of
   48 Firth tasks on the first answer against 46 of 48 in Python. Every
   larger reference packs its state into one `Seq Int` by hand. Authors and
   task writers reported the same gaps: no records, tuples or nested
   sequences, no text, no slice or concat, no multi-way branch, a step budget
   that shaped the task set (`todo.harder-tier-sequence-gaps`,
   `eval/s7/README.md`). The figures are in
   `eval/s7/harder/runs/2026-10-11-scored/results.md`.
5. **Kernel metatheory.** Preservation, progress and determinism are proved
   for any `Γ` meeting a stated contract, but the mechanised typing rules for
   words and primitives have no row instantiation: `AtomTyping.prim` types
   `prim π` only at the primitive's own input type, so `1 2 3 prim +` has no
   typing derivation. The specification's (WORD) rule instantiates a word's
   rows and the Lean rule does not. Its (PRIM) rule is written without
   instantiation, and the Lean rule follows it to the letter. The
   elaborator checks programs with its own checker
   (`src/elaborator/Firth/StackEffect.lean`), which no theorem connects to
   the kernel typing judgement.
6. **Friction.** The SMT stack (about 3,800 lines of Lean, four pins, three
   scripts and a CI job) cannot be reached from source: every source
   refinement is refused before it. Its source envelope hashes every Lean
   file, so any two pull requests that touch Lean conflict.

## Decision

### 1. What "ready for real software" means

The roadmap gains a milestone, M4, with these acceptance rows. Each is Open
until a PR shows the evidence (`AGENTS.md` rule 1).

- **R1 Data.** A program declares records and variants, including recursive
  ones, builds sequences of any data type and nests them, and uses text.
  Each such value is one stack slot. Section 2 says which types are data: a
  quotation or a linear value is not, in this step.
- **R2 Effects.** A program reads standard input, arguments and files and
  writes standard output, standard error and files through the linear
  `World` token. The reference interpreter models the same effects, and the
  VM agrees with it on scripted worlds.
- **R3 Reuse.** Words can take type parameters and quotation-typed
  parameters. A standard library written in Firth offers at least map, fold,
  filter, find and sort over sequences, text operations, optional and result
  types, and a map from keys to values, with a subset proved in Lean.
- **R4 Runtime.** An ordinary run has no fixed step or depth cap. Reading,
  replacing or appending one element of a sequence the program holds once
  costs constant time. Throughput is measured and reported on a fixed set of
  programs; the first target is 20 million kernel steps a second on a scalar
  loop on the CI machine class.
- **R5 One command.** `firth check`, `firth run`, `firth test` and
  `firth build` work on a program with imports, from a built checkout, with
  no Python in the path.
- **R6 Real programs.** At least five programs of real weight live in
  `examples/`, each reading input and writing output, with expected outputs
  written independently of the implementation, at least one over 500 lines
  of Firth. The first set: a word and line counter, a JSON parser and
  printer, a CSV aggregator, an expression calculator with a parser, and the
  inventory allocator taking ID strings.
- **R7 Guarantees stated.** For each layer the roadmap says what is proved,
  what is tested and what is trusted. The kernel typing judgement has row
  instantiation and the elaborator's output is checked against it.
- **R8 Authorship measured.** A fresh-context model writes programs of the
  R6 kind from the public documents, with the pass rate retained. This is
  the task set S7 needed and never had.

S1 to S7 keep their wording. R1 to R8 add to them; they narrow nothing.

### 2. Data are first-class values in `Γ`

This supersedes the erasure part of `dec.typed-records-and-variants`. That
record erased a record to its fields on the flat stack. It could not express
a recursive type, a sequence of sequences or a record inside a quotation, and
it said so. Those are what a parser, a tree or a list of names need.

- `BaseType` becomes recursive: `Int`, `Bool`, `Unit`, `Text`, `Seq T` for
  any data type `T`, a declared data type by name, and `World`.
- A data value is an immutable tree: an integer, a boolean, a unit, a text,
  a sequence of data values, or a node (declared type, case, fields). Data
  values are always `many`. In this step a data value holds no quotation and
  no linear value; `todo.data-holding-quotations` records that limit. So a
  record field declared `^linear`, which `dec.typed-records-and-variants`
  allowed on a base type, is refused in this step (that record already
  refused `^linear` on a payload).
- A value carries what its type needs to be read off it (the element type of
  a sequence, the declared type and case of a node), so that value typing
  stays a function and an empty sequence has one type.
- `Seq Int` and `Seq Bool` become `Seq T` at `Int` and `Bool`. The surface
  spellings `Seq Int`, `Seq Bool`, `prim seq-int.*` and `prim seq-bool.*`
  keep working and mean the same thing. The VM may keep a packed
  representation for them; that is an optimisation it must not show.
- Records and variants are declared types. A record is a declared type with
  one case. The declaration syntax, the generated operation names
  (`R.pack`, `R.unpack`, `R.f`, `R.set-f`, `V.c`) and `match` are those of
  `dec.typed-records-and-variants`, lowered to data primitives in place of
  stack shuffles, and without its refusals: recursive types, records in
  sequences, records in quotations and record locals are all ordinary.
- Primitives over data come in families indexed by type (`seq.at` at each
  element type; construct, test, project and replace for each declared type
  and case). A primitive is named by a structured key, not a bare string,
  with one canonical spelling for the target and the VM. Authors write
  `prim seq.at`; the checker picks the instance from the types.
- Text is a sequence of bytes with its own type. Literals are written in
  UTF-8. Operations by byte are primitives (length, byte at, slice, concat,
  equality, order, to and from `Seq Int`); anything that can be written in
  Firth over those is a library word, not a primitive. That boundary is a
  rule of this decision. The primitives it adds are the ones named in this
  section and section 4 and listed in `todo.text-values`,
  `todo.first-class-data` and `todo.world-io` as accepted with it, and they
  are admitted as listed. Firth could write some of them as a loop over the
  others (a slice, a concatenation, an equality); they are primitives
  because a host does each as one copy or comparison. Any further primitive
  needs its own accepted decision (rule 7) and is admitted only where Firth
  cannot express the operation, so `map`, `fold`, `sort`, searching and
  parsing a number are library words. The primitives `Γ` already has stay
  (section 10).

  > **Amended on 21 December 2026** by `dec.world-primitives`: `makeWorld`
  > and `consumeWorld` are removed. The other primitives stay.

- Structural equality is a primitive on every data type.

### 3. The kernel: atoms and rules stay, typing is repaired

- The atom set and the reduction rules of
  `files/firth-kernel-spec-draft.md` do not change. Everything in section 2
  is a change to `Γ`, which the specification already says the kernel is
  parameterised by. The Lean definitions of `Literal` and `BaseType` were
  closed lists; they change, and the specification's section on `Γ` says so
  in the same PR.
- One typing rule gets an erratum, approved here: (PRIM) instantiates the
  row of the primitive's signature, as (WORD) does for a word. As written, a
  primitive is typed only on a stack that is exactly its signature's input,
  with nothing beneath its arguments that the signature's row does not
  name. This is a change to the rule as written, not a restatement of it.
  The specification's section 7 supports it: it writes an effectful
  primitive's signature over a schematic `Σ`
  (`Σ · World^linear · args → Σ · World^linear · results`), which has a use
  only if (PRIM) instantiates that `Σ`. No other typing rule changes.

  > **Amended on 16 December 2026** by `dec.kernel-row-instantiation`:
  > (QUOTE) and (WORD) change too.

- The mechanised `AtomTyping` rules for `word` and `prim` gain that row
  instantiation: (WORD)'s as the specification already has it, and (PRIM)'s
  by the erratum. Preservation, progress, determinism and the linearity
  theorems are re-proved for it with no `sorry` (`AGENTS.md` rule 11).
  `todo.kernel-typing-row-instantiation`.
- The specification gains the fault erratum the Lean code already has: a
  primitive declared partial may stop a well-typed run, and progress says
  so.
- After that, the elaborator's output is checked by a kernel checker proved
  sound for `ProgramTyping`, so the metatheory applies to the programs
  people run. `todo.kernel-checked-elaboration`.

### 4. Effects

- `World` is one linear value that carries the modelled state of the outside:
  the unread standard input, the arguments, a file map, and what has been
  written. An I/O primitive is a deterministic function on the stack like
  any other primitive; it takes the world and returns it. The reduction
  relation does not change.
- The VM performs the real effect through a host interface with two
  implementations: the real one, and a scripted one used for tests. The
  reference interpreter runs the model. Agreement is tested on scripted
  worlds, and the comparison includes every byte written.
- A program's entry for `firth run` takes the world and returns it, with an
  optional exit status.
- The first primitive set is small: read a line and read all of standard
  input, write text to standard output and standard error, argument count
  and argument by index, read a whole file, write a whole file. Results that
  can fail return a flag until variants exist, then a result type in the
  library.
- This is the "general I/O layer" the roadmap deferred until a consumer
  needed one. The consumers are the R6 programs.

### 5. Generic words and quotation-typed parameters

This amends `dec.type-system-specification`. That decision has quotation
types for local quotation values and quantifies rows only; this section
extends its quotation rules to declared effects and adds type variables,
which it does not have.

- A stack effect may name a quotation type, `f:[ a:A -- b:B ]`. A quotation
  type with no row uses the word's row variable, so a callback sees the
  caller's stack below its arguments and must leave it as it was. No
  higher-rank rows are added.

  > **Amended on 21 December 2026** by `dec.quotation-parameter-rows`: an
  > output quotation type with no row takes a fresh row bound at the word,
  > so that a quotation a word returns runs on any stack.
  > `dec.linear-quotation-parameters` says what `^linear` means on a
  > quotation parameter.

- A word may bind type variables in its `forall`. A call instantiates them.
  Each instantiation becomes one dictionary word (monomorphisation), so the
  kernel's word types still quantify rows only.
- Declared types may take type parameters, instantiated the same way.

### 6. Runtime and the `firth` command

- The Rust VM gains a production executor beside the conformance executor:
  the same image, values and primitive table, an explicit frame stack on the
  heap, shared immutable values with update in place when a value is held
  once, no trace, no per-step copy, and no fixed fuel or depth cap. The
  conformance executor stays as the oracle. A test runs the whole example
  corpus through both and requires the same final stack, trap and kernel
  cost.
- One Lean executable, `firth`, checks, builds an image, runs it on the VM
  and runs tests. The three-way comparison (VM, Lean target semantics,
  reference interpreter) moves from every run to `firth test` and CI,
  because the Lean executors are slower than the VM and cap what a run may
  do.
- The 256-frame bound and the fuel bound are stated exceptions in
  `compileWords_correct`. They become parameters of the theorem, not
  constants of the product.

### 7. Integers

`dec.int64-arithmetic` is accepted with its recommended option 2, all of it
as that record lists it:

- the reference runner uses the checked registry, so `+`, `-`, `*` and `div`
  fault outside the signed 64-bit range on both hosts, and overflow is
  defined behaviour that the two hosts agree on;
- `seq-int.len` and `seq-bool.len` are checked too, and fault on a length of
  2^63 or more;
- the reference runner refuses integer literals and starting-stack values
  outside the range, as the target does;
- the two recorded allocator contracts gain a precondition that their
  sequences are shorter than 2^63 elements. That record says this narrows a
  recorded contract and is part of what is approved. It is approved here. It
  narrows no goal, since a valid batch has at most 64 requests, but the
  evidence text in the S5 row changes with it. The PR that adds the
  precondition also rewrites the S5 sentence that says what the recorded
  contract assumes, citing this decision, so the row is never wrong on
  `main`. S5 stays Met: no status cell moves, and that PR changes nothing
  else in the row.

### 8. Elaborator

The elaborator is changed in place, in this order, keeping every program
that checks today checking (the examples and the 6,700 lines of S7 reference
programs are the regression suite): type expressions become trees; erasure
reads declared effects, so a quotation whose effect is declared is tracked;
quotation types and type variables in effects; data declarations and
`match`. A rewrite as a single typed pass is not ruled out, but it needs its
own decision and a blocker that the in-place route cannot pass.

### 9. What is archived and what is cut

- The SMT stack (`src/smt`, `Refinement.lean`, their tests, bindings,
  attestation, the governed proof-module manifest and the pinned-solver CI
  job) moves to `archive/smt/`. A source refinement annotation is still
  refused with `firth.refinement.unsupported-source`, as today. PRD G4
  stays a goal and is not claimed. Proofs of program properties keep the
  route that works: Lean proofs over exported kernel programs
  (`dec.s5-proof-standard`). A refinement design over the new types needs
  its own decision.
- The hand-edited hashes in `tools/loop/mvp_agent_manifest.toml` go; its
  structural checks stay.
- Kept, because each protects a guarantee: `check_zero_admit.py` and the
  axiom audit, proof records bound to word digests, the cost bound check,
  the kernel fixtures, the differential harness, and the example suites.
- Cairn's blueprint is no longer something a change must update. Decisions
  and todos keep their place and format under `meta/`.
- The S7 tiers run so far are frozen as a record. Their Firth references
  stay in CI as regression tests while the language stays additive.
  Calibration 4 has not run. Under its own rule
  (`eval/s7/harder/next-run/calibration.md`) its result would be reported
  as stale and its selection not used once `src/` changes, so it is not
  run. PR #262 is closed. The next S7 measurement is R8.
- PRs #261 and #263 (flat-erased records) are closed. Their declaration
  parser, name reservation and declaration checks are reused in the data
  work.

### 10. Compatibility

The language stays additive: a program that checks and runs at df11e2c keeps
its meaning, with two named exceptions, both of which bring a run closer to
the specification. Under section 7 the reference interpreter stops where the
VM already stops (overflow, an out-of-range literal or starting value, a
length of 2^63 or more), so the reference result of such a run changes and
its VM result does not. Under section 6 a run that stopped at the fuel cap
or at 256 frames goes on under the production executor; the conformance
executor keeps both stops. Proof records are re-keyed when the encoding of a value
changes, and the proofs are updated in the same PR; no proved contract is
dropped to land a change, and S5 stays Met only while its proofs stand.

### 11. Work order

Each line is one or more PRs from `main`, with tests, docs and planted bugs
(rules 9 and 13). Independent lines run in parallel.

1. Archive the SMT stack and cut the pins (section 9).
2. Text values end to end: kernel `Γ`, reference, compiler, target semantics
   and proofs, VM, surface literals, host JSON, examples.
3. The `firth` command over what exists.
4. Type expressions as trees in the elaborator.
5. World state and the I/O primitives; scripted and real hosts; the entry
   convention.
6. The VM's production executor, limits and shared values.
7. Kernel typing with row instantiation; the primitive key; generic
   sequences and declared data in `Γ`, compiler, proofs and VM.
8. Quotation types in effects; type variables and monomorphisation.
9. Data declarations and `match` on the new values.
10. The standard library, the R6 programs, the guide and getting-started
    rewritten for the larger language, and the R8 task set.
11. The kernel checker that connects the elaborator to the metatheory.

## Superseded and amended

- `dec.typed-records-and-variants`: erasure to the flat stack, the refusals
  that follow from it, and its work order are superseded. Its declaration
  syntax, naming rules and nominal checks stand.
- `dec.type-system-specification`: amended by section 5.
- `dec.source-type-names`: its list of source types grows as sections 2 and
  4 land.
- `dec.int64-arithmetic`: accepted, option 2 (section 7).
- `dec.usable-language-milestones` and the roadmap's "Deliberately not
  next": the bar on an I/O layer is lifted for the R6 consumers. The bar on
  a language server, a package registry and a web framework stands.
- `dec.core-stdlib-vocabulary`: a library word may now also use the data
  and I/O primitives of `Γ`.
- `AGENTS.md` "Still needs the maintainer": delegated as quoted above.
- `dec.mvp-gate-provenance`: items 2 and 3 are amended by section 9. The
  manifest holds no file hashes. The gate still binds each transcript to
  the checked-in source it records (the output hash in its front matter
  against the source, and the output block against the source's bytes),
  still checks that the transcript lists the manifest's inputs, and still
  checks the manifest's structure.
- `dec.tcb-boundary-inventory`: the conditional `smt-solver` trusted
  component, `smt_policy` and the SMT-backed components leave
  `specs/tcb-boundary.toml` with the archived stack (section 9). The
  trusted components are the Lean kernel and the VM. A solver returns to
  the inventory only with the refinement decision section 9 asks for.
- `dec.elaborator-pipeline-failures`: the refinement adapter and the
  `firth.elaboration.internal` diagnostic are removed with the stack; no
  live path could produce either.
- The `dec.smt-*` records and `dec.refinement-discharge-architecture`
  describe code that now lives under `archive/smt/`. They are kept as
  history and bind nothing that is built.

## Rejected alternatives

- **Keep flat erasure and add nested sequences later.** It keeps the kernel
  encoding fixed today. It was rejected because every word over a record
  would be re-keyed when the switch came, as its own record says, and
  because no R6 program can be written without recursive data.
- **One dynamic value type in the kernel, typed only at the surface.**
  Fewer primitive instances and no type-indexed families. Rejected: a
  primitive applied to the wrong shape would be a run-time fault the kernel
  theorems could not rule out, which gives up progress for data.
- **Type variables in kernel word types.** No duplicated code for generic
  words. Rejected for now: it changes the kernel's typing rules and the
  compiler's word-type grammar, and monomorphisation needs neither.
- **Make the Lean reference interpreter the product runner.** One executor
  and no divergence to test. Rejected: PRD G5 wants a small runtime that can
  be embedded and patched, and compiled Lean is neither; the reference stays
  the oracle.
- **Keep the SMT stack building until refinements are wired.** Nothing to
  move. Rejected: it depends on the checker's type representation, which
  section 8 changes several times, so 3,800 lines unreachable from source
  would be rewritten each time.
- **Rewrite the elaborator as one typed pass now.** It would remove the
  untyped erasure step that causes `firth.elaboration.untracked-local`.
  Rejected for now: the diagnostics tuned over fourteen eval runs live in
  the current structure, and the in-place route has no known blocker.

## Consequences

- `docs/roadmap.md` gains M4 and the R rows, and its work order becomes
  section 11.
- New todos carry the work: `todo.archive-smt-and-pins`,
  `todo.text-values` (replacing the open part of `todo.language-text-values`),
  `todo.firth-command`, `todo.type-expression-trees`, `todo.world-io`,
  `todo.vm-production-executor`, `todo.kernel-typing-row-instantiation`,
  `todo.first-class-data`, `todo.quotation-typed-parameters`,
  `todo.generic-words`, `todo.data-declarations-and-match`,
  `todo.standard-library`, `todo.real-programs`,
  `todo.kernel-checked-elaboration`, `todo.s7-real-software-tier`,
  `todo.data-holding-quotations`.
- `docs/getting-started.md`, `docs/firth-agent-guide.md` and
  `examples/programs/README.md` will change with each feature. They are the
  S7 inputs, so every S7 run after this measures a different language from
  the runs before it; each PR that changes them says so.
