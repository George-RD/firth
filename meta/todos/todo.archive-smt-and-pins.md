---
node: firth.toolchain.smt
status: done
created: 2026-12-15
---

## Goal

Archive the SMT stack and cut the pins that make every pair of Lean PRs
conflict (`dec.real-software-direction` section 9, work order line 1).

At df11e2c no source program can reach the SMT stack: every source
refinement is refused before it (`unsupportedSourceRefinements` in
`src/elaborator/Firth/Pipeline.lean`, code
`firth.refinement.unsupported-source`). The stack is about 3,800 lines of
Lean outside its tests (`src/smt`, `src/elaborator/Firth/Refinement.lean`),
with four pins, three scripts and a CI job. Its source envelope hashes every
`src/**.lean`, so any Lean edit moves a pin that every other open Lean PR
also moves.

## Acceptance criteria

- `src/smt/**`, `src/elaborator/Firth/Refinement.lean`, their tests,
  `spec/smt/`, the SMT binding and attestation scripts and their tests, the
  governed proof-module manifest
  (`src/elaborator/refinement-proof-module.sha256`,
  `update_proof_manifest.py`) and the pinned-solver CI job move to
  `archive/smt/`, with a README saying what it was, why it was archived and
  the commit it last built at. Nothing under `archive/smt/` is built or
  tested. The manifest also held the built hashes of `StackEffect`,
  `Erasure`, `Parser` and `Interpreter`; that check goes with it, because
  it had two uses and both served the solver: it authenticated the seven
  built modules a solver proof was checked against, and, once all seven had
  authenticated, it stamped the discharge record with the first hash in the
  manifest (the `Refinement` module's). The four named here that are not
  archived (`StackEffect`, `Erasure`, `Parser` and `Interpreter`) are still
  built from source on every run of CI and stay under the zero-admit check
  and the axiom audit.
- A source refinement annotation is still refused with
  `firth.refinement.unsupported-source`, checked by a test outside the
  archive that `lake test` runs. The pipeline's
  imports of the refinement module (`checkBodyRefinements`,
  `emptyRefinementBuilder`, `BodyTypingPremises` and their uses in
  `Pipeline.lean`) are cut without changing what any accepted program
  elaborates to: the example corpus and the S7 references export the same
  word digests, and `src/proofs/records.json` is unchanged or regenerated
  with every record still proved.
- The hand-edited `sha256` pins in `tools/loop/mvp_agent_manifest.toml` go;
  its structural checks stay and still fail on a planted structural error.
- Kept and still passing: `check_zero_admit.py` and the axiom audit, the
  kernel exports and inventory spec corpus pins, the proof records, the cost
  bound check, the kernel fixtures, the differential harness, the example
  suites.
- `AGENTS.md` "Development Commands" and "Pitfalls", the CI workflow and any
  document that tells an agent to regenerate the removed pins are brought up
  to date.
- PRD G4 (refinements) stays a goal and is not claimed. Open todos that
  depended on the SMT route say that the route is archived.

## Traceability

`dec.real-software-direction` section 9. Found by the pins survey of 9 to 15
December 2026.

## Progress

15 and 16 December 2026, branch `claude/archive-smt-and-pins` (PR #265).
Evidence below is from local runs on that branch: the S7 digest comparison
and the differential harness on 15 December (at 3c4d434), the other checks
again on 16 December after merging `main` at 763006d. CI has not yet run on
its head.

- Archived with `git mv` under `archive/smt/` at their old paths:
  `src/smt/**`, `src/elaborator/Firth/Refinement.lean`, its three test
  suites (`FirthRefinementTest`, `FirthRecordIntegrityTest`,
  `FirthAdapterIntegrationTest`, which test only SMT and record machinery),
  `spec/smt/`, `refinement-proof-module.sha256`,
  `update_smt_proof_bindings.py`, `check_smt_attestation.py`,
  `update_proof_manifest.py` and the three `test_smt_*.py`. The removed
  `smt-pinned-solver` CI job is kept verbatim in
  `archive/smt/ci/smt-pinned-solver.yml`, outside `.github`.
  `archive/smt/README.md` says what it was, why, that G4 stays open, and that
  it last built at df11e2c. Nothing under `archive/` is built or tested.
- The refusal is kept: `FirthPipelineTest.lean` checks the code, span and
  word. Deleting the `unsupportedSourceRefinements` match in `checkWord`,
  rebuilding and running `lake exe firthPipelineTest` exits 1 with
  "uncaught exception: source refinement annotation was not refused".
  `lake test` runs `firthAllTest`, which runs `firthPipelineTest` and so this
  test. The refinement stage, `RefinementBuilder`, `CheckedWord.refinement`
  and the `refinement` and `internal` diagnostics are removed.
- The olean-hash check goes with the manifest. `StackEffect`, `Erasure`,
  `Parser` and `Interpreter` are still built by `lake build` and audited:
  `check_zero_admit.py` scans every `src/**/*.lean` and audits every module
  under `src` (its `module_of` lists `elaborator.Firth.StackEffect`,
  `elaborator.Firth.Erasure`, `elaborator.Firth.Parser` and
  `Firth.Interpreter`), printing "zero-admit check passed" and "audit of
  axioms passed: 13258 declarations in 101 modules rest only on propext,
  Classical.choice and Quot.sound" after the merge of `main` at 763006d.
- Same output for accepted programs: the kernel exports, inventory corpus
  and proof records checks pass unchanged (`records.json` not regenerated:
  "proof records match; 28 exported words are contract_verified"). Every S7
  reference program (56 files, both tiers, under `eval/s7/reference` and
  `eval/s7/harder/reference`) was elaborated and compiled, once per checked
  word as entry, with the adapters built at df11e2c and at the branch head:
  the two listings (56 elaboration digests and 15,880 word digests) are
  byte-identical (both sha256 `63fb125e...caf368`).
- `mvp_agent_manifest.toml` pins no hashes; `test_check_mvp_agent_inputs.py`
  plants structural errors (Gamma profile, schema, missing interface file,
  empty role, missing guide section) and each is refused.
- Kept checks pass locally: `check_zero_admit.py` and the axiom audit,
  kernel exports, inventory corpus, proof records, cost bound, kernel
  fixtures, the example suites, and the differential harness as CI runs it
  (locals erasure: 300 agreed, 0 mismatched; seeded campaign: 72 cases,
  status ok; failure round trip: status ok).
- `AGENTS.md` (commands and pitfalls), the CI workflow, `README.md`,
  `docs/getting-started.md`, `docs/firth-agent-guide.md` and
  `specs/component-spec-boundaries.md` are updated.
- `todo.language-06-source-refinement-execution`,
  `todo.patch-refinement-evidence-admission` and
  `todo.s5-bounded-cost-envelope` say the route is archived;
  `todo.edit-outcome-refinements` is closed as superseded.
