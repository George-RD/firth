---
node: firth.toolchain.elaborator
status: open
created: 2027-01-01
---

# `prim` before the name of a word is not reported as such

```text
main.firth:4:31: error: `prim map.get` is not a primitive.
 4 |   Map.empty "a" 1 map.put "a" prim map.get 0 option.or-else;
   |                               ^^^^^^^^^^^^
  word: main
  hint: The primitives are `prim +`, `prim -`, `prim *`, ...
  code: firth.name.unresolved-effect
```

The list in the hint is shortened here. The file imports `std:map.firth` and `std:option.firth`, and
without `prim` it checks. The hint lists every primitive, and does not say that `map.get` is a word that
the program can call.

Found in the run with the diagnostics loop of 1 January 2027
(`eval/s7/loop/results-2027-01-01.md`). Two of 60 authors wrote it: `mvp-054` with `prim map.get`, and
`mvp-029` with `prim bat`, where `bat` is a word of its own file. Each put it right, so the cost was
one run. Repeated on the same day with a build of `9fbe82a`, whose `src` and `stdlib` are those of `b5a8759`.

## Acceptance criteria

- If the name after `prim` is a word that the program can call at that place, from its own file or an
  import, the hint says to write it without `prim`.
- A name that is neither a primitive nor such a word gets the hint of today.
- Tests with the exact expected message cover a word of the file, an imported word and an
  unknown name, and the first two fail on the code as it is now.

## Traceability

`todo.missing-import-hint` is the case of a word whose import is missing.
`todo.s7-name-diagnostics` made the list of the hint.
