---
id: dec.r8-kept-logs
nodes: [firth.toolchain.agent]
status: accepted
related: [dec.r8-trial-readings, dec.real-software-direction, dec.agent-development-rules]
date: 2026-12-24
---
# What the R8 author trial keeps of an author's raw log

Approved by the coordinating session
(https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K) under
`dec.real-software-direction`, 24 December 2026, after the independent review of
71e6cb6, and before any subject model has been given a task of the trial.
Point 9's rule on a log without a list of tools was changed after that, before the trial, with the same approval.
Point 7 was added to on the same day, after the first author of the trial had ended and before the second started, with the same approval.
The changes of 25 December 2026 were made after pool 1 in Python and before the next part of the trial. They are the exception for a crash in
point 9 and the section "Added on 25 December 2026". The coordinating session approved them on that day under `dec.real-software-direction`, on
condition that the independent review of the commit that is merged passes. Pool 1 in Python is not judged again.
The section "Added on 26 December 2026" was written after both arms of pool 1, and has an approval of its own.
**It changes how a criterion is read** (rule 2). Row R8 in `docs/roadmap.md` asks for "the pass rate
retained", which point 2 of `dec.r8-trial-readings` reads as kept on record with the transcripts.
`todo.s7-real-software-tier` asks for transcripts too. For this trial a transcript means the extracts and the output of the checks that
are described here, and not the raw logs. It also amends point 6 of
`dec.r8-trial-readings`: it adds two causes of a crash (points 6 and 8 below), five of a void (point 9) and
two texts that are no notice (point 7), and limits "a raw log that survives is read again" to
its session (point 5), and it lets the verdict be "not decided" when an answer is withheld (point 4).

## Context

The archives of the trial are pushed to a public repository and become readable when the
key is published. A raw log holds more than the author's work: ids of the account, the
instructions of connected servers, and in many sessions an index of the
maintainer's private notes. A script that replaced the ids missed several
forms of them in review, and no pattern finds a private sentence.

## Decision

1. **A raw log is never archived**, cleaned or not. The audit, the context scan, the log's
   record and the check of the author's tools run on the raw log, in the session
   that ran the author, before anything leaves it. The driver copies the log before it runs a round's answer, and every
   check of that round reads the copy.
2. **An extract is archived in its place**, made by `eval/s7/programs/extract.py`
   from a list of what is kept:
   - the driver's messages, only if they are exactly what the driver sent;
   - the author's texts, its hand-back and each allowed call with its input, and the numbered lines of a read
     inside its own directory, if a file there or the author's answer has them;
   - of a call that is not allowed, the tool's name and a digest of the input. The audit's output keeps no more;
   - model, effort, version, tokens and stop reasons, each only if it has the form of a word;
   - of every other line its type and the names of its keys, with a count. **The author's thinking is one
     of these and is left out.** Of connected servers there is a count and whether a text named a language, and no name;
   - the SHA-256 and size of the raw log, and the SHA-256 of each checker.

   The full output of the checks lies beside it, less the quoted text of an item that names another sample.
3. **Private words.** What an author wrote is evidence and stays, so three things look for private words in it:
   - no extract is made when six words in a row of the author's also stand anywhere else in the log, and not in the prompt or the
     driver's messages. Every value and every key that is not kept is searched. Only the author's thinking and the harness's second
     copy of its calls are not;
   - what looks like an identifier, a key or a private path in a finished archive stops the push. Nothing is rewritten;
   - before the key or anything else is published, a fresh agent reads every kept free text once for private content. If it
     finds some, **the key is not published**. The plain files are, without that text, with its digest and the reason. Then
     nobody outside can check that an archive has the SHA-256 that its commit names.
4. **A refusal costs the push and never the score.** The driver waits, and the coordinating session rules in
   the same session. If the value is harmless, it is archived with the reason and the push goes on. A message of the driver
   that was changed between its opening words and `reply "done".` is never harmless. Found before the round's answer is run, it is the void
   of point 9. Found later, the sample keeps its status and the report names it. If the value is
   private, the text is withheld, and its digest and the reason are archived. The sample
   keeps its status, and its answer is not scored, by anyone. Every result is then given twice, with all such samples as passed and as
   failed. An answer that is known to have failed a visible case counts as failed in both. A pool is cleared only if both agree. The
   verdict is given only if every way to count these samples gives the same answer. If not, or if there are more than ten, it is "not decided".
5. **"A raw log that survives is read again" holds inside its session.** Once the
   container is gone, the archived output of the checks and the extract decide.
6. **A log with a cut line.** No check can read a log in which a line is not whole JSON. When a round is over, the driver copies the
   log and looks for such a line in the copy, **before it runs that round's answer**, so a cut is always known before a result. If
   a second look, at a new copy at least a minute later, finds the same line, the answer is not run, and the sample is a crash of that
   round and is replaced, in both languages alike. `cut-log.json` keeps the round, counted from the driver's messages in the log,
   and both looks with their times, the line's number and the log's digest. The analysis refuses it beside any sign that the round's
   answer was run or its log was read: in the first round any file but the answer, in the second any result of that round, any
   record of both rounds, or a first answer that did not fail.
   A longer log has more lines to cut, so this could reach Firth more often. The report gives it by language, as it does any crash.
7. **A language that is named to an author.** Everything that the harness puts into the context is searched for "Firth"
   and "Python", also what stands beside or behind a message of the driver, or in a reminder within a tool's result. Only the
   driver's own words and what a tool gave back are not. A find is never a known item. If it is in a session's first author, the session stops, and the
   source is taken out of the session. Besides the path of the working directory itself, two texts are excepted, each whole and
   in one kind of item alone:
   - **"Run any Python that reads them with `-I`."** in the `environment` item. The harness shows it to every agent in the
     same words, as advice on downloaded files, and it cannot be taken out of a session. It names Python and
     not Firth, so if it favours a side, that is Python. The log's record and the extract say for each author whether it was
     shown, and the report gives this by language. If the harness's words differ on the day, the session stops.
   - **The path of the author's own prompt** in `read_truncation_notice`, since the authors' directory is `/home/user/firth`. Only Firth
     authors get this notice, as only their prompt is longer than one read. It tells them nothing that the driver's first message did not.

   There is no third exception. If one seems needed, the set-up changes instead or this record does.

   **Added on 24 December 2026, after the first author of pool 1 in Python and before the second.** The harness's logs hold a field
   `serverClassifierContext` beside the result of some calls, with the path of the working directory and the name of the repository's remote,
   `George-RD/firth`. The search reads it, because it reads every field but `cwd` and `gitBranch`. Nothing shows that an author sees it, and
   the growth of the input in other sessions speaks against it. So it is taken as a record beside the conversation and not as a text that an
   author is shown, and this is no third exception to what an author may be shown. The source is left in the session. A sample is kept in this respect only if a
   test shows that the search finds nothing else in its log, and each sample is ruled on by itself, in both languages alike. If the log is gone before the
   test has read it, the sample is void, and point 5 does not apply to this item. The test, the evidence, its limits and what
   follows if this proves wrong are in the addition of the same day to `eval/s7/programs/pre-registration.md`. The coordinating
   session approved this.
8. **An author that was killed.** If the machine or the harness ends an author, its log stops in an open turn: the last line is a
   call, a call's result or a message of the driver, with no hand-back. The driver looks twice, at least 60 minutes apart. If the log has not changed and
   the answer in the files is complete, the round goes on as usual. If the answer is not complete, the sample is a crash of that
   round. `killed.json` keeps the round, both looks with the log's digest, and the reason that the coordinating session gave. The
   analysis refuses it unless the log's record shows the open turn and no complete answer. An author that ended its own turn is
   never such a case, whoever rules: a crash needs the open turn in the log. It also refuses to keep a sample whose log stops in such a
   turn without a complete answer and without `killed.json`. A first round that was left open and went on to a second is not found this
   way. It shows only in the extract's stop reasons. `lost.json` is for a lost container alone.
9. **Another tool list or another effort than planned is a void**, like another model, in either language. `programs.py` derives it
   from the log's record. The effort stands in the agent definition before any answer does, so it should not follow from
   a result. If the harness lowered it in long or loaded turns, that would reach Firth's authors more often. The report gives voids by
   cause and language.
   - A turn that another model or a tool of the server's took part in is a void too, in either language. It is found by a list of
     what a turn of the author's own can hold, and anything else counts. The harness can offer an author an advisor, a stronger
     model. The author decides whether to ask, and may do so more often on a hard task, so this void can follow from how hard the
     work was. The report gives it by language and says so. An advisor on offer that was not asked is no void, and the report
     counts it by language.
   - Another text sent to the author than the planned one, in either round, is a void too. The author is stopped if it still works, and no
     answer to that text is run. `other-message.json` keeps the round and the reason, and the analysis refuses it beside a result of that round.
     The driver's script refuses it when the log shows the planned texts and nothing else.
   - The system prompt, the list of tools with their descriptions, and the item that names the model must be those that the
     session's first author was shown, by their digests. Another one is an item to rule on. So is a compaction, always: a model
     writes it, and the log does not say which. A log without a list of tools is a void, whatever its
     result, unless the sample is already a crash. Then it stays a crash, and both are replaced. (The exception for a crash was
     written down on 25 December 2026, with the same approval. `programs.py` and the pre-registration had it before.)

## Added on 25 December 2026

Approved by the coordinating session, as said at the head of this record. It holds from the next pin of the scripts. Pool 1 in Python ran on the
scripts as they were.

- **To point 3.** The lines of a read that are kept count as the author's words in the search for six words in a row, without their numbers, since
  an author can have put them into the file. Of a thinking block only `thinking`, `signature` and `data` are left out of that search. One text more is
  left out: "File created successfully at:" with the rest of the harness's fixed sentence, if it is the whole result of an author's own `Write` and
  names the path that the call wrote. With another path or any addition it is searched.
- **To point 7.** The six places of `serverClassifierContext` that hold the path of the working directory and `George-RD/firth` are not searched for a
  language, if they hold exactly that and stand beside the result of a call of the author's. Then the sample needs no ruling for them. Every other place and value is
  searched as before. The label of another sample in the field is a void, and the name of the sample's task there is an item to rule on. If
  the field proves to be shown to authors, what the pre-registration says of the samples kept in this way holds for these too. The raw log is not
  archived, so `log.json` keeps the numbers of the lines on which the field stood, and which of them a turn of the author's followed (`field`).
  *Clarified later on the same day; approved only with the section of that day in `dec.r8-trial-readings`:* so from the next pin of the scripts the test of
  24 December is not run, and what that paragraph says of it falls away. That is "only if a test shows", the ruling on each sample by itself, and the void for a
  log that is gone before the test has read it. The search that runs on every log does the test's work. Without the output of the checks of a log no
  status can be derived, unless the kept files show a void or a crash that needs none.
- **To the known items.** The harness's note that a turn of the session around the author "was answered or interrupted in a way not shown
  here" is an item of its own, `background-note`, and may be a known one. A fresh agent ruled in pool 1 that it is neutral, for this text with one recorded
  turn. Its text is compared whole, but for its ids and its time, and only one in a log counts. Any other text of that kind, or a second note, is
  ruled on. The other fields of its line are compared by their form: ids, a time, a version, true or false, the working directory of the trial, a
  branch that names no language, short words, names of tools. A field of another form makes the line an item to rule on. The words of a branch, of an entry
  point or of a slug can be any others, but another sample or the sample's task there is found, and so is a language.
- **To point 9.** An item that is compared by digest has the first twelve characters of the digest in its name, so a ruling covers that one alone.
- **To point 6.** An extract that shows both messages of the driver is a record of both rounds. `programs.py` did not look there before.
- **To the output of the checks.** Of an output of more than 20,000 bytes a results file keeps the last 500 bytes (`last`) beside the first
  20,000, the length and the digest. A tool says at the end why it stopped, so before this a program that wrote much to standard error and then met a
  memory limit hid which limit it was, the trial's or the machine's. No answer is judged differently, since the whole output is compared before it is
  cut, and an author is shown the first 20,000 bytes alone, as before.

## Added on 26 December 2026

Approved on 26 December 2026 by the coordinating session (https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K), under the
delegation in `dec.real-software-direction`, on condition that the independent review of the commit that is merged passes. It was written after both arms of pool 1 had run and before any scored author had started. It holds from the next pin of the scripts.

- **To point 3.** An author that reads its own answer file back makes a call that is not allowed, and the sample is a void, as before. The rows that this read shows are not searched as the harness's
  words if each is, whole and with its number, a line of what the author last wrote to that file before the read. Any other row, and all else in the result, is searched. The extract does not keep the rows, since it has them in the
  `Write`. Without this the search stops the push for the author's own words, as it did for `r8-019` of the Firth arm.
  *Side:* neither. A find changes no status by itself.

## What a reader can check, and what must be taken on trust

| Can be checked in the archives | On trust |
| --- | --- |
| each call and its order | what the harness put into the context, beyond kinds, lengths and counts |
| that the last write is the answer that was scored | that no other author's id was in the log |
| the text of both messages that the driver sent | the list of the author's tools |
| tokens, and every result | which lines of the prompt were read |
| | that a sample voided for another message was sent one |

## Consequences

- Every answer that was scored can be scored again from the archives alone. The statuses can be derived
  again from the checks' output. The checks cannot be repeated by a reader, because
  the logs are not published. The report says so as a limit, with the table above.
- The digest shows which log a check read only to somebody who has that log.
- The searches have limits. A paraphrase of a private note, or fewer than six of its words, passes the first. The
  second does not see base64 or another encoding, a name, a telephone number, an address without a dot in its host (`jo@localmail`), or an
  account's name in the address of a site (`github.com/<name>/...`). Text under more than four layers of escapes is refused, since it is not read
  to its end. The fresh agent's reading is what is left for these, and it can miss something too.
- A top-level field's name and a time in the harness's lines are kept if they have the form of a word, even if that word is a name.
- An item on the known list is known by its kind, not by its text, except for the three that point 9 compares. These are compared with
  the session's first author, so what that author itself was shown is known by its kind alone.
- What stands in the results of an author's own calls is not compared with the prompt or with the harness's usual sentences. A text without a
  reminder's tag beside the rows of a read, or behind the sentence that a `Write` gives back, is not found, and neither is a picture or a document there.
- A cut log or a killed author in the second round reaches only a sample whose first answer failed, and replaces it.
  `dec.r8-trial-readings` named two such causes; these are two more. That favours the language that fails more first answers, if either.
  The report gives crashes by round and language. Another text sent as feedback is a void that reaches only such samples as well.

## Alternatives rejected

- **Archive cleaned logs.** It is the easier way for a reader, who could repeat the checks. It
  would publish whatever the patterns miss, and nothing published can be taken back.
- **Keep the raw logs in private.** The containers are not kept, and a promise about logs that
  nobody can see adds nothing to the digest.
- **Leave out what the author wrote as well.** It would protect more, and leave a reader nothing to judge an author's
  work by.
- **Put the prompts outside `/home/user/firth`.** It would need no exception for the notice. It would change the set-up that the probe
  tried, and a read outside the working directory may need a permission.
