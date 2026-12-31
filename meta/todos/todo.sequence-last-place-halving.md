---
node: firth.ecosystem.stdlib
status: open
created: 2026-12-31
---

# The last element, a fold with the place, and a search by halving

Found while writing about 20 larger programs. Three things that are often done with a
sequence have no word in `std:sequence.firth`.

**The last element, and the rest.** A sequence used as a stack has `prim seq.push`, and no
word for its top or for taking it off. A program writes them, and the order that comes
first to mind copies up to 128 KiB at every step:

```firth
: take-last (forall ρ; ρ xs:Seq Int -- ρ rest:Seq Int last:Int)
  locals { xs } { xs prim seq.len 1 prim - locals { i }
    { xs 0 i prim seq.slice  xs i prim seq.at } };
```

`xs` is still needed when the slice is made. With `xs i prim seq.at` first, and
`xs 0 i prim seq.slice swap` after it, the slice is the last use and cuts in place. Taking
off all elements one by one took:

| Elements | Slice first | Element first |
| --- | --- | --- |
| 4,000 | 0.07 s | 0.07 s |
| 16,000 | 0.13 s | 0.08 s |
| 80,000 | 0.17 s | 0.11 s |
| 160,000 | 0.22 s | 0.14 s |
| 320,000 | 0.34 s | 0.25 s |

These are user times of `firth run`, checking and compiling included (0.07 s with no
element), each the best of three on a shared machine on 31 December 2026. The build is of
`9fbe82a`, whose compiler, library and VM are those of `899942a` on `main`.

So the order costs little today. A slice of a sequence held elsewhere copies it when the
slice has up to 16,384 integers, and shares the blocks of a longer one
(`dec.sequence-blocks`). The copy matters for a stack that stays near that length for many
steps: taking off 16,000 elements cost about 3 µs more for each, and 4,000 no more that
could be seen. Before that decision the whole was copied at any length: with the toolchain of
`9c65acb`, single runs took 0.9 s, 3.9 s and 29.7 s for the last three rows, slice first.

**A fold with the place.** `seq.try-fold` gives its step the place of the element, but the
step has to leave a `Result`. `seq.fold` does not give it. A step that needs it goes over
the places and reads the element itself:
`0 xs prim seq.len seq.range 0 [ locals { acc i } { ... xs i prim seq.at ... } ] seq.fold`.

**A search by halving.** `seq.sort` sorts, but `seq.find` looks from the start, and
`map.get` finds only a key that is there. For `[1, 4, 9]` and 5, nothing in the library
finds the 4, the last element that is not above 5, in less than the length of the sequence.

## What it would help

The first would save every author two words, and gives the order that does not copy. The
others save a loop that is easy to get wrong by one.

## Acceptance criteria

- The library has a word for the last element, one for the sequence without it, and one for
  both. Each says what it leaves for an empty sequence. A run that takes `n` elements off a
  sequence held once copies no more for each at 1e5 than at 1e3, shown by `copied_bytes`.
- It has a fold whose step gets the place, and a search by halving that takes a test and
  leaves an `Option`. The comment says what must be true of the sequence.
- Each has cases with results written by hand, with an empty sequence, one element, and a
  value before the first and after the last, and a line in the list of
  `docs/firth-agent-guide.md`.

## Traceability

`todo.standard-library` ("an indexed walk"), `todo.harder-tier-sequence-gaps` (no pop),
`dec.sequence-blocks`.
