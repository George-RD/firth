---
node: firth.toolchain.elaborator
status: open
created: 2026-12-23
---

# Refusing a mistake under nested `if`s with their own locals is slow

Found in the review of `dec.if-in-place`. The time to refuse a type error grows
about one power faster than before where each nested `if` has a `locals` block
of its own. Start with `"z" prim +` and wrap it n times in

```firth
dup locals { q } { dup i prim < [ ... ] [ 2 prim * 1 prim + ] if q prim + }
```

inside `: w (forall ρ; ρ x:Int i:Int -- ρ r:Int) locals { i } { ... } ;`.
Processor seconds of `firth check`, measured by the reviewer:

| levels | now | before |
| --- | --- | --- |
| 10 | 0.29 | 0.15 |
| 20 | 2.1 | 0.41 |
| 30 | 9.7 | 1.05 |
| 40 | 30.5 | 2.1 |

With a nested `if` in the other branch too, 40 levels take 53.1 against 3.3.
This is about the fourth power of the depth, and not exponential. The same
programs without the mistake take at most 0.45 s. `FirthErasureTest.lean` bounds the
number of `if`s erased for `else if` chains only.

Finding the right place for a mistake about `^linear` quotations in nested
`if`s is quadratic in the depth: 0.07 s to 0.31 s at 80 levels and 0.11 s to
1.13 s at 160, before and after the last commit of #302 (measured by its
reviewer).

## Done when

- `FirthErasureTest.lean` bounds the work for this shape too, with a planted failure.
- The time at 40 levels is within a small factor of what it was, or the todo
  says why it cannot be.
