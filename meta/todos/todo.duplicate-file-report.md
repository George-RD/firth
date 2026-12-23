---
node: firth.toolchain.elaborator
status: open
created: 2026-12-22
---

# Two files that define the same words give one error for each word

When a program imports two files that define the same words, such as a library
file and an older copy of it, `firth check` reports each word by itself. `calc`
got 17 errors of six lines each when `std:decimal.firth` began to use the
library's `checked` and `bytes` while `calc` still had its own. All of them
pointed at two `import` lines, and there were two things to do: remove two
imports. Each hint proposed to rename the word or put it in a vocabulary, which
is the wrong thing to do for a copy.

## Acceptance criteria

- Two files that share several names give one error, at the `import`, which
  names both files, gives the number of names and lists the first few.
- The hint says that one of the files may be a copy of the other, to be removed,
  before it speaks of renaming.
- `--json` still has every name.
- A test with the exact expected message shares three names between two files.

## Traceability

Found while moving `calc` onto the standard library (`todo.standard-library`).
Since `dec.private-names` only exported words clash, so there are fewer errors,
one for each exported word that the two share.
