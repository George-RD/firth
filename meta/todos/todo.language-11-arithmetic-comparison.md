---
node: firth.toolchain.compiler
status: done
created: 2026-09-08
---

Requires: language-05-baseline-acceptance language-10-inventory-contract

## Goal

Deliver the portable arithmetic and comparisons required by allocation.

## Acceptance criteria

- Support subtraction, minimum and comparison through defined primitives or checked words, with consistent parser/type/refinement/reference/compiler/VM behaviour.
- State numeric ranges, underflow and overflow exactly. Resolve the current Int name versus non-negative execution mismatch without silently changing frozen semantics.
- Test boundary values and invalid operands on both hosts, and add generated differential cases.
- Publish runnable examples and a capability table backed by tests. No untested signed/floating-point or general I/O promise.

## Progress

- 10 October 2026: audit against the criteria. Subtraction (since
  #122; `runs_sub` in `src/interpreter/Firth/ProgramLogic.lean`) and the
  comparisons `<=`, `>`, `>=` (`dec.comparison-primitives`) are Gamma
  primitives on every host; minimum is not, and each example defines its
  own, so a shared `min`/`max` waits for multi-file imports
  (`todo.language-12-data-and-modules`). `dec.int64-arithmetic` (proposed)
  records the integer range, overflow and `MIN div -1` semantics and the two
  integer-width divergences left, both from the reference's unbounded
  integers: overflow, and the theoretical length of a sequence of 2^63 or
  more elements, where the VM traps and the reference does not (the VM's
  256-frame call-depth bound is a separate difference). It recommends running
  the reference under `int64Gamma` with `seq-int.len` and `seq-bool.len`
  checked too. Still open: that decision and its change, a hand-written VM
  overflow trap among the example cases, and a capability table whose rows
  name their tests (`docs/getting-started.md`, held while an S7 authoring
  window is open).
- 10 October 2026: the example cases refuse a Bool used as an Int
  (`examples/programs/refused/bool-plus.firth`, a comparison's result added
  to a count, refused with `firth.type.primitive-input-mismatch`).
- 10 October 2026: the capability table in `docs/getting-started.md` has a
  "Checked by" column naming the cases and tests behind each row. Rows that
  had none now have cases: out-of-range `Seq Bool` `at` and `set` trap on
  both hosts, and refused cases cover a text literal, a character literal,
  a literal past the signed 64-bit range, an unimported `stdlib/core.firth`
  word and, until `send` was removed (`dec.io-from-source`), a word using
  `prim send` (`examples/programs/refused/`). `check_language_examples.py`
  also checks that `MIN div -1` traps on the VM, and `test_firth_run.py`
  refuses a quotation-shaped input. Still open: `dec.int64-arithmetic` and
  its change, the VM overflow trap among the example cases, and `min`.
- 10 October 2026: minimum is a checked word. `stdlib/core.firth` exports
  `core.min-int` and `core.max-int`, whose contracts are proved for every
  pair of integers (`min_int_contract`, `max_int_contract` in
  `src/proofs/Stdlib/Core.lean`, recorded in `src/proofs/records.json`) and
  which the example cases run on both hosts, i64 extremes included.
  `examples/programs/allocate.firth` imports the file and uses `core.min-int`
  for its partial policy in place of its own `min`. The inventory allocator
  does not use it: `allocate-one` branches on `requested < remaining + 1` to
  choose the reason code as well as the amount, so a `min` call would add a
  comparison without removing one. S4 therefore stays open
  (`docs/roadmap.md`): the M1 component does not yet use the library.
- 15 December 2026: `dec.int64-arithmetic` is accepted, option 2
  (`dec.real-software-direction` section 7). Still open: the change itself,
  in its own PR with everything option 2 lists, and the VM overflow trap
  among the example cases.
- 21 December 2026: done with #276, which makes `dec.int64-arithmetic`
  option 2. The reference runner runs under `int64Gamma` (Gamma version
  0.10, target image 10), which now checks `seq-int.len` and `seq-bool.len`
  too, so integer overflow, `MIN div -1` and the length of a sequence of
  2^63 or more elements trap with `primitive-fault` on both hosts, and the
  runner refuses an integer literal or starting value outside i64. Progress
  is re-proved for the new registry (`RegistryProgress.lean`), the
  differential harness has no `expected-portable-overflow` class, proof
  records accept only `int64Gamma`, the allocator contracts assume fewer
  than 2^63 quantities, and the compiler and target theorems lose the
  sequence-length exception. `examples/programs/cases.json` has four
  hand-written overflow traps (`fact` of 21, `divmod` of `MIN -1`, `diff`
  of `0 MIN` and of `MAX -1`) run on both hosts, and `FirthCliTest.lean`
  states the stack at each of those traps by hand. Nothing in the criteria
  stays open.

## Traceability

Consumer-derived slice of PRD G2/G6/G9; supersedes adding arithmetic merely to fill a checklist.
