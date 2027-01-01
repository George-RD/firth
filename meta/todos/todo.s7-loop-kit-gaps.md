---
node: firth.toolchain.agent
status: open
created: 2026-12-31
---

# Small gaps in the kit of the run with the loop

> Most were found in review after the kit (`eval/s7/loop/`) was closed for its run. Before
> anything is published a strict scan looks for private values and a fresh agent reads the
> free text (`eval/s7/loop/pre-registration.md`). The scan finds only what its patterns
> describe, so not a name or base64 (`eval/s7/programs/extract.py` lists more), and not a
> wrong figure. The gaps matter if the kit is used again.
> This page said on 31 December 2026 that none was seen in a log. The run of 1 January
> 2027 then met two that nobody had foreseen, and its report showed two more, all four
> under "Seen in the run" (`eval/s7/loop/results-2027-01-01.md`, sections 5 and 6). Of the gaps
> found in review the run had no case that we know of. No log was searched for them.

## Seen in the run

- *An extra field in a call of the author's own.* `mvp-004` wrote `inputs.json` with a
  field that Write does not take, holding the same text. `extract.make` counts every field that is not in
  `INPUTS` as the harness's words. So 68 phrases of the author's stood on both sides, the
  push stopped, and somebody had to rule on them.
- *Read's fixed warning that the file is shorter than the offset.* It comes as the item
  `tool_result:system-reminder`, is not known, and was ruled on three times (`mvp-021`, `mvp-034`, `mvp-049`), with the same result.
- *The start in the report.* "Authors from" is the smallest `from` of the verdicts, the time
  of the first line in a log. That was 00:38:13, and the first author got its message at 00:56:09.
- *The medians in the report* are the upper of the two middle values when their number is
  even: 85,988 tokens where the usual median is 85,886.5.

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
- An extra field of an author's own call counts as the author's text, is searched like the rest of it for private values,
  and is kept or counted in the extract. It raises no stop by repeating the author's words.
- Read's warning about the offset is a known item in its one fixed wording, with any numbers. Any
  other text in its place is put to a ruling.
- `report` gives the time of the first author's message as the start, and the usual median.
- Where the interpreter was not compared on a case, `scores.json` names the case and the reason. In the
  run it had only the count (2), so nobody can say why.
- Each has a planted case in `eval/s7/loop/test_loop.py`.
