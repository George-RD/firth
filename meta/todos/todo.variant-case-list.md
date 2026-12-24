---
node: firth.language.surface
status: open
created: 2026-12-23
---

# No list of the cases of a variant

Found while writing `examples/tools/count`. Its variant `Count` has one case for
each thing that can be counted, none with a payload. The letter of an option, its
long name and the way to count are words with an exhaustive `match`, so a new case
that lacks one of them is refused. To find the count for a letter, or to put the
chosen counts in the order of the columns, the program goes through all the cases,
and `counts.all` in `counts.firth` writes them down by hand:

```text
prim seq.empty
Count.lines prim seq.push
Count.words prim seq.push
Count.characters prim seq.push
Count.bytes prim seq.push
Count.longest-line prim seq.push
```

A case that is added to `Count` and forgotten here is no error. The program then
answers as if its option did not exist. Only a test can find that.

## Acceptance criteria

- A decision says whether a variant whose cases have no payload gets a word that
  leaves all of them in the order of the declaration, such as `Count.all`, or why
  not. It says what happens for a variant with a payload in some case, and to a
  program that has a case or a word of that name.
- If it does, `counts.all` is gone, and a case with a hand-written result shows
  the order.

## Traceability

`todo.data-declarations-and-match`, `todo.sequence-literals` (variants have no
literal, so each case is a push of its own), `todo.real-programs`.
