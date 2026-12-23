---
node: firth.toolchain.elaborator
status: open
created: 2026-12-23
---

# The result of a `^linear` quotation run inside `dip` is taken for a linear value

Found in the review of `dec.if-in-place`, and older than it: the compiler
before it refuses this too. The program is valid. It runs `f` once and
multiplies two copies of its Int result:

```firth
: w (forall ρ; ρ f:[ x:Int -- y:Int ]^linear b:Int -- ρ r:Int s:Int)
  [ 3 swap call dup ] dip locals { h } { prim * h } ;
```

It is refused with `firth.linearity.usage-mismatch`: "`*` in `w` is given a
linear value for an input that it may copy or drop." The value is an Int.
With `[ prim * ] dip` in place of the `locals` block it is accepted. The cause
was not traced; erasure is where quotations and locals meet
(`src/elaborator/Firth/Erasure.lean`).

## Done when

- The program is accepted and gives 9 and 5 for a quotation that returns
  its input and `b` 5, on every executor.
- A test holds that, and one that copies `f` itself is still refused.
