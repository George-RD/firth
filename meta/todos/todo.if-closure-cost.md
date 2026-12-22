---
node: firth.toolchain.elaborator
status: open
created: 2026-12-22
---

# Most steps of a compiled loop build closures for `if`

Found while making reads of kept values constant time
(`todo.seq-read-without-copy`). A local used in a branch of `if` is captured:
each branch is built with a `quote` and a `compose` for every local it uses,
and the branch that runs pushes them back. Both branches are built each time
round, though one of them is dropped.

Measured on `examples/io/wc.firth` (branch `claude/world-source`, not yet on
`main`) over 2,000 bytes on the production executor (branch
`claude/shared-values`): 225,331 steps, about 112 a byte. `quote`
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

The rule is not written in Lean. The figures are from bodies that a script
outside the repository made by applying it to all of `wc.firth`,
`decimal.firth` and the sieve. The Lean compiler rechecked and accepted the
bodies of `wc.firth` (14 words) and the sieve (9), and the patched `wc` gave
the expected output. The script does not cover branches that leave a local used
later in different places, quotations of unknown effect, or `call` and `dip`
with captures. None of the proofs has been redone, and nothing proves that
erasure keeps a program's meaning, so tests with independent expected results
have to show it.

## Done when

The steps a byte of `wc.firth` and its time on 1 MB are measured before and
after, and a loop over a text with three locals allocates nothing per turn or
the todo says why it must.
