---
node: firth.toolchain.agent
status: open
created: 2026-12-31
---

# Small gaps in the kit of the run with the loop

> Found in review after the kit (`eval/s7/loop/`) was closed for its run. None can
> reach a published text, since the strict scan runs before anything is published
> (`eval/s7/loop/pre-registration.md`), and none was seen in a log. They matter if the
> kit is used again.

## Acceptance criteria
- `ended` compares what the harness showed an author with the programs that `resume`
  restored under `kept/` too, not only with those written in the same container.
- `hidden` also covers the names of a verdict's fields, and a private value that
  `extract.private` finds only after undoing an escape (`\/home\/ann`). A verdict is
  looked at again after the masking.
- A push after git was killed while it wrote its index does not stop at the
  `index.lock` left behind, and an untracked directory in the run's worktree does not
  block it.
- Where `eval/s7/loop/pre-registration.md` names what is not searched for the name of a
  language, a later one also names a compaction's summary and the harness's copy beside
  a result (`toolUseResult`). `todo.s7-tool-result-text` has the search itself.
- `item` can show the whole of an item. It cuts one after 6,000 characters and says so,
  and nobody may rule that such an item is harmless before the rest was seen.
- The totals of `report` for tokens, runs, counted calls and items name whom they cover.
  They leave out the authors that were withheld, void or crashed, whose verdicts hold
  the same counts where there are any. The rates do not use them. Until then the text
  on the results says so and adds the others.
- Each has a planted case in `eval/s7/loop/test_loop.py`.
