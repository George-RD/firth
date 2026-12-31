---
node: firth.toolchain.elaborator
status: open
created: 2026-12-23
---

# Calls pay for each live local that lies between them and what they take

Inside a `locals` block the live locals are on the stack. A call whose inputs
the body pushed lies above them and pays nothing. In three cases erasure moves
the locals out of the way, for that one call:

| The call | Extra steps for each live local |
| --- | --- |
| takes a value from below the locals, or takes nothing, with no argument above them | 2 (a quotation and `dip`) |
| takes a value from below them and an argument above them | 3 (`swap` or `roll` first) |
| is to a word whose effect has no row, or runs a quotation on the word's own row | 3, and for the second 1 for each result |

With 8 live locals, a call to a word with no row takes 24 steps
more than the same call with a row (44 against 20).

## Measured

On the production executor, with a copy of the VM that counts each
instruction, over every world case of each program (one case each of `csv` and
`inventory`, with an unreadable file, was left out). The standard output of every
run was the expected one. The elaborator was that of `c98bd22`. All but
`wc`, `calc` and `examples/programs` were on branches not yet merged, at the
commit given. Kernel cost was within 1% of the steps everywhere.

"Below" is what the first two rows of the table above cost, "own row" the
third. "Lifting saves" is option 1, worked out from the counts and not run.
All are lower bounds: a `roll` that could be the body's own is not counted, nor
is putting results back.

| Program | Steps | Below | Own row | Lifting saves |
| --- | --- | --- | --- | --- |
| `examples/io/wc.firth` | 5,299 | 427 (8.1%) | 0 | 307 (5.8%) |
| `calc` on main | 1,850,612 | 271,317 (14.7%) | 0 | 163,304 (8.8%) |
| `calc` on the new library (`f977ea0`) | 2,000,776 | 11,948 (0.6%) | 122,692 (6.1%) | 9,339 (0.5%) |
| `json` (`cf0d8f1`) | 497,267 | 15,933 (3.2%) | 20,664 (4.2%) | 10,402 (2.1%) |
| `csv` (`26d181c`) | 310,945 | 5,570 (1.8%) | 15,996 (5.1%) | 1,830 (0.6%) |
| `inventory` (`952f998`) | 2,136,081 | 26,007 (1.2%) | 185,920 (8.7%) | 21,439 (1.0%) |
| library cases (`b7211e5`) | 524,501 | 3,004 (0.6%) | 57,294 (10.9%) | 2,851 (0.5%) |
| `examples/programs/cases.json` | 83,342 | 140 (0.2%) | 1,412 (1.7%) | 85 (0.1%) |

The last row leaves out the seven programs that write `dip` themselves.

Most of "own row" in the tools (from 66% of it in `csv` to 99% in `json`) is one
line of the library's `text.place-where`, `t i prim text.at wanted call`: 10 of the 31 steps of each
turn of its loop move `t`, `i` and `wanted` out of the way of `wanted` and put
its result back.

Most of "below" is a word that leaves a value, often the `World`, under its
locals. Naming that value removes the cost today. With four locals and five calls of

```firth
: out (forall ρ; ρ w:Seq Int x:Int -- ρ w:Seq Int) prim seq-int.push;
```

`locals { a b c d } { a out b out c out d out a b prim + c prim + d prim + out }`
takes 69 steps. With the value named, `locals { w a b c d } { w a out b out ... }`
with the same five calls takes 22. The one word `skip` of
`calc` on main, with its `line` named, takes 112,744 steps (6.1%) off the 52
cases. The estimate above gives 80,824 for it.

A program can also be written without such a word. The sum of a sequence, on 31 December 2026
with the toolchain of `9c65acb` (the word `sum-from` is the loop of `seq.fold` with `prim +`
in the place of `f call`):

| | Steps an element | Time an element |
| --- | --- | --- |
| `xs 0 [ prim + ] seq.fold` | 30 | 0.46 µs |
| `xs 0 0 sum-from` | 17 | 0.19 µs |

Steps are from the least `--fuel` with which `firth run` ends at 100 and at 200 elements,
times from the median of three runs over 2,000,000 on a shared machine, each less what
`seq.range` takes. The erasure and the VM have changed since. No document says that a library
word that takes a quotation costs more than a loop. An author of one of about 20 larger
programs measured a factor of four on a program of their own and found no word about it.

## Options

The kernel and `Γ` stay as they are in all of them.

1. **Lift the values, not the locals.** Where a call takes `m` values and some
   lie below locals, bring the `m` to the top in order with `m` uses of `swap`
   or `roll`, and call. The results are then above the locals, so the next call
   finds them there. Use it when `m` is less than what moving the locals costs.
   A call that takes nothing (`prim seq.empty` under a local) then needs no
   move at all.
   - Kernel cost: `m` in place of 2 or 3 for each local, and nothing for the
     calls after it. No quotation is built. Locals that a branch drops may need
     a `swap` more once a value is above them, and branches that lift different
     values need a `roll` to agree. Neither is in the estimate.
   - Proofs: a new constructor of `ErasureRel` beside `raise` and `beneath`.
     The move is `parkProgram` once or twice, whose effect and cost
     `parkProgram_correct` proves already.
   - Pins: read from the exports, not built. `range` in
     `Programs/Sequences.lean` and `map` and `filter` in
     `Programs/GenericSeqs.lean` change. Of the words that `records.json` covers,
     only `seq.fold-from[Int,@Allocation]` has a `dip` made by erasure. Its three
     are for a call on the word's own row, which this option leaves as it is, so
     no recorded proof should change.
   - It does nothing for "own row": such a call needs the word's own stack next
     below its inputs, or, for a word with no row, nothing there.
2. **Fewer live locals.** Erasure already moves a local out at its last use, so
   only those used later are paid for. In the loops above all are. Nothing to
   gain in erasure.
3. **Move several locals with one `dip`.** `dip` sets one value aside. Packing `k`
   locals into one quotation takes `k` rolls, `k` `quote`, `k - 1` `compose`,
   a quotation, a `dip` and a `call`: `3k + 2` steps and `2k - 1` closures,
   against `2k` or `3k` steps and none. A `dip` that sets aside `k` values would be a new kernel atom.
4. **Specialise a word to a quotation literal it is given**, as is done for
   types, so that `wanted call` becomes the literal's body, which runs above the
   locals. It would remove "own row" where the argument is a literal. It makes
   a word for each literal, larger images, new names in exports and errors, and
   proofs of a library word would have to carry over to each copy. It needs a
   decision of its own.

   Measured on 23 December 2026 by hand, not with a compiler that does it. In
   copies of `csv` (9dec0ea) and `json` (cf0d8f1) each `[ test ] text.place-where`
   of the tool became a call of a word of its own beside it:

   ```firth
   : plain-end
     (forall ρ; ρ t:Text i:Int -- ρ i:Int)
     locals { t i }
     { i t prim text.len prim <
       [ t i prim text.at ends-plain?
         [ i ] [ t i 1 prim + plain-end ] if ]
       [ i ] if };
   ```

   The tests are `ends-plain?` (`reader.firth`) and `special?` (`writer.firth`)
   in `csv`, and `escape.needed?` (`printer.firth`), `special?` (`string.firth`),
   `bytes.space? prim not` (`parser.firth`) and `bytes.digit? prim not`
   (`number.firth`) in `json`. `text.byte-from` got the same loop with `b` as
   a third local. On the production executor of dfaaf37, with output of the same
   length:

   | Program | Machine instructions | Kernel steps |
   | --- | --- | --- |
   | `csv` | 1,399 M to 1,223 M (-12.6%) | 108.4 M to 95.7 M (-12%) |
   | `json` | 1,548 M to 1,294 M (-16.4%) | 125.1 M to 106.3 M (-15%) |

   The steps are for ten times the input of the instructions. `text.byte-from`
   alone, which is a change to the library and not to the compiler, saves 1.7%
   and 2.3% of the instructions. The copies are not in the repository. The
   commands, the inputs and the raw output are in the description of pull
   request #313, and neither tool is on main yet. The measurement shows what the
   loops cost, not what a compiler that specialises words would reach.
5. **Leave it, and name values in the programs.** No change to the compiler, and
   it works today. The cost then depends on a choice nothing tells the author of.

## Recommended

Option 1, together with `todo.if-locals-above-values`, which is the same move at
the start of a branch, and after the tools now being written have merged, so
that their proofs and pins move once. It is worth it because the cost of a call
stops depending on whether a value was named, more than for the total: on the
tools on the unmerged branches it saves 0.5% to 2.1%, and on `calc` as it is
on main 8.8%.

The larger part, "own row", stays. Only option 4 removes it with this kernel.
Decide on it apart, once there is a program whose time matters.

## Done when

- The two forms of the example above cost the same to within the lifts, and no
  program in the table takes more steps than before.
- Cases in `FirthErasureTest.lean` hold that for a call with an argument above the
  locals, one without, one that takes nothing, and a linear value, with the
  present form planted as a failure.
- A decision says what is done about "own row".
- `docs/firth-agent-guide.md` says what a word that takes a quotation costs beside a loop of
  one's own, measured again on that day's toolchain, unless the two cost the same by then.
