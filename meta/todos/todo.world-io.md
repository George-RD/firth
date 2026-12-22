---
node: firth.language.kernel
status: open
created: 2026-12-15
---

## Goal

A program reads and writes the outside through the linear `World` token
(`dec.real-software-direction` section 4, work order line 5; roadmap R2).
Today the only input and output is a JSON stack, `prim send` is refused by
the compiler, and `World` cannot be reached from source.

## Acceptance criteria

- `World` is a linear value that carries the modelled state: unread standard
  input, the arguments, a map from file names to contents, and what has been
  written to standard output, standard error and files. It is a source type
  name.
- The first primitives, each a deterministic function that takes the world
  and returns it: read a line of standard input, read all of standard input,
  write text to standard output, write text to standard error, the argument
  count, an argument by index, read a whole file, write a whole file. A
  result that can fail returns a flag beside its value (a result type
  replaces the flag in the library once variants exist). End of input is a
  result, not a fault. The PR writes each primitive's stack effect (the
  world in and out, the text, name or index it takes, the value and flag it
  returns) in the kernel specification's `Γ` section and the docs, and each
  primitive has at least one case with a hand-written expected result.
- The checker's `Γ` already types `send` over `World`, `Handle` and a
  linear `Bytes`. The targets represent the world (the Lean target
  semantics as a `World` value, the VM as a marker on its stack with the
  state held beside it) and have a `Bytes` value, but none implements
  `send` (`prim send` is refused with `firth.compile.unsupported-primitive`)
  and none gives `Handle` a meaning.
  The PR either gives `send`, `Handle` and `Bytes` a meaning in this model
  or removes them from `Γ`, and says which in `spec/surface/syntax.md` and
  the docs. They are not left as they are.
- The reduction relation is unchanged. Preservation, progress, determinism
  and the linearity theorems hold with the new primitives in each registry,
  with no `sorry`. The linearity contract covers them, so a program cannot
  duplicate or drop the world.
- The compiler lowers them, the Lean target semantics models them, and
  `compileWords_correct` covers runs that hold a world, or the PR states
  exactly which runs it does not cover and files that gap as a todo.
- The VM performs the effects through a host interface with a real
  implementation and a scripted one. On scripted worlds the VM and the
  reference interpreter agree on the final stack, the fault if any, the
  cost, every byte written and the world returned (the unread input and the
  contents of each file).
- `firth run` gives the entry word the world (and takes it back, with an
  optional exit status); `firth test` cases can script standard input,
  arguments and files and state the expected output.
- Examples with hand-written expected output: echo, a line counter, a file
  copy, and a refused program that drops or duplicates the world. Planted
  bugs show the agreement check fails on a wrong byte.
- The roadmap's "Deliberately not next" and `dec.usable-language-milestones`
  no longer bar an I/O layer; the docs describe it (S7 inputs, said in the
  PR).

## Progress

The work lands in five stages; this todo stays open until the last.

- IO-1, the kernel: `World` carries the state (`Firth/World.lean`), the eight
  primitives are in `standardGamma` under their keys (`io.read-line`,
  `io.read-all`, `io.write-out`, `io.write-err`, `io.arg-count`, `io.arg`,
  `io.read-file`, `io.write-file`), the metatheory and the linearity contract
  cover them, and the specification gives their types and results. Cases with
  hand-written results and planted bugs are in `FirthWorldTest.lean`.
  `makeWorld` and `consumeWorld` are gone (`dec.world-primitives`).
- IO-2, the VM: the primitives in its registry, the host interface with a
  scripted and a real host, `firth-vm exec` and its exit statuses
  (`dec.vm-host-interface`, `target-spec.md`). The `io-*` rows of `kernel.tsv`
  compare the VM with the reference on scripted worlds. Left open by it:
  - Nothing writes an image file from source, so `firth-vm exec` runs only an
    image a Rust caller encoded. IO-4 needs that writer for `firth run` and
    `firth build`.
  - A `vm-run` request is at most 1 MiB, so a scripted world is too.
  - The real host reads a whole file, and the real standard input, into memory
    with no limit of its own; `/dev/zero` ends in a host error or a kill.
  - A standard stream closed before the start is the null device, so what is
    written to it is lost and the status does not show it (`target-spec.md`,
    "Real host"). Telling needs code that runs before Rust's runtime, which
    the crate's `forbid(unsafe_code)` rules out.
  - `io.write-file` does not `fsync`, loses access control lists and extended
    attributes, gives the old group's permissions to the new file's group
    where the two differ, and a killed run can leave `.firth-<process>-<n>.tmp`.
- IO-3, the compiler proof: `Target.Value.world` carries the state in the Lean
  target semantics (its image bytes stay the one marker byte), which now has
  the eight primitives. `ValRel` relates a `World` to one with the same state,
  and `compileWords_correct` and `TargetHolds` cover a run that holds a
  `World`, except one that quotes it (`todo.compiler-linear-captures`) or, in
  a program the kernel does not type, copies or discards it
  (`typed_no_world_copy`).
  `prim_agree` covers them with the rest, and so do the theorems about lowered
  code. `compileWords` still refuses a program that names an `io.*` key: it
  rechecks the types in the elaborator's environment, which finds a primitive
  by its source name, and these have none. So `compileWords_correct` says
  nothing of such a program yet. `directAdmissionTests`
  (`FirthCompilerTest.lean`) pins the refusal, and IO-4 changes it. IO-4 adds
  their source names to `surfacePrimitives`, and a planted I/O miscompile of a whole image
  (standard error for standard output); today's planted case is one
  primitive.
- IO-4, open: source names, `send`, `Handle` and `Bytes`, the entry
  convention of `firth run` and `firth test`, and the examples. Until then no
  source program can name an I/O primitive; a reference-runner request can, by
  its key. IO-4 must also fix the order of usages in `gammaErasure`
  (`ElaborateAdapter.lean`). `stackUsages` and `schemeUsages` list a
  primitive's usages bottom first, but erasure (`applySignature`) and the
  signatures of words read them top first. No primitive a source program can
  name today mixes linear and `many` values, so nothing shows it yet. Every
  I/O primitive with an argument or a result beside the `World` does: after
  `prim io.read-line` erasure would take the flag for the linear value and
  the `World` for a `many` one. The type checker reads the order correctly.
  The test: a program that uses `io.read-line`'s flag and passes its `World`
  on is accepted, and fails with the order as it is now.
  `docs/firth-agent-guide.md` must then say that a reported stack shows
  `World` as `world` (it says the token is not an observable value) and list
  `host-error` among the traps.
- IO-5, open: the differential comparison on scripted worlds. It should
  generate typed programs only: on an ill-typed one that copies, drops or
  hides a `World`, the reference carries on and the VM traps. For `[drop]` on
  a `World` the reference runner answers `success` with no world left, and the
  VM `resource-fault` with the `World` still there. Tests pin both
  (`FirthReferenceRunTest.lean`, `world-drop` in `tests_production.rs`).
  The Lean target runner and the VM differ in one known case: when `if` faults
  because a branch captured the `World`, the VM's `world_observation` holds the
  state and the Lean runner's is empty. Only an ill-typed image reaches it. The
  comparison either excludes it by name or the Lean fault keeps the branches.

- The reference's cost with a large `World` is `todo.reference-world-cost`.

## Traceability

`dec.real-software-direction` section 4. Needs `todo.text-values`. The
consumers are the programs of `todo.real-programs`.
