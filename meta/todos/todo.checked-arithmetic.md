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

`calc` needed all of it (now `stdlib/checked.firth`):
`checked.add`, `checked.sub`, `checked.negate`, `checked.mul`,
`checked.quotient` and `checked.remainder`.

## Acceptance criteria

- Done: the words are in the standard library with hand-written cases at both
  ends of the range, and `calc` imports them. A failure is `Option.none`, and so
  is a divisor of 0.
- Whether overflow should also be reported by primitives, which would do it in
  one step, is decided with the measured cost of the Firth words. New
  primitives change `Γ` and need a decision (rule 7).

## Traceability

Found while writing `calc` (`todo.real-programs`).
