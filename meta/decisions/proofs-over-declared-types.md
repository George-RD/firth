---
id: dec.proofs-over-declared-types
nodes: [firth.toolchain.interpreter, firth.toolchain.compiler]
status: accepted
related: [dec.declared-data, dec.generic-words, dec.s5-proof-standard, dec.if-in-place, dec.real-software-direction, dec.agent-development-rules]
date: 2026-12-22
---
# A proof about declared types is bound to the declarations by its record

Approved by the coordinating session under the delegation in
`dec.real-software-direction`, 23 December 2026.

## Context

Two goals need Lean proofs about programs that declare types and use generic
words: R3 (a subset of the standard library) and R6 item 5 (the inventory
contract on ID strings, `todo.real-programs`).

A proof record binds a theorem to the `body_digest` of each word it covers. A
body names a declared type but does not say what its declaration is, so the
audit refuses a contract over such a word (`coveredWords` in
`src/compiler/Firth/ProofRecords.lean`). With two fields of one type exchanged
in the declaration, the digest is the same and `node.get[N,0,0]` reads the
other field. `dec.declared-data` says the refusal goes "when a word's digest
covers the declarations it reaches".

Also, the exporter leaves the declarations out, and the audit takes only
`int64Gamma`, the registry with none.

## Decision

1. **The statement and the record bind the declarations; the body digest does
   not change.** This replaces the quoted sentence of `dec.declared-data`.
   - An export of a program that declares types carries them as `types`, with
     `gamma := standardGamma types`. Both are generated from the source and
     checked against it, like the bodies.
   - The audit builds the statement itself, over the export's own `gamma`. For
     an export that declares no types that is `int64Gamma`, as today.
     The theorem has to state exactly that, term for term, so naming another export's registry is refused even where the
     two are equal.
   - The record holds the declarations, and `types_digest`, their SHA-256 as the
     image encodes them (`Target.canonicalTypes`), and a check of an image against
     a record compares its types as well as its words.
   - All the declarations of the program are bound, not only those a word
     reaches, because the registry is a function of all of them. A new type
     that a word never names makes its record stale. Regenerating it is cheap.
2. **The target theorem is over the same declarations.** `TargetHolds` takes
   them, and the audit fills in the export's.
3. **A record about a generic word names an instance.** It says which word,
   types and usages the instance is of. A theorem about one instance is refused
   for another, even when their bodies are the same. A proof may be made once,
   for every element type, over the body written as a function of the type and
   of the names it calls. Lean checks that each recorded instance is that
   function's value. A claim about a generic word names the instances recorded,
   and says that going from source to kernel code (instances and the erasure
   of locals) is tested and not proved.
4. **A contract states the property it is for.** `WordContract` gains one field,
   `property` with its proof, a statement about the arguments and the output, for
   every argument meeting `pre`, and the record prints it. Without it the
   record of a sort says only that the output is what some Lean function
   returns, and that this is a sorted permutation is in a theorem the record
   never names. Nothing else is added.
   The record prints every field in full, also one taken from another contract,
   as the kernel reduces it, and names the definitions the fields rest on.
5. **Each field is recorded twice: as Lean prints it, to read, and complete, to
   check.** Lean's printer leaves parts of a term out, and three reviews in a row
   found one more part that hid an assumption: a proof shown as `⋯`, an argument
   dropped by `X._sunfold`, and `x = 0` in `∃ _ : x = 0, True`. Options for each do not
   end that. The complete form is written by a function of about 40 lines
   (`completeText`) with one case for each constructor of a term, which reads no
   option, no environment and no attribute. Two fields with the same complete
   text are the same term, up to names of bound variables, `have` for `let`, and
   annotations. A reader can check that by reading the function.
6. **The names the audit builds a statement from are the trusted modules' own.** It
   always imports the interpreter, the program logic, the target theorem and every
   export, so a module that declares one of their names is refused, and it checks
   which module declares each name it uses. Before, a proof module that imported no
   export could declare the body of `fib` itself and have a record about it.

The kernel, `Γ`, the image format and the VM do not change.

## What is refused

Each has a planted case in the PR that builds this:

- a statement over `int64Gamma`, another export's `gamma` or a `gamma` written
  by hand, for an export that declares types;
- an export whose declarations are not well formed;
- a theorem about one instance listed for another, and a contract that names a
  generic word and no instance;
- a target theorem over no declarations, for an export that has some;
- a contract that does not reduce to its fields, or has a field too deep to print
  whole, so that a reader could not see all it assumes;
- a record whose `types_digest` or order of fields was changed;
- a source with two fields of one type exchanged, exported again: the body
  digests stay the same and the record is withdrawn;
- an image with the recorded words and other types;
- a proof module that declares the dictionary and body of an export, the types and
  registry of one that declares types, or `WordContract` and `Holds`.

## What is not checked

The audit does not compare a contract's `input` with the word's type. The
interpreter runs a word on any stack, so a theorem can be about inputs that no
typed program passes: `Int`s given to `first[Text]`, or a node of an undeclared
type. Such a record is true and says nothing of the word's use. A reader has to
compare the printed `input` with the recorded erased type and declarations.
Inputs are functions of the arguments, often through helpers and with a length
that varies, so a check of how they are written would refuse sound contracts or miss
bad ones. A proof in the contract that each input has the word's type is the
right check, and it is a change to every contract: `todo.contract-inputs-typed`.

## The order of the inventory proof

`examples/tools/inventory/SPEC.md`, "The v1 contract, kept", says of the v1
contracts: "The PR that adds the program has to carry them over". The tool may
land before the proof. **Only the order changes. No obligation is weakened**,
no text of that section is removed, and the proved v1 contracts and
`examples/inventory/allocator.firth` stay in place.

R6 item 5 stays open, and the roadmap row says so, until all of these are proved
and recorded in `src/proofs/records.json`:

- B1 to B8: the words under `batch.allocate`: one grant, one step of the fold,
  all grants, the range checks, the search for a repeated ID and the choice of
  the reason to refuse;
- B9: `batch.allocate` returns what the SPEC says for every input with as many
  IDs as quantities, with no other precondition than a length below 2^63;
- B10: that is what `hostSpec` states on ID strings;
- B11: code 2 means `HasDuplicate ids`;
- B12: one grant for each ID, in order, with the properties of `Spec.lean`;
- B13: the target theorem;
- B14: the cost is no higher than `165 + 202n + 163n(n-1)/2` for `n` orders;
- B15: each `order` line that `inventory.firth` prints has its own ID with its
  own quantity and reason, which is what `hostEncode_ok` was for. It needs a
  proof about words outside `batch.firth`, so it is a PR of its own after the
  others.

## Alternatives rejected

- **Put the declarations into the body digest.** It is what `dec.declared-data`
  foresaw. It changes the image format, the VM and every pin for the sake of
  the proof records, and protects no more: the theorem's statement already
  mentions the declarations.
- **Lift the refusal and let a proof choose its registry.** This was the easiest.
  A theorem could then be about a program whose fields mean something else.
- **Print the complete form with Lean's `pp.explicit` and its other options on.** It
  needs less code. But a reader would have to know that no option is missing and
  what each does, the printer asks Lean's elaborator, which a module can
  steer, and a new version of Lean can add another.
- **Refuse a field whose printed form does not elaborate back to the same term.** The
  elaborator would have to run on text a module can steer, and would fail on honest
  contracts whose printed form is ambiguous.
- **State the property in a separate theorem, as `Spec.lean` does.** A reader of
  the record has to know that the theorem exists, and nothing fails when it
  goes.

## Consequences

- Records that exist today are regenerated once, for `property`. Their
  statements do not get weaker.
- `todo.first-class-data` closes its item on proof records when this is built.
- What stays unproved: that kernel code means what its source says
  (`dec.if-in-place`, Consequences), and that the Rust VM runs the target as
  its Lean semantics says.
