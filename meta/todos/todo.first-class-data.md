---
node: firth.language.types
status: open
created: 2026-12-15
---

## Goal

Data are first-class values in `Γ`: sequences of any element type, nested,
and values of declared types, each one stack slot
(`dec.real-software-direction` section 2, work order line 7; roadmap R1).
This is the value model under `todo.data-declarations-and-match`.

## Acceptance criteria

- `BaseType` is recursive: `Int`, `Bool`, `Unit`, `Text`, `Seq T` for any
  data type `T`, a declared data type by name, and `World`. A data value is
  an immutable tree: an integer, a boolean, a unit, a text, a sequence of
  data values, or a node of a declared type and case with its fields. Data values
  are `many`.
- A value carries what its type needs (the element type of a sequence, the
  declared type and case of a node), so value typing is a function and an
  empty sequence has one type.
- `Γ` takes the declared types of a program as a parameter. The primitive
  families are indexed by type: for `Seq T`, empty, length, element at,
  replace at, append, slice and concatenation; for a declared type, a
  constructor for each case, a case test or case index, field projection and
  field replacement; structural equality at every data type. A primitive is
  named by a structured key with one canonical spelling for the target and
  the VM.
- `Seq Int` and `Seq Bool` are `Seq T` at `Int` and `Bool`. The spellings
  `Seq Int`, `Seq Bool`, `prim seq-int.*` and `prim seq-bool.*` keep
  working, and every existing program keeps its meaning.
- Reference semantics, costs, compiler lowering, Lean target semantics and
  agreement lemmas for each family, so `compileWords_correct` covers them.
  The kernel theorems hold with no `sorry`.
- The VM implements the values and the families. A packed representation
  for `Seq Int` and `Seq Bool` is allowed only if no program can observe it.
- Proof records are re-keyed where an encoding changes, and every recorded
  contract is re-proved in the same PR. None is dropped.
- `firth run` takes a starting stack and prints a result with nested
  sequences and declared values in a documented JSON form, by field and
  case name: a record argument is given as a JSON object and a record
  result is printed as one. The starting stacks and expected results in the
  case files `firth test` reads use the same form, and so does
  `tools/loop/firth_run.py` while it remains. A malformed shape (a missing
  or extra field, a wrong type, an unknown case) is refused with a stable
  error, each with a malformed-data test. A value that would hold a `World`
  or any other linear resource is refused at the
  boundary with a stable error, and it has a malformed-data test too: shape
  conversion cannot create one. Host code converts shape only (rule 6).
  This carries `todo.host-record-values`.
- Hand-written examples: a sequence of sequences, a sequence of texts, a
  tree built from kernel-level constructors. Expected results are written
  by hand, and the VM and the reference interpreter agree on every example.
  Each new check and the new representation has a planted bug that its
  check rejects.

- A value of a recursive declared type may be deep: a list of a million nodes,
  built by a loop, is compared, copied, dropped, encoded, decoded, type-checked
  and rendered on the VM without using the native stack, or the run stops with a
  reported status. The Lean runners do not overflow on it either, or report it.
  This lands with recursive declared types (`dec.generic-sequences` left it out
  while every type was finite).

In this step a data value holds no quotation and no linear value
(`todo.data-holding-quotations`).

## Progress

- 22 December 2026: the structured keys and the framed `Γ`
  (`dec.primitive-keys`). A primitive has one canonical spelling, whose
  grammar already covers every family above, and its typing, totality, tag
  lift and compiler agreement are proved once for each shape of primitive.
- 22 December 2026: nested values and the sequence primitives and `eq` at
  every data type, `slice` and `concat` among them (`dec.generic-sequences`),
  in the kernel, the compiler, the Lean target semantics and the VM; nested values
  in case files, `--stack` and `tools/loop/firth_run.py`; and the examples of
  a sequence of sequences and of a sequence of texts (`examples/kernel`).
- 22 December 2026: declared types (`dec.declared-data`). `Γ` is a function of
  them, with the `node.*` families, and the theorems are proved at every set of
  declarations. The compiler, the reference runner, the Lean target runner and
  the VM take them in `types`, and a word's type names any data type as a key
  does. `firth run` and `firth test` read and print a value by field and case
  name, and refuse a malformed one. A tree, a record and a list are kernel
  examples (`examples/kernel/trees.json`). A value of a recursive type may be
  deep: the VM drops, compares, encodes and renders a list of a million nodes
  without native recursion (`src/runtime/vm/src/tests_nodes.rs`), and the Lean
  runners hold one of 995,658, about as many as a run within `MAX_FUEL` can
  build (`tools/loop/test_target_semantics_agreement.py`).
  Open:
  - Source text has no name yet for a declared type, for a sequence type other
    than `Seq Int` and `Seq Bool`, nor for the primitives at other types. That
    is the elaborator's part (`todo.data-declarations-and-match`).
  - `tools/loop/firth_run.py` passes the declarations on, but neither reads nor
    prints a value of a declared type: it refuses one, and so any program that
    has one on the stack at a traced step. The `firth` command does both.
  - Checking the declarations takes time quadratic in their number
    (`Decls.fault?` and `Decls.find` in `src/interpreter/Firth/Data.lean` search
    a list), which thousands of types in one program would notice. Reading a
    value from outside searches the cases of its type for each node
    (`adapter_node` in `src/runtime/vm/src/adapter_request.rs`, `decodeDataAt`
    in `src/agent/Firth/Agent/DataJson.lean`), so it takes time in proportion to
    cases times nodes: 40,000 nodes of the last of 13,000 cases took the VM 5 s
    and `firthTargetRun` 118 s in review.
  - A contract over a word that names a declared type is refused by the proof
    records, since a body digest does not cover the declarations
    (`dec.declared-data`, Consequences). A word's digest has to cover them, and
    the audit has to check that a proof is stated under the declarations its
    export carries.

## Traceability

`dec.real-software-direction` section 2. Replaces `todo.seq-of-seq-records`
and `todo.host-record-values` as the working todo (the two surface cases of
the first, a sequence of records that hold sequences and a sequence of a
variant with a sequence payload, are examples in
`todo.data-declarations-and-match`), and carries the second
item of `todo.language-text-values` (a sequence of texts). Needs
`todo.kernel-typing-row-instantiation` first or in the same series, since
both change the kernel typing definitions.
