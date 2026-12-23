# inventory

Allocates stock to orders. It reads a stock file and a list of orders, and
prints what each order gets, why, and what stock is left. `SPEC.md` says
exactly what it does.

```sh
printf 'bolt 5\n' > stock.txt
printf 'A bolt 7\nB bolt 3\n' | firth run examples/tools/inventory/inventory.firth -- partial stock.txt
firth test examples/tools/inventory/inventory.cases.json
```

The first prints

    order A bolt 5 partial
    order B bolt 0 out-of-stock
    remaining bolt 0

The second runs 103 cases on the VM and the reference interpreter in about half
a minute; CI adds `--trace`, which runs them on the two other executors as well
and takes minutes. They were written from `SPEC.md` before the
program was.

| File | Lines | What it holds |
| --- | --- | --- |
| `inventory.firth` | 156 | the program, from its arguments to the report |
| `reading.firth` | 196 | reads the two inputs, up to the first badly written line |
| `batch.firth` | 125 | allocates the stock of one product to its orders |
| `problem.firth` | 41 | what is wrong with the input, and which problem comes first |
| `batch.cases.json` | | 35 cases of `batch.allocate` alone |
| `problem.cases.json` | | two cases of which problem is reported when two products have one |
| `planted.cases.json` | | two cases with wrong expected results; CI checks that both fail |

Lists, maps, text and numbers come from the standard library.

`batch.allocate` is the calculation of `specs/inventory-allocation.md` with order
IDs as `Text`. Thirty of its cases are those of
`specs/inventory-allocation-cases.json` that reach the allocation word there,
with their frozen results. The others, and which order each refusal blames,
were worked out by hand.

## What is proved

**Nothing in this directory is proved. It is tested.** The proofs in
`src/proofs/Inventory/` are about `examples/inventory/allocator.firth`, which
takes each ID as four integers. This program does not call it.
`src/proofs/records.json` has no record for any word here.

`SPEC.md`, "The v1 contract, kept", asks for those contracts to be carried over
to the word that takes ID strings. That word is `batch.allocate`, and the work
is open (`todo.inventory-tool-proof`).

For the proof `SPEC.md` sets a bound of `165 + 202n + 163n(n-1)/2` for `n` orders.
That was the proved bound of `allocate-batch`, the word in `allocator.firth`, on
the day the page was written. Every size measured is under it. `allocate-batch`
has become cheaper since, with a proved bound of `89 + 101n + 130n(n-1)/2`
(`dec.if-in-place`). Against that, `batch.allocate` costs 6 more for one order,
and less at every measured size from two on:

| Orders | Highest measured kernel cost | Bound in `SPEC.md` | Bound of `allocate-batch` today |
| --- | --- | --- | --- |
| 0 | 88 | 165 | 89 |
| 1 | 196 | 367 | 190 |
| 2 | 355 | 732 | 421 |
| 3 | 528 | 1,260 | 782 |
| 10 | 2,131 | 9,520 | 6,949 |
| 64 | 37,555 | 341,701 | 268,633 |

Each is the highest of six batches: stock for all, for part of the first order
and none, under each policy. The highest in `batch.cases.json` is 37,569, for 64
orders. **These costs are measured. No bound is proved for `batch.allocate`.**

## Measured times

The first two inputs are those of `SPEC.md`, "Sizes". The third follows the same
pattern with 5,000 products. Each output was compared with one written by a
separate script from the rule in `SPEC.md`, and was right.

| Orders | Products | Order bytes | Policy | CPU, s | Peak memory of the VM |
| --- | --- | --- | --- | --- | --- |
| 6,000 | 100 | 114,000 | `partial` | 1.1 to 1.2 | 8 MB |
| 6,000 | 100 | 114,000 | `all-or-nothing` | 1.0 to 1.1 | 8 MB |
| 60,000 | 1,000 | 1,200,000 | `partial` | 4.1 to 5.4 | 40 MB |
| 60,000 | 1,000 | 1,200,000 | `all-or-nothing` | 4.0 to 5.3 | 40 MB |
| 250,000 | 5,000 | 5,400,000 | `partial` | 20 | 155 MB |
| 250,000 | 5,000 | 5,400,000 | `all-or-nothing` | 19 | 156 MB |

CPU is the user time of `firth` and the VM, checking and compiling included,
which is about 0.5 s of it. Measured on 23 December 2026 with the compiler and VM of
`c17d523`, on 4 cores of a 2.3 GHz Xeon that other work kept at a load of 8 to
10. The time on the clock was up to 1.6 times the CPU time.

`firth run` does not report steps, and its step limit is too low to find them
for these inputs. `firth test` gives the kernel cost of smaller runs of the same
pattern: 1,284,910 for 300 orders, 2,588,311 for 600 and 5,219,229 for 1,200,
so about 4,350 for an order, or 230 for a byte of input.

**The time grows in proportion to the input.** With 60,000 orders, the parts took
about, from two runs each of programs that stop after each part:

| Part | CPU, s |
| --- | --- |
| checking and compiling, reading, splitting the orders into lines | 0.8 |
| splitting each line into fields | 1.0 |
| checking the fields, finding the product, grouping | 2.5 |
| allocating, with the search for repeated IDs | 0.7 |
| writing the report | 0.4 |

## What was awkward

- **Text from several parts.** Each part of a line of the report needs its own
  `prim text.concat`. A sequence literal holds only literals, so the parts, which
  are computed, cannot be written as one for `text.join`
  (`todo.standard-library` asks for a word that does this).
- **Arguments in the order of the stack.** A quotation gets its value above
  what it names, hence `[ stock swap put-product ]`.
- **Leading zeros.** `decimal.parse` allows them and this format does not, so
  `read.whole-number` looks for one first.
