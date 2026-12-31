# Writing a case file

A case file is JSON in the format `firth.cases.v1`. One file serves Firth and Python. Any mistake
in its form refuses the whole file, so run `check_cases.py FILE [main.py]` before you hand it over.

```json
{
  "schema": "firth.cases.v1",
  "source": "main.firth",
  "cases": [
    {"name": "copies bytes that are not UTF-8",
     "fuel": 1000000,
     "world": {"args": ["a", "b"], "files": [{"name": "a", "contents": {"bytes": [255, 10]}}]},
     "expect_world": {"stdout": "2 bytes\n",
                      "files": [{"name": "a", "contents": {"bytes": [255, 10]}},
                                {"name": "b", "contents": {"bytes": [255, 10]}}]}}
  ]
}
```

## Members

An unknown member, or one given twice, refuses the file. Numbers have no fraction and no exponent.

| Where | Member | Meaning, and what it is when left out |
| --- | --- | --- |
| file | `schema`, `source`, `cases` | as above, all needed here; at least one case |
| file | `comment` | a string, ignored |
| case | `name` | needed here; different in every case; one line, no control characters |
| case | `world`, `expect_world` | both needed; either may be `{}` |
| case | `fuel` | 0 to 1,000,000,000; left out, 100,000 |
| `world` | `args` | the arguments; none |
| `world` | `files` | the files the program finds; none |
| `world` | `stdin` | standard input; empty |
| `expect_world` | `stdout`, `stderr` | empty |
| `expect_world` | `status` | 0 to 63; left out, 0 |
| `expect_world` | `files` | **all** files left at the end; left out, exactly those of `world`, unchanged |
| `expect_world` | `stdin_rest` | the input not read; left out, all of it. The trial does not compare it, but `firth test` does: write `""` if the program reads all its input |

Leaving a member out of `expect_world` never means "not checked". Do not use `entry`, `stack`,
`expect`, `expect_trap` or `expect_error`: they mean nothing for a Python program.

## Texts and bytes

Every argument, file name, content, input and output is a string, which stands for its UTF-8
bytes, or `{"bytes": [...]}` with numbers from 0 to 255. Use the second for bytes that are not
UTF-8. There is no form in hexadecimal, and a lone surrogate such as `"\ud800"` is refused.
Write a CR as `\r` in the string. An argument cannot hold a zero byte.

## Files

- Files are in strictly increasing bytewise order of their names, in `world` and in
  `expect_world`: `-` and `.`, then digits, then `A` to `Z`, then `a` to `z`, and a name comes
  before a longer one that starts with it (`a`, `a.txt`, `b`). So `purchases` comes before
  `sales`, whatever the order of the arguments.
- A file has exactly one of `contents` and `"unreadable": true`. `"writable": false` marks one
  that cannot be written.
- A file that does not exist is one that is not listed.
- If you give `files` in `expect_world`, repeat every file that stays, unreadable ones included.
- Use plain relative names. `main.py` and `main.image` are taken by the program.

## Fuel, time and sizes

- Fuel is a step budget of `firth test` alone. In scoring, `firth run` has no step limit and
  Python has none; the limits are 60 seconds, 1 GiB of memory, and 16 MiB for each output or file
  written. When fuel runs out the case fails in `firth test`. If in doubt, give 1,000,000,000.
- The case file has at most 1 MiB (1,048,576 bytes), escapes and spaces included. A list of bytes
  takes several times its size.
- A case whose standard input and files have at most 8,192 bytes together is also compared on all
  of Firth's executors. Two of these stop at 1,000,000 steps, whatever the fuel, which does not
  fail the case.
- The visible cases are printed in full in the author's prompt, so keep them small.

## Marks in a case name

A hidden case ends its name with its marks if its result turns on what a mark stands for. The
words are exactly these:

| Mark | The result turns on | As in |
| --- | --- | --- |
| `[int64]` | a 64-bit bound | `a sum past the bound [int64]` |
| `[bytes]` | bytes that are not UTF-8 | `the argument is printed as it is [bytes]` |
| `[text-mode]` | line ends or Python's text mode | `neither file ends with a newline [text-mode]` |

A case that turns on two of them ends with both, `[bytes] [text-mode]`.

These marks are the only square brackets allowed in a case name, and they stand at its end. The
analysis reads them. A clause of the page, a rule's number or any other note goes in the name as
words, without brackets.

A visible case needs no mark, and its name is shown to the author, so it must not give away what
the case tests beyond what the specification says.

## Expected results

Work each one out by hand from the specification, before you see any program's output. If a program
then differs, say so. Do not change the case to match it.
