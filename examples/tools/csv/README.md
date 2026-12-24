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

The second runs the 75 cases on the four executors and takes about 15 seconds.
`csv.cases.json` was written from `SPEC.md` before the program was.
`empty-last-field.cases.json` has a case that the review of the program added.
`long-field.cases.json` has the field of 60,000 bytes of `SPEC.md`, "Sizes". It
takes about 40 seconds, and more steps than two of the executors go
(`dec.firth-test-executors`). The other input of "Sizes", 20,000 rows, passed too
on 23 December 2026, with the build named below, but took 23 minutes, since the
reference interpreter walks to each place from the start of the text
(`meta/todos/todo.reference-text-cost.md`); so it is not in a case file.
`planted.cases.json` has a case with a wrong expected value; CI checks that this
case fails.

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
write("tiny-rows.csv", "n\n" + "5\n" * 500000)
random.seed(1)
write("all-groups.csv", "n\n" + "".join(
    f"{n}\n" for n in random.sample(range(100000, 1000000), 142857)))
write("commas.csv", "n" + "," * 500000 + "\n5" + "," * 500000 + "\n")
```

The columns are `key amount` for `groups.csv`, `region amount` for the sales,
`n n` for the last three and `k v` for the others, as in

```sh
time firth run examples/tools/csv/csv.firth -- k v quotes.csv > out.csv
```

Two runs of each. CPU is the user time of the processes, with checking and
compiling the program in it. Every output was equal to that of a separate
Python program.

| Input | Size | CPU, seconds | Wall, seconds |
| --- | --- | --- | --- |
| `long.csv`: one long field | 60 kB | 0.72, 0.65 | 1.0, 0.8 |
| `groups.csv`: 20,000 rows, 5,000 groups | 0.33 MB | 2.0, 2.1 | 2.2, 2.3 |
| `sales-0.1.csv`: 200 groups | 0.1 MB | 0.73, 0.70 | 0.9, 0.9 |
| `sales-1.csv`: 200 groups | 1 MB | 2.3, 2.2 | 3.1, 2.8 |
| `sales-5.csv`: 200 groups | 5 MB | 9.0, 8.8 | 12.5, 10.9 |
| `keys.csv`: 100,000 rows, nearly as many groups | 1.9 MB | 13.4, 13.9 | 16.7, 22.5 |
| `wide-1.csv`: two rows of 100,002 fields | 0.4 MB | 1.6, 1.3 | 3.0, 2.3 |
| `wide-2.csv`: two rows of 200,002 fields | 0.8 MB | 2.5, 2.5 | 4.3, 4.4 |
| `quotes.csv`: one field of 200,000 doubled quotes | 0.4 MB | 1.2, 1.3 | 1.7, 2.3 |
| `tiny-rows.csv`: 500,000 rows of 2 bytes, one group | 1 MB | 9.1, 9.1 | 12.2, 12.1 |
| `all-groups.csv`: 142,857 rows, each its own group | 1 MB | 17.4, 17.7 | 23.4, 22.1 |
| `commas.csv`: two rows of 500,001 fields, all but one empty in the second | 1 MB | 4.5, 3.9 | 6.0, 5.6 |

Measured on 23 December 2026 with the program and library of `b5ac07a` and the
`firth` and release `firth-vm` of `b834b3e`, on 4 cores shared with other builds.
The load average was about 7, and 17 for the last three. Checking and compiling
the program takes about 0.5 s of the CPU time.

From 1 MB to 5 MB, and from 100,002 to 200,002 fields, the time grows no
faster than the input. The shape matters more than the size: 1 MB of sales takes
2.3 s and 1 MB of short rows with a group each, the dearest shape tried, 18 s.
Each row looks its group up in the map and puts it back, in steps in proportion
to the logarithm of the number of groups.

The day before, on the compiler and VM of `4ea6f21`, the 5 MB took 71 and 57 s of
CPU time and the 5,000 groups 13 s. Since then branches build no closures
(`meta/todos/todo.if-closure-cost.md`), the VM is faster, and the library and
this program have changed a little.

## What was awkward

- **Text is read byte by byte.** There is no primitive that searches a text, so
  every byte costs about 44 steps, in `text.place-where` and the test it runs.
  An empty field costs about 267 steps, many of them for looking at a byte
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
