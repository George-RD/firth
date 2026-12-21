---
id: dec.kernel-quotation-usage
nodes: [firth.language.kernel, firth.toolchain.interpreter]
status: accepted
related: [dec.kernel-world-values, dec.kernel-row-instantiation, dec.real-software-direction, dec.kernel-spec-freeze, dec.agent-development-rules]
date: 2026-12-17
---
# (QUOT) gives a quotation the usage of what it captures

## Context

`files/firth-kernel-spec-draft.md` §3 defines a quotation's full usage as
`quotationUsage(p,C) = literalUsage(p) ⊓ meet(usage(v) for v in C)`, where `C`
is the list of stack values the quotation captures, and says "a closed `[p]`
quotation is `many`, while a quotation capturing a linear stack value is
`linear`". The (QUOT) rule of §4 does not use that definition. It gives every
quotation atom the usage `many`:

```
(QUOT)      Γ;D ⊢ p : Σ₁ → Σ₂
            Γ;D ⊢ [p] : Σ → Σ · [Σ₁ → Σ₂]^many
```

and value typing "assigns a quotation value its stored program effect and
usage", without saying which usage a quotation value may store.

The program judgement types `push v` (rule (PUSH)), so a quotation body can
hold a captured value. Take `w`, a `World` value (`World` is linear). Then
`[push w] dup` types under (QUOT) as written: the body `push w` types at
`ρ → ρ · World`, (QUOT) gives `[push w]` the usage `many`, and `dup` accepts a
`many` value. (The specification had no typing rule for `w` itself. That
is a separate gap, closed by `dec.kernel-world-values`, which this witness
relies on.) Its run (S-QUOT, then S-DUP) leaves two quotations that each
hold `w`, so one linear value is duplicated. Obligation 4 of §6 (at-most-once
linearity safety) is then false for a well-typed configuration.

The mechanised rules do not have this defect. `AtomTyping.quotation`
(`src/interpreter/Firth/Interpreter.lean`) gives `[p]` the usage
`programUsage p`, and `ValueTyping.quotation` types a quotation value only
with the stored usage `programUsage` of its body. `programUsage` is the meet of
the usages of the values in the body's `push` atoms, nested quotation bodies
included, which is §3's `quotationUsage(p, C)` with `C` read as those values.
So the specification's (QUOT) disagrees with its own §3 and with the Lean, and
§13 calls any such mismatch a governed erratum. The disagreement was found
while checking S1 (`todo.kernel-typing-row-instantiation`).

No program written in source shows the difference: `push` exists only in the
semantics (§5), so a quotation written in source captures nothing and both
readings give it `many`. Configurations reached by running source programs
should not show it either, since execution puts `push` only at the top level
of a program or of a quotation value's body, never inside a nested quotation
atom; that is an argument, and no theorem here states it. But preservation and
progress are stated for every well-typed configuration, and `[push w] dup` is
one under (QUOT) as written.

## Decision

1. **(QUOT).** The specification's (QUOT) gives `[p]` the usage
   `quotationUsage(p, C(p))`:

   ```
   (QUOT)      Γ;D ⊢ p : Σ₁ → Σ₂
               Γ;D ⊢ [p] : Σ → Σ · [Σ₁ → Σ₂]^{quotationUsage(p, C(p))}
   ```

   §3 defines `C(p)`: the value `v` of each `push v` atom of `p`, those inside
   nested quotation bodies `[q]` included, in order. A captured quotation
   value counts once, with the usage it stores (what it captures in turn is
   already in that usage). `literalUsage(p)` is `many` once every literal is
   checked, so this is the meet of the usages of `C(p)`, and `many` when
   `C(p)` is empty. Every quotation written in source has `C(p)` empty, so for
   source programs (QUOT) is unchanged.
2. **Value typing.** A quotation value `⟦q⟧` has the type `[Σ₁ → Σ₂]^u` when
   `Γ;D ⊢ q : Σ₁ → Σ₂` and the usage `u` it stores is
   `quotationUsage(q, C(q))`. S-QUOT and S-QUOTE store exactly that usage.
   S-COMP stores the meet of the usages its two inputs store, which is
   `quotationUsage` of the composed body when both inputs are well typed
   (`compose_stores_programUsage` in `src/interpreter/Firth/SpecTyping.lean`).
   An input with no type can store another usage, and then the result can too
   (`compose_of_stale_input` in `src/interpreter/FirthSpecTypingTest.lean`).
   Without this, a `⟦push w⟧` that stored `many` would type at `many`,
   and the same duplication would follow.
3. **The Lean does not change.** `AtomTyping.quotation`,
   `ValueTyping.quotation`, `programUsage`, `step` and every theorem stay as
   they are. `programUsage_eq_captures` (new, in
   `src/interpreter/Firth/SpecTyping.lean`) proves that `programUsage p` is
   §3's `quotationUsage(p, C(p))`, with `C(p)` as `Program.captures p` and
   `usage(v)` as `quotationUsage v` (`quotationUsage_of_typing`).
4. **The specification.** §3 gains the definition of `C(p)`; §4's (QUOT),
   the paragraph after the rules and the value typing paragraph say what
   points 1 and 2 say; §13's freeze checklist names (QUOT) and value typing
   under "recursive quotation usage".

## Evidence

In the PR that adds this record:

- `programUsage_eq_captures`, `atomUsage_eq_captures` and
  `programUsage_of_captures_nil` in `src/interpreter/Firth/SpecTyping.lean`:
  the mechanised usage is §3's `quotationUsage(p, C(p))`, and `many` when
  `p` captures nothing.
- In `src/interpreter/FirthSpecTypingTest.lean`:
  `quotPushWorldDup_typed_at_many` (the premise of (QUOT) as written holds
  for `[push (world 0)]`, and `dup` types after it at `many`, so (QUOT) as
  written types `[push (world 0)] dup`); `quotPushWorldDup_duplicates` (two
  steps from the empty stack leave two quotations, each holding `world 0`);
  `quotPushWorldDup_untyped` (the mechanised judgement, which this erratum
  writes into the specification, refuses the program);
  `quotPushWorldDup_successor_untyped` (the configuration after S-QUOT has
  no typing, so keeping `many` would also break preservation);
  `staleQuotationValue_untyped` (value typing refuses a `⟦push (world 0)⟧`
  that stored `many`); and `addOne_usage` (a quotation written in source is
  still `many`).
- §3's definition of `quotationUsage`, which (QUOT) now uses.

## Rejected alternatives

- **Keep (QUOT) at `many` and change the Lean to match.** The interpreter's
  S-QUOT stores `programUsage p`, so the configuration after the first step
  of `[push w] dup` would have no typing (`quotPushWorldDup_successor_untyped`)
  and preservation would be false. Making S-QUOT store `many` instead would
  make the run that duplicates `w` well typed throughout, and at-most-once
  linearity would be false. Either way a proved theorem breaks.
- **Forbid `push` inside quotation atoms.** A syntactic side condition (a
  quotation atom's body is `push`-free) would also remove the
  counterexample, and by the argument in the context execution would keep
  it. But it adds a well-formedness premise to every
  configuration and every theorem that quantifies over them, and it rules
  out programs that the mechanised judgement already types soundly. It
  narrows the kernel to avoid stating a usage the Lean already computes.
- **Give every quotation atom `linear`.** Sound, but a quotation written in
  source could then not be duplicated or dropped, against §3's "a closed
  `[p]` quotation is `many`", and the mechanised judgement would have to
  change.

## Consequences

- `files/firth-kernel-spec-draft.md` §3, §4 and §13 carry the erratum.
- No Lean definition, theorem or pin changes. The S1 row of
  `docs/roadmap.md` is updated in its own PR (`AGENTS.md` rule 1), which can
  cite this record for the (QUOT) disagreement.
- Any later change to how quotations capture values (first-class data,
  closures over more than one value) states its usage through `C(p)`, so the
  specification and `programUsage` stay one definition.

## Approval

Accepted on 17 December 2026 by the coordinating agent
(`https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K`), under the
delegation of `dec.real-software-direction`. The implementing agent recorded it
and did not approve it. The PR that adds it gets the independent review of
`AGENTS.md` rule 14, which checks the decision as well as the diff (`AGENTS.md`
"Who decides"). The maintainer can reverse it.
