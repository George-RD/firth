---
node: firth.ecosystem.stdlib
status: open
created: 2026-12-31
---

# Text words for a class of bytes, and a search from the end

Found while writing about 20 larger programs. The words of `std:text.firth` that cut a
text have a fixed class of bytes, and all of them look forwards.

```firth
import "std:text.firth";
: parts ( -- a:Seq Text b:Seq Text )
  "a\rb c" text.words  "a  b" ' ' text.split-byte;
```

leaves `["a","b","c"]` and `["a","","b"]`. `text.words` and `text.trim` take a carriage
return and a newline for white space as well as a space and a tab. So a format that
separates by spaces and tabs alone loses a carriage return, and nothing says so.
`text.split-byte` takes one byte and leaves the empty parts. `text.place-where` takes a
test, but only goes forwards, as do `text.byte-from`, `text.find` and `text.find-byte`:
the last `.` of `"a.b.c"` needs a loop of the program's own.

Two more are missing in the same way:

- Whether every byte of a text passes a test. It is written
  `t 0 [ bytes.digit? prim not ] text.place-where t prim text.len prim =`, with `not` in
  place of the test that is meant.
- A pad with another byte than a space. `7 decimal.show 3 text.pad-left` leaves `"  7"`,
  and nothing in the library leaves `"007"`.

## What it would help

Programs that read a format given to them would say in one line which bytes separate, and
would not lose a byte that the format does not name. Each now has a loop for it.

## Acceptance criteria

- The library has forms of `text.words` and `text.trim` that take the test as a quotation,
  a word for the last place whose byte passes a test, one that says whether every byte
  does, and a pad to a width with a given byte. Each says what it leaves for an empty text
  and when no byte passes.
- `text.words` and `text.trim` keep what they do and what is proved of `text.words`. Their
  comments name the bytes that they take for white space. This settles the question about
  the vertical tab and the form feed in `todo.standard-library` too.
- Each has cases with results written by hand, with a carriage return among them, and a
  line in the list of `docs/firth-agent-guide.md`.

## Traceability

`todo.standard-library`. `todo.text-search-cost` is about what a search costs, and
`todo.text-utf8` about characters.
