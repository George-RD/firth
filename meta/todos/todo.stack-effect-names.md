---
node: firth.language.surface
status: open
created: 2026-12-22
---

# A name for a stack effect that many words share

Words that pass the same state to each other repeat the same stack effect.
In `examples/tools/calc/calc.firth` seven words of the grammar each carry

```text
(forall ρ; ρ names:Text slots:Seq Int line:Text at:Seq Int
  -- ρ names:Text slots:Seq Int line:Text at:Seq Int value:Int)
```

and two more differ only by one more input. A change to the state, such as one
more value, edits all nine, and a reader must compare them to see that they
agree.

## Acceptance criteria

- A decision says whether a program can name a stack effect, or a part of one
  such as a run of inputs, and how the name is written, exported and shown in
  diagnostics; or it records why declared records
  (`todo.data-declarations-and-match`) are enough. With records the state
  above is one or two values, so decide after `calc` has been rewritten with
  them.
- If names are added they are sugar: the checked type of a word is the same
  with the name and with the effect written out, and a test shows it.

## Traceability

Found while writing `calc` (`todo.real-programs`).
