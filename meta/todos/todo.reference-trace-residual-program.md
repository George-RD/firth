---
node: firth.toolchain.agent
status: open
created: 2026-12-16
---

# `firth test` memory grows with events times (residual program plus stack): each reference trace event carries both

Found in review of `todo.firth-command` (PR #267). The reference adapter
(`src/interpreter/FirthReferenceRun.lean`, `traceJson`) writes every trace
event with the whole residual program (`"program"`), and keeps up to 4096
events. Each event also carries the whole stack (`stackJson`, `valueJson`),
quotation bodies included. A run's answer therefore holds about
`events × (residual program + stack size)` atoms, with events capped at
4096. Up to that cap the growth is quadratic in a body's length; past it, it
is linear in the program and stack sizes times 4096. The comparison
requires the `program` member (`referenceEventFields` in
`src/agent/Firth/Cli/Compare.lean`, enforced by `hasExactly` in
`validateTrace`, and the gate's `REFERENCE_EVENT_FIELDS`) but never reads its
value; the reference adapter still builds the string (the target semantics'
and the VM's events have no `program`), and `firth test` scans and parses
it. No consumer reads it: the last that did, the differential harness's
`overflows()`, went with #276.

Measured on 16 December 2026 on a 4-core container with 15 GB of memory.
Peak RSS is `VmHWM` sampled from `/proc` every 50 ms, with the run killed if
it passes 4 GB. Each program is `: pad ( -- ) 0 drop` repeated n times,
`: main ( -- n:Int^many ) pad pad 7 0 prim div`:

| n (steps about 4n) | reference answer | `firth test` peak RSS | time |
| --- | --- | --- | --- |
| 125 | | 149 MB | 0.3 s |
| 250 (1004 events) | 8.2 MB | 384 MB | 0.9 s |
| 500 (2004 events) | 32.4 MB | 1356 MB | 3.3 s |
| `long-trap.firth` as it was (one 3000-instruction body, called twice) | | killed at 4 GB after 5.1 s | |

Stack-held quotations grow the same way. For
`: main ( -- n:Int^many ) [ Q ] 0 drop ... (250 times) drop 7 0 prim div`, `firth
test` peaked at 237 MB with Q one `0 drop` and at 1943 MB (8.2 s) with Q 1000 of
them (same method, d67379a). A reviewer measured 228 MB and 1932 MB.

`firth run` on that old `long-trap.firth`, which runs only the VM (then its
conformance executor), peaked at 140 MB. A reviewer saw `firth test` on it reach 9.9 GB before the system
killed it. `firth`'s own number scan of each answer used a list cell per
character until PR #267 replaced it with a fold.
`Firth.Agent.rejectDuplicateMembers` (`JsonMembers.lean`), which every host
runs on every answer, still converts the answer to a `List Char`. The fixture
now uses short bodies so the test stays small.

The VM's conformance answer, which `firth test` also reads, grows the same
way in the other factor: each of its trace events (up to 4096) carries the
whole stack and the frames, so it grows with events times (stack plus
frames). For `sum` in `examples/programs/sequences.firth` over the numbers
0 to 1999 (64,023 steps, 4096 events recorded) the conformance answer is
97,255,640 bytes, over `firth`'s 64 MiB output limit, so that run cannot be a
`firth test` case; the production executor's answer for it, which `firth
run` now uses, is 527 bytes (measured 16 December 2026, release
`firth-vm`). On 23 December 2026 that run takes 34,013 steps
(`dec.if-in-place`) and passes `firth test`, and the same sum over 3,000
numbers does not. This bounds `firth test` until the conformance trace stops
repeating the stack (or `firth test` stops needing it), which is VM work.

To close: a reference answer's size is linear in the run's length, not in
length times the size of the residual program or of the stack. That needs
both: `program` dropped from trace events (or sent only on request, with the
gate's `REFERENCE_EVENT_FIELDS` and `referenceEventFields` in `Compare.lean`
changed to match), and stack values in
events that do not repeat quotation bodies (sent by reference, for example,
or the trace stacks bounded). The duplicate-member scan should also not
build a list per character. The tests: `firth test`, under a memory limit of
a few hundred megabytes, on a 4096-event run through one 4000-instruction
body, and on a 4096-event run with a 4000-instruction quotation held on the
stack throughout.

**The reference half is done** (22 December 2026, with
`todo.reference-world-cost`). A reference trace event is `index`, `stack` and
`cost`; a quotation on its stack is `{"kind":"quotation"}` and a `World` is
`{"kind":"world"}`. The final stack is whole. The duplicate-member scan reads
bytes by position. `longRuns` in `src/agent/FirthCliTest.lean` runs, within 400
MB each, the first test above and the reference alone on the second.

**What is left is the VM's.** The second test does not pass through `firth
test`: the VM's conformance trace still repeats the quotation's body in every
event, passes the 64 MiB limit, and the case is a tool failure (69), with
`firth` itself at 105 MB. To close: the VM's trace shows a quotation without its
body too, and the second test runs through `firth test`. A text or a sequence
on the stack is `todo.reference-text-cost`.
