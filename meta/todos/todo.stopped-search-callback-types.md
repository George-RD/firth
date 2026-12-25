---
node: firth.toolchain.elaborator
status: open
created: 2026-12-25
---

## Goal

A report does not say that a word may be right when the types at its fault show that it
is not.

A word whose search for the stacks of held quotations stops at its limit
(`dec.quotation-in-locals`, point 5) is refused with the checker's first report and the
sentence "This word may be right all the same, or have another fault". One that stops at
a `match` is the exception: it is reported at the `match`, with a sentence of its own,
and is not meant here. Some first reports show a real mistake that no choice of stacks repairs, and the sentence is then
wrong. The first one found is a quotation given to a word that declares it for values of
another plain type:

```python
import sys
n = int(sys.argv[1])
print(": bool (forall ρ; ρ x:Int f:[ ρ a:Bool -- ρ b:Int ] -- ρ y:Int) drop drop 1 ;")
print(": int (forall ρ; ρ x:Int f:[ ρ a:Int -- ρ b:Int ] -- ρ y:Int) call ;")
print(": w (forall ρ; ρ -- ρ r:Int) [ 1 prim + ] [ 1 prim + ] locals { p q } { 1 p bool drop "
      + "true [ 0 q int p int ] [ 7 q int 0 q call prim + ] if [ 1 " + "1 " * n + "prim + " * n
      + "] call drop } ;")
```

With the argument 2000, `firth check` rightly reports that `bool` declares `f` as a
quotation that takes Bool and that the one given takes Int
(`firth.type.callback-mismatch`), and then adds the sentence. With 10 the report is the
same without it. Each of these in place of `1 p bool drop` gives the sentence at 2000 and
not at 10 too:

- `p 1 prim + drop`: a quotation where an Int is needed
  (`firth.type.primitive-input-mismatch`), and the same for the input of a word;
- `true [ p ] [ 1 ] if drop`: branches that leave a quotation and an Int
  (`firth.type.branch-mismatch`);
- `true [ p ] [ [ true prim and ] ] if drop`: branches that leave quotations of
  different plain types (the same code).

These are the cases found, not a proof that there are no more. The cause is that
`aboutValues` in `src/elaborator/Firth/Pipeline.lean` does not take these reports for
ones about values: it leaves out the callback report, and any two types of which one is
a quotation. So the search also runs to its limit.

A reviewer's proposal for the callback case alone: in `stopped` there, leave the sentence out when the first
report is a callback fault with the reason `.types` whose differing types are known and
are not quotations. It changes no acceptance.

## Acceptance criteria

- For each program above, with 2000 the report has the same message and first hint as
  with 10, and does not say that the word may be right. A test holds each, and fails on
  today's code.
- A stopped search whose first fault may come from the stack or from a type
  that is not known keeps the sentence, with a test.
- The words accepted do not change.
