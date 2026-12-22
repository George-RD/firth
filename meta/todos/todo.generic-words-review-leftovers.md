---
node: firth.toolchain.elaborator
status: open
created: 2026-12-22
---

## Goal

Fix what the automated review of generic words (PR #285, at 188e07a) found and
a check confirmed. Each fails safely: no wrong program is accepted, no result
is wrong and no ordinary program is refused.

- `tools/loop/update_kernel_exports.py` does not check that `instances` in the
  export manifest is a list of strings.
- `mvp_agent_gate.py`, and so `firth_run.py run`, accepts the name of an
  instance (`--entry 'keep[Int]'`) as an entry. `firth run` refuses it.
- An elaboration that was asked for instances by name does not say that a
  compile request with its source will be refused, because the source is
  elaborated again without them.
- `Account.chosenBy` learns nothing from a quotation given to a generic word,
  so the type of a later value can be missing from a report.
- The compiler measures the program, not the request that carries it, against
  the VM's 1 MiB (`todo.compiled-image-size-bound`).
- Wording: `docs/getting-started.md` and `firth help` ("checked for every
  type"), row R3 of `docs/roadmap.md` (`fold` takes no `push`), the first line
  of `examples/programs/generic-seqs.firth` ("any element type"),
  `spec/types/type-system.md` (a type variable takes no usage),
  `todo.compiler-linear-captures` (which stage brings the first linear value),
  and `dec.generic-words` (who refuses a type declared as `Handle` or
  `Bytes`).

## Acceptance criteria

- Each item is fixed with a test where it is code, or has its own todo.

## Traceability

Review 6458323199 of PR #285; `dec.generic-words`.
