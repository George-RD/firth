# Frozen: the SMT refinement-discharge stack

Archived on 15 December 2026 under `dec.real-software-direction` section 9.
Nothing here is built, tested or run in CI. It is kept, not deleted, so the
history stays readable. Do not revive it without a decision that says so.

## What it was

An implementation of refinement discharge through an external SMT solver:
a verification-condition normaliser, an SMT-LIB encoder and serialiser with
Lean soundness bridges (`src/smt/Firth/SmtBoundary.lean`), a solver process
runner bound to one pinned Z3 build (`src/smt/Firth/SmtSolver.lean`), and the
elaborator's obligation and discharge-record layer
(`src/elaborator/Firth/Refinement.lean`), with their tests and the design in
`spec/smt/refinement-discharge-architecture.md`. Around it sat four pins and
the scripts that kept them: the SMT proof bindings and source envelope
(`tools/loop/update_smt_proof_bindings.py`), the sealed-provenance check
(`tools/loop/check_smt_attestation.py`), and the governed proof-module
manifest (`src/elaborator/refinement-proof-module.sha256`, kept by
`tools/loop/update_proof_manifest.py`), plus a CI job that fetched the pinned
solver on an ARM runner. That job is kept verbatim, outside `.github` so it
does not run, in `ci/smt-pinned-solver.yml`.

Paths below this directory are the paths the files had in the repository.

## Why it was archived

It was never reachable from Firth source. `checkWord` in
`src/elaborator/Firth/Pipeline.lean` refused every source refinement
annotation with `firth.refinement.unsupported-source` before any obligation
was built, and the default refinement builder produced only an empty
obligation, which Lean closed without the solver, so only tests that built
obligations by hand ever reached the solver. The pins,
meanwhile, hashed every `src/**/*.lean` file and seven built `.olean` files,
so every pull request that touched Lean had to regenerate them and conflicted
with every other such pull request.

The refusal is kept: a source refinement annotation is still refused with the
same code, message and span, and `src/elaborator/FirthPipelineTest.lean`
tests it.

## What it does not mean

PRD goal G4 (optional refinement proofs) stays an open goal. Nothing here is
claimed as progress towards it, and a future design for checking refinements
starts from its own decision, not from reviving this code.

## Last build

The code last built and passed its tests at commit
`df11e2cc6b9c932d9084b32959201c28da45e546` (`main` before this archive). It
is frozen like `archive/loop/`.
