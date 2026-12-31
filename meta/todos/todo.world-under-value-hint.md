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

Naming both results at the end can hide this report. In

```text
  0 argument 1 argument locals { first second }
  { first prim io.write-out first prim io.write-out second prim io.write-out };
```

`first` is the `World`, since the stack has the first text, the `World` and the second text.
The only report is `firth.linearity.copy` at the second `first`: "The linear local `first`
is used more than once". In

```text
  0 argument 1 argument locals { first second }
  { second prim io.write-out
    second "" prim text.eq [ ] [ first prim io.write-out ] if };
```

it is `firth.linearity.branch-usage`: the false branch uses `first` and the true branch
does not. Neither report says that the second `argument` found a text where it needs the
`World`, or that `first` holds the `World`. With `first prim io.write-out` in the true
branch and nothing in the false one, or with each local used once, the report is the right
one, at the second `argument`. This was found while writing about 20 larger programs, and
checked on 31 December 2026 with a build of `9fbe82a`, whose compiler, library and VM are
those of `899942a` on `main`.

## Acceptance criteria

- The two programs above with `locals { first second }` are reported at the second
  `argument`, or their report says that `first` holds the `World` and names the call that
  left it there.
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
