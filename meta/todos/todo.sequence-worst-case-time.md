---
node: firth.runtime.vm
status: open
created: 2026-12-25
---

# One append, replacement or read can take more than constant time

## Goal

Row R4 of `docs/roadmap.md` says that reading, replacing or appending one element of a
sequence the program holds once costs constant time. Three cases do not.

**Append.** `seq.push` does so on average only. When the memory of the sequence is
full, `grow` in `src/runtime/vm/src/memory.rs` asks for twice as much, and the
allocator may copy what is there. So `n` appends take time in proportion to `n`, but
one of them can take time in proportion to the length.

Neither `copied_bytes` nor the bench shows it: the first does not count that move, and
the second gives the average over a million appends. Rust's `Vec`, which the VM uses,
was timed alone on Linux on 25 December 2026 (a shared container, the fastest of
five): the append that doubles took 0.4 microseconds at 2^20 integers, 236 at 2^23 and
1,905 at 2^26, and the next one under 0.1 at each. In the VM it was not timed.

**Replace.** `seq.set` drops the old element. If that is large, such as a sequence of
many texts, and nothing else holds it, all of it is freed in that step. This was found
by reading `queue_dropped` in the same file and was not timed. It does not grow with
the length of the sequence that is changed, and an integer or a boolean costs nothing
to drop.

**Read.** `seq.at` takes the sequence. Where the program keeps another copy it frees
nothing, but a read that is the last use of a sequence frees all of it in that step
(`seq_at` in `src/runtime/vm/src/primitives.rs`, and `*sequence = item` in
`production_fast.rs`). That can take time that grows with the length. Texts, sequences
and nodes are freed one by one. Integers and booleans are freed as one block, but giving
its pages back takes time too: Rust's `Vec<i64>` alone, timed as above, took 0.3
microseconds at 2^20, 1,150 at 2^23 and 8,200 at 2^26. In the VM it was not timed.

## Acceptance criteria

One of the two:

- No append on a sequence held once takes time that grows with its length, no
  replacement time that grows with the old element, and no read time that grows with
  what it frees, shown by a count of the bytes moved in the worst append and freed in
  the worst replacement and read at several sizes, or by their time, on Linux and
  macOS. A count of bytes needs a time beside it for the read, the replacement and the
  append, since it does not show a search for the element. The count rejects a VM whose sequences double, and one that frees an old
  element, or a sequence after its last read, in one step.
- A decision, approved as rule 2 of `AGENTS.md` asks, says that the row means constant
  time on average, with what is freed charged to the steps that made it, and why that
  is enough. The row then says so.

## Traceability

Roadmap R4, `dec.real-software-direction` section 1.
