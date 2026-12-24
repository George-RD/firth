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

The second runs 103 cases on the four executors of `firth test` in about half a
minute. CI adds `--trace`, which also compares the reference interpreter with the
VM's conformance executor on what each of the first 4,096 steps costs, and takes
minutes. The cases were written from `SPEC.md` before the program was.

| File | Lines | What it holds |
| --- | --- | --- |
| `inventory.firth` | 156 | the program, from its arguments to the report |
| `reading.firth` | 196 | reads the two inputs, up to the first badly written line |
| `batch.firth` | 125 | allocates the stock of one product to its orders |
| `problem.firth` | 41 | what is wrong with the input, and which problem comes first |
| `batch.cases.json` | | 35 cases of `batch.allocate` alone |
| `problem.cases.json` | | three cases of which problem is reported when two products have one |
| `planted.cases.json` | | two cases with wrong expected results; CI checks that both fail |

Lists, maps, text and numbers come from the standard library.

`batch.allocate` is the calculation of `specs/inventory-allocation.md` with order
IDs as `Text`. Thirty of its cases are those of
`specs/inventory-allocation-cases.json` that reach the allocation word there,
with their frozen results. The others, and which order each refusal blames,
were worked out by hand.

## What is proved

**What the program prints is proved. Which error it reports is tested.** The proofs are
about the kernel code under the reference interpreter, and the compiled image under
the Lean model of the target, unless a run goes past 256 call frames or copies, discards or
quotes the `World`. There are three records in `src/proofs/records.json`. One is about the
whole program:

- For any arguments, files and standard input, each shorter than 2^63, a run that ends with
  status 0 has read all of standard input and has written the output that `SPEC.md` gives
  for them, and nothing to standard error: each `order` line has its own ID and product with
  its own quantity and reason (B15 in `dec.proofs-over-declared-types`). There is only one
  such output. A run that ends with another status has written nothing to standard output,
  and the input has no output. No file is changed.

Two are about `batch.allocate`, in `batch.firth` compiled by itself:

- For any stock, any quantities and IDs of any bytes, with as many IDs as
  quantities and fewer than 2^63 of them, the word leaves what `SPEC.md` says: a
  refusal that names the first error, or one grant for each order, in order, each
  decided on the stock that the earlier orders left.
- On ID strings, that is what `hostSpec` states, the contract of
  `examples/inventory/allocator.firth`. A repeated ID is refused exactly when the
  batch is in range and two of the strings are equal. No encoding is in between, and
  the old condition on the characters and length of an ID is gone.

Not proved: what a refused run writes to standard error, which status other than 0 it
has, and how much of standard input it has read. Nor that kernel code means what its source
says, or that the Rust VM runs an image as the Lean model does. All of these are tested.

The proved bound on the cost of the whole program is loose, and is there to say that every
run ends. That of `batch.allocate` is not. For `n` orders it is `88 + 108n + 37(n-1) +
14n(n-1)/2`, with 0 for `37(n-1)` when there are none. It is reached exactly at every
size in the table. `SPEC.md` asks for one no higher than `165 + 202n + 163n(n-1)/2`.
That was the proved bound of `allocate-batch`, the word in `allocator.firth`, on
the day the page was written. It is lower now, `89 + 101n + 130n(n-1)/2` (`dec.if-in-place`):
`batch.allocate` is above that bound by 6 for one order, and under it at every
other size in the table.

| Orders | `batch.allocate`, measured and proved | Bound in `SPEC.md` | `allocate-batch`, measured | Its bound now |
| --- | --- | --- | --- | --- |
| 0 | 88 | 165 | 89 | 89 |
| 1 | 196 | 367 | 165 | 190 |
| 2 | 355 | 732 | 294 or 363 | 421 |
| 3 | 528 | 1,260 | 504 or 711 | 782 |
| 10 | 2,131 | 9,520 | 3,514 or 6,619 | 6,949 |
| 64 | 37,555 | 341,701 | 117,319 or 256,423 | 268,633 |

Each figure is the highest kernel cost of six batches: stock for all, for part of
the first order and none, under each policy. `allocate-batch` has two, for IDs that
differ only in the first of their four encoded parts and for IDs that differ only
in the last. So the new word costs more for one order, something between the two
figures for two and three, and less for ten and for 64.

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
which is about 0.5 s of it. Measured on 23 December 2026 with `firth` and
`firth-vm` of `b834b3e`, whose `src/` and `stdlib/` equal those of this commit, on
4 cores of a 2.3 GHz Xeon that other work kept at a load of 8 to 10. The time on
the clock was up to 1.6 times the CPU time.

`firth run` does not report steps, and its step limit is too low to find them
for these inputs. `firth test` gives the kernel cost of smaller runs of the same
pattern: 1,284,910 for 300 orders, 2,588,311 for 600 and 5,219,229 for 1,200.
The run of 6,000 orders under `partial` costs 26,646,541, about 4,440 an order or
230 a byte; `firth test` took six minutes for it.

A large stock file costs more for each byte than orders do: 110,000 products
(1,100,000 bytes) and no orders took 11 to 12 s and 167 MB, at a load of 14.
Separate runs of the 1,200,000 bytes of orders at that load, not those of the
table, took 4.3 to 5.1 s and 40 MB.

**The time grows in proportion to the number of orders.** With 60,000 orders, the
parts took about, from two runs each of programs that stop after each part:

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
