---
node: firth.ecosystem.stdlib
status: open
created: 2026-12-31
---

# `result.from-option` and `option.or-else` take a value that is made each time

Found while writing about 20 larger programs, where one loop became quadratic by it.

```firth
import "std:option.firth";
import "std:result.firth";
: number-of (forall ρ; ρ found:Option Int line:Text -- ρ r:Result Int Text)
  locals { found line }
  { found "no number in " line prim text.concat result.from-option };
```

The message is built also when `found` holds a value, and is then dropped. If it takes time
in the length of what the program has read, a loop that calls this for each part takes the
square of it, though no error ever happens. Here the message goes through the whole
sequence (with `std:sequence.firth` imported too):

```firth
: total ( xs:Seq Int -- sum:Int )
  locals { xs }
  { xs 0 [ locals { sum x }
      { x Option.some xs message result.from-option
        0 result.or-else sum prim + } ] seq.fold };
: message (forall ρ; ρ xs:Seq Int -- ρ t:Text)
  "" [ drop "x" prim text.concat ] seq.fold;
```

`total` takes 328,224 steps for the 100 numbers from 0 and 1,296,424 for the first 200. With
`Option match { some [ Result.ok ] none [ xs message Result.error ] }` in the place of
`xs message result.from-option` it takes 5,824 and 11,624. (The least `--fuel` with which
`firth run` ends, on 31 December 2026 with a build of `9fbe82a`, whose compiler, library and
VM are those of `899942a` on `main`.) The same holds for the other value of
`option.or-else` and `result.or-else`, and for `absent` in `map.update`.

The guide says "e when there is no value" for `result.from-option`, which can be read as if
`e` were made only then. A `match` on the `Option` with the message in its `none` arm makes
it only then.

## What it would help

A program could give a good message at each step without paying for it when all goes well.

## Acceptance criteria

- The library has a form of `result.from-option`, and of `option.or-else`, that takes a
  quotation and runs it only when there is no value. Cases written by hand have a quotation
  that would trap, given beside a value.
- The guide and the comments in `stdlib/` say that the words of today take a finished
  value, which is made each time.

## Traceability

`todo.standard-library`, `todo.harder-tier-sequence-gaps` (`prim and` evaluates both sides).
