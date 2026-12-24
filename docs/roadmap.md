# Firth: roadmap to a useful language

Revised 8 September 2026 following the maintainer's request. The current
portable subset is an experimental baseline, not a completed application
language. PR #109 is not accepted merely because its previous tests passed.

## What success means

A fresh agent can build, run and modify a useful component from public
documentation, with declared guarantees actually checked and failures reported
honestly. This is a testable interpretation of PRD G8/G9, not a new syntax or
orchestration project. The first consumer is a pure inventory allocator inside
an ordinary host application.

This page and the maintainer are the work authority. The autonomous loop,
its obligations matrix and its completion check were frozen on 27 September
2026 (`dec.loop-freeze`, `archive/loop/README.md`). `meta/todos/` is a record
of tasks, not a definition of done.

Revised 15 December 2026. On 9 December 2026 the maintainer set the aim "get
Firth ready to create real software" and delegated decisions inside this
repository to the coordinating agent. `dec.real-software-direction` records
what that aim means (milestone M4 and rows R1 to R8 below), what changes in
the language to reach it and the order of work. S1 to S7 keep their wording;
the R rows add to them.

## Goal status

Checked on 27 September 2026 against `main` at c6b1a19. "Met" means the PRD's
own wording is satisfied, not a narrowed reading of it.

| Goal | Status | What honestly done looks like |
| --- | --- | --- |
| S1. Kernel metatheory, zero admits | Met | Done is the PRD's criterion for the specified kernel: preservation and progress proved for a typing judgement that matches the specification's typing rules (the (WORD) divergence closed, the (PRIM) erratum in the specification, and the reading of (QUOTE)'s "fresh row" settled by decision record, as `todo.kernel-typing-row-instantiation` sets out), progress matching the specification's statement once its fault erratum is in, determinism kept, and zero admitted lemmas (no `sorry`, `admit`, `axiom` or new `native_decide`, AGENTS.md rule 11). Met on 24 December 2026 under `AGENTS.md` rule 1. It was reopened on 16 December (#270), when the mechanised typing had no derivation for `1 2 3 prim +` or for a word under a deeper stack. The rules: `src/interpreter/Firth/SpecRules.lean` transcribes the specification's typing and reduction rules, and proves the transcription equal to the mechanised rules (`specProgramRule_iff`, `specStackRule_iff`, `specTypedConfig_iff`, `specStep_iff`); the transcription itself is checked by reading. The theorems: `step_deterministic` holds of every configuration, typed or not. `spec_preservation_output` keeps the program's output type at each step, and `spec_progress` says that a typed configuration with program left steps, or stops at a primitive declared partial that has no result there. They hold for every `Γ` and dictionary that meet the specification's well-formedness conditions (`specPrims_wellFormed` for the one on primitives). `standardGamma_specTypeSafety` proves those conditions of the reference `Γ`, with text, sequences, the `World` and any declared types, so only a well-typed dictionary and configuration are assumed. `standardGamma_run_linear` proves the specification's linearity obligations of any run of the reference `Γ` from a well-typed start under a well-typed dictionary, and `seq_cost_composes` its obligation on cost, that the cost of a sequence is the sum of its parts'. The specification changed too, each time by an accepted decision that the coordinator approved under the maintainer's delegation: rows in (PRIM) and the partial primitives in progress (`dec.real-software-direction` section 3, `dec.kernel-row-instantiation`), the frame in (QUOTE) and the condition that a `Bool` constant is a boolean (`dec.kernel-row-instantiation`), the `World` a run may hand back (`dec.world-primitives`), a quotation's usage (`dec.kernel-quotation-usage`) and `World` values (`dec.kernel-world-values`). The last two correct text for which linearity or preservation was false. The programs named when the row was reopened are typed in `src/interpreter/FirthTypingTest.lean`: `1 2 3 prim +`, the core dictionary with `core.min-int`, `fact-acc` and other words under a deeper stack, `1 5 quote call`, and a quotation that captures two locals; ill-typed ones are proved to have no typing. There is no `sorry`, `admit`, `axiom` or `native_decide`, and `check_zero_admit.py` has Lean's kernel check every declaration again. Gaps. Linearity is proved for the reference `Γ` only, whose primitives neither make nor consume a linear value, not for every well-formed `Γ` (`todo.kernel-linearity-every-gamma`). Lean writes every constant as one of the data values of section 3. A `Γ` chooses which it has and their types, so another countable set of constants is covered by encoding it, which is an argument and not a theorem (`todo.kernel-gamma-constants`). This covers the kernel calculus, not the surface elaborator: no theorem says that a program the checker accepts is well typed in the kernel (`todo.kernel-checked-elaboration`, row R7). |
| S2. No compiler/reference divergence under sustained fuzzing | Open | The harness exists but runs 24 seeded cases, and its generator still emits only `prim +`, although `-`, `*`, `<`, `=` and tail calls now run (#113). Done is a retained campaign over the whole executable language (arithmetic, comparison, recursion, data) at a stated scale with zero divergences. |
| S3. Verified live patch end to end | Open | Not demonstrated. Deliberately after M1. |
| S4. Self-hosted standard library | Open | `stdlib/` is a library written in Firth and checked by the toolchain: options, results, sequences, text, bytes, decimal text, checked arithmetic and maps, with hand-written cases that CI runs, and `core.firth`. The tools `calc`, `json`, `csv`, `inventory` and `count` (`examples/tools/`) use it. Done is a library written in Firth that the M1 component actually uses, checked by the toolchain. What keeps the row open: the M1 component, the inventory allocator (`examples/inventory/allocator.firth`), imports nothing from the library (`todo.standard-library`). The `inventory` tool beside it does the same calculation on ID strings with the library's options, results and sequences, and reads and writes its text with the library too, and the allocator's contract is proved on ID strings for its allocation word, `batch.allocate`, in `batch.firth` compiled by itself, but not that each `order` line the tool prints is right (B15, item 5 of `todo.real-programs`). The PRD also asks for a verified subset. So far nine library words have contracts of their own: `core.min-int` and `core.max-int` (`src/proofs/Stdlib/Core.lean`), `map.get` and `map.put`, recorded for a map from `Text` to `Int` (`src/proofs/Stdlib/Map.lean`): a key that was put has its value and any other key what it had, and `text.lines` and `text.words`, which leave the lines and the words of a text (`src/proofs/Stdlib/Text.lean`), `decimal.show` and `decimal.parse`, which write any `Int` and read one back (`src/proofs/Stdlib/Decimal.lean`), and `seq.sort`, recorded for integers and any test that uses only the two it is given, answers for those of the sequence and is an order of them (`src/proofs/Stdlib/Sequence.lean`): it leaves the same elements in order, and is stable. The record is about `sequence.firth` compiled by itself, so it does not cover a test that calls a word of the importing program. That is the subset `todo.standard-library` asks for at least, so the allocator's import is what is left. The proof of `batch.allocate` covers the one instance of `seq.fold` it calls. |
| S5. Non-trivial program, verified to a spec, run in a cost bound | Met | Previously "met" by a program that adds 1, 2 and 1. Done is the M1 inventory allocator (or a program of the same weight): it iterates over a bounded collection using arithmetic and comparison, its stated properties (conservation, no over-allocation, the fulfilment policy) are checked by the toolchain, not only by tests, and it runs on the VM with results matching the reference interpreter inside a cost bound stated as a function of input size. "Checked by the toolchain" means Lean proofs, for every valid input, over the kernel program the elaborator emits, run by the reference interpreter and admitted as rechecked evidence bound to the word digests (`language-06b`); the cost bound is proved the same way (`language-06c`). The proofs also show that every value stays within the VM's i64 for every valid input. Two gaps are stated with any such claim: agreement of the compiler's lowering and the VM with the reference interpreter rests on differential testing, not a proof, and the Python host (JSON decoding and encoding, the ID encoding) is tested, not proved (the host gap was narrowed on 2 October 2026; see the end of this row). This definition was decided on 28 September 2026 (by the coordinator, on George's delegation). Until those proofs exist, the fixed independent corpus is the check and that gap is stated. Progress (27 September 2026, #121 and #123): all 53 contract cases pass: 30 run in `examples/inventory/allocator.firth` with the VM and the reference interpreter agreeing, and 23 are rejected by the host's input checks, as the spec assigns them. CI checked every run against the measured bound 165 + 202n + 163n(n−1)/2 kernel steps (lowered since, see the end of this row), taken over the costliest ID shape (the repeated-ID scan uses locals since `pick` and `roll`, #125). The partial to all-or-nothing policy change is demonstrated with changed-word and regression checks (#126). Proved since (28 September 2026, #137): `src/proofs/Inventory/Allocate.lean` proves in Lean, from the exported kernel program run by the reference interpreter, that `allocate-batch` returns the spec's result on every valid input, so the properties proved of that rule in `src/proofs/Inventory/Spec.lean` hold of its output, with every value in i64 and kernel cost at most that same bound (the constant is attained on an empty batch). The proof is recorded as evidence bound to the body digests of `allocate-batch` and the nine words it calls, the registry and the cost table, and all ten words are reported `contract_verified` (`src/proofs/records.json`). The recorded contract assumes only the host's ID encoding (four entries per request, each in [0, 65^8)) and, since 21 December 2026, fewer than 2^63 quantities, so that their count is an i64 now that the reference interpreter faults on the length of a longer sequence (`dec.int64-arithmetic`, approved under `dec.real-software-direction` section 7); it assumes nothing about the stock or the quantities' values, which the program checks itself. The two stated gaps remain: VM and compiler agreement rests on differential testing (`todo.compiler-vm-agreement-proof`), and the Python host is tested, not proved (`todo.inventory-host-proof`). Met on 28 September 2026 under `AGENTS.md` rule 1, with those two gaps filed as todos. Evidence: #137 (the proofs) and #141 (the digest-bound record). Host gap narrowed (2 October 2026, `todo.inventory-host-proof` done): `src/proofs/Inventory/Host.lean` proves the ID encoding injective on the spec's ID syntax, so the recorded `allocate_batch_host_contract` states the duplicate-ID result on ID strings, and proves results are attached to their requests' IDs in request order; the host runs those Lean definitions (`lake exe inventoryHost`). The remaining trusted host code: Python's JSON parsing and the shape, type, ID-syntax and i64 checks in `run_cases.host_check`, which the spec gives the host, and Python's transport of the input and of the VM's final stack to and from `inventoryHost` (`run_cases.lean_host`); the JSON glue in `HostMain.lean` (`strings`, `ints`, `answerJson`, the four-value stack match) and Lean's JSON parser and printer; and Lean's compilation of the proved definitions into `inventoryHost`. The Python parsing and checks are tested by the corpus, the spec's two host tests (malformed JSON, repeated members) and planted bugs (`tools/loop/test_inventory_host.py`), the glue and transport by the corpus runs and `examples/inventory/check_host.py`; none of it is proved. Compiler gap narrowed (2 October 2026, `todo.compiler-vm-agreement-proof` done): `compileWords_correct` (`src/compiler/Firth/LoweringSimulation.lean`) proves the compiler's lowering correct against a Lean target semantics, and `src/proofs/Inventory/Target.lean` carries both recorded contracts to it: given at least the proved step bound as fuel, the compiled image halts with the spec's result within the same kernel cost bound, unless it exceeds the 256-frame call-depth bound, the one exception since 21 December 2026, when the exception for the length of a sequence of 2^63 or more elements was removed with the contracts' length bound (`dec.int64-arithmetic`, `dec.real-software-direction` section 7). The records name that image and `run_cases.py` checks the VM runs it. The remaining trusted part, listed in `specs/tcb-boundary.toml`: the Rust VM, which is tested against the target semantics on every run, not proved, with the JSON emitter, the Rust decoder, the canonical code encodings and VM image admission between the theorem and a VM run. Bound lowered (23 December 2026, #302, `c98bd22`): the branches of an `if` whose two quotations are written just before it no longer build closures (`dec.if-in-place`), and both contracts (`allocate_batch_contract`, `allocate_batch_host_contract`) are proved again for at most 89 + 101n + 130n(n−1)/2 kernel steps and the same kernel cost, in place of 165 + 202n + 163n(n−1)/2. For the spec's largest batch, 64 requests, that is 268,633 in place of 341,701 (`batchCost_eq` and `batchCost_64` in `src/proofs/Inventory/Allocate.lean`). CI holds every corpus run to this bound and checks, with `python3 tools/loop/check_cost_bound.py`, that `run_cases.cost_bound` equals the proved `batchCost`. |
| S6. Third-party VM reimplementation | Open | Needs an outside party. Not a near-term goal. |
| S7. Measured machine authorship | Open | See the next row. Full S7 also needs the same tasks in a mainstream language as the baseline, and a materially higher pass rate in Firth. The baseline is planned under "S7 baseline" below (`todo.s7-python-baseline`, `todo.s7-harder-task-tier`). |
| MVP agent authoring | **Reopened** | Previously "met" by four three-line programs with unverified transcripts. Done is a fixed task set written before any trial (about 20 tasks, several at allocator weight), attempted by a fresh-context model given only the guide and the diagnostics loop, several attempts per task. A pass means check, run and expected outputs all agree. Report the pass rate with retained transcripts naming the model and date. A low rate is an acceptable result; an unmeasured one is not. |

The MVP gate (`tools/loop/mvp_agent_gate.py`) stays as a regression check that
the example corpus still builds and runs. It is not evidence for S5 or S7.

## Real software (M4) status

Added 15 December 2026 by `dec.real-software-direction`, section 1. Each row
is Open until a PR shows its evidence under `AGENTS.md` rule 1. The rows were
first checked against `main` at df11e2c. Parts of some have been rewritten
since, so a row can hold text older than its last change, and can lag `main`.

| Row | Status | What honestly done looks like | Where it stands |
| --- | --- | --- | --- |
| R1. Data | Open | A program declares records and variants, including recursive ones, builds sequences of any data type and nests them, and uses text. Each such value is one stack slot. | A program declares records and variants, with type parameters and recursion, matches on them, and nests them and text in sequences (`examples/programs/orders.firth`, `sheet.firth`, `expression.firth`, `trees.firth`; expected results by hand, on the VM and the reference). The Python runner does not read or print such a value. `todo.first-class-data`, `todo.data-declarations-and-match`. Data are integers, booleans, the unit value, text, sequences and values of declared types; a quotation or a linear value such as the world is not data in this step, so a sequence of either is outside R1 (`todo.data-holding-quotations`, not on the work order). |
| R2. Effects | Open | A program reads standard input, arguments and files and writes standard output, standard error and files through the linear `World` token. The reference interpreter models the same effects, and the VM agrees with it on scripted worlds. | What works (22 December 2026, 5fc9ccb: #280, #291, #293): a program takes the `World` and gives it back, and reads and writes through the eight `prim io.*` primitives. `firth run` runs it on the real streams, files and arguments (`examples/io/`, `examples/tools/calc/`), and the checker refuses one that copies or drops the `World`. `Firth/World.lean` gives the reference the same eight primitives. On scripted worlds the reference, both VM executors and the Lean target semantics leave the same state, whole, in every generated program CI runs, and an oracle written from the specification agrees (`src/diffharness/worlds.py`); in the hand-written cases of `examples/io/` and calc the reference, the target semantics and the conformance executor do, and in those of `examples/io/` the production executor too. This agreement is tested, not proved. What keeps the row open (`todo.scripted-world-limits`): the VM does not agree with the reference on every scripted world, since its conformance executor stops at 256 frames where the reference goes on, so `firth test` reports a disagreement on a well-typed program that recurses deeper without a tail call. The production executor, which `firth run` uses, goes on. Other gaps. The agreement is tested only on a program and world of at most 1 MiB together, and the conformance executor and the target semantics take at most 1,000,000 steps (`todo.scripted-world-limits`). The real host (`todo.real-host-limits`): it is trusted, tested by examples and by the generated programs whose world a new directory can hold; a whole file, a whole line, or the whole input of `io.read-all`, is held in memory without a limit; the reference has no `host-error`, the end of a run whose stream or memory fails; what is written to a standard error closed before the start is lost and `firth run` still exits 0, and `firth-vm exec` loses a closed standard output in the same way (`firth run` ends with 141); `io.write-file` does not `fsync`, loses access control lists and extended attributes, and can leave a temporary file when killed; written to a device, a pipe or the file a standard stream is open on, it can give `false` after some of the bytes, where the reference changes nothing; a file that cannot be read stays so after a write, a umask can make a new file unreadable, and two names can stand for one file (a link, `./f`), none of which the reference models; and where there is no `/proc/self/cmdline`, `firth run` refuses an argument that is not UTF-8 or holds U+FFFD. The compiler theorem does not cover a run that quotes the `World` (`todo.compiler-linear-captures`, row R7). |
| R3. Reuse | Met | Words can take type parameters and quotation-typed parameters. A standard library written in Firth offers at least map, fold, filter, find and sort over sequences, text operations, optional and result types, and a map from keys to values, with a subset proved in Lean. | What works: a word can take type parameters, and quotations declared in its effect (`examples/programs/generic-seqs.firth`, `examples/programs/callbacks.firth`). `stdlib/` is written in Firth over the primitives, and a program imports its files by a `std:` name. It has `map`, `fold`, `filter`, `find`, a stable `sort` and more over sequences of any data (`sequence.firth`), words on texts (`text.firth`), `Option` and `Result` with their words (`option.firth`, `result.firth`), and a map from keys to values, with `Text` keys or an order the caller gives (`map.firth`); also classes of bytes, decimal text, and arithmetic that reports overflow. These words have hand-written cases, which CI runs on the four executors of `firth test`. But for what is named below, this is tested, not proved. The tools `calc`, `json`, `csv`, `inventory` and `count` (`examples/tools/`) use the library. A subset is proved in Lean: the sort, the map from keys to values, `fold`, two words on texts and decimal text. `seq.sort` is proved to leave the same elements in order and to be stable, for any test that uses only the two elements it is given, answers for the elements of the sequence and is an order (`src/proofs/Stdlib/Sequence.lean`, recorded for integers in `sequence.firth` compiled by itself, so not for a test that calls a word of the importing program; the rule under it holds there too). `fold` has no contract of its own. A rule for it holds for every element type (`src/interpreter/Firth/SeqLogic.lean`), and `src/proofs/records.json` covers the one instance that `batch.allocate` of the `inventory` tool calls. Of the map, `map.get` and `map.put` are proved: a key that was put has its value and any other key what it had (`src/proofs/Stdlib/Map.lean`, recorded for a map from `Text` to `Int`). `text.lines` and `text.words` are proved to leave the lines and the words of a text, white space being space, tab, carriage return and newline (`src/proofs/Stdlib/Text.lean`, both recorded). `decimal.show` is proved to leave the one text of an `Int` that has no needless zero, and `decimal.parse` to read every text that writes an `Int`, and to say of any other text whether it writes no number or one that no `Int` can hold (`src/proofs/Stdlib/Decimal.lean`, both recorded). `core.min-int` and `core.max-int` have contracts too (`src/proofs/Stdlib/Core.lean`). The other words have no contract of their own; `map`, `filter` and `find` over sequences and the words on `Option` and `Result` are among those that are tested, not proved, though the record of `decimal.parse` covers the one instance of `result.and-then` and of `result.from-option` that it calls. The proofs are about the kernel program that the elaborator emits, run by the reference interpreter, and about its compiled image on the Lean target semantics, up to 256 frames. That this program means what the source says, and that the Rust VM does the same, is tested, not proved (row R7). Met on 24 December 2026 under `AGENTS.md` rule 1: each thing the goal names is there, and it asks for a proved subset, not for a proof of every word. Known gaps that remain: a proof record is about one instance of a generic word at a time, and does not check that the inputs a contract speaks of have the word's types (`todo.contract-inputs-typed`). The library has no `abs` or `clamp`, no words for `and`, `or` and `not` beside the primitives, and five words of `core.firth` have no case: `core.identity`, `core.duplicate-int`, `core.discard-int`, `core.exchange-int` and `core.example` (`todo.standard-library`); it knows bytes and not characters (`todo.text-utf8`), and a search in a text runs a loop in Firth for every byte (`todo.text-search-cost`). A type parameter stands for a type of data, or for `World` where the word neither copies nor drops the value, and not for a quotation, so there is no sequence or option of quotations (`todo.data-holding-quotations`). Some valid uses of quotations are refused. A word cannot return a quotation it takes as `^linear` (`todo.linear-quotation-outputs`), and the result of one it runs inside `dip` is taken for a linear value (`todo.linear-quotation-in-dip`). A quotation held in a local, whether written there or returned by a word, is checked for the one stack it first runs on, so it can often be given to only one call: `[ 1 prim + ] locals { xs ys q } { xs q seq.map ys q seq.map }` is refused. It is accepted when the quotation is written again at each call, or is an input of the word (`todo.returned-quotation-reuse`). Where such a quotation reads the stack below its inputs, the report can give a false reason (`todo.callback-below-report`). A quotation that a quotation returned must take exactly the values its declared type gives it if it runs a quotation the word was given (`todo.returned-quotation-inputs`). An `if` cannot choose between two quotations that take different numbers of values (`todo.chosen-quotation-depths`). The type of a quotation has no bound on its size, so deeply nested ones can make the check slow or run out of memory (`todo.quotation-type-size`). |
| R4. Runtime | Open | An ordinary run has no fixed step or depth cap. Reading, replacing or appending one element of a sequence the program holds once costs constant time. Throughput is measured and reported on a fixed set of programs; the first target is 20 million kernel steps a second on a scalar loop on the CI machine class. | Measured at df11e2c on a release build: about 3 million steps a second on a scalar loop, 0.36 million when summing 4,000 elements (every step copies the stack), fuel capped at 1,000,000 steps, non-tail recursion at 256 frames. `todo.vm-production-executor`. |
| R5. One command | Open | `firth check`, `firth run`, `firth test` and `firth build` work on a program with imports, from a built checkout, with no Python in the path. | What works, shown on 22 December 2026 at ecdacb6 (#267, #296), on Linux, with no `python` or `python3` in the path: all four commands on calc (`examples/tools/calc/`), which imports four of its own files and `std:decimal.firth`, and `firth check` and `firth test` on other programs with imports. This is tested, not proved. What keeps the row open (`todo.scripted-world-limits`): `firth test` calls a right program with imports a disagreement when it recurses past 256 frames without a tail call. On calc a number in 60 nested parentheses is judged and one in 61 is not, where its `SPEC.md` asks for 1,000 and `firth run` answers those rightly. Other gaps. `firth test` (`todo.scripted-world-limits`): an executor's answer over 64 MiB is a tool failure, which summing 1 to n without a tail call reaches at a depth of 233; a case takes at most 1 MiB, program and world together, and 1,000,000 steps. A case must also end within 60 seconds on the VM (`todo.firth-command`), and the memory of a test grows with the program and its stack (`todo.reference-trace-residual-program`). `firth check` gives no line for what the compiler refuses (`todo.compile-error-location`). `firth run`: `todo.real-host-limits`. `firth build` takes only programs that take the `World`, its file runs only on a `firth-vm` with the same image format and primitives, and rebuilding a program can let others use it: in a directory with a default access control list a private file becomes readable and writable, and in a set-group-ID directory a file its group could read is readable by the directory's group (`todo.build-output-leftovers`). Only Linux is tested, in CI and here; macOS is not. The commands call `/bin/sh`, `mktemp`, `mkfifo`, `rm`, `ls` and `cat` (`todo.firth-command`). The evaluation harness, the inventory runner and `check_language_examples.py` still run programs through Python (`todo.firth-command`). |
| R6. Real programs | Open | At least five programs of real weight live in `examples/`, each reading input and writing output, with expected outputs written independently of the implementation, at least one over 500 lines of Firth. The first set: a word and line counter, a JSON parser and printer, a CSV aggregator, an expression calculator with a parser, and the inventory allocator taking ID strings. | All five are written, in Firth from the first byte read to the last byte written, and run with `firth run`. Four meet what `todo.real-programs` asks: the word and line counter (`examples/tools/count/`), the JSON parser and printer (`json/`), the CSV aggregator (`csv/`) and the calculator (`calc/`). `json` is the one over 500 lines: nearly 800 that are neither blank nor only a comment. Each of the four has a `SPEC.md`. Its main cases were worked out by hand from that page in a change made before the program existed, and compared with a separate implementation written from the page. The four executors of `firth test` judge every case, but for the deepest nesting of `calc` and the longest field of `csv`, which only the reference and the production executor can finish; CI runs them all, with a planted wrong value for each program that must fail. This is tested, not proved. What keeps the row open. The inventory allocator on ID strings (`examples/tools/inventory/`) has its page and cases as the four do, but does not count yet. Of B1 to B15 in `dec.proofs-over-declared-types`, which carry over the contracts proved for `examples/inventory/allocator.firth`, B1 to B14 are proved in Lean and recorded: they are about its allocation word, `batch.allocate`, in `batch.firth` compiled by itself. B15, that each `order` line printed has its own ID with its own quantity and reason, is not (`todo.inventory-tool-proof`). Another gap: the large inputs that the pages name run under `firth run`, for `count` in CI too, and most are not in CI under `firth test`, since the reference is slow over long texts (`todo.reference-text-cost`). |
| R7. Guarantees stated | Open | For each layer the roadmap says what is proved, what is tested and what is trusted. The kernel typing judgement has row instantiation and the elaborator's output is checked against it. | What is proved, tested and trusted, layer by layer (24 December 2026, 146b8de, #334; `text.lines` and `text.words` in #341; `seq.sort` in #342; decimal text in the pull request that proved it). *Kernel.* Proved in Lean: determinism, preservation, progress up to a fault of a primitive declared partial, and, for the reference `Γ`, linearity. The typing judgement instantiates rows since #271 (`src/interpreter/Firth/SpecTyping.lean`, row S1). The reference interpreter is the function these theorems are about. *Checker and elaborator, erasure included.* Tested, not proved: by their suites, and by generated programs judged by an interpreter of the source written apart (`src/diffharness/check_locals_erasure.py`). `erase_sound` proves only that erasure follows its own rules, not that it keeps meaning or types. No theorem connects the checker to the kernel's typing. *Compiler.* `compileWords_correct` proves that a compiled word that halts on the Lean model of the target gives the reference's result at the same kernel cost, and the converse, given enough fuel, unless the target passes its 256 frames. Neither covers a run that quotes the `World`, and the converse does not cover one that copies or discards it (`todo.compiler-linear-captures`). *VM.* Trusted, not proved. Tests compare its two executors with that model and the reference, by `firth test` and by generated programs. `firth run` uses the production executor, which no theorem is about. The image format, the decoder and the real host (`todo.real-host-limits`) are trusted and tested too. *Library.* Proved by contracts of their own, each in its file compiled by itself: `core.min-int`, `core.max-int`, `map.get` and `map.put` for a map from `Text` to `Int`, `text.lines` and `text.words`, `decimal.show` and `decimal.parse`, and `seq.sort` for integers and any test that uses only the two it is given, answers for those of the sequence and is an order of them (but not for a test that calls a word of the importing program), each with the words under it. The proof of `batch.allocate` covers the one instance of `seq.fold` it calls. The rest is tested only: by hand-written cases, through words that use it, or, for `core.exchange-int`, by the code it compiles to (`todo.standard-library`). *Programs.* Twenty contracts are proved over the reference interpreter and recorded (`src/proofs/records.json`), each with a cost bound. Nine are the library's. Four are for the allocator of `examples/inventory/` and its all-or-nothing client and two for `batch.allocate`, the allocation word of the `inventory` tool, in `batch.firth` compiled by itself; that they hold inside the tool's program is not proved (`todo.inventory-tool-proof`). Five are for small words of `examples/programs/`. Thirteen have a theorem about the target too: those for the allocator, its client, `batch.allocate`, the map, the texts, decimal text and the sort. Everything else is tested only: the lines that the `inventory` tool prints (same todo), and the tools `calc`, `count`, `csv` and `json` (`examples/tools/`). *Under all of it.* Trusted: Lean's kernel with `propext`, `Classical.choice` and `Quot.sound`, Lean's compiler, which builds the checker, the compiler and the reference that run, and Rust's compiler and standard library, which build the VM. `specs/tcb-boundary.toml` lists these, and the trusted parts from the compiler's output on. What keeps the row open: the elaborator's output is not checked against the kernel's typing judgement. `firth check` and the compiler both use the elaborator's own checker, and the dictionaries that run give each word a placeholder type, so preservation and progress are not shown to apply to a program that `firth check` accepts (`todo.kernel-checked-elaboration`). |
| R8. Authorship measured | Open | A fresh-context model writes programs of the R6 kind from the public documents, with the pass rate retained. | Not measurable until R6. `todo.s7-real-software-tier`. |

## Milestones and acceptance

| Milestone | Deliverable | Acceptance evidence |
| --- | --- | --- |
| M0. Trustworthy experimental baseline | Close false checking claims, evidence-admission and runtime defects; implement differential testing; land the baseline | Negative tests through public boundaries, seeded compiler/reference tests, all required gates and resolved review blockers on the exact candidate, then verification on merged main |
| M1. Useful component | Stock allocation written in Firth, called through a small host interface | Independent fixed acceptance corpus, invalid inputs, checked conservation/policy properties, matching VM/reference execution, and a policy change that preserves other requirements |
| M2. Agent-usable release | Reproducible install and check/run/test workflow, executable docs and local contract/diagnostic discovery | A clean environment follows the docs; fresh-context agents implement, change and repair the consumer without inspecting language internals |
| M3. Expand only on evidence | Verified live-patch demonstration, broader libraries/targets and measured comparative authorship | Relevant original S3/S4/S7 criteria, retained authentic results and explicit limitations; never inferred from closing tasks |
| M4. Ready for real software | First-class data, effects through `World`, generic words and a standard library, a runtime without the oracle's limits, one `firth` command, and real programs (`dec.real-software-direction`) | Rows R1 to R8 under "Real software (M4) status", each moved by its own PR under rule 1 |

M0 does not promise source-level refinement execution. Until M1's real
source-to-obligation path is implemented, annotations must be rejected rather
than reported as proved. The kernel metatheory, a type-checked source program,
a discharged contract and a successful test run are different evidence.

## Work order

The M4 order, from `dec.real-software-direction` section 11. Each line is
one or more PRs from `main` with tests, docs and planted bugs. Lines that do
not depend on each other run in parallel. "Needs" lists the lines that must
have landed for a line's acceptance criteria to be met. Pick the first open
line whose needs have landed and that no open PR owns (`AGENTS.md` rule 16).

| # | Work | Todo | Needs |
| --- | --- | --- | --- |
| 1 | Archive the SMT stack and cut the pins that make Lean PRs conflict | `todo.archive-smt-and-pins` | |
| 2 | Text values end to end | `todo.text-values` | |
| 3 | The `firth` command over what exists | `todo.firth-command` | |
| 4 | Type expressions as trees in the elaborator | `todo.type-expression-trees` | |
| 5 | World state and the I/O primitives, scripted and real hosts, the entry convention | `todo.world-io` | 2, 3 |
| 6 | The VM's production executor, limits and shared values | `todo.vm-production-executor` | |
| 7 | Kernel typing with row instantiation; the primitive key; generic sequences and declared data in `Γ`, compiler, proofs and VM | `todo.kernel-typing-row-instantiation`, `todo.first-class-data` | 2 |
| 8 | Quotation types in effects; type variables and monomorphisation | `todo.quotation-typed-parameters`, `todo.generic-words` | 4, 7 |
| 9 | Data declarations and `match` on the new values | `todo.data-declarations-and-match` | 4, 7; type parameters need 8 |
| 10 | The standard library, the R6 programs, the documents rewritten for the larger language, and the R8 task set | `todo.standard-library`, `todo.real-programs`, `todo.s7-real-software-tier` | 3, 5, 6, 8, 9 |
| 11 | The kernel checker that connects the elaborator to the metatheory | `todo.kernel-checked-elaboration` | 3, 7; its corpus criterion (the library and the R6 programs pass the checker) closes after 10 |

Also open and independent of the lines above: the diagnostics todos in
`meta/todos/`.

### Work order to M1 (history)

The order that led to M1. Its open items are carried by the todos above or
stay open in `meta/todos/`.

| Work | Tracker task(s) |
| --- | --- |
| Current boundary fixes and their full acceptance | `language-00-boundary-regressions` |
| SMT record and compiler evidence admission | `language-01-smt-record-admission`, `language-02-compiler-evidence` |
| Runtime comparison and validation | `language-03-runtime-conformance` |
| Actual differential generator, replay and shrinking | `language-04-differential-execution` |
| Review, requirement-evidence audit, full gates and landing | `language-05-baseline-acceptance` |
| Real source contract checking (arithmetic, SMT) | `language-06-source-refinement-execution` |
| Lean proofs of program properties; proved cost bounds | `language-06b-program-property-proofs`, `language-06c-proved-cost-bound` |
| Independent consumer specification and cases | `language-10-inventory-contract` |
| Arithmetic/comparison; bounded data and reusable modules | `language-11-arithmetic-comparison`, `language-12-data-and-modules` |
| Firth consumer and maintenance demonstration | `language-13-inventory-component` |
| Reproducible tooling/docs; fresh-agent change pilot | `language-20-agent-workflow`, `language-21-docs-only-change-trial` |

Each task contains dependencies and acceptance criteria. Split an oversized
task before implementation, preserving the parent obligation and open work.
The first implementation targets are trust failures, not more primitives.
The current source-boundary refusal is a safety fix, not implementation of
source refinement proofs. A strategy document is not the differential harness.

## First consumer

[Inventory allocation contract](../specs/inventory-allocation.md) and its
[fixed cases](../specs/inventory-allocation-cases.json) define the calculation.
The host owns JSON decoding, storage, transactions and the UI; Firth owns the
allocation logic. The host must not conceal the algorithm in a primitive.
There is no live customer integration or production inventory mutation in this
milestone. Database concurrency remains outside a pure calculation proof.

Choose language additions from this workload: arithmetic and comparisons,
structured values, explicit results/errors, bounded collections and reusable
vocabularies. Preserve the verified kernel; a necessary semantic extension
requires its own accepted decision and metatheory checks, not a silent patch.

## S7 baseline and eval subjects

Added 30 September 2026 following the maintainer's suggestions. This is planned work,
not a status change: no goal above moves because of it.

Note of 15 December 2026: the tiers run so far are frozen as a
record (`dec.real-software-direction` section 9). The next measurement is
row R8, on programs of the R6 kind (`todo.s7-real-software-tier`). The rest
of this section is kept as written.

**Is Firth worth reaching for?** Runs 1 to 4 scored Python on the same
tasks, and it was at the ceiling each time for both Sonnet and Haiku (22 of
22, 9 of 9 on each of three attempts, 20 of 20; `eval/s7/README.md`). Runs 5
to 13 compare Firth with Firth. A result at the ceiling cannot show a
difference in either direction, so it is not a usable baseline for the
harder tasks. The S7 criterion stays as
written: a materially higher pass rate in Firth on equivalent tasks. The
weaker result, correct on the first or second try about as often as in
Python while Firth also proves things Python cannot, is reported too, but it
does not meet S7 and is not called a pass. So the baseline gives a model the
same harder tasks in both languages and measures correct on the first
attempt and correct within two. It then lists the guarantees Firth adds
(checked types, stack effects, linear ownership and declared effects, a
measured cost per run, and a proved cost bound only where a Lean proof is
written for one, as for the allocator) and
says whether the runs showed any of them catching a real error. Measured
and proved stay separate (`AGENTS.md` rule 8). The question
it answers is whether Firth beats Python for agent-written code that a host
runs without anyone reading it. If Firth loses badly, that is the most
useful result the eval could give us. Tracked in `todo.s7-python-baseline`.

**Subject models.** Sonnet 5.5 is planned as the primary subject, following
the maintainer's suggestion: it is the realistic balance of cost and ability, and few people use Haiku for real
work. Haiku 4.5 stays as a secondary check of how learnable the language is
for a small model. A cheap non-Anthropic model (the maintainer named
DeepSeek Flash) is an option only if it can be reached without new
credentials.

**Harder tasks first.** Sonnet scores 19 to 20 of 20 on the current MVP
tasks, and Python scored 20 of 20 for both Sonnet and Haiku (run-4 table,
`eval/s7/README.md`). Neither the
baseline nor a Sonnet-primary run can show a difference at that ceiling, so
both need a harder task tier written before any trial
(`todo.s7-harder-task-tier`).

**Order.** After the current run 14 (the Haiku check-tool A/B, PR #200) has
finished. Nothing here changes what run 14 measures.

## Completion discipline

A specification task can be done when the specification is accepted. An
implementation obligation additionally needs executable behaviour and linked
implementation work. Preserve this distinction when generating the backlog.
Every confirmed review defect is fixed in scope or becomes a linked open task
before ending the session. It must not survive only in a PR comment.

Record these separately: implemented, verified at a commit, merged, and
accepted on main. A branch-local `done` status is not a landed release.
A goal in the table above moves to "Met" only as `AGENTS.md` rule 1 says: a
PR that changes only the goal's status cell, its row's gap text and the gap
todos, whose independent review finds the evidence meets the goal as written,
with every gap stated and filed. The maintainer can reverse it.

The acceptance specification and expected results are not writable targets for
an implementation agent trying to get green tests. Changes require a reviewed
requirement change and retained old cases. For example, conservation alone is
insufficient: allocating nothing can conserve stock but violate fulfilment.

## Deliberately not next

Do not start a language server, package registry, web framework or new
autonomous orchestration system before a consumer exposes a need. The bar on
a general I/O layer was lifted on 15 December 2026 for the R6 programs
(`dec.real-software-direction` section 4). Do not extend the SMT path:
`dec.real-software-direction` section 9 archives it
(`todo.archive-smt-and-pins`), and the route for program properties is Lean
proofs over exported kernel programs (`dec.s5-proof-standard`). Do not market runtime hashes as authenticated proofs, finite tests as a
compiler theorem, or kernel cost as a hardware timing guarantee.

The decision after the first pilot is evidence-driven: expand when Firth
reduces failed changes or repair effort. Improve its interface when diagnostics
are the bottleneck. Revisit the authoring surface when stack bookkeeping is the
bottleneck. No assumption that future models will make current weaknesses
irrelevant is required.
