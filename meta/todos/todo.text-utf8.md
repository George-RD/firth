---
node: firth.ecosystem.stdlib
status: open
created: 2026-12-23
---

# UTF-8 in the standard library

A `Text` is bytes, and the library has no word that knows the characters in it.
A program that must refuse bytes that are not UTF-8, go through a text by
character or make a character from its number has to write the rules itself.
`json` does, in the 71 lines of `examples/tools/json/utf8.firth`: how long the
character at a place is, with the overlong forms, the encoded surrogates and the
numbers above U+10FFFF refused (`length-at`), whether a byte is a later one of a
character (`later-byte?`), and a number as UTF-8 (`encode`).

## Acceptance criteria

- The library has words for the length of the character at a place, or that none
  valid starts there; for whether a whole text is valid UTF-8; and for the
  character of a code point as a text. Each says what it does with a number that
  is no character, a surrogate among them.
- Their cases are written by hand from table 3-7 of the Unicode Standard: the
  first and last character of each length, each kind of invalid sequence, and one
  cut short.
- `json` uses them, and `utf8.firth` is gone.

## Traceability

Found while writing `json` (`todo.real-programs`). `todo.standard-library`,
`todo.text-literal-bytes`.
