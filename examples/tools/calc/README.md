# calc

An expression calculator. It reads lines from standard input, prints the value
of each expression, and keeps variables. `SPEC.md` says exactly what it does.

```sh
printf 'net = 3 * 1250\nnet + net / 5\n' | firth run examples/tools/calc/calc.firth
firth test examples/tools/calc/calc.cases.json
```

The first prints `4500`. The second runs the 52 cases on the four executors
and takes about ten seconds. `deep.cases.json` has the inputs that nest deeper than
two of the executors go (`dec.firth-test-executors`). `calc.cases.json` was written from `SPEC.md` before
the program was. `planted.cases.json` has a case with a wrong expected value; CI
checks that this case fails.

| File | What it holds |
| --- | --- |
| `calc.firth` | the program, the parser and evaluator, the messages |
| `tokens.firth` | the tokens of a line |
| `lib/table.firth` | a table from names to integers |
| `lib/checked.firth` | arithmetic that reports overflow |
| `lib/bytes.firth` | classes of bytes |
| `lib/table-check.firth` | words that `table.cases.json` runs, not part of the program |

Integers as text, and back, come from the standard library
(`std:decimal.firth`). The other files in `lib/` know nothing of `calc` and are
meant for it too (`meta/todos/todo.standard-library.md`). Two have cases of
their own:

```sh
firth test examples/tools/calc/lib/checked.cases.json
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
| Running total | 10,000 lines | 10.8, 10.4 | 7.4, 8.9 | 18.3, 18.4 | 14.1, 14.0 |
| Many variables | 5,000 names | 5.4, 5.7 | 4.1, 4.1 | 8.6, 8.3 | 6.5, 8.2 |
| One long line | 30,000 terms | 3.9, 4.3 | 3.2, 4.0 | 7.6, 6.3 | 6.8, 5.6 |
| 1,000 `(` | | 1.1, 1.3 | 0.8, 0.9 | | |
| 1,000 `-` | | 0.9, 1.1 | 0.6, 0.8 | | |

Measured on 22 December 2026 with the `firth` and release `firth-vm` of `main`
at `ba250d8`, on 4 cores of a 2.8 GHz Xeon shared with other builds: the load
average was between 9.5 and 14. So these are not the figures of a quiet
machine.

**Everything grows in proportion to the input**, the variable table included:
assigning 5,000, 10,000 and 20,000 new names took 2.1, 3.7 and 6.4 s of CPU
time, one run each. That needs a VM that shares a sequence that is kept
(#284). On the VM before it each read of the table copied all of it, and the
same three took 4.4, 7.5 and 20.4 s.
