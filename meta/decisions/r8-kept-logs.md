---
id: dec.r8-kept-logs
nodes: [firth.toolchain.agent]
status: proposed
related: [dec.r8-trial-readings, dec.real-software-direction]
date: 2026-12-24
---
# What the R8 author trial keeps of an author's raw log

Proposed on 24 December 2026. It amends `dec.r8-trial-readings` on one point,
before any subject model has been given a task of the trial. It changes no
criterion, no rule on voids and no rule of comparison.

## Context

`dec.r8-trial-readings` says that the transcripts are committed, and that a raw log that
survives a lost container is read again and decides (point 6, "API errors"). The archives
of the trial are pushed to a public repository and become readable when the key is
published. A raw log holds more than the author's work: ids of the account, the
instructions of connected servers, and in many sessions an index of the
maintainer's private notes. A script that replaced the ids missed several
forms of them in review, and no pattern finds a private sentence.

## Decision

1. **A raw log is never archived**, cleaned or not. The audit, the context scan, the log's
   record and the check of the author's tools run on the raw log, in the session
   that ran the author, before anything leaves it.
2. **An extract is archived in its place**, made by `eval/s7/programs/extract.py`
   from a list of what is kept: the driver's messages, the author's texts and
   calls with their inputs, results inside the author's own directory, model, tokens and
   stop reasons; for every line left out its type, the names of its keys and a count; and
   the SHA-256 and size of the raw log and the SHA-256 of each checker. The full output of the
   checks lies beside it, less the quoted text of an item that names another sample.
3. **A second look refuses and never rewrites.** What looks like an identifier in a
   finished archive stops the push. A value that is an author's own text is
   ruled on by hand, and the ruling is archived with its reason.
4. **"A raw log that survives is read again" holds inside its session.** Once the
   container is gone, the archived output of the checks and the extract decide.
   "Transcripts" in R8 and in the todo means the extracts with the output of the checks.

## Consequences

- Every answer can be scored again from the archives alone. The statuses can be derived
  again from the checks' output. The checks cannot be repeated by a reader, because
  the logs are not published. The report says so as a limit.
- The digest shows which log a check read only to somebody who has that log.

## Alternatives rejected

- **Archive cleaned logs.** It is the easier way for a reader, who could repeat the checks. It
  would publish whatever the patterns miss, and nothing published can be taken back.
- **Keep the raw logs in private.** The containers are not kept, and a promise about logs that
  nobody can see adds nothing to the digest.
