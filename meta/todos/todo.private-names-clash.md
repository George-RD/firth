---
node: firth.toolchain.elaborator
status: done
created: 2026-12-22
---

# A library's private words take names from the programs that use it

A program is one dictionary (`dec.multi-file-imports`), so a word that a file
does not export still takes its full name from every other file. The author of
a program cannot see that word, and cannot call it, but cannot define one of
the same name either. With the standard library on `claude/stdlib-data`:

```text
import "std:text.firth";
vocab text { : space-start ( -- r:Int ) 2; }
: main ( -- r:Int ) 1;
```

`firth check` answers, with `firth.name.duplicate-canonical`:

```text
error: `text.space-start` is also defined in `std:text.firth`, which this file imports. A program has one word of each name, whichever file defines it.
```

`text.space-start` is in no list of what the library offers. So a private helper
is part of a library's interface: adding one to a file of `stdlib/` can break a
program that was correct, and it does so for files that the program imports only
through others. `calc` could not keep its own `checked` words once
`std:decimal.firth` used the library's.

## State

Done by `dec.private-names`, which says how a private word is named from
outside. The example checks. `privateNames` in
`src/compiler/FirthImportsTest.lean` has a case in which each file calls its own
word, and planted joins that are refused, one of which leaves private names as
they are.

## Acceptance criteria

- Where files are joined into one dictionary, the name of every word that its
  file does not export is made private to that file. It then clashes with no
  name in another file and cannot be called from one. Two files that export the
  same name are still refused.
- The private name can be written in no source file, and says which file it is
  from, so that a report, a trap or a cost names the word and its file.
- `firth.name.not-exported` still says that the word exists and in which file.
- The example above checks, and a case shows that each file calls its own
  `text.space-start`. A planted join that leaves private names as they are is
  refused.
- What names words from outside (the exports to Lean, `--entry`, the proof
  records) keeps working for words that are not exported, or a decision says
  how such a word is named from then on.
- The amendment to `dec.multi-file-imports` is recorded in a decision.

## Traceability

Found while writing the standard library (`todo.standard-library`), which every
program imports from now on, so the number of names taken only grows.
