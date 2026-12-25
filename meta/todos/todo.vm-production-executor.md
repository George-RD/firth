---
node: firth.runtime.vm
status: open
created: 2026-12-15
---

## Goal

The Rust VM can run real programs (`dec.real-software-direction` section 6,
work order line 6; roadmap R4). It was built as a conformance oracle.
Measured on a release build at df11e2c: about 3 million kernel steps a second
on a scalar loop; every step copies the stack, so summing a 4,000-element
sequence runs at 0.36 million steps a second; fuel is capped at 1,000,000
steps and non-tail recursion at 256 native frames; a full trace of a
4,000-element sum is 196 MB of JSON.

## Acceptance criteria

- A production executor beside the conformance executor, over the same
  image, value and primitive definitions: an explicit frame stack on the
  heap, no per-step copy of the stack, no trace, values shared by reference
  and updated in place when held once.
- No fixed fuel or call-depth constant in an ordinary run. Limits are
  options (steps, memory), and exceeding one is a reported stop, not a
  crash. Deep non-tail recursion does not overflow the native stack.
- Replacing, reading or appending one element of a sequence the program
  holds once takes constant time, shown by a measurement at several sizes.
- A corpus test runs every example through both executors and requires the
  same final stack, fault and kernel cost from the two. Agreement alone
  cannot catch a bug they share (rule 10), so the production executor's
  result is also checked against the hand-written expected outcome of each
  case that has one (`examples/programs/cases.json`). A planted bug in the
  production executor (for example a wrong `roll`) makes the test fail.
- A benchmark set in the repository, with the measured kernel steps a second
  reported in the PR for each program on the CI machine class. The first
  target is 20 million steps a second on a scalar loop. A missed target is
  reported as missed, with the number.
- `unsafe` stays forbidden, clippy stays clean, and the crate keeps zero
  dependencies unless the PR says what a dependency buys.
- `compileWords_correct` takes the call-depth and fuel bounds as parameters
  and not as the constants 256 and the product's fuel cap. This is Lean
  work and may land in a later PR than the executor; this todo stays open
  until it has.
- `specs/tcb-boundary.toml` and the roadmap say that the production executor
  is trusted and tested against the conformance executor, not proved.

## Traceability

`dec.real-software-direction` section 6. Numbers from the VM survey of 9 to
15 December 2026.

## Progress

15 and 16 December 2026, branch `claude/vm-production-executor` (the PR that
adds `src/runtime/vm/src/production.rs`):

- Partly met: a production executor beside the conformance executor over the
  same image, `Value` and primitive registry, with a heap frame stack, no
  per-step copy of the stack and no trace; a sequence held once is moved,
  not copied, and updated in place. Open: values are not shared by
  reference. `Value` is unchanged in this PR (another PR is adding a text
  value), so a copy (`dup`, `pick`) still copies the whole sequence.
- Partly met: limits are options, not constants (steps, default none;
  frames, default 2^20; stack values, default 2^22), and reaching one is a
  reported `limit` stop. Non-tail recursion 200,000 deep completes on a
  128 KiB native stack (`tests/production.rs`). The frame and stack budgets
  have defaults, so a run that sets no limits is still bounded by them; that
  is a default of an option, not a constant of the language. Open, and each
  of these ends the process instead of stopping with a status:
  - Met on Linux and macOS (`dec.run-memory-limit`, `dec.run-memory-limit-macos`, with
    one gap, `todo.macos-uncharged-pages`): a run that needs more memory than it may
    have ends with a status. Open for a build without `std` and for the
    conformance executor, whose growth still aborts the process.
  - Met (`claude/deep-quotations`, below): deeply nested values overflowed the
    native stack.
- Partly met: replacing and appending one element copy nothing on a sequence held
  once, at 1e3, 1e4 and 1e5 elements (`copied_bytes`, a deterministic
  count; `element_updates_copy_nothing_at_any_size` in
  `tests/production.rs`, which also shows a copying read copying 8 bytes
  per element per iteration). Not met for reading: `seq.at[Int]`, `seq.at[Bool]`
  and the two `len` primitives consume the sequence, so keeping it needs a
  copy. Filed as `todo.seq-read-without-copy`.
- Met: the corpus test. Every unit test that runs an image through
  `execute_diagnostic_entry` or `execute_report_entry` compares the two
  executors, except a run the conformance executor stops at
  `MAX_CALL_DEPTH`, which the production executor does not have, and runs
  through `execute_active_report`, which is not hooked. The diagnostic
  cross-check (`compare_production`, also used by the corpus and the seeded
  fuzzer) requires the conformance trap location wherever the production
  executor found the trap at an instruction. The `execute_report_entry`
  hook compares trap status and code only, because that entry returns a
  bare `VmError` with no stack or location; on success it compares
  everything. A corpus of 106 cases (the kernel fixtures, whole programs,
  faults with their written trap codes and some with their written
  locations, World uses, the World called and given to `dip`, a linear
  value duplicated and dropped, a linear capture read twice, a linear
  literal pushed twice from one origin, an `if` with linear branches and
  with one linear branch that is not selected, a capture read twice, `dip`
  bodies ending in tail calls, a linear capture left by a tail call, each
  text primitive, every text fault with its written trap, location and
  stack, and a registry value of the wrong tag given to a text, `Seq Int`
  and `Seq Bool` primitive)
  compares them and checks the production result against independently
  written expected results. Thirteen planted defects each fail it: a wrong
  `roll`, a kernel charge for `PUSH_CAPTURE`, a capture always moved, a
  `dip` restore dropped on a tail call, a tail transfer out of a frame
  owning linear captures, a primitive fault's location dropped, a
  `DUP`/`DROP`/`PICK` resource fault's location dropped, the location
  dropped at each of three other resource-fault sites (a taken capture, a
  repeated linear origin, a linear `if` branch; one defect per site), a
  `DROP` of a linear value skipped, an `if` that checks only the
  selected branch, and a text primitive run with neither its guard nor a
  copy of its inputs (`UnguardedText`). A seeded generator of structured programs (2 seeds,
  2,000 programs each) compares the two and rejects eight of them. It never
  generates the faults behind the three per-site defects or a linear `if`
  branch, so it cannot reach those four defects; only the corpus covers
  them. It makes no text values either, so it cannot reach `UnguardedText`,
  and only the corpus covers the text faults.
  `tools/loop/check_vm_executor_agreement.py` compiles, with the Lean
  adapters, every case of `examples/programs/cases.json` (which covers
  every program under `examples/programs`), the `examples/mvp/*.tests.json`
  cases, the MVP applications, the other `examples/mvp` programs, the S5
  protocol handler, and the 30 of the inventory acceptance corpus's 53 cases
  that reach Firth, through the allocator and through the policy-change
  client of each case's policy (the other 23 are answered by the host alone
  and run on neither executor). So every `.firth` file under `examples/` is
  compiled, and each one the compiler accepts runs on both executors (the
  `examples/programs/refused` programs must be refused). It checks the production result against each
  case's written expected result, in CI.
- Partly met: `firth run` has no step limit unless `--fuel` gives one, and no time
  limit, and memory in place of a number of frames and stack values
  (`dec.run-memory-limit`, `dec.run-memory-limit-macos`). On a system other than Linux
  and macOS it stops at 2^20 frames and 2^22 values, and so does a word on a stack on
  macOS when the VM does not answer `free-memory`, as one older than the command.
- Partly met: the benchmark set (`examples/production_bench`), with numbers
  in the PR. The scalar loop ran at 28 to 32 million kernel steps a second
  on the development container (16 December 2026, two runs, load average 3
  to 5), not on the CI machine class. CI has run the benchmark since
  `claude/vm-speed` (below).
- Met: `unsafe` stays forbidden, clippy is clean, no dependency added.
- Open: `compileWords_correct` still takes the 256-frame bound as a constant
  (`maxCallDepth` in `src/compiler/Firth/TargetSemantics.lean`). It holds for any
  fuel. That is Lean work for a later PR.
- Met for `specs/tcb-boundary.toml` (part `rust-vm-production-executor`),
  `src/runtime/vm/target-spec.md` and, since, `docs/roadmap.md` (row R7).

22 December 2026, branch `claude/shared-values`
(`todo.seq-read-without-copy`):

- Met: values are shared by reference and updated in place when held once,
  and reading an element or the length of a sequence or text that is kept
  copies nothing at any size measured.
- Partly met, of the runs above that ended the process: `dup` of a
  100,000-element sequence in a loop now stops with `stack-limit` at about
  100 MB resident, and building, sharing and dropping quotations nested
  500,000 deep does not use the native stack. Both hold for
  `firth-vm exec` and `execute_production_program`, which do not write out the
  stack of a run that stopped. Open: `vm-run` and `execute_production` do write
  it out as `Value`s, and that can still exhaust memory (shared values become
  separate copies). It could exhaust the native stack too, until
  `claude/deep-quotations` (below). A limit of memory, which was open here too, is met on Linux
  (`dec.run-memory-limit`).
- The corpus is 208 cases and the planted defects it rejects 18. The generator
  makes texts and sequences, copies them and writes to one of the copies, and
  so also rejects `UnguardedText`; the three per-site defects and
  `SelectedBranchOnly` stay out of its reach.

22 December 2026, branch `claude/vm-speed`:

- The scalar primitives and those that only read a value run without a call to
  their handler, a trap is built out of the way of the loop, and the costs are
  worked out from fewer counters at the end. What a run reports stays the same
  but for one case: when a primitive whose cost takes the total past `u64::MAX`
  fails to allocate, the total goes back to what it was before that primitive,
  where the executor before this branch reported a smaller one.
- Open: that total is still wrong when the primitives before the failed one had
  already cost nearly `u64::MAX` together. The part of the sum past `u64::MAX`
  is lost, so taking the failed primitive's cost back leaves too little. A
  first primitive of cost `u64::MAX - 5`, a `dup`, and then one of cost
  `u64::MAX` that fails to allocate give a total of 3, where the conformance
  executor gives `u64::MAX - 4`. The executor before this branch lost it in the
  same way. No primitive of the default registry costs more than one.
- The corpus is 354 cases and the planted defects it rejects 23. It runs
  with the fast paths and without them. The seeded generator counts how often
  each fast path runs and how each one that is left ends, and fails if one never
  does. A sweep stops every short case of the corpus after each of its
  instructions in turn, on both executors.
- The benchmark reports CPU time where the system gives it, also times `wc`
  and `calc` on a large input, and runs in CI
  (`tools/loop/run_production_bench.py`), as a report with no threshold. On the
  CI machine class the scalar loop, `sum-to` 2,000,000, ran at 99.6 million
  steps a second, and `sum-to` 70,000 at 99.3 million (job 158448281440,
  commit 588347f, 23 December 2026).

23 December 2026, measured and not taken: fused instructions. An integer
literal with a scalar primitive, two quotation literals with `if`, and one with
`dip` ran as one instruction where none of them would stop the run. What was
measured is commit 4e0ede7 (branch `claude/vm-fused`), against dfaaf37, with
the same output length, steps and status:

| Program | Instructions (M) | Change | CPU s | Change |
| --- | --- | --- | --- | --- |
| `wc` | 688 to 450 | -34.6% | 0.711 to 0.494 | -31% |
| `csv` | 1,399 to 1,051 | -24.9% | 1.804 to 1.449 | -20% |
| `json` | 1,548 to 1,192 | -23.0% | 2.022 to 1.702 | -16% |
| `calc` | 1,712 to 1,270 | -25.8% | 0.231 to 0.167 | -28% |
| sorting | 3,576 to 3,067 | -14.2% | 0.570 to 0.487 | -15% |
| maps | 1,561 to 1,189 | -23.8% | 0.195 to 0.162 | -17% |
| scalar loop | 1,547 to 1,022 | -33.9% | 0.144 to 0.088 | -39% |

- Instructions are what `valgrind --tool=callgrind` collects for one run. CPU
  time is the run's own from `/proc/self/schedstat`, the best of five, the two
  commits in turn, at a load of 4 to 5.5. On a machine shared with other work it
  varies by up to half between runs, so the instructions decide.
- `wc` (`examples/io/wc.firth`), `calc` (`examples/tools/calc`) and the scalar
  loop use the library of dfaaf37. Instructions are for 117 kB of text and
  2,001 assignments. CPU time of `wc` is for 1.05 MB.
- `csv` is `examples/tools/csv` at 9dec0ea (branch `claude/csv-tool`), and `json`
  is `examples/tools/json` at cf0d8f1 (`claude/json-tool`), each with the
  `stdlib` of that commit. Inputs are 100 kB and 97 kB for the instructions,
  1.0 MB and 0.97 MB for the time.
- Sorting is not `examples/programs/sort.firth`. It is a program of its own that
  sorts 20,000 integers with `seq.sort`. Maps makes 5,000 puts of decimal keys
  in a `Map Text Int`. Both use the library as it was at d3dd14e, on the branch
  that brought `seq` and `map` to main. Both words have changed since.
- The commits are on GitHub, and d3dd14e and those of the tools `csv` and `json`
  are not in main's history. The commands, the sources of the scalar, sorting and maps
  programs, the generator of the inputs and the raw output are in the
  description of pull request #313.

The change adds about 270 lines to the Rust files of the trusted executor,
planted defects included, and a second place where the limits and charges of
`if` and `dip` are decided. The bar was a quarter fewer instructions on most of
the real programs. Of the six above the scalar loop only `wc` and `calc` reach
it, so the change was not taken.

24 December 2026, branch `claude/deep-quotations`:

- Met: a run that ends with a fault or at its step limit with deeply nested
  quotations on its stack reports it. `firth run` ended with 69 and "stack
  overflow" from about 12,500 deep; at 300,000 it now gives the fault or the
  limit, and 70. A quotation is a value held by a reference
  (`SharedQuotation`), and `export`, comparison, drop and rendering keep what is
  still to do on the heap (`src/runtime/vm/tests/deep_quotations.rs`, on 128 KiB
  of native stack). Quotations in the code of an image, and in a stack that a
  request gives, are still walked by recursion: at most 32 may nest there.
- Met: the conformance executor copied every nested quotation at each step, and
  walked it to learn its usage, so its time grew with the square of the depth. It
  now does neither. The reference runner built the text of a quotation again for
  each one around it, which was a second square; it now writes at the end of one text.
- Open: the answer to `firth run` holds every level, about 100 bytes each, though
  `firth` prints only `"<quotation>"`. The most an answer may have follows from
  the free memory. Where 1/100 of it is the limit, 300,000 deep needs about 3.3 GB free;
  macOS may allow it with less, and a `ulimit` may need more. Past the limit the run
  ends with 69 and `output-too-large`, not with a crash.
- Open: a trace shows the whole stack at each step, so its size grows with the
  depth times the steps, and `firth test --trace` refuses it past 64 MiB
  (`output-too-large`). `src/agent/cli-fixtures/nested-quotations.firth` takes 14 steps
  for a level: 200 deep passes and 300 is refused. At one step for a level it would be
  about 1,000 deep.
