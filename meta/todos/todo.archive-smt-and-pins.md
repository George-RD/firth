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
  tested.
- A source refinement annotation is still refused with
  `firth.refinement.unsupported-source`, with its test kept. The pipeline's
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

15 December 2026, branch `claude/archive-smt-and-pins`. Every criterion is
met by that pull request:

- Archived with `git mv` under `archive/smt/` at their old paths:
  `src/smt/**`, `src/elaborator/Firth/Refinement.lean`, its three test
  suites (`FirthRefinementTest`, `FirthRecordIntegrityTest`,
  `FirthAdapterIntegrationTest`, which test only SMT and record machinery),
  `spec/smt/`, `refinement-proof-module.sha256`,
  `update_smt_proof_bindings.py`, `check_smt_attestation.py`,
  `update_proof_manifest.py` and the three `test_smt_*.py`.
  `archive/smt/README.md` says what it was, why, that G4 stays open, and that
  it last built at df11e2c. The `smt-pinned-solver` CI job and the solver
  steps are gone; nothing under `archive/` is built or tested.
- The refusal is kept: `FirthPipelineTest.lean` checks the code, span and
  word, and fails when the refusal is removed (planted by deleting the
  `unsupportedSourceRefinements` match: "source refinement annotation was
  not refused"). The refinement stage, `RefinementBuilder`,
  `CheckedWord.refinement` and the `refinement` and `internal` diagnostics
  are removed; the kernel exports, inventory corpus and proof records checks
  pass unchanged (`records.json` not regenerated).
- `mvp_agent_manifest.toml` pins no hashes; `test_check_mvp_agent_inputs.py`
  plants structural errors (Gamma profile, schema, missing interface file,
  empty role, missing guide section) and each is refused.
- The kept checks pass (see the pull request's evidence).
- `AGENTS.md` (commands and pitfalls), the CI workflow, `README.md` and
  `docs/getting-started.md` are updated.
- `todo.language-06-source-refinement-execution` and
  `todo.patch-refinement-evidence-admission` say the route is archived;
  `todo.edit-outcome-refinements` is closed as superseded.
