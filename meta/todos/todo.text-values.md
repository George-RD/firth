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

## Progress

15 December 2026, branch `claude/text-values`:

- Kernel `Γ`: `Literal.text (bytes : List UInt8)`, `BaseType.text`, always
  `many`, and the eight primitives listed above in `defaultGamma`,
  `adapterGamma` and `int64Gamma`. `text.at`, `text.slice` and
  `text.from-bytes` are declared faulting; `int64Gamma` also checks
  `text.len`. Progress, preservation, linearity contracts and tag lifts are
  re-proved for each registry. No atom, reduction rule or typing rule
  changed.
- Compiler: text lowers to target tag 4, with `ValRel.text`, an agreement
  lemma per primitive and `prim_agree` over all 31 primitives, so
  `compileWords_correct` covers text with no new exception.
- VM: tag 4 values, the eight primitives, text literals, `kernel.tsv` rows
  (one per primitive) and the portable JSON form. Target `Γ` version 9
  (adapter "0.9").
- Production executor: `Text` slots, and the eight primitives guarded so
  that `textAt`, `textSlice`, `textConcat`, `textLen`, `textEq` and `textLt`
  copy no text; `textToBytes` and `textFromBytes` copy their input for undo.
  Its corpus has a success case for each primitive and every text fault with
  a hand-written trap and location, and `check_vm_executor_agreement.py` runs
  every text example on both executors.
- Surface: `"..."` is a UTF-8 `Text` literal, `Text` is a source type name,
  and `'a'` is the `Int` of its code point (`spec/surface/syntax.md`).
- Host JSON: a string is a `Text`; a result prints as a string when its bytes
  are UTF-8 and as `{"bytes": [...]}` otherwise, in Lean, Rust and Python.
- Examples: `examples/programs/text.firth` with hand-written cases for each
  primitive and fault, `count-spaces` and `reverse`; the two refused literal
  examples now run.
- Cost: each text primitive costs 1, which counts steps, not bytes
  (`todo.bulk-primitive-cost`).

Open: the differential harness generates no text values
(`todo.diffharness-text`), and neither does the production executor's seeded
fuzzer, so only its corpus covers text (also in `todo.diffharness-text`).

Next steps, owned by other open PRs until they merge:
- After the `firth` command PR (#267): `Text` in `Cli/Compare.lean`
  `validatePortableStack` with a canonical-form check like
  `mvp_agent_gate.py`'s; `Cli/Pipeline.lean` `initialValues` and
  `validateInitialStack` (strings and `{"bytes": [...]}`); `Main.lean`'s
  `--stack` parsing, refusing lone surrogates as `Cases.lean`'s
  `rejectDuplicateMembers` does; the `--stack` help text; the `FirthCliTest`
  expectations of "Gamma 0.8" and the primitive list in the unknown-word
  hint; and the stack-values paragraph of `docs/getting-started.md`.
- After the parser PR (#269): `Text` in the parser's unnamed-type list
  (`Parser.lean`), so that `: f ( -- Text ) ;` reports an unnamed stack item
  rather than an unexpected token. Fuel does not bound memory: `dup
prim text.concat` doubles a text in two steps, as `dup compose` already
doubled a quotation's code, and the conformance VM aborts on a doubling loop
at the default fuel instead of reporting a fault
(`todo.bulk-primitive-cost`).
