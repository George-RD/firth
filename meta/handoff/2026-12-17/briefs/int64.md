# Brief: the reference runs under the checked 64-bit registry (section 7)

You are the implementing agent for one PR in `George-RD/firth`. Work in
your own worktree. Branch `claude/checked-int64-reference` from
`origin/main`, which contains #271 ("Kernel typing with row
instantiation", 2048cd1) and #272 (287aa7d).

Ownership: you own `src/interpreter/`, `src/compiler/`, `src/proofs/`,
`src/diffharness/` and the pins for this change. A separate rule-1 PR
(S1 back to Met) owns `docs/roadmap.md` until it merges; make your S5-row
edit (item 8) last, after `git fetch origin main` shows that PR merged,
then merge `origin/main` into your branch. #273 (type trees, elaborator)
and #267 (the firth command, `src/agent/Firth/Cli/`) are open: do not
edit their files; if you must touch `src/agent/` or `src/elaborator/`,
report it before doing so.

## What is approved, and by whom

`meta/decisions/int64-arithmetic.md` (`dec.int64-arithmetic`) is accepted
with its option 2, all of it as that record lists it, by
`dec.real-software-direction` section 7 (read both whole). Option 2 is
the plan; this brief does not change it. If you find that an item cannot
be done as written, stop and report it rather than narrow it (rule 2).

In short, option 2 is:

1. `seq-int.len` and `seq-bool.len` join the checked set of
   `int64Gamma` (`Int64Checked` today covers `+`, `-`, `*`, `div`, and
   since #268 also `text.len`). They fault on a length of 2^63 or more and
   are declared `faults := true`.
2. Progress for that registry: `int64Gamma_primitivesWellFormed` and
   `int64Gamma_progress` re-proved, with the faulting set stated by
   `int64Gamma_faults_iff` (the checked `len` primitives added). The
   mutant theorem (`int64GammaUnflagged_not_total`) still holds or is
   extended so that dropping the new flags is caught.
3. The reference runner (the registry the toolchain's reference runs use;
   find where `adapterGamma` is chosen for runs, for example in
   `src/compiler/Firth/TargetRun.lean`, the reference-run executables and
   `src/agent`) switches to the checked registry, with a Gamma version
   bump to the next free version on `main` (Text took 0.9; check
   `Gamma.version` on main), so an old request is refused rather than run
   differently.
4. The reference runner refuses integer literals and starting-stack values
   outside the signed 64-bit range, as the target already does
   (`firth.compile.unsupported-literal` for source literals; the request
   check in `TargetRun.lean` for starting values). Test both refusals.
5. The harness's `expected-portable-overflow` category
   (`src/diffharness/harness.py`, `tools/loop/test_diffharness.py`) is
   retired or folded into `expected-trap`, with its planted-bug tests
   kept. Overflow then needs matching stacks, costs and traces up to the
   fault on both hosts, as a zero divisor does.
6. `adapterGamma` is kept in `ProofRecords.allowedGammas` or retired, so
   existing records under either registry stay sound. Say which and why.
7. The contracts recorded under `int64Gamma` are revised and re-proved.
   The two allocator contracts gain a precondition that their sequences
   are shorter than 2^63 elements (approved in section 7). Update the claim
   text in `src/proofs/contracts.json`, re-prove in `src/proofs/Inventory/`,
   regenerate `src/proofs/records.json` with
   `tools/loop/update_proof_records.py`. Only after those proofs pass does
   the `LenOverflowAt` exception leave `compileWords_correct`
   (`src/compiler/Firth/LoweringSimulation.lean`), `TargetHolds` and the
   target theorems (`src/proofs/Inventory/Target.lean`,
   `ContractTarget.lean`, `LoweringPrimitives.lean`), which then keep only
   the call-depth bound as an exception. Removing that exception is part
   of the PR, not a follow-up.
8. In the same PR, the S5 row of `docs/roadmap.md`: only the sentence that
   says what the recorded contract assumes ("assumes nothing about the
   stock or the quantities", and the target sentence that names "the
   length of a sequence of 2^63 or more elements") changes, citing
   `dec.int64-arithmetic` and `dec.real-software-direction` section 7. No
   status cell moves and nothing else in the row changes. This is the one
   roadmap edit allowed here, and section 7 approves it.
9. The S7-input wording in `docs/getting-started.md` that describes
   overflow or the reference's unbounded integers changes to match. This
   file is an S7 eval input (AGENTS.md "The S7 eval"): say so in the PR
   body. #267 (the firth command) also edits `docs/getting-started.md` and
   `examples/programs/cases.json`. Do those two files last: before you
   touch them, `git fetch origin main` and merge `origin/main` (merge, not
   rebase) if #267 has merged; if it has not, make the edit and expect a
   conflict to resolve later, keeping your edit minimal.
10. A hand-written VM overflow trap among the example cases (the open item
   in `todo.language-11-arithmetic-comparison`), with its expected result
   written by hand from the decision's semantics, not generated (rule 10):
   for example `9223372036854775807 1 +` traps on both hosts with
   matching stacks up to the fault.

## Rules that bite here

- Rule 7: `Γ` changes. That needs an accepted decision (it is accepted,
  above) and the theorems re-proved for the new `Γ` in this PR. Run the
  full metatheory build.
- Rule 9: each new check is shown to fail. Plant at least: a `len` that
  does not fault at 2^63 (progress or a test catches it); the runner left
  on `adapterGamma` (an overflow case shows a divergence); an out-of-range
  starting value accepted (a test catches it); a harness that still
  accepts a portable-overflow mismatch. Put the planted cases or mutant
  runs in the PR body with their failing output.
- Rule 10: expected outputs for the overflow cases are written by hand.
- Rule 11: no `sorry`, `admit`, `axiom` or new `native_decide`.
- Rule 12: VM and reference agree on every example after the switch.
- Rule 13: one coherent change. Things you find that are outside option 2
  go in todos.
- Rule 4: where there was a real choice (for example retiring
  `adapterGamma` versus keeping it), say which easier option you rejected
  and what it would have cost.
- Pins: regenerate in the AGENTS.md order (`lake build`,
  `update_kernel_exports.py`, `update_inventory_spec_corpus.py`,
  `lake build`, `update_proof_records.py`), and
  `src/runtime/vm/fixtures/kernel.tsv` via `check_kernel_fixtures.sh` if
  it fails. Explain in the PR body why each pin moved.

## Checks to run before pushing (quote the last lines of each)

```sh
lake build && lake test     # lake test can time out in a container: say so if it does
( cd src/runtime/vm && cargo fmt --check && \
  cargo clippy --locked --all-targets -- -D warnings && cargo test --locked )
python3 tools/loop/check_zero_admit.py
python3 tools/loop/check_cost_bound.py
python3 tools/loop/update_kernel_exports.py --check
python3 tools/loop/update_inventory_spec_corpus.py --check
python3 tools/loop/update_proof_records.py --check
python3 examples/programs/check_programs.py
for t in tools/loop/test_*.py; do python3 "$t"; done
```

Also any check in `.github/workflows/ci.yml` that reads what you changed
(the inventory `run_cases.py`, `check_kernel_fixtures.sh`, the diff
harness). One `lake build` at a time.

## Todos

- `todo.language-11-arithmetic-comparison`: add a Progress entry naming
  this PR and what it closes (the decision's change and the VM overflow
  trap); leave it open only for what is still missing, if anything, and
  say what.
- Any gap you find becomes a todo (rule 6, rule 15).

## PR

Open it with `gh api` (REST only). Title: "Run the reference under the
checked 64-bit registry (dec.int64-arithmetic option 2)". The body has:
what changed, grouped by area; every theorem added or re-proved, by file;
the planted bugs and their failing output; each pin and why it moved;
the S7-input note; the rule 4 sentence; what was not run. Commit trailer
and PR footer as in the session's attribution rules. Do not merge. Report
the PR number, head SHA and the evidence.
