---
node: firth.toolchain.compiler
status: open
created: 2026-12-16
---

## Goal

The compiler admits a program whose image the VM cannot load. Its
admission check (`Target.boundViolation` and `quotationViolation`) bounds
only code and capture vector lengths and quotation nesting, as
`resource_bounds.rs` does. It does not bound the size of a literal's
payload or of the encoded image. The VM, however, refuses a request or an
encoded image over 1 MiB (`MAX_BYTES` in `src/runtime/vm/src/lib.rs`,
`decode` in `primitives.rs`).

Reproduced on 16 December 2026 at the text-values PR (#268). A word that
returns a `Text` literal of 1,048,577 ASCII bytes, called by `: n ( --
r:Int^many ) big prim text.len ;`, gives this:

- `firth_run.py check`: success.
- `firth_run.py run --entry n`: the compiler succeeds, then `firth-vm`
  refuses the request with `input-too-large` ("the request exceeds the input
  bound").

A `Seq Int` literal of more than 131,072 elements reaches the same limit
the same way, so the gap predates text. A per-literal payload bound would
not close it, because many smaller literals can together exceed the image
bound. Bounding the whole encoded image means computing the VM's encoding
size, or the JSON request size, in Lean.

These limits belong to the conformance executor, and R4 (a runtime without
the oracle's limits, `todo.vm-production-executor`) is expected to change
them. So the bound should follow whatever limits R4 settles on, not freeze
today's.

## Acceptance criteria

- The compiler refuses, with a stated reason, any program whose image or
  run request the VM would refuse for its size. Equivalently, the VM's
  limits change so that every image the compiler admits loads.
- A test compiles a program just under the limit, which loads and runs,
  and one just over it, which the compiler refuses. Both use a `Text` and a
  `Seq Int` literal, with sizes worked out by hand. A planted bug (the
  check removed) fails the over-limit case.

## Traceability

Raised in review of PR #268 (text values). `Text` literals make the gap
easy to reach, but the text-values PR does not cause it.
