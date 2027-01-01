---
node: firth.toolchain.elaborator
status: open
created: 2026-12-22
---

# A name that is refused for a reserved word does not say so

`drop` is a kernel atom, so no word can be named `drop`, not even in a
vocabulary, where it would be `seq.drop`. The report does not say that.

```text
1 | export seq.drop;
  |        ^^^^^^^^
error: Unexpected `seq.drop`, expected `qualified name`.
hint: A definition looks like `: name (forall ρ; ρ n:Int^many -- ρ r:Int^many) body;`.
```

`seq.drop` looks like a qualified name, so the message seems to be wrong, and
the hint is about a definition where there is none. A call gives the same.
`vocab seq { : drop ... }` says that `drop` is a word of the language
(`dec.unit-in-source`). The standard library calls its word `seq.skip` for this reason.

`pick` and `roll` are reserved too, though a source never writes them, so an author has no
reason to expect it. Where such a word is called above its definition, only the call is
reported:

```text
1 | : main ( -- r:Int ) 1 2 3 pick;
  |                           ^^^^
error: Unexpected `pick`, expected `qualified name`.
```

Called below it, the report is at the definition and is right: "`pick` is a word of the
language, so nothing else can have that name." `spec/surface/syntax.md` says that the two are
reserved, and `docs/firth-agent-guide.md` does not. The guide also names only `unit`, `true`
and `false` as names that a field or a case cannot have. All the reserved words are refused
there, `use` among them (`variant Kind { word use }`), and so are `pack`, `unpack` and
`seq`, and a field that starts with `set-`. That report is clear. (Found while writing about
20 larger programs.)

In the run with the diagnostics loop of 1 January 2027 (`eval/s7/loop/results-2027-01-01.md`) 6 of
60 authors named a word of their own `pick`, and were refused with `firth.syntax.invalid-name`
(`mvp-004`, `018`, `023`, `032`, `044`, `055`). None of the three documents that they were given
says that the name is taken. The report was clear, and each renamed the word.

Two more reports about such names mislead:

- `record unit { a:Int }` and `record int { a:Int }` answer "Name it `Unit`" and
  "Name it `Int`", and those names are refused too.
- `unit`, `int` or `true` as a type inside parentheses (`a:Seq (Seq unit)`)
  gives ``Unexpected `unit`, expected `)` `` with the shape of a definition,
  and not the name of the type.

## Acceptance criteria

- The report says that `drop` is a reserved word and cannot be part of a word's
  name, in a definition, an `export` and a call, with an exact expected message
  for each.
- The same holds for a call of `pick` or `roll`.
- `docs/firth-agent-guide.md` lists the names that a word, a local, a field and a case
  cannot have, `pick` and `roll` included, in one place.
- The hint asks for another name and shows no definition.
- The hint for a type name never offers a name that is refused, and a type in
  the wrong case is named inside parentheses as it is outside.
- One test covers every reserved word, from the parser's own list, not from a
  copy.
