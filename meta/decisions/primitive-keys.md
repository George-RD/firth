---
id: dec.primitive-keys
nodes: [firth.language.kernel, firth.language.types, firth.toolchain.interpreter, firth.toolchain.compiler, firth.runtime.vm]
status: accepted
related: [dec.real-software-direction, dec.typed-records-and-variants, dec.int64-arithmetic, dec.world-primitives, dec.vm-host-interface, dec.kernel-spec-freeze, dec.agent-development-rules]
date: 2026-12-22
---
# A primitive is named by a structured key, and there is one registry

Approved by the coordinator under the delegation in
`dec.real-software-direction`.

## Context

`Γ` named a primitive by a flat string, and there were two sets of them: the
kernel's (`addInt`, `intSeqAt`, `textEq`) and the source's (`+`,
`seq-int.at`, `text.eq`). Three registries went with them: `defaultGamma` over
the first set, `adapterGamma` over the second, and `int64Gamma`, which is the
second with checked integers and the one every run and recorded proof uses.

- Each primitive was stated by hand in every registry, with its own typing,
  totality, linearity and agreement lemma. `todo.first-class-data` needs
  sequences of any type and values of declared types, so there would be no
  end to the names.
- The linearity theorems were instantiated at `defaultGamma` alone, whose
  names no run used (`todo.linearity-contract-registries`).
- A `PrimitiveSpec` was a function on whole stacks. That it left the stack
  below its operands alone was a lemma for each primitive, not part of what a
  primitive is.

## Decision

1. **Keys.** `PrimKey` (`src/interpreter/Firth/Data.lean`) names a primitive
   by its operation and, for a family indexed by type, the type it works at.
   `text.eq` and `=` are one family, `eq[Text]` and `eq[Int]`.
2. **One spelling.** `PrimKey.render` gives the only spelling of a key.
   Kernel programs in JSON, the target's `PRIM` operand, the VM and the
   exports use it. `PrimKey.parse` refuses any other text; so does the VM's
   own reader (`src/runtime/vm/src/prim_key.rs`), at decode and at the JSON
   boundary. Type spellings nest at most 32 deep, because an image may be
   hostile and the VM reads them by recursion. The compiler refuses a type
   nested deeper with its own diagnostic, so that no program compiles to an
   image the VM cannot read. Today's registry has no key that reaches the
   limit; the refusal comes with the sequence operations at every type
   (`todo.first-class-data`).
3. **Reserved names.** `Int`, `Bool`, `Unit`, `Text`, `Seq` and `World` name no
   declared type. Both readers refuse them where the grammar has the name of
   one: after `@`, and in a `node.*` key. `eq[@Int]` cannot be taken for
   `eq[Int]`, and `World`, which is no data type, cannot be spelt as one.
4. **The grammar is wider than the registry.** It has every key of
   `todo.first-class-data`, sequences of any type and declared types
   included, so the spelling is settled once. The registry has the 39
   primitives source can name, the eight I/O primitives among them. Any other
   key is an unknown primitive.
5. **Framed primitives.** A `PrimitiveSpec` has the types of its operands and
   results and a function from the operands to the results. The step applies
   it above a frame it cannot see.
6. **One registry.** `standardGamma` is checked as `dec.int64-arithmetic`
   says. `int64Gamma` stays as its name in the program logic, because the
   proof records allow registries by name. `defaultGamma` and `adapterGamma`
   are gone.
7. **Two shapes.** A primitive works on data values (`DataPrim`) or on the
   `World` (`IoPrim`). Preservation, totality, the linear tag lift and the
   compiler's agreement are proved once for each shape.
8. **Source names stay.** `surfacePrimitives` maps each to its key. No source
   program changes. The I/O primitives have the source names `dec.io-from-source`
   gives them.

No atom, reduction rule, typing rule or cost changed, and no primitive's
result. The metatheory is re-proved for the new `Γ` in the same PR.

## Consequences

- The body digest of a word whose own body names a primitive changes once,
  because the spelling is part of an image: 64 of the 96 exported words. A
  body that only calls other words keeps its digest. The ten proof records
  change with their statements or the words they cover. The ten claims and
  `contracts.json` are the same. Four recorded preconditions (`sum-to`, `abs`,
  `divmod`, `gcd`) print `InInt64` in its new namespace, with the same
  definition, and `core.min-int` and `core.max-int` now also use
  `Classical.choice`, which is allowed. The reference's version moves to 0.13 and the
  target's to 13, so a request or image with the old names is refused.
- The Lean target semantics runs the same function of data values as the
  reference, through an encoding of values that `ValRel` relates, so their
  agreement says that the encoding and the calling convention are right. It
  no longer compares two statements of what `text.slice` is. What a primitive
  computes is checked by results written by hand
  (`src/interpreter/FirthPrimitivesTest.lean`,
  `src/compiler/Firth/TargetSemanticsExamples.lean`) and by the VM, which has
  its own code for each.
- An image whose `PRIM` operand is not a key is malformed. The VM and the Lean
  target runner refuse it before the first step, whether or not a run would
  reach the instruction.
- The linearity theorems now cover the primitive steps of the registry
  programs run under, which lifts the limit `dec.world-primitives` states
  under Consequences. The kernel names in earlier records (`ioArgCount`,
  `leInt`) are a record of their time: those primitives are now named by keys.

## Rejected

- **Keep the string names and add a family for each type** (`seq-text.at`).
  No proof would have to move now, but the names would have to be parsed as
  keys later, with every digest and record changed then.
- **Keep the three registries and map between them.** The same primitives
  would keep three proofs each, and the linearity theorems would still have to
  be carried to the registry programs run under.
- **Admit `seq.*` at every type now.** The value model cannot hold a sequence
  of texts until `Literal` nests (`todo.first-class-data`).
