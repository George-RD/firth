# calc

An expression calculator. It reads lines from standard input, prints the value
of each expression, and keeps variables. `SPEC.md` says exactly what it does.

```sh
printf 'net = 3 * 1250\nnet + net / 5\n' | firth run examples/tools/calc/calc.firth
firth test examples/tools/calc/calc.cases.json
```

The first prints `4500`. The second runs the 52 cases on the three executors
and takes several minutes. `calc.cases.json` was written from `SPEC.md` before
the program was.

| File | What it holds |
| --- | --- |
| `calc.firth` | the program, the parser and evaluator, the messages |
| `tokens.firth` | the tokens of a line |
| `lib/table.firth` | a table from names to integers |
| `lib/checked.firth` | arithmetic that reports overflow |
| `lib/decimal.firth` | integers as text, and back |
| `lib/bytes.firth` | classes of bytes |

The files in `lib/` know nothing of `calc` and are meant for the standard
library (`meta/todos/todo.standard-library.md`). Three have cases of their own:

```sh
firth test examples/tools/calc/lib/checked.cases.json
firth test examples/tools/calc/lib/decimal.cases.json
firth test examples/tools/calc/lib/table.cases.json
```

## Measured times

`SPEC.md`, "Sizes", asks for three inputs to be timed with `firth run`, each
also at twice the count. These commands write them, for the count `n`:

```sh
n=10000; python3 -c "n=$n
print('t = 0'); [print(f't = t + {i} * 3 - ({i} - 1)') for i in range(1, n + 1)]; print('t')" > total.txt
n=5000; python3 -c "n=$n
print('v0 = 0'); [print(f'v{i} = v{i-1} + {i}\nv{i}') for i in range(1, n + 1)]" > many.txt
n=30000; python3 -c "print(' + '.join(['1'] * $n))" > long.txt
```

Two runs of each, in seconds. Wall is what a user waits and CPU is the user
time of the processes; checking and compiling the program is part of both,
about 0.8 s. Every output was right.

| Input | Count | Wall | CPU | Twice the count, wall | CPU |
| --- | --- | --- | --- | --- | --- |
| Running total | 10,000 lines | 18.9, 18.4 | 12.6, 10.8 | 34.4, 28.2 | 22.1, 20.0 |
| Many variables | 5,000 names | 11.0, 9.3 | 7.0, 6.8 | 23.7, 20.5 | 14.9, 16.1 |
| One long line | 30,000 terms | 11.1, 8.5 | 6.7, 6.5 | 21.1, 17.5 | 13.0, 13.6 |
| 1,000 `(` | | 1.2, 1.5 | 0.7, 0.9 | | |
| 1,000 `-` | | 1.6, 1.6 | 0.9, 1.0 | | |

Measured on 22 December 2026 with the program at `0aa32d8` and a `firth` and a
release `firth-vm` built from `b30efac`, on 4 cores of a 2.8 GHz Xeon shared
with other builds: the load average was between 9.6 and 16. So the wall times
are high, and none of these is a figure for a quiet machine.

**The variable table is quadratic on this VM.** Reading one integer of a
sequence that is kept copies the whole sequence
(`meta/todos/todo.seq-read-without-copy.md`), so a lookup costs time in
proportion to the size of the table, though it looks at only one or two slots.
At 5,000 and 10,000 names the rest of the work still hides most of that. With
only assignments of new names it shows: 5,000, 10,000 and 20,000 of them took
4.4, 7.5 and 20.4 s of CPU time, one run each. Reading a byte of a line copies
the line in the same way.
