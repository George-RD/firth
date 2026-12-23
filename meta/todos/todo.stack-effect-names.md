---
node: firth.language.surface
status: open
created: 2026-12-22
---

# A name for a stack effect that many words share

Words that pass the same state to each other repeat the same stack effect. When
`calc` kept its state in several values, seven words of its grammar each carried
an effect of two lines, and two more differed only by one more input.

`calc` now has its state in a record, and what the words of the grammar repeat
(`examples/tools/calc/parser.firth`) is one line:

```text
(forall ρ; ρ now:Parser -- ρ now:Parser value:Result Int Problem)
```

A change to the state is one change, in the record. A change to what the words
give, such as another type for `Problem`, would still edit each of them.

## Acceptance criteria

- A decision says whether a program can name a stack effect, or a part of one
  such as a run of inputs, and how the name is written, exported and shown in
  diagnostics; or it records why declared records
  (`todo.data-declarations-and-match`) are enough. `calc` has been rewritten
  with them, so this can be decided.
- If names are added they are sugar: the checked type of a word is the same
  with the name and with the effect written out, and a test shows it.

## Traceability

Found while writing `calc` (`todo.real-programs`).
