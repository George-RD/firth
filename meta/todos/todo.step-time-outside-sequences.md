---
node: firth.runtime.vm
status: open
created: 2026-12-26
---

# Some steps that touch no sequence still take time with what the run holds

`dec.sequence-blocks` bounds the work of a step on one element of a sequence, and says where
its time has no such bound (`todo.sequence-worst-case-time`). These steps of the production
executor are outside it:

- The value stack, the frames and the values set aside by `dip` are each one `Vec`. The step
  that finds one full moves all of it to a block of twice the size.
- `text.concat` on a text held once writes in place, but the one that finds it full can
  move all of it. (Its work grows with the upper text in any case,
  `todo.bulk-primitive-cost`.)
- The lists of a quotation's code ranges and captures are one block each.
- A run frees all that is left when it ends, and a run whose memory seems to be out frees all
  that waits in one step.

They were found by reading `src/runtime/vm/src/memory.rs` and `production_run.rs`. The step
that doubles the frames took 5.2 ms at 10^6 of them, on Linux on 26 December 2026, and the
others were not timed.

## Acceptance criteria

- `examples/step_times` has a program for the value stack and one for the frames, and
  either they have the bound that the steps on sequences have, or a decision says why not.

## Traceability

Found with `todo.sequence-worst-case-time`. Roadmap R4.
