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

Division that rounds to the nearest is missing as well (found while writing about 20 larger
programs). 7 divided by 4 is 1 with `prim div` and with `checked.quotient`, and the nearest
is 2. The usual way, to add half the divisor first, is wrong for a half below 0 and near the
end of the range:

```firth
: nearest ( a:Int b:Int -- q:Int ) locals { a b } { a b 2 prim div prim + b prim div };
```

leaves -1 for -6 and 4, where rounding a half away from zero gives -2, and traps for
9223372036854775807 and 4, whose result fits.

## Acceptance criteria

- `std:checked.firth` has a quotient rounded to the nearest, a half away from zero, that
  leaves `Option.none` when the result does not fit and for a divisor of 0. Its cases are
  written by hand: every pair of signs, an exact half, just below and above one, an odd and
  an even divisor, and both ends of the range as `a` and as `b`.
- Done: the words are in the standard library with hand-written cases at both
  ends of the range, and `calc` imports them. A failure is `Option.none`, and so
  is a divisor of 0.
- Whether overflow should also be reported by primitives, which would do it in
  one step, is decided with the measured cost of the Firth words. New
  primitives change `Γ` and need a decision (rule 7).

## Traceability

Found while writing `calc` (`todo.real-programs`).
