# Lean proofs over declared data and generic words (design, 22 December 2026)

Covers roadmap R3 ("with a subset proved in Lean") and R6 item 5 (the inventory
contract on ID strings). Written before anything was proved. L0 and L2 have since been done on
claude/library-proofs (1e4f8ca): `fold_rule` is proved, and B1 to B3 in scratch only.

**Where citations point.** `PL` = `src/interpreter/Firth/ProgramLogic.lean`, `PR` =
`src/compiler/Firth/ProofRecords.lean`, `EX` = `src/compiler/Firth/ExportLean.lean`,
`CT` = `src/compiler/Firth/ContractTarget.lean`, all on claude/if-in-place (6207296).
Library and `batch.firth` lines are on claude/inventory-tool (952f998).

**Where numbers come from.** Kernel code was printed by the `firthElaborate` binary already in the
if-in-place worktree, not built by me; a later build there (19:23 on 22 Dec, with that worktree's uncommitted
edits) prints the same `batch.firth` words. Costs and steps come from a small evaluator I wrote for this study
(`design/lp-tmp/run.py`: 1 per atom, primitive and unfold, 0 per `push`). They are
measurements to aim at, not the reference interpreter's figures and not bounds. Re-measure
with the reference interpreter before writing one into a theorem. Line counts are estimates.

---

## 1. Statement and record

### 1.1 What stops a proof today

1. **The registry is fixed.** The audit admits only `int64Gamma` (PR:85), which is
   `standardGamma []` (`Primitives.lean:511`). Under it no `node.*` key and no `seq` or `eq`
   key at a declared type exists (`dataPrim`, `Primitives.lean`, "The registry").
2. **Declared types are refused outright.** `coveredWords` refuses a word that names one or
   calls one that does (PR:259-277), because two declarations with two same-typed fields
   exchanged give one body digest (guard at PR:309 on).
3. **The exporter cannot export such a program.** `exportedWords` builds the compile request
   without `types` (EX:192) and calls `compileWords` without declarations (EX:196). The
   exported module has no declarations either, so there is nothing for a proof to name.
4. **The target theorem is about no declarations.** `TargetHolds` runs `execute []` and
   relates by `ValRel []` (CT:67-70), and `targetImage` lowers with none (PR:457). The
   simulation is already general in them (`variable {T : Decls}`,
   `LoweringSimulation.lean:82`; `execute_of_reaches`, 893), so only the wrapper changes.

`WordContract`, `Holds`, `Runs` and `Holds.extend` (PL:964-1041) take any `gamma` and need no
change for this.

### 1.2 The new form

**Export.** Every module gains two definitions, generated and checked against the source like
the rest:

```lean
def types : Decls := [ ... ]                  -- the elaborator's `types`, sorted by name
abbrev gamma : Gamma := standardGamma types
```

It also gains, for each case of each type, `theorem «N».fields_c : types.fields? "N" c = some [..]
:= rfl`, for the same reason `«w».entry` is there (EX:246): a proof should rewrite with the
lookup, not evaluate a search by string each time.

**Statement.** The audit builds it, as now, with the export's own registry:

```lean
contract.Holds <Export>.gamma <Export>.dictionary costs <Export>.«word».body
TargetHolds <Export>.types contract (exportPrograms <Export>.words) "word"
```

**What the record binds.**

| Item | How |
| --- | --- |
| declarations | the registry digest already follows every repository definition it rests on (PR:337), so it reaches `types`. Add a readable `types` list and `types_digest`, SHA-256 of `canonicalTypes types` (`Target.lean:368`): the bytes the image holds |
| instance | `word` already carries the name, `seq.fold[Int,@Allocation]`. Add `instance_of: {word, types, usages}` from `readInstanceName` (`KernelTypes.lean:42`), so a reader cannot take it for the generic word |
| image | `types_digest` again: `run_cases.py` compares words and digests only (line 73, 108); it must compare the image's types too |

Bind the **whole** set, not only the types a word reaches: `Γ` is a function of the whole set.
An unrelated new type then makes a record stale. That is cheap (regenerate) and safe.

**Do not put declarations into the body digest.** `dec.declared-data` says the refusal goes
"when a word's digest covers the declarations it reaches". That would change the image format,
the VM and every pin, only for the proof records. Binding them in the record gives the same
protection: the theorem's statement itself mentions them. The easier option, lifting the
refusal and leaving `gamma` free, is unsound: a proof could be stated under other declarations.

### 1.3 One field more in `WordContract` (recommended)

`output : Args → Stack` is a function. For `sort` it would be "whatever `sortModel` returns", and
that the result is sorted would sit in a theorem the record never mentions. Add, in the style of
`witness`:

```lean
  property : Args → Stack → Prop := fun _ _ => True
  property_holds : ∀ args, pre args → property args (output args) := by intros; trivial
```

The record prints `property` beside `pre` (`statementOf` reads the first 6 of 7 fields,
PR:421-423). Then the sort's record says "a sorted permutation" and the map's says "get after put",
both checked by the kernel. Existing contracts keep the default; the digests move once. The
alternative, a Firth word written only so that a contract can state the law, is worse.

### 1.4 What must be refused, each with a planted case

| Planted case | Reason expected |
| --- | --- |
| `int64Gamma` for an export that declares types | not the export's registry |
| another export's `gamma`, also when its types are equal | refused by name, before `isDefEq` |
| a local `standardGamma [...]` with two same-typed fields exchanged | not the export's registry |
| an export whose `types.fault?` is not `none` | declarations not well formed |
| a theorem for `f[Int]` listed for `f[Text]` | its statement is not |
| a contract that names `f`, not an instance | exports no word (exists; add a fixture) |
| a target theorem over `[]` for an export with types | its target statement is not |
| `--status`, record with `types_digest` or one field order changed | words no longer verified |
| source edit: exchange two fields of one type in a fixture program, re-export, rebuild | same body digest, record withdrawn. This is the case that justifies today's refusal; keep PR:309's guard as the explanation |
| VM image with the right words and other types | `run_cases.py` refuses |

For an export with no types keep `int64Gamma` as the only accepted name, so the existing contracts
change only by regeneration.

### 1.5 Is a decision needed?

**Yes, one short record**, `dec.proofs-over-declared-types`. It amends an accepted record (the
quoted sentence of `dec.declared-data`) and the matching line of `todo.first-class-data` (lines
98-102), adds `property`, and fixes how a generic word may be claimed (section 5). No kernel atom,
`Γ` entry or image format changes. The coordinator approves; the author does not (AGENTS.md, "Who decides").

---

## 2. The program logic: what is there, what is missing

| Need | State |
| --- | --- |
| `seq.*` at any element type | rules exist: `runs_seq_empty/len/at/push/set/slice/concat` (PL:483-532). `at` takes a `Nat` index; the `Int` form exists only for `Seq Int` and `Seq Bool`. **None is in `runs_atom`** (PL:1076-1115), which knows `intSeq` and `boolSeq` only |
| text | `runs_text_eq`, `runs_text_lt` (PL:668, 676) are in the chain. **No fact about `bytesLt`** exists (`World.lean:21`): not irreflexive, not transitive, not total |
| `eq` at a type | `runs_eq_at` (PL:454), not in the chain |
| `node.make/get/put/case` | **no rule**; only the general `runs_data` (PL:370) |
| `bool.and/or/not` | **no rule at all**. `batch.orderable?`, `batch.range-refusal` and `seq.merge-from` use `and` |
| a quotation called | `runs_call`, `runs_quote`, `runs_compose` (PL:249, 225, 231) are in the chain. Missing: closing a goal whose whole program is a **variable** `f` from a hypothesis. `runs_atom` applies hypotheses only to a single leading atom |
| recursion with a cost | `induction_on_measure` (PL:334) and `RunsWithin`; enough |
| callback with a cost that depends on data | `RunsWithin` in the hypothesis; enough |

**Why the present proofs are long.** The inventory proof is 1,835 lines (`DupScan` 520, `Allocate` 561,
`Host` 495, `Spec` 207, `Target` 52, less the shared text). Four causes, two of which go away:

1. The encoding. `same-id` over four parts and base 65 fill most of `DupScan` to line 290 and `Host` to
   line 330. With `Text` both are one `text.eq`.
2. One lemma per path through a word (`qr_done`, `qr_low`, `qr_high`, `qr_next`; `ir_*`), each restating
   both stacks. A chain that splits on a condition itself removes most of these.
3. Each loop is its own induction (`allocate_from`, Allocate.lean:167-221, 55 lines). A fold rule makes it one
   application.
4. `Nat`/`Int` index conversions and `getD` at every element. Lists indexed by `xs[i]? = some x` avoid `getD`.

**What to add**, in a new file `src/interpreter/Firth/DataLogic.lean`, so that `PL` has one owner at a time:

- `runs_node_make`, `_get`, `_put`, `_case`; `runs_and`, `_or`, `_not`; `runs_seq_at_int` at any type
  (about 90 lines). `runs_node_get`'s premises are `decls.fields? N c = some types`, `types[i]? = some T` and
  `fields[i]? = some v`; the first is an `«N».fields_c` theorem.
- `macro_rules` that extend `runs_atom` with these, with `runs_seq_*`, and with `exact h` for a program that is
  a variable (40).
- `data_chain`: `runs_chain` for `RunsWithin` goals that also does `by_cases` on an unsettled `if` condition and
  leaves one goal per path (60, the least certain part; the proofs do not depend on it, they get longer without it).
- `bytesLt` is irreflexive, transitive and trichotomous (50): induction, or through `List.lt`
  (core `List/Lex.lean:63, 185`).
- `Callback D f T x r s c`: "`f` takes `x` to `r` on any stack below", as one abbreviation used by every contract (15).
- Tests in `FirthLogicTest.lean`, each with a wrong statement that must not be provable by the tactic (80).

---

## 3. Which library words

### 3.1 What R3 requires

`todo.standard-library` (lines 37-40) already says what the subset is: "at least the sort (a sorted
permutation of its input) and the map's lookup after insert. The roadmap says which words are proved and
which are only tested." **Proving only `option.map` and `seq.fold` would narrow it.**

Proposed set, 10 words and what they call: `option.map`, `option.and-then`, `result.and-then`, `seq.fold`,
`seq.map`, `seq.filter`, `seq.find`, `seq.sort`, `map.get`, `map.put` (`Text` keys). **R3's clause is met by the
sort and the map pair**; the others are proved because the sort's users, `batch.allocate` and the map need the
rules or because programs use them most.

Only tested, and to be named so in the row: `seq.each`, `any?`, `all?`, `range`, `reverse`, `zip-with`;
`map.remove`, `entries`; the rest of option and result; all of text, bytes, checked and decimal. (`seq.take`
and `skip` are covered through the sort.)

### 3.2 Statements

Notation: `RW Γ D` is `RunsWithin` under default costs; `V x` is `.literal x`; `S T xs` is
`.literal (.seq T xs)`; `#f` is a quotation value with body `f`; `c`, `s` are the callback's bounds. "All
`T`" is `∀ x ∈ xs, x.dataType = T`. Costs are body costs read off the measurements; `n` is the length.

**option.map** (16 atoms). A present value is replaced by `f`'s result; an absent one stays absent.
```lean
(∀ x ∈ o, x.dataType = T ∧ Callback D f [V x] [V (g x)] s c ∧ (g x).dataType = U) →
RW Γ D body (#f :: V (opt nT o) :: st) (V (opt nU (o.map g)) :: st) (12 + s) (12 + c)
```
`opt n : Option Literal → Literal` is `.node n 0 [x]` or `.node n 1 []`.

**option.and-then, result.and-then**. The step runs on the value; an absent value or an error passes unchanged
and `f` is not run. `o.bind g`; for `result`, `Except.bind` with `.node n 0 [x]` / `.node n 1 [e]`. Cost ≤ 12 + c.

**seq.fold**. `f` runs once per element, first to last, and the result is Lean's `foldl`.
```lean
theorem fold_rule (inv : Nat → Value → Prop) (h0 : inv 0 acc) (hn : xs.length < 2 ^ 63)
  (hf : ∀ i x a st, xs[i]? = some x → inv i a →
    RW Γ D f (V x :: a :: st) (step a x :: st) s c ∧ inv (i + 1) (step a x)) :
  RW Γ D body (#f :: acc :: S T xs :: st) (xs.foldl step acc :: st)
    (23 + (37 + s) * xs.length) (23 + (34 + c) * xs.length) ∧ inv xs.length (xs.foldl step acc)
```
The accumulator is any `Value`, so it may be a record, a sequence or a `World`. The rule leaves out a callback that
changes what lies *below* the accumulator; the library allows that, so the claim has to say so.

**seq.map**. Same length, and element `i` is `g` of element `i`: output `S U (xs.map g)`. `property`: equal
length, and `ys[i]? = (xs[i]?).map g`. Cost ≤ 30 + (40 + c)n. By `fold_rule` with `inv i ys := ys = (xs.take i).map g`.

**seq.filter**. Output `S T (xs.filter p)`, order kept. Cost ≤ 30 + (50 + c)n.

**seq.find**. Output `opt n (xs.find? p)`: the first element for which `p` holds, and `p` is not run after it. The
second half shows in the premise, which needs `f` only on elements up to that one. Its own induction (`index-from`).

**seq.sort**.
```lean
pre:  xs.length < 2^63, all T, ∀ a ∈ xs, ∀ b ∈ xs, Callback D before [V b, V a] [bool (lt a b)] s c
      lt a b → ¬ lt b a;  ¬ lt b a → ¬ lt c b → ¬ lt c a        (a strict weak order on the elements)
property: ys.Perm xs ∧ ys.Pairwise (fun a b => ¬ lt b a) ∧
          ∀ a b, ¬ lt b a → [a, b].Sublist xs → [a, b].Sublist ys
```
The third line is the promise in `sequence.firth:136-137` that equal elements keep their order. The model is
`sortModel lt xs`, which splits at `n / 2` and joins with core's `List.merge xs ys (fun a b => !lt b a)`:
`merge-next` takes from `ys` exactly when `lt y x`. Core gives `merge_perm_append` and `pairwise_merge`
(`List/Sort/Lemmas.lean:269, 224`); for stability only the pattern of `pair_sublist_mergeSort` (472), not a lemma
for our split. Our split differs from `mergeSort`'s, so do not claim the output is `mergeSort xs`.
Cost: first `sortCost n` by the recursion of the word, then `sortCost n ≤ a·n·(log2 n + 1) + b`, since the
library promises n log n. Measured, with `<`: 7,083 at 16, about 39,000 at 64.

**map.get, map.put** at `Text` keys. `Tree V` is a Lean tree with a stored height; `t.lit` is its value.
`Good t`: keys strictly ordered by `bytesLt`, and stored heights are the real ones.
```lean
get:  Good t → RW Γ D body (V key :: V t.lit :: st) (V (opt n (t.lookup key)) :: st) .. (16 + 51 * t.height)
put:  Good t → t.height < 2^62 → v.dataType = V →
      RW Γ D body (V v :: V key :: V t.lit :: st) (V (t.put key v).lit :: st) .. (a + b * t.height)
property of put:  Good (t.put key v) ∧
      ∀ j, (t.put key v).lookup j = if j = key then some v else t.lookup j
```
`Good empty` holds, so every map made by `put` is covered. A map that has been through `map.remove` is covered
only if `remove` keeps `Good`, which is a further proof; say so in the claim.
**The height is a bound the proof does not relate to `n`.** The comment "about 1.44 log2 n" (`map.firth:9`) needs
the AVL invariant. The functional law does not: rotations keep the in-order list whatever the heights are. So
prove the law first and the balance in its own PR (L5b); until then the 1.44 log2 n claim is only tested.

### 3.3 Size and risk

| Words | Atoms | Lines | Risk |
| --- | --- | --- | --- |
| option.map, and-then, result.and-then | 15-16 each | 120 | low |
| fold rule, map, filter, find | 46, 13, 24, 57 | 350 | low to medium: three nested `dip`s round the callback |
| sort, with take, skip, cut, merge and 8 helpers | about 190 | 550-700 | medium: `Unread` record, two measures, the log bound, stability |
| map.get, map.put with join, balance, turns, leans | about 330 | 750-1,000 | medium to high: `put-by` alone is 109 atoms; elaboration time; string-named types |
| map balance (1.44 log2 n), later | - | 300 | medium |

---

## 4. `batch.allocate`

### 4.1 The specification function

Written from `SPEC.md`, not from the program, in `src/proofs/Tools/BatchSpec.lean`; it reuses
`Spec.allocateAll` and `Spec.InRange` unchanged (Spec.lean).

```lean
abbrev Bytes := List UInt8
inductive Blame | available | quantity (i : Nat) | tooMany (i : Nat) | repeated (i j : Nat)
def blame (available : Int) (ids : List Bytes) (qs : List Int) : Option Blame    -- first that applies
def allocateSpec (available) (whole : Bool) (ids) (qs) : Except Blame (Int × List (Int × Int))
def codeView : Except Blame _ → Int × Int × List Int × List Int   -- 1 range, 2 repeated, 0 ok
```

The reason cases of `variant Reason` are in the order of `Spec`'s codes 0 to 3, so a grant is
`.node "Grant" 0 [.int q, .node "Reason" code []]`.

**Precondition:** `ids.length = qs.length ∧ qs.length < 2 ^ 63`. It loses `ValidId` and gains nothing, as
`SPEC.md:165` asks; the second half is in today's contract (`allocateBatchContract`, Allocate.lean:543). Any
stock, any quantity and any bytes are allowed.

### 4.2 Theorems, and the sentence of SPEC.md each covers

| # | Theorem | Covers (row of "The v1 contract, kept") |
| --- | --- | --- |
| B1 | `grant` leaves `Spec.allocateOne`'s amount and reason, ≤ 27 | 13, 14 |
| B2 | `grant-next` takes `(left, gs)` to `(left - g, gs ++ [g])`; the closure costs ≤ 45, so 79 a step with the fold's 34 | 6, 13 |
| B3 | `grant-all` leaves `allocateAll`'s stock and grants, ≤ 31 + 79n | 6, 13, 15 |
| B4 | `order-refusal` from 0 names the first order out of range or the 65th; none iff the order part of `InRange`; ≤ 10 + 34·min(n, 65) | 1, 3 |
| B5 | `range-refusal`: none iff `InRange available qs` | 1, 3 |
| B6 | `place-of ids id 0` leaves the least `k` with `ids[k]? = some id`, if there is one, ≤ 12 + 14k | 5 |
| B7 | `repeat-from ids 1`: none iff `¬ HasDuplicate ids`; else the least `j` with an equal earlier ID and the least such `i` | 5, and the "Duplicate IDs" paragraph |
| B8 | `refusal` leaves `blame`: every range fault before a repeated ID | 10, within one batch |
| **B9** | **`allocate_contract`**: the body leaves `allocateSpec` within 4.4's bound. Recorded | 1, 3, 5, 6, 13-15, 18 |
| B10 | `codeView (allocateSpec a w (ids.map utf8) qs) = hostSpec a w ids qs` for ID strings | "what `hostSpec` ... states on ID strings" |
| B11 | in range, code 2 ↔ `HasDuplicate ids` | "the direct statement that code 2 means `HasDuplicate ids`" |
| B12 | on success there is one grant per ID, and grant `i` is `allocateOne` on order `i` and the stock then left; carries `allocateAll_conserves`, `_each`, `_decides`, `_later_fits` | 12, 15, 16; replaces `hostEncode_ok` as far as this word goes |
| B13 | target theorem over the export's `types`. Recorded | "the target theorem ... restated" |
| B14 | the bound ≤ `165 + 202n + 163n(n-1)/2` for all `n`, and ≤ 341,701 at 64 | 18 |

B11, B12 and B14 go in B9's `property`, so the record states them.

**What stays tested.** Row 2, 4, 7, 8, 9, 11 and the cross-product half of 10 are about `inventory.firth` and
`reading.firth`. So is the *pairing in the printed line*: `add-order-line` picks a grant by `Order.place`. B12 proves
the grants are in order; that each line prints its own ID with its own grant is a property of `inventory.firth` and is
**not** proved by this list. `SPEC.md:166-168` asks for `hostEncode_ok` to be restated "for the new words". To meet that
in full, add **B15**: for `add-order-line`, the line appended holds `Order.id o` and the amount and reason of
`allocations[product].grants[place]`, plus a proof that `read.order-list` gives each order its own `place`. That is
about 400 more lines, much of it in `reading.firth` and `decimal.show`. Decision D4.

### 4.3 Invariants and facts

- **Fold.** `inv i a`: `a` is `alloc(left, gs)`, `0 ≤ left ≤ 1,000,000`, `gs.length = i`, and
  `allocateAll whole available qs = (allocateAll whole left (qs.drop i))` with `gs` put before it. This is `allocate_from`'s
  statement, once, through `fold_rule`. `f` is the closure `[policy] [grant-next] compose`; its run is `push` then B2.
- **Repeat scan.** For `repeat-from ids j`: no order before `j` repeats one before it. Measure `n - j`.
- **`place-of`.** `i ≤ j`, `ids[j]? = some id`, nothing in `[i, k)` equals `id`. Measure `j - i`. The premise
  that `ids[j]` is there is what keeps `seq.at` from faulting.
- **`Text` equality.** Only `runs_text_eq` (PL:668), which decides `left = right` on byte lists. No order on texts.
  For B10, UTF-8 encoding is injective: core `String.toByteArray_inj` (`String/Defs.lean:104`).
- **The map is not used** by `batch.firth`. This row does not wait for the map proof.
- **i64.** Indices are < 65, `left` ≤ 1,000,000 (from B5); the one length taken before a bound is known is
  `seq.len quantities`, hence `< 2^63`.

### 4.4 Cost

Measured parts: `order-refusal` 10 + 34n, scan 10 + Σ(37 + 14j), `grant-all` ≤ 31 + 79n, the rest at most 57.

    cost(n)  ≤ 108 + 150n + 14·n(n-1)/2        steps(n) ≤ 108 + 154n + 14·n(n-1)/2

The figures reproduce for `n` = 0 to 7 over small stocks and quantities and at 16, 32, 63 and 64 (all-distinct IDs, four
shapes each); from 1 on the measured worst is 37 below the bound. 6,000 random batches of 0 to 66 orders, faults and repeats included, never pass it. At 64: measured 37,895, bound **37,932**, limit
**341,701**. Above 64 orders the word refuses at a constant 2,255. Each coefficient is below v1's (108 ≤ 165, 150 ≤ 202,
14 ≤ 163), so B14 is `omega`. The README's 66,382 was measured before if-in-place and goes stale when that merges.

### 4.5 Should the program be reshaped?

**No.** The words are already small (largest 38 atoms, longest path about 25), each has one job, and each loop has one
invariant. Every proof boundary in 4.2 is a word that exists. Changing it now would only invalidate its tests.

### 4.6 The old allocator

Keep `examples/inventory/allocator.firth` and its contracts when the new ones land. S5 is Met on them, and no proved
contract may be dropped (`todo.real-programs`, item 5). Removing them later is its own PR, with the S5 row.

---

## 5. Once for every type, or per instance?

**The proof can be done once for every type; the record is per instance.**

The kernel has no generic words. `monomorphise` makes one word per instance; the bodies of two instances differ only in
the types in primitive keys, the type names in `node` keys and the names of called words. The printed code confirms it for
`seq.fold[Int,Int]`, `[Int,Seq(Int)]` and `[Int,@Allocation]`. So write the body as a Lean function of those, a
**schema**, and prove the rule for every dictionary that maps the names to it:

```lean
def foldFrom (T : DataType) (next : String) : Program := ...
theorem fold_rule {D : Dictionary} (known : T.declared decls = true)
  (h1 : D from_ = some ⟨t1, foldFrom T next⟩) (h2 : D next = some ⟨t2, foldNext T from_⟩) ...
```

An export uses it with `T := .int` and its own `«seq.fold-from[Int,@Allocation]».entry`; Lean checks by unfolding that the
exported body *is* the schema. If source or erasure changes, that line fails to build. No generator is needed (rule 5).

**Do not carry a library contract over by `Holds.extend`** (PL:1036). A contract with a callback mentions the dictionary in
its precondition, and a client's callback calls words the library's export does not have. The rule over any `D` is what
clients use; `extend` stays right for contracts with no quotation argument.

**What is not proved, to be stated each time:**

1. *Every instance is the schema.* Lean checks it for each exported instance. For others it follows from how
   `monomorphise` works and is checked at compile time (`onlyNamed` and a retyping), not proved.
2. *Source to kernel.* No theorem says a kernel word means what its source says. `erase_sound` (`Erasure.lean:2727`) says
   only that the output satisfies the erasure relation (`dec.if-in-place`, Consequences). Typing cannot tell two values of
   one type apart. The evidence is hand-written cases and `check_locals_erasure.py`. The proofs narrow this gap for the
   words proved: a wrong drop or swap in one of them would break its proof.
3. *Kernel to target* is proved, less the call-depth bound (CT:62-75). The Rust VM is tested.
4. *Linear instances.* Callback contracts are for data elements. `World` appears only as `fold`'s accumulator.

Text for the R3 row: "Proved in Lean, over the kernel code of the instances named in `src/proofs/records.json`: `seq.sort`
leaves a sorted, stable permutation; `map.put` then `map.get`; `seq.fold`, `map`, `filter`, `find`; `option.map`,
`option.and-then`, `result.and-then`. Each proof holds for every element type of its schema, and Lean checks that each
recorded instance is that schema. Not proved: that the elaborator's step from source to kernel keeps the meaning (tested),
and every other library word (tested)."

For R6 item 5: "the allocation word is proved on ID strings (`batch.allocate`); reading, checking and printing are tested."
R7's row repeats points 1 to 3.

---

## 6. Work plan

**Before any proof is written for keeps:** declared-data, data-and-match, if-in-place, stdlib-data and inventory-tool
merge, in that order. **if-in-place still owes the redone proofs** its decision promises (`abs`, `min-int`, `max-int`,
`gcd`, the allocator): `src/proofs` is unchanged from 4ea6f21, in the branch and in its worktree. Its `word_chain` proofs are
restated against new code, so its author should finish that first.

| PR | Contents and files owned | Needs | Lean lines |
| --- | --- | --- | --- |
| **L0** test | scratch only, not merged: see below | if-in-place built | 200 |
| **L1** audit | decision; `EX`, `PR`, `CT`, `PL`'s `WordContract` only, `FirthExportsTest.lean`, `src/prooftests/`, `update_*.py`, `run_cases.py`, `src/exports/README.md`, `src/proofs/README.md` | L0 go | 350 + 200 Python |
| **L2** logic | `src/interpreter/Firth/DataLogic.lean` (new), `FirthLogicTest.lean` | L0 go | 350 |
| **L3** combinators | `src/proofs/Stdlib/{Option,Result,Sequence}.lean` | L1, L2 | 470 |
| **L4** sort | `src/proofs/Stdlib/Sort.lean` | L1, L2 | 550-700 |
| **L5** map | `src/proofs/Stdlib/Map.lean` | L1, L2 | 750-1,000 |
| **L6** batch | `src/proofs/Tools/{BatchSpec,Batch,BatchTarget,BatchCheck}.lean`; image check for the batch cases; the README's "What is proved" and cost figure | L1, L2, `fold_rule` | 800-900 |
| **L7** rows | R3, R6, R7 rows only (rule 1), citing records | L3-L6 | 0 |
| L5b, later | map balance, `remove` keeps `Good` | L5 | 450 |

- L1 and L2 run in parallel. Then L3 to L6 run in parallel: **`fold_rule` goes in L2** (as `Firth/SeqLogic.lean`, about 120 of
  its lines) so that L6 does not wait for L3.
- `contracts.json`, `records.json`, `manifest.json` and `exports/All.lean` are touched by every proof PR. Merge one at a time and
  regenerate in the AGENTS.md order. L1 adds the manifest entries for all library instances at once, so later PRs do not.
- Total: about 3,500 to 4,000 lines, against 1,835 for the first inventory proof.
- L6 also needs concrete checks against the 30 frozen cases and planted wrong expectations, as `CorpusMutants.lean` has.

**Feasibility test, L0.** In one scratch file, with the export of `batch.firth` pasted from the elaborator's output and
`types` written by hand: `fold_rule`, then `batch.grant`, `grant-next` and `grant-all` (B1 to B3). It meets every new
difficulty at once: node keys at declared types, lookup of declarations by name, an instance name, a closure called inside
three `dip`s, an invariant and a cost.
*Go* if `«Allocation».fields_0 := rfl` and one chain over `grant-next` each check in under 30 seconds and B1 to B3 take under
250 lines beyond `fold_rule`. If the lookup by string is what is slow, `fields_c` theorems alone fix it. If the chain is
slow, split the word's path in two lemmas. *Stop and report* if neither helps.

**Main risks.** (1) Lean's time on terms that hold type names as strings: found by L0. (2) `map.put-by`: if one chain over a
path of 45 atoms is too slow, prove `balance` and the three branches apart. (3) Any later change to erasure or to these library words changes the kernel code and breaks the schemas that
match it: freeze both while L3 to L6 are open. `todo.literal-call-in-place` does not touch these words: none has a
literal just before `call` or `dip`; the nested `dip`s come from calling a local. (4) Stability of the sort has no core lemma: if it stalls, land the permutation and order, which is what the todo asks,
and leave the stability line out of the claim with a todo.

## 7. Decisions for the coordinator

- **D1.** Accept `dec.proofs-over-declared-types`: declarations bound by the record and the statement, not by the body
  digest (1.2). *Recommended.*
- **D2.** Add `property` to `WordContract` (1.3). It extends evidence tooling, which rule 5 restricts; the need is
  that the record itself must say "sorted" and "get after put". *Recommended.* Without it the output is a model function and
  the properties are separate theorems, as in `Spec.lean` today.
- **D3.** R3's subset is the ten words of 3.1, with sort and map as the part that counts. Map cost in terms of height, the
  1.44 log2 n claim left as tested until L5b. *Recommended.*
- **D4.** Is B12 enough for "the pairing of IDs with results", or is B15 (about 400 lines in `inventory.firth` and
  `reading.firth`) needed before R6 item 5 is called done? As `SPEC.md:166-168` is written, B12 alone leaves part of it open.
  *Recommended:* land L6 without B15, state the gap in the row, file a todo; do not mark that item complete until B15 lands
  or a decision changes the SPEC.
- **D5.** Freeze erasure and the bodies of the proved library words while L3 to L6 are open. *Recommended.*
- **D6.** Keep the old allocator and its contracts (4.6). *Recommended.*
