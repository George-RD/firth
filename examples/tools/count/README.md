# count

Counts the lines, words, characters and bytes of files or of its standard input,
and the length of the longest line. `SPEC.md` says exactly what it does.

```sh
printf 'Buy milk\nCall Zoë\n' > notes.txt
printf 'An idea with no newline at the end' > ideas.txt
firth run examples/tools/count/count.firth -- notes.txt ideas.txt
firth test examples/tools/count/count.cases.json
```

The third prints

```
2  4 19 notes.txt
1  8 34 ideas.txt
3 12 53 total
```

and `-- -L notes.txt` in place of its arguments prints `8 notes.txt`.

The last runs the 118 cases on the four executors and takes about 10 seconds.
`count.cases.json` was written from `SPEC.md` before the program was.
`arguments.cases.json` has four more, for kinds of argument that none of the 118
tries. `planted.cases.json` has two cases with a wrong expected value; CI checks
that both fail. CI also runs the inputs of `SPEC.md`, "Sizes".

| File | Lines | What it holds |
| --- | --- | --- |
| `count.firth` | 83 | the program: reads the files, prints the table and the messages |
| `arguments.firth` | 97 | the arguments, and the help text |
| `counts.firth` | 167 | the five counts: their options, how each is counted, their totals |
| `utf8.firth` | 50 | how many bytes a character has |
| `table.firth` | 51 | the columns and the line of totals |

`Count` in `counts.firth` is a variant with a case for each count. Its letter, its
long name, the way it is counted and the way it is totalled are each an
exhaustive `match`, so the checker refuses a new count that lacks one of them.
Every loop over lines, words, characters, files or arguments is a tail call.
All of the work is done in Firth.

`examples/io/wc.firth` is a shorter program of this kind. It has three counts, no
options and no columns, and it counts line feeds, as `wc -l` does.

## Measured times

The files are those of `SPEC.md`, "Sizes", which has the commands that write
them: `many.txt` has 200,000 lines, `long.txt` is one line and `empty.txt` only
empty ones. Two runs of each with `firth run`. CPU is the user and system time
of the processes, in seconds, with checking and compiling the program in it. The
time on the clock was the same to within 0.1 s.

| Input | Bytes | CPU |
| --- | --- | --- |
| `-lwmcL many.txt` | 3,888,895 | 7.9, 8.0 |
| `-lwmcL < many.txt` | 3,888,895 | 7.9, 7.8 |
| `-lwmcL long.txt empty.txt` | 10,000,000 | 20.5, 22.0 |
| 1,000 files, lines, words and bytes | 5,893 | 0.4, 0.4 |
| empty standard input | 0 | 0.3, 0.3 |

Each count goes through the text by itself, so what is not asked for costs
nothing:

| Option | `many.txt` | `long.txt` | `empty.txt` |
| --- | --- | --- | --- |
| `-l` | 1.7, 1.7 | 2.1, 2.0 | 3.3, 3.3 |
| `-w` | 2.8, 2.8 | 2.7, 2.7 | 2.7, 3.0 |
| `-m` | 1.7, 1.5 | 1.5, 1.6 | 1.5, 1.9 |
| `-L` | 3.4, 3.5 | 3.2, 3.2 | 5.4, 5.4 |

`-c many.txt` took 0.3 s. `-L` goes through the text twice, once for the end of
each line and once for its characters, so all five counts together read it five
times. One loop for all of them would read it once, but would have to carry the
state of all of them together. No process used more than 83 MB of memory.

Measured on 23 December 2026 with the `firth` and release `firth-vm` of `5d1de14`
and the library of this commit, on 4 cores shared with other builds. The load
average was between 2.2 and 2.7.

## What was awkward

- **The library knows bytes and not characters.** `utf8.firth` has the rules of
  UTF-8, which `json` has written too (`meta/todos/todo.text-utf8.md`).
- **White space in the library is four bytes.** `bytes.space?` and `text.words`
  leave out the vertical tab and the form feed, so `counts.firth` has a test of
  its own (`meta/todos/todo.standard-library.md`).
- **Nothing lists the cases of a variant.** `counts.all` names the five counts by
  hand. A sixth that is left out there is no error, though every `match` would
  ask for it (`meta/todos/todo.variant-case-list.md`).
- **A failure of standard input cannot be reported.** `io.read-file` leaves a flag
  and `io.read-all` none, so `count < some-directory` ends with a message of
  `firth run` and not of the program (`meta/todos/todo.real-host-limits.md`).
