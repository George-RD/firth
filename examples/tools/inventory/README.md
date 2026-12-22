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

The second runs 103 cases on the three executors and takes several minutes. They
were written from `SPEC.md` before the program was.

| File | Lines | What it holds |
| --- | --- | --- |
| `inventory.firth` | 156 | the program, from its arguments to the report |
| `reading.firth` | 196 | reads the two inputs, up to the first badly written line |
| `batch.firth` | 125 | allocates the stock of one product to its orders |
| `problem.firth` | 41 | what is wrong with the input, and which problem comes first |
| `batch.cases.json` | | 35 cases of `batch.allocate` alone |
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
is open. Its largest measured kernel cost is 65,550, for 64 valid orders; the
bound `SPEC.md` sets for the proof allows 341,701. That is a measurement of the
cases in `batch.cases.json`, not a bound.

## Measured times

The first two inputs are those of `SPEC.md`, "Sizes". The third follows the same
pattern with 5,000 products. Each output was compared with one written by a
separate script from the rule in `SPEC.md`, and was right.

| Orders | Products | Order bytes | Policy | CPU, s | Peak memory of the VM |
| --- | --- | --- | --- | --- | --- |
| 6,000 | 100 | 114,000 | `partial` | 4.8, 4.5 | 8 MB |
| 6,000 | 100 | 114,000 | `all-or-nothing` | 4.3, 5.0 | 8 MB |
| 60,000 | 1,000 | 1,200,000 | `partial` | 33 | 40 MB |
| 60,000 | 1,000 | 1,200,000 | `all-or-nothing` | 35 | not measured |
| 250,000 | 5,000 | 5,400,000 | `partial` | 144 | not measured |

CPU is the user time of `firth` and the VM, checking and compiling included.
Measured on 22 December 2026 with the build of `4ea6f21`, on 4 cores of a
2.8 GHz Xeon that other builds kept at a load of about 30. Waiting took four to
five times as long as the CPU time, and the CPU time itself varied by a quarter
between runs, so a quiet machine should do better. The number of steps was not
measured: `firth run` does not report it.

**The time grows in proportion to the input.** With 60,000 orders, one run each,
the parts took about:

| Part | CPU, s |
| --- | --- |
| splitting the orders into lines | 4.6 |
| splitting each line into fields | 8 |
| checking the fields, finding the product, grouping | 16 |
| allocating, with the search for repeated IDs | 4 |
| writing the report | 2 |

Replacing the name check by `true` saved 5 s of the third part, and the search
for the product, about 10 steps down the map, 4 s. No single word stands out:
the cost is that of the loops over bytes. An `if` branch that names a local
builds a quotation each time it is reached, so those loops build at least one
for every byte.

## What was awkward

- **Text from several parts.** Each part of a line of the report needs its own
  `prim text.concat`. `{ ... }` holds only integers and Booleans, so the parts
  cannot be written as a sequence for `text.join` either.
- **A loop that can stop early, with a place.** `seq.fold` cannot stop at the
  first bad line and does not say where it is, so `read.each-line` is a loop of
  its own.
- **Arguments in the order of the stack.** A quotation gets its value above
  what it names, hence `[ stock swap put-product ]`.
- **Leading zeros.** `decimal.parse` allows them and this format does not, so
  `read.whole-number` looks for one first.
