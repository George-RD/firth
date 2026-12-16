---
id: dec.kernel-row-instantiation
nodes: [firth.language.kernel, firth.toolchain.interpreter]
status: accepted
related: [dec.real-software-direction, dec.kernel-spec-freeze, dec.kernel-indexed-shuffles, dec.agent-development-rules]
date: 2026-12-16
---
# Row instantiation in (WORD) and (PRIM), and (QUOTE) at any frame

## Context

`dec.real-software-direction` section 3 approves one erratum to the kernel
typing rules: (PRIM) instantiates the row of the primitive's signature, as
(WORD) does for a word. It asks for the mechanised `AtomTyping` rules for
`word` and `prim` to gain that instantiation, with preservation, progress,
determinism and the linearity theorems re-proved, and it says "No other
typing rule changes". `todo.kernel-typing-row-instantiation` carries the
work, and asks for the reading of (QUOTE)'s "where Σ' is a fresh row" to be
settled by an accepted decision record.

Before this change, in `src/interpreter/Firth/Interpreter.lean`,
`AtomTyping.word` typed a word only at exactly its entry's type,
`AtomTyping.prim` typed a primitive only at exactly its declared signature,
and `AtomTyping.quote` gave the quotation it builds a bare row variable as
its input. PR #270 proved, at 276697d, that `1 2 3 prim +`, a word called
under a deeper stack, `core.min-int`, `fact-acc`, `1 5 quote call` and
`x quote y quote compose` had no derivation.

Three things follow once (WORD) and (PRIM) instantiate rows.

1. Preservation needs a substitution lemma. A call `w` typed at an instance
   `(Σ₁ → Σ₂)[σ]` unfolds to `w`'s body, which `DictionaryWellTyped` types
   only at `Σ₁ → Σ₂`; the body must then be typed at the instance. That is
   the statement "a derivation stays a derivation when every row in it is
   replaced", proved by induction on the derivation.
2. That lemma is false with (QUOTE) as mechanised. Take `w : ∀ρ. ρ·τ → ρ·τ`
   with body `quote call`, which types only with the quotation's input the
   row `ρ`. Call it at `ρ := ρ·Int`. The unfolded body must type `quote` at
   `ρ·Int·τ → ρ·Int·[ρ·Int → ρ·Int·τ]`, and no instance of the rule gives a
   quotation whose input is `ρ·Int`, which is not a row. So preservation
   would be false, not only unproved. Independently, `5 1 quote call` has no
   derivation: `call` needs the quotation's input to equal `ρ·Int`.
3. The lemma is also false if (WORD)'s substitution moves only the declared
   row variables `ρ⃗` and nothing checks that a dictionary entry's type binds
   every row it mentions. Take `w0 : ρ → ρ·Int` with no declared row
   variables (so `ρ` is free) and `v : ∀ρ. ρ → ρ·Int` with body `w0`. Then
   `v`'s body types at `v`'s type, with `w0` at the identity. Call `v` at
   `ρ := ρ·Bool`: the unfolded body is `w0` at `ρ·Bool → ρ·Bool·Int`, which
   moves `w0`'s free row, so no restricted instance types it. `AtomTyping`
   does not read `rowVariables` today.

## Decision

1. **(QUOTE).** The quotation's frame `Σ'` is any stack type. In the
   specification "where Σ' is a fresh row" becomes "for any Σ'". In Lean,
   `AtomTyping.quote` takes `{stack frame : StackType} {type : ValueType}`
   and types `quote : stack·type → stack·[frame → frame·type]^(many ⊓
   usage(type))`. This is what instantiating a fresh row gives, and it is the
   one reading under which the substitution lemma holds.
2. **(WORD) and (PRIM).** Each takes an unrestricted row substitution
   `σ : String → StackType` (`RowSubst`), with the equations as premises:
   `∃ entry σ, D name = some entry ∧ entry.type.input.subst σ = input ∧
   entry.type.output.subst σ = output`, and the same for a primitive's
   specification. `StackType.subst` and `ValueType.subst` replace rows inside
   quotation types too. Because `σ` is unrestricted, (WORD) instantiates every
   row of the entry's signature, not only `ρ⃗`. On a closed signature (every
   row it mentions is in `ρ⃗`, as every signature written in source is, since
   the parser refuses an unbound row) this is the specification's
   `(Σ₁ → Σ₂)[ρ⃗ := Σ⃗]`: `word_rule_closed` in
   `src/interpreter/Firth/KernelMetatheory.lean` proves it. (PRIM) is the
   erratum section 3 of `dec.real-software-direction` approves, stated with
   the same `σ`. The specification's (WORD) and (PRIM) say so.
3. **The premises of the metatheory.** `PrimitivesPreserve` and
   `PrimitivesTotal` quantify over `σ`: a primitive's delta maps a stack typed
   at any instance of its input to one typed at the same instance of its
   output, and is total there unless the primitive is declared partial.
   `LiteralTypingSound` is weakened to the one fact progress uses: a literal
   typed `Bool` is a boolean. A weaker premise makes progress stronger, not
   narrower.
4. **The fault erratum.** The specification's progress already had an
   exception in Lean (`PrimitiveFault`, `src/interpreter/Firth/Progress.lean`)
   that its text lacked: a primitive declared partial may stop a well-typed
   run. Section 5 and section 6's progress obligation now say so, and the
   primitive well-formedness paragraph of section 4 no longer calls every
   delta total. `dec.real-software-direction` section 3 asks for this
   erratum; it is recorded here with the rules it accompanies.
5. **Unchanged.** The atoms, the reduction rules, `step`, `Gamma`,
   `PrimitiveSpec`, value typing and stack typing do not change.
   `StackTyping.empty` still types the empty stack at the row `ρ`: a concrete
   stack type bottoms out at `ρ`, and instantiation maps a signature's rows
   onto it. The kernel stays syntax directed: substitution is a theorem
   (`ProgramTyping.subst`), not a rule.

This amends the sentence "No other typing rule changes" in section 3 of
`dec.real-software-direction`: (QUOTE) changes too, and (WORD)'s
substitution ranges over every row. That record's text is not edited; this
record supersedes that sentence.

## Evidence

In the PR that adds this record: the substitution theorem
(`ValueTyping.subst`, `AtomTyping.subst`, `ProgramTyping.subst`), with
`StackType.subst_comp`, `pickAt_subst`, `rollAt_subst` and
`word_rule_closed`, in `KernelMetatheory.lean`; `preservation`, `progress`,
`defaultGamma_primitivesWellFormed`, `adapterGamma_primitivesWellFormed`,
`int64Gamma_primitivesWellFormed`, `backward_adequacy` and
`trace_backward_adequacy` re-proved for the repaired judgement; and the
derivations and refutations in `src/interpreter/FirthTypingTest.lean`. The
PR description lists the commands and the planted bugs each check rejects.

## Rejected alternatives

- **Restrict (WORD)'s substitution to `ρ⃗`, as the specification's text
  reads.** It matches the text, but by point 3 of the context it breaks the
  substitution lemma for any entry with a free row. Keeping it would need a
  closedness premise in `DictionaryWellTyped` and in every theorem that uses
  it, and a check of `rowVariables` in `AtomTyping`, to give the same typings
  on the closed signatures that occur. A source signature with no row,
  written over a free row as the kernel needs, is exactly the `w0` of point
  3: the restricted rule would confine such a word to the whole stack, but
  only by breaking the substitution lemma.
- **Keep (QUOTE) at a bare row.** Preservation is then false (point 2), and
  the closures erasure builds for a quotation capturing two or more locals,
  `x quote y quote compose [ locals { x y } { s } ] compose`, have no
  derivation.
- **A frame constructor in `ProgramTyping`, or a framing theorem instead of
  instantiation in the rules.** A frame constructor makes the judgement not
  syntax directed and adds a case to every inversion in preservation,
  progress and backward adequacy. A framing theorem cannot be proved by
  induction, because its base cases (`prim`, `word`, `quote`) are exactly
  the missing derivations.

## Consequences

- `files/firth-kernel-spec-draft.md` sections 3, 4, 5 and 6 carry the
  rules and errata above.
- `todo.kernel-typing-row-instantiation` records the evidence against each
  of its criteria. The S1 row of `docs/roadmap.md` is updated in its own PR
  (`AGENTS.md` rule 1).
- A signature with no row at all, such as `core.example`'s
  `( -- result:Int^many )`, has no kernel stack type: a kernel stack type
  always ends in a row. Under the rule accepted here no encoding settles
  this. (WORD)'s `σ` moves every row, and `AtomTyping.word` does not read
  `rowVariables`, so whatever row such a signature is written over, a call
  to the word is typed under any stack, where the elaborator types it only
  on the whole stack. With the free-row encoding the tests use, the kernel
  types `5 core.example` (`coreExample_called_deeper` in
  `src/interpreter/FirthTypingTest.lean`), and the elaborator refuses it with
  `firth.type.word-input-mismatch`. The kernel is wider than the elaborator
  for these words, which is safe, since preservation and progress hold for
  the wider judgement. `todo.kernel-checked-elaboration` carries the gap: its
  checker states the mapping it uses, this width, and what a planted
  elaborator bug can and cannot show here. Making the kernel match the
  elaborator would need a kernel change under its own decision (`AGENTS.md`
  rule 7).

## Approval

Accepted on 16 December 2026 by the coordinating agent
(`https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K`), under the
maintainer's delegation of 9 December 2026 (`dec.real-software-direction`),
as the coordinator's decision on the data design's kernel typing questions,
recorded in full here. The implementing agent recorded it and did not approve it. The PR that adds it
gets the independent review of `AGENTS.md` rule 14, which checks the
decision as well as the diff. The maintainer can reverse it.
