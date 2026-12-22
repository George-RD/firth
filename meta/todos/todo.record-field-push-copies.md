---
node: firth.language.surface
status: open
created: 2026-12-22
---

# Adding to a sequence in a record copies the sequence

The plain way to add an element to a sequence that a record holds copies the
whole sequence, so a loop of it takes quadratic time:

```firth
record Bag { name:Text items:Seq Int }

: add (forall ρ; ρ b:Bag n:Int -- ρ b:Bag)
  locals { b n } { b b Bag.items n prim seq.push Bag.set-items };
```

`Bag.set-items` needs the record, so the record is kept while `prim seq.push`
runs. It still holds the sequence, which therefore has two holders and cannot
be changed in place. Taking the record apart leaves one holder, and copies
nothing:

```firth
: add-in-place (forall ρ; ρ b:Bag n:Int -- ρ b:Bag)
  locals { b n } { b Bag.unpack n prim seq.push Bag.pack };
```

That needs the sequence to be the last field, or the others to be moved out of
the way. Measured with `firth run` on 22 December 2026, one run each, on a
machine with other work, start-up included: 40,000 calls of `add` took 2.3 s of
CPU time and 80,000 took 10.8 s; 80,000 calls of `add-in-place` took 0.3 s.

Nothing says so to an author, and `add-line` in `examples/programs/orders.firth`
and `push` in `examples/programs/results.firth` teach the first form. `json`
uses the second, with a comment (`after-value` in
`examples/tools/json/parser.firth`).

`R.update-f` (`todo.nested-record-update`) is the natural place for the fix, if
it takes the field out of the record before it runs the quotation:
`b [ n prim seq.push ] Bag.update-items`. An operation that only stands for
the read and the set would copy as they do.

## Acceptance criteria

- There is a way to change one field, wherever it is in the record, that names
  the record once and does not copy a sequence or text that only the record
  holds. A test counts the copied bytes, and fails for the first form above.
- `docs/firth-agent-guide.md` section 4.2 shows it, and says what the read and
  set form costs.
- `orders.firth`, `results.firth` and `json` use it.

## Traceability

Found while writing `json` (`todo.real-programs`). `todo.nested-record-update`,
`todo.nested-element-update`.
