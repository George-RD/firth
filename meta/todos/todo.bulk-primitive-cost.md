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
costs 1 (as `seq-int.push` and `seq-int.set` already did, since they copied the
sequence; in the production executor they copy at most a fixed amount since
`dec.sequence-blocks`). A cost bound proved or measured over kernel cost therefore says
nothing about the time or memory a program that handles long texts or
sequences needs.

Since `dec.generic-sequences` a sequence can hold shared sequences, so `eq[T]`
and writing a result out can also take time in proportion to a value written
out, which is exponential in the steps that built it.
The VM's `eq` compares each pair of shared parts once (`same_data` in
`src/runtime/vm/src/data.rs`), so it takes at most time in proportion to the
number of parts of one value times that of the other, which two values that
share their parts differently can reach.

The reference has no such rule. Two trees of depth `n`, each made by `n` steps of
`t t Two.pack Tree.node`, are equal: `firth run` says so in 0.2 s at depth 60,
and `firth test` takes 0.9 s at depth 22, 3.6 s at 24 and 12 s at 26, about twice as
long for each level, so it cannot judge a case at depth 60. Measured on 24 December
2026 on a busy container; the same day at b82df89 it took 2.5 s at 24 and 5.9 s at 26.
Written out, the tree doubles with each level. At b82df89 under a data limit of 9 GB
(`ulimit -d 9000000`), `firth run` prints that of depth 18, 15 MB, in 3.1 s, and that of
depth 20, 60 MB, is a tool failure after 0.1 s: `output-too-large`, since an answer may
have 1/320 of the memory that `firth` can still take, there 18.7 MB
(`dec.run-memory-limit`). Depth 30 fails in the same way.

`firth test` also takes about four times as long for twice the length of a sequence
built by pushes: 2.9 s at 10,000 elements, 11.9 s at 20,000 and 40.7 s at 40,000. The
reviewer of row R1 measured this on the same day, on a busy container. Which executor
is slow was not found out.

Fuel does not bound memory. `dup compose` doubles a quotation's code in two
steps: the VM's `step_compose` copies the right code after the left, and the
reference builds `p ++ q`. The captures are joined the same way, and a
capture can hold a text or a sequence, so `dup compose` on a quotation that
captures a text doubles that text's bytes as well. That was already true
before text. `dup prim
text.concat` doubles a text in two steps in the same way. Memory is therefore
exponential in fuel, with as few as 2 steps per doubling. The PR #268 review
ran a doubling word at the default fuel of 100000 on the conformance VM under
a 1.5 GB address-space limit: it printed `memory allocation of 16777216 bytes
failed` and aborted (SIGABRT, exit 134) instead of reporting a
`resource-fault` or `allocation-failure`. Main's VM at 1c560dd, before text,
does the same on 40 doublings of `dup compose drop` (`memory allocation of
184549376 bytes failed`, exit 134). The Lean reference interpreter and the
Lean target runner hold code and texts as lists and `ByteArray`s with no
bound either, so they would exhaust host memory on the same programs (an
inference, not measured).

The conformance VM's trace has its own bound, which leaves one case. It stops
recording once the texts, sequences, names, code and captures copied into the
events pass 64 MiB, but it does not count stack slots
(`TraceEvent::copied_bytes`). On 23 December 2026 a run that starts with 4096
integers and pushes 4096 more, a 573 KB request, took 4.4 GB in 11
seconds before `vm-run` refused it with `output-too-large`. Counting each slot
would make the library's report of a word of 4096 literals lose events that
`tests/bounds.rs` expects, so events would have to share their stacks instead.

Two fixes close this, and each needs its own decision:

- Charging by size. The bulk primitives would cost the bytes they copy or
  compare, and `compose` the code and the captured values it copies, the
  bytes of captured texts and sequences included (or composed quotations
  would share their code and captures instead of copying them). Charging only the bulk primitives leaves
  `dup compose` exponential, so it does not make memory linear in fuel on
  its own. This changes the cost table of `Γ` and the cost of a kernel atom,
  so it needs an accepted decision and the cost agreement re-proved.
- A memory limit that stops a run with a reported error rather than a crash,
  on every executor. This covers both causes. On Linux the production executor has
  one under `firth run`, `firth test` and `firth-vm exec` (`dec.run-memory-limit`);
  the conformance executor and the Lean runners have none.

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
  error on every executor, not a host abort. The planted cases are a loop
  that doubles a text with `dup prim text.concat` and a chain of `dup
  compose`, each at the default fuel. Met for the production executor on Linux.
- If it may not, the documentation that reports kernel cost (the VM target
  specification, `docs/getting-started.md` and any cost-bound claim) says
  that it counts steps, not bytes, and names this limit.

## Traceability

Filed by the text-values PR (`todo.text-values`), which gave each text
primitive cost 1 in the existing table rather than invent a cost model.
