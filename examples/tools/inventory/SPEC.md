# inventory: allocate stock to orders

`inventory` reads a stock file and a list of orders, and prints what each order
gets and what stock is left. It is written in Firth from the first byte read
to the last byte written.

    firth run inventory.firth -- <policy> <stock-file>  < orders.txt

It keeps the frozen contract `specs/inventory-allocation.md` ("v1"). One product
and its orders are exactly one v1 batch; a run may hold many products. IDs are
strings from end to end, so the base-65 encoding is gone.

## Input

The policy is `partial` or `all-or-nothing`. The stock file has one product per
line, `PRODUCT AVAILABLE`. Standard input has one order per line, `ID PRODUCT
QUANTITY`. The order of the order lines is the priority.

- **Lines.** A line ends at a newline (byte 10). Bytes after the last newline are
  a line too. Lines are numbered from 1 in each input.
- **Fields.** Bytes 9, 13 and 32 are blanks. A field is a longest run of other
  bytes; a zero byte, a form feed and a byte above 127 are not blanks. So extra
  blanks and CRLF line ends are accepted. A line with no field is skipped, but
  it is counted in the numbering. There are no comments.
- **Name.** An order ID and a product are each 1 to 32 bytes from `A` to `Z`, `a`
  to `z`, `0` to `9`, `_` and `-`. Names are equal only when their bytes are, so
  `a` and `A` differ. `1` is a valid name.
- **Number.** An optional `-`, then `0` alone or a digit from 1 to 9 followed by
  any number of digits. So `007`, `+5`, `1.0`, `1e0`, `"5"`, `true` and `-` are
  not numbers. `-0` is a number and means 0. A number too large for 64 bits is
  still a number; it is out of range, not badly written.

An empty stock file, no orders, and a product with no orders are all valid.

## What it does, in order

1. If there are not exactly two arguments, write the usage line. Status 2.
2. If the policy is neither word, refuse it. Status 1.
3. Read the stock file. If the read fails for any reason (a missing file, one
   that may not be read, a name that is empty), say so. Status 3.
4. Read standard input to its end.
5. Check both inputs. On an error, report one error. Status 1.
6. Allocate, write the result, and end with status 0, even when orders went
   short.

Steps 1 to 3 leave standard input unread. Any status other than 0 comes with
nothing on standard output and exactly one message on standard error, as below.
Success writes nothing to standard error. No file is ever written. An empty
argument counts as an argument.

| Condition | Standard error, then a newline | Status |
| --- | --- | --- |
| step 1 | `usage: inventory <policy> <stock-file>` | 2 |
| step 2 | `inventory: invalid-input: policy must be partial or all-or-nothing` | 1 |
| step 3 | `inventory: cannot read NAME`, with the argument's bytes as given, even blanks, a newline or nothing | 3 |
| step 5 | `inventory: CODE: WHERE line N: WHAT` | 1 |

`WHERE` is `stock` or `orders` and `N` is the line number. Codes are checked in
the order of this table, and each code over the whole of both inputs before the
next: an `invalid-input` anywhere hides every `invalid-range`, and that hides
every `duplicate-id`. Within one code the first line in error is reported, all
stock lines coming before all order lines. When one line has several errors of
one code, the one higher in the table is reported.

| CODE | WHERE | WHAT | The line is in error when |
| --- | --- | --- | --- |
| `invalid-input` | `stock` | `expected 2 fields` | it has 1 field or more than 2 |
| | | `bad product name` | field 1 is not a name |
| | | `product repeats line M` | field 1 is the product of an earlier line, M |
| | | `bad number` | field 2 is not a number |
| | `orders` | `expected 3 fields` | it has 1 or 2 fields, or more than 3 |
| | | `bad order ID` | field 1 is not a name |
| | | `bad product name` | field 2 is not a name |
| | | `product not in stock file` | no stock line has field 2 as its product |
| | | `bad number` | field 3 is not a number |
| `invalid-range` | `stock` | `available must be 0 to 1000000` | the number is outside that range |
| | `orders` | `quantity must be 1 to 1000000` | the number is outside that range |
| | | `more than 64 orders for this product` | 64 or more earlier lines name this product |
| `duplicate-id` | `orders` | `order ID repeats line M` | an earlier line has the same ID and the same product; M is the first such line |

**Duplicate IDs, on the strings.** Two order lines are duplicates exactly when
their ID fields are the same bytes and their product fields are the same bytes.
For one product, with order IDs `ids` in line order, `duplicate-id` applies
exactly when there are `i < j` with `ids[i] = ids[j]`. The same ID for two
products is one order with two lines, and is valid.

## Allocation and output

Each product starts with its available stock. Take the order lines from first to
last. `left` is what remains of the order's product, and `want` is its quantity.
Under `partial` the order gets the smaller of `left` and `want`. Under
`all-or-nothing` it gets `want` if `want <= left`, and 0 otherwise; later orders
are still tried. Subtract what it got before the next order.

| The order got | Reason |
| --- | --- |
| all of `want` | `fulfilled` |
| more than 0 and less than `want` | `partial` |
| 0, and `left` was 0 | `out-of-stock` |
| 0, and `left` was more than 0 | `insufficient-stock` |

Standard output has one line per order in input order, then one line per product
in stock-file order. Fields are separated by one space, every line ends with a
newline, numbers are plain decimal, and there is no heading or blank line.

    order ID PRODUCT ALLOCATED REASON
    remaining PRODUCT LEFT

With `partial`, stock `bolt 5` and orders `A bolt 7` and `B bolt 3`:

    order A bolt 5 partial
    order B bolt 0 out-of-stock
    remaining bolt 0

## Sizes

The number of products and lines has no limit in this specification. The program
must complete both runs below under `firth run`. Time, steps and memory are
measured and reported, not promised.

The stock is products `p00` to `p99`, each `1000`. Order `k`, from 0 to 5999, is
`order-K pXX 30`, with `K` being `k` in five digits and `XX` being `k mod 100` in
two. That is 114,000 bytes. For `j = k div 100`, `partial` gives 30 `fulfilled`
when `j <= 32`, 10 `partial` when `j = 33` and 0 `out-of-stock` when `j >= 34`,
and 0 remains of every product. `all-or-nothing` gives 30 `fulfilled` when
`j <= 32` and 0 `insufficient-stock` otherwise, and 10 remains of every product.

The larger run has products `p000` to `p999` and orders 0 to 59999, with 1000 in
place of 100 and three digits in place of two. It is 1,200,000 bytes and has the
same results by `j`. These runs are not in `inventory.cases.json`: the
reference, which runs every case, is slow over long texts
(`todo.reference-text-cost`).

## The v1 contract, kept

Nothing in v1 is dropped or weakened. Each obligation reads over strings so:

| # | v1 obligation | Here |
| --- | --- | --- |
| 1 | `available` is 0 to 1,000,000; quantity is 1 to 1,000,000 | the same, per stock line and per order line |
| 2 | the policy is one of two strings | the same, as an argument compared by bytes |
| 3 | at most 64 requests in a batch | at most 64 orders for each product |
| 4 | an ID matches `[A-Za-z0-9_-]{1,32}` | the same, checked in Firth on the string |
| 5 | IDs are unique in the batch and compared byte for byte | equality of the two strings, per product, with no encoding between |
| 6 | request order is priority | order-line order |
| 7 | booleans, fractions, exponents and numeric strings are not integers | the number grammar; JSON's integer grammar unchanged |
| 8 | unknown or missing members, and repeated member names, are `invalid-input` | wrong field counts; an order whose product has no stock line; a repeated stock product |
| 9 | an integer beyond 64 bits is `invalid-range`, once shape and syntax pass | the same, now decided in Firth |
| 10 | precedence is `invalid-input`, `invalid-range`, `duplicate-id`; value and count bounds share a level; lines past the 64th are still checked for syntax | the same, over the whole run |
| 11 | invalid input gives only an error, never a partial allocation | standard output is empty, for every product |
| 12 | an empty batch is valid | a product with no orders keeps its stock |
| 13 | the calculation for each policy; a rejected order does not stop a later one | the same, per product |
| 14 | the reason table; no `insufficient-stock` under `partial` | the same words |
| 15 | stock and allocations are never negative; no order gets more than it asked for; left plus allocated is the initial stock | the same, per product |
| 16 | IDs and order are preserved, each with its own quantity and reason | each `order` line has its own ID and product, in input order |
| 17 | IDs are not numbered or checked for repeats outside Firth | the host passes bytes only |
| 18 | the calculation ends within a bound derived from the batch bound | the bound to be proved for the allocation word on `n` orders is no higher than `165 + 202n + 163n(n-1)/2`, the bound proved for the v1 allocation word before this tool |
| 19 | changing the policy is one change and keeps all the rest | one argument; the two importing clients in `examples/inventory/policy-change/` still differ by one token |

The Lean contracts must keep their strength. Today they are about the words that
take encoded IDs. The PR that adds the program has to carry them over, as
follows. The allocation word will take the stock, the policy, a sequence of ID
strings and a sequence of quantities. For every input with as many IDs as
quantities it must be proved to return what `hostSpec` in
`src/proofs/Inventory/Host.lean` states on ID strings, with every value in 64
bits. Its precondition must lose `ValidId`, which only the encoding needs, and
gain nothing. The properties in `Spec.lean`, the order and pairing of IDs with
results (`hostEncode_ok`) and the target theorem are to be restated for the new
words and recorded in `src/proofs/records.json`. The theorems about the encoding
(`encodeId_inj`, `hasRepeat_encodeIds`) are to be replaced by the direct
statement that code 2 means `HasDuplicate ids`.

The program may land before the proof (`dec.proofs-over-declared-types`, "The
order of the inventory proof"). Only that order changes: the record lists what
stays open until it is proved and recorded, as B1 to B15.

## The cases

`inventory.cases.json` was worked out by hand from this page before any program
existed. A case named `v1 NAME` is the case `NAME` of
`specs/inventory-allocation-cases.json`: its stock and requests are written as
lines for one product, `widget`, and its expected allocation, reasons, remainder
or error code are the frozen ones. Every v1 case with a text form is there. Only
the line format and the error detail are new. In `v1 syntax-before-duplicate`
and `v1 id-syntax-beyond-count` the ID `bad id` becomes two fields, so the
detail is the field count and the code is unchanged.

The v1 corpus itself stays as it is. Every v1 case that reaches the allocation
word today must still pass against that word, given the ID strings. The v1 cases
about JSON alone (`input-not-object`, `requests-not-array`,
`request-not-object`, `policy-not-string`, `id-not-string`, `unknown-member`,
`missing-policy`) have no text form, and nor has `empty-id`, since a field is
never empty; a wrong field count or argument count is their nearest reading. In
particular the ID `1` is a string here, so it is valid.
