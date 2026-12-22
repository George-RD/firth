---
node: firth.toolchain.agent
status: open
created: 2026-12-22
---

# The hint for a `World` under another value does not name `locals`

Found while writing the CSV aggregator (`examples/tools/csv`). A word that
reads two arguments one after the other is refused, because the first result
lies on top of the `World` that the second call needs:

```text
: main (w:World^linear -- w:World^linear)
  0 argument 1 argument prim text.concat prim io.write-out;
: argument (forall ρ; ρ w:World^linear i:Int -- ρ w:World^linear t:Text)
  prim io.arg drop;
```

The report is `firth.type.word-input-mismatch` at the second `argument`, with
the expected and actual stacks, and it is right. The hint is not the way out:

```text
hint: The second value from the top, the output `t` of `argument` (Text), is not what `argument` takes there (World^linear). Check that it gets the values it should, in its order (`swap` exchanges the top two values), or the operation.
```

What works is to name the value above the `World`:

```text
: main (w:World^linear -- w:World^linear)
  0 argument locals { first }
  { 1 argument locals { second }
    { first second prim text.concat prim io.write-out } };
```

A primitive has the same report under `firth.type.primitive-input-mismatch`:
`"a" 0 prim io.arg` in a word that takes the `World`.

## Acceptance criteria

- When the operation takes a `World` and the value in its place is of another
  type, with a `World` further down the stack, the hint says that the `World`
  is under that value, and to name the value with `locals { ... }` before the
  operation so that the `World` is on top. It does not suggest `swap`.
- When there is no `World` on the stack at all, the hint does not say this.
- Both codes are covered, with tests of the exact text that fail on today's
  report, and the program with the hint followed is accepted.

## Traceability

`docs/firth-agent-guide.md` section 8.3 ("Keep the `World` on the stack and do
not name it") states the rule. The hint is made in
`src/agent/Firth/Agent/ElaboratorDiagnostics.lean`.
