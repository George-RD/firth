---
id: dec.generic-sequences
nodes: [firth.language.kernel, firth.language.types, firth.toolchain.interpreter, firth.toolchain.compiler, firth.runtime.vm]
status: accepted
related: [dec.primitive-keys, dec.real-software-direction, dec.int64-arithmetic, dec.kernel-spec-freeze, dec.agent-development-rules]
date: 2026-12-22
---
# Sequences hold any data, and data values nest

Approved by the coordinator under the delegation in
`dec.real-software-direction`.

## Context

`Γ` had sequences of integers and of booleans, as two unrelated literals with
five primitives each. A program could hold neither a sequence of texts nor a
sequence of sequences, so it could not keep the lines of a file
(`todo.first-class-data`, roadmap R1). `dec.primitive-keys` gave the
primitives of every sequence type a name and left the registry as it was.

## Decision

1. **Values.** `Literal` is a tree: an integer, a boolean, the unit, a text,
   or a sequence, which holds its element type and its items. `Seq Int` and
   `Seq Bool` are that sequence at `Int` and `Bool`. Value typing is a
   function (`Literal.wellTyped`): a sequence with an item of another type has
   no type, and no kernel literal may hold it.
2. **Primitives.** `eq[T]`, and `seq.empty`, `len`, `at`, `set`, `push`,
   `slice` and `concat` at `T`, are in the registry for every data type `T`.
   Typing, totality, the linear tag lift and the compiler's agreement are
   proved for each family at every `T` at once.
3. **Target.** A unit, a text and a sequence are `Data` values with value tag
   6 (`target-spec.md` sections 2 and 7). The registry's value tags 2, 3 and
   4, which held packed integers, packed booleans and a text, are gone.
4. **Encoding.** A data value is written as its type and then the value at
   that type. No item repeats its type, so bytes cannot describe a sequence of
   mixed items, and a value has one encoding. The JSON form follows the same
   rule (`src/agent/Firth/Agent/DataJson.lean`).
5. **Bounds.** The type of a value nests at most 33 deep and the type in a key
   at most 32: `seq.empty[T]` makes a `Seq T`. The VM refuses more when it
   decodes, and the compiler refuses such a program with
   `firth.compile.type-too-deep`, so no program compiles to an image the VM
   cannot read. The JSON transport admits the deepest such literal in the
   deepest quotation. A value holds its element type by reference, so many
   nested rows do not each carry a copy of it.
6. **Sharing.** The production executor shares the items of a sequence as it
   shares the sequence. The conformance executor shares nothing.
7. **Hosts.** A case file or `--stack` gives a value as plain JSON with no
   type beside it. It is read at the type the entry word declares there, or
   the type its own form says; `null` is the unit.
8. **Source.** No source program changes. Source has no name for the new types
   and primitives yet; a kernel program uses them (`examples/kernel`). The
   elaborator's part is separate work (`todo.first-class-data`).

No atom, reduction rule, typing rule or cost changed, and no result of a
primitive that was there. The metatheory is re-proved for the new `Γ` in the
same PR.

## Consequences

- The reference's version moves to 0.14 and the target's to 14, so a request
  or image with the old value tags is refused.
- The body digest of a word changes when its body holds a sequence or text
  literal. No contract changes.
- `concat` joins sequences by appending to the lower one in place when it is
  held once, so building a long sequence out of parts is linear.
- A value can be far smaller than what it stands for, because items are
  shared. Writing one out, and `eq` of two that are not one shared value, take
  time in proportion to the size written out, at a cost of 1
  (`todo.bulk-primitive-cost`).
- The VM's functions over a value (drop, equality, copy, encoding, decoding,
  measuring and JSON) recurse once for each level of its type. The design asked
  for them to use no native stack, and for a test with a value a million deep.
  This change departs from that: every type here is finite and nests at most 33
  deep, so no value can be deeper, and no such test can be written. A declared
  type may name itself, and then a value of a small type has any depth. So
  recursion that the type bounds is not enough there, and the requirement comes
  back with recursive declared types (`todo.first-class-data`).
- An element that is itself a sequence is copied by a write to it while the
  outer sequence still holds it (`todo.nested-element-update`). Since
  `dec.sequence-blocks` a long one is copied only in part.

## Rejected

- **A kind byte before every item.** It is easier to decode, but it admits bytes for a
  sequence of mixed items, which every reader would have to refuse, and it
  doubles the size of a sequence of booleans.
- **Keep the packed value tags for `Seq Int` and `Seq Bool` beside the new
  form.** No digest would move for them, but the target would have two forms of
  one type, and every primitive two cases in the proofs. The VM still holds
  both packed, where no program can see it.
- **One untyped sequence, its element type taken from its items.** The empty
  sequence would have no one type.
