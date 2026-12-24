---
node: firth.toolchain.elaborator
status: open
created: 2026-12-24
---

# A word used without its import is reported without naming the import

```text
im.firth:1:24: error: `decimal.show` is not a defined word, primitive or local.
 1 | : main ( -- r:Text ) 5 decimal.show ;
   |                        ^^^^^^^^^^^^
```

`import "std:decimal.firth";` is all that is missing. The hint speaks of defining the
word, of its spelling, of `locals` and of every primitive, and never of an import.

## Acceptance criteria

- An unresolved name that a file of the standard library exports is reported with the
  `import` to add, and so is one that a file of the program exports which the file at
  fault does not import.
- A name that nothing exports gets no such hint.
- Tests with the exact expected message cover the three, and fail on the code as it is
  now.

## Traceability

Found in the review of row R5 of `docs/roadmap.md`. `todo.firth-command`.
