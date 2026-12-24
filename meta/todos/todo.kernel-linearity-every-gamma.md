---
node: firth.language.kernel
status: open
created: 2026-12-24
---

# Prove linearity for every well-formed `Γ`, not for the reference `Γ` only

## Goal

Section 6 of `files/firth-kernel-spec-draft.md` lists linearity, obligations 4 and
5, among those proved over every well-formed `Γ` (section 1). A primitive of such a
`Γ` may consume a linear value, and may make one when its signature declares it
(sections 3 and 4).

`standardGamma_run_linear` (`src/interpreter/Firth/Linearity.lean`) proves both
obligations for the reference `Γ`, at any declared types. None of its primitives
makes or consumes a linear value: the I/O primitives hand back the `World` they
were given. The definitions under the theorem say so of every `Γ`:
`PrimitiveStackContract` has two forms, data replaced by data, alone or above one
`World` that stays. So for a `Γ` with a total, well-typed primitive
`close : World^linear →`, the run of `close` from a `World` is typed and has no
tagged run at all (shown by an independent review on 24 December 2026, in Lean,
not in the repository).

Type safety and determinism are proved for every well-formed `Γ`. This is about
linearity only.

## Acceptance criteria

- Section 4 asks that a primitive's ownership behaviour is consistent with its
  usage annotations. Lean states that condition for any `Γ`: a primitive consumes
  the linear operands it does not hand back, makes the linear results its
  signature declares, and neither duplicates nor silently discards one.
- Obligations 4 and 5 are proved for every `Γ` that meets it, with the
  well-typed start and dictionary as the only other premises. The theorem for
  the reference `Γ` is an instance.
- Planted cases: a `Γ` with a primitive that consumes a `World` and one with a
  primitive that makes a linear value are covered, and a primitive that copies
  its linear operand does not meet the condition.

Or an accepted decision restricts obligations 4 and 5 to a `Γ` whose primitives
neither make nor consume a linear value, and says who approved it (`AGENTS.md`
rule 2).

## Traceability

Goal S1 in `docs/roadmap.md`: the PRD's S1 names type safety and determinism, and
the specification files linearity under it. `dec.world-primitives`,
`todo.linearity-contract-registries`.
