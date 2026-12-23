# Firth

Firth is a small, experimental programming language in the Forth tradition: a
program is a list of short words, each of which takes values from a stack and
leaves values on it. It is made for code that AI models write and that has to
be checked by a machine and not only read by a person. Every word says what it
takes and leaves, the checker holds it to that, and a word can also carry a
machine-checked proof of what it does and what it costs.

## A first program

This one ([`word-count.firth`](examples/io/word-count.firth)) counts the words of
its input:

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

It reads from left to right. `:` starts a word and `;` ends it. The part in
parentheses is its stack effect: what it takes, `--`, what it leaves. `ρ` stands
for whatever lies lower on the stack, which the word leaves alone. Square
brackets hold code that another word runs, so `seq.each` runs
`line-for prim io.write-out` for each entry of the map. `prim` marks an
operation that is built in. The rest comes from the standard library, which is
written in Firth too ([`stdlib/`](stdlib/)).

## What is unusual about it

- **The effect of every word is checked.** A word that leaves one value too
  many, or a `Bool` where it promised an `Int`, is refused before it runs. The
  report gives the place, the reason and often a hint
  ([an example](docs/getting-started.md#first-program)).
- **Input and output show in the type.** `main` takes the `World` and gives it
  back. Only a word that has the `World` can read or write, and being `^linear`
  it can be neither copied nor dropped: the checker refuses
  [`dup-world.firth`](examples/programs/refused/dup-world.firth) and
  [`drop-world.firth`](examples/programs/refused/drop-world.firth).
- **An interpreter in Lean says what a program means.** `firth test` runs each
  case on that reference interpreter, on both executors of the Rust VM and on a
  Lean model of the VM's instructions. It compares their results with each other
  and with the one you wrote
  ([saved regression tests](docs/getting-started.md#saved-regression-tests)).
- **A word can carry a proof.** For
  [`sum-to`](examples/programs/sum-to.firth), a loop that adds the numbers from
  1 to `n`, [`SumTo.lean`](src/proofs/Programs/SumTo.lean) proves that for every
  `n` from 0 whose sum fits in 64 bits the result is that sum, at a kernel cost of
  at most `13n + 10` (a count of operations, not a time). A larger proof covers
  an [inventory allocator](examples/inventory/).
  [`records.json`](src/proofs/records.json) ties each proof to the exact code it
  is about. The proofs are optional, few so far, and about the reference
  interpreter; the Rust VM is tested, not proved
  ([what that leaves open](docs/status.md#verification-and-its-limits)).

## Install and run

Firth is built from source. You need Git, a C toolchain,
[elan](https://github.com/leanprover/elan#installation) for Lean and
[rustup](https://rustup.rs/) for Rust. The pinned versions of both are fetched
the first time.

```sh
git clone https://github.com/George-RD/firth.git
cd firth
lake build firth
(cd src/runtime/vm && cargo build --release --locked)
export PATH="$PWD/.lake/build/bin:$PATH"
```

The two builds took 1 minute 45 seconds together in
[CI on 23 December 2026](https://github.com/George-RD/firth/actions/runs/51431766764)
(Ubuntu 24.04, Lean already installed). The pinned Lean takes 2.6 GB on disk and
the pinned Rust 0.7 GB, measured on one Linux machine. Then, for example:

```console
$ firth run examples/programs/sum-to.firth --entry sum-to --stack '[100]'
[5050]
$ firth test examples/io/word-count.cases.json | tail -n 1
4 cases: 4 passed, 0 failed, 0 disagreed, 0 tool failures
```

`firth check` only checks a program. `firth build` puts one like `word-count` in a
single file, which `firth run` starts without the source.

## Example programs

| Program | What it does |
| --- | --- |
| [`examples/io/`](examples/io/) | short programs with input and output: `wc`, `copy`, `cat-list` and others |
| [`examples/tools/calc/`](examples/tools/calc/) | a calculator with variables; it reports each error by line and column |
| [`examples/tools/json/`](examples/tools/json/) | checks a JSON document, prints it compactly or indented, or prints one value from it |
| [`examples/tools/csv/`](examples/tools/csv/) | groups the rows of a CSV table and prints count, sum, minimum and maximum |
| [`examples/tools/inventory/`](examples/tools/inventory/) | allocates stock to orders and says why an order got less (tested, not proved) |
| [`examples/inventory/`](examples/inventory/) | the earlier allocator, whose result and cost bound are proved |
| [`examples/programs/`](examples/programs/README.md) | one small program for each feature, and in `refused/` programs the checker must refuse |

Each of the four tools has a `SPEC.md`, and cases that were written from it.

## Where to go next

- [Getting started](docs/getting-started.md): installation, syntax, tests,
  input and output, errors and limits.
- [Agent language guide](docs/firth-agent-guide.md): the language in detail, and
  the standard library, written for a model.
- [Status](docs/status.md): what works, what is proved, how well models write
  Firth, and the known gaps.

## State of it

**What works.** Everything shown above. Programs of several files, records,
variants with `match`, generic words, a small standard library, and input and
output through standard streams, arguments and whole files.

**What does not yet.** There is no network access, package manager, language
server or release to install. A condition on a value in a stack effect is refused,
not checked. Only Linux is tested. The [roadmap](docs/roadmap.md) has the status
of each goal; most are still open.

**Whether models write it well.** Not yet as well as Python. In the scored
trial of 11 October 2026 eight authors for each language, all Sonnet 5.5, wrote
the same six programs. At the first attempt 35 of 48 were right in Firth and 46
in Python; after one round of feedback, 44 and 48. DeepSeek v4.1 Flash got none
of 48 right in Firth and all 48 in Python. Haiku 5.5 got none of 12 and all of
30, but too few of its runs counted for a result. Firth has gained records, input
and output, and most of its standard library since then, and no scored trial has
measured that yet ([results](eval/s7/harder/runs/2026-10-11-scored/results.md)).

## Contributing

[AGENTS.md](AGENTS.md) has the rules for a change, the [roadmap](docs/roadmap.md)
the goals and the order of work, and [Repository](docs/repository.md) the layout
and the commands that check it. The licence is in [LICENSE](LICENSE).
