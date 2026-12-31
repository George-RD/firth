---
node: firth.ecosystem.stdlib
status: open
created: 2026-12-15
---

## Goal

A standard library written in Firth that real programs use
(`dec.real-software-direction` section 1 R3, work order line 10; PRD S4).
Today `stdlib/` has option, result, sequence, text, bytes, checked, decimal and
map, each word with a comment and hand-written cases, and `core.firth` with
four stack shuffles, an example and two proved words. The shuffles
(`core.identity`, `core.duplicate-int`, `core.discard-int`, `core.exchange-int`) and
`core.example` have no `firth test` case, and no program uses them. The Lean tests
check their types and the kernel programs they become (an empty one, `dup`, `drop`,
`swap`, and the example's own), and no result.

Still open below: abs and clamp on integers, and, or and not as words (`prim =`
compares two `Bool`), and the programs that use the library:
`calc`, `json`, `csv`, `inventory` and `count`, the tools in `examples/tools`, do.

`bytes.space?`, and with it `text.words` and `text.trim`, takes four bytes for
white space. Counting words needs the vertical tab (11) and the form feed (12) as
well, so `space?` in `examples/tools/count/counts.firth` is a test of its own.
Either the library's takes all six, as C's `isspace` does, or its comment says
which it leaves out and why.

`decimal.parse` allows leading zeros. `inventory` does not, so `read.whole-number` in
`examples/tools/inventory/reading.firth` looks for one first. Either the library has a
parse that refuses them, or the comment of `decimal.parse` says how to.
Larger programs, about 20, met the same with a field of digits alone: `"-7"` and
`"0000000007"` are both numbers to `decimal.parse`, so a program that allows no sign, or at
most so many digits, tests for that first. A parse for digits only, with the greatest number
of digits given, would do both. (`todo.text-class-words` has the test and the padding.)

`map.get` and `map.put` are proved and recorded (`src/proofs/Stdlib/Map.lean`): the
map's lookup after insert, from the criterion about proofs. So are `text.lines` and
`text.words` (`src/proofs/Stdlib/Text.lean`), `decimal.show` and `decimal.parse`
(`src/proofs/Stdlib/Decimal.lean`), and the sort: `seq.sort` leaves the same elements
sorted, and is stable (`src/proofs/Stdlib/Sequence.lean`; the record does not cover a test
that calls a word of the importing program). That is the subset the
criterion about proofs asks for at least. `seq.fold`, `seq.map`, `seq.filter` and
`seq.find` are proved too, for integers and any quotation that does, within some bound
and with its arguments alone, what a function says of the elements (for `seq.find`, up to
the first one wanted), and that calls no word of the importing program
(`src/proofs/Stdlib/SequenceWords.lean`).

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
- Integer to decimal and back are `decimal.show` and `decimal.parse` in
  `stdlib/decimal.firth`, with cases at both ends of the range, and programs
  import them with `import "std:decimal.firth";`
  (`dec.standard-library-imports`). `decimal.parse` leaves a
  `Result Int DecimalError`: `malformed` for a text that is not a number and
  `too-large` for a number that no `Int` can hold.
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
checked arithmetic, which have moved here. Its search of a set of bytes one at a
time was slow enough to be replaced by ranges.
