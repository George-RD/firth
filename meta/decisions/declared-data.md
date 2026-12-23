---
id: dec.declared-data
nodes: [firth.language.kernel, firth.language.types, firth.toolchain.interpreter, firth.toolchain.compiler, firth.runtime.vm]
status: accepted
related: [dec.primitive-keys, dec.generic-sequences, dec.typed-records-and-variants, dec.real-software-direction, dec.kernel-spec-freeze, dec.agent-development-rules]
date: 2026-12-22
---
# Records and variants are data values, and a program carries their declarations

Approved by the coordinator under the delegation in
`dec.real-software-direction`.

## Context

A program needs records and variants (`todo.first-class-data`, roadmap R1).
`dec.primitive-keys` gave the keys that work on them a spelling and no
meaning, and `dec.generic-sequences` made data values nest. The surface that
declares them and takes them apart is separate work
(`todo.data-declarations-and-match`). This record fixes what that work and the
kernel, the compiler and the VM share.

## Decision

### 1. Declarations

1. **Form.** A declared type is a name and its cases in order; a case is a
   name and its fields in order; a field is a name and a data type
   (`TypeDecl` and `CaseDecl` in `src/interpreter/Firth/Data.lean`). A record
   is a type with one case, named `pack`, and a variant's payload is one field,
   named `value`. So the constructor a program writes is always the type's
   name, a `.` and the name of the case: `Request.pack`, `Option.some`. The
   names `pack` and `value`, and one field for a payload, are the surface's
   choice. In the kernel any case, of a type with one or with several, may have
   any number of fields with any names.
2. **No parameters.** The kernel's declarations are closed. The elaborator
   gives one for each instance of a generic type that the program reaches,
   its arguments put in. How many arguments a type takes is therefore the
   elaborator's check and not the kernel's.
3. **`Γ` is a function of them:** `standardGamma decls`. A program that
   declares nothing has `standardGamma []`, which is `int64Gamma`, so no
   recorded contract changes.
4. **They travel with the program,** as one JSON array, `types`, which every
   host copies without change:

   ```json
   "types": [
     {"name": "Row", "cases": [
       {"name": "pack", "fields": [{"name": "name", "type": "Text"},
                                   {"name": "cells", "type": "Seq(Int)"}]}]},
     {"name": "Tree(Int)", "cases": [
       {"name": "leaf", "fields": [{"name": "value", "type": "Int"}]},
       {"name": "node", "fields": [{"name": "value", "type": "Seq(@Tree(Int))"}]}]}]
   ```

   The elaborator's answer, the compile request and the reference's request
   each have it as a top-level member beside `checked_words`. A program that
   declares nothing leaves it out, so no request that exists changes. In the
   image it is a section after the three version numbers and before the
   words: the number of types, then each type's name and number of cases, each
   case's name and number of fields, and each field's name and type code
   (`target-spec.md` section 7). The section is always there, with 0 for no
   type, and the image digest covers it. A patch of a running image cannot
   change it.
5. **Order.** The order of the types means nothing. The compiler writes them
   to the image sorted by the bytes of their names, and the VM and the
   Lean target runner refuse any other order, in an image and in the target
   program of a request, so an image has one encoding. The order of the cases and of
   the fields is the source's: a key names both by index.
6. **Well formed.** `Decls.fault?` gives the first rule a set breaks:
   - no type is declared twice, and each name is the canonical name of a
     declared type (section 3), which is never a built-in one or `World`;
   - a type has at least one case, and a case may have no field;
   - the cases of a type, and the fields of a case, have names that differ,
     each a letter and then letters, digits, `-`, `?` and `!`;
   - every declared type a field names, also inside `Seq(...)`, is in the set;
   - the type of a field nests at most 32 deep, as in a key, where the
     parentheses in a declared name count too;
   - the name of a type, a case or a field is at most 65,536 bytes, since an
     answer repeats a type's name with each value of it. The elaborator lets a
     type have 1,024 parts, so a name reaches this only if its parts are 63
     bytes long on average, and the elaborator refuses one that does.

   The elaborator emits only such sets. The reference runner, the compiler and
   the VM's decoder each check, since a request or an image can be hostile. A
   type in a key, a literal or a word type that is not declared is refused
   there too. In an image, a key at such a type is one the registry does not
   have, so it traps where it runs (`unknown-primitive`), as before.
7. **No `World`.** A field has a data type, and no data type is or holds a
   `World` or a quotation, so this needs no check.
8. **Recursion** is allowed: a type may name itself, directly, through
   `Seq` or through other types. A type with no finite value is allowed in the
   kernel, where no program can make a value of it. The elaborator refuses
   one, as a mistake (`firth.type.uninhabited-type`), and it refuses a generic
   type that recurses at ever larger arguments, which has no finite set of
   instances (`firth.type.non-regular-recursive-type`).

The theorems about `Γ` hold for every set of declarations, well formed or not.

### 2. The operations

`N` is a declared type, `F₀ … Fₙ` the types of the fields of case `c`. The top
of the stack is on the right.

| Key | Type | Faults |
|---|---|---|
| `node.make[N,c]` | `ρ F₀ … Fₙ -- ρ @N` | never |
| `node.case[N]` | `ρ @N -- ρ Int` | never |
| `node.get[N,c,i]` | `ρ @N -- ρ Fᵢ` | on a value of another case than `c`, so never if `N` has one case |
| `node.put[N,c,i]` | `ρ @N Fᵢ -- ρ @N` | as `node.get` |

`eq[T]` and the sequence operations work at a declared type as at any other.
`eq[@N]` compares the cases and then the fields. Each costs 1
(`todo.bulk-primitive-cost`).

**`node.case` takes no branches.** It gives the index of the case, from 0 in the
order declared. A primitive cannot run a quotation, because the interpreter
gives it no way to, and a new atom that did would change the frozen kernel. None
is needed: a `match` is a balanced tree of the kernel's `if`. For the cases
`cᵢ … cⱼ` of `N` with `i < j`, and `m` halfway between them, `TREE(i, j)` is

```
dup prim node.case[N] m prim < [ TREE(i, m-1) ] [ TREE(m, j) ] if
```

and `TREE(i, i)` is `ARMᵢ`. `dec.data-and-match-syntax` owns this lowering and
says which half takes the odd case. This record first had a chain that tests the
last case first. A match on 34 cases then nested past the 32 levels of
quotation the target admits, and a long chain was slow to check under
`locals`. The primitives are the same for both: no other one was needed.

- **Typing.** `dup` leaves the matched value under the test, so each
  `ARMₖ`, and each inner tree, has the type `ρ @N -- Σ` with one `ρ` and one
  `Σ` for the whole match. That is the rule for `if` and nothing else. The match
  has the type `ρ @N -- Σ`.
- **An arm** starts with the value on top and consumes it: `drop` for a case
  with no field, `prim node.get[N,k,0]` for one field. For more fields, each
  but the last is `dup prim node.get[N,k,i] swap`, and the last is
  `prim node.get[N,k,last]`. The body follows, from the stack `ρ F₀ … Fₙ`.
- **Faults.** The type of `node.get` at a type of several cases does not say
  that the test before it passed, so type safety allows the fault. A lowered
  match never reaches it.
- A type with one case needs no test, and a match on it is its one arm.

`src/interpreter/FirthDeclaredDataTest.lean` has such a match on a recursive
type, typed by the kernel's rules, with `standardGamma_typeSafety` applied to
it.

### 3. Names

1. **One spelling.** A declared type at given arguments is `N` of the grammar in
   `Data.lean`: the declaration's canonical key, then, if it has parameters,
   its arguments in parentheses, separated by commas and with no spaces, each
   spelled as a type: `Row`, `inv.Item`, `Pair(Int,Seq(Text))`,
   `Option(@inv.Item)`. A type that takes no arguments has no parentheses.
2. **`@`.** As a type it is `@N`; where only a declared type can stand (a
   declaration's `name`, the `N` of a `node` key, a value's `name`) it is `N`.
   So a declaration's name is `canonicalType` of the instance without its first
   character (`dec.generic-words`, `src/elaborator/Firth/Types.lean`), and
   `DataType.named` holds the same text.
3. **The key, not what the source wrote.** The head is the key name resolution
   gives, as for a word: a file that calls the vocabulary `inv` by another
   alias names the same type.
4. **Two instances are two types,** and a value carries its own, so
   `Result(Int,Int)` and `Result(Seq(Int),Int)` never mix.
5. **Word types.** Wherever a word type names a data type, in the elaborator's
   answer, the requests and the image, it is by the same spelling: `Seq(Int)`
   and `@Row`. This replaces `Seq Int` in a request and `SeqInt` in an image, so
   that one name means one type everywhere.
6. The kernel does not refuse a type named like a type variable, a capital
   letter and then digits. The elaborator does
   (`firth.type.reserved-type-name`).

### 4. Values outside a program

A value of a type with one case is an object with a member for each field:
`{"name": "a", "cells": [1, 2]}`. At a type with more cases it is an object with
one member, named for the case, that holds such an object:
`{"leaf": {"value": 5}}`, or `{"none": {}}` with no field. A member missing or
left over, and an unknown case, are errors that name what is expected. A
literal in a kernel program says its type:
`{"type": "node", "name": "Row", "value": {...}}`. In an image, a value is its
case number and its fields, read by the declarations, which come first
(`target-spec.md` section 7).

## Consequences

- No atom, reduction rule or typing rule changes, and no result of a primitive
  that was there. The metatheory is re-proved for `standardGamma decls` at every
  `decls` in the same PR.
- The reference's version moves to 0.15 and the target's to 15.
- The exported word types and the kernel exports are regenerated for section 3.5.
  Contracts do not mention them.
- A body digest names a declared type but does not say what its declaration is.
  A record of a proof about a word that uses one would stay fresh when the
  declaration changed under it: with two fields of one type exchanged, the
  digest is the same and `node.get[N,0,0]` reads the other one. So the audit
  refuses a contract over a word that names a declared type, or that calls one
  that does (`coveredWords` in `src/compiler/Firth/ProofRecords.lean`, with
  planted cases). No such contract exists yet. The refusal goes when a word's
  digest covers the declarations it reaches (`todo.first-class-data`).
  *Replaced by `dec.proofs-over-declared-types`:* the record and the statement hold
  the declarations, and the digest stays as it is.
- A proof about a program with declarations is stated under `standardGamma` of
  the declarations the export carries. The audit that checks which is a later
  PR (`todo.first-class-data`).

## Rejected

- **`node.case` as an atom with a branch for each case.** A match would be one step
  and `node.get` could never fault, but the kernel is frozen (rule 7), and
  every theorem about atoms would be redone for what `if` already does.
- **Type parameters in the kernel's declarations.** One declaration would serve
  every instance, and every rule about types would need substitution inside
  data types, in the reference, the compiler and the VM.
- **Leave field and case names out of the image.** It would be smaller, but a
  host that runs an image alone could not read or print a record by name.
- **Refuse a type with no value in the kernel.** It costs a fixed point in
  three implementations to forbid something harmless.
- **Keep `Seq Int` and `SeqInt` in word types,** and use the canonical spelling
  only for the new types. No export would move, but three spellings of one type
  would stay for good.
