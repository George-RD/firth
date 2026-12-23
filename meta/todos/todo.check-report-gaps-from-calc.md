---
node: firth.toolchain.agent
status: done
created: 2026-12-22
---

# Reports of `firth check` that misled or said too little

Done 22 December 2026, all four:

- 1: #279; `runWarningTests` in `FirthQuotationTest.lean` has a body of one
  `locals` block with no warning.
- 2: `firth check` prints one line for the warnings of imported files, with
  their number and the command that shows them (`standardLibrary` in
  `FirthCliTest.lean`); `--json` has them all.
- 3: #286, `firth.elaboration.local-hides-word`.
- 4: #286; the hint names `--root` (`FirthCliTest.lean`, "the hint for an import
  that leaves the root names --root").

The report as it was filed:

Found while writing `calc` (`todo.real-programs`), on `claude/world-source` at
`b30efac`. The first no longer happens at `ba250d8`; the others do.

1. **`firth.elaboration.stack-juggle` on a word that has no stack operations.**
   Fixed since #279, which counts the operations the author wrote. It counted
   those of the erased body, and binding several locals erases to a run of
   them. `table.name-at` and `table.add`
   (`examples/tools/calc/lib/table.firth`, which `stdlib/map.firth` replaced
   after `4ea6f21`) and `lines` (`calc.firth`) are each
   one `locals` block, and were told that naming the values with `locals`
   usually reads better.
2. **Warnings of imported files, every time.** `firth check calc.firth` prints
   three warnings, all about the files that `calc` had in `lib/` then. Each names its file
   (`todo.imported-warning-paths`), but the author of the root sees them on
   every check and cannot tell at a glance which are new.
3. **A local that hides a word, silently.** This checks with no warning, and
   `main` leaves 5:

   ```text
   : kind ( -- r:Int ) 1;
   : a (forall ρ; ρ x:Int -- ρ r:Int) locals { kind } { kind };
   : main ( -- r:Int ) 5 a;
   ```

4. **The hint for an import that leaves the source root does not name
   `--root`.** `firth.name.import-path` says that `..` cannot climb above the
   root, but not that `--root DIR` moves it, which is what the author needs.

## Acceptance criteria

- `stack-juggle` counts only operations the author wrote (done), with a test
  that a body of one `locals` block is not warned about.
- `firth check` shows the root file's warnings in full and says how many
  imported files have, or a decision keeps today's report. `--json` still
  carries them all.
- A local with the name of a visible word is warned about, with both places,
  or the agent guide states the rule and a decision says why there is no
  warning.
- The import hint names `--root` when the path would leave the root.
- Each has a test that fails on the report as it was.

## Traceability

The thresholds themselves are `todo.stack-depth-lint-threshold`.
