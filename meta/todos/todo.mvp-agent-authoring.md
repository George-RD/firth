---
node: firth.toolchain.agent
status: open
created: 2026-08-10
---

# MVP agent authoring

> Reopened 2026-09-27 (dec.loop-freeze). The corpus is four three-line programs with unverified transcripts and no measured pass rate. The MVP gate remains a regression check, not authorship evidence. Acceptance is now in `docs/roadmap.md`, Goal status, MVP agent authoring.

## Progress

The trial of whole programs of 27 to 31 December 2026
(`eval/s7/programs/results-2026-12-31.md`) was registered for rows R8 and S7. For this
row it gives 20 tasks written before the trial, three fresh authors for each, kept
extracts of the transcripts, and a rate of 29 of 60 on the first answer and 44 or 43
of 60 after at most one message with the diagnostics. Its authors could not check or
run a program.

Left, so this stays open: a valid run in which each author checks and runs its own
program, on the visible example or on its own inputs, as often as it likes. That is
the diagnostics loop of this row (`eval/s7/README.md`, "The MVP task set"), and no run
has offered it. Runs 12 and 13 let authors run the checker alone, and ended without a
result. The rate is reported, however low.
`todo.s7-author-enforced-allowlist` has what that run needs.

## Goal
Discharge the MVP acceptance obligation with a machine-checked agent-facing language guide, minimal example applications, and a pinned gate proving that a code model can use only the guide and agent interface to build and run basic Firth applications.

Requires: diagnostic-schema mvp-agent-guide mvp-agent-examples mvp-agent-gate mvp-agent-coverage

## Acceptance criteria

See `docs/roadmap.md`, Goal status, row "MVP agent authoring". The criteria below are the
superseded 2026 loop criteria, kept for history.

## Superseded acceptance criteria (historical)
- Provide the agent-facing guide and the checked-in interface manifest used by the gate, with no implicit repository context.
- Provide at least three basic applications authored by the model from only the guide and agent interface, plus the model transcript and provenance manifest required by `dec.mvp-gate-provenance`.
- Add `tools/loop/mvp_agent_gate.py` to verify the manifest hashes, rebuild each application in an isolated workspace, elaborate and check it, compile it, run it on the VM, and compare its result with the reference interpreter.
- Make the gate deterministic, fail closed on missing or stale guide, interface, transcript, application, or hash entries, and invoke it from `python3 tools/loop/coverage.py --run-gates`.

## Traceability
Discharges obligation `mvp-agent-authoring` and the MVP reading of PRD S5 and S7 recorded by `dec.mvp-gate-provenance`.
