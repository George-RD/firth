---
node: firth.runtime.vm
status: open
created: 2026-12-15
---

# Reading a sequence element and keeping the sequence costs a copy

Found while building the VM's production executor
(`todo.vm-production-executor`). In that executor `intSeqSet`, `boolSeqSet`
and the two `push` primitives on a sequence held once take constant time:
about 340 ns and 310 ns per 13-step loop iteration at 1e3, 1e4, 1e5 and 1e6
elements (`cargo run --release --example production_bench`). A read does
not: `intSeqAt` and `boolSeqAt` consume the sequence they read (their
signature is `Seq, Int -- Int`), so a program that reads an element and keeps
the sequence must copy it first (`dup` or `pick`). The same loop with a
copying read took 386 ns, 2,082 ns, 18,213 ns and 1,943,970 ns per
iteration at those sizes. The executor cannot avoid the copy without
changing what the program means, because `Value` has no sharing and the
copy is the program's own instruction.

The compiler adds a second copy: `locals` lowers every read of a local to
`PICK`, even its last use, so a sequence held in a local is copied on each
read and on each `set`. The sort and sieve in `examples/programs` copy their
sequence several times per element.

Either of these would make a read constant time:

- a read that returns the sequence as well (`Seq, Int -- Seq, Int`), in the
  primitive table, the Lean reference and target semantics and the
  elaborator's primitive surface; or
- shared values (`dec.real-software-direction` work order line 6, values
  shared by reference), so that a copy is a reference count and `set` copies
  only when the sequence is shared.

Separately, the `locals` lowering should move (`ROLL`) a local at its last
use instead of copying it (`PICK`).

## Done when

A program can read an element of a sequence it keeps in constant time,
shown by the same per-size measurement, and the compiled `sort` and `sieve`
examples no longer copy their sequence per element.
