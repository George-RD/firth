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

Before is the toolchain of `4ea6f21`. After is a build of
`claude/if-in-place` at `6207296` with uncommitted edits
(`todo.if-closure-cost`), to be measured again when it has landed. Steps are
kernel cost from `firth test`, as the difference between inputs of two lengths.
Times are the user time of `firth run`, two runs each, on a machine with a load
of about 25; checking and compiling the program is in them.

| | before | after |
| --- | --- | --- |
| a byte, `[ ',' prim = ]` | 56 steps | 33 steps |
| a byte, the test of `csv` (a comma, LF or a quote) | 66 steps | 43 steps |
| a byte more in a field of `csv`, all told | 67 steps | 44 steps |
| the test of `csv` over 1,000,000 bytes that all fail it | 4.7, 5.0 s | 2.5, 2.6 s |
| `csv` on 1 MB of sales, 200 groups | 12.7, 13.5 s | 6.8, 6.9 s |

So the search is about a third of the time of `csv`, before and after. The rest
is what each field and each row costs: an empty field takes 395 steps before
and 270 after.

## What each candidate would give

These are estimates from the table, not measurements of a prototype.

- **A search primitive.** It makes the steps of a search constant. `csv` on 1 MB
  would go from about 6.8 s to about 5 s after the cheaper `if`: at most a third
  is there to save.
  - `prim text.find-byte ( t:Text b:Int i:Int -- i:Int )` serves `text.split`,
    `text.byte-from` and a quoted field. It does not serve a plain field, which
    ends at the first of three bytes. Three searches, one for each byte, would
    make the reader quadratic: with no quote in the input, the search for one
    reads to the end of it for every field.
  - `prim text.find-any ( t:Text set:Text i:Int -- i:Int )`, the first place from
    `i` whose byte is in `set`, serves both. A test that is a range or is
    negated, such as the end of a number, needs its bytes written out.
  - Either grows `Γ`. It needs an accepted decision, and the theorems re-proved
    for the new `Γ` in the same PR (rule 7). It would also cost one step
    whatever the length, which widens the gap that `todo.bulk-primitive-cost`
    describes.
- **A faster VM.** A step took about 70 ns before and 45 ns after in the third
  measurement above. Time per step is a factor of nearly the whole run, so a VM
  twice as fast would bring `csv` on 1 MB from about 6.8 s to about 3.7 s, and
  every other program with it. `Γ` and the proofs do not change, and the steps
  stay as they are. One known part is that `prim =` allocates for each
  comparison, and the test of `csv` compares three times a byte.

For `csv` a faster VM gives more than a primitive. A program that searches long
stretches for a rare byte would gain more from the primitive.

## Acceptance criteria

- The table is measured again on `main` once the cheaper `if` has landed.
- A decision record chooses a primitive, work on the VM, both or neither, and
  gives the measurement that decided it.
- If a primitive is added, `text.place-where` stays for any test, the library's
  words use the primitive where it fits, and cases with hand-written results
  cover a place at the start, at the end, none, and `i` outside the text, on the
  three executors.
- The times in `examples/tools/csv/README.md` are brought up to date.

## Traceability

`todo.standard-library` ("Every missing primitive found while writing it is a
todo"), `todo.if-closure-cost`, `todo.bulk-primitive-cost`.
