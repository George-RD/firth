# Design: kernel typing with row instantiation, and first-class data in Γ

Work-order line 7 of `dec.real-software-direction` (sections 2, 3, 7, 10).
Todos: `todo.kernel-typing-row-instantiation`, `todo.first-class-data`;
`todo.data-holding-quotations` is costed, not built.

This design merges two independent designs, after checking their claims
against the code at `e01b0ae` (same as `df11e2c` for these files). Nothing
was built or run. Every effort figure is an estimate. The things not
verified are listed in §11.

Assumed to land first: the SMT archive (#265), text values (branch
`claude/text-values`: `Literal.text (List UInt8)`, `BaseType.text`, eight
string-keyed primitives, target `primitiveValue textTag(4)`), the VM
production executor (#266: `ProdSlot`, `alloc::sync::Arc`), and the `firth`
command (#267).

---

## 0. Where the decision cannot work as written

1. **(QUOTE) must change too, against section 3's "No other typing rule
   changes".**
   - The Lean rule (`Interpreter.lean:717-720`, `quote {row : String}`)
     types the quotation's input as a bare `.row row`.
   - Once (WORD) instantiates rows, preservation needs a substitution
     lemma, and that lemma fails at `quote`.
   - Counterexample: a word `w : ρ·τ → ρ·τ` with body `quote call`. It
     types only with `row := "ρ"`. Call it with `ρ := ρ·Int`. The unfolded
     body must type `quote` at `[ρ·Int → ρ·Int·τ]`, and no rule instance
     gives that. Preservation is then false, not just unproved.
   - Independently, `5 1 quote call` has no derivation today: `call` needs
     the quotation input to equal `ρ·Int`, which is not a row.
   - Fix: in (QUOTE), Σ' ranges over all stack types. That is what
     instantiating the spec's "fresh row" gives.
   - It needs a short amendment to section 3, recorded and approved under
     the delegation, in the same PR as the rule.
2. **The data primitive list.** Both input designs added an `unpack`
   primitive for nodes. Section 2 admits only the primitives named in the
   todos, and `todo.first-class-data` names construct, case test or index,
   field projection and field replacement. So `R.unpack` is lowered by the
   elaborator to `get`s; it is not a primitive.
3. **R4 is not delivered by the value model alone.**
   - `Arc::make_mut` updates in place only when the value is held once.
   - A local erases to `PICK` (a copy), so a sequence held in a local is
     shared at its update.
   - The erasure must emit `ROLL` at a local's last use (line 8 territory).
     Filed as an open question; it does not block this line.
4. **Kernel cost stays 1 per primitive** (spec §8), including O(n)
   `slice`, `concat` and `eq`. `todo.bulk-primitive-cost` (in the text
   branch) owns that. The spec text says so.
5. **"Authors write `prim seq.at`; the checker picks the instance".** This
   needs structured source types (line 4). `seq.empty` has no operand to
   read `T` from: it needs the expected type, or an explicit spelling
   `prim seq.empty[T]`. That is elaborator work, staged as PR-7.

---

## 1. Row instantiation (PR-1)

### 1.1 Rules, not a framing theorem

A framing theorem can't be proved by induction, because its base cases
(`prim`, `word`, `quote`) are exactly the missing derivations.

A frame constructor in `ProgramTyping` is rejected too:

- it makes the system non-syntax-directed;
- it adds a case to every inversion in `preservation`, `progress` and
  `backward_adequacy`.

Instantiation goes into the rules (the spec's (WORD) already has it), and
substitution becomes an admissible theorem.

### 1.2 Definitions (`src/interpreter/Firth/Interpreter.lean`)

```lean
abbrev RowSubst := String → StackType

mutual
  def ValueType.subst (σ : RowSubst) : ValueType → ValueType
    | .base b u => .base b u
    | .quotation i o u => .quotation (StackType.subst σ i) (StackType.subst σ o) u
  def StackType.subst (σ : RowSubst) : StackType → StackType
    | .row n => σ n
    | .snoc r v => .snoc (StackType.subst σ r) (ValueType.subst σ v)
end

-- AtomTyping: three constructors change. Every index stays a plain variable
-- (equations as premises), so `cases` on a typing with concrete indices keeps
-- working; an index of the form `spec.input.subst σ` would make dependent
-- elimination fail on concrete stacks (e.g. the planted ill-typed test).
| quote {stack frame : StackType} {type : ValueType} :
    AtomTyping γ D .quote (.snoc stack type)
      (.snoc stack (.quotation frame (.snoc frame type) (usageMeet .many type.usage)))
| word {name : String} {input output : StackType}
    (h : ∃ entry σ, D name = some entry ∧
      entry.type.input.subst σ = input ∧ entry.type.output.subst σ = output) :
    AtomTyping γ D (.word name) input output
| prim {name : Prim} {input output : StackType}
    (h : ∃ spec σ, γ.primitive name = some spec ∧
      spec.input.subst σ = input ∧ spec.output.subst σ = output) :
    AtomTyping γ D (.prim name) input output
```

- `σ` is unrestricted.
  - For a closed word type (every free row in `rowVariables`, as the
    elaborator and `adapterWordType` emit), this coincides with the spec's
    ρ⃗-restricted rule.
  - Lemma `word_rule_closed` states this: `σ` matters only on free rows.
- `StackTyping.empty` stays at `.row "ρ"`, and nothing is added to stack
  or value typing:
  - a concrete stack type bottoms out at `ρ`;
  - instantiation maps a signature's rows onto it;
  - atoms never contain stacks.
- Existing patterns that change:
  - `| @prim name specification h` (`KernelMetatheory.lean:595`);
  - `| word h`, `| prim h` in `Progress.lean:223-232`;
  - `Linearity.lean` around 2720 and 2826-2870;
  - `FirthTest.lean` 2075 and 2208-2216.

  Each becomes `rcases h with ⟨spec, σ, hspec, rfl, rfl⟩`.

### 1.3 Premises

The names stay; `σ` is added.

```lean
def PrimitivesPreserve γ D : Prop := ∀ name spec σ stack result,
  γ.primitive name = some spec → StackTyping γ D stack (spec.input.subst σ) →
  spec.delta stack = some result → StackTyping γ D result (spec.output.subst σ)
def PrimitivesTotal γ D : Prop := ∀ name spec σ stack,
  γ.primitive name = some spec → spec.faults = false →
  StackTyping γ D stack (spec.input.subst σ) → ∃ r, spec.delta stack = some r
-- weakened to the one fact `progress` uses (Progress.lean:202-220):
def LiteralTypingSound (γ : Gamma) : Prop :=
  ∀ l, γ.literalType l = some .bool → ∃ b, l = .bool b
```

The weaker `LiteralTypingSound` premise makes `progress` stronger, not
narrower. It removes the five-arm `cases literal` in the `if` case. That
arm becomes: `obtain ⟨b, rfl⟩ := literalTypingSound _ conditionType`.

### 1.4 New lemmas (`KernelMetatheory.lean`, new section, about 250 lines)

```lean
theorem ValueType.usage_subst : (t.subst σ).usage = t.usage
theorem StackType.subst_comp : (s.subst σ).subst τ = s.subst (fun n => (σ n).subst τ)  -- mutual
theorem pickAt_subst : s.pickAt d = some t → (s.subst σ).pickAt d = some (t.subst σ)
theorem rollAt_subst : s.rollAt d = some (r, t) → (s.subst σ).rollAt d = some (r.subst σ, t.subst σ)
mutual
  theorem ValueTyping.subst   : ValueTyping γ D v t → ValueTyping γ D v (t.subst σ)
  theorem AtomTyping.subst    : AtomTyping γ D a i o → AtomTyping γ D a (i.subst σ) (o.subst σ)
  theorem ProgramTyping.subst : ProgramTyping γ D p i o → ProgramTyping γ D p (i.subst σ) (o.subst σ)
end
theorem ProgramTyping.frame : ProgramTyping γ D p i o → ProgramTyping γ D p (i.subst σ) (o.subst σ)
  -- corollary used by tests: σ "ρ" := deeper stack
```

How the substitution theorem goes, case by case:

- `word` and `prim`: by `subst_comp`.
- `quote`: by `frame.subst σ` and `usage_subst`. This is why (QUOTE)
  changes.
- `pick` and `roll`: by the two lemmas above.
- `ValueTyping.quotation`: by the induction hypothesis. The usage is
  `programUsage body`, which does not depend on σ.
- The rest: `simp [StackType.subst, ValueType.subst]`.
- `lit`: a base type is σ-invariant by `rfl`.

The recursion style has a precedent in
`valueTyping_resolves_kernel_effect_dependencies`
(`KernelMetatheory.lean:560-612`), a mutual structural recursion over the
same block.

### 1.5 Effect on the existing theorems

| Theorem (file:line, size) | Change | Effort |
|---|---|---|
| `step_deterministic` (KM:128) | none (`step` is untouched) | 0 |
| `preservation` (KM:357, ~155 lines) | `preservation_word` (KM:326) applies `ProgramTyping.subst σ` to the body from `DictionaryWellTyped`; `preservation_quote_row` (KM:216) is generalised from `.row row` to any `frame` (`push_program_typing` already works at any stack); `preservation_prim` (KM:341) takes the σ premise | ~60 lines |
| `progress` (Progress:49-251) | `prim` passes σ; `word` changes only in its pattern; the `if` case uses the weakened `LiteralTypingSound` | ~30 lines |
| `defaultGamma_primitivesWellFormed` (Progress:334-537) | `defaultGamma_int_pair`, `_bool_pair` (:300-325) and `literal_stack` generalised to "top `k` literals over any `rest` typed at `σ "ρ"`". Every existing delta already keeps `rest` (`addIntDelta` matches `… :: rest`). The 25 bullets (33 with text) keep their shape | ~100 edited |
| `RegistryProgress.lean` (226 lines) | `stackTyping_transfer` (:34-49) needs `baseOnly`, and `σ "ρ"` may hold quotations, so a whole-stack transfer is false. Replace it with `stackTyping_split : StackTyping γ D s (pushAll base ts) → ∃ args rest, s = args ++ rest ∧ ArgsTyping γ D args ts ∧ StackTyping γ D rest base`, transfer only the base-typed `args`, and reuse `rest` | ~80 |
| `int64Gamma_progress`, `defaultGamma_typeSafety` (Progress:538) | statements unchanged | ~0 |
| `backward_adequacy` (Linearity:2430), `many_annotated_*` | patterns only | ~15 |
| `finite_trace_at_most_once`, `exact_once_*` (Linearity:1933, 2003, 2123), CostInvariance | no typing premise | 0 |
| `programTyping_has_kernel_effect_boundary` (KM:615+) | records `spec.input/output` as today | ~5 |

**Total for PR-1:** about 600 lines.

**Records.** `statementDigest` (`ProofRecords.lean:310`) hashes the
transitive closure of the constants a statement uses. The 10 contracts
are stated over `Runs`/`step`/`int64Gamma`, not `AtomTyping`, so PR-1
should leave `records.json` unchanged. Confirm with
`update_proof_records.py --check`; if the check fails, regenerate.

### 1.6 Tests (`FirthTest.lean`) and spec text

Tests, as derivations:

- `1 2 3 prim +` (σ "ρ" := `ρ·Int`);
- a word called under a deeper stack;
- a recursive word;
- `5 1 quote call`.

The planted ill-typed program `true 1 prim addInt` has a proof that it
has no derivation. `rcases` on the `prim` premise gives
`snoc (snoc (σ ρ) int) int = snoc (snoc S bool) int`, refuted by
`injection` and `BaseType` distinctness.

Spec (`files/firth-kernel-spec-draft.md`), in the same PR:

- (PRIM) becomes `π : ∀ρ. Σ₁ → Σ₂ ∈ Γ ⟹ Γ;D ⊢ prim π : (Σ₁ → Σ₂)[ρ := Σ]`.
- (QUOTE) reads "for any Σ'".
- The partial-primitive fault erratum goes into progress.

The decision amendment for (QUOTE) goes in the same PR.

---

## 2. The data model (PR-4 introduces the types, PR-5 makes them recursive)

### 2.1 New leaf module `src/interpreter/Firth/Data.lean`

`Interpreter.lean` and `compiler/Firth/Target.lean` both import this
module. The compiler already imports `Firth.*` (`LoweringCorrect.lean:1`).

```lean
namespace Firth.Data

inductive DataType where
  | int | bool | unit | text
  | seq (element : DataType)
  | named (name : String)            -- a declared type; generic instances arrive monomorphised
  deriving BEq, DecidableEq, Repr, Hashable    -- plain (not nested) recursion: deriving works

/-- A data value: an immutable tree, always `many`, never a quotation or linear value. -/
inductive Literal where
  | int (value : Int) | bool (value : Bool) | unit
  | text (bytes : List UInt8)
  | seq (element : DataType) (items : List Literal)        -- element type carried
  | node (type : String) (case : Nat) (fields : List Literal)
  deriving Repr

-- Lean 4.30 refuses derived DecidableEq on nested inductives; write it by
-- mutual structural recursion (~50 lines), reducible so `decide` works.
mutual
  def Literal.decEq : (a b : Literal) → Decidable (a = b)
  def Literal.decEqList : (a b : List Literal) → Decidable (a = b)
end
instance : DecidableEq Literal := Literal.decEq
instance : BEq Literal := instBEqOfDecidableEq   -- lawful

structure CaseDecl where name : String; fields : List (String × DataType)   -- names for host JSON
structure TypeDecl where name : String; cases : List CaseDecl
abbrev Decls := List TypeDecl
def Decls.fields? (ds : Decls) (n : String) (c : Nat) : Option (List DataType) :=
  (ds.find? (·.name == n)).bind fun d => d.cases[c]?.map (·.fields.map (·.2))
def Decls.caseCount (ds : Decls) (n : String) : Nat := ((ds.find? (·.name == n)).map (·.cases.length)).getD 0
def DataType.WellFormed (ds : Decls) : DataType → Bool
  | .seq t => t.WellFormed ds | .named n => (ds.find? (·.name == n)).isSome | _ => true

mutual
  def Literal.typeIn (ds : Decls) : Literal → Option DataType
    | .int _ => some .int | .bool _ => some .bool | .unit => some .unit | .text _ => some .text
    | .seq t xs => if t.WellFormed ds && Literal.allTyped ds t xs then some (.seq t) else none
    | .node n c fs => (ds.fields? n c).bind fun ts =>
        if Literal.fieldsTyped ds ts fs then some (.named n) else none
  def Literal.allTyped (ds : Decls) (t : DataType) : List Literal → Bool
    | [] => true | x :: xs => (Literal.typeIn ds x == some t) && Literal.allTyped ds t xs
  def Literal.fieldsTyped (ds : Decls) : List DataType → List Literal → Bool
    | [], [] => true
    | t :: ts, x :: xs => (Literal.typeIn ds x == some t) && Literal.fieldsTyped ds ts xs
    | _, _ => false
end
```

Value typing is a function, because a value carries its element type,
type name and case. An empty sequence has one type. Each value has one
representation, so `eq[T]` is `decide (l = r)`.

### 2.2 `Interpreter.lean`

```lean
export Firth.Data (Literal DataType Decls)
inductive BaseType where
  | data (type : DataType)
  | world
  deriving BEq, DecidableEq, Repr
-- permanent spellings, so `.base .int .many` and patterns keep compiling:
@[match_pattern] abbrev BaseType.int  : BaseType := .data .int
@[match_pattern] abbrev BaseType.bool : BaseType := .data .bool
@[match_pattern] abbrev BaseType.unit : BaseType := .data .unit
@[match_pattern] abbrev BaseType.text : BaseType := .data .text
@[match_pattern] abbrev BaseType.intSeq  : BaseType := .data (.seq .int)
@[match_pattern] abbrev BaseType.boolSeq : BaseType := .data (.seq .bool)
-- compatibility constructors for proofs (definitions, not constructors):
def Literal.intSeq  (xs : List Int)  : Literal := .seq .int  (xs.map .int)
def Literal.boolSeq (xs : List Bool) : Literal := .seq .bool (xs.map .bool)
@[simp] theorem Literal.intSeq_inj : Literal.intSeq a = Literal.intSeq b ↔ a = b
@[simp] theorem Literal.intSeq_ne_int : Literal.intSeq a ≠ .int n   -- and _bool, boolSeq variants
```

- `World` cannot occur inside data, by construction. This settles the two
  designs' disagreement: in Design 1, `Seq World` was a type and every
  lemma needed an `isData` guard.
- `literalUsage _ = .many` (`Interpreter.lean:120`) is unchanged, and so
  is `ValueTyping.literal`.
- `step`'s S-LIT check `(γ.literalType l).isSome` (:395) leaves an
  ill-typed data literal stuck, as an unknown literal is today.

### 2.3 Γ from declarations

```lean
def standardGamma (ds : Decls) : Gamma :=
  { literalType := fun l => (l.typeIn ds).map .data, primitive := familySpec ds }
abbrev Firth.Logic.int64Gamma : Gamma := standardGamma []   -- the name all 10 contracts cite
```

- `Gamma` keeps its two fields, so the generic metatheory keeps its
  signature.
- No well-formedness premise on `ds` is needed: an undeclared name is an
  uninhabited type.
- The declarations travel with the program:
  - elaborator output JSON `"types"`;
  - the compile request;
  - the image's declarations section;
  - the reference runner's request.

---

## 3. Primitive key and families (PR-4)

### 3.1 Key

```lean
inductive IntOp  | add | sub | mul | div | mod                      deriving DecidableEq, Repr
inductive CmpOp  | lt | le | gt | ge                                deriving DecidableEq, Repr
inductive SeqOp  | empty | len | at | set | push | slice | concat    deriving DecidableEq, Repr
inductive TextOp | len | at | slice | concat | lt | toBytes | fromBytes deriving DecidableEq, Repr
inductive NodeOp | make | get (field : Nat) | put (field : Nat)     deriving DecidableEq, Repr
inductive WorldOp | make | consume                                  deriving DecidableEq, Repr  -- line 5 extends

inductive PrimKey where
  | int (op : IntOp) | cmp (op : CmpOp) | and | or | not
  | eq (type : DataType)                    -- structural equality; `=` is eq[Int], `text.eq` is eq[Text]
  | seq (op : SeqOp) (element : DataType)
  | text (op : TextOp)
  | node (op : NodeOp) (type : String) (case : Nat)
  | caseOf (type : String)
  | world (op : WorldOp)
  | named (name : String)  -- never admitted by standardGamma, refused by the compiler; for
                           -- elaborator test environments (FirthErasureTest "consume", "wide")
                           -- and the refused `Firth.Agent.worldPrimitives`
  deriving DecidableEq, Repr
abbrev Prim := PrimKey
```

There is one key per operation:

- `eqInt` becomes `eq .int`;
- the text PR's `textEq` becomes `eq .text`;
- `intSeqAt` becomes `seq .at .int`.

### 3.2 Framed `PrimitiveSpec`

```lean
structure PrimitiveSpec where
  inputs  : List ValueType                 -- top first, row-free
  outputs : List ValueType                 -- top first, row-free
  run     : List Value → Option (List Value)   -- arguments top first
  faults  : Bool := false
def StackType.pushAll (base : StackType) : List ValueType → StackType
  | [] => base | t :: ts => .snoc (pushAll base ts) t
def PrimitiveSpec.input  (s) : StackType := .pushAll (.row "ρ") s.inputs
def PrimitiveSpec.output (s) : StackType := .pushAll (.row "ρ") s.outputs
def splitTop : Nat → Stack → Option (Stack × Stack)          -- structural: `rfl` works on symbolic tails
  | 0, st => some ([], st) | n+1, v :: st => (splitTop n st).map fun (a, r) => (v :: a, r) | _+1, [] => none
def PrimitiveSpec.delta (s) (st : Stack) : Option Stack :=
  (splitTop s.inputs.length st).bind fun (args, rest) => (s.run args).map (· ++ rest)
```

- `step` (:390-397) stays textually the same: `specification.delta stack`
  resolves to the def.
- (S-PRIM) now matches the spec's `⟨V V_args ∣ prim π⟩ → ⟨V V_results⟩`
  literally.
- `ValueType.RowFree` is a decidable predicate.
- One library theorem replaces every per-registry framing argument:

```lean
structure PrimitiveSpec.Sound (γ D) (s : PrimitiveSpec) : Prop where
  rowFree  : (s.inputs ++ s.outputs).all ValueType.rowFree
  preserve : ∀ args res, ArgsTyping γ D args s.inputs → s.run args = some res → ArgsTyping γ D res s.outputs
  total    : s.faults = false → ∀ args, ArgsTyping γ D args s.inputs → (s.run args).isSome
theorem primitivesWellFormed_of_sound :
  (∀ k s, γ.primitive k = some s → s.Sound γ D) → PrimitivesWellFormed γ D
  -- via stackTyping_split (§1.5) and `subst` identity on row-free types
```

**Data families as one shape:**

```lean
structure DataPrim (ds : Decls) where
  inputs outputs : List DataType
  eval   : List Literal → Option (List Literal)
  faults : Bool
  typed  : ∀ a r, Literal.listTyped ds a inputs → eval a = some r → Literal.listTyped ds r outputs
  total  : faults = false → ∀ a, Literal.listTyped ds a inputs → (eval a).isSome
def DataPrim.toSpec : DataPrim ds → PrimitiveSpec   -- `.base (.data t) .many`; run via `.literal`
theorem DataPrim.sound (p : DataPrim ds) : p.toSpec.Sound (standardGamma ds) D   -- once
def familySpec (ds : Decls) : PrimKey → Option PrimitiveSpec   -- one arm per constructor
```

- `int` ops are i64-checked, as `checkedIntDelta`/`checkedDivDelta`
  (`ProgramLogic.lean:358-375`) are today.
- `seq .len`, `text .len` and `caseOf` return an Int checked to be below
  2^63 (section 7).
- World ops keep today's deltas (`makeWorld`/`consumeWorld`) as
  hand-written specs.

**Family table.** Arguments are top-first. `T` is a data type well-formed
in `ds`.

| Key | ins → outs | faults |
|---|---|---|
| `seq .empty T` | `[] → [Seq T]` | no |
| `seq .len T` | `[Seq T] → [Int]` | yes (length ≥ 2^63, section 7) |
| `seq .at T` | `[Int, Seq T] → [T]` | yes (range) |
| `seq .set T` | `[T, Int, Seq T] → [Seq T]` | yes (range) |
| `seq .push T` | `[T, Seq T] → [Seq T]` | no |
| `seq .slice T` | `[Int, Int, Seq T] → [Seq T]` | yes (range or order, as `text.slice`) |
| `seq .concat T` | `[Seq T, Seq T] → [Seq T]` | no |
| `eq T` | `[T, T] → [Bool]` | no |
| `node .make n c` | fields of case `c`, last field on top → `[n]` | no |
| `caseOf n` | `[n] → [Int]` | no |
| `node (.get i) n c` | `[n] → [field i]` | iff `ds.caseCount n > 1` (wrong case); a record never faults |
| `node (.put i) n c` | `[field i, n] → [n]` | same |

At run time, `eval` reads element types off the values. It uses the key's
type argument only to build from nothing: `seq.empty[T]` gives
`.seq T []`, and `node.make` takes its arity from `ds`.

### 3.3 Canonical spelling

There is one spelling for JSON, diagnostics and the target wire.

```
key ::= "int." ("add"|"sub"|"mul"|"div"|"mod") | "cmp." ("lt"|"le"|"gt"|"ge")
      | "bool.and" | "bool.or" | "bool.not" | "eq[" T "]" | "seq." sop "[" T "]"
      | "text." top | "node.make[" N "," c "]" | "node.get[" N "," c "," i "]"
      | "node.put[" N "," c "," i "]" | "node.case[" N "]" | "world." wop
T   ::= "Int" | "Bool" | "Unit" | "Text" | "Seq(" T ")" | "@" N
```

- `PrimKey.render` and `PrimKey.parse` live in `Data.lean`, with a Rust
  mirror. There are `#guard` round trips, plus a planted non-canonical
  spelling `seq.at[ Int]` that is refused.
- The VM refuses an operand unless `render (parse s) = s`.
- Lean proofs never parse, so no parse theorem is needed.
- `named` has no spelling: the compiler refuses it.

**Decision: rename the existing primitives** (`addInt` becomes `int.add`).
This follows Design 2 and goes against Design 1, which rendered existing
primitives under their kernel names to keep scalar body digests.

- Rejected option and its cost: two lexical schemes in both parsers for
  ever, against a one-time regeneration of exports, records and
  `kernel.tsv`.
- Sequence and text keys change their target names in either design, so
  the saving was partial.
- The target registry goes from version 8 to 9 (`target-spec.md:120`).

### 3.4 What the families replace

| Today | Becomes |
|---|---|
| `defaultGamma` string match (`Interpreter.lean:299-365`, plus 8 text arms) | `familySpec ds` |
| `defaultGamma`, `adapterGamma` (`FirthReferenceRun.lean:131`), `int64Gamma` (`ProgramLogic.lean:397`), `ReferenceRegistry`, `Int64Checked`, `int64Delta` | one `standardGamma ds`, checked. Needs section 7's checked reference runner first (PR-3). Fallback in §9 |
| `defaultGamma_primitivesWellFormed`, `RegistryProgress.lean` transfer machinery | `standardGamma_wellFormed ds` by `cases k` and `DataPrim.sound` (~80 lines) |
| `PrimitiveStackContract`, 25 constructors (`Linearity.lean:361-465`; only ever a field, :500) | `| literals (hargs : ∀ v ∈ args, v.isLiteral) (hres : ∀ v ∈ res, v.isLiteral) : PSC k (args ++ rest) (res ++ rest)` plus the two world constructors |
| `examplePrimitiveTagLift_*` (`FirthTest.lean:415-~1960`), `literalPrimitiveTagLift` (:1324), `testPolicy` (:8-15) | `dataPrimitiveTagLift` in `Linearity.lean` (generalised over γ and policy); `standardPolicy`; `standardGamma_primitiveTagLift ds : ∀ k, PrimitiveTagLift standardPolicy (standardGamma ds) k` by `cases k` (~150 lines) |
| `surfacePrimitives : List (String × String)` (:370-378) | elaborator `List (String × SurfacePrim)`, where `SurfacePrim := key PrimKey \| seq SeqOp \| eq` |
| `CostTable.primitive : String → Nat` | `PrimKey → Nat`; `defaultCosts` unchanged |

**Surface resolution.**

- Fixed spellings: `+` resolves to `.int .add`, `seq-int.at` to
  `.seq .at .int`, `text.eq` to `.eq .text`.
- Generic spellings (`seq.at`, `eq`) need types (line 4, then PR-7).
- Kernel programs and `src/exports` carry keys. Today they carry surface
  names such as `.prim "<"` (`src/exports/Stdlib/Core.lean:111`), which
  `adapterGamma` resolves.

---

## 4. `Seq Int`, `Seq Bool` and the recorded proofs

- **Meaning.**
  - `prim seq-int.at` is `seq.at[Int]`, whose `eval` is `elementAt?` on
    the items: the same function as `intSeqAtDelta` once the items are
    `.int`.
  - The 12 lemmas `runs_intSeq_*` and `runs_boolSeq_*`
    (`ProgramLogic.lean:542-637`) keep their names and statements over
    `Literal.intSeq`. Each is re-proved through one `runs_seq_*` family
    lemma (~120 lines).
- **`src/proofs` edits:**
  - hand-written atoms `SumTo.lean:80-81` (`.prim "-"`, `"+"`) and
    `Allocate.lean:146` (`"seq-int.at"`), all in PR-4;
  - `registry_prim`/`adapter_prim` (`ProgramLogic.lean:450-465`), which
    become `familySpec` lookups by `rfl`.
- `Allocate.lean` (565 lines, 21 `intSeq` uses) and `DupScan.lean` (530
  lines, 23 uses) keep `Literal.intSeq xs`. Constructor injectivity and
  distinctness come from the simp lemmas in §2.2. Estimated 50-120 lines
  edited, in PR-5.
- **Digests.**
  - PR-4 moves every body digest (new names) and every statement digest
    (exports change from strings to keys).
  - PR-5 moves the digests of words that hold a sequence literal (new
    tag).
  - Each time, regenerate in the AGENTS.md order: `lake build`, kernel
    exports, inventory spec corpus, `lake build`, proof records, then
    `firthVmFixtures` for `kernel.tsv`.
  - No contract text changes and none is dropped (section 10). The PR
    does not merge until all 10 records re-verify.

---

## 5. Compiler and Lean target (PR-4 keys, PR-5 data)

### 5.1 Target algebra

`Target.lean:26-58`: append one value constructor. Tags 0-5 and all
opcodes keep their numbers.

```lean
| data (value : Firth.Data.Literal)   -- tag 6: unit, text, sequences, nodes; never a bare int/bool
-- Instruction.prim (key : Firth.Data.PrimKey)  -- opcode 12; wire operand is `render key`
```

- This follows Design 2 and goes against Design 1, which had
  `Value.seq`/`Value.node` nested in the target's mutual block.
- Reason: `eq`, typing and the family `eval` then exist once, on `Literal`,
  with a real `DecidableEq`. Target functions over the nested mutual
  `Value` are `partial` and opaque to proofs.
- **Canonical encoding of tag 6:** a kind byte, then:
  - 0 int (zig-zag);
  - 1 bool;
  - 2 unit;
  - 3 text (length-prefixed bytes);
  - 4 seq (type code, LEB128 count, items);
  - 5 node (string, case, count, fields).
- **Type codes:** Int 0, Bool 1, Unit 2, Text 3, Seq 4 followed by T,
  Named 5 followed by a string.
- Text moves from `primitiveValue textTag` (text PR) to `.data (.text _)`.
  Then a text has one encoding at top level and nested, and `seq.at[Text]`
  needs no conversion.
- Registry tags 2, 3 and 4 are no longer emitted.
- `target-spec.md` §2 and §7 are amended in PR-5 (registry version 10).
  This is a change to the frozen target algebra, covered by line 7 of the
  decision.

### 5.2 Lowering and semantics

- **`lowerLiteral`** (`Lowering.lean:164`):
  - `.int` and `.bool` are unchanged;
  - any other literal lowers to `.data l` iff `l.InInt64` (every nested
    int in i64) and `(l.typeIn ds).isSome`, and is refused otherwise.
- **`targetPrimitive`** (:144) becomes `k ↦ if k is .named then refuse
  else ok k`.
- **`TargetSemantics`:**
  - `isLiteral (.data l) = l.InInt64 && (l.typeIn ds).isSome && !l.isScalar`,
    where `ds` comes from the image;
  - `linearValue (.data _) = false`.
- **Data-family deltas by transport:**
  `familyDelta ds k vs := (vs.mapM toLiteral?).bind (DataPrim.eval ·) |>.map (·.map ofLiteral)`.
  - `toLiteral?` maps `.int n` to `.int n`, `.bool b` to `.bool b`, and
    `.data l` to `l`.
  - `ofLiteral` maps scalars back to `.int`/`.bool`, and anything else to
    `.data`.
  - The data `agree` lemmas are then near-definitional.
  - The Lean target semantics shares `eval` with the interpreter. A bug in
    `eval` is therefore shared by both Lean semantics. The Rust VM is
    independent, and the examples carry hand-written expected results
    (rule 10).
- **`ValRel`** (`LoweringCorrect.lean:36-45`): `intSeq` and `boolSeq` are
  replaced by
  `| data {l} : l.InInt64 → l.isScalar = false → ValRel M (.literal l) (.data l)`.
- **`CodeRel.prim`**:
  `k.lowerable → (standardGamma M.decls).primitive k ≠ none → CodeRel … (.prim k :: c) (.cons (.prim k) p)`.
  - `M` becomes `structure LowerEnv := (names : List (String × String)) (decls : Decls)`.
  - The `Reach`/`istep` notations (`LoweringSimulation.lean:107-108`)
    move from `int64Gamma` to `standardGamma M.decls`.
  - `compileWords_correct` (:924) gains `ds` and keeps its shape.
- **Agreement.**
  - `prim_agree` becomes `cases k`, with one lemma per family constructor
    (about 11), replacing the 23 in `LoweringPrimitives.lean:118-419`.
  - `int`, `cmp` and `bool` keep today's simp proofs, folded by
    `cases op`.
- **Exceptions.**
  - `LenOverflow` (`LoweringPrimitives.lean:36`) goes once `len` is checked
    (section 7, PR-3).
  - The 256-frame bound stays until section 6 makes it a parameter.
  - Data adds no exception.

---

## 6. VM (PR-4 keys, PR-5 data)

```rust
pub enum Value { Int(i64), Bool(bool), Bytes(Vec<u8>), Quotation(Quotation),
                 PrimitiveValue { tag: u64, bytes: Vec<u8> }, World,
                 Data(Data) }                                   // appended, tag 6
pub enum Data { Unit, Text(Arc<[u8]>), Seq(Arc<SeqData>), Node(Arc<NodeData>) }
pub enum SeqData { Ints(Vec<i64>), Bools(Vec<bool>), Values { elem: DataType, items: Vec<Item> } }
pub enum Item { Int(i64), Bool(bool), Data(Data) }
pub struct NodeData { pub ty: TypeId, pub case: u32, pub fields: Vec<Item> }
pub enum DataType { Int, Bool, Unit, Text, Seq(Box<DataType>), Named(TypeId) }
```

**`Arc`, not `Rc`.** Design 2's `Rc` is a defect:

- `ImageStore` is `Arc<RwLock<ImageState>>` (`image_types.rs:157`);
- the image holds literal values;
- `tests_image_concurrency.rs` shares images across threads (`thread::spawn`);
- the production executor already uses `alloc::sync::Arc`
  (`production.rs:207, 217` on #266).

`alloc::sync::Arc` keeps `no_std`.

Representation:

- `Ints` and `Bools` are packed exactly when `elem` is Int or Bool. So
  each value has one representation and derived `PartialEq` is
  structural. Encoding and JSON go through the item view.
- Handlers take operands by move and use `Arc::make_mut`: O(1) when held
  once.
- `ProdSlot` gains `Data(Data)`.
- Keys are parsed and resolved once at image load. `TypeId` indexes the
  image's declarations section.
- `PrimitiveDefinition`'s fixed arity becomes `arity(&decls, key)`.

Admission:

- `PUSH_LITERAL .data` is checked against the declarations, matching Lean
  `isLiteral`.
- The declarations section is covered by the image digest.

`Drop`, `PartialEq`, encode and JSON render must be iterative, with an
explicit stack. They are tested with a planted million-deep cons list.

**Host JSON** (carries `todo.host-record-values`):

- a top-level `Seq Int` stays an array of numbers;
- general data is decoded against the entry word's declared input types;
- nodes are objects by field and case name (field names come from
  `CaseDecl`).

Malformed shapes give stable errors, each with a test:

- a missing or extra field;
- a wrong type;
- an unknown case;
- a would-be `World` or `Bytes` value.

**`kernel.tsv`** (rendered by `FirthVmFixtures.lean:7-40`) gains value
syntax and these rows:

- each sequence family at Int, Bool, Text and Seq(Int);
- `eq` on nested data;
- `set` on a shared value (must not alias);
- `node.get` on the wrong case (fault);
- the empty sequence of a named type.

---

## 7. Pull requests, in order

| PR | Content | Needs | Green alone because | Acceptance checks |
|---|---|---|---|---|
| **PR-1 Row instantiation** | §1 in full: `subst`, three rules, substitution theorem, σ premises, weakened `LiteralTypingSound`, `RegistryProgress` split, tests, spec errata (PRIM, QUOTE, faults), decision §3 amendment for QUOTE | #265 (pins); rebase over text if it lands first (8 more bullets, same helper) | `step`, `Gamma`, `PrimitiveSpec` untouched; compiler, VM and exports unchanged | `lake build && lake test`; `check_zero_admit.py`; axiom audit; all `--check` pin scripts unchanged; tests of §1.6, including the no-derivation proof |
| **PR-2 S1 row** | roadmap S1 status/gap text only (rule 1) | PR-1 | docs | reviewer checks evidence against S1 as written |
| **PR-3 Section 7** (not this topic; prerequisite) | reference runner on the checked registry; checked `seq-*.len`/`text.len`; refuse out-of-range literals and starting values; allocator contracts' 2^63 precondition and S5 sentence; `LenOverflow` removed from `compileWords_correct` and claims | owner to be named (open question 1) | existing proofs re-run | records re-verify; S5 status cell unchanged |
| **PR-4 Keys and framed Γ** | `Data.lean` with `DataType`, `PrimKey`, render/parse; `BaseType` split with aliases; framed `PrimitiveSpec`, `Sound`, `DataPrim`; `familySpec []` over today's 33 instances (`seq` admitted only at `.int`/`.bool`, `Literal` still flat with `intSeq`/`boolSeq` constructors); one `standardGamma`; generic tag lift in `Linearity`; FirthTest per-primitive lifts deleted; elaborator table; exports/JSON carry keys; target `Instruction.prim` key, per-family `agree`; Rust `PrimKey` parser and registry rename; regenerate exports, records, `kernel.tsv`; registry v9 | PR-1, PR-3, text, #266 | same semantics, names move | all of PR-1's checks; `check_kernel_fixtures.sh`; `cargo test`; `check_programs.py`; planted non-canonical key refused; a planted wrong `familySpec` arm (swapped `sub`) caught by a hand-written expected result |
| **PR-5 Generic sequences and nested data** | nested `Literal` + `decEq`; `typeIn`; `Literal.intSeq` as def + simp lemmas; `seq.*` at every T, `eq[T]`, `slice`, `concat`; `src/proofs` edits; target tag 6 (Seq Int/Bool/Text moved), `ValRel.data`, `familyDelta` by transport; VM `Data` with `Arc`, iterative traversals; typed host JSON for sequences; examples (a sequence of sequences, a sequence of texts) with hand-written expected outputs; planted bugs (mutated `typeIn` accepting a mixed sequence; VM `set` that aliases); registry v10, `target-spec.md` amendment | PR-4 | kernel-level examples run without surface syntax | as PR-4, plus the examples agree on VM and reference against hand-written outputs; the deep-list test |
| **PR-6 Declared types** | `Decls` in requests, image, reference and VM; `node.make/get/put`, `caseOf`; `LowerEnv.decls` in the simulation; host JSON for nodes by field and case name with the malformed-data tests; a tree built from kernel constructors (kernel JSON program, VM and reference, plus a Lean test); planted bug (`get` on the wrong case does not fault) | PR-5 | line 9 builds surface `data`/`match` on it | as PR-5 |
| **PR-7 Surface generic primitives** | `Seq T` source types; `prim seq.at` / `eq` resolved after `StackEffect.check`; `seq.empty` from the expected type or `seq.empty[T]`; `firth.type.ambiguous-primitive` | PR-5, line 4 | elaborator only | every program that checks today still checks; S7 reference programs green |

PR-1 can run now, in parallel with text, I/O and the executor. PR-4 is
the largest: about 1,200 lines added and 2,500 deleted.

---

## 8. Theorem list and effort

| Item | Status | Effort |
|---|---|---|
| `ValueTyping/AtomTyping/ProgramTyping.subst`, `subst_comp`, `usage_subst`, `pickAt_subst`, `rollAt_subst`, `word_rule_closed` | new | ~250 lines, low-medium (precedent KM:560-612) |
| `preservation`, `progress` | 3 + 2 cases edited | ~90 |
| `defaultGamma_primitivesWellFormed`, `int64Gamma_primitivesWellFormed`, `int64Gamma_progress` | PR-1 generalised; PR-4 replaced by `standardGamma_wellFormed` | ~180 then ~80 |
| `primitivesWellFormed_of_sound`, `stackTyping_split`, `DataPrim.sound` | new | ~150 |
| per-family `typed`/`total` (seq ×7, eq, node ×3, caseOf, int/cmp/bool/text/world) | new | ~300 |
| `dataPrimitiveTagLift`, `standardGamma_primitiveTagLift`; `backward_adequacy` | new / patterns | ~150 / ~15 |
| `Literal.decEq`, `typeIn` lemmas (`allTyped_get`, `allTyped_set`, `allTyped_append`, `allTyped_take/drop`) | new | ~150, medium (nested recursion) |
| 12 `runs_intSeq/boolSeq_*` | restated | ~120 |
| `Allocate`, `DupScan` | edited | 50-120 |
| `ValRel.data`, ~11 `agree_*`, `prim_agree`, `LowerEnv` threading, `compileWords_correct` | replaced / edited | ~500 |
| `step_deterministic`, `finite_trace_at_most_once`, `exact_once_*`, CostInvariance | unchanged | 0 |

---

## 9. Risks and fallbacks

1. **The (QUOTE) amendment is refused.** There is no sound alternative
   (§0.1). Escalate; do not restrict words to quote-free bodies.
2. **The mutual substitution theorem fails the structural check.** Fall
   back to `AtomTyping.rec` with explicit motives, or to an auxiliary
   sized predicate.
3. **Nested `List Literal` (`decEq`, `typeIn`, the lemmas) misbehaves in
   4.30.** Fall back to the repository's idiom: mutual `Literal`/`LiteralList`
   with derived `DecidableEq`, `toList`/`ofList` and their simp round
   trips (+~150 lines).
4. **`Literal.intSeq` as a def breaks `runs_atom` unification or simp
   normal forms in `Allocate`/`DupScan`.** Fall back to `@[irreducible]`
   with an equation lemma. Worst case, restate those files' internal
   lemmas over `List Int` and convert at the contract boundary. Never drop
   a contract.
5. **`rfl` evaluation through `splitTop`/`run` stalls on symbolic tails.**
   Keep `splitTop` structural (above) and avoid `List.mapM` in `run`; use
   a structural `asLiterals`.
6. **PR-3 (section 7) has no owner or lags.** Fallback: `familySpec
   (checked : Bool)`, with `standardGamma` checked and an unchecked
   `referenceGamma` for the reference runner until PR-3 lands; then the
   flag is deleted. This costs a transfer lemma like today's
   `ReferenceRegistry`.
7. **The compiler `agree_*` simp sets time out on `ValRel.data`.** The
   transport definition of `familyDelta` makes the data cases
   definitional. If the scalar cases slow, use per-family inversions.
8. **The VM's native stack overflows on deep values.** Iterative
   traversals, with the million-deep test.
9. **R4 is unmet because locals copy** (§0.3). That is outside this line:
   erasure must `ROLL` at a local's last use.
10. **Data holding quotations later** (`todo.data-holding-quotations`). If
    accepted, `Literal` moves into the `Atom`/`Program`/`Value` mutual
    block, value typing stops being a function for quotation items, and
    tag 6 cannot carry them (a new tag is needed). Not pre-paid; the cost
    is stated so the decision can weigh it.

---

## 10. Open questions for the coordinator

1. Who owns section 7 (PR-3)? It is in the decision but on no work-order
   line, and no todo carries it. PR-4 assumes it, or takes fallback 6.
2. Approve the (QUOTE) amendment to section 3 (§0.1), recorded under the
   delegation in PR-1.
3. Confirm that `unpack` is not a primitive (§0.2): `R.unpack` lowers to
   `get`s.
4. Confirm renaming every target primitive (`addInt` to `int.add`,
   registry v9). The alternative keeps scalar body digests at the cost of
   two naming schemes.
5. Who owns R4's last-use `ROLL` in erasure (§0.3)? Line 8 or the executor
   line?
6. `ProofRecords.allowedGammas` (`ProofRecords.lean:83`) is name-based.
   Records for programs with declarations need `standardGamma ds` with a
   named `ds` constant. Defer until the first such record?

---

## 11. Not verified

- Lean 4.30's behaviour on mutual structural `decEq` and `typeIn` over
  nested `List Literal`. Derived `DecidableEq` for nested types is refused
  (per Design 2's reading of `Deriving/DecEq.lean:211`); I did not read it
  myself.
- That the 10 statement digests do not reach `AtomTyping`. Inferred from
  `statementDigest` hashing the used-constant closure; not run.
- The text PR's final shape. It is uncommitted work in progress: Literal
  and target `textTag 4` were read, the rest was not.
- The production executor's final `ProdSlot` (#266 under review).
- Line 4's type-tree API, so PR-7 is a sketch.
- Effort figures. None was measured.
