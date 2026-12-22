# Making the production VM faster (measurement and design, 22 December 2026)

## Summary

- **R4's first target is already reached on this machine.** The scalar loop runs at about 33 million steps a second of CPU time on the unchanged VM (17.0 M steps in 0.507 s). R4 asks for 20 million on the CI machine class. CI does not run the benchmark, so that number is still not measured. The row's text (3 million) is from df11e2c, before the production executor.
- **The target is not what makes programs slow.** JSON takes 126 steps for each byte and CSV 109. At 20 M steps a second that is 6.3 s and 5.5 s a MB, with the target met.
- **In-place `if` removes 36 to 42% of the steps of the three tools and most closures.** On those images the unchanged VM needs 4.1 s (CSV, 1 MB), 5.0 s (JSON, 1 MB) and 8.2 s (inventory, 60,000 orders).
- **A prototype of four small changes halves that again**: 1.9 s, 2.7 s and 3.8 s, with the same results, faults, steps and cost in every check run. It is safe Rust and changes neither image format, kernel nor Γ.
- **Start-up is the compiler, not the VM.** `firth check` of `csv` takes about 0.7 s of CPU; the VM's decode, checks and load take about 10 ms.

Recommendation: land changes 1 to 4 below as two PRs, run the benchmark in CI, and correct the R4 row. Then choose between change 7 and fewer steps from the compiler and library by measuring again.

## What was measured, and how far to trust it

- VM: `src/runtime/vm` at 7fd68a2, the same source as at 4ea6f21. Release profile of the crate.
- "New" images: compiled by a copy of the `firth` in the if-in-place worktree, taken while nothing was building there. It is 7fd68a2 plus that author's uncommitted edits. "Old" images: `firth` at 4ea6f21.
- Programs: `csv`, `json` and `inventory` from their branches with those branches' `stdlib`; `wc` and `sieve` from the repository; `scalar`, `sorting` and `maps` are small programs of mine.
- Harness: a scratch crate that loads the captured image and runs it with a scripted host in memory. It counts allocations, which adds a little time. CPU is this process's on-CPU time from `/proc/self/schedstat`.
- Machine: 4 shared cores, load average 4 to 20. **Times are the best of 2 to 5 runs in a session, best over sessions.** The worst run in a session was often 1.2 to 2 times the best, and the same binary was up to 1.5 times slower in a busier session. Treat a time difference under 30% as nothing.
- Steps, cost and copied bytes are exact. Allocations are exact to a few. Instruction counts are from callgrind on inputs of about 100 kB and do not depend on load. `perf` is not installed.

## Baseline

New images, unchanged VM. Allocation bytes are those requested; "copied" is `copied_bytes`.

| Program | Steps | CPU, s | M steps/s | Allocations | Bytes allocated | Copied |
| --- | --- | --- | --- | --- | --- | --- |
| scalar loop, 1 M turns | 17.0 M | 0.51 | 33 | 1.00 M | 48 MB | 7 B |
| sieve, n = 200,000 | 13.0 M | 0.34 | 38 | 28 | 25 kB | 5 B |
| wc, 1 MB | 57.0 M | 1.67 | 34 | 2.00 M | 97 MB | 17 B |
| CSV, 1 MB, 200 groups | 109.2 M | 4.1 | 27 | 5.95 M | 313 MB | 2.5 MB |
| JSON, 1 MB of records | 128.5 M | 5.0 | 26 | 7.84 M | 398 MB | 0.8 MB |
| inventory, 60,000 orders | 216.4 M | 8.2 | 27 | 13.7 M | 699 MB | 2.2 MB |
| `seq.sort`, 20,000 Ints | 26.4 M | 0.83 | 32 | 0.70 M | 44 MB | 1.1 MB |
| 5,000 map puts, Text keys | 10.6 M | 0.44 | 24 | 0.38 M | 21 MB | 47 kB |

- A map put is 1,826 steps and about 78 µs, averaged while the map grows to 5,000 entries (the loop without the put is subtracted). The 0.3 to 0.4 ms in the task came from other sizes and the old erasure; I did not reproduce it.
- Old images, same VM: CSV 186.7 M steps and 11.7 s, JSON 216.1 M and 16.2 s, inventory 337.7 M and 18.9 s, wc 113.6 M and 6.5 s, sieve 26.2 M and 1.1 s. This agrees with the authors' figures.
- In-place `if` takes CSV's allocations from 86.7 M to 5.9 M.

## Where the time goes

About 245 machine instructions a step for CSV and JSON. A scalar primitive costs far more than a push.

**By kind of instruction.** Steps are for the whole run; the second pair is the share of machine instructions, callees included. Instructions the compiler merged between arms fall under "shared", so small arms are understated.

| Kind | CSV steps | JSON steps | CSV instr. | JSON instr. |
| --- | --- | --- | --- | --- |
| `PRIM` | 22% | 21% | 44% | 44% |
| run loop | | | 14% | 14% |
| shared entry and exit of `step` | | | 16% | 16% |
| `IF` | 5.5% | 5.0% | 6.9% | 6.4% |
| `DIP` | 5.2% | 4.5% | 5.5% | 4.8% |
| `ROLL` | 13% | 11% | 3.4% | 3.0% |
| `PUSH_QUOTE` | 16% | 15% | 3.1% | 2.9% |
| `CALL_WORD` | 7.5% | 8.2% | 2.4% | 2.7% |
| locals (`PICK`, `DUP`, `SWAP`, `DROP`) | 21% | 24% | 1.4% | 1.9% |
| closures (`QUOTE`, `COMPOSE`, `PUSH_CAPTURE`) | 0.2% | 0.4% | 0.3% | 0.7% |

**By cause.** Every machine instruction is given to one cause by its inlined call chain. The map program and the inventory are within 2 points of these, except where noted.

| Cause | CSV | JSON |
| --- | --- | --- |
| dispatch: the arms of `step`, its prologue and moving its result | 19.2% | 18.9% |
| dispatch: fetch, end-of-range test, moving `pc` in `run` | 11.0% | 11.2% |
| primitive handlers | 13.8% | 13.7% |
| checking operand and result types of primitives | 8.4% | 8.2% |
| calling a primitive (context, error mapping, `Rc` of its definition) | 8.0% | 7.9% |
| copying inputs so a failed primitive can be undone | 5.5% | 5.9% |
| frames: making, saving, leaving, tail test | 7.3% | 7.1% |
| dropping values | 6.9% | 7.0% |
| stack depth, room and usage checks | 5.5% | 5.5% |
| step and cost accounting, with the step limit | 5.1% | 5.2% |
| allocator | 4.9% | 5.6% |
| cloning values and reference counts, outside the rows above | 1.2% | 1.1% |
| image decode, checks and load (on 100 kB) | 0.8% | 0.9% |

- **`prim =` on Ints allocates once per comparison**, as reported: `same_data` puts its first pair in a `Vec`. That is 3.6 M of CSV's 5.9 M allocations and nearly all of the scalar loop's. Its handler is 358 instructions a call, against 136 for `<`; the two together with allocation are 4.8% of CSV before the plumbing.
- `node.get` is 9% of the map program's steps. Its handler is 179 instructions, partly a byte comparison of type names (`Arc<str>` compares contents).
- `text.at` is 139 instructions plus the plumbing. Reading text is no special cost; it is an ordinary primitive called very often.
- Reference counts and closures no longer matter on their own. `Roll` moves a few values and is cheap.
- Nothing stands out inside a step. The profile is flat, so the gain is in doing fewer things for each step.

## Design

Changes 1 to 4 are built in a prototype (`/tmp/claude-0/s/999619846698/scratchpad/vmperf/vmspeed-prototype.diff`, about 330 added lines). It is not a product patch. Gains are callgrind instructions on the 100 kB inputs, each change on top of those before it.

| Step | CSV, M instr. | JSON, M instr. |
| --- | --- | --- |
| unchanged | 2,732 | 3,047 |
| + 1, 2: errors, inlining, accounting | 2,298 (-16%) | 2,555 (-16%) |
| + 3: primitives with their own path | 1,448 (-31%) | 1,604 (-31%) |
| + 4: fused `if` | 1,200 (-9%) | 1,348 (-8%) |
| + 4: fused `dip` | 1,077 (-4%) | 1,228 (-4%) |
| + 4: literal then scalar primitive | 1,035 (-2%) | 1,180 (-2%) |
| all | -62% | -61% |

Percentages are of the unchanged VM. The times below come from two builds that differ only in the `ok_or_else` correction under change 1. The map program falls by 58% and the scalar loop by 77%.

| Program | CPU before, s | Prototype, s | Gain | Prototype M steps/s |
| --- | --- | --- | --- | --- |
| scalar loop | 0.51 | 0.10 | 5.1x | 171 (102 and 73 in busier spells) |
| sieve | 0.34 | 0.14 | 2.5x | 94 |
| wc, 1 MB | 1.67 | 0.43 | 3.9x | 134 |
| CSV, 1 MB | 4.1 | 1.9 | 2.2x | 58 |
| JSON, 1 MB | 5.0 | 2.7 | 1.9x | 48 |
| inventory, 60,000 orders | 8.2 | 3.8 | 2.1x | 56 |
| `seq.sort` | 0.83 | 0.44 | 1.9x | 60 |
| a map put | 78 µs | 41 µs | 1.9x | 47 |

With the real `firth-vm exec`, start and I/O included (user time, best of 2, busier session): CSV 5.3 to 2.3 s, JSON 6.2 to 2.7 s, with byte-identical output. Allocations fall to 2.4 M (CSV) and 3.6 M (JSON), and to under 60 for wc.

### 1. A small error, and one loop

- Attacks: moving a large `Result` out of `step` and entering and leaving it, part of the 30% that is dispatch.
- `Halt` holds a `VmError` and a location by value. Box them, build them in a function marked cold, and inline `step` into `run`. Each arm moves `pc` itself, so the second match on the instruction goes.
- Must not change: which error, which location, and the stack at that point. The code that finds them is not touched.
- Risk: low. One trap found by profiling: `ok_or(trap)` builds the box even when there is no error. Use `ok_or_else`.

### 2. Accounting that counts only what differs

- Attacks: 5%.
- Today each step adds to `steps`, `total` and `kernel`, two of them saturating. They are functions of fewer counters: `total = steps + word entries + extra` and `kernel = steps - capture pushes + extra`, where `extra` is a primitive's cost less one (always 0 in the default registry). Count steps, word entries, primitives, capture pushes and `extra`, and work the rest out for the report.
- This gives the same numbers unless a total passes 2^64, where today's saturate. A registry with such costs is only possible through the library API. The PR should say so, or keep a saturating path for `cost != 1`.
- The step limit is still tested once per dispatched instruction, so a run stops at the same step.

### 3. A path of their own for common primitives

- Attacks: most of the 44% in `PRIM`: plumbing, type checks, undo copies and the handler. Largest gain for its risk.
- At load, a primitive whose handler is the default registry's own (the test `prim_guard` already makes) gets a specialised instruction: arithmetic, comparison, `=` on Int, `and`, `or`, `not`, `text.len`, `text.at`, `seq.len`, `seq.at`, `node.case`, `node.get`.
- Its arm looks at the top of the stack. If the operands have the right form and the operation succeeds, it writes the result in place and counts. **For anything else it touches nothing and runs today's `run_primitive`**, so every fault, location and undo stays in one place.
- Compare type names by pointer first, contents second.
- The result type is not checked again: it follows from the fields having been checked by `node.make`, `node.put` and the image checks. That argument belongs in a comment and a test.
- Also fix `data_eq` itself, so `=` on Bool, Text and one-level values does not allocate: compare the first pair before making the `Vec`. The conformance executor shares that function, so it must stay the same function of its inputs.
- Next, not built: `node.make`, `node.put`, `seq.push`, `seq.set`, `=` on Text, `text.lt`, slices. In the prototype the primitives still on the old path are 1.5% of CSV's steps and 9.8% of its instructions.

### 4. Common sequences as one dispatch

- Attacks: dispatch, stack checks and frames, 43% together.
- At load, the first instruction of a sequence is replaced by one that does the work of all; **the others stay where they are, so no `pc`, trap location or tail test changes.** There are no jumps into a range.
  - two capture-free quotation literals, then `IF` (15 to 16% of CSV's and JSON's steps)
  - a capture-free quotation literal, then `DIP` (9 to 10%)
  - an integer literal, then arithmetic or an integer comparison
- The arm first tests that nothing can stop inside the sequence: enough steps left for all of it, room on the stack for its highest point, a frame free, operands of the right form. Then it charges the same steps and cost. **If any test fails it runs only the first instruction as today**, and the rest follow one at a time. So a step, stack or frame limit stops at the same step with the same stack.
- One difference to accept: a sequence that never pushes its quotations never grows the stack for them, so an allocation failure at that exact point can no longer happen.
- Next, not built: `PICK` with `text.len` (1.6% of CSV's triples), `PICK PICK text.at`, and a comparison with the fused `if`. These also save a reference count each way.

### 5. Read a field or an item without a clone when its holder is held once

- Attacks: part of dropping values (7%) and cloning (1%). Small, and not measured.
- `node.get` on a node held once can take the field out instead of cloning it and dropping the node. `match` on a value used once does this for every field, but only the last read holds it once.
- Risk: low; same results, `copied_bytes` unchanged.

### 6. Fewer steps from the compiler

- `todo.literal-call-in-place` (in the if-in-place worktree, not merged) would erase `[ ... ] dip` in place. A literal and its `DIP` are 9 to 10.6% of the tools' steps, which bounds what it saves directly. Change 4 already takes most of their time, so the two overlap.
- This does change steps and cost, so it touches exports, pins and proofs. It should stand on its cost gain, not on VM time.

### 7. Straight runs compiled once at load (the next big step, only if needed)

- Attacks: what is left after 1 to 4, where dispatch and the arms are still about a third of 93 instructions a step.
- Between two control transfers the depth of the stack relative to its start is known. At load, turn such a run into operations that name their operands by stack position, so `PICK`, `ROLL`, `SWAP` and `DUP` before a primitive (30 to 35% of steps are shuffles) become operands and not moves. Check depth, room and steps once for the run, and charge once.
- Keep the original code. When a check fails or an operation meets something unusual, the state must be put back to an instruction boundary and the original code run. That needs a rule for each operation and is the real work.
- **Expected: another 1.5 to 2 times. This is my estimate, from the instruction counts; nothing was built.** Medium to high risk, several hundred lines in trusted, unproved code.

### Tried or considered, and not recommended

- Link-time optimisation with one codegen unit: no difference beyond noise, in either direction, on either VM.
- Cheaper closures: under 1% of steps in the tools after in-place `if`.
- Frames without allocation: they already are. The frame stack is a reused `Vec` of 32-byte records.
- Smaller values: a slot is 16 bytes and scalars are inline.
- `unsafe`: the crate forbids it, and no change here needs it.
- A new opcode, image format or primitive: none is needed for R4's target. Searching a text for a byte as a primitive could remove many of CSV's steps (its README puts the byte loop at about 67 steps a byte before in-place `if`). I did not measure it, and it changes Γ, so it is a language decision with its own reasons.

## What must stay the same, and how to test it

Must not change: final stack and output, status, trap code, location, the stack a fault or limit reports, `steps`, `total`, `kernel`, `word_entries`, `primitives`, `io_ops`, `copied_bytes`, the meaning of the three limits, tail calls keeping the frame count, no native recursion, and 32-byte frames. The conformance executor stays as it is and remains the oracle.

Existing tests run on the prototype: all 179 library tests pass, among them the corpus, the seeded fuzzer, all planted defects and the test that every conformance run is cross-checked. So do the 49 tests in `tests/{production,tail_calls,exec,memory,bounds}.rs`. Clippy, the formatter, the other integration tests and the no-std build were not run.

New tests to add:

- **Every limit, one by one.** Run a program with each step limit from 0 to its length, and each small stack and frame limit, and compare the whole report. I did this against the unchanged VM on seven runs of `csv`, `json` and `wc`: 33,195 limited runs, no difference. In the product, compare with the conformance executor (steps only, since it has no such stack or frame limits) and with the same executor with fusing off.
- **Planted defects**, each rejected by at least one test. Three were tried against the check above, and each was found: the fused `if` reserves one stack place too few (1 run of 6,768 differs, so only the stack-limit sweep finds it), it charges two steps, and it leaves the caller at the wrong `pc`. Add:
  - the fused `if` takes the wrong branch, or ignores the frame limit
  - the fused `dip` loses the restore on a tail call
  - a fast primitive accepts an operand of another declared type or element type, wraps on overflow, or leaves operands behind on a fault
  - a primitive replaced in the registry still gets the default's fast path
  - cost is wrong for a primitive of cost 2, and for capture pushes
- The fuzzer must generate the fused sequences, and declared values, with their faults; count how often each fused arm and each fallback ran and fail if one is zero.
- Old mutants sit in arms that fusing now bypasses. They all still fail today; keep a run with fusing off so that they keep testing something.

## Can R4 be reached by interpretation?

Yes, and by the row's own measure it probably has been. The scalar loop ran at 33 M steps a second on the unchanged VM with new images, and at 23 M with old ones. `todo.vm-production-executor` records 28 to 32 M for the repository's own loop on 16 December. `production_bench` measures wall time: under today's load it gave 12 to 16 M for that loop unchanged and 40 to 53 M with the prototype.

What is open for the row:

1. The number on the CI machine class: run `production_bench` in CI and report it. I did not push, so I have none.
2. The bench should report CPU time as well, and include a tool on 1 MB.
3. The row's evidence text is out of date.

A target for users would be more honest in seconds a MB. With the prototype, CSV is 1.9 s and JSON 2.7 s a MB. With change 7 I would expect about 1 to 1.8 s. **Under 0.5 s a MB is not reachable by interpreting today's step counts**: it needs about 220 to 260 M steps a second on mixed code. That takes fewer steps (library, compiler or a primitive) or native code. Changing the target needs a decision record; I do not propose one here.

## Start-up

For `csv`, on the quieter machine, user CPU:

| Part | CPU |
| --- | --- |
| `firth` process, no work (`firth --version`) | 0.05 s |
| `firth check` in all | 0.7 s |
| `firth run` up to handing over the image | 0.8 to 1.0 s |
| VM: decode, checks, load, exit | about 0.01 s (44 M instructions) |

- The 1.8 s in the task was measured under heavy load. I saw 0.8 to 1.0 s.
- In the VM: decoding with its checks is 50% and loading 45%. Loading validates the image again. SHA-256 alone is a third. Not worth work now.
- In `firth check` (3.5 G instructions), shares with callees included: the compile stage is 58% and elaboration 29%. **Inside the compile stage the source is elaborated a second time to verify the first (`verifySource`, 29%).** The two stages speak JSON in one process: parsing it is 13%, scanning it for repeated members 9%, printing 6%, decoding 4%, about a third in all. Reference counts and freeing are a large part of everything.
- What the rest takes: `firth build` (`claude/firth-build`) removes all of it for a program built once, leaving about 0.06 s if started through `firth`. For a first run, passing values instead of JSON between the stages would save about a third. Not elaborating twice would save up to 29%, but that check is there on purpose and dropping it is a trust decision. Both together might give 0.3 to 0.4 s. Neither was tried.

## Order of work

1. Changes 1, 2 and 3 in one PR, with the limit sweep and planted defects. About three quarters of the instructions saved.
2. Change 4, with the sweep over stack and frame limits.
3. `production_bench` in CI, with a 1 MB CSV and JSON run, and the R4 row corrected.
4. The primitives left in change 3, then 5. Profile again.
5. Change 7 only if the tools are still too slow and fewer steps are not on offer.
