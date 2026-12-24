---
id: dec.quotation-in-locals
nodes: [firth.language.surface, firth.toolchain.elaborator]
status: proposed
related: [dec.quotation-parameter-rows, dec.if-in-place, dec.type-system-specification, dec.real-software-direction, dec.agent-development-rules]
date: 2026-12-24
---
# The uses of a quotation held in a local run on one stack

Written by an implementing agent; the design was agreed with the coordinating
session. Not yet approved.

## Context

A value on the stack has one type, and a quotation's type says what lies below
the values it takes. Local quotations are not generalised
(`spec/types/type-system.md` section 2.2). So a quotation in a local has one
stack below its inputs. Two uses of the local often need two:

```
: twice (forall ρ; ρ x:Int -- ρ y:Int)
  [ 1 prim + ] locals { x q } { x q call q call };
```

At the first `call` the other copy of `q` lies below `x`, at the second it does
not. The program was refused, with `firth.type.occurs-check` or
`firth.type.callback-mismatch`. So was one that gave `q` to `seq.map` twice, and
one that ran a returned quotation twice (`todo.returned-quotation-reuse`).

For a quotation that a word declares as an input erasure already does what is
needed: it moves the values in its way off the stack around the call and back
(`dec.quotation-parameter-rows`, point 6).

## Decision

1. A word is erased as before first. If the checker accepts it, that is its
   program.
2. Where the checker refuses it, a local that holds a quotation of known effect
   is **parked**: each of its uses runs on the stack below all that the word (or
   the quotation around the block) took or made, with the values above that
   moved away and back as for an input quotation.
   Locals are parked one at a time, while that gets the check further. The rule
   is in `spec/surface/syntax.md` section 5.
3. A quotation around a parked local's block pays nothing: it is not itself
   tied to a stack. One that uses a parked local of the word around it is run
   on that local's stack.
4. A quotation whose uses still need two stacks is refused with the new code
   `firth.type.quotation-two-stacks`. The report names the local and both uses.
   It is given only when the check gets past the error with a quotation of its
   own at each use, so it is not a guess from the shape of the error.
5. The kernel, `Γ`, section 2.2, the typing rules and `ErasureRel` do not
   change. The checker types the program that erasure gives, whichever locals
   were parked.

## Consequences

- No program that was accepted changes its kernel program, result or cost.
- Each value moved takes 4 steps and each result put back 1, as for an input
  quotation (`examples/programs/README.md`). `twice` takes 13 steps.
- A quotation used and then returned to run on any stack is still refused, now
  with the true reason. Making a copy of the quotation for each such use would
  accept it; that is `todo.returned-quotation-reuse`.
- A word that is refused is erased and checked again, up to about the square of
  the number of locals that hold quotations.

## Alternatives rejected

- **Park every local used twice on a path**, decided before checking. It would
  raise the cost of programs accepted today, whose uses share a stack above
  other values, and refuse some of them, such as one that returns such a
  quotation at that row.
- **Copy the quotation at each use** instead. No values are moved, but a
  quotation that a word returned has no text to copy, so `returned` in the todo
  would stay refused, and the program grows with the uses.
- **Generalise local quotations** (section 2.2). It is a change of the type
  system, and the kernel's rules give a value one type.
