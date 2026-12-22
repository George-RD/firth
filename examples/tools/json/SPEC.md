# json: check, print and query a JSON document

`json` reads one JSON document from standard input, parses all of it to a
tree, and prints the tree, or one value from it, on standard output.

```
json [--indent N] [--raw] [get PATH]
```

```sh
json < in.json                          # compact, on one line
json --indent 2 < in.json               # indented by two spaces a level
json --raw get users.0.name < in.json   # one string, ready for a shell script
```

## Arguments

Arguments are read from left to right: options first, in any order, then
nothing or `get PATH`, then nothing more.

- `--indent N` prints indented. `N` is one digit from `1` to `8`. If it is given
  more than once, the last one counts, but each must be valid.
- `--raw` changes only the case where the value to print is a string: its
  decoded bytes are written, without quotes or escapes. Giving it twice is the
  same as once.
- `get PATH` prints one value instead of the whole document. The argument after
  `get` is always the path, even when it starts with `--`, and must be there.

`PATH` is split at each `.` into one or more segments, so `a..b` has an empty
segment in the middle, and an empty `PATH` is one empty segment. In a segment
`\.` is a dot and `\\` a backslash. A backslash before anything else, or at the
end, is a usage error.

Anything else is a usage error. It is found before standard input is read, which
is then left unread.

## Results

| Outcome | Standard output | Standard error | Status |
| --- | --- | --- | --- |
| printed | the value and one newline | nothing | 0 |
| syntax error | nothing | `json: line L, column C, byte B: REASON` | 1 |
| usage error | nothing | `usage: json [--indent N] [--raw] [get PATH]` | 2 |
| no value at the path | nothing | `json: no value at PREFIX` | 3 |

Each message is ended by one newline. Except after a usage error,
standard input is read to its end. The whole document is parsed before the path
is looked up, so a syntax error anywhere wins over a missing value.

## What is accepted

The grammar is RFC 8259, in full: any value may be the whole document, white
space is space, tab, line feed and carriage return only, and there are no
comments, trailing commas or other extensions. These points go beyond the grammar:

- **Byte order mark.** The bytes EF BB BF at the very start are skipped. They
  still count in the byte offset, and as one character in the column. Only one
  is skipped. A second one, or one cut short, is an error at its first byte:
  `expected a value`. Inside a string EF BB BF is an ordinary character.
- **Numbers** are checked against the grammar and kept as the text they were
  written with. `1.0`, `-0`, `1E+05` and a number of 40 digits print unchanged.
  Nothing is converted, rounded or range-checked.
- **Strings** are decoded to bytes. A `\u` escape becomes the UTF-8 of its
  character, and a high surrogate escape (D800 to DBFF) directly followed by a
  low one (DC00 to DFFF) becomes one character. Any other surrogate escape is an
  error. `\u0000` is allowed.
- **Raw bytes in strings** must be UTF-8 as the Unicode Standard defines it: no
  overlong forms, no encoded surrogates, nothing above U+10FFFF. Bytes 00 to 1F
  must be escaped. Byte 7F need not be.
- **Object members** keep their order, and members with the same key are all
  kept and printed.
- **Nesting.** At most 128 arrays and objects may be open at once.

Only one document is accepted. Data after it, such as the second line of a
JSON Lines file, is an error.

## Syntax errors

Only the first error is reported. `B` is the number of bytes before it. `L` is 1
plus the number of line feeds among those bytes. `C` is 1 plus the number of
characters (code points, not bytes) after the last of those line feeds, or from
the start if there is none. A carriage return is an ordinary character here.
Everything before the first error is valid UTF-8, so the count is always defined.

Between tokens, after white space, the reason depends on what may come next, and
the place is the first byte that does not fit:

| Where | REASON |
| --- | --- |
| at the start, after `:`, or after `,` in an array | `expected a value` |
| after `[` | `expected a value or ']'` |
| after a value in an array | `expected ',' or ']'` |
| after `{` | `expected a string or '}'` |
| after `,` in an object | `expected a string` |
| after a key | `expected ':'` |
| after a value in an object | `expected ',' or '}'` |
| after the document | `expected the end of the input` |

If the input ends at such a place, other than after the document, the reason is
`unexpected end of input` and the place is the end of the input.

`true`, `false` and `null` must be there in full. If they are not (`tru`,
`nulL`), the place is their first letter and the reason is the one in the table,
as for any byte that cannot start a value. Letters after a full word belong to
what comes next: `nullx` is `null` and then an error at `x`.

A number is read as far as the grammar allows. Where a digit is required (after
`-`, after `.`, and after `e` or `E` with its optional sign) and another byte is
there, the reason is `expected a digit`, at that byte. If the input ends there,
it is `unexpected end of input`. After a leading `0` the number has no more
integer digits, so in `[01]` the error is at the `1`: `expected ',' or ']'`.

In a string, the place is the first byte of the character or escape at fault:

| Fault | REASON |
| --- | --- |
| a raw byte 00 to 1F | `unescaped control character` |
| bytes that are not UTF-8, or a sequence cut short | `invalid UTF-8` |
| `\` not followed by one of `" \ / b f n r t u`, or `\u` not followed by four hexadecimal digits of either case | `invalid escape` |
| a high surrogate escape not directly followed by a complete low one, whatever follows instead, or a low one on its own; the place is the high one, or the low one on its own | `unpaired surrogate` |

These hold at the end of the input too: `"ab\` is an invalid escape at the
backslash. If the input ends where the next character or the closing quote
should start, the reason is `unexpected end of input`, at the end.

A `[` or `{` that would open level 129 is an error at that byte:
`nesting deeper than 128 levels`.

## Finding a value

Start at the document and take the segments in turn.

- In an object, a segment is a key, compared byte for byte with the decoded keys.
  If several members match, the last one is taken.
- In an array, a segment is an index from 0: `0`, or digits without a leading
  zero. It may have any number of digits. An index past the end has no value.
- Anything else has no value: another segment on an array, a key that is not
  there, or any segment on a string, number, `true`, `false` or `null`.

There is no going back to try an earlier duplicate. `PREFIX` in the message is
the start of `PATH`, exactly as it was given, up to the end of the first segment
that has no value. So `a.b.c` on `{"a":{}}` gives `json: no value at a.b`. The
dot after that segment is left out. If the segment is empty and first, `PREFIX`
is empty and the message ends with the space after `at`. The bytes of `PATH` are
written as the program receives them, even a line feed or bytes that are not
UTF-8. (`firth run` passes its arguments as UTF-8, so a byte that is not UTF-8
is already U+FFFD when it reaches the program. A case's `args`, and `firth-vm
exec`, pass the byte itself.)

## Printing

Compact output has no white space between tokens. Indented output is as below:
each element or member on its own line, `N` spaces for each level, a comma
directly after each but the last, and one space after each colon. An empty array
is `[]` and an empty object `{}` in both forms. A value found by a path is
printed as if it were the whole document.

```
{
  "a": [
    1,
    2
  ],
  "b": {}
}
```

Strings, keys included, are written from their decoded bytes. `"` is `\"`, `\` is
`\\`, and bytes 08, 09, 0A, 0C and 0D are `\b`, `\t`, `\n`, `\f` and `\r`. The
other bytes below 20 are `\u00` and two lower-case hexadecimal digits. Every
other byte is written as it is, including `/`, byte 7F and non-ASCII characters.

## Sizes

The program must handle these under `firth run`. They are too long for
`firth test`. Running times are measured and recorded, not promised. The
expected outputs come from text templates, not from a JSON program.

1. 2,000 records, 183,783 bytes of input. `json < big.json` must equal `big.out`, and
   `json --raw get 1999.name < big.json` must print `café 1999`.

   ```sh
   awk 'BEGIN { print "["; for (i = 0; i < 2000; i++)
     printf "  {\"id\": %d, \"name\": \"caf\\u00e9 %d\", \"tags\": [\"a\", \"b\"], \"score\": -1.50e+3, \"ok\": true}%s\n",
       i, i, (i < 1999 ? "," : ""); print "]" }' > big.json
   awk 'BEGIN { printf "["; for (i = 0; i < 2000; i++)
     printf "{\"id\":%d,\"name\":\"café %d\",\"tags\":[\"a\",\"b\"],\"score\":-1.50e+3,\"ok\":true}%s",
       i, i, (i < 1999 ? "," : ""); print "]" }' > big.out
   ```

2. One string of 100,000 letters `a`, 100,003 bytes of input. `json < long.json`
   must equal `long.json`.

   ```sh
   awk 'BEGIN { printf "\""; for (i = 0; i < 100000; i++) printf "a"; print "\"" }' > long.json
   ```
