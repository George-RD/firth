---
node: firth.toolchain.elaborator
status: open
created: 2026-12-22
---

## Goal

A quotation held in a local, whether it was written there or a word returned it,
can be run on more than one stack and given to more than one word. Today it is
checked for the one stack it first runs on. Its row is one unknown, and another use
often has other values below it: the result of the first, or `q` itself, which stays
on the stack until its last use. Each of these is refused, the first with
`firth.type.callback-mismatch` and the others with `firth.type.occurs-check`:

```
: both (forall ρ; ρ xs:Seq Int ys:Seq Int -- ρ a:Seq Int b:Seq Int)
  [ 1 prim + ] locals { xs ys q } { xs q seq.map ys q seq.map };
: twice (forall ρ; ρ x:Int -- ρ y:Int)
  [ 1 prim + ] locals { x q } { x q call q call };
: adder (forall ρ; ρ n:Int -- ρ f:[ x:Int -- y:Int ])
  locals { n } { [ n prim + ] };
: returned (forall ρ; ρ -- ρ a:Int b:Int)
  3 adder locals { q } { 1 q call 2 q call };
```

The way out is to write the quotation again at each use, or to pass it to a word
that declares it as an input, which may run it more than once, with other values on
the stack.

## Acceptance criteria

- `both` is accepted and leaves `[2,3] [11]` for `[1,2] [10]`, `twice` leaves `7`
  for `5`, and `returned` leaves `4 5`, on the VM and the reference interpreter.
- A quotation whose type names the word's row still runs only there.
- Until then the report for such a call says what is wrong and gives the way
  out, a word that takes the quotation as an input, as
  `firth.type.callback-mismatch` already does for a word given one.
