# Cheaper `if` (design study, 22 December 2026)

Coordinator: option (b2) is chosen. It starts from main after quotation-parameters, generic-words and primitive-keys have merged.

## Recommendation

Do (b), in a stronger form than the todo describes. Do not pass captured locals to the branches; erase both branches of `[ a ] [ b ] if` in place.

**The rule.** Erase each branch from the real tracked stack that is left once the condition is taken, so locals stay where they are.
- A branch starts by dropping the locals that neither it nor the code after the `if` uses. It moves a local at its last use and copies it otherwise.
- `after` for a branch is the rest of the block plus the enclosing `after`.
- Both branches must end in the same abstract stack. If locals that are still live sit in different positions, moves are added at the end of a branch. This happens only when something after the `if` still uses a local, so it never breaks a tail call.
- Both branches become literal quotations with no captures. Closures remain only for quotations that really are values: callbacks, results, and `dip`/`call` bodies until the follow-up.

**Why this one.**
- It is the only option that removes the work rather than hiding it, so kernel cost, the reference interpreter, the conformance VM and the production VM all gain.
- It needs no change to the kernel, Γ, the target format, the lowering, the simulation theorem or the VM.
- It also lets a `World^linear` local be used once in each branch. Today that is refused (I checked: `firth.linearity.copy`).
- Per the PR-6 design, `caseOf` returns an Int, so `match` can lower to nested `if`s and get the same benefit.

**Not (a).** It works and is slightly cheaper per byte in instructions than (b) alone, but it leaves the kernel cost as it is and adds about 250 lines to the unproved executor. On top of (b) it saves only 12% more instructions, with no reliable time gain.

**Not (c).** After (b) it could save at most two steps per `if` (17% of wc's steps), at the price of a new opcode, format, semantics and proof cases.

**When.** Land it after quotation-parameters, generic-words and primitive-keys, as one PR based on the merged Erasure.lean. claude/shared-values does not need to wait for it.

## Measurements

All work was in /tmp/claude-0/s/999619846698/scratchpad/rev-shared-if (export of 89ad60c). I did not edit, build in or commit to the worktree; I only copied its built `firth`, `firthCompile` and `firthElaborate` binaries. The machine was loaded (load average about 20), so times are on-CPU time, best of 3. Step, instruction and allocation counts do not depend on load.

**How (b) was prototyped.** Not by hand on one loop: `work/inplace.py` is a small eraser that applies the in-place rule to the whole of wc.firth, decimal.firth and sieve.firth. The generated bodies replaced the compiled ones.
- The real Lean checker and compiler accepted them (`firthCompile` without a source envelope, which rechecks every body): 14 of 14 words for wc, 9 of 9 for sieve.
- The patched wc gave the expected output on standard input, on several files, and with a missing file (exit status 1).
- The rule is NOT implemented in Lean yet.

**How (a) was prototyped.** A load-time fused `IF` in my copy of `production*.rs`, about 250 lines, which falls back to the original instructions whenever a fault or limit is possible. In a release build, 140 of 141 library tests pass, including the 2 x 2,000-case fuzzer against the conformance executor and the planted defects (mutant runs take the unfused path). The one failure is the 32-byte `ProdFrame` size assertion, because I added a field for the trap position.

**Step classes, compiled `counts` of wc, 2,000 bytes, 225,296 steps:**

| Class | Steps | Share |
| --- | --- | --- |
| compose | 31,383 | 13.9% |
| quote | 31,383 | 13.9% |
| pick/roll directly before a quote | 31,383 | 13.9% |
| PUSH_CAPTURE | 21,376 | 9.5% |
| PUSH_QUOTE | 19,381 | 8.6% |
| IF | 9,689 | 4.3% |

The first five are 60% of all steps, which confirms the todo. For sieve at n = 20,000 (2,491,133 steps) the same five are 59%: compose 13.8%, quote 13.8%, shuffles before a quote 13.8%, PUSH_CAPTURE 9.9%, PUSH_QUOTE 7.7%.

**wc `counts`:**

| | base | (a) | (b) | (a)+(b) |
| --- | --- | --- | --- | --- |
| steps, 2,000 B | 225,296 | 225,296 | 114,094 (-49%) | 114,094 |
| kernel cost, 2,000 B | 203,920 | 203,920 | 114,094 (-44%) | 114,094 |
| instructions per extra byte (callgrind) | 40,300 | 15,000 (-63%) | 16,200 (-60%) | 14,200 (-65%) |
| CPU time, 1,016,666 B | 5.73 s | 2.77 s | 2.28 s | 2.48 s |
| allocations, 300 B / 2,000 B | 22,309 / 130,406 | 3,496 / 3,496 | 7,526 / 7,526 | 7,613 / 7,613 |

- The (b) and (a)+(b) times are within noise of each other.
- (a) and (b) both allocate nothing per byte, which meets the todo's "Done when". What remains is loading the image.
- Whole `firth-vm exec` of wc on the same file: 7.7 s user before, 2.5 s after (b).

**Sieve (prime-count):**

| | base | (a) | (b) | (a)+(b) |
| --- | --- | --- | --- | --- |
| steps, n = 200,000 | 26,203,114 | same | 13,018,734 (-50%) | 13,018,734 |
| kernel cost | 23,606,739 | same | 13,018,734 (-45%) | 13,018,734 |
| CPU time | 1.47 s | 0.60 s | 0.43 s | 0.50 s |

Allocations at n = 1,000 / 2,000: 62,128 / 125,411 before, 2,796 / 2,797 after (b).

**(c), calculated, not built.** After (b), `PUSH_QUOTE PUSH_QUOTE IF` runs 9,689 times. One branch instruction would remove at most 19,378 of 114,094 steps.

**What is left after (b).** About 280 machine instructions per step, mostly in `step`, the run loop and `outputs_valid`. Dispatch is the next target, and is a separate todo.

## Options

- (a) Load-time fusion in the production executor.
How: at load, run symbolically over the longest run of pick/roll/dup/swap/quote/compose/PUSH_QUOTE that ends at IF, and precompute for each branch which stack slots to gather and which body to enter. At run time take the fast path only if the condition is a Bool, every copied or captured value is many, and the step, stack and frame limits cannot be reached inside the run; otherwise execute the original instructions one by one. Charge the original steps plus the chosen branch's PUSH_CAPTUREs (which add no kernel cost), and add their number to the trap pc.
Changes: production*.rs, target-spec.md, tests with planted defects. No proof, pin or recorded cost changes.
Conflicts: claude/primitive-keys also edits production.rs and production_run.rs. It would also have to follow claude/shared-values.
Gain: wc instructions per byte -63%, CPU 5.73 to 2.77 s. Kernel cost and steps unchanged, so step limits, recorded costs and the reference and conformance executors gain nothing.
Verdict: exact and feasible, but a special case in unproved code that recognises what erasure should not emit. Largely redundant after (b).
- (b1) Pass the union of both branches' locals on the stack and rebind them in each branch (the todo's wording).
Changes: erasure only.
Gain: removes the closures, but still moves every local to the top before the `if` and the condition above them, although in these loops they already sit just below it.
Verdict: (b2) supersedes it, so it would be redone.
- (b2) RECOMMENDED: erase both branches in place on the tracked stack.
Changes: a new `ErasureRel` constructor and its case in `eraseSubjectWithProof`; `liftCaptures` leaves the two literal quotations of an `if` alone; new per-branch linear diagnostics. The kernel, the primitive profile, `Lowering*.lean`, `TargetSemantics`, the image format and the Rust VM do not change, and `compileWords_correct` applies as it stands.
Pins: every exported body in which an `if` branch captures a local, their digests, the records of the proofs that cover them, and the inventory corpus pins.
Proofs to redo: the step proofs for `abs`, `gcd`, `core.min-int`, `core.max-int`, and the inventory allocator (Allocate.lean 561 lines, DupScan.lean 520 lines, then the Host and Imported proofs that build on them). The `sum-to` and `divmod` bodies capture nothing in an `if` and should not change.
Recorded costs: the proved bounds are upper bounds, so they stay true wherever the new cost is no higher. `batchCost` and `run_cases.cost_bound` must change together if tightened (`check_cost_bound.py`).
Conflicts: direct with claude/quotation-parameters and claude/generic-words, which rewrite much of Erasure.lean (anchored quotations, closure seeds, new `StackEntry` fields). Small with claude/primitive-keys (6 lines of Erasure.lean, but it regenerates every export and record).
Gain: steps -49% to -50%, kernel cost -44% to -45%, CPU -60% (wc) and -71% (sieve), no allocation per turn.
- (c) A target branch instruction or superinstructions.
Changes: a new opcode and image format, decoder, validator, conformance and production executors, `Target.lean`, `TargetSemantics.lean`, a `CodeRel` constructor relating one instruction to several atoms, a simulation case with several interpreter steps, target-spec section 3, and every affected body digest. It breaks the one-instruction-per-atom correspondence that `Compile.correspond`, the debug locations and the source spans rely on. To report the same kernel cost it must charge for all the atoms it replaces.
Conflicts: claude/primitive-keys (VM encoding, spec), claude/world-compiler (simulation).
Gain: as a fix for closures, about that of (a), with much more proof work. After (b), at most 17% of wc's steps.
Verdict: reject. If it is ever wanted, the production executor can fuse `PUSH_QUOTE PUSH_QUOTE IF` at load, which my prototype already does after (b).
- Cheaper closures (the todo's second candidate: captures stored inline).
Gain: not measured. It keeps every step and saves less than (a), which removes the closures altogether.
Verdict: only worth revisiting for real callbacks, once programs that use them are profiled.

## Plan

- Now: let claude/shared-values land as it is. Replace the first candidate fix in `todo.if-closure-cost.md` with the in-place rule and these measurements. Correct the note in the coordinator's design answers (K7) that no erasure change is expected: that holds for copied bytes, not for steps.
- Wait for claude/quotation-parameters, claude/generic-words and claude/primitive-keys to merge, then branch from main. The pins are then regenerated once, on the final bodies.
- Write a short decision record: erasing `if` in place changes the kernel term and cost of existing programs, and accepts a linear local used once in each branch. It must name the easier option rejected (a) and what that would have cost. No kernel or primitive-profile approval is needed.
- Erasure.lean, recognition: match the consecutive items `quotation, quotation, atom "if"` in `.items` and `.localBody`, and keep `liftCaptures` from closing those two quotations over locals. An `if` whose branches are not both literal quotations keeps today's path.
- Erasure.lean, the rule: add `ErasureRel.branches`. Take the condition off the tracked stack; erase each arm from that same state with `after := rest :: after`; drop dead locals at the start of each arm; join the two final states. Write the arm erasure over a list of arms.
- Join rule: same depth, same locals in the same positions (moves added at the end of an arm if a live local differs), equal usage. Keep an effect only if both arms agree; `exact` only if both are; `untracked`, `inexact` and `anchoredRan` if either is. Thread `nextId` through the arms so local identities stay distinct.
- Semantics to hold, each with a test:
- Only the chosen branch runs, and a call written last in it stays a tail call.
- A many local's last use is a move, so sequence writes stay in place (the copied-bytes tests must still read 0).
- Each linear local or World is consumed exactly once on every path: used once in both arms, or in neither and then left for later code. Used in one arm only, or in an arm and again after, is refused, naming the arm.
- A World taken by a branch is moved on the stack and never captured, so the target's refusal of linear branches is not reached and `WorldCaptureAt` does not arise from it.
- An `if` given a computed linear quotation still faults.
- Faults keep their code and come from the same operation, although pcs, step counts and any stopping stack change.
- Keep one accepting path. If in-place erasure refuses, use today's branch account only to word the diagnostic, never to accept the program by building closures. Show on every program in the repository and in `check_locals_erasure.py` that nothing accepted before is refused.
- Tests: extend `check_locals_erasure.py` (whose expected values come from its own evaluator, not the compiler) with different locals in each arm, locals live after the `if`, nested `if`s, and World programs. Add a check that an exported `if` with literal branches contains no `quote`, and a cost check that no corpus word costs more than before. Planted bugs: skip the drop in one arm, swap two live locals at the join, treat a last use as a copy, accept a linear local used in one arm.
- Regenerate in the AGENTS.md order (build, kernel exports, spec corpus, build, proof records). Redo the listed proofs; start with `abs` and `core.min-int` to get the pattern, then `gcd`, then the allocator. Keep the existing cost bounds unless tightening is cheap, and change the Lean and host bounds together.
- Measure again with the real compiler: steps per byte and time on 1 MB for wc, sieve at two sizes, allocations at two sizes. Record the figures and close the todo. Update the agent guide and getting-started passages on linear locals in branches, and say in the PR that this changes the S7 eval's input.
- Follow-up PRs: (1) the same in-place rule for a literal `[ ... ] call` and `[ ... ] dip`, which removes most of the source programs that capture a World and so narrows `todo.compiler-linear-captures`; (2) a todo for dispatch cost in the production executor.

## Risks

- The proofs are the main cost. The allocator's step-by-step proofs (over 1,000 lines) follow the exact exported body and have to be redone. I have not tried any of them, so I cannot say how long this takes.
- The in-place rule exists only as my Python prototype on a subset of the language. It does not cover anchored quotations, unknown quotation effects, `call`/`dip` with captures, or a join where live locals differ (it asserts instead). The first Lean version may turn up cases there, mainly in the interaction with claude/generic-words.
- Some words could cost more. When locals that are live after the `if` sit on top of values the branches take from below, each such operation is wrapped in `dip`, where today the whole `if` is wrapped once. Running the whole `if` beneath locals that neither branch mentions avoids this. The corpus cost check must confirm it. My estimate that each captured local costs no more than today is an argument, not a proof.
- Erasure has no theorem that it preserves meaning: `erase_sound` says only that the output satisfies the erasure relation. A wrong drop or a swap of two locals of one type would still type-check, so the independent expected results and planted bugs carry the weight.
- Diagnostics will shift. Branch errors now rest on the inferred effect of a closed quotation, and many exact messages are pinned in tests. The agent-facing wording should stay the same unless it improves.
- Accepting a linear local in both branches widens the language. The type checker accepted the World-taking branches I tried, but new positive and refused cases are needed before the docs claim it.
- If (b) is started before the three open branches land, it conflicts across Erasure.lean and every export and record, and the pins are regenerated twice. If those branches stall and wc's speed is needed sooner, (a) is a tested stopgap, but it would then probably be removed.
- The times come from a busy machine and small samples. Rely on the step, instruction and allocation counts; re-time on a quiet machine before quoting seconds in the todo.


## To carry into the cheaper-if PR (from review of #284)
- todo.if-closure-cost "Done when": name the decision record, the redone proofs and pins, and tests with independent expected results.
- todo.diffharness-text: `text.from-bytes` takes a Seq Int, not a text.
