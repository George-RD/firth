---
node: firth.toolchain.agent
status: open
created: 2026-12-22
---

# Four reports of `firth check` that misled or said too little

Found while writing `calc` (`todo.real-programs`), at `0aa32d8`.

1. **`firth.elaboration.stack-juggle` on a word that has no stack operations.**
   It counts the operations of the erased body, and binding several locals
   erases to a run of them. `table.name-at` and `table.add`
   (`examples/tools/calc/lib/table.firth`) and `lines` (`calc.firth`) are each
   one `locals` block, and are told that naming the values with `locals`
   usually reads better. The check is `longestStructuralRun program > 4` in
   `src/elaborator/Firth/Erasure.lean`.
2. **Warnings of imported files, every time.** `firth check calc.firth` prints
   seven warnings, six of them about files in `lib/`. Each names its file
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

- `stack-juggle` counts only operations the author wrote, or its hint does not
  ask for `locals` where the body is already one `locals` block. A word that
  writes five in a row is still warned about.
- `firth check` shows the root file's warnings in full and says how many
  imported files have, or a decision keeps today's report. `--json` still
  carries them all.
- A local with the name of a visible word is warned about, with both places,
  or the agent guide states the rule and a decision says why there is no
  warning.
- The import hint names `--root` when the path would leave the root.
- Each has a test that fails on today's report.

## Traceability

The thresholds themselves are `todo.stack-depth-lint-threshold`.
