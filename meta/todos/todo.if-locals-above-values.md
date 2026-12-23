---
node: firth.toolchain.elaborator
status: open
created: 2026-12-23
---

# A branch that uses a local pays for every operation on a value below other locals

Found in the review of `dec.if-in-place`. The branches of a literal `if` run
with the locals on the stack. An operation on a value that lies below locals
moves them out of its way each time. Where neither branch uses a local, the
whole `if` runs below them when that is cheaper (`mayRunBelow` and
`cheaperApart` in `src/elaborator/Firth/Erasure.lean`). Where a branch uses one,
it does not:

```firth
: w (forall ρ; ρ x:Int a:Int b:Int c:Int -- ρ r:Int)
  locals { a b c }
  { dup 0 prim < [ OPS a prim + ] [ 1 prim + OPS a prim + ] if
    a prim + b prim + c prim + } ;
```

`OPS` is `dup prim * 7 prim mod`, written k times. Steps with `x` 3 and every
other input 1, on the production executor, against the compiler before the
decision. "Named" is the same program with `x` a local too:

| locals | k | now | before | named, now |
| --- | --- | --- | --- | --- |
| 3 | 1 | 83 | 68 | 21 |
| 3 | 4 | 158 | 101 | 33 |
| 3 | 8 | 258 | 145 | 49 |
| 3 | 40 | 1,058 | 497 | 177 |
| 5 | 4 | 261 | 142 | 37 |
| 5 | 40 | 1,665 | 538 | 181 |

Until this is done the remedy is to name the value.

## To decide

Comparing the two forms here as well would be the short way. It would bring
back closures, whose allocations the steps do not show, and it cannot hold a
linear local. Moving the value above the locals once, at the start of the
branch, needs neither.

## Done when

- The program above costs no more than before the decision for every row, and
  builds no closure, or a decision says why not.
- A case in `FirthErasureTest.lean` holds that, with the present form planted as a
  failure.
