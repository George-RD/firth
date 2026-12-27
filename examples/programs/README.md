# Example programs

Small programs that use arithmetic, comparison, conditionals, tail-recursive
loops, sequences and text. `check_programs.py` runs every case in `cases.json` through the checker
and compiler, then on both the VM and the reference interpreter, and fails
unless both hosts agree and produce the expected stack.

```sh
python3 examples/programs/check_programs.py
python3 tools/loop/firth_run.py run examples/programs/factorial.firth --entry fact --stack '[5]'
```

## Primitives

Integers are signed 64-bit values; a literal may be negative (`-3`).

```
a b prim +    \ Int Int -- Int
a b prim -    \ Int Int -- Int   (3 5 prim - gives -2)
a b prim *    \ Int Int -- Int
a b prim div  \ Int Int -- Int   (Euclidean quotient: -7 2 prim div gives -4)
a b prim mod  \ Int Int -- Int   (Euclidean remainder, never negative: -7 2 prim mod gives 1)
a b prim <    \ Int Int -- Bool   (a less than b)
a b prim <=   \ Int Int -- Bool   (a at most b: 3 3 prim <= gives true)
a b prim >    \ Int Int -- Bool   (a greater than b)
a b prim >=   \ Int Int -- Bool   (a at least b)
a b prim =    \ T T -- Bool     (two values of any one type of data)
p q prim and  \ Bool Bool -- Bool
p q prim or   \ Bool Bool -- Bool
p prim not    \ Bool -- Bool
flag [ then-branch ] [ else-branch ] if
```

A result that does not fit a signed 64-bit integer traps with
`primitive-fault` on both hosts, the reference interpreter and the VM.

`<=` differs from `<`, and `>=` from `>`, only at equal values, so check
that case: `3 3 prim <=` and `3 3 prim >=` give `true`, `3 3 prim <` and
`3 3 prim >` give `false`. `comparisons.firth` checks that a sequence never
decreases, counts the elements in a range, finds the largest element and the
index of its first occurrence, and clamps a value.

`div` and `mod` satisfy `a = b*q + r` with `0 <= r < |b|`, as Lean's `Int./`
and `Int.%`. A zero divisor traps with `primitive-fault` on both hosts.
`division.firth` has a quotient-and-remainder word, a decimal digit sum and
Euclid's greatest common divisor.

## Loops

A loop is a word that calls itself as its last action, directly or as the last
action of an `if` branch. The VM runs such a call in the caller's frame, so the
loop is bounded by the step budget, not by call depth: a case's `fuel` (100,000
steps by default), and under `firth run` only a `--fuel` that you give. `sum-to` at 7000 takes about
91,000 kernel steps. Its trace comparison is `unsupported-quotation-values`
(every loop runs `if` on quotation branches), so it does not exercise the
`agreed-prefix` path, which the gate's unit tests cover.
A recursive call followed by more work still nests, one frame for each level.
`firth run` goes as deep as the memory allows, and `firth test` as deep as the
memory and a case's fuel allow; the conformance executor, which
`mvp_agent_gate.py` uses, traps past 256.

## Locals

`locals { a b } { ... }` names the top values. Inside the block a name can be
used any number of times, inside `if` branches, and inside quotations (the
value is captured when the quotation is built; the two quotation literals
written just before an `if` run where they are written and capture nothing).
`locals.firth` has factorial, Fibonacci and an allocation step written this way. A `locals` block nested
inside a quotation can use the outer block's names too.

A block takes its values off the stack: in `locals { a } { swap }` the
`swap` exchanges the two values below `a` (`swap-below`).

The last name takes the top value, so a block that opens a word's body lists
the inputs in the stack effect's order. Using the effect's names in another
order is refused with `firth.name.locals-order`, which says what each name
would have held.

A local can't be used after `call`, `dip` or `if` runs a quotation whose stack
effect isn't known at that point: one like `[ call ]`, which runs whatever
quotation it finds on the stack, an input `g:[ ρ -- ρ2 ]` that leads to
another row (`refused/call-leads-away.firth`; `g ap` works, with `ap` as
declared there), or one that a word returned and that itself takes a quotation.
Any other quotation the word takes as an input, or that a word
returned, has the effect its declared type says, and so has one that an `if`
chooses (`chosen-quotation.firth`). The checker can't tell where the local sits
afterwards, so it refuses the program with
`firth.elaboration.untracked-local` rather than guess. Quotations written
inline, like `[ 1 prim + ] call` or `[ 1 prim + ] [ ] compose call`, are fine
(`quotations.firth`). An `if` whose two branches leave different numbers of
values is a type error, reported as `firth.type.branch-mismatch` at that
`if`, however deeply it is nested and whatever follows it
(`refused/if-branch-shape.firth`). Where it can follow the word's body, the
report names each value by the source that pushed it (a local, a literal, an
input, or the result of an operation) and says either which operation in a
branch takes a value the branch did not push, or what each branch leaves. The
programs under `refused/` must be rejected.

## Words that take a quotation

`callbacks.firth` has `each`, `fold` and `map-int` over `Seq Int`, and words
that use them. A quotation type in a stack effect says what the quotation
takes and leaves:

```
: fold (forall ρ; ρ xs:Seq Int acc:Int f:[ acc:Int x:Int -- acc:Int ] -- ρ r:Int)
```

An input quotation runs on the caller's stack, below its own inputs. So
`0 xs [ prim + ] each` works: the quotation adds each element to the `0` that
lies below the inputs of `each`. It must leave the caller's stack with the
same types in the same places. One that leaves some of its inputs alone fits
too: `[ ]` fits `f:[ x:Int -- y:Int ]`. A quotation that adds or removes
another number of values, or takes or leaves other types, is refused where it
is given, with
`firth.type.callback-mismatch` (`refused/callback-arity.firth`) or
`firth.type.callback-changes-stack` (`refused/callback-stack-below.firth`).

A quotation that a word returns runs on any stack (`adder`), unless its type
names a row. One that runs a quotation the word was given has to name the
word's row (`then`; `refused/callback-row-not-written.firth`).

The body of such a word can run its quotation while other values and locals
are on the stack. They would lie between the quotation's inputs and the
caller's stack, so the elaborator moves them away and back. Beyond the call
itself, that takes

    4k + r kernel steps, and 3k + r kernel cost

for `k` values moved. `r` is the number of values the call leaves, or 0 when
only locals were moved: those need no moving back. For `dip`, `r` also counts
the value it puts back, and for a word that runs the quotation, the word's
results. `k` counts the
locals still to be used after the call and the values pushed before its
arguments. `src/elaborator/Firth/ErasureMoves.lean` proves this for the moves,
and `FirthQuotationTest.lean` checks the steps of whole words against counts
made by hand.
A call with nothing to move, like the recursive calls in `callbacks.firth`,
costs nothing extra and stays a tail call. With `k` above 0 the call is not
a tail call, and takes `k` more frames while it runs, so in a loop whose
quotation runs for long, keep few locals live. `compose` of a quotation the
word was given with one that takes or leaves another number of values costs a
few steps more in the same way, when the result runs. So does an `if` whose
branches reach to different depths when the shallower one runs such a
quotation, and a word given one that takes fewer values than it declares.
A quotation written in the word, or returned to it, can also be used more than
once as a local (`reused-quotation.firth`). Where two uses lie above different
values, each is run in the same way and at the same price: `x q call q call`
takes 13 steps with `[ 1 prim + ]` for `q`.
Some valid programs are still refused, each with a way out:

- A quotation in a local can't be returned to run on any stack and also be run
  in the word (`refused/quotation-two-stacks.firth`) or returned a second time
  (`refused/quotation-returned-twice.firth`). Write it again in place of one use
  (`todo.returned-quotation-reuse`).
- Where a quotation in a local leaves another one, what it leaves can't be run
  straight away at each use (`refused/quotation-left-twice.firth`). Name each
  one, as `left-twice` does in `reused-quotation.firth`
  (`todo.returned-quotation-reuse`).
- A quotation in a local works on one type of value, even if its text would work
  on any (`refused/quotation-two-types.firth`). Write it again for the other type
  (`todo.returned-quotation-reuse`).
- A quotation left by another quotation has to take exactly the values its
  declared type gives it if it runs a quotation that the word was given. Let
  it name the ones it does not need and put them back first, as in
  `[ drop [ locals { x } { x b f call drop } ] ]`, and not reach below them
  (`todo.returned-quotation-inputs`).
- Where an `if` chooses between two quotations and one runs a quotation the word
  was given, the other cannot take more values than it. Beside `[ swap ]` write
  `[ locals { x y } { x y f call } ]` rather than `[ f call ]`
  (`todo.chosen-quotation-depths`).
- `[ call ]` can't run the quotation it finds on the stack with other values
  in the way. Name the quotation: `[ x f call ]`, not `x f [ call ]`
  (`todo.chosen-quotation-depths`).

## Words written once for many types

`generic-seqs.firth` has `fold`, `map` and `filter` over a `Seq T`, and
`generic.firth` uses them on integers and on Booleans. A word binds type
variables beside its row, and a call reads them from the values it is given:

```
: exchange (forall ρ A B; ρ a:A b:B -- ρ b:B a:A) swap;
```

The body must work whatever `A` and `B` are. It can move, copy and drop such
values, and hand them to quotations and to other generic words. A primitive
that takes an `Int` is refused (`refused/generic-uses-int.firth`), also in a
word no other word calls.

`prim seq.len`, `prim seq.at` and the other `seq` primitives work on every
sequence, and `prim =` on every type of data, so a generic word can use them.

A program is compiled with one copy of the word for each choice of types it
uses, named `exchange[Int,Text]`, so a call costs what it would cost had the
word been written for those types. `World` can be such a type, unless the word
copies or drops the value (`refused/generic-copies-world.firth`).

A quotation declared `^linear` is used exactly once by the word that takes it
(`apply`). It may be any quotation, one that captured a value that must be
used exactly once included. Exactly once means on every path: in both branches
of an `if` and every arm of a `match`, or in none of them
(`linear-locals.firth`, `refused/linear-one-branch.firth`).

## Sequences

`Seq T` holds any number of values of one type of data: `Seq Int`, `Seq Text`,
`Seq (Seq Int)`, or a sequence of a record. It is an
ordinary value: a sequence can be used any number of times, and `push` and
`set` return a new one. `sequences.firth` sums, counts, builds a range and
indexes. `sieve.firth` finds primes with a sieve of Eratosthenes that clears
entries in place, and `sort.firth` sorts by insertion, swapping neighbours
with `set`.

```
{ 1 2 3 }                  \ -- Seq Int      (a literal; { true false } is a Seq Bool)
prim seq.empty             \ -- Seq T        (the type comes from its use)
xs prim seq.len            \ Seq T -- Int
xs i prim seq.at           \ Seq T Int -- T
xs x prim seq.push         \ Seq T T -- Seq T
xs i x prim seq.set        \ Seq T Int T -- Seq T   (element i becomes x)
xs s e prim seq.slice      \ Seq T Int Int -- Seq T (elements s up to but not including e)
xs ys prim seq.concat      \ Seq T Seq T -- Seq T
```

`prim seq-int.empty`, `.len`, `.at`, `.push` and `.set` are the same for
`Seq Int` alone, and so are the `seq-bool` ones for `Seq Bool`. A negative index, or one at or past the length, traps with
`primitive-fault` on both hosts; `at` never returns a default and `set`
never grows the sequence. A case with `expect_trap` checks that: both hosts
must stop with that trap at the same stack and kernel cost. `{ }` is refused
because it has no element type; write `prim seq.empty`. A literal holds literals
of one type, as in `{ "red" "green" }` and `{ { 1 2 } { } }`; push the elements
of any other sequence. On the command
line and in `cases.json` a sequence is a JSON array, and `[]` takes its type
from the word's signature:

```sh
python3 tools/loop/firth_run.py run examples/programs/sequences.firth --entry sum --stack '[[4, 5, 6]]'
```

## Records, variants and `match`

`docs/firth-agent-guide.md` section 4.2 says how to declare and use them.

| Program | What it shows |
| --- | --- |
| `options.firth` | `Option T`, `Result T E` and generic words on them, exported to other files |
| `results.firth` | those types at several arguments, and a record with a type parameter |
| `unit.firth` | `Unit`: a success with nothing to return, a map used as a set, and `unit` in a record, a case and sequences |
| `updates.firth` | `R.update-f`: a field changed by a quotation, in a record inside a record too |
| `orders.firth` | a sequence of records that each hold a sequence of records |
| `sheet.firth` | a sequence of a variant whose payload can be a sequence |
| `expression.firth` | an expression tree evaluated by a recursive word, with errors |
| `trees.firth` | a binary tree of any type, sorting, and folders within folders |
| `data-quotations.firth` | quotations that copy, drop, move and hold such values |

`cases.json` has the cases whose values are numbers, Booleans, texts and
sequences, with none but these on the stack at an expected fault.
`data.cases.json` has those with a record or a variant there, written by field and case name, which `firth test` reads and the Python host
does not. `data-planted.cases.json` expects wrong results, and `firth test` has
to fail each.

```sh
firth test examples/programs/data.cases.json
firth run examples/programs/results.firth --root examples/programs --entry divide --stack '[7, 0]'
```

`refused/match-missing-case.firth` and `refused/unknown-field.firth` are
refused.

## Text

A `Text` is a sequence of bytes, each from 0 to 255. A string literal is the
UTF-8 bytes of its characters, so `"héllo"` is six bytes: `é` is the two
bytes 195 169. A text is an ordinary value, used any number of times, and
no primitive changes its operands: `text.slice`, `text.concat` and
`text.from-bytes` return a new text. `text.firth` has a word for each
primitive, counts the spaces in a text with a loop, and reverses a text one
byte at a time.

```
"héllo"                    \ -- Text         (escapes: \\ \" \n \r \t)
'a'                        \ -- Int          (the code point, 97)
t prim text.len            \ Text -- Int     (bytes, not characters: "héllo" gives 6)
t i prim text.at           \ Text Int -- Int (the byte at i, 0 to 255)
t s e prim text.slice      \ Text Int Int -- Text   (bytes s up to but not including e)
a b prim text.concat       \ Text Text -- Text      (a, then b)
a b prim text.eq           \ Text Text -- Bool
a b prim text.lt           \ Text Text -- Bool      (a before b, byte by byte)
t prim text.to-bytes       \ Text -- Seq Int
xs prim text.from-bytes    \ Seq Int -- Text
```

`text.at` with a negative index or one at or past the length,
`text.slice` unless `0 <= s <= e <= length`, and `text.from-bytes` on an
element outside 0 to 255 trap with `primitive-fault` on both hosts.
`text.lt` compares bytes as 0 to 255 and puts a proper prefix first, so
`"ab"` comes before `"abc"` and `"Z"` before `"a"`. Only an ASCII character
is a single byte: `'a'` equals the byte `"a" 0 prim text.at`, but `'é'` is
233 and `"é"` holds 195 and 169. Slicing can cut a character in two, so a
text need not be UTF-8. Each text primitive costs one step, however long its
operands: the cost counts steps, not bytes.

On the command line and in `cases.json` a text is a JSON string. Bytes that
are not UTF-8 are written `{"bytes": [255, 0]}`, and a result prints that
way exactly when its bytes are not UTF-8:

```sh
python3 tools/loop/firth_run.py run examples/programs/text.firth --entry count-spaces --stack '["a b  c"]'
python3 tools/loop/firth_run.py run examples/programs/text.firth --entry reverse --stack '["héllo"]'
```

## Input and output

`examples/io/` has programs that read standard input, arguments and files and
write output, with their case files. Run one with `firth run`:

```sh
echo hello | firth run examples/io/wc.firth
```

`refused/drop-world.firth` and `refused/dup-world.firth` drop and copy the
`World` that such a program must give back, and are refused.

## Standard library

`stdlib/core.firth` offers `core.min-int` and `core.max-int`
(`Int Int -- Int`), the smaller and the larger of two integers. Their
contracts are proved for every pair of integers
(`src/proofs/Stdlib/Core.lean`). `allocate.firth` imports the file with
`import "std:core.firth";` and calls `core.min-int`:

```sh
python3 tools/loop/firth_run.py run examples/programs/allocate.firth --entry allocate --stack '[5, 7, false]'
```

`stdlib/decimal.firth` turns an `Int` into `Text` and back; its cases are in
`stdlib/decimal.cases.json`. The `std:` names work from any directory.

## Limits

- `allocate.firth` is one step of `specs/inventory-allocation.md`; the whole
  batch is `examples/inventory/`.
- The trace comparison reports `unsupported-quotation-values` for these
  programs, because `if` puts quotations on the stack. Final stacks, costs and
  trace lengths are still compared.
