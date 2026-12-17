# Elaborator design: type trees, quotation types in effects, generic words, data and `match`

Work-order lines 4, 8 and 9 (`dec.real-software-direction` §5, §8). This is a synthesis of two
designs, checked against `main` at `5a43f0e` (`src/` is the same as at `df11e2c`). The elaborator
is changed in place. Erasure still runs before typing and is still told nothing about types. A
post-check step resolves type arguments, and the result is checked again.

Assumed to land first, as the task says: SMT archived (#265, with `governedProofModules` and
`Refinement.lean` gone), Text in Γ, the production executor, and the `firth` command. The
line-7 data work (`scratchpad/design/data.md`: `Firth.Data.DataType`, `PrimKey`, `Decls`,
`node.make/get/put`, `caseOf`) is a design, not code. Every dependency on it is marked **[L7]**.

---

## 0. What was checked, and corrections to the input designs

Verified by reading:

- `TypeExpr { name : String … }` is at `Parser.lean:119-124`. `parseType`'s `Seq` special case
  is at `:455-473`.
- `parseStackEffect.collect` stops at the first `)` and does not count nesting (`:529-533`).
- `AType.base name usage` is at `StackEffect.lean:20-30`. Base types are compared by string
  equality at `:271-273`.
- `stackFromItems` builds only `.base type.name` (`:689-711`).
- `unifyUsage` has no subsumption: `.many` against `.linear` fails with
  `firth.linearity.usage-mismatch` (`:225-246`).
- A quotation literal's usage is `programUsage body` (`:445-452`): `many` unless it holds a
  linear value.
- Erasure:
  - `Signature` holds only usages and two flags (`Erasure.lean:17-27`).
  - `initialState` gives an input only its usage (`:677-680`).
  - `applySignature` refuses an input where the signature says `many` and the actual value is
    `linear` (`:665-669`).
  - The `quotation` rule seeds a body with `List.replicate seedCount {usage := .many}`
    (`:1259-1268`).
  - `closeQuotation` turns a capturing quotation into
    `x quote y quote compose [ locals {x y} {…} ] compose` (`:895-904`).
  - `dipWrap` is at `:1163-1166`, `raise`/`beneath` at `:1235-1253`, and
    `eraseSubjectWithProof` at `:1484`. The `beneath` fast path is at `:1500-1510`.
  - `erase_sound_under`/`erase_sound` are at `:1834-1851`. They are relational:
    `ErasesTo := ∃ env effect, …` at `:1322`.
- Pipeline and compiler:
  - `signatureOfEffect` derives erasure signatures syntactically (`Pipeline.lean:112-117`).
  - `check` is also called by the compiler's recheck (`Lowering.lean:291`), which rebuilds
    `AType.base name` from target names (`:256-266`).
  - `mangle` is injective over all bytes (`Lowering.lean:114-135`).
  - Word names cannot contain `[`, `]`, `,` or `(` (`Parser.lean:225-233`). Row names are
    `ρ…` (`:234-237`).
  - There is one program-level entry point, `Imports.elaborateProgram` (`Imports.lean:169`). Its
    only product caller is `ElaboratorDiagnostics.lean:1801`. Importers see declarations, not
    checked bodies (`importedWords`, `:151-159`).
  - The `lean_repr` field of the diagnostic envelope is the derived `repr` of `AStack`
    (`agent/Firth/Agent/ElaboratorDiagnostics.lean:41, :1331`). S7 run logs show it to authors
    (`eval/s7/runs/2026-09-27-pr113/haiku-firth/repair-1.md:107`).
- Kernel semantics:
  - `S-DIP` then pushes the saved value back with an administrative `push v`
    (`files/firth-kernel-spec-draft.md:195`).
  - In `Interpreter.step`, `push v` is a step with κ cost 0 (`Interpreter.lean:398-403`).
  - `runs_dip` counts `steps + 2` and cost `κ(dip) + cost` (`ProgramLogic.lean:261`).
  - `defaultCosts` is 1 per atom (`Interpreter.lean:107`).
- `dec.typed-records-and-variants:379-394` writes match as `V match { c1 [ body1 ] … }`. The arm
  for a case with a payload runs with the payload on top. The decision has no binding syntax.
- New modules must be added to `lakefile.toml` `roots` (line 14 lists the elaborator roots
  explicitly).

Corrections to the inputs. Each changes a conclusion.

1. **Design 1, dip cost.** It counts a `dipWrap` level as 2 steps ("3k extra steps"). Each level
   is 3 *steps*: the quotation, `dip`, and the administrative `push v`. Under `defaultCosts` it
   is 2 κ, because `push` costs 0. So both designs' formulas were half right. §4.3 states steps
   and κ separately.
2. **Design 2, `^linear` quotation parameters.** It says these need "no new machinery". That is
   wrong: an ordinary literal is `many` (`StackEffect.lean:452`), and `unifyUsage` refuses
   `many` against `linear` (`:246`). Design 1's observation holds, so §3.4 makes a `^linear`
   parameter usage-generic.
3. **Both designs, erasure and polymorphic inputs.** Neither handles erasure refusing a linear
   argument for a polymorphic input. A `x:T` input reaches `signatureOfEffect` as `Usage.many`,
   so `applySignature` refuses a `World` argument with `usageMismatch` before typing
   (`Erasure.lean:666-669`). The same holds for a `^linear`-generic parameter given a linear
   literal: no refusal, but it is the mirror case. Fix: `Signature.inputFree` (§3.2).
4. **Design 2, changing the result type of `check`.** That breaks the compiler's recheck
   (`Lowering.lean:291`). Keep `check`; add `checkSites` (Design 1).
5. **Design 1, `match` syntax.** It infers the variant from the arm names and adds a binding form
   `c { x } [ … ]`. Both depart from `dec.typed-records-and-variants:379`. Use `V match { … }`
   with the payload on top, as decided.
6. **Design 1, `match` test primitive.** It uses a case test `V.c? : V -- Bool`. [L7] has
   `caseOf n : [n] → [Int]` and `eq[Int]`, and no Boolean case test (`data.md` §3.2). The
   desugaring uses those.
7. **Design 1, the `@[match_pattern] def AType.base` alias.** It lets `.base _ u` patterns compile
   while silently not matching `Seq Int` (Design 1 lists 12 such sites itself). It is rejected:
   with no alias, every site becomes a compile error and is revisited.
8. **Design 2, a correction of the line-7 design.** Confirmed and passed on: the last use of a
   local is a move, not a `pick`. `demandCopies` makes a copy only when `count > 1`
   (`Erasure.lean:1031-1034`), and `demandProgram` otherwise emits `focusProgram`, which is
   `swap` or `roll` (`:1058-1062`, `:616-620`).

---

## 1. (Line 4) Type trees

### 1.1 Two representations: syntax and checker

Syntax keeps spans and item labels. Diagnostics need both: messages name the parameter, and a
refused argument is reported at its own span. Erasure also needs them, because it reads
quotation shapes from syntax.

New `src/elaborator/Firth/TypeSyntax.lean`, imported by `Parser.lean`. `TypeExpr`, `Usage`,
`Refinement` and `Span` move here or below. The lexer helpers move to `ParserCore.lean` only if
`TypeSyntax` needs to parse; the parser functions themselves stay in `Parser.lean`.

```lean
mutual
  inductive TypeTree where
    | name (name : String) (span : Span)                              -- Int, T, inv.Item
    | app  (head : String) (headSpan : Span) (args : List TypeTree) (span : Span)
    | quotation (input output : List TypeItem) (span : Span)          -- [ ρ2 a:Int -- ρ2 b:Int ]
  inductive TypeItem where
    | row   (name : String) (span : Span)
    | value (label : String) (tree : TypeTree) (usage : Usage) (span : Span)
end
structure TypeExpr where          -- stays a structure, outside the mutual block
  tree : TypeTree
  usage : Usage := .many
  usageWritten : Bool := false
  refinements : List Refinement := []
  span : Span
def TypeTree.render : TypeTree → String   -- "Seq Int", "Option (Seq Int)", "[ a:Int -- b:Int ]"
def TypeExpr.name (t : TypeExpr) : String := t.tree.render     -- display only
```

New `src/elaborator/Firth/Types.lean`, imported by `Erasure.lean` and `StackEffect.lean`. It
keeps the namespace `Firth.Elaborator.StackEffect`, so no use site is renamed. It moves
`Row`/`AUsage`/`AType`/`AStack` out of `StackEffect.lean:8-31`.

```lean
inductive AUsage where
  | many | linear | mvar (id : Nat) | meet (l r : AUsage)
  | param (name : String)            -- rigid usage parameter (§3.4, §5.1)
mutual
  inductive AType where
    | con (name : String) (args : List AType) (usage : AUsage)    -- replaces `base`
    | var (name : String) (usage : AUsage)                       -- rigid type variable (§5)
    | quotation (input output : AStack) (usage : AUsage)
    | mvar (id : Nat) (usage : AUsage)
  inductive AStack where | empty | row (tail : Row) | snoc (rest : AStack) (value : AType)
end
def AType.int  : AType := .con "Int" [] .many
def AType.bool : AType := .con "Bool" [] .many
def AType.seq (e : AType) (u : AUsage := .many) : AType := .con "Seq" [e] u
def AType.ofLegacy (name : String) (u : AUsage) : AType   -- "Seq Int" ↦ .seq .int u; n ↦ .con n [] u
def AType.legacyName? : AType → Option String              -- inverse, on nullary and Seq Int/Bool
def AType.usage : AType → AUsage                           -- replaces usageOf (:303-304)
def AType.withUsage : AType → AUsage → AType
partial def AType.sameShown : AType → AType → Bool  -- equal as renderType prints: usages
                                                   -- compared only as linear-or-not
partial def renderType : AType → String   -- moved from StackEffect.lean:828; parenthesises
                                         -- an argument that has arguments or is a quotation
instance : Repr AType   -- hand-written: `legacyName?` succeeds ⇒ prints
                        -- `Firth.Elaborator.StackEffect.AType.base "Seq Int" (…AUsage.many)`
                        -- exactly as today; otherwise the derived form of `con`.
```

Notes:

- Derived `BEq` and `Repr` over a nested `List AType` in a mutual block are not verified on Lean
  4.30.0. Every function over `AType` is already `partial`, so recursion is not the issue.
  Fallback: a third mutual type `ATypes | nil | cons`.
- The hand-written `Repr` keeps `lean_repr` byte-identical for every program that checks or
  fails today. Authors see `lean_repr` in S7 run logs, so this matters. Replacing `lean_repr`
  with a rendered field is a separate PR with its own S7 note; file a todo.

### 1.2 Parser (`Parser.lean`)

- `parseStackEffect.collect` (`:529-533`) counts `(`/`)` and `[`/`]` depth and stops at the `)`
  at depth 0.
- `parseType` becomes `parseTypeApp`/`parseTypeAtom`:

  ```
  TypeApp  ::= Head { Arg }   -- Args only for a head outside NULLARY = {Int, Bool, Unit, Text,
                              -- World, Handle, Bytes}; a nullary head followed by an argument
                              -- keeps today's behaviour, so ( a:Int Bool -- ) still gives
                              -- firth.syntax.unnamed-stack-item
  Arg      ::= UpperName (not followed by ":") | "(" TypeApp ")" | QuotType
  QuotType ::= "[" {RowOrItem} "--" {RowOrItem} "]"
  Usage    ::= "^many" | "^linear"     -- after the whole item type only
  ```

  The stop set is `--`, `)`, `]`, `^`, `{`, a row name, and a name followed by `:`. That is
  today's `labelsNextItem` look-ahead (`:460-467`) generalised.
- `^` inside `( … )` gives `firth.syntax.usage-in-type-argument`.
- The `unnamed-stack-item` path (`:505-518`) keeps its text and renders from the tree.

### 1.3 Checker (`StackEffect.lean`) and the type table

```lean
structure TypeInfo where
  arity : Nat
  data : Bool                                -- may be a Seq element / declared-type argument
  admits : List AType → Bool := fun _ => true
-- Env.types : Option (List String)   becomes   Env.typeInfo : Option (String → Option TypeInfo)
def sourceTypeTable : String → Option TypeInfo   -- Int, Bool, Unit, Text, World, Handle, Bytes,
                                                 -- Seq (arity 1, admits [Int] and [Bool] in A1)
def sourceTypeNames : List String := ["Int","Bool","Seq Int","Seq Bool","World","Handle","Bytes"]
                                                 -- kept, display only (+ "Text" from text PR)
```

| Definition | Change |
|---|---|
| `resolveType`, `rowOccursInType`, `typeOccursInType`, `replaceRigidType` (`:151-189`, `:373-377`) | recurse into `con` args; `replaceRigid` also maps `var` (§5) |
| `unifyType` (`:254-283`) | `con n as u` against `con m bs v` needs `n == m` and equal lengths; then usages and args pairwise. If any argument fails, catch it and report `failAt code` with the **whole** types, so the text is unchanged. `var a` unifies only with `var a`. |
| `defaultLiteralType`, `literalType` (`:391-409`) | `.seq .int`, `.seq .bool`; pattern `.con _ _ .many` |
| `stackFromItems` (`:689-711`) | translates `TypeTree` to `AType`: quotation items (§3.1), variables (§5) |
| `unknownType` (`:731-742`) | well-formedness against `TypeInfo`. New diagnostic field `unknownReason : Option UnknownReason := none`, one of `unknownName \| wrongArity \| notAdmitted \| bareSeq`. Code `firth.type.unknown-type`; subject is the rendered sub-term |
| `typeCeilings` (`:762-768`) | recurse |

Every `.base` pattern becomes a compile error with no alias, so every site is revisited:

- `StackEffect.lean:173, 187, 267, 304, 375, 407, 763`
- `ElaborateAdapter.lean:150, 171`
- `ElaboratorDiagnostics.lean:93`
- `Pipeline.lean:446, 512`
- `Lowering.lean:258`

### 1.4 Codecs

These are boundary encodings, not comparisons.

- `ElaborateAdapter.typeJson` (`:347-352`) emits `legacyName?`, so the compile-request bytes do
  not change in A1. A type with no legacy name is an `.error`, which cannot happen until [L7].
- `Lowering.checkingType` (`:258`) uses `AType.ofLegacy`.
- [L7] PR-4 replaces both with structured `DataType` JSON.

### 1.5 String comparisons removed (A2)

| Site | Today | After |
|---|---|---|
| `Account.lean:45, :73, :162-168` | `Option String` types | `Option AType` |
| `Account.lean:178-181` | `startsWith "Seq "` | `match t with .con "Seq" _ _` |
| `Account.lean:240-247, :286-288` | `front.isUpper` means "concrete" | `AType.isConcrete` |
| `Account.lean:255-261, :620-623` | string `pushTyped`/`literalType`/`primitiveShape` | `AType` |
| `Erasure.lean:43-130` | `BranchReach`/`Made` type strings | `AType` (diagnostic data only) |
| `Pipeline.lean:268-275` | `plainType` (parses strings back) | deleted |
| `Pipeline.lean:444-447, :466-476` | `reordering` compares rendered strings | `sameShown` |
| `Pipeline.lean:512` | — | `AType` |
| `Pipeline.lean:1314-1323` | `typesKept` | — |
| `Pipeline.lean:1445-1449` | `swappedTypes` | tree swap of `.int`/`.bool` |
| `Names.lean:229-231` | `(name, type.name)` | `(name, type)` |
| `ElaboratorDiagnostics.lean:93-104` | `stackBaseNames`/`sourceTypes` | — |
| `ElaboratorDiagnostics.lean:265, :1228` | `startsWith "Seq "` | `unknownReason` |
| `ElaboratorDiagnostics.lean:839, :915-916` | rendered comparisons | `sameShown` |
| `ElaboratorDiagnostics.lean:995` | match on rendered `"Int"` | `match t with .con "Int" [] _` |

`renumberVariables` (`:1576`) works on repr text. It is unchanged because the `Repr` is the
legacy one.

### 1.6 Intended changes in behaviour (refused programs only), each with a test

| Source | Today | After |
|---|---|---|
| `x:Seq (Seq Int)` | `firth.syntax.expected-name` | `firth.type.unknown-type`, reason `notAdmitted` |
| `x:Option Int` | `firth.syntax.unnamed-stack-item` | `firth.type.unknown-type`, reason `unknownName` |
| `x:Seq Text` | `firth.type.unknown-type` | same |

The first and third rows are what the todo asks for. The second follows from parsing
applications generally, and the PR says so.

---

## 2. Typing rules (summary)

```
τ ::= C τ₁…τₙ ^u  (n = arity C)  |  α ^u_α  |  [Σ → Σ'] ^u        Σ ::= · | ρ | Σ·τ
u ::= many | linear | u_p (usage parameter)
data(τ) ⇔ τ = C τ̄ with C ∉ {World, Handle, Bytes}, all τ̄ data and many
```

Well-formedness:

- `C` is known, with exactly `arity C` arguments.
- The arguments of `Seq` and of declared types are `data`.
- `α` is bound in the word's `forall`.
- Rows in quotation types are bound. A quotation type with no row takes the word's single input
  row, or `·` for a closed word.

Schemes are `∀ρ̄ ᾱ p̄. Σ₁ → Σ₂`, with every `α` occurring in `Σ₁`.

Changed or new rules. Every other rule is `StackEffect.inferAtom` as today.

```
(WORD/PRIM)  D(w) = ∀ρ̄ᾱp̄.Σ₁→Σ₂   θ fresh   unify θΣ₁ with the stack   ⇒ records Site(w, θᾱ, θp̄)
(USAGE-PARAM) requireMany on u_p (a T's usage) succeeds and records need(p, span);
              on a ^linear quotation parameter's u_p it fails as today (linear)
(MATCH)      desugared before erasure to `if` chains (§6.5); the kernel `if` rule checks arms
```

The kernel atoms and rules are untouched. Instances are monomorphic kernel words that quantify
rows only.

---

## 3. (Line 8a) Quotation types in stack effects, and erasure reading them

### 3.1 Syntax and scheme

`f:[ a:Int -- b:Int ]` is an input or output item. Usage goes after `]`.

- **Explicit row.** `[ ρ2 … -- ρ2 … ]` must be bound in `forall` (`firth.syntax.unbound-row`, the
  existing code).
- **Implicit row.** It is the word's only input row. If the word has no row (it is closed), the
  row is `·`.
- **Word binds two or more rows.** A quotation item with no row is then refused with
  `firth.type.ambiguous-quotation-row` ("write the row: `[ ρ x:Int -- ρ ]`").

`stackFromItems` builds `.quotation (base ⋯ ā) (base ⋯ b̄) u`.

`replaceRigidType` already instantiates rows inside quotation types (`:373-377`). The adapter
JSON (`ElaborateAdapter.lean:349-351`) and the target grammar (`WordType.lean:163-170`) already
carry quotation types, with 32-level nesting (`:146`). The compiler and VM need no change.

Reading (§9.1): "must leave it as it was" is a type-level condition. `0 xs [ prim + ] each`
type-checks. A literal that changes the depth or the types below is refused by unification.

### 3.2 What erasure learns, syntactically, from declared effects

```lean
structure QuotationShape where
  consumes : Nat   -- items above the row in its input
  produces : Nat   -- items above the row in its output
  exact    : Bool  -- one row, the same on both sides
  anchored : Bool  -- that row is the declaring word's input row (written or implicit), or `·`
def shapeOfItem : StackItem → Option QuotationShape     -- in Erasure.lean (needs TypeSyntax)

structure Signature where                 -- Erasure.lean:17-27, fields added with defaults
  input : List Usage := []
  output : List Usage := []
  inputShapes  : List (Option QuotationShape) := []   -- top first, parallel to `input`
  outputShapes : List (Option QuotationShape) := []
  inputFree    : List Bool := []    -- usage is a parameter (x:T, f:[…]^linear): no usage check
  rowPreserving : Bool := true
  closed : Bool := false
structure Carried where usage : Usage; effect : Option (Nat × Nat); exact : Bool;
                       lost : Option LostTrack; anchored : Bool
-- StackEntry (:364-381) gains   anchored : Bool := false   pushes : Option (List Carried) := none
-- Slot (:344-362) gains         anchored : Bool := false   (copied by slotEntry, boundSlots,
--                                                          demandCopies)
-- State gains                   anchoredRan : Bool := false
```

Changes by definition:

- **`Pipeline.signatureOfEffect`** fills all of the new fields. `gammaErasure` needs nothing: no
  primitive takes or returns a quotation, and family schemes come in [L7].
- **`initialState`** (`:677-680`) gives each declared quotation input `effect`, `exact` and
  `anchored` from its shape.
- **`applySignature`/`AppliesSignature`** (`:665-675`, `:987-997`):
  - It skips the usage refusal where `inputFree` is set (correction 3).
  - It gives a quotation output its shape with `anchored := false`, because the callee's row is
    instantiated fresh.
  - A `T`-typed output is `{ usage := .many }`. Erasure is optimistic here; the typed re-check
    judges.
- **`quote`** sets `pushes := some [carried a]` and `anchored := a.anchored`.
- **`compose`** sets `anchored := first || second`, and `pushes := first ++ second` when both
  are `some`.
- **Quotation-rule seeds.** In the relation, the `quotation` rule's seeds become any
  `seeds : List StackEntry`. The relation does not constrain them, so it only grows.
  - The algorithm seeds a `[ .locals names _ ]` body (a `closeQuotation` closure) from the
    `pushes` of the entry below when their length is `names.length`. The order is top first,
    `pushes.reverse`, then plain seeds as today.
  - Without this, a declared quotation captured by an `if` branch loses its effect and `f call`
    inside is untracked again.
- **`anchoredRan`.** It is set when a frame erases an anchored item (§4.2). The `quotation` rule
  then marks the new entry `anchored`. Over-approximating `anchored` is safe (§4.2).

After this, `firth.elaboration.untracked-local` remains only where the effect is unknown:

- the result of `call`/`dip`/`if` (`runKnown`, `:502`);
- an output of a word typed `ρ -- σ`;
- a `compose` with such a value.

Its message adds: "declare the quotation's type in the stack effect, for example
`f:[ x:Int -- y:Int ]`".

### 3.3 A literal checked against the declared type

The check happens in `inferAtom` `.word`/`.prim` (`StackEffect.lean:577-590`). When `unifyWhole`
fails and the instantiated input holds quotation types, a sandbox pass re-unifies position by
position, top first. It uses `runsOn` for `if` (`:526-546`) as its model. The first failing
quotation-typed position fills:

```lean
structure CallbackFault where
  position : Nat            -- input index from the top
  expected actual : AType
  reason : CallbackReason   -- arity | types | below | usage
-- Diagnostic gains  callback : Option CallbackFault := none
-- Scheme gains      inputNames : List String := []   (labels, top first; diagnostics only)
```

The pipeline reports these codes, naming the parameter by label:

- `firth.type.callback-mismatch` for reasons `arity` and `types`;
- `firth.type.callback-changes-stack` for reason `below`;
- `firth.linearity.callback-captures-linear` for reason `usage`.

### 3.4 Usage of quotation parameters

- **`^many` (the default).** It may be called, passed on, copied or dropped.
- **`^linear`.** It is used **exactly once on every path**: `call`, `dip`, `compose`, or passing
  it on. The kernel cannot drop a linear value, so "at most once" in the todo reads as this
  (§9.2).
  - The existing erasure codes enforce it: `linearCopy` reports `firth.linearity.copy`, and
    `linearUnused` reports `firth.linearity.unconsumed-resource`. Their messages name the
    parameter.
- **A `^linear` parameter is usage-generic.** Kernel (QUOT) types a pure literal `many`, and
  there is no subsumption (correction 2). So the scheme gives the parameter a usage parameter
  `u_f`.
  - The body is checked with `u_f` rigid, and `requireMany` on it fails as for `linear`.
  - Each call site records `u_f`'s instance, which is `many` or `linear`, and is monomorphised
    like a type argument (§5.3). There are at most 2 instances per parameter. A body valid at
    rigid `u_f` is valid at either usage, and the re-check confirms it.
  - Until C2 lands, a `^linear` parameter accepts only linear arguments, and the docs say so.
- **A literal that captures a linear value** is `linear`. Passed to a `many` parameter, it is
  refused with reason `usage`.

---

## 4. (Line 8b) Calling a callback typed at the word's row

Inside `: each ( forall ρ; ρ xs:Seq Int f:[ x:Int -- ] -- ρ )`, `f : [ρ·Int → ρ]` with `ρ`
rigid. `f call` type-checks only when the stack is exactly `ρ·Int·f`. Erasure arranges that.

### 4.1 When the rule applies

```lean
def anchoredReach (env : EffectEnv) (stack : List StackEntry) : Item → Option Nat
  | .atom "call" _ => match stack with
      | q :: _ => if q.anchored then q.effect.map (1 + ·.1) else none
      | _ => none
  | .atom "dip" _ => match stack with
      | q :: _ :: _ => if q.anchored then q.effect.map (2 + ·.1) else none
      | _ => none
  | .atom "if" _ => match stack with
      | f :: t :: _ =>
          if f.anchored || t.anchored then (branchEffect t.effect f.effect).map (3 + ·.1) else none
      | _ => none
  | .word name _ | .primitive name _ =>
      -- any input entry that is anchored where the signature's shape is anchored:
      -- reach = sig.input.length + K, where K = entry.consumes − shape.consumes,
      -- equal for all such inputs, else none
      ...
  | _ => none
```

The rule also requires the effect to be `exact`. If it is not exact, or the stack is untracked,
the item is refused with `firth.elaboration.anchored-call-untracked`. The message names the atom
that lost track and suggests declaring that quotation's type.

Over-approximating `anchored` is safe. The reach includes everything an exact, row-preserving
effect consumes, so hiding the rest under `dip` changes nothing the item can observe. A wrong
guess can only make the checker refuse; it cannot make it accept wrongly.

### 4.2 The lowering

The anchor is the first `row = true` entry (from `initialState`). In a quotation body it is the
frame bottom. An enclosing anchored `if` or call has already been lowered so that this frame
runs on `ρ`.

- `W` is the entries between the reach `R` and the anchor.
- `D ⊆ W` is the hidden locals with no remaining use in `rest ++ after`.
- `M = W \ D`, with `k = |M|`.
- `o` is the number of values the item leaves.
- `v` is 1 when `M` holds a visible (non-local) entry, else 0.

Stacks are written top first.

```
dropDead = for d ∈ D: focusProgram d ++ [drop]           -- frees tail position
park     = k × roll (|R| + k − 1)                        -- R·M  ↦  M·R, M's order kept
run      = dipWrap k item                                -- existing (Erasure.lean:1163)
restore  = if v = 1 then o × roll (k + o − 1) else []    -- results back above M
```

When `v = 0`, the moved locals stay on top. Locals are names, which is the existing
`raise`/`beneath` behaviour (`dec.closed-effect-under-locals`).

There is one new constructor, tried before `raise`/`beneath`, and only when `k > 0 ∨ D ≠ []`.
Inside `itemRun` the gap is 0, so it does not fire again.

```lean
| anchored {item span state dropped next : State} {reach k o : Nat} {program : KernelProgram}
    (reaches : anchoredReach env state.stack item = some reach)
    (drops   : DropsDead reach state dropped)             -- relation over dropDead
    (gap     : rowGap dropped.stack reach = k)
    (itemRun : ErasureRel env (.item item visible after)
                 { dropped with stack := dropped.stack.take reach ++ dropped.stack.drop (reach + k) }
                 program next)
    (results : o = next.stack.length - (dropped.stack.length - reach - k)) :
    ErasureRel env (.item item visible after) state
      (dropDeadProgram span state ++ parkProgram span reach k ++ dipWrap span k program
        ++ restoreProgram span k o (visibleIn k dropped))
      (restoredState k o dropped next)
```

`eraseSubjectWithProof` gets one branch ahead of the `beneath` test at `:1500`.

### 4.3 Cost of a call made this way (docs, and a test)

These counts come from `Interpreter.step` and `runs_dip`/`runs_roll` (`ProgramLogic.lean:219,
261`).

```
extra steps     = 4k + v·o + 2|D|      (each dip level: quotation 1 + dip 1 + push 1; each roll 1)
extra κ cost    = 3k + v·o + 2|D|      under defaultCosts (push v is 0 κ)
```

The docs state both. A test runs `each` from two words that differ only in `k` (1 and 3 live
locals, and a variant with one working value) on the reference interpreter. It compares
`steps`/`cost` against hand-computed numbers from these formulas.

Packing `M` with `quote`/`compose` was rejected as the default: it costs about `3k + 3` κ plus an
allocation, against `3k`. Its one gain is constant frame depth. It is the fallback if `k` nears
the conformance executor's 256-frame cap (§8, risk 4).

### 4.4 Tail calls and `dec.closed-effect-under-locals`

- **Tail position.** With nothing live in `W`, the call stays in tail position: `D` is dropped,
  not wrapped. With `k > 0`, it sits under `k` pending `push v` continuations and is not a tail
  call. The docs advise passing accumulators as inputs.
- **`dec.closed-effect-under-locals` is unchanged.** A closed callee declares that it takes the
  whole stack, so a working value below it is the author's error. An anchored callback declares
  that the caller's stack lies below its arguments, and the word's own working values are by
  definition not part of `ρ`. The PR cites both records.

### 4.5 Proof obligation (B2)

The new lemma goes in `src/elaborator/Firth/ErasureMoves.lean`, a new lake root that imports
`Firth.ProgramLogic`:

```lean
theorem anchoredMoves_correct
    (hp : Runs γ D κ (toProgram p) (as ++ base) (rs ++ base) n c)
    (hlen : as.length = r) (hk : vs.length = k) (hro : rs.length = o) :
    Runs γ D κ (toProgram (parkProgram s r k ++ dipWrap s k p ++ restoreProgram s k o true))
      (as ++ vs ++ base) (rs ++ vs ++ base)
      (n + 4*k + o) (c + k*κ.roll + k*(κ.quot + κ.dip) + o*κ.roll)
-- plus the v = 0 variant, ending at (vs ++ rs ++ base)
```

It is proved by induction on `k`, from `runs_roll` and `runs_dip`, with `rollOut` list lemmas.

This gives the value order and the cost formula a proof, not only a test. Erasure's tracking of
which entries are which stays semantically unproved, as it is today. The PR says so.

---

## 5. (Line 8c) Generic words

### 5.1 Syntax and template checking

- **Binders.** `forall ρ T U;` binds rows (`isRowName`) and type variables. A type variable is
  one ASCII capital followed by digits only (`T`, `A1`), so an unknown type name and an unbound
  variable get different diagnostics. A declared type may not use that form
  (`firth.type.reserved-type-name`).
- **Parser.** `parseForall` (`Parser.lean:543-556`) accepts both kinds of binder, and
  `StackEffect` gains `typeBinders`. A variable in a type parses as `TypeTree.name`, and
  `stackFromItems` makes it `.var "T" (.param "T")`.
- **Schemes.** `Scheme` gains `typeVariables : List String` and `usageParams : List String`.
  `usageParams` holds the type variables plus one per `^linear` quotation parameter.
- **`schemeOfEffect` refuses:**
  - an unbound variable-shaped name (`firth.type.unbound-type-variable`);
  - a variable in no input (`firth.type.undetermined-type-variable`). A variable inside a
    quotation input counts. Generated operations are exempt.
  - `x:T^linear` or `x:T^many` (`firth.syntax.usage-on-type-variable`).
- **Checking the body.** The template body is checked with `var` rigid.
  - `requireMany` on `.param T` records `(T, span)` in `InferState.needs` and succeeds.
  - `unifyUsage` treats `.param p` as equal only to `.param p` and binds it to `mvar`s.
  - A `meet` that contains a `.param` stays symbolic.
- **Erasure.** Erasure treats `T` values as `.many`, with `inputFree` set.

### 5.2 Sites (C1)

```lean
structure Site where
  index : Nat                  -- pre-order index over .word/.prim atoms, the order inferSequence
                               -- visits (children of .quotation and .push (.quotation …) included)
  callee : String
  typeArgs : List AType
  usageArgs : List AUsage
  span : Span
-- InferState gains sites : Array Site; `instantiate` (:387) allocates fresh mvars for
-- typeVariables and usageParams, as allocateRows does for rows.
def checkSites (env : Env) (scheme : Scheme) (program : KernelProgram) (boundary : Span) :
    Except Diagnostic (Effect × List Site × List (String × Span))   -- `check` keeps its type
```

New `src/elaborator/Firth/Resolve.lean`:

- `resolveSites` resolves each site's arguments in the final state. An argument still holding an
  `mvar` gives `firth.type.undetermined-type-argument` at the site, naming the variable and a
  fix (a typed input or output).
- `rewrite` replaces `.word g` with `.word (instanceName g τ̄ ū)` and `.prim fam` with the
  instance key, by index. It updates `LocatedKernel.children` and the atom's `Program` body
  together, because `stripLocations children == body` is required (`:438-441`).
- The rewritten program is **checked again** with monomorphic schemes. That is the soundness net:
  resolution and substitution need no proof.
- **Conflicting argument.** When `unifyWhole` fails on a callee with type variables, a positional
  re-unification finds the variable bound twice: `firth.type.conflicting-type-argument`, naming
  `T`, both types and both positions.

C1 is the same mechanism [L7] PR-7 needs for `prim seq.at` and `eq`. Whichever lands first
builds `Resolve.lean`, and the other adds to it (open question 3).

### 5.3 Monomorphisation: one program-wide pass (C2)

New `src/elaborator/Firth/Monomorphise.lean`. It runs once on the output of
`Imports.elaborateProgram` (single-file `elaborateWith` goes through the same function with one
file). The product caller (`ElaboratorDiagnostics.lean:1801`), the exporter and the `firth`
command call it.

```lean
-- CheckedWord (Pipeline.lean:40-46) gains:
--   template : Option Template     -- some for a generic word: never compiled or exported
--   sites : List Site
structure Template where
  scheme : Scheme
  program : KernelProgram
  sites : List Site
  needs : List (String × Span)
  source : String
def monomorphise (files : List (Source × CheckedProgram)) :
    Except (List PipelineDiagnostic) (List (Source × CheckedProgram))
```

How the pass works:

- **Roots** are the non-generic words of every file.
- **Worklist.** It holds `(g, τ̄, ū)`, memoised by instance name. For each instance:
  1. substitute into the template's scheme and into its sites' arguments, which may mention
     `g`'s variables;
  2. rewrite the template's program (§5.2);
  3. re-check it;
  4. enqueue its sites.

  The instance belongs to the template's file, so bodies never cross files and the same instance
  from two importers is one word.
- **Linear arguments.** A linear argument for a `T` whose template has a recorded need gives
  `firth.linearity.type-argument-copied`, naming the `dup`/`drop` span in the generic body. A
  failing re-check of a nested instance at a linear type maps to the same code at the outermost
  call site, so no flow analysis is needed.
- **Type arguments must be `data` or linear resources** (`World`, `Handle`, `Bytes`).
  - A quotation type argument gives `firth.type.quotation-type-argument` ("take it as a
    parameter `f:[ … ]`").
  - `Seq World` and similar give `firth.type.non-data-type-argument`.
- **Recursion.**
  - At the same instance, it ends at the memo.
  - Within a strongly connected component of generic words (always within one file, since
    imports are acyclic), every argument at an internal site must be closed or a bare variable
    of the caller. Otherwise the pass reports `firth.type.polymorphic-recursion` at the site,
    naming the growing argument.
  - The safety stop `maxInstances := 4096` gives `firth.type.instance-limit`.
- **Naming.** `instanceName g τ̄ ū := g ++ "[" ++ ",".intercalate (τ̄.map canonicalType ++
  ū.map canonicalUsage) ++ "]"`.
  - `canonicalType` is the [L7] `T` grammar: `Int Bool Unit Text Seq(T) @N`. Declared-type
    instances are `@N(T,…)`, and that extension needs [L7]'s agreement (open question 2).
  - `canonicalUsage` is `^many` or `^linear`.
  - Example: `map[Int,Seq(Text)]`.
  - `[` is outside the word-name grammar, so no instance name collides with a source name.
    `mangle` stays injective.
  - `Imports.collisions` exempts keys that contain `[`.
- **Digest.** It is the ordinary body digest of the instance. Callers name callee instances in
  their code, so the digest is stable while the naming is.
- **Proof records.** `contracts.json` names an instance by its name (`"stdlib.map[Int]"`), bound
  to its body digest.
- **What does not change.** Non-generic words change only where they call a generic word or a
  family primitive, so every existing program keeps its words and digests.

---

## 6. (Line 9) Data declarations and `match`

### 6.1 Reused from #261/#263

These are fetched with `gh api repos/{owner}/{repo}/pulls/261/files` (Design 1 and Design 2 both
read them; I did not re-read them).

- **Parser.** The `record` contextual-keyword parse and `parseFields`. `RecordDecl`/`FieldDecl`
  are generalised to `TypeDecl { name, params : List LocatedName, kind : record | variant,
  cases : List CaseDecl }`, with `CaseDecl { name, payload : Option TypeExpr }`.
- **`Names.lean`.**
  - `collectRecords`, which becomes `collectTypes`;
  - `RecordEntry`, `generatedKeys`, `reservedFieldName`, `resolveTypeName` (now inside trees)
    and `resolveEffectTypes`;
  - the `types` threading through `resolveWord`/`resolveItems`/`resolveScope`;
  - `badUse` and `checkUnique`.
- **`Imports.lean`.** `collisions` extended to type keys and generated keys.
- **Checks.** `type-name-case`, `reserved-type-name`, `empty-record`, `duplicate-field`,
  `reserved-field-name`, `unknown-type`, `refinement-in-type`, `duplicate-canonical` and
  `duplicate-alias`.
- **Dropped.** Flattening, the `Shape`/`Sim` simulator, `reaches`, the record locals, and `r.f`
  selectors. Also the codes `recursive-type`, `locals-record-unsupported`,
  `composite-in-quotation`, `untracked-quotation`, `variant-payload-no-default`,
  `export-type-unsupported`, and `export-imported-member` (for types).

New `src/elaborator/Firth/Declarations.lean` (lake root) sits between `Names` and `Pipeline`. It
holds `DeclTable`, `checkDeclarations`, the generated schemes, the `match` desugaring and the
span table `GeneratedSites`.

### 6.2 Declarations and checks

```
record  Pair A B { first:A second:B }        variant Option T { some:T none }
```

The keyword rule of `dec.typed-records-and-variants` is extended to allow capitalised parameter
names before `{`. Recursive types are ordinary. These checks are new, each with a planted case:

| Code | When |
|---|---|
| `firth.type.duplicate-case` | a case name repeated |
| `firth.type.too-few-cases` | a variant with fewer than 2 cases |
| `firth.type.linear-field` | an `Int^linear` field or payload |
| `firth.type.non-data-field` | a `World`/`Handle`/`Bytes`/quotation field or payload |
| `firth.type.wrong-type-arity` | `Option`, `Seq Int Bool` |
| `firth.type.unknown-type-parameter` | a parameter used but not declared |
| `firth.type.duplicate-type-parameter` | a parameter declared twice |
| `firth.type.non-data-type-argument` | `Option World`; `Option [ -- ]` (`many`) and `Option [ -- ]^linear` |
| `firth.type.uninhabited-type` | least fixpoint, e.g. `record R { r:R }` |
| `firth.type.non-regular-recursive-type` | within a strongly connected component of declarations, a reference whose arguments are not the declaring type's own parameters, e.g. `deeper:Nest (Seq T)` |

### 6.3 Generated operations

Each is a family primitive scheme, generic in the declaration's parameters, resolved through §5.2.

| Surface | Scheme | Kernel [L7] | Steps |
|---|---|---|---|
| `R.pack` | `ρ·F₁…Fₙ → ρ·R ᾱ` | `prim node.make[R,0]` | 1 |
| `R.f` (field i) | `ρ·R ᾱ → ρ·Fᵢ` | `prim node.get[R,0,i]` | 1 |
| `R.set-f` | `ρ·R ᾱ·Fᵢ → ρ·R ᾱ` | `prim node.put[R,0,i]` | 1 |
| `V.c` | `ρ·P_c → ρ·V ᾱ` | `prim node.make[V,c]` | 1 |
| `R.unpack` | `ρ·R ᾱ → ρ·F₁…Fₙ` | `(dup prim node.get[R,0,i] swap)` for i < n−1, then `prim node.get[R,0,n−1]` | 3n−2 |

`R.unpack` is not a primitive (`data.md` §0.2). It is expanded inline at name resolution, and
`GeneratedSites` maps a diagnostic at any of its atoms back to `R.unpack`.

A record value is one slot. `locals`, `dup`, `swap`, `dip`, `quote` and quotations take it as
they take an `Int`. The `todo.composite-quotations` criteria need tests only.

### 6.4 Type parameters on declarations (E3)

An applied type `Result Int Int` is `AType.con key [int, int]`. Two instantiations do not unify
(§1.3).

`monomorphise` also closes the set of declared-type instances. It starts from instance types in
instance schemes and expands through field and payload types; §6.2's regularity rule keeps the
set finite. Each instance gets the key `canonicalType` gives it, and its `TypeDecl` with concrete
field types goes into the program's [L7] `Decls`, as `DataType.named "<key>"`. The kernel sees
closed types only. A value carries its instance key, so value typing stays a function.

### 6.5 `match`

Syntax, from `dec.typed-records-and-variants:379`: `V match { c₁ [ body₁ ] … }`.

- Arms come in any order. An arm for a case with a payload runs with the payload on top.
- For a generic `V`, the arguments are inferred: `Option match { … }`.
- It is parsed as `Item.matchOn (type : LocatedName) (arms : List MatchArm) (span)` under the
  existing contextual rule.

`Declarations.lean` checks, before erasure:

- `firth.type.match-non-exhaustive`, naming the missing cases;
- `firth.type.match-duplicate-case`;
- `firth.type.match-unknown-case`, listing the declared cases;
- `firth.syntax.malformed-match`.

It then desugars. For declared cases `c₁…cₙ`, case `cₙ` is tested first and `c₁` is the final
else:

```
dup prim node.case[V] <index cₙ> prim = [ ARMₙ ] [ dup prim node.case[V] <index cₙ₋₁> prim = … [ ARM₁ ] … if ] if
ARMₖ = prim node.get[V,cₖ,0] bodyₖ        (case with a payload)
     = drop bodyₖ                          (case without one)
```

- **Cost.** Each test is 7 steps (dup, caseOf, literal, `=`, two quotations, `if`). There are
  at most n − 1 tests, plus the projection or drop.
- **Arm agreement** is the kernel `if` rule. Branches run on `ρ·V`, and the scrutinee is
  consumed inside each, as the decision requires.
- **`GeneratedSites`** maps errors back to the match:
  - a `branch-mismatch` at a generated `if` becomes `firth.type.match-arm-mismatch`, naming two
    cases and what each leaves;
  - a `primitive-input-mismatch` at `node.case` becomes `firth.type.match-not-variant`, naming
    the actual type.
- **Locals in arms** work through `closeQuotation` and §3.2's seeds.

### 6.6 Export, import, re-export

- `export Option;` exports the type and its generated keys. `ImportedType { key, decl, exported,
  source }` sits beside `ImportedWord`.
- A file can **name** its own types and the exported types of its direct imports. It can **use**
  (hold and pass) the transitive closure of declarations those mention.
- Re-export keeps the canonical key. `firth.name.export-imported-member` (for types) and
  `firth.name.export-type-unsupported` are removed.
- A three-file test: `A` declares `Item`. `B` imports `A` and exports `Batch { items:Seq Item }`
  and `Item`. `C` imports only `B`. It runs `Batch.items`, indexes the sequence, and calls
  `Item.qty`.

---

## 7. Diagnostics added or changed

Each has a planted case, and its message says what to write. Codes reused unchanged:
`firth.syntax.unbound-row`, `firth.linearity.copy`, `firth.linearity.unconsumed-resource` (with
messages naming the parameter), and the #261 declaration codes.

| Code | Trigger |
|---|---|
| `firth.type.unknown-type` (widened, `unknownReason`) | `Seq (Seq Int)` in A1, `Option Int` before E1 |
| `firth.syntax.usage-in-type-argument` | `Seq (Int^linear)` |
| `firth.syntax.unterminated-type-group` / `unterminated-quotation-type` | `(` or `[` not closed |
| `firth.type.ambiguous-quotation-row` | no row on a quotation item, and the word binds ≥2 rows |
| `firth.type.callback-mismatch` / `callback-changes-stack` | §3.3, naming the parameter |
| `firth.linearity.callback-captures-linear` | linear literal for a `many` parameter |
| `firth.elaboration.untracked-local` (narrowed message) | effect really unknown |
| `firth.elaboration.anchored-call-untracked` | §4.1 |
| `firth.syntax.invalid-type-binder` | `forall ρ foo;` |
| `firth.type.unbound-type-variable` / `undetermined-type-variable` | §5.1 |
| `firth.syntax.usage-on-type-variable` | `x:T^linear` |
| `firth.type.undetermined-type-argument` / `conflicting-type-argument` | §5.2 |
| `firth.linearity.type-argument-copied` | §5.3 |
| `firth.type.quotation-type-argument` / `non-data-type-argument` | §5.3, §6.2 |
| `firth.type.polymorphic-recursion` / `instance-limit` | §5.3 |
| §6.2 table, `firth.name.unknown-field` / `unknown-case` (listing what exists) | E1 |
| `firth.type.match-*`, `firth.syntax.malformed-match` | §6.5 |

---

## 8. Theorems, PR stages and risks

### 8.1 Theorems

| Item | What changes | Effort |
|---|---|---|
| `erase_sound_under`, `erase_sound` (`Erasure.lean:1834-1851`) | Statements unchanged; the proofs are by construction. B1: `applySignatureWithProof` (`:1393`) for the shapes and `inputFree`; `quotationAttemptsWithProof`/`quotationWithProof` (`:1457-1483`) take a seed list. B2: evidence for `ErasureRel.anchored` plus `DropsDead`. The existing proof-carrying code is `:1393-1826` (about 430 lines). | B1: about 60–100 lines. B2: 150–250 lines. Purely relational. |
| **New** `anchoredMoves_correct` (§4.5) | over `Runs`, from `runs_roll`/`runs_dip` (`ProgramLogic.lean:219, 261`) | moderate, 150–250 lines |
| `FocusRel.*`, `focusAtoms_correct`, `demand*_correct` | unchanged | none |
| `compileWords_correct` (`LoweringSimulation.lean:924`), `nameMapFrom_ok` | unaffected: instances are ordinary `CheckedWord`s; `mangle` is injective | none |
| Kernel metatheory, Γ theorems | untouched by lines 4/8/9 ([L7] owns Γ) | none |
| `records.json` | unchanged through B3 (`update_proof_records.py --check`) | none |

There is no `sorry`, `admit`, `axiom` or new `native_decide`.

What is proved stays apart from what is tested:

- Erasure is related to `ErasureRel` (proved, relational).
- The moves preserve values and cost (proved, B2).
- Typing comes from the checker re-run on the final kernel program (checked, not proved).
- Monomorphisation is checked by re-check, not proved.

### 8.2 Pull requests

Each PR builds and passes on its own, with hand-written expected outputs and a planted bug
(rules 9, 10). A PR that touches `docs/getting-started.md`, `docs/firth-agent-guide.md` or
`examples/programs/README.md` says that it changes the S7 inputs.

The regression net for A1, A2 and B1:

- `lake test`, including the 3,345-line `ElaboratorDiagnosticsTest.lean`. Its assertions must be
  byte-identical; fixture lines that build `AType` change constructor only.
- `examples/programs/check_programs.py`.
- `update_kernel_exports.py --check` and `update_proof_records.py --check`.
- The S7 reference programs in CI.
- A before/after digest diff over `examples/`, `stdlib/` and `eval/s7`.

| PR | Content | Needs | Acceptance and planted bug |
|---|---|---|---|
| **A1** Type trees | `TypeSyntax.lean`, `Types.lean` (lake roots); parser `collect`, `parseTypeApp`; §1.3 table; `TypeInfo`; every `.base` site; legacy `Repr`; codecs `legacyName?`/`ofLegacy` | #265, text | Regression net green; §1.6 tests. Planted: a `unifyType` that ignores args fails a `Seq Int`/`Seq Bool` test; a `collect` without nesting fails `Seq (Seq Int)`. |
| **A2** No string comparison | §1.5 table | A1 | Net green. Planted: `sameShown` treating `many` ≠ `mvar` changes an exact-text test. Closes `todo.type-expression-trees`. |
| **B1** Quotation types, tracked | parser `[ … ]`; `stackFromItems` with the word row; `Scheme.inputNames`; `CallbackFault`; erasure `QuotationShape`, `Signature` fields, `initialState`, `applySignature`, `StackEntry`/`Slot`/`State` fields, `Carried`, quote/compose, seeds; `signatureOfEffect`; `^linear` params linear-only. Anchored calls with `k > 0` refused (`anchored-call-untracked`). | A1 (A2 if it owns `Erasure.lean` first) | Planted: an `initialState` that drops `effect` re-creates `untracked-local` in a test; a literal of the wrong arity is refused with the parameter named. |
| **B2** Anchored lowering | `anchoredReach`, `DropsDead`, `rowGap`, `park/restoreProgram`, `ErasureRel.anchored`, `eraseSubjectWithProof` branch, `ErasureMoves.lean` lemma, cost docs and the §4.3 test | B1 | Planted: `restore` omitted, and `roll` depth off by one; hand-written `each` results reject both. The step/cost test matches the formula. |
| **B3** Examples | `each`, `fold`, `map-int` over `Seq Int`, two call sites each with live locals and one working value; refused: wrong arity, changes-below, linear called twice; `spec/surface/syntax.md`, type-system §3.2 | B2 | Closes `todo.quotation-typed-parameters` except usage-generic `^linear` (C2); the todo stays open until C2 if the coordinator reads it so (open question 5). |
| **C1** Sites and resolution | `Site`, `checkSites`, `Resolve.lean`, rewrite and re-check, tested with a test `Env` holding one generic primitive | A1 | Planted: a rewrite that skips quotation bodies is caught by the re-check test. |
| **C2** Type variables and monomorphisation | §5.1, §5.3, `Monomorphise.lean`, usage parameters (generic `^linear`), `CheckedWord.template/sites`, exporter skips templates, `collisions` exemption, a three-file generic test, examples over `Int`/`Bool` and quotation callbacks | B1, C1 | Planted: instance naming that drops an argument fails a collision test; planted polymorphic recursion is refused, not looped. |
| **C3** Generic sequences | `map`, `fold`, `filter` over `Seq T` at `Int`, `Text`, `Seq Int`; docs | C2, B3, [L7] PR-5/PR-7, text | Hand-written outputs. Closes `todo.generic-words`. |
| **E1** Declarations | §6.1–6.3 (no parameters), §6.6 export/import/re-export | A2, [L7] PR-6 | Planted: a swapped field index is caught by expected output; the three-file test. |
| **E2** `match` | §6.5, `GeneratedSites` | E1 | Planted: a desugaring that swaps two arms is caught. |
| **E3** Type parameters | §6.4 | E2, C2 | Planted: `Result Int Int` given for `Result (Seq Int) Int` is refused. |
| **E4** Examples | the todo's list: mixed record, expression tree, `Option`/`Result` at two types, `map`/`fold`/`filter` at a record, both `seq-of-seq-records` cases | E3, C3 | Closes `todo.data-declarations-and-match`. |

**Ownership (rule 16).** After A1, three lanes run in parallel:

- B1 → B2 → B3: `Erasure.lean`, `TypeSyntax.lean` and the `signatureOfEffect` hunk of
  `Pipeline.lean`.
- C1 → C2: `StackEffect.lean`, `Resolve.lean`, `Monomorphise.lean` and `Imports.lean`.
- E1 → E2 once [L7] PR-6 lands: `Parser.lean` declarations, `Names.lean` and
  `Declarations.lean`.

A2 touches `Erasure.lean` diagnostic structs, so it lands before B1 starts, or B1 owns them.
`Pipeline.lean` is shared: serialise B1, then C2, then E2.

### 8.3 Risks and fallbacks

1. **Exact-text drift in A1.** The causes would be `renderType`, `Repr`, or rethrowing a failed
   argument. Fallback: legacy renderer and `Repr`; diff the full test output before and after.
2. **Nested `List AType` deriving fails on Lean 4.30.0.** Fallback: a mutual `ATypes` list.
3. **Erasure misplaces a value in an anchored move.** Same-typed values pass the checker.
   - Mitigations: `anchoredMoves_correct`; `Int`-only live values with hand-written results;
     the B2 planted bugs.
   - Fallback: move only locals and refuse working values between the reach and the row. That
     narrows the todo, so it needs a decision record.
4. **Dip nesting against the 256-frame conformance cap.** Fallback: pack with
   `quote`/`compose` above `k > 16`, with the cost formula given in two pieces. The production
   executor has no cap (decision §6).
5. **Seeding closures from `pushes` proves fragile.** Fallback: thread `name ↦ Carried` through
   `ErasureSubject`. That changes `ErasureRel`'s signature, about 40 lines of proof.
6. **Anchoring approximations refuse standard-library idioms (line 10).** Fallback: re-erase with
   hints, at most one round per failing site. Beyond that, a typed pass under its own decision
   (decision §8). `todo.data-holding-quotations` would be the likely trigger.
7. **[L7] keys or `Decls` differ.** The elaborator touches them only through `Env.primitive`
   (family schemes), `canonicalType` and the `node.*`/`caseOf` spellings in §6.3/§6.5. A to C2
   land without [L7].
8. **Instance blow-up or re-check time.** Memoisation and the cap; the PR records check time per
   instance.
9. **Long instance names hit a target identifier length limit.** Not verified. Fallback: an
   instance name plus a short hash.

---

## 9. Readings to state, and open questions

Readings, each stated in docs and the PR:

1. "Must leave the stack below as it was" means the same depth and types below. Accumulator
   callbacks are accepted.
2. A `^linear` quotation parameter is used exactly once on every path (no kernel drop of linear
   values), and it is usage-generic (§3.4).
3. "A type variable may stand for any data type" also admits `World`/`Handle`/`Bytes`, subject
   to the copy/drop refusal. Quotation types are refused as type arguments.
4. The undetermined-variable error applies to words written in source, not to generated
   operations (`Option.none`).
5. `dec.closed-effect-under-locals` is unchanged (§4.4).

Open questions for the coordinator:

1. **A quotation output with no row** uses the word's row, which is the caller's stack *at the
   producing call*, so `xs 5 make-adder map` is refused. Should the docs teach an explicit `σ`
   for returned closures (as designed), or should an output quotation with no row get a fresh
   row variable? That would amend §5's wording.
2. **The instance and declared-instance key spelling** (`g[Int,Seq(Text)]`, `@Pair(Int,Text)`)
   must be agreed with [L7] §3.3, whose `N` grammar does not yet admit `(`, `,` or `)`.
3. **Who builds `Resolve.lean`:** this line's C1, or [L7] PR-7? Both need it. This design
   proposes C1, with PR-7 adding families.
4. **Approve usage-generic `^linear` parameters** (§3.4) under the delegation. It stays within
   "each instantiation becomes one dictionary word" (decision §5), but instantiates usages as
   well as types.
5. **May `todo.quotation-typed-parameters` close at B3** with `^linear` linear-only, or only
   after C2?
6. **Replace `lean_repr`** with a rendered field (changes S7-visible output). This is a separate
   PR, kept out of A1.
