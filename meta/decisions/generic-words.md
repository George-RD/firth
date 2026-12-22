---
id: dec.generic-words
nodes: [firth.language.surface, firth.language.types, firth.toolchain.elaborator]
status: accepted
related: [dec.real-software-direction, dec.linear-quotation-parameters, dec.quotation-parameter-rows, dec.typed-records-and-variants, dec.type-system-specification, dec.agent-development-rules]
date: 2026-12-22
---
# Generic words: type variables, and one dictionary word for each use

Approved by the coordinator under the delegation in
`dec.real-software-direction`. It carries out section 5 of that decision
(type variables in a word's `forall`, instantiated by monomorphisation) and
amends the naming rules of `dec.typed-records-and-variants`.

## Context

A word such as `map` should be written once and used at every type. The
kernel's word types quantify rows only, and the kernel is frozen, so generic
words live in the elaborator and each use at particular types becomes an
ordinary word. Proof records, exports and reports have to name those words.

## Decision

1. **Binders.** A word binds type variables in its `forall`, with its rows:
   `(forall ρ T U; ...)`. A type variable is one ASCII capital letter, then
   digits only: `T`, `A1`. That form is reserved: no declared type may use it
   (`firth.type.reserved-type-name`, which
   `todo.data-declarations-and-match` adds with declarations). This amends
   the naming rules of `dec.typed-records-and-variants`.
2. **What it may stand for.** A type of data, or `World`. Not a quotation's
   type, and never `Handle` or `Bytes`. The usage is the type's own (`linear`
   for `World`, `many` for data), so none is written on a variable. A call
   that would choose another one, for a value declared `Int^linear` or a
   `World` declared without `^linear`, is refused there
   (`firth.linearity.type-argument-usage`). So a name need not say a usage,
   and whether a file is accepted does not depend on the others that use the
   same word. `World` is allowed because a word that only
   moves a value, or hands it to a quotation, should serve a program that
   reads and writes. A word that copies or drops the value is refused at
   `World`, at the call.
3. **Checking.** A generic word is checked once, for every type, with its
   file, whether or not a word uses it. In its body a type variable equals
   only itself. A call reads the types from the values it is given; there is
   no syntax to write them at a call. Every variable has to be in an input.
4. **Instances.** After every file of the program is checked, one pass makes
   a dictionary word for each choice the program reaches, starting from the
   words that are not generic. Two checks are made of every word it writes:
   that it is the source's word with nothing changed but the names of called
   words and primitives, each into an instance of the same one; and that the
   ordinary checker accepts it against the instances' types. So a call cannot
   be sent to another word, and no ill-typed or linearity-breaking word is
   written. That the types in a name are the ones meant is not checked
   separately: an instance of the right word at other types would have to
   type-check in its place. A failure of either is a defect of the
   elaborator, reported as `firth.internal.instance-recheck` with the
   instance's name.
5. **`^linear` quotation parameters** (`dec.linear-quotation-parameters`) are
   instantiated by the same pass: their usage is one more argument.
6. **Names.** With `T` the canonical spelling of a type in a key,

       instance ::= key "[" argument { "," argument } "]"
       argument ::= T | "World" | usage
       T        ::= "Int" | "Bool" | "Unit" | "Text" | "Seq(" T ")"
                  | "@" declared-name [ "(" T { "," T } ")" ]
       usage    ::= "^many" | "^linear"

   where a declared name is an ASCII letter, then letters, digits, `-`, `?`,
   `!` and `.`, and is none of `Int`, `Bool`, `Unit`, `Text`, `Seq` and
   `World`. These are all the types the language itself has, since
   `dec.io-from-source` removed `Handle` and `Bytes`. This is
   the spelling of a type in a primitive's key too, so one function writes
   both. There are no spaces, the types first in the order of the `forall`, then one
   usage for each `^linear` quotation input, bottom to top: `map[Int,Bool]`,
   `apply[Int,Int,^many]`. No source word can have such a name. Reports name
   the word as the source has it, and an instance only beside it. The export
   manifest can name instances to build (`instances`), so that a proof record
   can cover a word of a library that calls none itself. A name asked for is
   held to the same rules as a call: its types must exist, and `World` is
   refused where the word copies or drops the value.
7. **Limits.** A generic word that reaches itself again at a type that grows
   (`firth.type.polymorphic-recursion`) is refused with its file, by a rule on
   the calls alone: on a path back to the same word, each type passed on is a
   variable of the caller by itself or has no variable. That leaves a finite
   number of instances. A program may need at most 4096
   (`firth.type.instance-limit`), and one of more than 4096 words once
   compiled, or that takes more than 1 MiB as the JSON sent to the VM, is
   refused at compile time (`firth.compile.target-bound-exceeded`). That JSON
   is not the whole request: a program within a few hundred bytes of the
   bound, or run with a large starting stack, can still be refused by the VM.
   `todo.compiled-image-size-bound` holds what is left.

## Consequences

- No change to the kernel or to `Γ`.
- Two instances can have the same body, and so one body digest: a proof
  record names the instance it covers.
- A linear instance (one with `^linear`, or at `World`) of a word that puts
  the value in a quotation is outside `compileWords_correct` until
  `todo.compiler-linear-captures`.
- A generic word is compiled only at the types used, so a primitive the
  compiler has no implementation for (`prim send`) is reported only once a
  word uses it.
- A `^linear` output is `linear`, whatever the inputs. So a word cannot return
  a `^linear` parameter, or a quotation made from one: its usage differs from
  call to call. `todo.linear-quotation-outputs`.
- Calls of generic primitives are resolved by the same step
  (`Firth.Elaborator.resolveCalls`). No primitive has a type parameter yet, so
  a word over `Seq T` is given its element's `len`, `at` and `push` as
  quotations. `todo.generic-words` stays open until it need not be.

## Alternatives rejected

- **Check each instance and not the generic word.** Less to build. An error
  in a library word would then show only when a program used it, at the
  program's call, and an unused word would never be checked.
- **Instances made file by file.** Two files using `map` at `Int` would each
  make `map[Int]`, and one program has one word of each name.
- **Refuse `World` as a type argument.** Simpler to state. Every word that
  runs a quotation around a value, `apply` for one, would be written again
  for programs with effects.
- **Quantify types in the kernel.** It changes the frozen kernel and its
  metatheory for something the elaborator can do and the kernel's own checker
  can check.

## Amendment, 22 December 2026

`dec.io-from-source`, merged after this record, changes two things here.

- Point 2: `Handle` and `Bytes` are no longer types, so a call cannot have one
  for a type variable. `prim send` is gone with them, so it is no longer the
  example in the consequences of a primitive the compiler has no
  implementation for.
- Point 7: the compiler measures the image, and not the JSON sent to the VM,
  against 1 MiB. `firth run` now hands the VM an image, and the JSON bound
  would refuse programs that run. A `vm-run` request over 1 MiB is still
  refused by the VM.

Approved by the coordinator under the delegation in
`dec.real-software-direction`, with the pull request that adds it.
