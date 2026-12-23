# Firth Kernel Calculus
## Specification, v0.1 Frozen

Status: frozen and normative for the Firth v0.1 kernel. The Lean
mechanisation targets zero admitted proofs. A mechanisation erratum requires a
governed decision and does not silently change this specification.

### 1. Overview

The kernel is a typed concatenative calculus. A program is a sequence of atoms;
sequencing is function composition; and machine state is a single value stack.
There are no variables, binders, or an environment. Quotations provide all
higher-order structure. Recursion comes from the dictionary, not from a
combinator.

The kernel is parameterised by a primitive signature `Gamma`, written `Γ`,
which declares base types and primitive operations. Primitive operations are
opaque typed constants to the kernel; the metatheory quantifies over every
well-formed `Γ`.

### 2. Syntax

```
Atom      a ::= lit c            push a literal constant
             | [ p ]             push a quotation of program p
             | dup | drop | swap
             | pick n | roll n    indexed shuffles, n a natural number
             | dip | call | compose | quote
             | if
             | w                 dictionary word reference
             | prim π             primitive from Γ

Program   p ::= ε | a p          sequences; ε is the empty program

Value     v ::= c                literal constant
             | ⟦p⟧               quotation value
             | world s           World value, s a state of the outside (§3)

Stack     V ::= · | V v          bottom to top

Dictionary D : Name ⇀ (WordType, Program)
```

The kernel atoms are minimal for v0.1: `dup` and `drop` are structural rules,
`swap` is exchange, `dip` and `call` eliminate quotations, `compose` and
`quote` construct quotations beyond literal formation, `if` selects a branch,
words provide recursion, and `prim π` supplies the operations declared by
`Γ`.

A `world s` value is a token of the linear base type `World` (§7) and carries
the state `s` of the outside, which typing ignores. No atom written in source
makes one: it is on the stack at the start, or `δ_π` of a primitive returns
it. This is the erratum of `dec.kernel-world-values`, as `dec.world-primitives`
amends it. Every other base type of the reference `Γ` (§3) is
`many`, and its values are constants `c`.

`pick n` and `roll n` (added 2026-09-27) are the one exception, and are kept
for cost, not expressive power: `pick n` has the effect of `n` nested
`[ … ] dip` around `dup` followed by moving the copy up, and `roll n` the
effect of the nested `[ … ] dip swap` chain, but each costs one step where
those chains cost about five per level. Named locals erase to them, so reading
a local costs the same however deep it sits. This resolves the open question
in §11 on indexed shuffles; see `dec.kernel-indexed-shuffles`.

### 3. Types

```
BaseType       β ::= ι^u                         base type and usage
ValueType      τ ::= β
                    | [ Σ₁ → Σ₂ ]^u              quotation type and usage

StackType      Σ ::= ρ                           row variable
                    | Σ · τ                      stack extended with τ

WordType           ::= ∀ρ⃗. Σ₁ → Σ₂               prenex erased stack effect
Usage          u ::= many | linear
```

`Γ` is the primitive signature and `Σ` is a stack type. They are distinct
judgement components. `Γ` must contain `Bool^many`; resource types such as
handles and `World` are declared `linear`, while ordinary numeric types are
declared `many`.

The reference `Γ` (`standardGamma` in `src/interpreter/Firth/Primitives.lean`)
names a primitive by a structured key: the operation, and for a family
indexed by type the type it works at. A key has one spelling, such as
`int.add`, `seq.at[Int]` or `eq[Text]`, given by the grammar at the head of
`src/interpreter/Firth/Data.lean` (`dec.primitive-keys`). The names below are
the source's: `text.eq` is the key `eq[Text]`, and `seq-int.len` is
`seq.len[Int]`. A primitive is given by its operands, its results and a
function from the one to the other; the stack below its operands is not its
concern and is returned unchanged (`PrimitiveSpec`).

`Γ` declares the many base types that are data types, and the linear
`World`. The data types are `Int`, `Bool`, `Unit`, `Text`, `Seq T` for any
data type `T` (`dec.generic-sequences`) and `@N` for a declared type `N`
(`dec.declared-data`). A data value is a finite tree: an
integer, a boolean, the unit, a text, a sequence, which is a type `T` and
the items it holds, or a node, which is a declared type, the index of one of
its cases and a value for each field of that case. The sequence has the type `Seq T` when every item has the
type `T`, and otherwise it has none (`Literal.wellTyped`); it says its `T`
itself, so the empty sequences of two types are two values. A literal is `lit
c` for any data value `c` that has a type.

For every data type `T` there are these primitives. `eq[T] : T T → Bool` is
whether the two are the same value. `seq.empty[T] : → Seq T`, `seq.len[T] :
Seq T → Int`, `seq.at[T] : Seq T Int → T`, `seq.set[T] : Seq T Int T → Seq
T`, `seq.push[T] : Seq T T → Seq T`, `seq.slice[T] : Seq T Int Int → Seq T`
and `seq.concat[T] : Seq T Seq T → Seq T`. `xs i seq.at[T]` is the item at
index `i`, from 0, and `xs i v seq.set[T]` is `xs` with `v` in its place;
neither has a successor unless `0 ≤ i < length xs`. `xs v seq.push[T]` is
`xs` followed by `v`. `xs s e seq.slice[T]` has the items from index `s` up to
but not including `e`, and no successor unless `0 ≤ s ≤ e ≤ length xs`. `xs
ys seq.concat[T]` has the items of `xs` followed by those of `ys`.

`Γ` is a function of the types a program declares (`standardGamma decls`; the
one of a program that declares none is `standardGamma []`). A declaration is a
name and its cases, a case a name and its fields, a field a name and a data
type. It has no parameters: each instance of a generic type is a declared type
of its own, such as `Pair(Int,Text)`. A set of declarations is well formed when
its names are distinct and spelled as names, each type has a case, and each
field's type is declared and not nested too deep (`dec.declared-data` 1.6,
`Decls.fault?`); every host refuses any other. A type may name itself, even so
that it has no finite value, and the theorems hold for every `decls`, well
formed or not. A node has the
type `@N` when `N` is declared, has the case, and each field has the type
declared for it. For a declared `N` with a case `c` whose fields have the types
`F₀ … Fₙ` there are these primitives. `node.make[N,c] : F₀ … Fₙ → @N` makes the
value, `node.case[N] : @N → Int` gives the index of its case, `node.get[N,c,i] :
@N → Fᵢ` gives field `i`, and `node.put[N,c,i] : @N Fᵢ → @N` replaces it. The
last two have no successor on a value of another case than `c`. A program tells
the cases apart with `node.case` and `if`; no atom was added for it.

A `Text` value is a sequence of bytes, each from 0 to 255; it need
not be UTF-8, and it is always `many`. Its literals are `lit c` for any byte
sequence `c`. Its primitives are `text.len : Text → Int`, `text.at : Text Int
→ Int` (a byte), `text.slice : Text Int Int → Text`, `text.concat : Text Text
→ Text`, `text.eq` and `text.lt : Text Text → Bool` (bytewise order),
`text.to-bytes : Text → Seq Int` and `text.from-bytes : Seq Int → Text`.
`text.at`, `text.slice` and `text.from-bytes` are partial: where they have no
result there is no successor, as for an out-of-range sequence index (`faults`
in `PrimitiveSpec`). `t i text.at` gives the byte at index `i`, read as 0 to
255, and has no successor unless `0 ≤ i < length t`. `t s e text.slice`
gives the bytes from index `s` up to but not including `e`, and has no
successor unless `0 ≤ s ≤ e ≤ length t`; so `t 2 1 text.slice` has none.
`a b text.concat` gives the bytes of `a` followed by those of `b`, and `a b
text.eq` whether they are the same bytes. `a b text.lt` is lexicographic
order on bytes read as 0 to 255 (not as signed values), with a proper prefix
first: it is true when `a` is a proper prefix of `b`, or at the first index
where they differ the byte of `a` is the smaller. `text.to-bytes` gives each
byte as an `Int` from 0 to 255, and `xs text.from-bytes` has no successor if
any element of `xs` is outside 0 to 255.
The registry is checked (`dec.int64-arithmetic`):
`+`, `-`, `*` and `div` fault where the result leaves the signed 64-bit
range (for `div`, only `-2^63 div -1`) and `text.len` and every
`seq.len[T]` fault on a length that is not below 2^63, as the VM's do.
The reference runner refuses a request holding an integer outside that range
anywhere: in the program, the starting stack or a dictionary body, at any
quotation depth, and at any depth in a sequence. Adding `Text` changed `Γ` only, under `dec.real-software-direction`:
no atom, reduction rule or typing rule changed, and the metatheory below is
re-proved for the new `Γ`. The keys likewise changed only how `Γ` names and
states its primitives; progress, preservation and the linearity theorems are
proved for it once, for each of the two shapes of primitive, over data values
and over the `World` (`Primitives.lean`, `PrimitiveSafety.lean`,
`Linearity.lean`). The sequences of any type changed `Γ` alone in the
same way: its data values, their types and its primitives. The target's
encoding of a data value changed with them. The declared types
did so too, and the theorems hold for `standardGamma decls` at every `decls`.

A `World` value carries the state of the outside it stands for: the standard
input not yet read, the program's arguments, the files, and every byte
written to standard output and standard error. A file has a name, contents
(or none, when it cannot be read) and whether it may be written. A name is
a non-empty byte sequence with no zero byte, and the files are a finite map
from names. `Γ` also has the I/O primitives, whose results are fixed
functions of that state (`Firth/World.lean`,
`dec.real-software-direction` section 4). Each takes the `World` beneath its
arguments and returns it beneath its results:

| Primitive | Type | Result |
|---|---|---|
| `io.read-line` | `World → World Text Bool` | The unread input up to and including its first `\n` (byte 10), or all of it if there is none, taken from the input. The flag is `false` only when no input was left, and the text is then empty. |
| `io.read-all` | `World → World Text` | All the unread input, taken from it. |
| `io.write-out` | `World Text → World` | The bytes are added to the end of standard output. |
| `io.write-err` | `World Text → World` | The same for standard error. |
| `io.arg-count` | `World → World Int` | The number of arguments. Partial: no successor at 2^63 or more. |
| `io.arg` | `World Int → World Text Bool` | The argument at that index, from 0. The flag is `false`, and the text empty, when there is none. |
| `io.read-file` | `World Text → World Text Bool` | The contents of the file of that name. The flag is `false`, and the text empty, when the name is not valid, is not there or cannot be read. |
| `io.write-file` | `World Text Text → World Bool` | Given a name and then contents, replaces the whole contents, or adds the file. A file that is added can be read and written afterwards. When the name is not valid or the file cannot be written, the flag is `false` and the `World` is unchanged. |

No byte is decoded or translated: `\r` is an ordinary byte. No primitive of
the reference `Γ` makes or discards a `World`; a run of a well-typed program
has the one its caller put on the starting stack, and no other
(`dec.world-primitives`). These are the kernel's
keys, and a source program writes `prim io.read-line` and so on
(`dec.io-from-source`).

Rows are rest-of-stack rows. Quantification is prenex only: row variables are
bound at word signatures, never inside types. Higher-rank stack polymorphism,
subtyping, and overloading are outside v0.1 to keep inference decidable.

A row substitution `σ` maps each row variable to a stack type. `Σ[σ]` is `Σ`
with every row variable `ρ` replaced by `σ(ρ)`, inside quotation types too;
`(Σ₁ → Σ₂)[σ]` is `Σ₁[σ] → Σ₂[σ]`. `[ρ⃗ := Σ⃗]` is the substitution that
replaces each `ρᵢ` by `Σᵢ` and leaves every other row as it is. A primitive's
signature in `Γ` may mention any rows, and (PRIM) instantiates them all by
`σ`; every registry of the reference `Γ` writes its signatures over the one
row `ρ`.

The usage of `β = ι^u` is `u`. The usage of a value, `usage(v)`, is `many` for
a constant, the usage it stores for a quotation value, and `linear` for a
World value. Literal constants are always `many`, even when
`Γ` contains a linear resource type. Define `literalUsage(p) = many`, after
checking recursively that every `lit c` in `p`, including nested quotation
bodies, has a many base type. A quotation's full usage is
`quotationUsage(p,C) = literalUsage(p) ⊓ meet(usage(v) for v in C)`, where `C`
is the list of already-linear or many stack values captured by the quotation.
For a program `p`, `C(p)` is the value `v` of each `push v` atom of `p`, those
inside nested quotation bodies `[q]` included, in order; a captured quotation
value counts once, with the usage it stores. (QUOT) and value typing give a
quotation over `p` the usage `quotationUsage(p, C(p))`
(`dec.kernel-quotation-usage`). The empty meet is `many`. Thus a closed `[p]`
quotation, one with `C(p)` empty, is `many`, and every quotation written in
source is closed, since `push` exists only in the semantics (§5); a quotation
capturing a linear stack value is `linear`. The meet is
`many ⊓ many = many` and every meet involving `linear` is `linear`.

This is a kernel invariant: no linear value is introduced by a replayable
literal. Linear values arise from word inputs already on the stack, from any
primitive signature that yields a linear result, and from capture of an
already-linear stack value by `quote`. The I/O primitives, which return the
`World` they were given, are one example of a primitive that yields a linear
value, not the sole source.

`dup` and `drop` require `many`; there is no implicit `linear` to `many`
coercion. A linear value may be moved, consumed by a primitive, buried by
`dip`, or transferred into a linear quotation, but it may not be duplicated or
silently discarded.

### 4. Typing Rules

The program judgement is `Γ;D ⊢ p : Σ₁ → Σ₂`. Value and stack judgements are
`Γ;D ⊢ᵥ v : τ` and `Γ;D ⊢ᵥ V : Σ`.

```
(EMPTY)     Γ;D ⊢ ε : Σ → Σ

(SEQ)       Γ;D ⊢ a : Σ₁ → Σ₂    Γ;D ⊢ p : Σ₂ → Σ₃
            ─────────────────────────────────────
            Γ;D ⊢ a p : Σ₁ → Σ₃

(LIT)       c : ι^many ∈ Γ
            Γ;D ⊢ lit c : Σ → Σ · ι^many

(PUSH)      Γ;D ⊢ᵥ v : τ
            Γ;D ⊢ push v : Σ → Σ · τ

(QUOT)      Γ;D ⊢ p : Σ₁ → Σ₂
            Γ;D ⊢ [p] : Σ → Σ · [Σ₁ → Σ₂]^{quotationUsage(p, C(p))}

(DUP)       usage(τ) = many
            Γ;D ⊢ dup : Σ · τ → Σ · τ · τ

(DROP)      usage(τ) = many
            Γ;D ⊢ drop : Σ · τ → Σ

(SWAP)      Γ;D ⊢ swap : Σ · τ₁ · τ₂ → Σ · τ₂ · τ₁

(PICK)      usage(τ) = many
            Γ;D ⊢ pick n : Σ · τ · τ₁ ⋯ τₙ → Σ · τ · τ₁ ⋯ τₙ · τ

(ROLL)      Γ;D ⊢ roll n : Σ · τ · τ₁ ⋯ τₙ → Σ · τ₁ ⋯ τₙ · τ

(CALL)      Γ;D ⊢ call : Σ₁ · [Σ₁ → Σ₂]^u → Σ₂

(DIP)       Γ;D ⊢ dip : Σ₁ · τ · [Σ₁ → Σ₂]^u → Σ₂ · τ

(COMPOSE)   Γ;D ⊢ compose :
              Σ · [Σ₁ → Σ₂]^{u₁} · [Σ₂ → Σ₃]^{u₂}
              → Σ · [Σ₁ → Σ₃]^{u₁ ⊓ u₂}

(QUOTE)     Γ;D ⊢ quote : Σ · τ → Σ · [Σ' → Σ' · τ]^{many ⊓ usage(τ)}
            for any Σ'

(IF)        Γ;D ⊢ if :
              Σ · Bool^many · [Σ → Σ']^many · [Σ → Σ']^many → Σ'

(WORD)      D(w) = (∀ρ⃗. Σ₁ → Σ₂, _)
            Γ;D ⊢ w : (Σ₁ → Σ₂)[σ]        for any row substitution σ

(PRIM)      π : Σ₁ → Σ₂ ∈ Γ
            Γ;D ⊢ prim π : (Σ₁ → Σ₂)[σ]   for any row substitution σ
```

(WORD) and (PRIM) instantiate the rows of the declared signature, so a word
or primitive is typed at any instance of its declared signature,
`(Σ₁ → Σ₂)[σ]`; in particular under a stack deeper than its declared input,
when the whole input matches one substitution, quotation types included:
`1 2 3 prim +` types, with `+` at `(ρ · Int · Int → ρ · Int)[ρ := ρ · Int]`.
A word's signature is closed when every row it mentions is one of its `ρ⃗`;
a signature written in source is, since the parser refuses a row the
signature does not bind. On a closed signature, `(Σ₁ → Σ₂)[σ]` is
`(Σ₁ → Σ₂)[ρ⃗ := σ(ρ⃗)]`, so (WORD) is the rule
`Γ;D ⊢ w : (Σ₁ → Σ₂)[ρ⃗ := Σ⃗]`; `σ` ranges over every row so that the
substitution lemma of §6 holds for any dictionary. A source signature with
no row, such as `( -- result:Int^many )`, has no kernel stack type yet
(`todo.kernel-checked-elaboration`). (QUOTE)'s frame `Σ'` is any stack type,
not only a row, for two separate reasons. Once a word is typed under a
deeper stack, its unfolded body may have a `quote` whose frame is not a row.
Independently, `x quote y quote compose` needs one, because the second
quotation's input is the first's output. These readings are the
errata of `dec.real-software-direction` §3 (PRIM) and
`dec.kernel-row-instantiation` (WORD, QUOTE), recorded with the mechanised
rules `AtomTyping.word`, `.prim` and `.quote` in
`src/interpreter/Firth/Interpreter.lean`. (QUOT) gives `[p]` the usage of what
`p` captures, `quotationUsage(p, C(p))` of §3, which is `many` for every
quotation written in source. With `many` for every `[p]`, `[push w] dup` would
type for a `World` value `w`, and its run duplicates `w`. This is the erratum
of `dec.kernel-quotation-usage`, recorded with `AtomTyping.quotation`, whose
`programUsage p` is `quotationUsage(p, C(p))` (`programUsage_eq_captures` in
`src/interpreter/Firth/SpecTyping.lean`).

The `if` branches must both be `many` and have identical stack effects. The
unchosen branch is then safe to discard. `call` and `dip` consume their
quotation value once in the transition and accept either quotation usage.
`compose` consumes both quotation values and transfers their ownership to the
result. `quote` transfers the top value without copying it.

Value typing has one rule for each form of value in §2. It assigns
`Γ;D ⊢ᵥ c : ι^many` when `c : ι^many ∈ Γ`, assigns
`Γ;D ⊢ᵥ world s : World^linear` for every `s` (`dec.kernel-world-values`), and
assigns a quotation value its stored program effect and usage: `⟦q⟧` has the
type `[Σ₁ → Σ₂]^u` when `Γ;D ⊢ q : Σ₁ → Σ₂` and the usage `u` it stores is
`quotationUsage(q, C(q))` (`dec.kernel-quotation-usage`). S-QUOT and S-QUOTE
store that usage. S-COMP stores the meet of the usages its two inputs store,
which is `quotationUsage` of the composed body when the inputs are well typed
(`compose_stores_programUsage` in `src/interpreter/Firth/SpecTyping.lean`).
`valueTyping_iff` there proves that the mechanised `ValueTyping` is these three
rules. Stack typing is the
pointwise typing of its values against `Σ`, preserving order and usage, so the
empty stack has the type `ρ` for every row variable `ρ`. The mechanised
`StackTyping` types the
empty stack at the one row `ρ` only; `specTypedConfig_iff` in
`src/interpreter/Firth/SpecTyping.lean` proves that the two type the same
configurations, so preservation and progress hold for the stack typing stated
here (`spec_preservation`, `spec_progress`). `spec_preservation_output` is
preservation with the output stack type kept: after a step, what is left of
the program still ends at the `Σ₂` the program had.

Dictionary well-formedness requires every `D(w) = (T,p)` to satisfy
`Γ;D ⊢ p : T` while assuming all declared erased signatures, which permits
mutual recursion. The dictionary contains no refinement specifications.
Non-termination is expressible; the kernel guarantees safety, not totality.

Literal well-formedness requires every literal constant that `Γ` types
`Bool^many` to be a boolean, `true` or `false`, so that `if` can select a
branch on it. Without it, a `Γ` that typed `lit 1` as `Bool` would type
`1 [ ] [ ] if`, which has no successor and is not a primitive fault. The
reference `Γ` meets it (`LiteralTypingSound` and
`standardGamma_literalTypingSound` in `src/interpreter/Firth/PrimitiveSafety.lean`).

Primitive-signature well-formedness requires each declared `π` to have one
typed input and output stack shape, a deterministic delta operation that maps
every instance of the input shape to the same instance of the output shape and
is total on it unless `π` is declared partial, and ownership behaviour
consistent with its usage annotations. A partial primitive (`faults` in
`PrimitiveSpec`) may have no result on a well-typed stack, such as an
out-of-range index or a zero divisor.
`δ_π` may return linear resources whenever its typed signature declares a
linear result, whether or not it threads `World`; it may neither duplicate nor
silently discard a linear value. These
conditions, together with literal and dictionary well-formedness and the
syntax-directed rules, are the assumptions used by determinism and progress.

### 5. Operational Semantics

Small-step execution is over configurations `⟨V ∣ p⟩`. The administrative atom
`push v` exists only in the semantics, not surface syntax.

```
(S-LIT)     ⟨V ∣ lit c ; p⟩          → ⟨V c ∣ p⟩    (c : ι^many)
(S-PUSH)    ⟨V ∣ push v ; p⟩         → ⟨V v ∣ p⟩
(S-QUOT)    ⟨V ∣ [q] ; p⟩            → ⟨V ⟦q⟧ ∣ p⟩
(S-DUP)     ⟨V v ∣ dup ; p⟩         → ⟨V v v ∣ p⟩
(S-DROP)    ⟨V v ∣ drop ; p⟩        → ⟨V ∣ p⟩
(S-SWAP)    ⟨V v₁ v₂ ∣ swap ; p⟩    → ⟨V v₂ v₁ ∣ p⟩
(S-PICK)    ⟨V v v₁ ⋯ vₙ ∣ pick n ; p⟩ → ⟨V v v₁ ⋯ vₙ v ∣ p⟩
(S-ROLL)    ⟨V v v₁ ⋯ vₙ ∣ roll n ; p⟩ → ⟨V v₁ ⋯ vₙ v ∣ p⟩
(S-CALL)    ⟨V ⟦q⟧ ∣ call ; p⟩      → ⟨V ∣ q ; p⟩
(S-DIP)     ⟨V v ⟦q⟧ ∣ dip ; p⟩     → ⟨V ∣ q ; push v ; p⟩
(S-COMP)    ⟨V ⟦q₁⟧ ⟦q₂⟧ ∣ compose ; p⟩ → ⟨V ⟦q₁ ; q₂⟧ ∣ p⟩
(S-QUOTE)   ⟨V v ∣ quote ; p⟩       → ⟨V ⟦push v⟧ ∣ p⟩
(S-IF-T)    ⟨V true ⟦q₁⟧ ⟦q₂⟧ ∣ if ; p⟩ → ⟨V ∣ q₁ ; p⟩
(S-IF-F)    ⟨V false ⟦q₁⟧ ⟦q₂⟧ ∣ if ; p⟩ → ⟨V ∣ q₂ ; p⟩
(S-WORD)    ⟨V ∣ w ; p⟩             → ⟨V ∣ body_D(w) ; p⟩
(S-PRIM)    ⟨V V_args ∣ prim π ; p⟩ → ⟨V V_results ∣ p⟩ per δ_π from Γ
```

`call` and `w` unfold by program concatenation. There is no return stack, so
the semantics is a pure rewrite system. Effectful primitives thread the
linear `World` value, `world s` (§2). `S-LIT` can therefore only push a many
literal; it never introduces a linear resource. Terminal configurations are `⟨V ∣ ε⟩`. Under a
`Γ` and `D` that meet the literal, primitive-signature and dictionary
well-formedness conditions of §4, every other well-typed configuration can
take a step, except one whose next atom is a partial primitive whose `δ_π`
has no result on the stack: that run stops there with a primitive fault.

### 6. Metatheory Obligations

Lean mechanisation targets zero admitted proofs (S1):

1. **Determinism.** Every configuration has at most one successor.
2. **Preservation.** A step from a well-typed configuration produces a
   well-typed configuration with an appropriately residual stack type. In
   particular, `S-QUOTE` preserves the captured value's usage in the resulting
   quotation ownership footprint, and `S-LIT` preserves the many-only literal
   invariant. It rests on the substitution lemma: a typing derivation stays a
   derivation when every row in it is replaced by a stack type, which is why
   (WORD) ranges over every row and (QUOTE) over every frame.
3. **Progress.** Under the literal, primitive-signature and dictionary
   well-formedness conditions of §4, every well-typed non-terminal
   configuration steps, or its next atom is a primitive declared partial
   whose `δ_π` has no result on the stack (a primitive fault, the one way a
   well-typed run may stop early).
4. **At-most-once linearity safety.** Over every finite execution trace, no
   linear value is duplicated, silently discarded, or consumed by two distinct
   events. Divergence may leave a linear value live indefinitely.
5. **Conditional exact-once.** Exact-once consumption is proved only for an
   execution with an explicit termination premise and a terminal configuration
   with empty linear residue, or with one linear value left, the `World` the
   run hands back (`dec.world-primitives`). In the second case every other
   linear value was consumed exactly once and the `World` was not consumed. A
   terminating trace that leaves any other linear value on the terminal stack
   is a linearity failure, even though divergence may leave a value live
   indefinitely.
6. **Cost invariance.** Cost is well-defined and compositional over `SEQ`
   under the parameterised table in §8.

### 7. Effects

Effects are represented by the linear base type `World` in `Γ`. An effectful
primitive has a signature `Σ · World^linear · args → Σ · World^linear · results`.
The single ordered World thread is normative for v0.1. The `World` value
carries the state of the outside (§3), so an effectful primitive is a
deterministic function on the stack like any other and the reduction relation
has no separate notion of effect. Pure programs do not mention `World`. In the
target encoding and on the VM the token is a marker with no payload; the state
it stands for is the host's. The kernel does not define
observational refinement for effectful word replacement. That question remains
the registered proposed gap
`dec.gap-firth-runtime-patch-should-effectful-verified-patch-compatibility-use-an`.

### 8. Cost Semantics

Each step carries a cost from the uninstantiated total table `κ`: `κ(a)` for
kernel atoms, `κ(π)` for primitives, and `κ(unfold)` for `S-WORD`. A trace cost
is the sum of its step costs. Targets instantiate `κ`; concrete target values
belong to the VM target specification. The kernel guarantees determinism and
compositionality of cost, not a target-specific bound. `κ(π)` is one number
per primitive, so it counts steps, not the bytes a step touches: in the
reference table every text and I/O primitive costs 1, whatever the length of
its operands or the bytes it reads or writes (`todo.bulk-primitive-cost`).

### 9. Dictionary and Patch Layering

The kernel dictionary `D` stores only erased entries `(WordType, Program)`.
`WordType` is the prenex stack effect, including usage annotations, and never
contains refinements. The elaborator owns the public contract
`C(w) = (WordType, Spec)`.

A v0.1 replacement has two independent obligations:

1. **Kernel dictionary preservation.** The replacement has exactly the old
   erased `WordType`, its body checks against that type under the dictionary,
   and dictionary well-formedness is reconstructed.
2. **Elaborator refinement subsumption.** The replacement specification
   subsumes the old contract by weakening accepted inputs and strengthening
   guaranteed outputs. These obligations are discharged by Lean or the
   elaborator's approved SMT fragment.

Effectful-word observational refinement is outside the v0.1 freeze. Equal
`World` positions prove only ordered at-most-once token use, not equality of
external actions. Such patches require the proposed gap to be resolved before
they can be admitted.

### 10. What the Kernel Deliberately Excludes

- Refinement types, SMT obligations, and functional-correctness specifications
  live in the elaborator and Lean.
- Namespaces, naming grammar, vocabularies, and visibility are surface
  concerns that erase to dictionary entries.
- Named locals desugar to `pick`/`roll`/`dup`/`swap` patterns.
- Concurrency is outside v0.1. A future partitioned World-token extension may
  be proposed without changing this freeze.
- Higher-rank rows, subtyping, overloading, and implicit usage coercions are
  excluded to protect decidability and inference.

### 11. Open Questions Register

The following are mechanisation questions that do not alter the frozen v0.1
rules: usage formalisation as kinds or capability flags; proof details for the
World token; whether Bool is
also offered through a Church encoding. OPEN-3 is resolved by the accepted
decision `dec.gap-firth-language-kernel-open-3-validate-quotation-usage-meet-inference`.

### 12. Relationship to Requirements

R1 and R2 are covered by the minimal atom set and kernel target. R3 is covered
by prenex rows, no subtyping, and syntax-directed rules. R4 is covered by
usage-aware values and the at-most-once obligations. R5 is defined by §5. R7
is covered by §9. R10 is covered by §8. R11 follows from the absence of an
environment and from word meaning being determined by body and erased callee
signatures. R15 is enabled by keeping specifications in the elaborator.

### 13. Freeze Checklist

The Lean v0.1 definitions must agree with this document on the atom set,
`Γ` versus `Σ` notation, value and stack typing (constants, quotation values
and World values), recursive quotation usage
(`quotationUsage(p, C(p))` in (QUOT) and in value typing),
the `if` many and equal-effect premises, row substitution in (WORD) and
(PRIM) (inside quotation types too) and (QUOTE) at any frame, administrative
`push`, primitive-signature well-formedness (a deterministic `δ_π` that maps
each instance of its input to the same instance of its output, total unless
declared partial, with ownership consistent with its usages), literal and
dictionary well-formedness, determinism, preservation and the substitution
lemma it rests on, progress with its primitive-fault exception, finite-trace
at-most-once safety, conditional exact-once termination, World threading,
erased patch obligations, and the parameterised total cost table. Any
mismatch is a governed erratum, not an implicit specification change.
