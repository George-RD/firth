---
id: dec.r8-kept-logs
nodes: [firth.toolchain.agent]
status: proposed
related: [dec.r8-trial-readings, dec.real-software-direction, dec.agent-development-rules]
date: 2026-12-24
---
# What the R8 author trial keeps of an author's raw log

Proposed on 24 December 2026, before any subject model has been given a task of the trial.
**It changes how a criterion is read** (rule 2). Row R8 in `docs/roadmap.md` asks for "the pass rate
retained", which point 2 of `dec.r8-trial-readings` reads as kept on record with the transcripts.
`todo.s7-real-software-tier` asks for transcripts too. For this trial a transcript means the extracts and the output of the checks that
are described here, and not the raw logs. It also amends point 6 of
`dec.r8-trial-readings`: it adds two causes of a crash (points 6 and 8 below), two of a void (point 9) and
two texts that are no notice (point 7), and limits "a raw log that survives is read again" to
its session (point 5).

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
   the same session. If the value is harmless, it is archived with the reason and the push goes on. If it is private, the
   text is withheld, its digest and the reason are archived, and the sample's status and score stand.
5. **"A raw log that survives is read again" holds inside its session.** Once the
   container is gone, the archived output of the checks and the extract decide.
6. **A log with a cut line.** No check can read a log in which a line is not whole JSON. When a round is over, the driver copies the
   log and looks for such a line in the copy, **before it runs that round's answer**, so a cut is always known before a result. If
   a second look, at a new copy at least a minute later, finds the same line, the answer is not run, and the sample is a crash of that
   round and is replaced, in both languages alike. `cut-log.json` keeps the round, counted from the driver's messages in the log,
   and both looks with their times, the line's number and the log's digest. The analysis refuses it beside any sign that the round's
   answer was run or its log was read: in the first round any result, in the second any but a failed first one.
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
8. **An author that was killed.** If the machine or the harness ends an author and its log shows no end of the turn, the driver waits
   60 minutes and stops, and the coordinating session rules. A complete answer in the files counts and the round goes on as usual. Without one
   the sample is a crash of that round, recorded in `lost.json` with the reason. An author that ended its own turn is never such a case.
9. **Another tool list or another effort than planned is a void**, like another model, in either language. `programs.py` derives it
   from the log's record. The effort stands in the agent definition before any answer does, so it should not follow from
   a result. If the harness lowered it in long or loaded turns, that would reach Firth's authors more often. The report gives voids by
   cause and language.

## What a reader can check, and what must be taken on trust

| Can be checked in the archives | On trust |
| --- | --- |
| each call and its order | what the harness put into the context, beyond kinds, lengths and counts |
| that the last write is the answer that was scored | that no other author's id was in the log |
| the text of both messages that the driver sent | the list of the author's tools |
| tokens, and every result | which lines of the prompt were read |

## Consequences

- Every answer can be scored again from the archives alone, except one that was withheld. The statuses can be derived
  again from the checks' output. The checks cannot be repeated by a reader, because
  the logs are not published. The report says so as a limit, with the table above.
- The digest shows which log a check read only to somebody who has that log.
- The searches have limits. A paraphrase of a private note, or fewer than six of its words, passes the first. The
  second does not see base64, a name, a telephone number, an address without a dot in its host (`jo@localmail`), or an
  account's name in the address of a site (`github.com/<name>/...`). Text under more than four layers of escapes is refused, since it is not read
  to its end. The fresh agent's reading is what is left for these, and it can miss something too.

## Alternatives rejected

- **Archive cleaned logs.** It is the easier way for a reader, who could repeat the checks. It
  would publish whatever the patterns miss, and nothing published can be taken back.
- **Keep the raw logs in private.** The containers are not kept, and a promise about logs that
  nobody can see adds nothing to the digest.
- **Leave out what the author wrote as well.** It would protect more, and leave a reader nothing to judge an author's
  work by.
- **Put the prompts outside `/home/user/firth`.** It would need no exception for the notice. It would change the set-up that the probe
  tried, and a read outside the working directory may need a permission.
