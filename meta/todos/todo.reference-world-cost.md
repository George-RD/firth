---
node: firth.toolchain.interpreter
status: done
created: 2026-12-22
---

## Goal

The reference interpreter runs programs that read real files and print
thousands of lines (`todo.real-programs`) in reasonable time and with an answer
of reasonable size. Two costs stood in the way. Both are gone (see Outcome); what
follows describes them as they were.

- **Every write copied all the output so far.** `State.writeOut` and
  `State.writeErr` (`src/interpreter/Firth/World.lean`) were `stdout ++ text` on
  a list of bytes, so many small writes took quadratic time.
- **Every trace entry held the whole `World`.** Since stage IO-4 the trace shows
  a `World` without its state (`src/interpreter/FirthReferenceRun.lean`), and
  the final stack and `world_observation` give it whole. The second table below
  was measured before that. The same trace still repeated
  the residual program and the stack (`todo.reference-trace-residual-program`).

Measured on 22 December 2026 on a 4-core container that other work kept busy,
so the times are upper bounds; the sizes are exact. Writes of 20 bytes each,
`State.writeOut` called from `lean --run`:

| Writes | Output | Time |
|---|---|---|
| 1,000 | 20 kB | 0.12 s |
| 2,500 | 50 kB | 0.58 s |
| 5,000 | 100 kB | 2.2 s |
| 10,000 | 200 kB | 11.3 s |

`State.readLine` is not affected: 50,000 lines of 20 bytes take 1.6 s.

`firthReferenceRun` with a `World` on the starting stack and a program that
quotes and calls it:

| Standard input | Steps | Answer | Peak memory | Time |
|---|---|---|---|---|
| 100 kB | 30 | 3.5 MB | 86 MB | 0.5 s |
| 100 kB | 150 | 16.9 MB | 149 MB | 1.1 s |
| 1 MB | 3 | 5.5 MB | 134 MB | 1.0 s |
| 1 MB | 30 | 35.2 MB | 278 MB | 3.1 s |

That is about 1.1 MB more for each step with 1 MB of input, so a full trace of
4096 entries would be about 4.5 GB (extrapolated, not run).

## Acceptance criteria

- The time to write n bytes in small pieces grows linearly with n: 10,000
  writes of 20 bytes take well under a second. The observable state, its JSON
  and the theorems about it stay as they are, with no `sorry`.
- The trace does not repeat the state of a `World` in every entry, and the
  final stack and `world_observation` still give it whole. Every consumer of
  the trace agrees on the new form.
- A test runs a 1 MB standard input for at least 4096 steps through the
  reference under a memory limit, and a test bounds the 10,000 writes. Each
  fails on the code as it is now.
- Closed before `todo.world-io` closes.

## Traceability

Found by the automated review of PR #280. `todo.world-io`,
`todo.reference-trace-residual-program`, `todo.real-programs`.

## Outcome

- `State.stdout` and `State.stderr` are an `Output`: the bytes written, held
  last first, so a write costs time in the bytes it adds. `Output.bytes` gives
  them in order, and `State.writeOut_spec` and `State.writeErr_spec` prove a
  write is `++ text` on them and changes nothing else. `Output.bytes_inj`
  proves two outputs equal exactly when their bytes are. The JSON is the same.
- A trace event shows a `World` as `{"kind":"world"}` and a quotation as
  `{"kind":"quotation"}`, and has no `program`. That is also the reference half of
  `todo.reference-trace-residual-program`.
- A program that copies its input with one write per line
  (`src/agent/cli-fixtures/many-writes.firth`), run by `firth test` as a `world`
  case on 10,000 lines of 20 bytes with an expectation made without Firth, takes
  0.9 s. On main at ba250d8 it took 69.8 s with the same VM and container (load 9
  to 14).
- Tests: `outputCost` in `src/interpreter/FirthReferenceRunTest.lean` and
  `longRuns` in `src/agent/FirthCliTest.lean`.
- The digests in `src/proofs/records.json` moved, since the registry they bind
  reaches the definition of `State`. No recorded statement's text changed.
- What remains is `todo.reference-text-cost`.
