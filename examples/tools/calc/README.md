# calc

An expression calculator. It reads lines from standard input, prints the value
of each expression, and keeps variables. `SPEC.md` says exactly what it does.

```sh
printf 'net = 3 * 1250\nnet + net / 5\n' | firth run examples/tools/calc/calc.firth
firth test examples/tools/calc/calc.cases.json
```

The first prints `4500`. The second runs the 52 cases on the three executors
and takes several minutes. `calc.cases.json` was written from `SPEC.md` before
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

User CPU time in seconds, one run each; checking and compiling the program is
part of it, about 0.8 s. Every output was right.

| Input | Count | CPU | Twice the count |
| --- | --- | --- | --- |
| Running total | 10,000 lines | 10.8 | 22.5 |
| Many variables | 5,000 names | 5.4 | 10.8 |
| One long line | 30,000 terms | 5.7 | 8.9 |
| 1,000 `(` | | 1.1 | |
| 1,000 `-` | | 0.9 | |

Measured on 22 December 2026 with the `firth` and release `firth-vm` of
`4ea6f21`, on 4 cores of a 2.8 GHz Xeon shared with other builds. The load
average was near 25, so the time on the clock was several times longer and says
nothing about a quiet machine.

`calc` keeps its state in records and variants. An earlier version kept it in a
`Seq Int` and took fewer steps: the records and variants cost 21 per cent more
on one line of 500 terms (987,724 steps against 815,946) and 11 per cent more on
the first 60 lines of the running total (750,310 against 674,906). Steps, found
with `--fuel`, do not depend on the load of the machine.

<!-- Once the `if` that builds no closures is merged: steps and CPU time of both
versions, d3dd14e and this one, with one toolchain on one machine. -->

The time grows in proportion to the input, but for the look-up of a variable:
the library's map takes a number of steps in proportion to the logarithm of the
number of names.
