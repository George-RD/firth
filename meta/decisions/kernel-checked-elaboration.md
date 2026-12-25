---
id: dec.kernel-checked-elaboration
nodes: [firth.toolchain.elaborator, firth.toolchain.compiler, firth.toolchain.interpreter]
status: accepted
related: [dec.real-software-direction, dec.kernel-row-instantiation, dec.quotation-parameter-rows, dec.generic-words, dec.agent-development-rules]
date: 2026-12-25
---
# The words the elaborator emits are typed by a proved kernel checker

## Context

Preservation, progress and linearity are proved for the kernel's typing
judgement. The elaborator types a program with a checker of its own
(`src/elaborator/Firth/StackEffect.lean`), and no theorem says that what it
accepts has a kernel typing (`todo.kernel-checked-elaboration`, roadmap R7). It
does accept a word that has none (`todo.linear-meet-unsolved`).

## Decision

1. **A second checker, proved.** `checkProgram`
   (`src/interpreter/Firth/KernelCheck.lean`) types a program by the kernel's
   rules. The rules leave some stack types open: the input of each quotation,
   the frame of each `quote`, and a row that only an output has. The checker
   takes these as a list, the choices. It is proved sound
   (`checkProgram_sound`), and complete: a typed program is accepted with some
   choices (`checkProgram_iff`).
2. **The choices come from a search that nothing trusts**
   (`KernelSearch.lean`): unification, and Horn clauses for usages. The checker
   refuses wrong choices, so a fault of the search can only refuse a typed
   program. That it finds choices for every typed program is tested, not
   proved, and so is that it ends.
3. **A signature with no row is read over one row, `·closed`,** which its word
   type binds: a source stack type that names no row, in a quotation type too,
   is a kernel stack type over that row. No source can write the name.
   (Most quotation types that name no row have been given one by the parser,
   `dec.quotation-parameter-rows`.)
4. **The kernel is then wider than the elaborator for those words.** (WORD)
   replaces every row, so the kernel types `5 core.example`, which the
   elaborator refuses (`dec.kernel-row-instantiation`). This is safe, since
   preservation and progress hold of what the kernel types. An elaborator
   that wrongly accepted that call would not be caught by the kernel's check.
   The compiler's own recheck (`recheckWords`), which refuses it, stays.
5. **The dictionary checked has the declared types, and the one that runs need
   not.** A step never reads an entry's type (`step_bodies`, `run_bodies`), so
   the theorems carry over to the exports and the reference runner, whose
   entries have the placeholder `ρ -- ρ`. No export, record or pin moves.
6. **`Lowering.compileWords` will run it**, after `recheckWords`, in a later
   pull request. That is the last point before the words are lowered, so there
   can be a theorem about every image: one exists only for a dictionary that
   is well typed in the kernel. `firth check` compiles, so it runs it too. A
   refusal there is reported as a defect of the toolchain, with the word, its
   declared type, and the stack found and the one wanted.

## What it does not say

- Nothing of a generic word that nothing uses at a type. Only its instances
  have kernel programs, and the kernel has no type variables.
- Nothing of a wrong program of the right type. A word that never returns can
  have any output.
- Nothing of the VM, of the JSON between the adapters, or of the reading of a
  signature into an erased type.

## Rejected alternatives

- **Have the elaborator's checker write the choices down as it goes.** It saves
  the search, about 240 lines. But the choices would have to be carried through
  the making of instances and the lowering of declared data, and redone when
  either changes, and one fault could sit in both checkers.
- **A search that drops usage constraints and guesses `many`.** About 40 lines
  less. It refuses two typed programs, `k2` and `k3` in
  `src/interpreter/FirthKernelCheckTest.lean`, which would be reported as
  defects of the toolchain.
- **Call the checker in the elaborate adapter.** Then no theorem could be
  stated about an image, and a kernel-only compile request would pass unchecked.
- **Give the entries that run their declared types.** Every export, proof
  record and pin would move, for nothing: a run does not read the types.
- **Change the kernel to have stack types with no row.** The kernel is frozen,
  and the wider judgement is safe.

## Approval

Accepted on 25 December 2026 by the coordinating agent
(`https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K`), under the
delegation of `dec.real-software-direction`. It changes neither the kernel nor
`Γ` nor an acceptance criterion. The implementing agent recorded it and did not
approve it. The PR that adds it gets the independent review of `AGENTS.md`
rule 14, which checks the decision as well as the diff. The maintainer can
reverse it.
