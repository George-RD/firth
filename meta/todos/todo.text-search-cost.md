---
node: firth.language.types
status: open
created: 2026-12-22
---

# Searching a text costs a loop in Firth for every byte

Found while writing the CSV aggregator (`examples/tools/csv`). No text
primitive searches, so `text.place-where`, and with it `text.byte-from`,
`text.find`, `text.split` and `text.words`, runs a loop in Firth: it reads one
byte, calls the test on it and goes round. A program that reads a text does
that for every byte of its input.

## Measured

On 22 December 2026 with the toolchain of `4ea6f21`, and on 23 December with
that of `b834b3e`. In between, branches stopped building closures
(`todo.if-closure-cost`) and the VM became faster. Steps are kernel cost from
`firth test`, as the difference between inputs of two lengths. Times are the
user time of `firth run`, two runs each, on a shared machine; checking and
compiling the program is in them (on `b834b3e`, 0.2 s for the loop and 0.5 s for
`csv`).

| | `4ea6f21` | `b834b3e` |
| --- | --- | --- |
| a byte, `[ ',' prim = ]` | 56 steps | 33 steps |
| a byte, the test of `csv` (a comma, LF or a quote) | 66 steps | 43 steps |
| a byte more in a field of `csv`, all told | 67 steps | 44 steps |
| an empty field of `csv` | 395 steps | 267 steps |
| the test of `csv` over 1,000,000 bytes that all fail it | 4.7, 5.0 s | 0.72, 0.68 s |
| `csv` on 1 MB of sales, 200 groups | 12.7, 13.5 s | 2.3, 2.2 s |

So on `b834b3e` the search of 1 MB takes about 0.5 s, and `csv` about 1.7 s
besides its start. Less than a third of that is the search. The rest is what
each field and each row costs.

## What a primitive would give

It makes the steps of a search constant. `csv` on 1 MB would go from about 2.3 s
to about 1.8 s: an estimate from the table, not a measurement of a prototype. A
program that searches long stretches for a rare byte would gain more.

- `prim text.find-byte ( t:Text b:Int i:Int -- i:Int )` serves `text.split-byte`,
  `text.byte-from` and a quoted field. It does not serve a plain field, which
  ends at the first of three bytes. Three searches, one for each byte, would make
  the reader quadratic: with no quote in the input, the search for one reads to
  the end of it for every field.
- `prim text.find-any ( t:Text set:Text i:Int -- i:Int )`, the first place from
  `i` whose byte is in `set`, serves both. A test that is a range or is negated,
  such as the end of a number, needs its bytes written out.
- Either grows `Γ`. It needs an accepted decision, and the theorems re-proved for
  the new `Γ` in the same PR (rule 7). It would also cost one step whatever the
  length, which widens the gap that `todo.bulk-primitive-cost` describes.

The other way, a faster VM, helps every step of every program and leaves `Γ` and
the proofs alone. It has already taken most of the time this todo was filed for.

## Acceptance criteria

- A decision record adds a primitive or says that none is needed, and gives the
  measurement that decided it.
- If a primitive is added, `text.place-where` stays for any test, the library's
  words use the primitive where it fits, and cases with hand-written results
  cover a place at the start, at the end, none, and `i` outside the text, on the
  executors of `firth test`.
- If one is added, the times in `examples/tools/csv/README.md` are measured
  again.

## Traceability

`todo.standard-library` ("Every missing primitive found while writing it is a
todo"), `todo.if-closure-cost`, `todo.bulk-primitive-cost`.
