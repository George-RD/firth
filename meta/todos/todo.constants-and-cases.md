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

`calc` had 13 such words for the kinds of token and of fault. They are now cases
of variants, taken apart with an exhaustive `match`, so a new fault without a
message is an error. What is left is the choice by a value that is no variant.
`kind-of-byte` in `examples/tools/calc/tokens.firth` turns a byte into the kind
of a token with a chain of ten `if`s, each inside the last, and closes them all
at its end:

```text
[ b '<' prim = [ Operator.less Kind.operator ]
[ b '>' prim = [ Operator.more Kind.operator ]
[ Kind.bad ]
if ] if ] if ] if ] if ] if ] if ] if ] if ] if
```

`json` has its kinds as variants and still nests, because it chooses by a byte or
by a test: `length-from` in `examples/tools/json/utf8.firth` and `digit-value` in
`escape.firth` go through three ranges, `read-constant` in `parser.firth` through
three words, and `parse-from` in `options.firth` through the end and three
arguments. An exhaustive `match` does not help there. `todo.condition-chains` is
about the form of such a chain.

The first criterion is not met as written: the kind `operator` has a payload,
which operator it is. Without it the ten operators would be ten kinds as well,
and the two lists would have to be kept in step. The other kinds and all faults
have none, the matches are exhaustive and the constants are gone.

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
