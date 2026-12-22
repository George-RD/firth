---
node: firth.ecosystem.stdlib
status: open
created: 2026-12-15
---

## Goal

A standard library written in Firth that real programs use
(`dec.real-software-direction` section 1 R3, work order line 10; PRD S4).
Today `stdlib/core.firth` holds four stack shuffles, an example and two
proved words.

## Acceptance criteria

- Written in Firth over the primitives of `Γ`, with nothing done in host
  code that Firth can do (rule 6):
  - sequences: map, fold, filter, find, any, all, reverse, sort, take, drop,
    range, zip or an indexed walk;
  - integers: min, max, abs, clamp, and the bit operations if `Γ` has them,
    otherwise a filed gap;
  - booleans: and, or, not as words; equality on `Bool`;
  - text: split on a byte, join, trim, starts-with, find, decimal to integer
    and integer to decimal, lines; where a byte or a text first occurs
    in a text, and that it does not; whether a byte is one of a given set; a way
    to build a text from several parts, integers among them, without a
    `prim text.concat` after each;
  - bytes: digit, letter and white space, a range test, and names for the bytes
    that no character literal can show (tab, newline, carriage return);
  - checked arithmetic (`todo.checked-arithmetic`);
  - `Option T` and `Result T E` with their combinators;
  - a map from keys to values over `Int` and `Text` keys, with insert,
    lookup, remove and an ordered walk, and a stated cost for each.
- Each word has a documented effect and at least one case with a
  hand-written expected result, run by `firth test` on the VM and the
  reference interpreter.
- A subset is proved in Lean and recorded in `src/proofs/records.json`: at
  least the sort (a sorted permutation of its input) and the map's lookup
  after insert. The roadmap says which words are proved and which are only
  tested.
- At least three of the `todo.real-programs` programs import the library and
  use it, the inventory allocator among them (it is the M1 component S4
  names). S4 moves to Met only in its own PR (rule 1).
- Integer to decimal and back exist as `decimal.show` and `decimal.parse` in
  `examples/io/decimal.firth`, with cases at both ends of the range; they move
  here once a program can import the library from where it is
  (`todo.library-search-path`). The contract to keep for now is not that one
  but the one in `examples/tools/calc/lib/decimal.firth`:
  `decimal.parse ( t:Text -- value:Int number:Bool fits:Bool )`, where `number`
  is false for a text that is not a number and `fits` is false for a number
  that no `Int` can hold. `calc` reports the second as `number too large`, and
  the single flag of `examples/io/decimal.firth` cannot tell the two apart. The
  two flags should become a `Result` with those two errors once declared data
  lands (`todo.data-declarations-and-match`).
- Every missing primitive found while writing it is a todo, not a
  workaround.

## Traceability

`dec.real-software-direction` section 1 (R3) and PRD S4. Needs
`todo.text-values`, `todo.first-class-data`,
`todo.quotation-typed-parameters`, `todo.generic-words`,
`todo.data-declarations-and-match` and, for its cases, `todo.firth-command`;
the criterion that programs use the library also needs `todo.real-programs`,
whose programs need `todo.world-io`. Gaps reported by
S7 authors (`todo.harder-tier-sequence-gaps`, `eval/s7/README.md`): slice,
concat, min, max, abs, Bool equality, short-circuit and/or. `calc` had to
write its own table from names to integers, byte classes, decimal text and
checked arithmetic (`examples/tools/calc/lib/`); its table is a candidate for
the map, and its search of a set of bytes one at a time was slow enough to be
replaced by ranges.
