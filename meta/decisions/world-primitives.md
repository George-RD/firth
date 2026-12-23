---
id: dec.world-primitives
nodes: [firth.language.kernel, firth.toolchain.interpreter, firth.runtime.vm]
status: accepted
related: [dec.real-software-direction, dec.kernel-world-values, dec.kernel-spec-freeze, dec.gap-firth-language-kernel-open-2-confirm-the-linear-world-token, dec.agent-development-rules]
date: 2026-12-21
---
# `World` carries its state, and nothing in `Γ` makes or discards one

## Context

`dec.real-software-direction` section 4 makes `World` one linear value that
carries the state of the outside, and section 2 admits the eight I/O
primitives section 4 lists. This record does not admit them again. It settles
what adding them leaves open.

`Γ` had two `World` primitives already, `makeWorld : → World` and
`consumeWorld : World →`. They were there to exercise the linearity proofs.
No source program could name them and the compiler refused them. Section 2
says "The primitives `Γ` already has stay", so removing them needs this
decision.

## Decision

1. `makeWorld` and `consumeWorld` are removed from the reference `Γ` and from
   the VM's registry. With a state in the value, `makeWorld` would have to
   invent an outside, a program could hold two of them, and one of them could
   be discarded with everything written to it. Without them a run of a
   well-typed program has the one `World` its caller put on the starting stack
   and still has that one at the end, on the stack or inside a quotation left
   there: no primitive of `Γ` makes or discards a `World`, and the typing rules
   allow `dup` and `drop` on `many` values only. Typing is what holds here, not
   the reduction rules. `drop` removes any value, and the reference runner does
   not type-check a request, so an ill-typed `[drop]` ends there without a
   `World`. (The VM checks at run time and traps.) This amends
   the sentence of `dec.real-software-direction` section 2 quoted above for
   these two primitives only.
2. A kernel `World` value is `world s` with `s` a state (`Firth.World.State`):
   unread input, arguments, files, standard output and standard error. It was
   `world n` with `n` a number that meant nothing, which is the form
   `dec.kernel-world-values` gave the specification; this amends its items 1
   and 2. Its type is still `World^linear`, whatever `s` is.
3. `ioArgCount` is declared partial. An argument count of 2^63 or more has no
   target `Int`. No host can pass that many, so this never happens in a run,
   but a total primitive would need either an unbounded `Int`, which
   `dec.int64-arithmetic` rules out on both hosts, or a wrong number. No
   other I/O primitive faults.
4. The JSON of a state gives its files as an array of entries, sorted by
   name, and gives every byte string in the form texts already have: a string
   when it is UTF-8, and `{"bytes": [...]}` when it is not.
5. Section 6 item 5 of the specification called any linear value left on the
   terminal stack a linearity failure. A program that does I/O must hand its
   `World` back, so by that text every such run failed. The item now allows
   that one value and says what holds then; any other linear value left is
   still a failure. `exact_once_of_terminating_world_residue` proves it.

6. Added on 22 December 2026: a file that `io.write-file` adds can be read
   and written afterwards. The specification did not say so. Every executor
   over a scripted world already did it, and `src/diffharness/worlds.py` now
   checks it, so the sentence states what holds and changes no result. On the
   real host the umask can take either permission away (`target-spec.md`,
   "Real host").

No atom, reduction rule or typing rule changes. Preservation, progress,
determinism and the linearity theorems are re-proved for the new `Γ` in the
same change.

## Consequences

- The registry versions move to "0.11" and 11, so an image or request made
  for the old registry is refused.
- The exact-once theorem for a run that ends with nothing linear left
  (`exact_once_of_terminating_empty_residue`) no longer reaches a run that
  holds a `World`. `exact_once_of_terminating_world_residue` covers one that
  ends with the `World` as its only live linear tag: every other linear value
  was consumed exactly once and the `World` not at all. A `World` left inside a
  quotation is not covered, since that quotation is linear and has a tag too.
- Both theorems hold for any registry, but the primitive steps they cover are
  those `PrimitiveStackContract` names, and it names the primitives as
  `defaultGamma` does. A run under `int64Gamma`, whose names are the surface
  ones, has no instrumented primitive step at all. The limit is older than this
  change and is `todo.linearity-contract-registries`.
- The reference runner takes a `World` on the starting stack itself, and
  refuses one inside a starting quotation. A request states a quotation's
  usage, so one stated `many` would let `dup` make a second `World`. The VM and
  the target semantics take no starting quotation.
- The VM got the I/O primitives after this change (`dec.vm-host-interface`),
  and its `kernel.tsv` corpus has the `io-*` rows. Until then a `World` on its
  stack could be moved and quoted and nothing else.
- VM value tag 1 was registered by `makeWorld`'s definition. It stays
  registered, as an opaque linear value that no primitive makes or takes, so
  the images and starting stacks the VM accepts do not change on its account.

## Alternatives rejected

- Keeping both primitives and giving `makeWorld` an empty state. The metatheory
  goes through, and the token then says nothing about what the program did to
  the outside, which is what it is for.
- Keeping `consumeWorld` alone, so that a program could end without its
  `World`. The bytes it wrote would then be in no value of the final
  configuration, and the reference could not be compared with the VM on them.

## Approval

Approved by the coordinator under the delegation in
`dec.real-software-direction`. The maintainer can reverse it. Item 6 was
approved later in the same way, as a clarification.
