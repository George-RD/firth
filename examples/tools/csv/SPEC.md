# csv: totals by group

`csv` reads a CSV table, groups its rows by one column, and prints the count,
sum, minimum and maximum of another column for each group, as CSV.

```sh
firth run csv.firth -- region amount sales.csv
firth run csv.firth -- region amount < sales.csv
```

With this input, the output is as shown.

```
date,region,amount          region,count,sum,min,max
2026-01-05,north,120        north,2,90,-30,120
2026-01-05,south,75         south,1,75,75,75
2026-01-06,north,-30
```

## Arguments and input

- The arguments are `<group-column> <value-column> [<file>]`. Both columns are
  named as in the header. They may be the same column.
- With any other number of arguments the program reads nothing.
- With a file, the program reads that file and leaves standard input unread.
  Without one, it reads all of standard input, even when it finds an error.
- Text is bytes. Every comparison of names and groups is of exact bytes: case
  and spaces count, and nothing is trimmed. A name in the header is compared by
  its contents, after its quotes are removed, so the header `"k"` is named `k`.

## Reading CSV

The format is RFC 4180, with these points settled.

1. If the input starts with the bytes EF BB BF (a UTF-8 byte order mark), they
   are skipped. Only one mark is skipped.
2. A record is one or more fields separated by commas. It ends at LF, at CR LF,
   or at the end of the input. One input may mix the two line endings. The last
   record may end with or without one, and the end of the input straight after a
   line ending starts no record.
3. Where a record could start, a line with no bytes before its line ending is an
   empty line. It is skipped, also before the header. Inside quotes there are no
   empty lines: every line ending there is data (rule 4). A line that holds only `""`, a space, a comma or a CR
   without LF is not an empty line.
4. A field whose first byte is `"` is quoted. It runs to the next `"` that is
   not doubled. Inside it `""` means one quote, and commas, CR and LF are data,
   kept as they are. The closing quote must be followed by a comma, LF, CR LF
   or the end of the input.
5. Any other field runs to the next comma, record end or end of input. It may
   be empty, also after a comma at the end of the input. It must not contain
   `"`. A CR that is not followed by LF is data in it.
6. The first record is the header. If there is none, that is an error. The
   header may be the only record.
7. Each column asked for must appear exactly once in the header. Other names
   may be repeated or empty.
8. Every other record is a row and must have as many fields as the header.
9. The value must be an optional `-` followed by one or more digits, and must
   lie from -9223372036854775808 to 9223372036854775807. Leading zeros and `-0`
   are accepted. An empty cell, a `+`, a space, a decimal point or any other
   byte is an error. A quoted value is read by its contents, so `"5"` is 5.
   Other columns are not examined.

A line is counted at each LF, inside quotes or not, and the first line is 1. A CR
without LF does not end a line, and skipped lines count. The line number of a
record is that of its first byte.

## Output

The first line is the group column's name, then `count,sum,min,max`. After it
comes one line for each group:

    <group>,<count>,<sum>,<min>,<max>

- Groups are in increasing order of their contents, compared as unsigned bytes.
  A group comes before any longer one that it begins. The order is that of the
  contents, not of the quoted output.
- An empty cell in the group column is a group like any other, written as an
  empty field.
- The column name and the group are quoted when they contain a comma, a quote,
  CR or LF, and only then. A quote inside is doubled.
- Numbers are decimal, with `-` before a negative one and no leading zeros.
- Each line ends with LF, whatever the input used.
- A header with no rows gives the first line alone.

The sum is kept in signed 64 bits and added to in row order. A row that takes
its group's sum out of that range is an error, even if a later row would have
brought it back.

## Errors

The program reports the first error and stops. Then nothing is written to
standard output. The message below, ended by LF, goes to standard error. A
successful run writes nothing to standard error and ends with status 0.

| Error | Standard error | Status |
| --- | --- | --- |
| not two or three arguments | `usage: csv <group-column> <value-column> [<file>]` | 2 |
| the file does not exist or cannot be read | `csv: cannot read <file>` | 1 |
| no header | `csv: the input has no header` | 1 |
| a column is not in the header | `csv: no column named <name>` | 1 |
| a column is in the header twice or more | `csv: more than one column named <name>` | 1 |
| a `"` in a field that did not start with one | `csv: line <n>: quote in an unquoted field` | 1 |
| anything else after a closing quote | `csv: line <n>: text after a closing quote` | 1 |
| the input ends inside quotes | `csv: line <n>: quote is not closed` | 1 |
| a row of the wrong length | `csv: line <n>: wrong number of fields: found <a>, expected <b>` | 1 |
| a value that is not an integer in range | `csv: line <n>: the value is not a 64-bit integer` | 1 |
| a sum out of range | `csv: line <n>: the sum does not fit in 64 bits` | 1 |

The angle-bracketed words in the usage line are printed as shown. Elsewhere
`<file>` and `<name>` are the argument, unquoted and unchanged, even when it is
empty or holds an LF, `<n>` is the line number of the record, and `<a>` and `<b>`
are decimal numbers.

"First" means this order. The arguments are checked, then the file, then the
header, then each row in turn. In the header, the order is quoting, then the
group column, then the value column. In a row, it is quoting (the leftmost
error), then the number of fields, then the value, then the sum. A row is
finished before the next is looked at, so a bad value on line 2 is reported
before an unclosed quote on line 3. The leftmost quoting error is the first one
met when reading the record from its start by the rules above.

## Sizes

The program must finish, with the output below, on both of these inputs. The
running time is to be measured and recorded. This page promises none.

**Many rows and groups** (328,911 bytes). The header is `key,amount,state`.
Then for i from 1 to 20000 there is a row `g<k>,<i>,paid`, where k is i mod 5000
written with four digits. Every line ends with LF. Run with `key amount`. The
output has 5,001 lines. The first three and the last are:

```
key,count,sum,min,max
g0000,4,50000,5000,20000
g0001,4,30004,1,15001
g4999,4,49996,4999,19999
```

For k from 1 to 4999 the four values are k, k+5000, k+10000 and k+15000, so the
line is `g<k>,4,<4k+30000>,<k>,<k+15000>`, with the group's k in four digits and
the numbers without leading zeros. The groups arrive almost in order, as they
often do in real exports.

**One long field.** The input is `k,v`, LF, a quote, 60,000 letters `x`, a
quote, `,1` and LF. Run with `k v`. The output is `k,count,sum,min,max`, LF, the
60,000 letters without quotes, `,1,1,1,1` and LF.

These inputs run under `firth run`: `firth test` would take a million steps and
more for them on the reference, which is slow over long texts
(`todo.reference-text-cost`). `csv.cases.json` holds the small cases.
