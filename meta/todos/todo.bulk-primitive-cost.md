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
hold, and each still costs 1 (as `seq-int.push` and `seq-int.set` already
do, since they copy the sequence). A cost bound proved or measured over
kernel cost therefore says nothing about the time or memory a program that
handles long texts or sequences needs.

## Acceptance criteria

- A decision record says whether the cost of a primitive may depend on the
  size of its operands, and if so how the kernel specification's §8, the
  cost invariance theorem and the VM target specification state it.
- If it may, the reference interpreter, the target semantics and the VM
  charge the text and sequence primitives by the size they copy or compare,
  with the cost theorems re-proved and the conformance fixtures updated.
- If it may not, the documentation that reports kernel cost (the VM target
  specification, `docs/getting-started.md` and any cost-bound claim) says
  that it counts steps, not bytes, and names this limit.

## Traceability

Filed by the text-values PR (`todo.text-values`), which gave each text
primitive cost 1 in the existing table rather than invent a cost model.
