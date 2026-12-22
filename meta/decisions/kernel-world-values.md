---
id: dec.kernel-world-values
nodes: [firth.language.kernel, firth.toolchain.interpreter]
status: accepted
related: [dec.kernel-quotation-usage, dec.kernel-row-instantiation, dec.real-software-direction, dec.kernel-spec-freeze]
date: 2026-12-21
---
# The specification has World values and types them at `World^linear`

## Context

§2 of `files/firth-kernel-spec-draft.md` had two forms of value, a literal
constant `c` and a quotation value `⟦p⟧`, and §4's value typing had a rule for
each: `ι^many` for a constant and the stored effect and usage for a quotation
value. But §3 makes `World` a linear base type and says that a primitive may
yield a linear value, §7 threads a `World` through effectful primitives, and
§5's S-PRIM puts what `δ_π` returns on the stack. So the semantics creates a
value that §2 does not list and §4 does not type. It cannot be a constant:
constants are always `many` (§3).

Preservation is false for that text. `⟨· ∣ prim makeWorld⟩` is well typed in
the reference `Γ`, and its successor holds a World value that has no type.

The mechanised definitions do not have the gap: `Value.world`
(`src/interpreter/Firth/Interpreter.lean`) is the value and
`ValueTyping.world` types it at `World^linear`. The independent review of the
PR that adds this record found the difference. §13 calls such a mismatch a
governed erratum.

## Decision

1. **Syntax.** §2's Value grammar gains `world n`, `n` a natural number. No
   atom written in source makes one: it is on the stack at the start, or a primitive's `δ_π`
   returns it.
2. **Value typing.** `Γ;D ⊢ᵥ world n : World^linear`, for every `n`, as
   `ValueTyping.world` has it.

   > **Items 1 and 2 amended on 21 December 2026** by `dec.world-primitives`:
   > `world n` is now `world s`, with `s` the state of the outside, still typed
   > at `World^linear` for every `s`. `makeWorld` has left the reference `Γ`, so
   > the planted case under Evidence runs at a registry that adds a primitive
   > yielding a World.

3. **Usage.** §3 states `usage(v)` for the three forms of value: `many` for a
   constant, the stored usage for a quotation value, `linear` for a World
   value. This is `quotationUsage` on values in the Lean.
4. **The other values.** The Lean `Value` has three constructors: `literal`,
   `quotation` and `world`. The six forms of `Literal` (integer, boolean,
   unit, integer sequence, boolean sequence and text) are constants `c`, which
   §4 types at the base type `Γ` gives them. No other form of value is missing
   from the specification.
5. **The Lean does not change.** `Value`, `ValueTyping`, `step` and every
   existing theorem stay as they are. `valueTyping_iff` (new, in
   `src/interpreter/Firth/SpecTyping.lean`) proves that `ValueTyping` is
   exactly §4's three rules. It matches on the value with no default case, so
   a new form of value does not build until its rule is stated.

## Evidence

In the PR that adds this record:

- `valueTyping_iff` in `src/interpreter/Firth/SpecTyping.lean`.
- In `src/interpreter/FirthSpecTypingTest.lean`:
  `oldValueRules_break_preservation` (with only the two old value rules,
  `⟨· ∣ prim makeWorld⟩` is typed and steps to an untyped configuration) and
  `madeWorld_typed` (with the World rule that successor is typed, at
  `ρ · World^linear`).

## Rejected alternatives

- **Qualify the specification's claim and file a todo.** This would have been
  a smaller edit, but the claim that preservation holds for the stated typing
  would stay false, and S1 asks for exactly that claim.
- **Make a World value a constant, typed at its declared `ι^u ∈ Γ`.** Then
  `lit c` could name a World, and §3's invariant that no linear value is
  introduced by a replayable literal would need a side condition on (LIT) and
  S-LIT. The Lean keeps the two apart.
- **A value form for every linear base type a `Γ` may declare.** The Lean
  `BaseType` is a fixed list whose one linear type in the reference `Γ` is
  `World`, so such a rule would describe values that do not exist. A later
  resource type adds its value form and rule with its own decision.

## Consequences

- §2, §3, §4, §5 and §13 of the specification carry the erratum.
- No existing Lean definition or theorem changes, and no pin moves.
- `[push w] dup`, the witness of `dec.kernel-quotation-usage`, uses a World
  value `w`, which the specification now types.

## Approval

Accepted on 21 December 2026, approved by the coordinator
(`https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K`) under the
delegation in `dec.real-software-direction`. The implementing agent recorded
it and did not approve it. The PR that adds it gets the independent review of
`AGENTS.md` rule 14, which checks the decision as well as the diff. The
maintainer can reverse it.
