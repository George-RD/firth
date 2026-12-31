# Getting started with Firth

This guide describes the **implemented portable execution profile**, rather
than every feature in the language design. It is also the starting point for
an agent authoring and running a program.

## Installation

The current distribution is the source repository. There is no standalone
release installer. With the tools below,
`python3 tools/release/make_archive.py <directory>` builds a ready-made archive that runs
without Lean and Rust. It does so on Linux (x86-64) and macOS (arm64) alone, for the system
it runs on. No release of it has been published.

Install Git, Python 3.11 or newer, a C toolchain, and the
[elan](https://github.com/leanprover/elan#installation) and
[rustup](https://rustup.rs/) toolchain managers. Ubuntu needs a working C
compiler and linker; on macOS install the Xcode command-line tools.

```sh
git clone https://github.com/George-RD/firth.git
cd firth
```

The checked-in pins select Lean `leanprover/lean4:v4.30.0` and Rust `1.93.0`.
Do not substitute an arbitrary Lean version: the proof records and exported
kernel programs are checked against what the pinned toolchain builds. Rust's pin includes rustfmt and clippy.

```sh
lake --version
cargo --version
lake build
(cd src/runtime/vm && cargo build --release --locked)
```

`lake build` builds the `firth` command at `.lake/build/bin/firth`; the
cargo step builds the VM it runs programs on. Put the command on your path,
or call it by that path:

```sh
export PATH="$PWD/.lake/build/bin:$PATH"
firth --version
```

`firth` does not build anything itself. After changing the toolchain, run
`lake build` (and the cargo step, for a VM change) again. It finds the VM as
`--vm <path>`, else `$FIRTH_VM`, else the release build and then the debug
build under `src/runtime/vm/target` of the checkout it was built in. No
Python is needed for the examples below. The CI
workflow tests the source build on Ubuntu 24.04; other environments must
pass the same gates before their results are trusted.

## First program

Create `add.firth`:

```firth
: main
  ( -- result:Int^many )
  41 1 prim +;
```

A colon begins a word definition and a semicolon ends it. The parentheses
state its stack effect: this word consumes nothing and returns one integer.
The body runs left to right. `41` and `1` push values; `prim +` consumes both
and pushes their sum. `^many` means a value can be copied or discarded.

```sh
firth check add.firth
firth run add.firth --entry main
```

`check` prints `add.firth: ok (1 word checked and compiled, 0 warnings)`.
`run` prints the final stack as one JSON array, bottom to top:

```json
[42]
```

`check` checks every definition and then compiles every word, so a word the
portable compiler cannot lower (such as one with an integer past 64 bits) is refused by
`check` too. A checker error is printed on stdout with the file, line and
column, the source line with a caret under the error, the message, the hint
and the diagnostic code, and its word, expected and actual stack where it has
them, as here:

```text
add.firth:3:15: error: `prim +` in `main` takes 2 values (Int, Int), bottom to top, but only 1 value is on the stack before it: the result of `prim +` (Int). `main` declares no inputs, but its body takes 1 input.
 3 |   41 1 prim + prim +;
   |               ^^^^^^
  word: main
  hint: Push the missing value before `prim +`, or take it as an input in the signature.
  code: firth.type.stack-underflow

add.firth: refused (1 error)
```

That is what `check` prints if the body had an extra `prim +`
(`41 1 prim + prim +;`); it exits with status 65.

Lines and columns start at 1 and count characters, not bytes. Warnings are
printed the same way and do not fail the check. Those of the files a program
imports are only counted, in one line that gives the command that shows them;
`--json` has them all. A compiler refusal has no
source position yet (`todo.compile-error-location`): it is printed as
`<file>: error: the compiler refused `<word>`: <message>`, with the word and
the code, and no line, caret or hint.

`firth check --json` prints the same content as JSON, compact on one line on
stdout, and exits 65 on a refusal: the checker's answer with its diagnostic
envelopes (`status` `failure`, `diagnostics`), or the compiler's answer with
its `compile_error` (`code`, `word`, `message`), or on success
`{"command":"check","status":"success","warnings":[...],"words":[...]}`. This
names words as the text does (`helper@lib/math.firth` for another file's private
word). It is not what `python3 tools/loop/firth_run.py check` prints, which is spaced
JSON on success and, on a refusal, one `error` string on stderr holding the
diagnostics' Python repr.

A program with imports is loaded from the source file's directory. `--root DIR`
(accepted by `check`, `run` and `test`) names another source root, for imports
that use `..` to reach files above it. A path that starts with `std:` names a
file of the standard library, whatever the root: `import "std:decimal.firth";`.
The library is the `stdlib` directory of the checkout `firth` was built in;
`--stdlib DIR` names another. A file of it is imported only by its `std:` name,
not by a relative path.

## Inputs, multiple words and branches

`examples/mvp/choose-increment.firth` contains:

```firth
: main
  (forall ρ; ρ n:Int^many flag:Bool^many -- ρ result:Int^many)
  [ increment ] [ identity ] if;

: increment
  (forall ρ; ρ n:Int^many -- ρ result:Int^many)
  1 prim +;

: identity
  (forall ρ; ρ n:Int^many -- ρ result:Int^many)
  ;
```

`ρ` is the untouched part of the stack. `forall ρ` binds it. The rightmost
input is the top of the stack. Names such as `n` and `result` only document
the stack: they are not variables, and writing `n` in the body is an
unresolved name. The body works on the stack itself. To refer to inputs by
name, bind them with `locals`, which takes one value off the stack for each
name, the last name from the top:

```firth
: difference
  (forall ρ; ρ a:Int^many b:Int^many -- ρ r:Int^many)
  locals { a b } { a b prim - };
```

Inside the second braces, `a` and `b` can be used any number of times. The
result is whatever the block leaves on the stack; `r` is never assigned.
The names follow the stack effect from left to right, so the top input is the
last name. A block that opens the body and uses the stack effect's names in
another order, such as `locals { b a }` here, is refused with
`firth.name.locals-order`: it would give `b` the value the effect calls `a`.

Brackets create a quotation: code that runs only when called or selected.
`if` consumes the Boolean below the two quotations and executes the first
quotation for `true`, or the second for `false`.

```sh
firth check examples/mvp/choose-increment.firth
firth run examples/mvp/choose-increment.firth --entry main --stack '[41, true]'
firth run examples/mvp/choose-increment.firth --entry main --stack '[41, false]'
```

These runs print `[42]` and `[41]`. JSON stack values are written
bottom to top. Booleans must be JSON `true` and `false`, not strings: a JSON
string is a `Text`. `null` is `unit`, the one value of `Unit`. `run` checks the supplied values against the selected word's declared input
types before executing.

A word can take a quotation. Its stack effect says what the quotation takes
and leaves, here `f:[ x:Int -- y:Int ]`:

```text
: map-int (forall ρ; ρ xs:Seq Int f:[ x:Int -- y:Int ] -- ρ ys:Seq Int) ... ;
: squares (forall ρ; ρ xs:Seq Int -- ρ ys:Seq Int) [ dup prim * ] map-int ;
```

A word can also be written once for many types, with type variables after the
row in `forall`:

```text
: exchange (forall ρ A B; ρ a:A b:B -- ρ b:B a:A) swap ;
```

A call reads the types from the stack. `firth check` checks such a word
once, for whatever type a caller may choose, even when no other word calls it,
and compiles it for the types used.
`--entry` cannot name it, since only a call says what its types are.
`examples/programs/generic.firth` uses `map`, `fold` and `filter` from
`generic-seqs.firth` this way:

```sh
firth run examples/programs/generic.firth --entry over-limit --stack '[[5, 1, 9], 4]'
```

That prints `[[true, false, true]]`.

`examples/programs/callbacks.firth` has `map-int`, `each` and `fold` in full,
and `examples/programs/README.md` describes them.

The entry is explicit. It can precede a helper, follow it, or itself be a
helper. A final unused definition does not become the entry by accident.

```sh
firth run examples/mvp/choose-increment.firth --entry increment --stack '[9]'
```

That returns `[10]`. A qualified entry uses its full source name, such as
`arithmetic.increment`, not the compiler's mangled target identifier.

## More executable examples

| File | Entry and input stack | Expected output stack |
| --- | --- | --- |
| `examples/mvp/double.firth` | `main`, `[21]` | `[42]` |
| `examples/mvp/double.firth` | `main`, `[true, 21]` | `[true, 42]` |
| `examples/mvp/qualified-call.firth` | `main`, `[41]` | `[42]` |
| `examples/mvp/locals-add.firth` | `main`, `[20, 22]` | `[42]` |
| `examples/mvp/quoted-value.firth` | `main`, `[]` | `[42]` |

The doubling example uses `dup prim +`. The qualified-call example defines
a word inside `vocab arithmetic { ... }`. The locals example uses
`locals { a b } { a b prim + }`, which elaborates to stack operations rather
than a runtime environment. See the frozen
[agent language guide](firth-agent-guide.md) for the wider grammar and
ownership model; the support table below takes precedence for this runner.

## Saved regression tests

Keep a program's cases in a case file beside it, written by hand, and run
them with `firth test`:

```sh
firth test examples/mvp/choose-increment.cases.json
```

`firth test prog.firth` reads `prog.cases.json` beside it. A case file is
JSON in the format `firth.cases.v1`:

```json
{
  "schema": "firth.cases.v1",
  "source": "choose-increment.firth",
  "cases": [
    {"name": "increment when true", "entry": "main", "stack": [41, true], "expect": [42]},
    {"name": "keep value when false", "entry": "main", "stack": [41, false], "expect": [41]},
    {"name": "call helper directly", "entry": "increment", "stack": [9], "expect": [10]}
  ]
}
```

The file's members are `schema` (required), `cases` (required, at least
one), `source` (the source every case uses unless it names its own), `root`
(the source root imports resolve under; default: the case file's directory)
and `comment`. Paths are relative to the case file, never absolute.

Each case has `entry`, `stack` (the starting stack, bottom to top), an
optional `name`, `source` and `fuel` (default 100,000, at most
1,000,000,000), and exactly one expected outcome. A case without a `name` is named by its
source path, entry and printed stack (or `world`), at most 256 characters of
each, with its index added when that name is already
taken, by another case's `name` or by an earlier unnamed case; a `name`
given twice in one file makes the file malformed. Names,
entries, sources and expected codes are non-empty strings with no control
characters or line separators, and a generated name and every value printed
in a result line write U+007F to U+009F, U+2028 and U+2029 as `\u`
escapes, so neither can forge a result line.

| Member | The case passes when |
| --- | --- |
| `expect` | every executor finishes with this stack, bottom to top. Values are compared with their types, so `true` never matches `1`. |
| `expect_trap` | every executor stops with this fault, such as `"primitive-fault"`. Fuel exhaustion is never an expected outcome. |
| `expect_error` | the checker or the compiler refuses the program, and one of its diagnostics has exactly this code, such as `"firth.type.branch-mismatch"`. |

Unknown or duplicate members, a case with no expected outcome or with two, a
number with a fraction or an exponent (`1.0`, `1e3`), a stack or expected
stack that is not booleans, signed 64-bit integers, strings, `{"bytes":
[...]}` (a `Text`), `null` (the value of `Unit`) or arrays of values of one
type (arrays among them, nested at most 33 deep), a string with a lone surrogate
escape (it names no bytes), and a case file over 1 MiB make the case file
malformed: `firth test` exits 64 and runs nothing. A case that is well formed but does not fit its program (an
unknown entry, a stack of the wrong type for the entry) is a failed case,
exit 66.
A case for a program, which has a `world` in place of a `stack`, is described
under "Programs with input and output" below.
`examples/programs/cases.json` is a case file for every example program
there. The earlier `firth.tests.v1` suites (with `expected_stack`) are read
too.

Every case that compiles runs on four executors: the VM's production executor,
which `firth run` uses, the Lean reference interpreter, the VM's conformance
executor and the Lean model of the target semantics. They must agree on the
status, the fault, the final stack, the kernel cost and, for a program,
everything it left. The last two stop at 256 calls inside one another (tail calls do not
count) and at 1,000,000 steps. A case that they stopped at such a limit is
decided by the first two; its `ok` line ends with `(reference and production
executor agree; conformance executor and target semantics stopped at their
limit of 256 frames)`, and the summary counts such cases. `--trace` also
compares the charge and the stack at each step, between the reference
interpreter and the conformance executor only: the production executor and the
target semantics keep no trace. If any of those stacks holds a quotation, only
the charges are compared, and the case's line says
`unsupported-quotation-values`. A case that passed a limit fails with
`--trace`. `firth test` prints one line
per case and a summary, and reports three kinds of failure apart:

- `FAIL`: the executors agree, but not with the case (a wrong stack, fault or
  refusal code), or the case itself is invalid, or the fuel ran out, which is
  inconclusive. The executors count fuel differently, so the fuel has run
  out, and nothing can be concluded, in two cases. Every executor ran out, a
  budget that ends just before a faulting step included. Or only the reference interpreter ran out,
  having spent the whole budget and charged no more than the VM's whole run
  (its kernel cost), while the VM, which agrees with the target model,
  did not: the reference also spends fuel on administrative
  steps the VM does not count, so factorial of 5 needs 75 steps on the VM
  and 80 on the reference. The message says to raise `fuel`. Any other case where only some
  executors ran out is a `DIFF`.
- `DIFF`: the executors disagree. Each one's result is printed.
- `ERROR`: a tool failure, such as a VM that failed to run, or a run the
  comparison cannot judge: a quotation on a final stack, or, with `--trace`, a
  fault after the VM's trace reached its 4096-event limit.

A failure does not skip later cases. A passing case does not prove a source
contract or establish compiler correctness.

## Programs with input and output

A program is a word that takes the `World` and gives it back: its type is
`( World^linear -- World^linear )`, or `( World^linear -- World^linear Int )`
to return an exit status from 0 to 63. This one is
`examples/io/line-count.firth` without its comments:

```firth
import "std:decimal.firth";

: main
  (w:World^linear -- w:World^linear)
  0 count-lines decimal.show "\n" prim text.concat prim io.write-out;

: count-lines
  (forall ρ; ρ w:World^linear seen:Int -- ρ w:World^linear lines:Int)
  locals { seen }
  { prim io.read-line
    [ drop seen 1 prim + count-lines ]
    [ drop seen ] if };
```

The `World` stays on the stack, below the values each primitive takes and
returns, and is never named (`docs/firth-agent-guide.md` section 8.3 lists the
eight `prim io.*` primitives). Naming it and using it inside a quotation run
by `call` or `dip`, or an explicit `quote`, would also leave the program
outside the compiler theorem (`todo.compiler-linear-captures`); a branch
written at its `if` captures nothing and is covered, unless it quotes the
`World` itself. Run the program like any other command:

```sh
echo hello | firth run examples/io/wc.firth
firth run examples/io/copy.firth -- from.txt to.txt
```

`firth run` runs `main` unless `--entry` names another program, passes what
follows `--` as the arguments, and exits with the program's status. The
program has this command's own standard input, output and error. There is no
time limit, and no step limit unless `--fuel` gives one. If `firth` is killed,
the program is killed with it. It has no `--stack`.
The program gets the exact bytes of each argument, UTF-8 or not. On a system
without `/proc/self/cmdline` (Linux has it), `firth` cannot see the bytes of an
argument that is not UTF-8, and refuses it, or one that holds U+FFFD, with
status 64. Descriptors 3 to 6 are the command's own, so one you open there does
not reach the program.
When the program stops with a fault, what it wrote stays written, and one line
on standard error names the fault and the compiled word and instruction where
it happened, for example `firth: primitive-fault at main@4`. A write to a
closed standard output is not a fault: the program stops with status 141 and no
such line.

`firth build` checks and compiles a program once and writes it to one file, and
`firth run` runs that file without the source:

```sh
firth build examples/io/wc.firth -o wc.image
echo hello | firth run wc.image
```

It starts faster than the source, since nothing is checked or compiled again.
Without `-o` the file is `<name>.image` beside `<name>.firth`, and `--entry`
names a program other than `main`. A build never replaces a file that is not a
built program. The file runs only on a `firth-vm` with the same image format and
primitives; another one refuses it (65), and it must be built again from its
source. Its code is not checked against source when it runs, so run one only if
you trust who made it. It holds the paths, from the source root, of files with
words they do not export, so do not share one built with a `--root` above the
project.

A case gives a program its input and states everything it must leave:

```json
{
  "schema": "firth.cases.v1",
  "source": "copy.firth",
  "cases": [
    {"name": "copies the bytes",
     "world": {"args": ["a", "b"], "files": [{"name": "a", "contents": "x\n"}]},
     "expect_world": {"files": [{"name": "a", "contents": "x\n"},
                                {"name": "b", "contents": "x\n"}]}}
  ]
}
```

`world` has `stdin`, `args` and `files`, each empty when left out. `files` is
an array in bytewise order of the names. A file has `contents`, or
`"unreadable": true`, and `"writable": false` when it cannot be written. Any
of these texts is a string, or `{"bytes": [...]}` when it is not UTF-8.
`entry` is `main` when left out. No real file or stream is touched.

A long text is kept in a file beside the case file: `"stdin": {"file":
"big.txt"}`. That works for `stdin`, the `contents` of a file, and `stdout`,
`stderr` and `stdin_rest` below. The path is relative to the case file. The file
is read when the case runs; one that is missing or not a regular file is a tool
failure (69).

The size of a world is limited by the memory of the machine and not by a number.
`firth test` takes up to 130 bytes of memory for each byte of a file a case
names, each time it names it, and up to 200 if the file is not UTF-8. A case
that may need more than is free is a tool failure that says how much, and nothing of
it is run. This is an estimate from the costliest contents measured (control
characters), so a case can be refused that would have fitted: text takes about half. Measured at f674cfa on a container with 4 cores, which other builds
kept busy (load average 7 to 13, 23 December 2026):

| Case | Time | Memory |
| --- | --- | --- |
| counts the lines of 16 MiB of text (2,181,227 steps) | 13 s | 1.9 GB |
| copies a file of 16 MiB of text | 30 s | 3.6 GB |
| copies a file of 8 MiB of random bytes | 87 s | 3.9 GB |
| recurses 1,100,000 levels deep (12,100,013 steps) | 8 s | 0.14 GB |

The time grows with the size of the world. A program that works on one long text
by its positions takes far longer, since the reference walks to a position from
the start of the text (`todo.reference-text-cost`).

`expect_world` has `stdout`, `stderr`, `status`, `files` and `stdin_rest`, the
input the program did not read. A member left out is what a program that does
nothing leaves: no output, status 0, the files as they were, and all of the
input unread. So a program that reads its input needs a `stdin_rest`, usually
`""`. `expect_trap` may stand alone or with an `expect_world` (without a
`status`) for what was written before the fault. Without one, what the program
wrote before the fault is not checked, and the case's `ok` line shows it.
`expect_error` stands alone.
The executors must agree on the state they leave, byte for byte, as well
as on the stack, the fault and the cost.

## Errors and finite execution

`firth` exits with one of these statuses. Do not interpret a missing result
as success.

| Status | Meaning |
| --- | --- |
| 0 | accepted; the run finished; every case passed |
| 1 to 63 | `run`: the status the program returned |
| 64 | usage: bad arguments, an unknown entry word, an entry that takes the `World` but is not a program, a starting stack of the wrong form or type, or a malformed case file (nothing runs) |
| 65 | the checker or the compiler refused the program |
| 66 | `test`: a case failed, including an invalid case (an unknown entry or a stack of the wrong type for it) and fuel that ran out |
| 67 | `test`: the executors disagreed on a case |
| 69 | tool failure: a file or case file could not be read, a program imports from a standard library that is not there, the VM is missing or failed (its message is shown after `firth-vm:`), the memory of the machine did not suffice for the VM, its answer or a case, no temporary directory could be made, an executor's answer was malformed, a run the comparison cannot judge, or an internal error |
| 70 | `run`: the program trapped, reached a limit (the memory it may take, the `--fuel` step limit, or, where nothing says how much is free, the VM's frame or stack budget) or returned a status outside 0 to 63 |
| 74 | `run`: a host error: standard input, output or error failed under a program |
| 141 | a write to standard output failed because it was closed, for example when the output is piped into `head`; a command that writes nothing there, such as a `run` that traps, keeps its own status |

For `test`, when several apply, the highest of 69, 67 and 66 is returned. A
failure to write to standard error is ignored, and the command's own status
stands. When signal n kills the VM under a program, the status is 128+n.

```sh
# Wrong input type: this must fail (status 64), not coerce true to 1.
firth run examples/mvp/double.firth --entry main --stack '[true]'

# Unknown entry: this must fail (status 64), not fall back to another word.
firth run examples/mvp/double.firth --entry missing --stack '[21]'
```

`run` runs the VM only. For a word that is not a program, it prints the final stack on stdout, and a refusal,
a trap or an error on stderr. It checks the VM's answer before using it: a
`stack` on every answer, holding portable values (on a trap, a quotation is
shown as `"<quotation>"`), and `trap` null on success and a fault name on a
trap. Anything else is a tool failure. A program's VM runs instead on `firth`'s own
streams and in its process group, with no time limit, and is killed if `firth`
is; starting it also takes `mkfifo`. For any other word the VM runs in its own
process group, reading its request from a file and writing its answer and
errors to files in a fresh directory under `$TMPDIR` (else `$TMP`, `$TEMP`
or `/tmp`), so a process it leaves behind cannot hold up `firth` by keeping
a pipe open. So `run` and `test` need `/bin/sh`, `mktemp` and a writable
temporary directory. That group, with every process the VM started that stays in
it, is killed when the VM exits, or once its
answer or error output is larger than the memory of the machine allows, and `firth` goes on once the group is
killed and its leader reaped. If `firth` itself is interrupted while the VM
runs, the group is killed and the directory removed (interrupted just
before or after, the directory may be left behind). An output file that is
not a regular file, such as a pipe put in its place, is a tool failure. A
process that left the group (by `setsid`) is not killed, and a pipe it
swaps in after that check is beyond what `firth` guards against.

`run` uses the VM's production executor, which records no trace, so its answer
does not grow with the number of steps; it still holds the final stack,
which can be large (summing a 2,000-element sequence, 34,013 steps, gives an
answer of 552 bytes). `--fuel` is its step limit: an integer (digits only)
from 0 to 2^53. Without it `run` has no step limit, and it has no time limit, for
a program and for a word on a stack alike. An endless loop that needs no more and
more memory runs until you interrupt it: Ctrl-C ends `firth` and its VM. What the
program wrote and the VM had not yet handed over, up to 64 KiB, is then lost. A run
that `--fuel` stops writes it out, so give `--fuel` to a run that nobody watches.

The other limit of a run is memory: 7/8 of what is free when it starts (on
Linux: what `/proc/meminfo` and the control groups leave, with the files that the
kernel caches counted as free), or the number of MiB that `--memory` gives, at least 32,
or what `ulimit -v` or `ulimit -d` allows if that is less. So an endless recursion ends
with status 70 and a message about its memory limit, before the machine runs out, and
not at a fixed number of calls. This holds
for one run at a time: several at once can together need more than there is, so give
each `--fuel` or a `--memory` of its own.
At the memory limit what a program wrote before stays written, and a file that it
wrote is whole.
`firth run --memory 1024 ...` gives a run 1,024 MiB, whatever is free. It is a limit on
the memory that the run really holds. The 7/8 are on Linux a limit on address space, as is
`ulimit -v`. A run can end at any of the three with half of it or more not in use, since
a stack or a text that grows is copied to a larger place first, and memory that lies
between values still in use cannot serve one large block. With a `--memory`
above what is free a run can use up the machine, and the system may then kill it or
another program. `firth` itself, though
not the VM, takes about 4.5 GiB of address space that it does not use, and `ulimit -d`
counts it too, so a lower `ulimit` leaves `firth` nothing.

On macOS a run's limit is 7/8 of the free memory or its `--memory` too; `ulimit -v` does
not help there. Two numbers are watched: what macOS charges the process for, and what the
VM has allocated. A run is stopped and reported before the larger one passes the limit by
more than about 5 %. One case is not covered: a program that drops many values and keeps a
few small ones among them can hold whole pages that neither number shows. In the worst
case measured, a process held 2.9 times the most that had been counted at any time before,
and more rounds would hold more.

A run that reaches a limit exits 70 and names it. On a stack, `firth` shows the
stack before the step that would have passed the limit, unless the limit was
memory. An answer larger than 1/100 of the free memory, or than 1/320 of what `firth`'s
own `ulimit` leaves, is a tool failure (69). Where the system says neither, as on macOS,
`firth` asks the VM what is free, and an answer may have at least 64 MiB, or 1/75 of it if
that is less. Where the VM does not say it either, it may have 64 MiB. A final stack that
needs more memory to print than the run had is a tool failure too, except on macOS or
under `--memory`, where what the printing takes is not counted. `test` uses it too, with the three other executors ("Saved
regression tests"). Each case's `fuel` (0 to 1,000,000,000, default 100,000) is
its step budget; the conformance executor and the target semantics get at most
1,000,000 of it. `test` sets no limit of frames or stack values on the production
executor and no time limit, since the fuel bounds every run, and it reads answers
of 64 MiB and 12 bytes for each byte of the files the case names, which holds every
world that such a case can expect, or more where much memory is free. A fault is
compared with the stack it left, so a program that holds many copies of a large text
when it faults can pass that limit, which is a tool failure. Memory is what
`/proc/meminfo` gives as available, without swap, and what control groups, `ulimit -v`
and `ulimit -d` leave; macOS is not seen, and there the system may kill `firth`.
The reference interpreter runs in
`firth` itself and holds about 24 bytes for each byte of a text, so a program that
builds texts larger than its input can still use up the memory during its run,
and the system then kills `firth`. With `--trace` an answer holds up to 4096 trace
events, each with the whole stack and the frames, so it grows with the
steps times the size of the stack: for the same 2,000-element sum it is
49,435,113 bytes, and for `tri` in `src/agent/cli-fixtures/limits.firth` on
`[255]`, which holds a frame for each level, it is over the 64 MiB limit, a tool
failure (69). In both, the VM refuses a body over
4096 instructions and more than 4096 words, and a starting stack holds at
most 4096 values: `firth` refuses a longer `--stack` (64), and a case file
with a longer case `stack` is malformed (64). In `test --trace`, each of the two executors that keep a trace records
only the first 4096 trace events; later steps still run and are charged, the
final stack and kernel cost are compared in full, and the trace comparison is
then reported as `agreed-prefix` rather than `agreed`. Recursive
definitions are permitted, but exhausting the bound does not prove divergence
and is never accepted as a successful run. A call in last position (a word
call, `call` or `if` as the final instruction of a word or quotation body) is a
tail call: it reuses the current frame, so loops written as tail recursion run
until fuel rather than hitting a depth limit. Other recursion, one frame per
level, runs as deep as the memory allows, and under `test` the fuel: `tri` in
`src/agent/cli-fixtures/limits.firth` gives `[45150]` on `[300]`. Quotations that own linear
captures keep their own frame. See `examples/programs/` for loops, factorial,
Fibonacci and an allocator that run on both hosts. The VM and
reference interpreter report cost differently: VM word entry and capture
restoration carry administrative target charges, so reference cost is compared
with `kernel_cost`, not the larger `vm_cost`. Capture restoration still consumes
VM fuel; a zero kernel charge does not make a VM instruction free to execute.

Integers are signed: `-3` is a literal and `3 5 prim -` is `-2`. `prim +`,
`prim -` and `prim *` must stay within the signed 64-bit range
(`-9223372036854775808..9223372036854775807`); a result outside it traps with
`primitive-fault` on both hosts instead of wrapping, so `9223372036854775807 1
prim +` traps. `prim <`, `prim <=`, `prim >`, `prim >=` and
`prim =` take two integers and push a Boolean for `if`: `a b prim <=` is
whether `a` is at most `b`, so `3 3 prim <=` is `true` and `3 3 prim <` is
`false`. `prim and`, `prim or` and `prim not` combine Booleans.
`prim div` and `prim mod` are Euclidean: `a b prim div` is the quotient `q`
and `a b prim mod` the remainder `r` with `a = b*q + r` and `0 <= r < |b|`, so
`-7 2 prim div` is `-4` and `-7 2 prim mod` is `1`. A zero divisor traps with
`primitive-fault` on both hosts, and so does `-9223372036854775808 -1 prim
div`, which overflows like `prim *`.

The comparison in `firth test` validates every returned scalar before comparing stacks.
It rejects malformed values, Boolean/integer payload coercions, and unsupported
quotation results. Quotations may still be created and consumed inside a
program, as in the conditional example above. This is not full quotation or
execution-trace equivalence.

## Supported execution profile

| Feature | Current portable runner | Checked by |
| --- | --- | --- |
| External inputs and final results | Signed 64-bit integers, Booleans, a sequence of any data as a JSON array (`[1, 2]` is a `Seq Int`, `[true]` a `Seq Bool`; `[]` takes its type from the word's signature); a `Text` as a JSON string (its UTF-8 bytes), or as `{"bytes": [255, 0]}` for any bytes, which is required when they are not UTF-8. A `Text` result prints as a string when its bytes are UTF-8 and as `{"bytes": [...]}` otherwise. `firth run` and `firth test` also take a record as an object of its fields and a variant as `{"some": {"value": 7}}` or `{"none": {}}`; `firth_run.py` does not | `sequences.firth` cases, including `[[]]` for `sum` and `count`; `text.firth` cases (`slice`, `from-bytes` and `reverse` give `{"bytes": ...}` results); `test_firth_run.py` (`test_only_exact_portable_values_are_allowed_in_both_stacks`, `test_sequences_are_arrays_of_one_element_type`, `test_text_inputs_take_one_portable_form`, `test_text_results_print_as_strings_or_byte_lists`); `tests_text.rs` (`portable_text_is_a_string_when_utf8_and_a_byte_list_otherwise`); `test_mvp_agent_gate.py` (`test_input_values_distinguish_booleans_from_integers`, `test_input_integers_cover_the_signed_64_bit_range`) |
| Source type name for integers | `Int`, signed; literals may be negative (`-3`) | `signed.firth` and `division.firth` cases |
| Primitive operations | `prim +`, `prim -`, `prim *`, `prim div`, `prim mod` : `Int Int -- Int` (`div` and `mod` trap on a zero divisor); `prim <`, `prim <=`, `prim >`, `prim >=` : `Int Int -- Bool`; `prim =` : `T T -- Bool` for any type of data; `prim and`, `prim or` : `Bool Bool -- Bool`; `prim not` : `Bool -- Bool`; `prim seq.empty`, `.len`, `.at`, `.push`, `.set`, `.slice`, `.concat` on a sequence of any type, and `prim seq-int.empty`, `.len`, `.at`, `.push`, `.set` and the same for `seq-bool` (a length of 2^63 or more would trap, as an overflow does); `prim text.len`, `.at`, `.slice`, `.concat`, `.eq`, `.lt`, `.to-bytes`, `.from-bytes` (see `examples/programs/README.md`) | `division.firth`, `comparisons.firth`, `booleans.firth`, `sequences.firth`, `sort.firth` (`seq-int.set`) and `sieve.firth` (`seq-bool.empty`, `seq-bool.set`) cases, with `refused/bool-plus.firth`; `tail_calls.rs` (`a_zero_divisor_faults` for `div` and `mod`, `comparisons_order_every_pair_of_edge_integers`, `boolean_primitives_match_the_reference_definitions`); overflow cases in `check_language_examples.py`, and the overflow trap cases of `factorial.firth` (`fact` of 21), `signed.firth` and `division.firth`, whose stacks at the trap `FirthCliTest.lean` states by hand |
| Sequences | `Seq T` for any type of data `T`; literals of one type are written `{ 1 2 3 }`, `{ "a" "b" }` or `{ { 1 } { } }`, and any other sequence is built with `prim seq.push`; a negative or out-of-range `at` or `set` index traps with `primitive-fault` on both hosts | `sequence-literals.firth` cases (`colours`, `colour`, `board`, `vowels`), `refused/mixed-sequence.firth` and `refused/empty-sequence.firth`; `generic.firth` (`lengths`, `all-bytes`, `filled`), `orders.firth` and `sheet.firth` cases; `sequences.firth` trap cases (`element` and `third` for `Seq Int`, `flag` and `clear-flag` for `Seq Bool`), `signed.firth` trap cases, `sort.firth` `replace` trap cases; `tests_fixtures.rs` (`sequence_indexes_past_the_end_fault_at_every_magnitude`, `set_outside_the_sequence_faults_at_every_magnitude`) |
| Definitions | Explicit stack effects, multiple words, qualified vocabulary names, recursion with finite fuel | `factorial.firth` and `fib.firth` cases; `qualified-call.firth` in `check_language_examples.py`; `refused/if-branch-shape.firth`, `refused/reserved-type-name.firth`; the `fuel-exhausted` case in `check_language_examples.py` |
| Composition | Core stack operations, quotations, `call`, `if`, named locals (a block takes its values off the stack; a local may be used any number of times, inside `if` branches, inside quotations and inside nested blocks. A local can't be used after running a quotation whose stack effect is unknown there, such as `[ call ]`, or after `call` runs an input that leads to another row, `g:[ ρ -- ρ2 ]`; that is refused with `firth.elaboration.untracked-local`); matching checked effects are required | `locals.firth`, `quotations.firth` and `nested-loop.firth` cases; `refused/call-unknown-effect.firth`, `refused/dip-unknown-effect.firth`, `refused/call-leads-away.firth`, and `chosen-quotation.firth` for one that an `if` chooses; `check_locals_erasure.py --branches` |
| Quotations as inputs and outputs of words | Declared in the stack effect, `f:[ x:Int -- y:Int ]`, over the source types and the word's type variables. A body may run one with other values and locals on the stack. A `^linear` quotation input is used exactly once on every path and takes any quotation | `callbacks.firth` and `linear-locals.firth` cases; `refused/linear-one-branch.firth`; `refused/callback-arity.firth`, `refused/callback-stack-below.firth`, `refused/callback-linear-twice.firth`, `refused/callback-row-not-written.firth`; `FirthQuotationTest.lean`; `check_locals_erasure.py --callbacks` |
| Records and variants | `record R { f:T }`, `variant V { c:T d }`, with type parameters (`Option T`) and recursion; `R.pack`, `R.unpack`, `R.f`, `R.set-f`, `R.update-f` (with a quotation from the old value to the new), `V.c`, `V.is-c`, and `V match { c { x } [ ... ] d [ ... ] }` with an arm for every case. Exported with `export R;`. `firth run` and `firth test` read and print a value by field and case name (`{"f": 1}`, `{"c": {"value": 1}}`); `tools/loop/firth_run.py` refuses one. A field holds data, not a quotation or the `World` | `results.firth`, `orders.firth`, `sheet.firth`, `expression.firth`, `trees.firth` and `data-quotations.firth` cases, and those of `data.cases.json` by `firth test`, with `updates.firth` for `R.update-f`; `refused/update-type.firth`, `refused/update-clash.firth`, `refused/match-missing-case.firth`, `refused/unknown-field.firth`; `FirthDataTest.lean` |
| Words over any type | Type variables in the `forall`, `(forall ρ T U; ...)`, chosen at each call from the values given; one compiled word for each choice a program uses. A type variable stands for a type of data or for `World` | `generic.firth` cases, whose `map`, `fold` and `filter` come from `generic-seqs.firth`; the ten `refused/generic-*.firth`; `FirthGenericTest.lean` |
| Quotations as external inputs/results | Explicitly rejected; returned bodies and captures do not yet have a shared comparison format | `test_portable_observations.py` (`test_quotation_results_are_explicitly_unsupported`); a quotation-shaped input in `test_firth_run.py` |
| Unit | `Unit` has one value, written `unit`: `Result Unit Text` for a success with nothing to return, `Map Text Unit` for a set. `null` in JSON. No word, local, stack item, vocabulary, field or case of a variant may be called `unit` | `unit.firth` cases, and those of `data.cases.json` by `firth test`; `refused/unit-as-name.firth`, `refused/unit-match.firth` and `refused/unit-plus.firth` |
| Text and characters | `Text`, a sequence of bytes, written `"héllo"` (its UTF-8 bytes, six here; escapes `\\ \" \n \r \t`). `prim text.at` reads a byte, 0 to 255; `text.at` out of range, `text.slice` unless `0 <= start <= end <= length`, and `text.from-bytes` on an element outside 0 to 255 trap with `primitive-fault` on both hosts. `'a'` is the `Int` of its code point (97); only an ASCII character is one byte. Each text primitive costs one step, whatever the length | `text.firth` cases (each primitive, each fault, `count-spaces`, `reverse`), `text-literal.firth`, `char-literal.firth`, `refused/text-plus.firth`; `tests_text.rs`; the text section of `FirthLogicTest.lean` and the text examples in `TargetSemanticsExamples.lean` |
| Input and output | Standard input, output and error, arguments and whole files, through the linear `World` and the `prim io.*` primitives (see "Programs with input and output"). No network, directories, clock or appending to a file | `examples/io/*.cases.json`; `refused/drop-world.firth`, `refused/dup-world.firth`; `firthCliTest`; `FirthWorldTest.lean`; `tests_host_real.rs` and `tests/exec.rs` for real files and streams |
| Source refinement annotations `{...}` | Rejected with `firth.refinement.unsupported-source` until source predicates and bodies are translated and checked, even when the annotation happens to be true | `check_trust_boundaries.py` (`firth.refinement.unsupported-source`); `FirthPipelineTest.lean` (code, span and word of the refusal) |
| Linear values | The `World`, and a quotation that captured it, which a word may take as a `^linear` input. The compiler theorem does not cover a run that captures the `World` (`todo.compiler-linear-captures`). Pushed linear quotation values in kernel input are not supported, and are rejected rather than erased | `greet.firth` and `underline.firth` cases in `examples/io/`; `check_compiler_admission.py` (linear kernel cases and a forged linear quotation push) |
| Multi-file programs | `import "path.firth";` first in a file, then `export name ...;` to offer words; paths are relative to the importing file and stay inside the source root, or start with `std:` for a file of the standard library; an importer sees the exported words of its direct imports only; a name a file does not export is private to it and clashes with no other file's, and two files exporting one name are refused; files load imports first, the root last, and cycles are refused | `FirthImportsTest.lean` (load order, a known-bad program for each import refusal, the loader's source-root refusals, the standard library's names and directory, private names, the compiler's binding of imported files); `examples/inventory/policy_change.py` (both clients import `allocator.firth`); `test_firth_run.py` (`test_a_suite_source_resolves_its_imports_under_the_given_root`); `test_mvp_agent_gate.py` (`test_rebuild_passes_imported_files_to_elaborate_and_compile`) |
| Core vocabulary | `stdlib/core.firth` exports its words (`export core.identity ...`); a program imports it with `import "std:core.firth";` and may then write `use core;`. It is not automatically imported. `core.min-int` and `core.max-int` leave the smaller and the larger of two integers | `core.min-int` and `core.max-int` cases in `cases.json`, with contracts proved in `src/proofs/Stdlib/Core.lean`; `FirthPipelineTest.lean` (elaborates `stdlib/core.firth` and checks each word's lowered body); `refused/core-not-imported.firth`; the `use` and `use as` cases in `FirthImportsTest.lean` import a vocabulary of the same shape, not `stdlib/core.firth` itself |
| Decimal text | `stdlib/decimal.firth`, imported with `import "std:decimal.firth";`: `decimal.show` writes an `Int`, and `decimal.parse` leaves a `Result` (`stdlib/result.firth`): the value, or whether the text is no number or a number no `Int` can hold | `stdlib/decimal.cases.json`; `firthCliTest` (a program outside the checkout imports it) |
| Standard library | `stdlib/`, by file: `option`, `result`, `sequence`, `text`, `bytes`, `checked` (arithmetic that does not trap) and `map`, each imported as `std:<name>.firth`, beside the two above. Section 2 of `docs/firth-agent-guide.md` gives every word and its effect. Tested; only `map.get` and `map.put`, for a map from `Text` to `Int` (`src/proofs/Stdlib/Map.lean`), `text.lines` and `text.words` (`src/proofs/Stdlib/Text.lean`), `decimal.show` and `decimal.parse` (`src/proofs/Stdlib/Decimal.lean`), and, for integers, `seq.sort` (`src/proofs/Stdlib/Sequence.lean`), `seq.fold`, `seq.map`, `seq.filter` and `seq.find` (`src/proofs/Stdlib/SequenceWords.lean`) with a quotation that uses only its arguments and calls no word of the importing program (`src/proofs/README.md` has the exact terms), have contracts proved | `stdlib/*.cases.json` and `examples/library/*.cases.json`, run by `firth test` in CI and by `check_vm_executor_agreement.py` |
| Package manager, editor language server | Future work | Not applicable: nothing is offered |

In the "Checked by" column, a `.firth` name, unless another check is named
with it, is a program whose cases are in `examples/programs/cases.json` and
are run on both hosts by `examples/programs/check_programs.py`; those under
`refused/` must be refused with the diagnostic code in their case's
`expect_error` field. The Python checks are in `tools/loop/`, the Lean tests
in `src/`, and the Rust tests in `src/runtime/vm/`. A row's checks cover what
the row promises or refuses; they are tests, not proofs.

## Source guarantees are not inferred from syntax

A word containing a refinement annotation is currently refused before erasure.
For example, `: main ( -- n:Int^many{n > 0} ) 0 ;` must not receive checked
artefacts. Returning `1` instead does not make source refinement checking
implemented: that annotated word is refused too. Write a plain typed word for
typed-only execution; do not remove a required contract merely to get a pass.
Empty source, including a vocabulary with no words, is a structured
`firth.elaboration.empty-program` failure.

Nothing in the toolchain checks a refinement today. See the
[roadmap](roadmap.md) for the source-refinement goal, which is open.

## What a successful run establishes

`firth run` checks the source, compiles the checked representation and runs
it on the VM. `firth test` also runs every case on the Lean target semantics
and the Lean reference interpreter, and compares terminal status, final stack
and kernel-comparable cost. `firth test --trace` compares the
traces of the VM's conformance executor and the reference interpreter event by
event too, up to 4096 events, after projecting both onto kernel-charged steps: the
projected lengths and per-step charges must match, and when no intermediate
stack holds a quotation every stack must be equal (`trace_comparison:
agreed`). A program whose intermediate stacks hold quotations is labelled
`unsupported-quotation-values` instead, which is neither a failure nor a
claim of agreement. It does **not** compare residual programs or frames
across hosts, establish arbitrary effect agreement, a universal
compiler-correctness theorem or the business intent of the application.
For a `world` case it also compares what the executors left: the output,
the files, the unread input and the arguments, byte for byte.

The low-level JSON adapters are internal pipeline boundaries. A string such
as `"checking_state":"checked"` is not an externally authenticated proof.
Use `firth` rather than constructing purported checked records by
hand. A successful `check` is not a security sandbox for untrusted host code.

For an agent, the working loop is: declare the stack effect, write a small
word, run `firth check`, run an explicit entry with representative inputs
with `firth run`, and inspect both the exit status and the output. Keep the
cases in a case file and run `firth test`. Never
replace an expected output just because the implementation produced another.

## Reproduce the checks

```sh
lake build
lake test
(cd src/runtime/vm && cargo fmt --check && \
  cargo clippy --locked --all-targets -- -D warnings && cargo test --locked)
lake build firth firthCliTest
(cd src/runtime/vm && cargo build --release --locked)
.lake/build/bin/firthCliTest
.lake/build/bin/firth test --trace examples/programs/cases.json
python3 tools/loop/test_mvp_agent_gate.py
python3 tools/loop/mvp_agent_gate.py
python3 tools/loop/check_language_examples.py
```

`firthCliTest` runs the `firth` command on fixtures and planted bugs and
compares its output with text written by hand. It runs on Linux and macOS and needs
Python 3. What it cannot test on a system it says in a line that starts with `skip`. `firth test --trace
examples/programs/cases.json` runs every example case on the four executors.
`check_language_examples.py` exercises the examples, both conditional paths,
word ordering, row preservation, external input failures, a type error, fuel
exhaustion and overflow, through `tools/loop/firth_run.py` (the Python
runner), not through `firth`, and runs saved suites covering expected results,
typed mismatches and failure continuation.
These fixtures test implementation behaviour; they are not presented as a
fresh independent-agent benchmark. The original four authored examples keep
their separate source and transcript provenance in the MVP manifest.

## Troubleshooting

**`lake` or `cargo` not found:** install elan/rustup, then ensure their binary
directories are on PATH. Build from the repository root so the checked-in
toolchain pins apply.

**`firth: no firth-vm found`:** build the VM with
`(cd src/runtime/vm && cargo build --release --locked)`, or name a VM binary
with `--vm` or `FIRTH_VM`.

**A word checks but does not compile:** compare its primitives and value types
with the portable support table. Parsing or checking a wider design feature
does not imply the VM adapter implements it.

**Fuel exhausted or VM/reference mismatch:** retain the source, inputs, entry,
fuel and diagnostic. Treat the run as failed. Do not weaken comparison to make
the example pass.

## Compiler trust boundary

See [compiler admission](compiler-admission.md) for source binding, direct
kernel checking and the distinction between content hashes and proof.
