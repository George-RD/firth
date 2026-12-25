---
id: dec.quotation-in-locals
nodes: [firth.language.surface, firth.toolchain.elaborator]
status: accepted
related: [dec.quotation-parameter-rows, dec.if-in-place, dec.type-system-specification, dec.real-software-direction, dec.agent-development-rules]
date: 2026-12-24
---
# The uses of a quotation held in a local run on one stack

Approved by the coordinating session
(https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K) under
`dec.real-software-direction`, after independent review.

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
   Where erasure sees more than eight such locals run on two stacks, they are
   parked together first. Which others to park is searched for, always from the
   place of the error,
   so the order in which a block names its locals decides nothing. The rule is
   in `spec/surface/syntax.md` section 5.
3. A quotation around a parked local's block pays nothing: it is not itself
   tied to a stack. One that uses a parked local of the word around it is run
   on that local's stack.
4. The new code `firth.type.quotation-two-stacks` names a local and two of its
   uses. It is given when the check gets past the error with a quotation of its
   own at every use, and no longer does once those two uses share one, wherever
   the local is parked, with the others parked as the search left them. So it is
   not a guess from the shape of the error. A refusal that no such pair explains keeps the checker's own report: where the
   quotation takes or leaves a quotation, where erasure does not know its
   effect, and where the pair is not among the locals and uses nearest the
   error (four or eight locals, eight uses).
5. The kernel, `Γ`, section 2.2 and the typing rules do not change. `ErasureRel`
   has no new constructor, but it holds of more programs than before: a block
   may now mark any of the names it binds as parked, and the states it relates
   record the stack a parked quotation runs on. So `erase_sound_under`, whose
   text is the same, says less: not which locals are parked, nor that they are
   parked only after a refusal. Nothing accepted rests on that. The checker
   types the program that erasure gives, whichever locals were parked.

## Consequences

- No program that was accepted changes its kernel program, result or cost.
- One expected result changes. `ElaboratorDiagnosticsTest` expected
  `3 adder locals { q } { 1 q apply 2 q apply }` to be refused with
  `firth.type.callback-mismatch`. It is one of the programs that
  `todo.returned-quotation-reuse` asks for, and is accepted. That report keeps
  a test, with a quotation that never returns.
- Each value moved takes 4 steps and each result put back 1, as for an input
  quotation (`examples/programs/README.md`). `twice` takes 13 steps.
- The criteria of `todo.returned-quotation-reuse` on main are met or replaced
  here, under the same approval: `both`, `twice` and `returned` are accepted with
  the results it states, and its report until then gives way to criteria for what
  is still refused.
- Still refused, each with a way out (`todo.returned-quotation-reuse`): a
  quotation run in the word and also returned to run on any stack, one returned
  twice, and one that leaves a quotation which is run each time, as what it
  leaves is held by no local. So is one used at two types of value, as section 2.2
  has it: `[ some-seq ] locals { q } { 1 q call "a" q call }`. Making a copy of
  the quotation for each use would accept them where it is written in the word.
- The search does not try every choice of locals, so it can refuse a word that
  another choice makes acceptable. Of 6,465 random words that the checker first
  refuses, 5,181 of them from a generator that also writes values of an undecided
  type (`Option.none`, `prim seq.empty`), each was checked against every choice of
  up to nine of its locals. One was refused wrongly, and its report names two uses
  of a local that is not to blame: two others had to be parked.
- **A word that needs parking takes longer to check, whether it is accepted or
  refused.** The word is erased and checked again after each step of the search,
  up to about 33 times where nothing helps, and some dozens of times more to find
  the two uses to report. Each of those takes as long as the word itself, which
  grows with its uses and with the values it moves. Parking many at once and
  asking first whether two stacks can be to blame keeps most words to a few
  checks. An error between two values of different known types ends the search at
  once. Measured with `firth check` on a shared machine, each quotation used
  twice (before: 0.05 to 0.2 s for all of these, as the first use was refused):

  | Word | 24 held | 48 held |
  |---|---|---|
  | accepted, `x q call x q call prim + prim +` for each | 1.1 s | 3.8 s, then past a limit of the compiler |
  | the same with a wrong value at the end | 0.2 s | 1.8 s |
  | results left on the stack, a wrong value at the end | 0.7 s | 9 s |
  | `if` whose branches leave different stacks at the end | 1.5 s | 21 s |
  | a quotation also returned (`firth.type.quotation-two-stacks`) | 1.6 s | 15 s |

  A word that calls other refused words is checked again for each of them, but the
  two uses are looked for only once: with 12 held quotations and 6 refused
  callees 0.2 to 3.3 s, with 24 and 3 callees 0.8 to 1.3 s, and with 8, each used
  four times, and 6 callees 3.7 s.
- Parking many at once can park one that need not be, which costs its uses the
  steps of the moves. It is done only above eight locals.
- In a word with more than four held locals the search can end sooner than it
  could, with a true report of an earlier place.
- That bound can cost a better report: in a word with many held quotations the
  checker's own report may stand where the new code would apply.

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
