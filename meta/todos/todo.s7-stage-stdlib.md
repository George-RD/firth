---
node: firth.toolchain.agent
status: open
created: 2026-10-11
---

# Give S7 Firth authors the standard library

The harder tier's scored run of 11 October 2026 gave its Firth authors no
standard library: `tier.py` scores each answer from a source root that holds
only that answer, so an `import` of `stdlib/` cannot resolve, and the prompt
said not to import (pinned in #244, after Codex's P1 finding there). Every
Firth author had to define each helper word it used, while the Python
authors had Python's builtins (`eval/s7/harder/runs/2026-10-11-scored/results.md`,
"Limits").

## Acceptance criteria

- The next tier stages `stdlib/` into each answer's source root, at the
  commit the authors' prompts were built from, and the prompt says which
  words it offers and how to import them.
- A planted answer that imports a stdlib word scores as a pass, and one that
  imports a word the stdlib does not export is refused.
- The run's notes record which stdlib version the authors saw.

## Progress

The first two criteria are met in `eval/s7/harder/tier.py`. At first each
answer ran beside a copy of `stdlib/`. Since `dec.standard-library-imports`
an answer imports the library by its `std:` names from any directory, so
nothing is staged, and the prompt gives one rule, the one in the documents
it shows:
- The Firth prompt shows the library's files under their `std:` names and
  the import line of each.
- `test_harder.py` (`stdlib_staged`, `stdlib_prompt`) shows that an import of
  `std:core.firth` runs, and that a word the library does not export and the
  path of a copy are refused. Its plants are a runner with a copy staged, one
  that cannot read a `std:` name, one that accepts everything, and prompts
  with the note missing, misplaced or beside a second rule.

Scored results record each stdlib file's hash in `eval_sha256`. The third
criterion stays open until the next run's notes say which version its
authors saw. That run needs a new calibration pin: the prompts in
`eval/s7/harder/runs/2026-10-12-calibration4/` were built before the `std:`
names and give the path of a copy.

The library holds `core.firth`, whose exported words are stack shuffles and
the smaller and larger of two `Int`s, and `decimal.firth`, which turns decimal text into an
`Int` and back. So a Firth author still has little of what Python's builtins
give.
