---
node: firth.language.kernel
status: open
created: 2026-12-15
---

## Goal

A program reads and writes the outside through the linear `World` token
(`dec.real-software-direction` section 4, work order line 5; roadmap R2).
When this was written the only input and output was a JSON stack, `prim send`
was refused by the compiler, and `World` could not be reached from source.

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

One thing is left, from the second criterion, so this todo stays open:

- **Open: a result type in place of the flag.** Variants exist, and the library still has
  no words over `io.read-line`, `io.arg`, `io.read-file` and `io.write-file` that leave
  an `Option` or a `Result` where the primitive leaves a flag. Done is such words in
  `stdlib/`, each with cases written by hand for both outcomes.
  One of them leaves all arguments as a `Seq Text`. Today every program with several has
  the same loop of `prim io.arg`, which stops when the flag is false, as `json.firth` and
  `count.firth` in `examples/tools` do, or reads one after the other and meets
  `todo.world-under-value-hint`. With `io.arguments ( w:World^linear -- w:World^linear
  arguments:Seq Text )` a program starts with `io.arguments locals { arguments }`. Its cases
  have no argument, one that is empty and one that is not UTF-8. (Found again while writing
  about 20 larger programs.)

The others are met, looked at on 24 December 2026:

- `World` and its state: `src/interpreter/Firth/World.lean`; `World` is a type of
  `spec/surface/syntax.md`.
- The eight primitives: their types and results are in the kernel specification's `Γ`
  section and in `docs/firth-agent-guide.md`, and `FirthWorldTest.lean` checks that each
  has a case with a result written by hand.
- `send`, `Handle` and `Bytes`: removed (`dec.io-from-source` says so; the syntax
  specification no longer names them).
- The theorems and the linearity contract: IO-1 below.
- The compiler: IO-3 below. `compileWords_correct` covers a run that holds a `World`, and
  `todo.compiler-linear-captures` has the runs that it does not cover.
- Agreement on scripted worlds: `firth test` judges a case by the reference and the
  production executor, the one `firth run` uses, however deep the program recurses
  (`dec.firth-test-executors`), and the other two executors must agree up to their
  limits. `src/diffharness/worlds.py` compares generated programs. A case that is not
  judged, such as one that needs more memory than there is, is a tool failure and no
  agreement (`todo.scripted-world-limits`, `todo.trap-case-with-quotation`), and past the
  two limits the total cost is not compared (`todo.production-checks-past-limits`).
- `firth run` and `firth test`: IO-4 below.
- The examples, with 40 cases, are in `examples/io/`, and the refused programs in
  `examples/programs/refused/`. Planted bugs of the host are caught in CI
  (`src/diffharness/worlds.py`).
- The bar on an I/O layer: lifted in "Deliberately not next" and by
  `dec.real-software-direction`.

What else the five stages left open is in `todo.real-host-limits`,
`todo.firth-command` and `todo.program-fault-location`.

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
  - The real host reads a whole file, and the real standard input, into memory
    with no limit of its own; `/dev/zero` ends at the memory limit of the run on
    Linux (`dec.run-memory-limit`), and in a host error or a kill elsewhere.
  - A standard stream closed before the start is the null device, so what is
    written to it is lost and the status does not show it (`target-spec.md`,
    "Real host"). Telling needs code that runs before Rust's runtime, which
    the crate's `forbid(unsafe_code)` rules out.
  - `io.write-file` does not `fsync`, loses extended attributes, and a killed run
    can leave `.firth-<process>-<n>.tmp` (`todo.real-host-limits`).
- IO-3, the compiler proof: `Target.Value.world` carries the state in the Lean
  target semantics (its image bytes stay the one marker byte), which now has
  the eight primitives. `ValRel` relates a `World` to one with the same state,
  and `compileWords_correct` and `TargetHolds` cover a run that holds a
  `World`, except one that quotes it (`todo.compiler-linear-captures`) or, in
  a program the kernel does not type, copies or discards it
  (`typed_no_world_copy`).
  `prim_agree` covers them with the rest. IO-3 left to IO-4 a planted
  miscompile of a whole image (standard error for standard output).
- IO-4, from source: the primitives are `prim io.read-line`, `io.read-all`,
  `io.write-out`, `io.write-err`, `io.arg-count`, `io.arg`, `io.read-file` and
  `io.write-file`; `send`, `Handle` and `Bytes` are gone (`dec.io-from-source`).
  `firth run` runs a program on the real host, and `firth test` runs `world`
  cases on the VM, the Lean target semantics and the reference, which must
  leave the same state byte for byte. `LoweringSimulationMutants.lean` plants the
  miscompile above.
  Examples with hand-written cases are in `examples/io/` (echo, a line counter,
  a file copy, `wc`, decimal numbers). Left open by it:
  - `firth build`, which would write the image `firth run` makes, is in
    `todo.firth-command`.
  - `todo.program-fault-location`.
- IO-5, the differential comparison: `src/diffharness/worlds.py` generates
  programs that use the `World`, runs each over a scripted world on the
  reference, both VM executors and the Lean target semantics, and compares the
  whole state with an oracle in Python written from the specification. Some
  also run with `firth run` in a new directory. Planted bugs, shared and of one
  executor, are found. `check_vm_executor_agreement.py` runs the `examples/io/`
  cases on both VM executors. Left open by it:
  - `firth run` finds the bytes of an argument that is not UTF-8 in
    `/proc/self/cmdline`. A system without it, such as macOS, refuses such an
    argument (64), and the campaign leaves those cases out of its real-host
    comparison there.
  - The real host is compared on what a new directory can hold: no links,
    pipes, devices or full disks, which `tests_host_real.rs` covers in part.

  Only typed programs are generated: on an ill-typed one that copies, drops or
  hides a `World`, the reference carries on and the VM traps. For `[drop]` on
  a `World` the reference runner answers `success` with no world left, and the
  VM `resource-fault` with the `World` still there. Tests pin both
  (`FirthReferenceRunTest.lean`, `world-drop` in `tests_production.rs`).

- The reference's cost with a large `World` was `todo.reference-world-cost`, now closed;
  a large text on the stack is `todo.reference-text-cost`.

## Traceability

`dec.real-software-direction` section 4. Needs `todo.text-values`. The
consumers are the programs of `todo.real-programs`.
