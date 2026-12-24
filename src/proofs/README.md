# Proofs about Firth programs

Each file here proves properties of one exported source (`src/exports/`)
with the program logic in `src/interpreter/Firth/ProgramLogic.lean`.

A proof states a `Runs` fact about an exported word or body:

```lean
Runs int64Gamma dictionary defaultCosts program before after steps cost
```

says that `program`, started on `before` and followed by anything, finishes on
`after` in exactly `steps` transitions charging `cost`. The logic has one rule
per kernel atom, sequencing (`runs_cons`, `runs_append`), `runs_if`,
`runs_dip`, `runs_call`, `runs_word`, `runs_pick`, `runs_roll`, one lemma per primitive under the
reference runner's registry, and `induction_on_measure` for recursion.
`run_of_runs` turns a `Runs` fact into the value the reference interpreter's
`run` returns. Each export states `«w».entry`, the dictionary entry a call to
`w` unfolds through.

Also in the library:

- `WordContract.Holds.extend` (with `Runs.extend` and `RunsWithin.extend`),
  which carries a contract to any dictionary that gives the same entry to
  every word the original dictionary defines (`DictionaryExtends`), such as
  the export of a program that imports the proved file
  (`Inventory/Imported.lean`);
- `RunsWithin … maxSteps maxCost`, the upper-bound form for words whose exact
  cost depends on the data, with the same rules and `run_of_runsWithin`;
- `runs_if_of_true` and `runs_if_of_false`, which take the condition as an
  equation;
- `runs_intSeq_at_int` and `runs_boolSeq_at_int`, for an index computed as an
  `Int`;
- `standardGamma types` (`src/interpreter/Firth/Primitives.lean`), the registry
  of a program that declares `types`, and `int64Gamma`, its name for a program
  that declares none, with `+`, `-`, `*`, `div`,
  `text.len`, `seq-int.len` and `seq-bool.len` faulting on a result outside
  i64 as the VM's do (`dec.int64-arithmetic`). Its lemmas are named after the
  primitive: `runs_add`, `runs_div` (which also needs a nonzero divisor),
  `runs_text_len`, `runs_intSeq_len` and `runs_boolSeq_len` (which need the
  length in i64). A primitive in an exported body is a key, such as
  `.prim (.int .add)` for `+` (`dec.primitive-keys`), and `runs_data` and
  `runs_io` are the general rules behind the lemmas;
- tactics: `runs_chain` proves a straight-line body one atom at a time,
  `runs_unfold` does the same through one word call, and `runs_arith` closes
  the step and cost arithmetic under `defaultCosts`. Word calls inside a
  body are discharged only from `Runs` hypotheses in context, so recursion
  stays explicit. Under `int64Gamma` the chain leaves an `InInt64` side goal
  per `+`, `-`, `*` and `div`, and a nonzero-divisor goal per `div` and `mod`,
  closed when it is an assumption or follows from the
  assumptions by linear arithmetic. `runs_arith` clears Boolean equations
  such as an `if` condition `decide (x < y) = true` before calling `omega`,
  which can time out with one in context, so state any fact the arithmetic
  needs over `Int` or `Nat`. The side goals match assumptions up to
  reducible unfolding only, so a hypothesis that wraps `InInt64` in a
  definition of your own (`h : MyRange x`) must be unfolded first, or used
  with `exact h`. `src/interpreter/FirthLogicTest.lean` holds the
  regression cases.

`Programs/Signed.lean` proves `abs`, whose local compiles to `dup` and
`swap`, under `int64Gamma` with `runs_chain` alone.

`Programs/Division.lean` proves `divmod` with `runs_chain`, and that `gcd`
leaves `Int.gcd a b` for any `a` and `b` in i64 whose gcd is in i64 (all but
the pairs with gcd 2^63, where the final `abs` overflows), by strong induction
on `|b|`. Its step and cost bounds are linear in `|b|`: sound, but
not the logarithmic bound Euclid's algorithm meets. Both are recorded as
contracts (`divmodContract`, `gcdContract`); `gcd`'s record also covers the
`abs` it calls, and `digit-sum-from` has no contract yet.

`Programs/Orders.lean` proves `line-total`, a word on a record, over the types its
program declares.

`src/interpreter/Firth/DataLogic.lean` adds the rules for values of declared
types, `eq` among them, and for `bool.and`, `or` and `not`, and `data_chain`, which proves a
`RunsWithin` bound for a program that branches: it splits at each `if`, and each
path compares its own total with the limits. `SeqLogic.lean` has the rule for a
`fold` over a sequence, for every element type and every callback with a bound.
`MapLogic.lean` has the rules for the search tree of `stdlib/map.firth`, for every
type of key and value and every order of the keys, and `MapModel.lean` what is true
of that tree. `SortLogic.lean` and `SortModel.lean` are the same for `seq.sort` of
`stdlib/sequence.firth`, for every type of element and every test that
uses only the two elements it is given, answers for the elements of the sequence and is
an order. An order is what `Order` in
`SortModel.lean` says: if a comes before b then b does not come before a, and "does not
come before" is transitive, so a partial order such as divisibility is not one.

`Tools/Batch.lean` proves `batch.allocate`, the allocation word of
`examples/tools/inventory/batch.firth`, with `DataLogic.lean` and `SeqLogic.lean`.
`Tools/BatchSpec.lean` says from that directory's `SPEC.md` what a batch comes to,
without the program. The first
contract is about IDs of any bytes. The second, in `Tools/BatchHost.lean`, is about ID
strings: the answer is the one that `hostSpec` in `Inventory/Host.lean` states for
the first allocator, without its precondition on the IDs. `Tools/BatchTarget.lean`
carries both to the target semantics, unless a run goes past 256 call frames, and
`Tools/BatchCheck.lean` runs the word on known values and finds the proved cost bound
met exactly at six sizes.

`Tools/ReportSpec.lean` says from the same `SPEC.md`, without the program, which output
belongs to a policy, a stock file and the orders, and `Tools/Inventory/` proves that `main`
of `inventory.firth` prints it, for every `World` whose texts fit an `Int` in length. With
status 0 the run has read all of standard input, has written that output and nothing to
standard error. With any other it has written nothing to standard output, and the input has
no output. `Words.lean` brings the library's contracts and that of `batch.allocate` into the
tool's program; `Fields.lean`, `Stock.lean`, `Orders.lean`, `Batches.lean`, `Report.lean` and
`Main.lean` say what each word leaves; `Meaning.lean` compares that with the specification;
`Contract.lean` has the contract and its target theorem, whose exceptions are more than 256
call frames and a `World` that is copied, discarded or quoted. Which error is reported, with
which status, is tested by the cases. The cost bound is loose. `Tools/InventoryCheck.lean`
runs the tool on small worlds and refuses outputs that are nearly right.

`Stdlib/Map.lean` proves `map.get` and `map.put` for maps from texts. Looking up a key
that was put gives its value, and any other key what it gave before. The cost grows
with the logarithm of the number of entries, because the tree stays balanced, which is
proved too. The records are for `Int` values. For another instance the rules need two
lookups, and a record needs a contract of its own.

`Stdlib/Text.lean` proves `text.lines` and `text.words`: the parts they leave are the
lines and the words of the text, and the cost grows with its length. White space is
the four bytes that `bytes.space?` takes.

`Stdlib/Sequence.lean` proves `seq.sort`: the same elements, sorted, and two elements of
which neither has to come first keep their order. The bound on the cost allows
`n · (log2 n + 1)` runs of the test. The record is for `Int` elements and any test that
is an order, answers for the numbers of the sequence and uses nothing but its two arguments.
It is about `sequence.firth` compiled by itself, so it does not cover a test that calls a
word of the importing program, such as `[ my.less ]`. The rule in `SortLogic.lean` holds for
such a program, whose instance would need a record of its own.

`Stdlib/Decimal.lean` proves `decimal.show` and `decimal.parse`. The first leaves the
digits of any `Int`, with `-` before a negative one and no needless zero. The second
reads every text that writes an `Int`, and tells a text that writes no number from one
that writes a number no `Int` can hold. `parseOf_showOf` says that it reads back what the first wrote.

`Stdlib/SequenceWords.lean` proves `seq.fold`, `seq.map`, `seq.filter` and `seq.find` for
`Int` elements and any quotation that does, within some bound and with its arguments alone,
what a function says of the elements. The records are about `sequence.firth` compiled by
itself, so they do not cover a quotation that calls a word of the importing program. Their
rules, with those for `any?`, `all?`, `try-fold`, `range`, and `zip-with` of two sequences of
one length, are in `src/interpreter/Firth/SequenceLogic.lean`, for every type of element. The
test that `seq.find` is given has to answer only up to the first element wanted.

`Stdlib/MapCheck.lean`, `Stdlib/TextCheck.lean`, `Stdlib/DecimalCheck.lean`,
`Stdlib/SequenceCheck.lean` and `Stdlib/SequenceWordsCheck.lean` run the exported words on
known values and refuse planted faults.

`Programs/SumTo.lean` is the worked example: under `int64Gamma`, for every
`n ≥ 0` whose sum is in i64 range, `sum-to` returns `1 + ... + n` at a cost of
exactly `13·n + 10`, the figure `firth_run.py` reports as `kernel_cost`.

Proofs here are built by `lake build`. A build can be told to add a declaration
without the kernel's check, so `python3 tools/loop/check_zero_admit.py` sends
the declarations under `src` to the Lean kernel again, except `unsafe` and
`partial` ones, which no proof can use. CI runs it. This holds for a module
whose build-time code does not set out to defeat it. Code that a build runs
(`run_cmd`, `elab`, `initialize`, a macro that puts a refused word together) can
forge what the kernel reads or change files, so read it in the diff.

## Contracts and proof records

A contract is a `WordContract` (in `ProgramLogic.lean`): a type of arguments,
a precondition `pre`, the input and output stacks and the step and cost bounds
as functions of the arguments, and a `witness` that some arguments satisfy
`pre`. The witness is a field, so a contract whose precondition nothing
satisfies cannot be declared at all. A contract can also state a `property` of
the arguments and the output, with a proof of it for every argument that meets
`pre`: what the word is for, such as that its output is sorted, where `output`
says only which Lean function it computes. `contract.Holds gamma dictionary costs
program` is the statement

```lean
∀ args tail, contract.pre args →
  RunsWithin gamma dictionary costs program
    (contract.input args ++ tail) (contract.output args ++ tail)
    (contract.steps args) (contract.cost args)
```

`contracts.json` lists each claimed contract: the theorem, its module, the
export and word it is about, the `WordContract`, the registry and the cost
table, and a one-line claim for readers. What is checked is the theorem.
`python3 tools/loop/update_proof_records.py` audits each entry with
`firthProofRecords` and writes `records.json`. The audit builds the expected
statement itself,

```lean
contract.Holds gamma <export>.dictionary costs <export>.«word».body
```

and refuses the whole run if the theorem's type is not that statement, written the
same way: no definition is unfolded to compare them, and Lean's elaborator is
not asked, since any module can teach it to unfold a constant to something else.
The printed fields are reduced by the kernel, for the same reason. So a theorem with an extra hypothesis, a
weaker conclusion (`∨ True`), a different dictionary or a hand-written
precondition is refused, however it names the word, and so is one about another
word that has the same body. It also refuses an entry when:

- the proof module, or one it imports, declares a name that the interpreter, the
  program logic or an export declares too. The audit always imports those three.
  A module that imports none of them could otherwise declare the body of `fib`
  itself, and its theorem would read as one about the real `fib`. Two proof
  modules that declare one name clash in the same way, and the later is refused;
- the theorem is not a `theorem` in the named module;
- the theorem, its statement or any definition they use reaches an axiom
  other than `propext`, `Classical.choice` and `Quot.sound`. This refuses
  `sorryAx` and the auxiliary axioms that proofs by compiled evaluation
  (Lean's native decision tactic) declare;
- the registry is not the export's own: `Firth.Exports.<module>.gamma` for a
  program that declares types, and `int64Gamma` for any other. A definition
  equal to it is refused too, such as the registry of another export with the
  same types, and so is one whose addition does not trap, under which a
  record could certify a result that overflows where the reference runner and
  the VM trap (`dec.proofs-over-declared-types`);
- the export's declarations are not well formed (`Decls.fault?`), or it exports
  no such word. A generic word is not one: name an instance, `seq.sort[Int]`;
- the module's source file is gone, since its `.olean` may be stale.

Coverage comes from the declared word alone: the record covers that word and
every word its body calls, closed under calls, never the rest of the export.
A record about an instance of a generic word says so in `instance_of`, and is
evidence for that instance alone.
Each record carries the contract's fields pretty-printed (`pre`, `input`,
`output`, `property`, `steps`, `cost`) so a reader sees what was proved. A field taken
from another contract, as in `{ old with cost := c }`, is printed as what it is there,
and a contract that does not reduce to its fields, or has a field too deep to print
whole, is refused. That form is for reading. It is Lean's printer's, which leaves out
parts of a term: implicit and instance arguments, coercions, universes and more, and
a module can steer which (`X._sunfold`). A `<=` on `Int` looks like the usual one
under any order. So `complete` holds every field again, whole: prefix form, every
argument, every type, and `#0`, `#1` for the bound variables. It is written by
`completeText` in `ProofRecords.lean`, which has one case for each kind of term,
asks nothing of Lean's printer or elaborator, and says in its comment how to read
the text. **Where the two differ, `complete` is what was proved.** Neither says what
a helper means, so `definitions` names every definition the fields rest on that is
not from a module of Lean, the interpreter or the exports, also what Lean made from
one (`triangle.match_1`): read those in the source.
The statement digest covers all of these too. The record also carries a
digest of the statement: its text and the declaration (type, value, and an
inductive type's constructors) of every constant it names, followed through
every declaration this repository declares, in any namespace, so editing a
helper such as `triangle`, or an inductive type such as `Trace`, changes it. Only Lean's own
`Init`, `Std`, `Lean` and `Lake` are not followed, since `lean-toolchain` pins
them. Then come the axioms used, a digest of the registry and of the cost
table (each over its definition and every repository definition it uses), the
Lean version, the types the program declares with the digest of their encoding
in the image (`types`, `types_digest`), and each covered word's body digest and
erased type. All the declarations are there, because the registry depends on
all of them: a body digest names a type and does not say what its declaration
is, so it stays the same when two fields of one type change places. Its
evidence id is the SHA-256 of the record's text. `records.json` reports every
exported word as
`contract_verified`, naming the theorems that cover it, or `type_checked`.

What the audit cannot judge is whether a precondition is the right one. The
witness shows it can be met, not that it is broad enough: a precondition of
`x = 0` has a witness too. So review each record's printed `pre` against its
`claim` in the `records.json` diff; a claim broader than the printed
precondition is wrong even though the audit accepts it. Check `pre` against its
`complete` form, and read what `definitions` names.

Nor does the audit compare the contract's input with the word's type. The
theorem is about the stacks `input` gives, and the interpreter runs a word on
any stack, so a contract can hold for inputs no typed program passes: one that
puts `Int`s where the word `first[Text]` takes two `Text`s, or a
node of a type nobody declared, is accepted and says nothing about the word's use.
Compare the printed `input` with the record's `erased_type` and `types`
(`todo.contract-inputs-typed`).

`firthProofRecords --status records.json` audits every record in a written
report again and counts it only when the audit reproduces it exactly. A record
whose registry, declared types, cost table, word body, erased type, statement,
Lean version or any definition the statement rests on changed, or
whose covers list was edited, stops making its words `contract_verified`.

CI runs the script with `--check`. It fails if any contract is refused, if
the checked-in report differs, or if the audit's behaviour on the fixtures in
`src/prooftests/` changes: every entry in `refused.json` must be refused for
its expected reason, and every entry in `accepted.json` accepted with exactly
its expected coverage and cost table. It also reads the new report back with
`--status`, then plants a changed cost table digest, registry digest, body
digest, erased type, statement digest, Lean version, precondition, property,
complete form, digest of the types, order of two fields and a
forged cover, one at a time, and fails
unless the record, read back alone, then makes no word `contract_verified`. Last, it narrows the helpers behind the preconditions
of the `abs` fixtures in `src/prooftests/Helper.lean`, declared outside the
`Firth` namespace: a definition, `Allowed`, an inductive type, `Ok`, and a definition
with a name that Lean gives to code in `Std` (in `Boxed.lean`). For
each it rebuilds that module (the proofs still hold and the printed
preconditions are unchanged) and fails unless `--status` stops counting that
record written before the edit. The file is restored and rebuilt afterwards. It
does the same with two fields of one type exchanged in the source of
`Fixtures.Pairs`: no body digest changes, every proof still holds, and the
records about that export must stop counting.

## Target theorems

A contract can also name a target theorem (`target_theorem` and
`target_module` in `contracts.json`), which carries it from the reference
interpreter to the target semantics the compiled image runs under. The audit
accepts it only for a contract under the default costs, and only when its
statement is

```lean
TargetHolds contract (exportPrograms <export>.words) "<word>" <export>.types
```

with the last argument left out for a program that declares no types

(`src/compiler/Firth/ContractTarget.lean`): for every image that publishes
each exported word under the target name `nameMapOf` gives it, as the code
`lowerProgram` lowers its body to, running the word from a stack that stands
for the contract's input, with at least the step bound as fuel, halts with a
stack that stands for its output at a kernel cost within the cost bound,
unless the target exceeds its call-depth bound. For a contract whose stack
holds a `World` it says nothing of a run that copies, discards or quotes that
`World` (`typed_no_world_copy` rules out the first two for a typed body, and
`todo.compiler-linear-captures` is the third). `targetHolds_of_holds`
proves it from the contract and a proof that the export's dictionary gives
each word its body.
The record then lists that image: each word, its target name and its body
digest, which the audit recomputes by lowering the exported program. A refused
target theorem refuses the whole contract. For the records of `allocate-batch`
in `Inventory.Allocator`, `examples/inventory/run_cases.py` checks that the image the
VM runs is that one, with the record's types. For `batch.allocate`, `main` of
the `inventory` tool and the words of the standard library nothing does yet. The VM
itself is tested against the target semantics, not proved (`specs/tcb-boundary.toml`).

The fixtures cover it too: `sumToTarget` is accepted with its expected image,
and `targetOrTrue`, `targetFalseHypothesis`, `targetOtherWord` and
`targetWithoutTypes` must each be refused. The planted changes add a stale digest on each word of a record's
target image and another entry name.

Adding a contract: define its `WordContract` and prove `Holds` here, add it to
`contracts.json`, then run `lake build` and
`python3 tools/loop/update_proof_records.py`.
