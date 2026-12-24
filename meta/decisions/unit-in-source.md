---
id: dec.unit-in-source
nodes: [firth.language.surface, firth.toolchain.elaborator, firth.toolchain.agent]
status: accepted
related: [dec.source-type-names, dec.real-software-direction, dec.data-and-match-syntax, dec.generic-sequences]
date: 2026-12-24
---
# Source names the type `Unit` and writes its value `unit`

Approved by the coordinating session
(https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K) under
`dec.real-software-direction`, 24 December 2026, after the independent review of
d33d9aa.

## Context

`dec.real-software-direction` section 2 lists `Unit` as data and gives
`Seq T` for any data type `T`. The kernel's Γ has the base type `Unit`, its
literal, `eq[Unit]` and every `seq.*[Unit]`, and the compiler, both virtual
machine executors and the reference run them. Source had none of it:
`a:Unit` was refused with `firth.type.unknown-type`, nothing wrote the value,
and a type with one value could not be declared either (a record needs a field,
`firth.type.empty-record`, and a variant two cases, `too-few-cases`).

So a success with nothing to return (`Result Unit Text`) and a set
(`Map Text Unit`) needed a dummy `Int` or `Bool`, whose value a reader has to
know to ignore. Two reviewers refused the claim that R1 (data) is met for this
reason.

`dec.source-type-names` left `Unit` out only because no source produced the
literal, so a word over `Unit` could never be given or return a value. Once
source writes the value, that reason is gone.

## Decision

1. `Unit` is a type a program may name wherever it may name `Int`: an input or
   output, a field or payload, an element, a type argument, and in a quotation
   type. Like `Int` it takes no arguments.
2. `unit` is its one value, a literal read as `true` and `false` are. It may
   stand in a sequence literal (`{ unit unit }`).
3. `unit` is reserved as `true` and `false` are: no word, local, stack item,
   vocabulary, field or case may have the name. `unit-price`, `units` and `core.units`
   are names as before. A declaration of `unit` keeps the code it would have
   for `true` (`firth.syntax.invalid-name`, `invalid-stack-name`,
   `firth.type.reserved-field-name`). For a word, local, vocabulary or stack
   item the report now says that the name is a word of the language and what it
   means; for a field or case it says the first already.
4. `Unit match { unit ... }` is refused as `Bool match { true ... }` is
   (`firth.syntax.literal-arm`). There is nothing to choose, so the report
   says to `drop` it.
5. Outside a program the value is JSON `null`, as `firth run`, `firth test`
   and `tools/loop/firth_run.py` already read and wrote it.

Γ, the kernel, the primitives, the typing rules and the image format do not
change.

This amends `dec.source-type-names`: `Unit` joins its list. The check of that
list, `runSourceTypeTests`, had a planted list with `Unit` that it had to
reject; it is now a planted list without it, and `Bytes` stands for a type no
program can make. The type table of the same test gains `Unit`.
`FirthStackEffectTest` and `FirthDataTest` had `Unit` as an example of an unknown
type: the first now accepts it, and the second has `Void` in its place, whose
report names `Unit`. These are changed expected results, so this record is
their authority (rule 2 of `AGENTS.md`).

## The names it takes

`unit` was a legal name, so this can break a program. In the tracked `.firth`
files two used it, both in the JSON tool and both as a name inside the file:
stack items and locals in `examples/tools/json/escape.firth`, now `code`, and in
`utf8.firth`, now `place`. No word, field or case had the name. The search was

```sh
git grep -nwE 'unit' 118f8e1 -- '*.firth'
```

which also finds names that only contain it (`unit-at`) and a comment, and
those need no change. A search of the JSON files under `eval/s7` for
`unit` as a whole name found it only in English prose, in prompts and in models'
reasoning, and in no Firth program.

## Rejected options

- **`()` for the value.** Parentheses are stack effects and grouping in types, so
  a parenthesis in a body has its own report (`firth.syntax.parenthesis-in-body`), written because models put
  comments and effects there. `()` would be the one case that means something,
  and a mistyped effect such as `( )` would become a value without a word said.
  The type would need a second spelling.
- **Records with no field.** `record Done { }` gives a one-value type, but each
  program and library would declare its own, so `Result Done Text` of one file
  is not that of another, and a set in the library needs one anyway. It needs
  rules for `pack` with no input and `unpack` with no output, and a second way
  to print a value with nothing in it, while Γ already has the type.
- **Variants with one case.** The same, with a `match` of one arm besides.
- **Leaving `Unit` out of the goal.** It costs nothing to build, and it narrows
  a requirement to what exists (rule 2). Every caller of a library word that
  only succeeds or fails would go on inventing a dummy.
- **`unit` as an ordinary word that a program may hide.** No name is taken, but
  a local called `unit` changes what `unit` means below it, and `true` does not
  work so. A sequence literal holds literals only, so `{ unit }` would need a
  rule of its own.
- **`Unit` for the value too.** It takes no new name, but one name for a type
  and a value is a trap in `Unit match` and `Unit.x`, where a capital starts a
  type.

## Status

Proposed and accepted on 24 December 2026; written by the implementing agent on
the coordinator's instruction.
