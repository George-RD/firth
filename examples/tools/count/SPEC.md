# count: lines, words, characters and bytes

`count` counts what is in files, or in its standard input: lines, words,
characters, bytes, and the length of the longest line.

```
count [<option>...] [--] [<file>...]
```

```sh
firth run count.firth -- notes.txt ideas.txt   # lines, words and bytes, with a total
firth run count.firth -- -L notes.txt          # the length of the longest line
firth run count.firth -- -m < notes.txt        # one number, for a shell script
```

If `notes.txt` is `Buy milk`, LF, `Call Zoë`, LF, and `ideas.txt` is
`An idea with no newline at the end` without an LF, the first of these prints:

```
2  4 19 notes.txt
1  8 34 ideas.txt
3 12 53 total
```

Below, a byte is written as two hexadecimal digits, LF is 0A and CR is 0D.

## Arguments

Options come first, then files.

| Option | Count |
| --- | --- |
| `-l`, `--lines` | lines |
| `-w`, `--words` | words |
| `-m`, `--chars` | characters |
| `-c`, `--bytes` | bytes |
| `-L`, `--longest` | characters in the longest line |

The arguments are read from left to right.

1. An argument that is `--` ends the options. It is not a file. Every argument
   after it is a file.
2. Any other argument that starts with `-` and has more than one byte is an
   option. It is a long option from the table, or `--help`, or `-` and then one
   or more of the letters `l`, `w`, `m`, `c` and `L`, so `-lw` is `-l -w`.
   Anything else is an unknown option: another letter, even beside good ones, a
   long option cut short, or one with a value (`--lines=3`).
3. The first argument that is neither ends the options too. It is a file, and
   so is every argument after it, whatever it starts with. So in `count a -l`
   and `count a --`, `-l` and `--` are files. An empty argument is such a file.

At `--help` or an unknown option the reading stops. That argument alone decides
the outcome, whatever follows it, and no file and no standard input is read.

The options in the table may be given in any order and more than once; neither
changes the output. Without any of them, the counts are lines, words and bytes.

The file `-` is standard input, before or after `--`. A file that has that name
is reached as `./-`. Without a file, standard input is counted. Otherwise it is
left unread unless `-` is among the files.

## What is counted

A file is a sequence of bytes, and each is counted on its own: no line, word or
character runs from one file into the next.

- **Lines.** Each LF ends a line. If there are bytes after the last LF, or bytes
  and no LF, they are one more line. So `a` LF `b` is two lines, the same as
  `a` LF `b` LF, one LF alone is one line, and an empty file has none. (`wc -l`
  counts the LFs, so it gives one less when the last line has none.) A CR alone
  ends no line.
- **Words.** A word is a longest run of bytes that are not white space. White
  space is exactly these six bytes: 09, 0A, 0B, 0C, 0D and 20. All others belong
  to words, including zero bytes, other control characters, bytes that are not
  UTF-8, and the bytes of characters such as U+00A0 (no-break space).
- **Characters.** From the start of the file: if the bytes here start a well-formed
  UTF-8 sequence, that sequence is one character. If they do not, this one
  byte is one character. Then the same from the next byte on. So every byte
  belongs to one character. A character is a code point: a combining
  accent is one of its own, and so are LF, CR, a zero byte and a byte order mark.
- **Bytes.** All of them.
- **The longest line.** The length of a line is its number of characters without
  its line ending. The ending is LF, together with the CR directly before it if
  there is one. Any other CR counts, such as the first of two before an LF, or
  one that ends a last line without an LF. A tab is one character. This count is
  the greatest length of any line, and 0 for an empty file.

A well-formed sequence is as in the Unicode Standard (table 3-7):

| First byte | Then |
| --- | --- |
| 00 to 7F | nothing |
| C2 to DF | 80 to BF |
| E0 | A0 to BF, 80 to BF |
| E1 to EC, EE, EF | 80 to BF, twice |
| ED | 80 to 9F, 80 to BF |
| F0 | 90 to BF, then 80 to BF, twice |
| F1 to F3 | 80 to BF, three times |
| F4 | 80 to 8F, then 80 to BF, twice |

So the two bytes E2 82 with no third are two characters, and the surrogate
ED A0 80 is three.

## Output

There is one line for each file that could be read, in the order of the
arguments. A file named twice is read and counted twice. Standard input that is
named twice is at its end the second time, so all its counts are then 0.

If two or more files are given, whether or not they could be read, a last line
has the totals, named `total`. The total of a count is the sum over the lines
above it, but for the longest line it is the greatest of them. If no file could
be read, the totals are 0. With one file, or none, there is no total.

A line is the chosen counts and then the name, separated by one space, and ended
by LF. The counts are in the order of the table under "Arguments".

- Counts are decimal, without leading zeros. Each is padded on the left with
  spaces to the width of the longest number in its column, the total included.
  So where there is one line there is no padding.
- The name is the argument as it was given, byte for byte, even if it holds an
  LF or is not UTF-8. For `-` it is `-`. Without a file argument, the line ends
  after the last count, with no space.

`--help` writes this to standard output, each line ended by LF:

```
usage: count [<option>...] [--] [<file>...]
Count the lines, words, characters and bytes of each file.

  -l, --lines    lines
  -w, --words    words
  -m, --chars    characters
  -c, --bytes    bytes
  -L, --longest  characters in the longest line
  --help         print this text

Without a count option: lines, words and bytes.
The counts are always printed in the order above.
With no file, or for the file -, standard input is read.
```

## Errors and status

| Outcome | Standard error | Status |
| --- | --- | --- |
| every file was counted, or `--help` | nothing | 0 |
| a file does not exist or cannot be read | `count: cannot read <file>` | 1 |
| an unknown option | `count: unknown option <argument>`, then the first line of the help text | 2 |

Each message is ended by LF. `<file>` and `<argument>` are the whole argument as
it was given, byte for byte, even when it is empty. For `-lx` the message names
`-lx`.

A file that cannot be read does not stop the program. There is one message for
each time such a file is named, in the order of the arguments, and the other
files are counted and printed as above. After an unknown option nothing is
written to standard output.

The second row is not about standard input, named `-` or not. If that cannot be
read (`count < some-directory`), or standard output cannot be written,
`firth run` stops the program with a status of its own
(`docs/getting-started.md`, "Errors and finite execution"). A program cannot
notice either, so this page asks nothing of it there.

This page fixes what goes to each of the two streams. It does not fix which is
written first, so on a terminal the messages may come before the counts.

## Sizes

The program must finish under `firth run`, with these outputs, on the files that
these commands make. Running times are to be measured and recorded. This page
promises none.

1. **Many lines** (3,888,895 bytes). `count -lwmcL many.txt` prints
   `200000 600000 3488895 3888895 17 many.txt`, and with `< many.txt` in place of
   the name it prints the same without the name.

   ```sh
   awk 'BEGIN { for (i = 1; i <= 200000; i++) print i " naïve café" }' > many.txt
   ```

   The numbers from 1 to 200000 have 1,088,895 digits. Every line adds 12
   characters to its number, or 14 bytes, with the LF.

2. **One long line, and only empty ones** (5,000,000 bytes each).
   `count -lwmcL long.txt empty.txt` prints the three lines below.

   ```sh
   head -c 5000000 /dev/zero | tr '\0' 'a' > long.txt
   head -c 5000000 /dev/zero | tr '\0' '\n' > empty.txt
   ```

   ```
         1 1  5000000  5000000 5000000 long.txt
   5000000 0  5000000  5000000       0 empty.txt
   5000001 1 10000000 10000000 5000000 total
   ```

3. **Many files.** `count $(cat names)` must print what is in `expected`.

   ```sh
   for i in $(seq 1000); do echo "x $i" > "f$i"; echo "f$i"; done > names
   awk 'BEGIN { for (i = 1; i <= 1000; i++)
     printf "%4d %4d %4d f%d\n", 1, 2, 3 + length(i), i
     print "1000 2000 5893 total" }' > expected
   ```

`count.cases.json` holds the small cases, for `firth test`.
