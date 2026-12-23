---
id: dec.firth-test-executors
nodes: [firth.toolchain.agent, firth.runtime.vm]
status: accepted
related: [dec.real-software-direction, dec.vm-host-interface]
date: 2026-12-23
---
# `firth test` judges by the reference and the production executor

## Context

`firth test` runs a case on the reference interpreter, the VM's conformance
executor and the Lean target semantics. The last two stop at 256 frames and
1,000,000 steps, where the reference and the production executor, which
`firth run` uses, go on. So a well-typed program that recurses 300 deep without
a tail call was reported as a disagreement. Each answer also held the stack at
each of its first 4,096 steps, so recursion over nested data passed the 64 MiB
answer limit. Both kept roadmap row R2 open (`todo.scripted-world-limits`).

## Decision

1. Every case runs on all four executors: the reference, the production
   executor, the conformance executor and the target semantics.
2. The reference and the production executor give the verdict. They must agree
   on how the run ended, the fault, the final stack, the kernel cost and the
   whole world.
3. The other two must agree with them as well, with one exception. An executor
   that stopped at its own stated limit, `call-depth-exceeded` at 256 frames or
   its budget of 1,000,000 steps, has not disagreed when the reference and the
   production executor agree. The stop is checked, not taken from the fault's
   name: the answer must show 256 frames held, or as many steps as the budget it
   was given. The case passes, its line says who stopped and where, and the
   summary counts such cases. The production executor must have gone at least as
   far as the stop. Any other difference is a
   disagreement, and so is a stop at a limit when the first two disagree.
   The limited two are one machine with one set of limits, so they must also
   agree with each other, on a stop as on a result: one that stops where the
   other goes on is a disagreement. Without `--trace` they show no stack at such a
   stop, nor where the case's own `fuel` ended the run, so the stack is not among
   what is compared there.
4. A case's `fuel` may be more than 1,000,000, up to 1,000,000,000. The two
   limited executors then get 1,000,000.
5. Plain `firth test` asks for no trace. `firth test --trace` compares the
   steps of the reference interpreter and the conformance executor too, and
   fails a case that a limited executor did not finish. CI passes it for every
   case file whose cases it ran before this decision. Two of them,
   `agree.cases.json` and `long-trap.cases.json` in `src/agent/cli-fixtures`,
   run both with it and without. So cases that pass a limit are kept in files
   of their own, which CI runs without it: those of `calc` are in
   `examples/tools/calc/deep.cases.json`, where `todo.scripted-world-limits`
   had asked for them in `calc.cases.json`.
6. Any other limit, such as the size of an answer or the nesting of a value, is
   a tool failure with its own message, never a pass.

## Consequences

- A conformance executor that stopped too early would be excused by point 3. So
  tests pin the boundary on it and on the target semantics: 256 frames run and
  257 stop.
- The campaigns, `mvp_agent_gate.py` and the `kernel.tsv` fixtures compare step
  by step as before.
- The answers of both limited executors must state the frames held at the stop,
  so that point 3 can be checked.
- The production answer states the charge of a faulting instruction, which the
  reference does not charge. It was read from the trace. So a fault after the
  4,096th step can be judged, where it was a tool failure.

- Past a limit less is checked. The production executor's total cost, its step
  count and the subcode of a fault are compared with nothing, since the
  reference reports none of them. `todo.production-checks-past-limits` is about
  the first two. The target semantics, of which the compiler
  theorem speaks, gives no verdict on the result. No step is compared, and without
  `--trace` neither is the final stack of the two limited executors.
- Where the case's own `fuel` ran out on every executor, the case fails as
  inconclusive before the stack of the production executor is compared with the
  reference's (`todo.production-checks-past-limits`). It is only shown.
- Plain `firth test` no longer sees two executors that differ at a step and end
  alike. `--trace` does for the reference interpreter and the conformance
  executor, within the limits; the other two keep no trace.

## Alternatives rejected

- Asking the limited executors only when the production executor reports few
  enough frames. A wrong count would hide a comparison.
- Raising the 256-frame limit. It is a stated exception in `compileWords_correct`
  and bounds the size of the conformance executor's answers; any finite limit
  leaves the same disagreement further on.
- Keeping traces by default and dropping them when an answer is too large. What
  was compared would then depend on the size of the values.

## Approval

Approved by the coordinator (session
https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K) on 23 December 2026,
under the delegation of `dec.real-software-direction`. The independent review of
the pull request that adds it judged it sound. The same session approved on the
same day, after the independent review of pull request #310, that the two limited
executors show no stack where a budget ended a run without a trace (point 3 and
"Consequences").
