---
node: firth.language.kernel
status: open
created: 2026-12-21
---

## Goal

The linearity theorems cover primitive steps in every registry a program runs
under. `PrimitiveStackContract` (`src/interpreter/Firth/Linearity.lean`) is
indexed by the primitive names of `defaultGamma` (`addInt`, `ioReadAll`), and
`adapterGamma` and `int64Gamma` resolve the surface names (`+`). So under
those two no instrumented step exists for a primitive:

- `PrimitiveTagLift`, the premise of `trace_backward_adequacy`, is proved for
  `defaultGamma` only (`examplePrimitiveTagLift` in `FirthTest.lean`) and is
  false for `adapterGamma`: no contract has the name `+`.
- `finite_trace_at_most_once`, `exact_once_of_terminating_empty_residue` and
  `exact_once_of_terminating_world_residue` are stated for any registry, but
  under those two no trace they range over has a primitive step.

The reference runner executes under `int64Gamma`, so S1's linearity claim does
not yet reach the runs people make. The same will hold for the I/O primitives
once they have surface names (`todo.world-io`, IO-4).

## Acceptance criteria

- The stack contract is keyed so that one contract serves a primitive under
  every registry that has it (the structured primitive keys of
  `todo.first-class-data` are the planned way).
- `PrimitiveTagLift` is proved for every primitive of `adapterGamma` and
  `int64Gamma`, the I/O primitives included, and `trace_backward_adequacy` is
  instantiated at `int64Gamma`, with no `sorry`.
- A test shows the lift fails for a primitive whose delta copies a linear
  value, so the lift is not vacuous.

## Traceability

Found by the independent review of PR #274. `dec.world-primitives`,
`todo.first-class-data`.
