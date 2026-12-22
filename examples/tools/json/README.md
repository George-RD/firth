# json

Checks a JSON document and prints it compactly or indented, or prints one value
from it. `SPEC.md` says exactly what it does.

```sh
echo '{"users": [{"name": "Ann"}]}' > in.json
firth run examples/tools/json/json.firth -- --indent 2 < in.json
firth run examples/tools/json/json.firth -- --raw get users.0.name < in.json
firth test examples/tools/json/json.cases.json
```

The second prints the document over seven lines and the third prints `Ann`. The
last runs the 121 cases on the three executors and takes several minutes.
`json.cases.json` was written from `SPEC.md` before the program was.
`planted.cases.json` has a case with a wrong place for an error; CI checks that
this case fails.

| File | What it holds |
| --- | --- |
| `json.firth` | the program and its messages |
| `options.firth` | the arguments |
| `value.firth` | `Json`, a document as a value |
| `parser.firth` | arrays, objects and what may follow what |
| `string.firth`, `escape.firth`, `utf8.firth` | strings, from the outside in |
| `number.firth` | the grammar of numbers |
| `reader.firth` | what these share: a value read, a fault, a byte at a place |
| `path.firth` | a path such as `users.0.name`, and the value it leads to |
| `printer.firth` | compact and indented output |

A part of the parser leaves a `Result (Read T) Fault`: the value and the place
after it, or the place of the error and what is wrong. The line and column are
worked out from the place, and only when there is an error to report.

## Nesting

The parser and the printer do not call themselves for a value inside another.
Each keeps what is still open in a value (`Open`, `Rest`), so 128 levels, the
most that `SPEC.md` allows, use no more call depth than one. Words that call
themselves would be shorter, and `firth run` would run them. `firth test` would
not: it records every call that is open at each step, and a small recursive
printer of nested sequences already passed its 64 MiB limit at 40 levels.

## Measured times

`SPEC.md`, "Sizes", gives the first two inputs and the commands that write them.
The others are these two with another number of records or of letters, a query,
and a document of one word, which shows what every run costs. Two runs of each with `firth run`, in seconds.
Wall is what a user waits and CPU is the time of the processes; checking and
compiling the program is part of both. Every output was right.

| Input | Bytes | Wall | CPU |
| --- | --- | --- | --- |
| 2,000 records | 183,783 | 9.2, 16.5 | 3.7, 5.0 |
| one string | 100,003 | 7.0, 9.6 | 2.6, 2.6 |
| 1,100 records | 100,083 | 9.6, 11.1 | 3.5, 3.0 |
| 11,000 records | 1,022,783 | 55.7, 58.1 | 19.5, 17.7 |
| 54,000 records | 5,107,783 | 281.0, 360.9 | 91.5, 86.1 |
| one string | 1,000,003 | 30.2, 33.3 | 10.4, 10.5 |
| `--raw get 1999.name` on 2,000 records | 183,783 | 13.4, 14.3 | 4.3, 4.3 |
| `null` | 5 | 5.5, 6.0 | 1.8, 1.9 |

**The time grows in proportion to the input**, at 16 to 18 s of CPU time a
megabyte of records here and 9 s a megabyte of string. What costs is the number
of steps: 138 for each letter of a string, and 217 for each byte of records
without white space (the kernel cost that `firth test` prints).
The largest process used 180 MB on the largest input, and about 80 MB on
the others, which is the compiler.

Measured on 22 December 2026, on 4 cores shared with other builds: the load
average was between 16 and 26, so a quiet machine is faster. An earlier version
of the program, which scanned with loops of its own in place of
`text.place-where`, took 56 s of CPU time on the largest input at a load of 14.

## What was awkward

- **A sequence in a record is easily copied.** `a a OpenArray.elements x prim
  seq.push OpenArray.set-elements` copies all the elements for each one added,
  because the record still holds them during the push. `after-value` unpacks the
  record and packs it again, which copies nothing. Nothing warns of the first.
- **Choices are nested.** `if` has no form for several conditions in a row, so a
  choice between four things ends in `] if ] if ] if`.
- **A `match` needs an arm for every case.** `string-in` in `json.firth` wants
  one case of six and has to name the other five.
- **A text cannot be written with every byte.** There is no escape for a
  backspace, a form feed or a byte by number, so `escape.firth` and the byte
  order mark go through a sequence of integers.
