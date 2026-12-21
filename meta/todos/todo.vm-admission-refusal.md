---
node: firth.runtime.vm
status: open
created: 2026-12-17
---

# The VM reports a request it refuses before running as a trap of the program

Found in review of `todo.firth-command` (PR #267). A `vm-run` request whose
starting stack holds more than 4096 values is refused before anything runs
(`resource_bounds.rs` refuses more than `MAX_INSTRUCTIONS` initial values
with `InstructionLimit`, whose stable code is `malformed-instruction`). Both
executors then answer with `status` `trap`, trap `malformed-instruction`, an
empty stack, zero cost and no location (`production.rs`, `decode.rs`), the
same shape as a fault of the program. A caller cannot tell the two apart:
before PR #267 refused such stacks itself, `firth run` printed "`id` trapped
with malformed-instruction" with an empty stack for a program that never ran,
and `firth test` reported a disagreement.

`firth` now refuses a starting stack of more than 4096 values before calling
the VM (`Pipeline.maxStartingValues`), so it no longer shows this. Other
admission refusals (an over-large image or value) may still come back as
traps.

To close: the VM answers a request it refuses at admission with a distinct
status (or the `error` envelope it uses for malformed requests), stated in
`src/runtime/vm/target-spec.md`, and `firth` reports that as a tool failure
or a usage error, with a test of each such refusal.
