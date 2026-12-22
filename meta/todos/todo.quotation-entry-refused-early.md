---
node: firth.toolchain.agent
status: open
created: 2026-12-21
---

## Goal

`firth run` refuses, before it runs anything, an entry whose declared output
holds a quotation. A word can now declare one
(`todo.quotation-typed-parameters`). Today such an entry runs to its end and
only then is reported as a tool failure (exit 69, "its final stack holds a
quotation, which has no JSON form"), after any effect it had.

## Acceptance criteria

- `firth run examples/programs/callbacks.firth --entry adder --stack '[5]'`
  is a usage error (exit 64) that names the output, and nothing runs. An
  entry with a quotation as an input is refused the same way, naming the
  input: today it gets "initial stack does not match its declared input
  count" when the stack leaves it out.
- `firth_run.py` does the same, and `firthCliTest` covers both.

## Traceability

Found while building `todo.quotation-typed-parameters`; asked for by the
review of the world and elaborator designs (MISS-12).
