---
node: firth.runtime.vm
status: open
created: 2026-12-22
---

# `prim =` allocates for every comparison in the production executor

`same_data` in `src/runtime/vm/src/data.rs` keeps the pairs still to compare
in a list it makes for each call, so comparing two `Int`s allocates once.
`counts` in `examples/io/wc.firth` compares each byte twice and allocates
twice a byte, which is all it allocates per turn since `dec.if-in-place`
(`todo.if-closure-cost`). That the list is the cause was read in the code and
not profiled.

## Done when

- Comparing two values that hold no others allocates nothing.
- A test counts the allocations of a loop that compares `Int`s and fails on
  the present code.
