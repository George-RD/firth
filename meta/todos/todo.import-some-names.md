---
node: firth.language.surface
status: open
created: 2026-12-31
---

# An import takes every exported name, and there is no way to take some or rename one

Found while writing about 20 larger programs.

```firth
import "std:map.firth";
record Entry { line:Int text:Text }
```

is refused with `firth.name.duplicate-canonical`: `Entry` is also defined in
`std:map.firth`. The report is clear, and the way out is to rename the program's own type.
But `Entry` is a plain word that many programs want for a record of their own. A program
that uses only `map.put` and `map.get`, and never names the library's `Entry`, has to
give it up too. The library's words are in vocabularies, so they take no plain name. Its types
do, each only for a program that imports the file that exports it: `Map` and `Entry` with
`std:map.firth`, `Option` with `std:option.firth`, `Result` with `std:result.firth` and
`DecimalError` with `std:decimal.firth`.

An import has no other form: `import "std:map.firth" as m;` is a syntax error at `as`.

## What it would help

A program would keep its own word for its own thing, and a type added to the library later
would not break a program that imports the file.

## Acceptance criteria

- A decision chooses between an import of some names, an import under another name, a type
  named with its vocabulary (`map.Entry`, as `map.Node` is inside the file), or no change,
  and says why. It amends `dec.multi-file-imports` if it needs to. It says what the kernel
  name of a type is afterwards, and so what happens to the recorded proofs that name
  `Entry`.
- If there is a change, the program above checks with `map.put` and `map.get` used in it,
  and a case shows that `map.entries` still leaves the library's type. A test refuses two
  meanings of one name in one file.

## Traceability

`dec.multi-file-imports` ("Names and collisions"), `dec.private-names`, which freed the
names that a file does not export.
