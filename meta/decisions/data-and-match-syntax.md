---
id: dec.data-and-match-syntax
nodes: [firth.language.surface, firth.language.types, firth.toolchain.elaborator]
status: accepted
related: [dec.typed-records-and-variants, dec.declared-data, dec.generic-words, dec.real-software-direction, dec.agent-development-rules]
date: 2026-12-22
---
# How a program writes records, variants and `match`

Approved by the coordinator under the delegation in
`dec.real-software-direction`. It completes the declaration syntax of
`dec.typed-records-and-variants` and amends it at the points listed below.

## Context

`dec.typed-records-and-variants` fixed the declarations, the names of the
operations and the nominal checks, for types that erased to the flat stack.
`dec.real-software-direction` made records and variants values and
`dec.declared-data` gave them primitives in the kernel. The surface needed type
parameters, and a `match` whose arms are checked against one another. While it
was written, four questions came up that neither record answers.

## Decision

### The syntax

```
record Item { id:Int name:Text }
variant Option T { some:T none }

: or-zero (forall ρ; ρ o:Option Int -- ρ n:Int)
  Option match { some [ ] none [ 0 ] } ;
```

1. Type parameters follow the type's name, with spaces and no brackets, as an
   argument follows it in a stack effect.
2. `V match { c [ body ] ... }` names the variant first. An arm starts with the
   payload of its case on top of the stack and the stack below the matched
   value under it.
3. Every case has exactly one arm, in any order. There is no arm for every
   other case, so a case added to a variant is an error at each match that does
   not handle it.
4. `match` is written as the kernel's `if`s before locals are erased. The arms
   get no rule of their own. The `if`s are a balanced tree (next section).
5. The form of an arm is the whole meaning of its case: no nested patterns and
   no guards.

### The lowering of `match`

`dec.declared-data` section 2 lowers a match to a chain: the last case is
compared with `prim =`, and the other quotation tests the one before it. This
record replaces the chain with a tree. The cases, in the order declared, are
split in half, the index of the value's case is compared with the first of the
later half by `prim <`, and each half is split again until one case is left:

    dup prim case m prim < [ the cases before m ] [ the cases from m on ] if

A match on two cases is one test, as before. One on `n` cases nests at most
`⌈log₂ n⌉` quotations and makes as many tests, where the chain had `n - 1` of
both. The compiler takes a word whose quotations nest at most 32 deep, so a
chain could not have run a variant of 40 cases. The tree needs 6 levels for
it. A match that still passes the bound, inside other quotations, is refused
where it is written (`firth.type.match-nesting`).

The rest of section 2 of that record stays: its primitives, the typing by (IF),
and the arms starting with the payload or a `drop`. The reference interpreter
and the VM need nothing new, since `prim <` is there.

Measured with `firth check` on one word with four locals, each used in every
arm, on a machine with other work on its 4 cores (one run each): 20 cases took
2.8 s with the chain and 2.3 s with the tree, 30 cases 6.4 s and 5.3 s. So the
shape was the smaller part of the cost. The larger was the checker's
substitution, an association list, which is now a hash map: with both, 20
cases take 0.3 s, 30 take 0.6 s and 100 take 1.9 s, where 100 took more than a
minute before.

### Bounds on declared types

Which declarations have a value is decided once for a file, as a least fixpoint
over the declarations and which of their parameters have one. Following the
instances instead took time exponential in the number of declarations. A type
of data has at most 1024 parts and arguments at most 32 deep
(`firth.type.type-size`), a name of more than 60 bytes counting once for each
60, so that no instance has a longer name than the kernel takes, since a chain of calls can double a type at each step.
The kernel's own check of a declaration bounds only the depth.

A type holds data, so a generic word that puts a value of its variable `T` in
one cannot be called at `World`. The need is recorded where the body has `T` as
a type's argument, and carried to the callers as the need to copy is
(`dec.generic-words`), so the call is refused with the place that needs it.

### Four points

1. **Nested update has no operation yet.** Setting the field `f` of a record
   inside a word names the record twice, once to read and once to set:
   `r r R.f 1 prim + R.set-f` with a local, `dup R.f 1 prim + R.set-f`
   without. An operation that takes a quotation, `R.update-f`, would name it
   once, but what the quotation may do to the stack below is a question of
   its own (`todo.nested-record-update`).
2. **`V.is-c`** is generated for each case `c`, with the effect
   `v:V -- b:Bool`. It takes the value, as every operation does. Without it, a
   question about one case needs an arm for each of the others. It lowers to
   `node.case` and an equality with the index of the case.
   Two operations of one type may not share a name, so a case `c` beside a case
   `is-c` is refused with `firth.type.operation-clash`, naming both, and so is
   a field `f` beside a field `set-f`. A field that starts with `set-` is
   refused with no such neighbour too, as `dec.typed-records-and-variants` has
   it. A case that starts with `is-` is refused only for a clash.
3. **`c { x } [ body ]`** names the payload. It is exactly
   `c [ locals { x } { body } ]`: the parser writes that block, so types,
   linearity, erasure and the places errors point at are those of a local.
   `c [ body ]` stays, and one match may have arms of both forms. The braces
   hold one name, since a case holds one value. Empty braces, more than one
   name, and braces on a case that holds nothing are refused, each with a code
   of its own.
4. **`true` and `false` cannot name a case.** They are literals, and an arm
   named `true` would start with one. The report suggests `yes`
   and `no`, and a payload `bool:Bool` for a case that holds either.

### Codes

The codes that `dec.typed-records-and-variants` and
`todo.data-declarations-and-match` do not name are, for declarations:
`firth.type.operation-clash`, `firth.type.duplicate-type-parameter`,
`firth.type.type-size`, `firth.type.name-too-long`,
`firth.type.recursion-limit`, and
`firth.syntax.invalid-type-parameter`, `malformed-type-declaration`,
`member-separator`, `field-without-type`, `type-without-field`,
`bracketed-type`, `malformed-payload`, `type-not-closed`,
`definition-not-ended` and `record-literal`. For names:
`firth.name.type-as-word`,
`firth.name.field-of-local` and `firth.name.export-operation`. For matches:
`firth.type.match-not-type`, `firth.type.match-no-payload`,
`firth.type.match-arm-input`, `firth.type.match-nesting`,
`firth.linearity.match-arm-capture`, `firth.linearity.match-arm-usage`, and
`firth.syntax.match-without-type`, `match-before-value`, `wildcard-arm`,
`arm-separator`, `qualified-case`, `arm-binding`, `empty-arm-binder`,
`arm-binder-names`, `arm-body`, `literal-arm` and `malformed-match`. Each has a
planted case in `src/elaborator/FirthDataTest.lean`, and `spec/surface/syntax.md` sections
2.2 and 4.1 and `spec/types/type-system.md` section 5 say when each is given.
(`dec.if-in-place` amends this list: `firth.linearity.match-arm-capture` is
removed, since an arm may use a linear local.)

A wrong number of type arguments is `firth.type.wrong-type-arity` in a
declaration and stays `firth.type.unknown-type` in a stack effect, where
existing tests fix it.

## What changes in `dec.typed-records-and-variants`

- `V.is-c` joins the generated operations, with its name reserved as theirs are.
- A field `set-f` beside a field `f` is reported with the new code.
- A type can be exported again. `export` may name a type that a directly
  imported file exports, as well as one the file declares, and importers then
  see the same type under the same key. That record adds no re-export. Without
  it, a file whose record holds an imported type could not give its importers
  the name of what they hold. Words are not exported again. A file that only
  imports and exports types is accepted: it is a program for its importers.
- `use` may name a vocabulary that exports a type and no word.
- An exported type may contain a type that is imported or not exported. The
  importer can hold the inner value and cannot name its type until it imports
  a file that exports it. So `firth.name.export-incomplete` and
  `firth.name.export-imported-member` are not used
  (`todo.data-declarations-and-match`).

## Costs

- `V.is-c` adds a name for each case to those a vocabulary cannot use.
- An arm has two forms. The second saves the word `locals` and a pair of
  brackets at each arm that names its payload.
- The kernel program of a match no longer shows one test for each case, and the
  case tested first is one in the middle. A proof about a word with a match
  follows the tree.
- A match gives no case an earlier test than the others. With the chain, an
  author could have put the common case where one test reaches it.

## Rejected

- **The chain of `dec.declared-data`.** It is the simpler program, and each test
  names one case. It nests as deep as the variant has cases, against a bound of
  32 in the target, and under `locals` each level captures the locals again. To
  move to a tree later would change every kernel program with a match, and the
  proofs about them.
- **`match x { some(v) => ... }`.** It is what models write first, and the
  reports for its parts show the form here. A value before its operation is how
  everything else in Firth is written, and names would need a rule for scope
  beside `locals`.
- **A wildcard arm.** Shorter for a variant of many cases, but a new case would
  then be taken by an arm that was not written for it. `V.is-c` covers the
  common use.
- **Only `c { x } [ ... ]`, or only `c [ ... ]`.** The first forces a name on an
  arm that starts with the payload, as `some [ ]` does. The second leaves the
  longer spelling in most arms.
- **Letting a later operation replace an earlier one of the same name.** The
  meaning of `V.is-c` would depend on whether a case of that name exists.
- **`true` and `false` as case names in an arm only.** They would be cases that
  no word could make.
