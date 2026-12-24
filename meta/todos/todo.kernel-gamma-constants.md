---
node: firth.language.kernel
status: open
created: 2026-12-24
---

# Say what a constant of `Γ` is, in the specification or in Lean

## Goal

Section 1 of `files/firth-kernel-spec-draft.md` says that the metatheory
quantifies over every well-formed `Γ`. The specification does not say what a
constant is. Lean does: every constant is written as one of the data values of
section 3 (`Literal` in `src/interpreter/Firth/Data.lean`).

That fixes how a constant is written, not which constants a `Γ` has or what
their types are. `Gamma.literalType` (`src/interpreter/Firth/Interpreter.lean`) is
any partial function from those values to base types. So another countable set of
constants, floating-point numbers for example, is covered by encoding it: give
each constant a data value of its own, such as a node that holds its number, and
let `Γ` give that value the constant's type. That the encoded calculus is the
one meant, up to the names of its constants, is an argument and not a theorem.

The rest of a `Γ` is not part of this gap. The names of its base types and
primitives are open (`DataType.named`, `PrimKey.named`), and so a primitive's
operand and result types are open; it leaves the stack below them as it is
(section 3, `dec.primitive-keys`). A linear base type other than `World` has no
value in section 2 of the specification, and none in Lean
(`linear_base_value_is_world`).

## Acceptance criteria

One of these, by an accepted decision:

- the specification says that the constants are the data values of section 3; or
- the constants are a parameter of the Lean kernel, with the theorems proved
  again and the reference `Γ` an instance; or
- a theorem in Lean carries type safety and determinism from the encoding to
  any set of constants that has one.

## Traceability

Goal S1 in `docs/roadmap.md`. A new kind of data value needs its own decision
either way (`AGENTS.md` rule 7).
