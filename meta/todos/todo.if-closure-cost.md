---
node: firth.toolchain.elaborator
status: done
created: 2026-12-22
---

# Most steps of a compiled loop build closures for `if`

Found while making reads of kept values constant time
(`todo.seq-read-without-copy`). A local used in a branch of `if` is captured:
each branch is built with a `quote` and a `compose` for every local it uses,
and the branch that runs pushes them back. Both branches are built each time
round, though one of them is dropped.

Measured on `examples/io/wc.firth` over 2,000 bytes on the production executor:
225,331 steps, about 112 a byte. `quote`
(31,333), `compose` (31,333), `PUSH_CAPTURE` (21,314) and `PUSH_QUOTE`
(19,333) are 46 per cent of them, and the `pick` or `roll` that brings each
captured value to the top is another 14 per cent. On the 3 MB input the run
takes 19 s of processor time, about 58 ns a step. An instruction profile
(callgrind, 2,000 bytes) puts about a quarter of the instructions in the
allocator and `memcpy`, nearly all of it for closures.

## Candidate fixes

- **Chosen: erase both branches of a literal `if` in place.** Each branch of
  `[ a ] [ b ] if` is erased from the tracked stack that is left once the
  condition is taken, so the locals stay where they are. A branch first drops
  the locals that neither it nor the code after the `if` uses, moves a local
  at its last use and copies it otherwise. Both branches must end in the same
  abstract stack; if a local used after the `if` sits in different places,
  moves are added at the end of a branch. Both branches are then literal
  quotations without captures, and closures remain only for quotations that
  really are values. This changes the kernel term that existing programs erase
  to, and so their cost, the proofs that follow those bodies step by step
  (`abs`, `gcd`, `core.min-int`, `core.max-int`, the inventory allocator) and
  the pinned exports. The kernel, `Γ`, the lowering, the target format and the
  VM do not change. It also accepts a linear local used once in each branch,
  which is refused today, so it needs a decision record. It is to start from
  `main` once quotation parameters, generic words and primitive keys have
  merged, since all three change `Erasure.lean` or every export.
- Rejected: recognise the closure-building steps when the production executor
  loads a program, and run them as one. A prototype took about as little time,
  but the steps and the kernel cost stay as they are, and it adds about 250
  lines to code with no proof.
- Rejected: a branch instruction in the target. After the chosen fix it would
  save at most 17 per cent of the steps left in `wc`, for a new opcode, image
  format and proof cases.
- Make closures cheaper in the production executor, for example with a few
  captures stored inline. That leaves the steps, and so the kernel cost, as
  they are.

### Measured on a prototype of the chosen fix

| | now | in place |
| --- | --- | --- |
| `counts` of `wc.firth`, 2,000 bytes: steps | 225,296 | 114,094 |
| the same: kernel cost | 203,920 | 114,094 |
| the same: allocations at 300 and 2,000 bytes | 22,309 and 130,406 | 7,526 and 7,526 |
| `prime-count` of the sieve at 200,000: steps | 26,203,114 | 13,018,734 |
| the same: kernel cost | 23,606,739 | 13,018,734 |
| the same: allocations at 1,000 and 2,000 | 62,128 and 125,411 | 2,796 and 2,797 |

What is left of the allocations is loading the image: none are made per turn.

Those figures are from bodies that a script outside the repository made.

### Measured on the compiler

`dec.if-in-place`, on the production executor, before and after; the results
are the same. Times are the best of three on a shared machine.

| | steps | kernel cost | allocations |
| --- | --- | --- | --- |
| `counts`, 2,000 bytes | 221,213 to 114,106 | 200,747 to 114,106 | 127,141 to 4,019 |
| `counts`, 100,000 bytes | 11,057,369 to 5,701,276 | 10,033,795 to 5,701,276 | 6,356,127 to 200,019 |
| `prime-count`, 20,000 | 2,491,133 to 1,235,594 | 2,244,189 to 1,235,594 | 1,316,209 to 28 |
| a loop with a `match`, 100,000 turns | 16,675,043 to 6,250,025 | 15,375,041 to 6,250,025 | 9,075,060 to 575,032 |
| sorting 100,000 `Int`s | 157,312,622 to 150,012,686 | 155,812,636 to 150,012,686 | 13,138,700 to 3,938,780 |

`counts` on 100,000 bytes takes 0.18 s where it took 0.62 s, and the `match`
loop 0.29 s where it took 0.96 s. The whole program, `wc.firth` on a text of
1,000,000 bytes, takes 1.7 s where it took 4.8 s. The sort gains least because its loops were
written to keep their state on the stack and out of the branches.

The sieve allocates nothing per turn. `counts` still allocated twice a byte
then. By the code this was `prim =`, which made a list for each comparison
(`same_data` in `src/runtime/vm/src/data.rs`), and not a closure
(`todo.equality-allocates`).

## Done when

The steps a byte of `wc.firth` and its time on 1 MB are measured before and
after, and a loop over a text with three locals allocates nothing per turn or
the todo says why it must.
