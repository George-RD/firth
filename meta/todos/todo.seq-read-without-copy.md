---
node: firth.runtime.vm
status: done
created: 2026-12-15
---

# Reading a sequence and keeping it costs a copy

Found while building the VM's production executor
(`todo.vm-production-executor`). In that executor `intSeqSet`, `boolSeqSet`
and the two `push` primitives on a sequence held once copy nothing at any
size (`copied_bytes`, `element_updates_copy_nothing_at_any_size` in
`src/runtime/vm/tests/production.rs`). Reading does not: four primitives
consume the sequence they read,

- `intSeqAt`: `Seq Int, Int -- Int`, and `boolSeqAt`: `Seq Bool, Int -- Bool`;
- `intSeqLen`: `Seq Int -- Int`, and `boolSeqLen`: `Seq Bool -- Int`;

so a program that reads an element or the length and keeps the sequence must
copy it first (`dup` or `pick`), and the copy is the whole sequence. The text
primitives `textAt`, `textLen`, `textEq`, `textLt`, `textToBytes`,
`textSlice` and `textConcat` consume the texts they take in the same way (and
`textFromBytes` its `Seq Int`), so using a text or sequence that is kept
costs a copy of it too. The
executor cannot avoid it without changing what the program means, because
`Value` has no sharing and the copy is the program's own instruction.

## Where the compiled programs copy

`locals` already moves a local at its last use (`ROLL`/`SWAP`;
`src/elaborator/Firth/Erasure.lean`, `useCount`: "A `many` local is moved at
its last use"). The copies come from two other places:

- a read through a consuming primitive: every `len` and `at` of a local that
  is used again is a `PICK` of the whole sequence;
- an `if` whose branches both use the local: each branch is a quotation that
  captures it, so one branch gets a copy and the other the moved original,
  even though only one branch runs.

So compiled `set` loops copy too. In `examples/programs/sieve.firth` the
compiled `cross_hfrom` copies the flag sequence twice per iteration: `pick:3`
before `boolSeqLen`, and `pick:3 quote` for the capture into one `if`
branch, with `roll:2 quote` moving the original into the other.

Measured on the production executor (review of the production executor PR,
16 December 2026, development container, release build): compiled
prime-count took 0.06 s at n=10,000, 2.44 s at 100,000 and 19.63 s at
300,000, quadratic, about 2 million steps a second. The hand-written sieve in
`examples/production_bench` ran at 26.3 million steps a second at n=8,000
and 3.0 million at n=200,000.

The bench's copy+read row (a 13-step loop that reads element 0 of a copy)
copies exactly 8 bytes per element per iteration (8,000 B at 1e3 up to
8,000,000 B at 1e6, `copied_bytes`, deterministic). Its times are the
difference of two wall-clock runs on an unisolated machine and are noisy: one
earlier run printed 0 ns at 1e5. The bench now reports such a cell as noise
rather than as a number; the run of 16 December 2026 gave 506, 2,441 and
22,001 ns at 1e3, 1e4 and 1e5, and noise at 1e6, where building the
sequence dominates the run.

`examples/tools/calc` keeps its variables in a hash table in one `Seq Int`. A
lookup reads about two slots and copies the whole table for each integer it
reads. Assigning 5,000, 10,000 and 20,000 new names took 4.4, 7.5 and 20.4 s
of CPU time on this VM, and 2.6, 4.5 and 7.1 s on the VM of
`claude/shared-values` at `6d4d262` (22 December 2026, one run each, a busy
machine). When shared values are on main, measure the inputs in
`examples/tools/calc/README.md` again and record them there.

## Candidate fixes

Any of these would make a read constant time:

- reads that return the sequence as well: `at` as `Seq a, Int -- Seq a, a`
  and `len` as `Seq a -- Seq a, Int`, in the primitive table, the Lean
  reference and target semantics and the elaborator's primitive surface;
- shared values (`dec.real-software-direction` work order line 6, values
  shared by reference), so that a copy is a reference count and `set` copies
  only when the sequence is shared;
- for the `if` capture, lowering a local used in both branches so that it is
  passed on the stack to whichever branch runs rather than captured by both.

## Done when

A program can read an element or the length of a sequence it keeps in
constant time, shown by a deterministic per-size count (copied bytes) and a
timing at several sizes, and the compiled `sort` and `sieve` examples no
longer copy their sequence per element.

## Done

22 December 2026, branch `claude/shared-values`. The second candidate: the
production executor shares sequences, texts and quotations by a reference
count (`src/runtime/vm/target-spec.md`, "Production executor"). It is a
change of representation only. The `if` capture needed no change to the
lowering: `IF` drops the branch it does not run before it enters the other,
so the one that runs holds what both captured alone.

- A read of a kept sequence or text copies 0 bytes at 1e3, 1e4 and 1e5
  elements (`reads_of_a_kept_value_copy_nothing` in
  `src/tests_production_sharing.rs`), and so do `set` and `push` loops through
  an `if` (`writes_through_an_if_copy_nothing`).
- The compiled `sort` and `sieve` copy 0 bytes at every size measured
  (`compiled_sieve_and_sort_copy_nothing`, and `examples/production_bench` on
  the compiler's own output). At 784dc69 the same compiled programs copied
  16,079,200, 128,318,400 and 1,025,276,800 bytes (`sort` of 100, 200 and 400
  reversed elements) and 5,467,500, 377,484,000 and 63,754,950,000 bytes
  (`prime-count` of 1,000, 8,000 and 100,000).
- Timings (development container, shared, load average 14 to 22, so
  indicative): a loop turn that reads a kept sequence took 733, 740, 883 and
  663 ns at 1e3, 1e4, 1e5 and 1e6 elements. `examples/io/wc.firth`
  took 0.5, 6.0 and 19 s of processor time on 80 KB, 1 MB and 3 MB, against 1.9 s on
  80 KB and 337 s on 1 MB at 784dc69.
- Planted defects: a `DUP` and `PICK` that copy bytes, and an `IF` that keeps
  the branch it does not run, each fail these counts; a write that reaches the
  other copies of a value fails the agreement corpus and the seeded fuzzer.

What is left of the time of `wc` is the number of steps, about 112 a byte,
most of which build closures: `todo.if-closure-cost`.
