---
node: firth.language.kernel
status: open
created: 2026-12-15
---

## Goal

The kernel cost table `κ` gives each primitive one number, so it counts
steps, not the work a step does. That was harmless while every primitive did
a bounded amount of work on 64-bit integers, but `text.concat`, `text.slice`,
`text.to-bytes` and `text.from-bytes` copy as many bytes as their operands
hold, and `text.eq` and `text.lt` compare up to all of them, and each still
costs 1 (as `seq-int.push` and `seq-int.set` already do, since they copy the
sequence). A cost bound proved or measured over kernel cost therefore says
nothing about the time or memory a program that handles long texts or
sequences needs.

Fuel no longer bounds memory. `t t prim text.concat` doubles a text in one
step, so a loop that doubles reaches 2^n bytes in about 6n steps: memory is
exponential in fuel, where before text it grew only polynomially (each step
could add at most a bounded number of sequence elements). The PR #268 review
ran a doubling word at the default fuel of 100000 on the conformance VM under
a 1.5 GB address-space limit: it printed `memory allocation of 16777216 bytes
failed` and aborted (SIGABRT, exit 134) instead of reporting a
`resource-fault` or `allocation-failure`. The Lean reference interpreter and
the Lean target runner hold texts as `List UInt8` and `ByteArray` with no
bound either, so they would exhaust host memory on the same program (an
inference, not measured).

Two fixes close this, and either needs its own decision:

- Charging the bulk primitives by the bytes they copy or compare. Then a step
  that produces n bytes costs about n, and memory is linear in fuel again.
  This changes the cost table of `Γ`, so it needs an accepted decision and
  the cost agreement re-proved.
- A memory limit that stops a run with a reported error rather than a crash,
  on every executor. The production executor's limit options
  (`todo.vm-production-executor`) are where the VM gets one; the conformance
  VM and the Lean runners have none.

## Acceptance criteria

- A decision record says whether the cost of a primitive may depend on the
  size of its operands, and if so how the kernel specification's §8, the
  cost invariance theorem and the VM target specification state it.
- If it may, the reference interpreter, the target semantics and the VM
  charge the text and sequence primitives by the size they copy or compare,
  with the cost theorems re-proved. A conformance check compares those costs
  between the reference, the target semantics and the VM, faulting runs
  included: `kernel.tsv` cannot state the cost of a charged primitive fault,
  so either its format records it or another check (such as the target
  semantics agreement in `test_target_semantics_agreement.py`) covers the
  fault cases.
- A run that would exceed the memory available stops with a reported
  error on every executor, not a host abort; a doubling `text.concat` loop at
  the default fuel is the planted case.
- If it may not, the documentation that reports kernel cost (the VM target
  specification, `docs/getting-started.md` and any cost-bound claim) says
  that it counts steps, not bytes, and names this limit.

## Traceability

Filed by the text-values PR (`todo.text-values`), which gave each text
primitive cost 1 in the existing table rather than invent a cost model.
