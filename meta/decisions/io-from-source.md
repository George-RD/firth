---
id: dec.io-from-source
nodes: [firth.language.surface, firth.toolchain.agent, firth.toolchain.compiler]
status: accepted
related: [dec.real-software-direction, dec.world-primitives, dec.vm-host-interface, dec.source-type-names, dec.typed-records-and-variants, dec.agent-development-rules]
date: 2026-12-22
---
# Programs do I/O with `prim io.*`; `send`, `Handle` and `Bytes` are gone

## Context

Stage IO-4 of `todo.world-io` gives the eight I/O primitives source names and
lets `firth run` and `firth test` run a program over a world. The checker
already typed a primitive `send` over `World`, `Handle` and a linear `Bytes`.
Nothing implemented it, nothing made a `Handle` or a `Bytes`, and the compiler
refused it. `todo.world-io` asks for the three to get a meaning or to go.

## Decision

1. `send`, `Handle` and `Bytes` are removed: the primitive from the checker,
   the two types from the types a stack effect can name. `Text` is what I/O
   carries. A program that names them is refused with
   `firth.name.unresolved-effect` or `firth.type.unknown-type`. This amends
   the list in `dec.source-type-names`, and wherever
   `dec.typed-records-and-variants` names `World`, `Handle` and `Bytes`
   together, only `World` is left. The target's `Bytes` value
   (`target-spec.md` section 2) is another thing and stays.
2. Every primitive of `surfacePrimitives` now compiles, so
   `firth.compile.unsupported-primitive` is removed. The expected outputs that
   named it change with it: `refused/send.firth` in
   `examples/programs/cases.json` is replaced by `refused/drop-world.firth`
   (`firth.linearity.unconsumed-resource`) and `refused/dup-world.firth`
   (`firth.linearity.copy`), and the tests of a compiler refusal use an
   integer literal past 64 bits.
3. A program is a word of type `( World^linear -- World^linear )` or
   `( World^linear -- World^linear Int )`, as `firth-vm exec` has it. `firth
   run` runs `main` when no `--entry` is given and `main` is a program, passes
   on the arguments after `--`, and exits with the program's status. The rest
   of the exit-status table was already fixed for both commands.
4. A `firth.cases.v1` case may have a `world` in place of a `stack`, and then
   states what the program leaves in `expect_world`. A member left out means
   what a program that does nothing leaves, so leaving out a member never
   weakens a check. Leaving out `expect_world` itself does: a case with only an
   `expect_trap` does not check what was written before the fault, and `firth
   test` prints that output on the case's `ok` line so that it is not hidden. The change is additive: every earlier case file reads as before.
5. The compiler refuses a program the VM could not load whole: more than 4096
   words, or an image over 1 MiB (`firth.compile.target-bound-exceeded`).
   Without this `firth run` would find out from the VM, as a tool failure.

No atom, reduction rule, typing rule or primitive of the kernel changes, so
the registry versions stay.

## Alternatives rejected

- Giving `send` a meaning, with `Handle` for an open stream. It needs
  primitives that open and close handles and a model of them, and every
  program `todo.real-programs` lists reads and writes whole files.
- Having `firth run` pass a scripted world to `vm-run` and copy the result to
  the real streams. A program could then not answer its input as it comes, and
  `firth` would do the program's I/O.
- Failing a case only on the members it names. A program that wrote to a file
  nobody mentioned would pass.

## Approval

Items 1 and 3 are the coordinator's answers W1 and W3 on the I/O design, and
items 2, 4 and 5 follow its section 7 and stage W4. Approved by the
coordinator under the delegation in `dec.real-software-direction`. The
maintainer can reverse it.
