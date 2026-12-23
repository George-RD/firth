---
node: firth.toolchain.agent
status: open
created: 2026-12-22
---

# The hint for a `World` under another value names no way out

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
the expected and actual stacks, and it is right. The hint gives no way that works:

```text
hint: The second value from the top, the output `t` of `argument` (Text), is not what `argument` takes there (World^linear). Check that it gets the values it should, in its order (`swap` exchanges the top two values), or the operation.
```

Two edits are accepted, and leave the same two texts. `dip` runs the second
call below the first result, which stays on top:

```text
: main (w:World^linear -- w:World^linear)
  0 argument [ 1 argument ] dip locals { second first }
  { first second prim text.concat prim io.write-out };
```

`locals` takes the first result off the `World` before the second call:

```text
: main (w:World^linear -- w:World^linear)
  0 argument locals { first }
  { 1 argument locals { second }
    { first second prim text.concat prim io.write-out } };
```

The author of `csv` read the hint and found only the second.

A primitive has the same report under `firth.type.primitive-input-mismatch`:
`"a" 0 prim io.arg` in a word that takes the `World`.

## Acceptance criteria

- When the operation takes a `World` and the value in its place is of another
  type, with a `World` further down the stack, the hint says that the `World`
  is under that value, and names both ways to reach it: run the operation below
  the value with `[ ... ] dip`, or name the value with `locals { ... }` first.
  It does not suggest `swap`.
- When there is no `World` on the stack at all, the hint does not say this.
- Both codes are covered, with tests of the exact text that fail on today's
  report, and the program with either way followed is accepted.

## Traceability

`docs/firth-agent-guide.md` section 8.3 ("Keep the `World` on the stack and do
not name it") states the rule. The hint is made in
`src/agent/Firth/Agent/ElaboratorDiagnostics.lean`.
