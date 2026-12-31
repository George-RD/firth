# Firth

Firth is a small, experimental programming language in the Forth tradition: a program is
a list of short words, each of which takes values from a stack and leaves values on it.
It is made for code that AI models write. Such code should be checked by a machine, not
only read by a person. So every word says what it takes and leaves, the checker holds it
to that, and a word can also carry a machine-checked proof of what it does and what it
costs. Models do not yet write Firth as well as they write Python
([State of it](#state-of-it)).

## A first program

This one ([`word-count.firth`](examples/io/word-count.firth)) counts the words of its
input. Once Firth is [installed](#install-and-run), run it from the root of the
repository as shown below.

```firth
import "std:decimal.firth";
import "std:map.firth";
import "std:sequence.firth";
import "std:text.firth";

: main
  (w:World^linear -- w:World^linear)
  prim io.read-all text.lower text.words
  Map.empty [ 0 [ 1 prim + ] map.update ] seq.fold
  map.entries [ line-for prim io.write-out ] seq.each;

: line-for
  (forall ρ; ρ e:Entry Text Int -- ρ line:Text)
  locals { e }
  { e Entry.key ": " prim text.concat e Entry.value decimal.show prim text.concat
    "\n" prim text.concat };
```

```console
$ echo "the cat saw the dog and the dog saw the cat" | firth run examples/io/word-count.firth
and: 1
cat: 2
dog: 2
saw: 2
the: 4
```

`:` starts a word, `;` ends it, and its code runs from left to right. `prim` marks a
built-in operation. The part in parentheses is the stack effect: what the word takes,
`--`, what it leaves; `w`, `e` and `line` are only labels. `forall ρ;` and `ρ` say that
`line-for` leaves whatever is lower on the stack alone. In `main`:

1. The `World`, which input and output need, is on the stack at the start.
   `prim io.read-all` puts the input on top of it as one text, and `text.words` makes
   that a sequence of words.
2. `seq.fold` starts from an empty map and runs the code in the outer brackets for each
   word. `map.update` adds 1 to that word's count, which starts from `0`.
3. `map.entries` gives the pairs of word and count in order, and `seq.each` runs
   `line-for prim io.write-out` for each. `line-for` names its entry `e`, and
   `e Entry.key` is the word in it. Each write takes a line and the `World` below it,
   and puts the `World` back.

For a first change, write `"done\n" prim io.write-out` between `seq.each` and `;`: the
output then ends with the line `done`. Names such as `seq.fold` come from the standard
library, which is written in Firth ([`stdlib/`](stdlib/)). The agent guide
[lists all its words](docs/firth-agent-guide.md#2-lexical-rules-and-source-files) with
their stack effects. In a stack effect `Int` and `Int^many` mean the same.

## What is unusual about it

- **The effect of every word is checked.** A word that leaves one value too many, or a
  `Bool` where it promised an `Int`, is refused before it runs. The report gives the
  place, the reason and often a hint
  ([an example](docs/getting-started.md#first-program)).
- **Input and output show in the type.** `main` takes the `World` and gives it back.
  Only a word that has the `World` can read or write, and being `^linear` it can be
  neither copied nor dropped: the checker refuses
  [`dup-world.firth`](examples/programs/refused/dup-world.firth) and
  [`drop-world.firth`](examples/programs/refused/drop-world.firth).
- **A reference interpreter says what a program means.** It is written in Lean, a
  programming language and proof assistant. `firth test` runs each case on it and on the
  Rust VM, and compares the results with each other and with the one you wrote
  ([how](docs/getting-started.md#saved-regression-tests)).
- **A word can carry a proof.** [`sum-to`](examples/programs/sum-to.firth) adds the
  numbers from 1 to `n`. [`SumTo.lean`](src/proofs/Programs/SumTo.lean) proves that for
  every `n` from 0 whose sum fits in a signed 64-bit integer the result is that sum, at
  a kernel cost of at most `13n + 10` (a count of operations, not a time).
  [`records.json`](src/proofs/records.json) ties each proof to the exact code it is
  about. The proofs are optional, few so far, and about the reference interpreter; the
  Rust VM is tested, not proved
  ([what that leaves open](docs/status.md#verification-and-its-limits)).

## Install and run

Firth is built from source. You need Git, a C toolchain,
[elan](https://github.com/leanprover/elan#installation) for Lean and
[rustup](https://rustup.rs/) for Rust. The pinned versions of both are fetched the first
time. Python is needed only for the repository's own checks. `lake build` without
`firth` builds the proofs and tests as well.

```sh
git clone https://github.com/George-RD/firth.git
cd firth
lake build firth
(cd src/runtime/vm && cargo build --release --locked)
export PATH="$PWD/.lake/build/bin:$PATH"
```

The two builds took 1 minute 45 seconds together in
[CI on 23 December 2026](https://github.com/George-RD/firth/actions/runs/51431766764)
(Ubuntu 24.04, Lean already installed). The pinned Lean takes 2.6 GB on disk and the
pinned Rust 0.7 GB, measured on one Linux machine. Then, for example:

```console
$ firth run examples/programs/sum-to.firth --entry sum-to --stack '[100]'
[5050]
$ firth test examples/io/word-count.cases.json | tail -n 1
4 cases: 4 passed, 0 failed, 0 disagreed, 0 tool failures
```

`firth check` checks without running. `firth build examples/io/word-count.firth` writes
`word-count.image` beside the source, and `firth run` runs that file alone.

### Without Lean and Rust

There is no release to download yet. What a release would hold can be made: from a
checkout with the tools above and Python,

```sh
python3 tools/release/make_archive.py out
python3 tools/release/check_archive.py out/firth-*.tar.gz
```

writes `out/firth-linux-x86_64.tar.gz` (30 MB; on a Mac `firth-macos-arm64.tar.gz`) and
tries it. Unpacked anywhere, with its `bin` on the `PATH`, it has `firth`, the VM, the
standard library, examples and the two guides, and needs neither Lean, Rust nor Python.
On Linux it needs glibc 2.34 or newer (Ubuntu 22.04, Debian 12), or a newer one if it was
built on a newer system; its README has the version. The archive for macOS (arm64) has been
made and tried on GitHub's machine with macOS 15. Its commands are not signed by a
developer that Apple knows, so macOS refuses them after a download with a browser until
you allow them, as the archive's README describes. What is missing for a release is in
[`todo.release-archive`](meta/todos/todo.release-archive.md).

## Example programs

| Program | What it does |
| --- | --- |
| [`examples/io/`](examples/io/) | short programs with input and output: `wc`, `copy`, `cat-list` and others |
| [`examples/tools/calc/`](examples/tools/calc/) | a calculator with variables; it reports each error by line and column |
| [`examples/tools/json/`](examples/tools/json/) | checks a JSON document, prints it compactly or indented, or prints one value from it |
| [`examples/tools/csv/`](examples/tools/csv/) | groups the rows of a CSV table and prints count, sum, minimum and maximum |
| [`examples/tools/inventory/`](examples/tools/inventory/) | allocates stock to orders and says why an order got less (the output for each input is proved to be the one its page describes; the error messages and their statuses are tested) |
| [`examples/tools/count/`](examples/tools/count/) | counts the lines, words, characters and bytes of files, and finds the longest line |
| [`examples/inventory/`](examples/inventory/) | the earlier allocator, whose result and cost bound are proved |
| [`examples/programs/`](examples/programs/README.md) | one small program for each feature, and in `refused/` programs the checker must refuse |

Each tool under `examples/tools/` has a specification and test cases. Of the five, only
`inventory` has a proof.

## Where to go next

- [Getting started](docs/getting-started.md): syntax, tests, input and output, errors,
  limits.
- [Agent language guide](docs/firth-agent-guide.md): the whole language and library,
  written for a model.
- [Status](docs/status.md): what works, what is proved, the measurements, the known
  gaps.

## State of it

**What works.** Everything shown above, and programs of several files, records, variants
with `match`, generic words, a small standard library and input and output through
standard streams, arguments and whole files.

**What does not yet.** There is no network access, package manager, language server or
release to install. A condition on a value in a stack effect is refused, not checked.
Linux is tested in full, and macOS in part, by a job that blocks nothing. The
[roadmap](docs/roadmap.md) has the status of each goal; most are still open.

**Whether models write it well.** Not yet as well as Python. In the scored
[trial of 11 October 2026](eval/s7/harder/runs/2026-10-11-scored/results.md) eight
authors for each language, all Sonnet 5.5, wrote the same six programs. At the first
attempt 35 of 48 were right in Firth and 46 in Python; after one round of feedback, 44
and 48. DeepSeek v4.1 Flash got none of 48 right in Firth in either round; in Python it
got 43, then 48. Too few of Haiku 5.5's runs counted for a result (0 of 12, and 30 of
30). The goal is a materially higher pass rate in Firth than in Python, and no model has
shown one. Records, input and output, and most of the standard library came after that
trial, and no scored trial has measured them yet.

## Contributing

[AGENTS.md](AGENTS.md) has the rules for a change, the [roadmap](docs/roadmap.md) the
goals and the order of work, and [Repository](docs/repository.md) the layout and the
commands that check it. The licence is in [LICENSE](LICENSE).
