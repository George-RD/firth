---
node: firth.runtime.vm
status: open
created: 2026-12-22
---

# No test counts what a comparison allocates

Until the branch `claude/vm-speed`, `prim =` allocated for every comparison in
the production executor. `same_data` in `src/runtime/vm/src/data.rs` kept the
pairs still to compare in a list that it made for each call, so comparing two
`Int`s allocated once, and `counts` in `examples/io/wc.firth` allocated twice a
byte.

That is fixed. `=` on two `Int`s runs without a call to its handler
(`production_fast.rs`), and `same_data` makes a list only for values that hold
others. Counted with an allocator outside the repository on 23 December 2026:
`wc.firth` on a text of 117,142 bytes allocates 54 times where it allocated
234,339 times, and a loop of 100,000 turns that compares two texts and two
`Bool`s in each allocates 27 times where it allocated 300,027.

What is missing is a test that would notice it coming back. A counting
allocator has to implement `GlobalAlloc`, which is `unsafe`, and the crate
forbids `unsafe`, its tests included.

## Done when

- Comparing two values that hold no others allocates nothing. (Met, as above.)
- A test counts the allocations of a loop that compares `Int`s and fails on
  the code before `claude/vm-speed`. It can be a small package of its own, so
  that the crate's `forbid(unsafe_code)` stays as it is.
