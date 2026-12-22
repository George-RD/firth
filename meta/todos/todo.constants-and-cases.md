---
node: firth.language.surface
status: open
created: 2026-12-22
---

# Named constants, and choosing between more than two cases

A constant is a word with a full stack effect, and the short effect
`( -- n:Int )` will not do inside other words, because it has no row:

```text
: overflow (forall ρ; ρ -- ρ fault:Int) 7;
```

`calc` has 13 such words for the kinds of token and of fault
(`examples/tools/calc/tokens.firth`, `calc.firth`). They are plain integers,
so nothing stops a kind being used as a fault, or tells the author that a new
fault has no message. Choosing by one of them is a chain of `if`s, each inside
the last: `message` closes six at its end and `compare` five.

`json` has its kinds as variants and still nests, because it chooses by a byte or
by a test: `length-from` in `examples/tools/json/utf8.firth` and `digit-value` in
`escape.firth` go through three ranges, `read-constant` in `parser.firth` through
three words, and `parse-from` in `options.firth` through the end and three
arguments. An exhaustive `match` does not help there.

## Acceptance criteria

- The kinds and faults of `calc` are variants without payloads, taken apart
  with an exhaustive `match` (`todo.data-declarations-and-match`), and the
  constants for them are gone.
- What is left is decided: a short form for a constant that is a number or a
  text, and a choice between several conditions or integer values (an operator
  given as a byte) that does not nest. If either is refused, the decision says
  why.

## Traceability

Found while writing `calc`, and again in `json` (`todo.real-programs`).
