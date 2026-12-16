---
node: firth.language.types
status: open
created: 2026-12-15
---

## Goal

Text is a value, end to end (`dec.real-software-direction` sections 2 and 11,
work order line 2; roadmap R1). Today text and character literals parse and
are then refused with `firth.elaboration.unsupported-literal`, and no host can
hold a text value.

## Acceptance criteria

- `Text` is a base type and a literal form in the kernel's `Γ` definitions in
  Lean (`Literal`, `BaseType`, value typing). A text value is a sequence of
  bytes, always `many`. The kernel specification's section on `Γ` says so in
  the same PR.
- All three registries (`defaultGamma`, `adapterGamma`, `int64Gamma`) gain the
  byte-level primitives: length, byte at an index, slice, concatenation,
  equality, bytewise order, to `Seq Int` and from `Seq Int`. A primitive that
  can fail (an index out of range, a `Seq Int` element outside 0..255)
  is declared partial and faults, and the progress premises
  (`PrimitivesWellFormed`) are re-proved for each registry.
- Each primitive has a reference semantics, a kernel cost, a compiler
  lowering, a Lean target semantics and its agreement lemma, so that
  `compileWords_correct` covers it and names no new exception.
- The Rust VM implements each primitive, and `kernel.tsv` fixtures cover it.
- Surface: `"..."` with its escapes elaborates to a `Text` literal, in UTF-8;
  `Text` is a source type name in stack effects. A character literal either
  elaborates to the `Int` of its code point or stays refused, and
  `spec/surface/syntax.md` says which.
- Host JSON: a JSON string in a starting stack is a `Text`, and a `Text`
  result prints as a JSON string. The encoding of bytes that are not valid
  UTF-8 is stated and tested.
- Examples with expected results written by hand (rule 10) run on the VM and
  the reference interpreter with the same result, and include each fault.
  Planted bugs show the new checks fail (rule 9).
- `docs/getting-started.md`, `docs/firth-agent-guide.md` and
  `examples/programs/README.md` describe text. They are S7 inputs, and the PR
  says so.
- No `sorry`, `admit`, `axiom` or new `native_decide` (rule 11).

Not in this todo: a sequence of texts (`todo.first-class-data`), text words
written in Firth such as split and join (`todo.standard-library`), and the
allocator on ID strings (`todo.real-programs`).

## Traceability

Carries the first acceptance item of `todo.language-text-values` (2 October
2026), which this replaces as the working todo. Its second item moved to
`todo.first-class-data` and its third to `todo.real-programs`.
