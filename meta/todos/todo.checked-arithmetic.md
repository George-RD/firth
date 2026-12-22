---
node: firth.ecosystem.stdlib
status: open
created: 2026-12-22
---

# Arithmetic that reports overflow, and division that rounds towards zero

`prim +`, `prim -`, `prim *` and `prim div` trap when the exact result does
not fit an `Int`, and a program cannot catch a trap. So a program that has to
report an overflow must predict it. `prim div` and `prim mod` are Euclidean;
a program whose specification follows C, Java or Rust needs the quotient
rounded towards zero, and must correct the Euclidean one. Both are easy to get
wrong at the ends of the range: the least `Int` over -1, and the product of
two negatives.

`calc` needed all of it (`examples/tools/calc/lib/checked.firth`, 73 lines):
`checked.add`, `checked.sub`, `checked.negate`, `checked.mul`,
`checked.quotient` and `checked.remainder`.

## Acceptance criteria

- The words are in the standard library (`todo.standard-library`) with
  hand-written cases at both ends of the range, and `calc` imports them. The
  cases in `examples/tools/calc/lib/checked.cases.json` move with them.
- A failure is a `Result` or `Option` once declared data lands, in place of
  the value 0 and a flag; a zero divisor is decided there too (today it traps).
- Whether overflow should also be reported by primitives, which would do it in
  one step, is decided with the measured cost of the Firth words. New
  primitives change `Γ` and need a decision (rule 7).

## Traceability

Found while writing `calc` (`todo.real-programs`).
