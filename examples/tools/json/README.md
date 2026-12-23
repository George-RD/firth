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
last runs the 121 cases on the four executors and takes about half a minute.
`json.cases.json` was written from `SPEC.md` before the program was.
`surrogate.cases.json` has one more, for a bound that none of the 121 tests.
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
themselves would be shorter, and `firth run` and `firth test` would run them. But
two of the four executors of `firth test` stop at 256 calls inside one another.
The deepest cases would be judged by the other two alone, and would fail with
`--trace`, which CI uses. As it is, all four judge the output, status and cost of
every case. With `--trace` the reference interpreter and the VM's conformance
executor must also agree on the charge of each of the first 4,096 steps. Their
stacks at each step are not compared, because the program keeps quotations on
them.

## Measured times

`SPEC.md`, "Sizes", gives the first two inputs and the commands that write them.
The others are these two with another number of records or of letters, an array
`[1,1,...]` of 500,000 numbers, a query, and a document of one word, which shows
what every run costs. Two runs of each
with `firth run`, in seconds: CPU is the time of the processes, and checking and
compiling the program is part of it. Every output was right.

| Input | Bytes | CPU | Time on the clock |
| --- | --- | --- | --- |
| 2,000 records | 183,783 | 1.2, 1.1 | 1.3, 1.9 |
| one string | 100,003 | 0.8, 0.9 | 0.9, 1.4 |
| 1,100 records | 100,083 | 1.0, 1.0 | 1.2, 1.6 |
| 11,000 records | 1,022,783 | 2.4, 2.6 | 3.4, 3.6 |
| 54,000 records | 5,107,783 | 9.1, 10.3 | 11.2, 12.8 |
| one string | 1,000,003 | 1.7, 1.8 | 3.0, 2.6 |
| 500,000 numbers | 1,000,002 | 6.3, 5.7 | 11.5, 9.8 |
| `--raw get 1999.name` on 2,000 records | 183,783 | 1.1, 0.9 | 1.2, 1.4 |
| `null` | 5 | 0.8, 0.8 | 0.9, 1.4 |

**The time grows in proportion to the input**, at just under 2 s of CPU time a
megabyte of records, 1 s a megabyte of string and 5 s a megabyte of the shortest
values, each of which is stored and written by itself. What costs is the number of
steps: 92 for each letter of a string, and 140 for each byte of records without
white space (the kernel cost that `firth test` prints). The largest process used
178 MB on the largest input and 134 MB on the array of numbers. On the others it
was the compiler, with about 90 MB.

Measured on 23 December 2026 with the compiler, VM and library of `b834b3e`, on
4 cores shared with other builds: the load average was between 6 and 9, and
between 13 and 20 for the array of numbers.

`firth test` can take the inputs of `SPEC.md` from files, but not quickly: the
reference interpreter walks to a place in a text from its start
(`todo.reference-text-cost`), so its time grows faster than the
input. The three runs that `SPEC.md` asks for passed on it and the production
executor, in 198 s (the records), 196 s (the query) and 71 s (the string) of CPU
time. They go over the step limit of the other two, and are not in CI.

## What was awkward

- **Choices are nested.** `if` has no form for several conditions in a row, so a
  choice between four things ends in `] if ] if ] if` (`todo.condition-chains`,
  `todo.constants-and-cases`).
- **A text cannot be written with every byte.** There is no escape for a
  backspace, a form feed or a byte by number, so `escape.firth` and the byte
  order mark go through a sequence of integers (`todo.text-literal-bytes`).
- **The library knows bytes and not characters.** `utf8.firth` has the rules of
  UTF-8, which any program that checks text needs (`todo.text-utf8`).
