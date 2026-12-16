---
node: firth.toolchain.smt
status: open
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
