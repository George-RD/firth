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
| `calc.firth` | the program: the lines, the variables, the messages |
| `parser.firth` | the grammar, and the value of a line |
| `tokens.firth` | the tokens of a line |

Checked arithmetic, classes of bytes, integers as text and back, and the map
from names to values come from the standard library.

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

User CPU time in seconds, the higher of two runs; checking and compiling the
program is part of it, about 0.4 s. Every output was right.

| Input | Count | CPU | Twice the count |
| --- | --- | --- | --- |
| Running total | 10,000 lines | 2.1 | 3.7 |
| Many variables | 5,000 names | 1.4 | 2.2 |
| One long line | 30,000 terms | 1.2 | 1.9 |
| 1,000 `(` | | 0.6 | |
| 1,000 `-` | | 0.5 | |

Measured on 23 December 2026 on 4 cores of a 2.3 GHz Xeon shared with other
builds, so the time on the clock was longer.

`calc` keeps its state in records and variants. The version before it (`d3dd14e`)
kept it in a `Seq Int`. With the same library, compiler and VM, in turn with the
runs above:

| Input | `Seq Int` | Records and variants | |
| --- | --- | --- | --- |
| 500 terms on one line | 556,481 steps | 622,661 steps | 12% more |
| First 60 lines of the running total | 464,615 steps | 476,119 steps | 2% more |
| 60,000 terms on one line | 1.5 s | 1.9 s | |
| Running total, 20,000 lines | 3.0 s | 3.7 s | |
| Many variables, 10,000 names | 2.1 s | 2.2 s | |

Steps, found with `--fuel`, do not depend on the load of the machine.

The time grows in proportion to the input, but for the look-up of a variable:
the library's map takes a number of steps in proportion to the logarithm of the
number of names.
