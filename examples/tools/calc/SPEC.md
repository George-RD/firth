# calc: an expression calculator

`calc` reads lines from standard input. Each line is an expression, whose
value it prints, or an assignment to a variable. Arithmetic is on signed
64-bit integers and is checked: a result that does not fit is reported, never
wrapped. A line that fails is reported with its line and column, and the next
line is read as usual.

```
$ printf 'net = 3 * 1250\nnet + net / 5\nnet / 0\n' | firth run calc.firth
4500
calc: 3:5: division by zero
```

MAX is 9223372036854775807 and MIN is -9223372036854775808.

## Input and output

- Text is bytes. A line ends at a newline byte (10). A last line without a
  newline is still a line. Nothing follows the last newline, so empty input
  has no lines. Lines are numbered from 1, and blank lines count.
- An expression that succeeds writes its value and a newline to standard
  output: decimal, no leading zeros, `-` in front when negative, no other
  sign or spacing. A comparison has the value 1 when true and 0 when false.
- An assignment that succeeds, and a line with no tokens (blank, or only a
  comment), write nothing.
- A line that fails writes nothing to standard output and exactly one line to
  standard error: `calc: LINE:COLUMN: MESSAGE` and a newline. COLUMN is a byte
  position in the line, counted from 1. A tab is one column.
- What a line writes is written before the next line is read, so `calc` can be
  used at a terminal.
- `calc` takes no arguments. Given any, even an empty one, it reads no input
  and writes
  `calc: takes no arguments; it reads expressions from standard input` and a
  newline to standard error, and ends with status 2.
- Otherwise it reads all of its input, and ends with status 0 if no line
  failed (also when there were no lines) and 1 if any did.

## Tokens

A line is split into tokens from left to right, taking the longest token that
fits at each point.

- Space, tab and carriage return (32, 9, 13) separate tokens and are skipped,
  so lines may end in CR LF.
- `#` starts a comment that runs to the end of the line. Any byte may appear
  in it.
- A number is one or more digits `0` to `9`, always decimal. Leading zeros are
  allowed.
- A name is a letter `A` to `Z`, `a` to `z` or `_`, then any number of
  letters, digits and `_`. Case matters. No names are reserved.
- The symbols are `+ - * / % ( ) = == != < <= > >=`.

Any other byte is an error, and so is `!` without `=` right after it. There is
no space needed between tokens: `2x` is the number `2` and the name `x`.

## Grammar

```
line       = name "=" comparison | comparison
comparison = sum [ ( "==" | "!=" | "<" | "<=" | ">" | ">=" ) sum ]
sum        = product { ( "+" | "-" ) product }
product    = unary { ( "*" | "/" | "%" ) unary }
unary      = "-" unary | primary
primary    = number | name | "(" comparison ")"
```

`[ ]` is optional and `{ }` is zero or more. A line whose first two tokens are
a name and `=` is an assignment. The binary operators in `sum` and `product`
group to the left. Unary minus binds tighter than all of them. Comparisons
bind loosest and do not chain: `1 < 2 < 3` is a syntax error. There is no
unary plus.

A number may be at most MAX, with one exception: 9223372036854775808 is
allowed as the whole operand of a unary minus, and the two together are the
literal MIN. White space between them makes no difference. In
`-(9223372036854775808)` and `0 - 9223372036854775808` the number is too
large, because it is not itself the operand of a unary minus.

## Evaluation

Operands are evaluated from left to right, and then the operator. Every
intermediate result must lie between MIN and MAX.

- `+`, `-`, `*` and unary `-` give the exact result, or overflow. The literal
  MIN is not an overflow, but negating the value MIN is.
- `a / b` is the exact quotient rounded towards zero: `-7 / 2` is `-3`.
- `a % b` is the remainder that goes with it, `a - (a / b) * b` in exact
  arithmetic. It is zero or has the sign of `a`: `-7 % 2` is `-1` and `7 % -2`
  is `1`.
- `/` and `%` with `b` zero are a division by zero. MIN `/ -1` overflows.
  MIN `% -1` is `0`, and is not an error.
- A name has the value last assigned to it on an earlier line. An assignment
  evaluates its right side first and then sets the variable. If the line fails,
  the variable is left as it was, or still unknown.

## Errors

| Message | Column |
| --- | --- |
| `unexpected character` | the byte |
| `unexpected 'TOKEN'` | the first byte of the token |
| `unexpected end of line` | just after the last byte of the last token |
| `number too large` | the first digit |
| `unknown variable 'NAME'` | the first byte of the name |
| `division by zero` | the `/` or `%` |
| `overflow` | the operator, or the `-` for a unary minus |

TOKEN and NAME are written exactly as in the input, at full length.

At most one error is reported for a line, the first found in this order:

1. The whole line is split into tokens. The leftmost bad byte is `unexpected
   character`. Bytes in a comment are never bad.
2. The whole line is parsed, and the leftmost error is reported. A token that
   cannot follow the tokens before it is `unexpected 'TOKEN'`, whatever its
   size if it is a number. A number that the grammar allows where it stands
   but is too large is `number too large`, even if the line is wrong further
   right. If every token fits but the line is not complete, the error is
   `unexpected end of line`: `(1 + 2` fails at column 7, and so does
   `(1 + 2  # sum`.
3. The line is evaluated in the order given above. The first operation or name
   that fails is reported and the rest is not evaluated.

So `1 / 0 +` is a syntax error, not a division by zero.

## Sizes

The program must give the right output for each of these, and for input that
combines them: 1,048,576 bytes of input; a line of 131,072 bytes; 5,000
different variables; 1,000 levels of nesting, counting parentheses and unary
minuses together. What happens past a limit of the machine is not specified,
but the program sets no limit of its own.

These three inputs are run with `firth run`. The time of each, and of the same
input at twice the count, is measured and recorded. No time is promised.

- Running total: the line `t = 0`, then for i from 1 to 10,000 the line
  `t = t + i * 3 - (i - 1)` with i in decimal, then `t`. That is 297,796
  bytes. The output is the one line `100020000`, which is n(n + 2) for n
  lines.
- Many variables: the line `v0 = 0`, then for i from 1 to 5,000 the two lines
  `vI = vH + I` and `vI`, where I is i and H is i - 1 in decimal (`v1 = v0 + 1`,
  `v1`, and so on). That is 130,576 bytes. The output is 5,000 lines, and line
  i is i(i + 1)/2. The last is `12502500`.
- One long line: 30,000 times `1`, joined by ` + `, and a newline. That is
  119,998 bytes. The output is `30000`.

Nesting is run with `firth run` too: 1,000 `(`, then `7`, then 1,000 `)`
gives `7`, and 1,000 `-` before `7` gives `7`. `deep.cases.json` holds both as
cases; the others stay at 20 levels.
