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
| `csv.firth` | 76 | the program: arguments, input, and the table it prints |
| `reader.firth` | 134 | takes the input apart into records |
| `totals.firth` | 137 | the columns asked for, the rows, and the totals of each group |
| `writer.firth` | 28 | quotes a field that needs it |
| `problem.firth` | 78 | everything that can go wrong, with its message |

The map, the sort order of the groups, checked addition and numbers as text
come from the standard library. All of the work is done in Firth.

## Measured times

The first two inputs are those of `SPEC.md`, "Sizes". These commands write
them, a table of 100,000 groups, and one with 200 groups for a size in bytes:

```sh
python3 -c "print('k,v\\n\"' + 'x' * 60000 + '\",1')" > long.csv
python3 -c "print('key,amount,state'); [print(f'g{i % 5000:04d},{i},paid') for i in range(1, 20001)]" > groups.csv
python3 -c "import random; random.seed(1); print('k,v'); [print(f'key{random.randrange(10**9)},{i}') for i in range(100000)]" > keys.csv
size=1000000; python3 -c "import random; r = random.Random(1).randrange
print('date,region,product,amount,note')
n = 0
while n < $size: line = f'2026-{r(1,13):02d}-{r(1,29):02d},region-{r(200):03d},item {r(10000)},{r(-5000,100000)},\"late, twice\"'; print(line); n += len(line) + 1" > sales.csv
```

Two runs of each. CPU is the user time of the processes, with checking and
compiling the program in it. Every output was equal to that of a separate
Python program. The sales tables measured had four kinds of note, one of them
with doubled quotes, where the command above writes only one.

| Input | Size | CPU, seconds | Wall, seconds |
| --- | --- | --- | --- |
| One long field | 60 kB | 1.8, 1.9 | 7.3, 7.8 |
| 20,000 rows, 5,000 groups | 0.33 MB | 13.3, 12.5 | 54, 50 |
| Sales, 200 groups | 0.1 MB | 2.6, 2.5 | 11, 10 |
| Sales, 200 groups | 1 MB | 13.7, 14.3 | 54, 56 |
| Sales, 200 groups | 5 MB | 70.8, 56.6 | 248, 202 |
| 100,000 rows, nearly as many groups | 1.9 MB | 97.4, 95.0 | 368, 354 |
| Two rows of 100,002 fields | 0.4 MB | 6.4, 5.9 | 25, 20 |
| Two rows of 200,002 fields | 0.8 MB | 13.4, 10.8 | 56, 38 |
| One field of 200,000 doubled quotes | 0.4 MB | 4.8, 4.5 | 20, 18 |

Measured on 22 December 2026 with the `firth` and release `firth-vm` built from
`4ea6f21`, on 4 cores shared with other builds: the load average was between 27
and 36, so the wall times say little.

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
  and `Field` wrap.
- **No early return.** After a step that can fail, the rest of a word goes in
  an arm of `match`, or in a quotation for `result.and-then`. `add-rows` in
  `totals.firth` has two such steps, one inside the other, and so two arms that
  report an error.
- **A `World` cannot be reached under other values.** `0 argument 1 argument`
  is refused, because the first text lies on top of the `World`. Each argument
  needs a `locals` block of its own before the next is read.
