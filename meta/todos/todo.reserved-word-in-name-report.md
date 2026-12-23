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
`vocab seq { : drop ... }` gives ``Unexpected `drop`, expected `word name` ``.
The standard library calls its word `seq.skip` for this reason.

## Acceptance criteria

- The report says that `drop` is a reserved word and cannot be part of a word's
  name, in a definition, an `export` and a call, with an exact expected message
  for each.
- The hint asks for another name and shows no definition.
- One test covers every reserved word, from the parser's own list, not from a
  copy.
