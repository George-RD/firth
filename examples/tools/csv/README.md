# csv

Groups the rows of a CSV table by one column and prints the count, sum,
minimum and maximum of another column for each group, as CSV. `SPEC.md` says
exactly what it does.

```sh
printf 'k,v\na,1\nb,5\na,2\n' | firth run examples/tools/csv/csv.firth -- k v
firth test examples/tools/csv/csv.cases.json
```

The first prints

```
k,count,sum,min,max
a,2,3,1,2
b,1,5,5,5
```

A file can be named after the two columns: `-- region amount sales.csv`.

The second runs the 75 cases on the three executors and takes several minutes.
`csv.cases.json` was written from `SPEC.md` before the program was.
`planted.cases.json` has a case with a wrong expected value; CI checks that
this case fails.

| File | Lines | What it holds |
| --- | --- | --- |
| `csv.firth` | 75 | the program: arguments, input, and the table it prints |
| `reader.firth` | 134 | takes the input apart into records |
| `totals.firth` | 138 | the columns asked for, the rows, and the totals of each group |
| `writer.firth` | 28 | quotes a field that needs it |
| `problem.firth` | 78 | everything that can go wrong, with its message |

The map, the sort order of the groups, checked addition and numbers as text
come from the standard library. All of the work is done in Firth.

## Measured times

The first two inputs are those of `SPEC.md`, "Sizes". This script writes all of
the inputs. The random ones follow from the seed, so they are the same each time.

```python
import random
random.seed(1)
r = random.randrange
notes = ['paid', '"late, twice"', '"said ""no"""', '']

def write(name, text):
    open(name, "w").write(text)

def sales(size):
    lines = ["date,region,product,amount,note\n"]
    length = len(lines[0])
    while length < size:
        line = (f"2026-{r(1,13):02d}-{r(1,29):02d},region-{r(200):03d},"
                f"item {r(10000)},{r(-5000,100000)},{random.choice(notes)}\n")
        lines.append(line)
        length += len(line)
    return "".join(lines)

def wide(n):
    return "k,v" + ",c" * n + "\na,1" + ",x" * n + "\n"

write("long.csv", 'k,v\n"' + "x" * 60000 + '",1\n')
write("groups.csv", "key,amount,state\n" + "".join(
    f"g{i % 5000:04d},{i},paid\n" for i in range(1, 20001)))
write("sales-0.1.csv", sales(10**5))
write("sales-1.csv", sales(10**6))
write("sales-5.csv", sales(5 * 10**6))
write("keys.csv", "k,v\n" + "".join(f"key{r(10**9)},{i}\n" for i in range(100000)))
write("wide-1.csv", wide(100000))
write("wide-2.csv", wide(200000))
write("quotes.csv", 'k,v\n"' + '""' * 200000 + '",1\n')
```

The columns are `key amount` for `groups.csv`, `region amount` for the sales and
`k v` for the others, as in

```sh
time firth run examples/tools/csv/csv.firth -- k v quotes.csv > out.csv
```

Two runs of each. CPU is the user time of the processes, with checking and
compiling the program in it. Every output was equal to that of a separate
Python program.

| Input | Size | CPU, seconds | Wall, seconds |
| --- | --- | --- | --- |
| `long.csv`: one long field | 60 kB | 1.8, 1.9 | 7.3, 7.8 |
| `groups.csv`: 20,000 rows, 5,000 groups | 0.33 MB | 13.3, 12.5 | 54, 50 |
| `sales-0.1.csv`: 200 groups | 0.1 MB | 2.6, 2.5 | 11, 10 |
| `sales-1.csv`: 200 groups | 1 MB | 13.7, 14.3 | 54, 56 |
| `sales-5.csv`: 200 groups | 5 MB | 70.8, 56.6 | 248, 202 |
| `keys.csv`: 100,000 rows, nearly as many groups | 1.9 MB | 97.4, 95.0 | 368, 354 |
| `wide-1.csv`: two rows of 100,002 fields | 0.4 MB | 6.4, 5.9 | 25, 20 |
| `wide-2.csv`: two rows of 200,002 fields | 0.8 MB | 13.4, 10.8 | 56, 38 |
| `quotes.csv`: one field of 200,000 doubled quotes | 0.4 MB | 4.8, 4.5 | 20, 18 |

Measured on 22 December 2026 with the program and library of `627d973` and the
`firth` and release `firth-vm` built from `4ea6f21`, on 4 cores shared with other
builds: the load average was between 27 and 36, so the wall times say little.
`run` and `add-rows` have been made simpler since, at about the same number of
steps. The table is to be measured once more when the cheaper `if`
(`meta/todos/todo.if-closure-cost.md`) is in.

From 1 MB to 5 MB, and from 100,002 to 200,002 fields, the time grows no
faster than the input. It is slow all the same: 5 MB takes about a minute of
CPU time. The next section says what a byte and a field cost. Many groups cost
more than many bytes: each row also looks its group up and puts it back in the
map.

## What was awkward

- **Text is read byte by byte.** There is no primitive that searches a text, so
  every byte costs about 67 steps, in `text.place-where` and the test it runs.
  An empty field costs about 395 steps, many of them for looking at a byte
  that may be past the end (`text.byte-or`) and for the values that `Result`
  and `Field` wrap (`meta/todos/todo.text-search-cost.md`).
- **The report for a buried `World` does not say what to do.** After
  `0 argument` the text lies on top of the `World`, so `0 argument 1 argument`
  is refused. `0 argument [ 1 argument ] dip` is the way, but the hint names
  neither `dip` nor `locals` (`meta/todos/todo.world-under-value-hint.md`).
- **Two steps that can fail need a type for what they leave together.**
  `result.and-then` passes one value on, so `add-rows` in `totals.firth` has the
  record `Step` for the groups and the next place
  (`meta/todos/todo.harder-tier-sequence-gaps.md`).
