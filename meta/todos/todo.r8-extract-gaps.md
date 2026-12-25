---
node: firth.toolchain.agent
status: done
created: 2026-12-24
---

# Gaps in the scripts that read trial logs, and two wordings

Found by the review of `c774a83` (the scripts that the trial for R8 pins). None
changes a score. `extract.py` keeps an author's own texts and searches them for
six words in a row that the harness also showed. Two texts escape that search:

1. **The kept rows of a read.** An author that writes another text over a file in
   its own directory and reads it back has that text in the extract, and it is
   not compared with the rest of the log. Such a write is not allowed, so the
   sample is a void, but its extract is archived.
2. **A field beside a thinking block.** The record says that only the thinking
   itself is left out of the search. None of the 7,922 blocks looked at had
   another field.

Until this is fixed, the fresh agent that reads every kept text before anything
is published (`dec.r8-kept-logs`) is the only guard for both.

Also:

3. A ruling names an item by its kind. A second system prompt, list of tools or
   model item that differs again has the same name, so the first ruling covers
   it.
4. Point 9 of `dec.r8-kept-logs` says that a log without a list of tools is a
   void whatever its result. `programs.py` counts a sample that is already a
   crash as a crash. Both are replaced.
5. Point 6 says that `cut-log.json` is refused beside any record of both rounds.
   `programs.py` looks at `log.json` and `transcript.json`, and not at
   `extract.json`. The trial's driver writes `log.json` before the extract, so it
   does not leave such an extract alone. A file put there by hand would pass.
6. The search for a language reads the harness's field `serverClassifierContext`,
   which holds the path of the working directory and the name of the repository.
   The evidence, which is indirect, says that no author is shown it, so every
   sample needs a ruling that should not be needed
   (`eval/s7/programs/pre-registration.md`, "Additions"). `item` in the trial's
   driver prints only the message of such a line, and not the field.

## Closed

25 December 2026, after pool 1 in Python and before the next pin. Each criterion below has planted cases in
`eval/s7/programs/test_programs.py` that fail without the change:

- points 1 and 2 in `extracted`, on rows that an author reads back and on the fields of a thinking block;
- points 3 and 5 in `analysis`, on a ruling beside a second digest and on a cut log beside an extract of one round and of two;
- point 6 in `published_test`, which also still runs the test that the pre-registration publishes. The driver of the trial is not
  in this repository, and what its `item` prints still has to be changed there;
- point 4 is a wording in `dec.r8-kept-logs`, point 9, dated and approved there. Point 5 needed none.

Two things from pool 1 went in with them: the harness's note about a turn of the session around the author is known by its whole
text (`recorded_turn`), and the fixed reply of a `Write` with the answer's own path is no match for the six words (`extracted`).
A third came from the work on the driver of the next part: a results file keeps the end of a long output too (`long_outputs`).

The change takes effect with the next pin of the scripts, which a dated addition to the pre-registration names.

## Acceptance criteria

- The rows of a read that are kept, and every field of a thinking block but
  `thinking`, `signature` and `data`, are searched. A planted log for each is
  refused, and gives an extract without the change.
- An item that is compared by digest has the start of the digest in its name.
- Point 9 names the exception for a crash.
- `cut-log.json` of the second round is refused beside an extract that shows both
  messages of the driver, and passes beside an extract of the first round alone.
- The six known places of `serverClassifierContext`, with their known values, are not
  searched, and every other place or value still is. Another name in the same place
  is a find.
- A trial that has started keeps its pinned scripts. The change goes in before
  the next pin or after the last sample.
