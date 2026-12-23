---
node: firth.language.surface
status: open
created: 2026-12-22
---

# A text literal for any byte

A string takes the escapes `\\`, `\"`, `\n`, `\r` and `\t`, and no byte by its
number. So a text with a backspace, a form feed or a byte that is not UTF-8
cannot be written as one:

```text
: controls ( -- t:Text ) "\b\f";
```

is refused with `firth.syntax.invalid-escape`. The way round it is a sequence
of integers, `{ 8 12 } prim text.from-bytes`, in which the reader has to know
each number and the characters that could be read are numbers too. `json` does
this for the bytes of its short escapes (`meanings` in
`examples/tools/json/escape.firth`) and for the byte order mark (`skip-mark` in
`parser.firth`).

## Acceptance criteria

- `\b`, `\f` and a byte by its number can be written in a string, or a decision
  says why not. It fixes the form of the number, and says what it means above
  127, where one byte is not a character: a `Text` is bytes.
- An escape that is cut short or out of range is refused, with a case that
  shows it, and `docs/firth-agent-guide.md` section 2 lists the escapes.
- `escape.firth` and `parser.firth` of `json` write these texts as literals.

## Traceability

Found while writing `json` (`todo.real-programs`).
