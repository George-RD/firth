---
id: dec.r8-trial-readings
nodes: [firth.toolchain.agent]
status: accepted
related: [dec.real-software-direction, dec.agent-development-rules]
date: 2026-12-23
---
# How the acceptance criteria of the R8 author trial are read

Accepted on 23 December 2026 by the coordinating session
(`https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K`), after an independent
review, under the delegation in `dec.real-software-direction`. When it was written
no subject model had been given a task of this trial.

`dec.r8-kept-logs` amends this record. It says what "transcripts" means here, adds two causes of a crash, which in the second
round depend on a failed first answer as the two in the table do, and five of a void, and
limits "a raw log that survives is read again" in point 6 to the session that ran the author. It makes an item that names
a language one that is always ruled on, and excepts two texts: "Run any Python that reads them with `-I`." in the harness's `environment` item, and the path of the
author's own prompt in its notice that a file was cut. An answer whose text is withheld is not scored, and the verdict can then be "not decided".

The section "Added on 25 December 2026" changes point 6 and clarifies points 3 and 7. It was written after the result of pool 1 in Python was known, and has an approval of its own.
The section "Added on 26 December 2026" changes point 8: it raises the limit and leaves out the Haiku row. It clarifies point 6. It has an approval of its own too.
The section "Added on 26 December 2026: the scored run" settles what point A of 25 December left open. It changes who starts after a loss (point 6) and the number of sessions (point 8), and says where point 7 is not kept by the coordinating session. It has an approval of its own too.

## Context

`todo.s7-real-software-tier` says how the author trial for R8 is to be run. Some
of its lines can be taken in two ways, and some of October's protocol
(`eval/s7/harder/scored-run/preregistration.md`) does not fit programs that one
author writes whole. Rule 2 asks for a record where a criterion is read or
changed. Points 1 and 2 are readings. Point 3 adds a test that is stricter than the
todo's. Point 6 changes a criterion. The others settle what the todo leaves open.

"Pool" is a set of calibration tasks, apart from the scored set. A rate is that
of tasks passed within two rounds, unless it says otherwise. The **ceiling** is
11 of 12 (0.917), as in October.

## Decision

1. **"Before any trial" means before any scored sample, for the hidden cases
   and references.** The todo puts the pool before the freeze, so the pool is not
   the trial that the set must come before. The specifications, the sample count
   and the rule for comparing the languages are written and hashed before the
   first pool sample as well. If the difficulty changes (point 3), the changed
   specifications are hashed before the first sample of the second pool.
2. **"With the pass rate retained" in R8 means kept on record**, with the
   transcripts. The roadmap uses the word so elsewhere, and no earlier rate exists
   for programs of this kind. R8 may be proposed when the scored run is complete,
   its rate and transcripts are committed, and at least one scored Firth sample
   of the primary subject passed in each of the five shapes, one of them on a task
   whose reference is over 500 lines. The row states the rate, however low, and
   every line of the todo that is reported as not met.
3. **A line for headroom, below the ceiling.** "Materially higher" needs a gap of
   1/6, which cannot exist above a Python rate of 0.833. So the pool's Python arm,
   24 samples, must pass **at most 18**. The todo asks only that neither language is
   at the ceiling. This line exists to leave room for a gain in Firth, so it picks
   tasks that Python fails some of the time. The report says that the tasks are not
   a sample of ordinary work and that the rates say nothing about it.
   - On a miss the scored set is made harder once, in ways written down
     beforehand, and a second pool of new tasks of the changed kind checks it:
     at most 13 of 18 in Python.
   - A pool needs all its 24 or 18 samples, so in the pool a void or crash is
     replaced however many there are, and no cell closes.
   - The Firth arm runs on the last pool used, at the freeze. At its ceiling (22
     of 24, or 17 of 18) it counts as a miss too. There is one change of
     difficulty and one second pool in all, whichever language causes it.
   - **After a second miss the trial does not stop.** R8 asks for a rate, which
     needs no room above Python. The set is frozen and run as it is. A search that
     goes on until Python fails would choose the result.
   - The pre-registration and the report then say, before any scored sample, that
     the set was not shown to have headroom, that it is not expected to show Firth
     materially higher, and that it cannot if the scored Python rate is above
     0.833. The rule of comparison stays the same.
   - If a language was at the ceiling in the last pool, the todo's line on the
     calibration pool is reported as not met. If one is at the ceiling in the
     scored run, the todo's line on the ceiling stays unmet until a further set, as
     it says.
4. **The primary subject is Sonnet 5.5, by its exact id**
   (`claude-sonnet-5-5`), if the probe before the pool shows that id in the
   transcript. If it cannot be had, another subject needs a record of its own,
   accepted before the first pool sample. Haiku 4.5 goes by its exact id too; if
   it cannot be run, that line of the todo stays open.
5. **Authors get no tool to check or run a program.** They read and write files,
   as in October, and see the text of `firth check` in the feedback round. The
   report says that nothing was measured about an author who runs its own tests.
   Each author writes one program, and each task has **3 authors for each language
   and subject**.
6. **Departures from October's protocol.** The todo asks for the existing
   protocol "applied as written". This record changes that line for the points
   below and for nothing else. The pre-registration states each one, and the
   rules under the table in full.

   | Departure | Side it could favour |
   | --- | --- |
   | Only the last successful write of an answer file is compared with the kept copy. The todo allows this change | Firth: its answers are longer and are written in pieces more often. In the harder tier, where both languages ran, both samples that the old rule voided were Firth's |
   | An author that stops, or runs out of output, without a complete answer is a failed sample. October replaced it as a crash. What an API or infrastructure error does is under the table | Python: in October the output limit reached 7 of 8 Sonnet authors in Firth, who all went on, and none in Python |
   | A complete answer counts although its author never handed back, after an API or infrastructure error too. October replaced such a sample as a crash | Not known: October had no crash in either language. Perhaps Firth, whose longer runs meet the output limit and errors more often |
   | An injected item that is not on the list of known items is ruled on, and the sample may be kept. October voided it | Firth: both samples that October voided this way were Firth's |
   | `AGENTS.md` is not in the authors' directory, unless the probe shows that it cannot be kept out. Then it stays, the pre-registration names its version by commit, and the report lists it as a limit | Python, slightly: the file has some facts about Firth and its commands, though the public documents have them too. It also tells an author that Firth is being measured, and which way that worked is not known |
   | The verdict comes from `firth run`, with no step limit | Firth: only Firth had a step limit in October |
   | Each run may take 60 s in both languages, in place of 300 s in Firth and 30 s in Python. The limits on memory, processes and output are the same in both, and new. The memory limit of 1 GiB is on the data of each process, not on all of them together | Python for the time: it gets twice as much, and Firth a fifth. Not known for the others |
   | A program that did not start is started again, and then scoring stops. A tool that fails after the start is tried again beside a known good program. If the known good one runs and the tool fails again, the failure counts against the program and scoring goes on. A program killed from outside, for example by a machine out of memory, falls under the same rule | Python: a defect of Firth's own tools can fail a Firth sample |
   | One author writes one program and not the whole set | Firth, through the output limit, which reached only Firth authors when each wrote six programs. Perhaps Python, because feedback on one task no longer helps with another |
   | An answer passes when every visible and every hidden case passes. October's verdict was the hidden cases alone. A second round without a program leaves the first answer standing, which fails, since only a missing answer or a failed visible case brings a second round | Neither, as far as is known |
   | The prompt gives the task first and shows three to five cases. A Firth author also gets the library's files. The feedback shows every visible case and is cut at 20,000 characters | Firth, through the library, which October's authors did not have. Perhaps Python through the cut, since the checker's text is long |
   | Voids and crashes close a cell of one task and language, not of a whole language (below) | The language that loses more samples, since the comparison still gives a result. In October that was Firth: the only cell that reached the cap was Haiku 5.5 in Firth |
   | Every void is ruled on before any hidden case is run (below) | The visible results are known by then and the hidden ones are not, and no rule on voids and crashes looks at the hidden ones. Only the crashes for undelivered feedback and for a container lost in the second round depend on a visible one, since only a failed or missing first answer gets feedback. An API error in the second round also reaches only such samples, though its rule reads no result. That favours the language that fails more first answers, if either |
   | Four authors work at a time, unless the probe shows that they see each other. Then they work one at a time, as October's did | Not known. The scan of each log for other samples covers what they could see of each other |
   | A refusal counts as a caught error only with a witness: an input of the task on which the refused program would have gone wrong. October asked whether the corrected answer behaves differently on a hidden test | Python: Firth is credited with a caught error less often |
   | Cost in kernel steps is measured only for answers that pass, on hidden cases of at most 8 KiB of input. October measured every case that ran to its end | Neither for the pass rate. Firth in what is said of cost: failed answers and large inputs, where cost is highest, are not measured |
   | The permutation test assigns samples within each task, and the bootstrap draws tasks. October's worked over authors, who each wrote every task | Neither: both tests treat the languages alike |

   - **Voids.** A void or crashed sample keeps its number and is replaced by the
     next unused one. Three voids and crashes in a cell, one task in one language,
     close it, and its task leaves the comparison in both languages. If more than
     two tasks are out, the comparison is incomplete and is not a result. As this
     rule can favour a language, the report gives voids, crashes and closed cells
     by language beside the result.
   - **Who rules.** Voids and crashes follow from the audit, the scan of the
     context and the log, and, for feedback that could not be delivered or a container
     that was lost, from the driver's kept record of it. The analysis derives them again
     from the kept files and refuses a list that differs. When a sample is ruled on, its visible
     results are known and its hidden ones are not. What these do not settle, an
     injected item that is not on the list, is ruled on by a fresh agent that gets
     that one item, without the language, the answer or its results. The ruling is
     committed with its reason.
   - **API errors.** If the round's answer is complete in the files when the error
     comes, the round counts as finished and goes on as usual. If not, the whole
     sample is a crash and is replaced, in the first round and in the second alike,
     whatever the visible results were. A rate limit or an overload is always an API
     error. Feedback on a failed or missing first answer that cannot be delivered is
     a crash in the second round too, but only if nothing kept shows a second round
     and the driver has tried twice, at least a minute apart, and kept both answers
     of the tool word for word. An author lost with its container is a crash of the
     round it was in, by a kept record of its start, of when the loss was seen and
     of the tool's answer. It counts as lost only if nothing kept shows that the
     author's round was over: in the first round no file of the author may be there,
     and in the second neither a second round in the log, nor an answer, solutions
     or results of one, nor a second hand-back or a written second answer in the
     transcript. A raw log that survives is read again and decides, not the driver.
     The rule is the same in both languages, and the report gives crashes by
     language and round.
   - **Feedback.** Every author whose first answer is missing or fails a visible case
     gets the feedback round, unless the sample is a crash. The report counts by
     language the failed first answers that have no second.
   - **Order.** When the last author has handed back, every void is ruled on and
     the list is committed. Then the hidden cases of all kept answers are scored
     once, in one pass. If a sample is found after that to be a void or a crash, its
     files decide: its hidden results are moved to a named file and reported, and its
     replacement is run and scored whatever they show.
     Two things bring a second pass, each over every kept answer of both languages. One is a hidden result that
     holds the message of the machine's memory limit ("7/8 of the memory that was free"). No result of that
     scoring is used or named. The other is a runner that proves wrong about what an author wrote. It is fixed
     in its own PR first. The report says how often a scoring or a run of a visible case was discarded, and why. The coordinating session
     approved these two exceptions on 24 December 2026, before any author of the trial had started.
     Which answers the first of them covers, the memory rule for the visible cases, the comparison of the executors and one more
     kind of item are in the section "Added on 25 December 2026", points A to D.
7. **A freeze for the trial.** One commit of `main` fixes the language, the
   library, the public documents, the prompts and the author type until the last
   answer is scored. It is chosen before the pool's Firth arm runs, and that arm's
   result cannot move it.
   - No Firth program for a scored task is written before it. A gap that one meets
     later becomes a todo and is fixed after the run.
   - A scored task that proves impossible to write in Firth stays in the set,
     without a Firth reference. Its Firth samples count as they fall, nothing is
     fixed before the run, and the report names the task. There is no new freeze,
     and the pool's Firth arm does not run again.
   - Nobody who has written or reviewed the guide, the library, the compiler or a
     diagnostic writes a specification, a hidden case or a Firth reference of a
     scored task, or rules on one, before the freeze. Nobody who has done one of
     those touches the guide, the library, the compiler or a diagnostic after it
     until the last answer is scored.
   - The report lists what changed in `src/`, `stdlib/` and the documents between
     the day the task list was written and the freeze, with the cause.
8. **The scored run goes ahead.** The primary subject's scored run has all tasks,
   3 samples for each language and the rule written down before the pool, whatever
   either arm of the pool shows, a Firth rate near zero included, and whatever it
   costs.
   - About ten separate sessions, each with only its driver and its authors.
   - The limit is 8 million output tokens for the subjects of the pool and the
     scored run together, voids and crashes counted. Today's estimate, which may be
     off by a factor of two, is 5.4 million for the primary subject with both
     pools, and 9.2 million with Haiku 4.5 if it writes as much.
   - The estimate is made again from the pool's measured figures before the scored
     run. If it is above the limit, the coordinating session may do one of two
     things, on token figures alone and before the run: raise the limit, or leave
     out the whole Haiku row. Without that row the todo's line on Haiku stays open
     and the report gives the reason.
   - Passing the limit during a run does not stop it.

## Added on 25 December 2026

Accepted on 25 December 2026 by the coordinating session (`https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K`), under the
delegation in `dec.real-software-direction`, after an independent review of 96e74f5 and of the corrections it asked for. The session knew the result of pool 1
in Python, and no Firth author of the trial had started.

It was written after the result of pool 1 in Python was known (13 of 24 passed) and before any Firth author of the trial had started. It holds
from the Firth arm of pool 1 on. Pool 1 in Python is not judged again because of it. Each point names the side it could favour.

A. **The second scoring after the machine's memory limit** (point 6, "Order"). In a part whose authors use one language it is over every kept
   answer of that part, whether or not the answer met the limit, and not over the answers of an earlier part. No result of the discarded scoring is
   used or named. The scored run holds both languages in one part, so nothing changes there. The second pass after a runner that proves wrong about
   what an author wrote stays over every kept answer of both languages, those of earlier parts included.
   What follows if that moves a pool across its line is not settled here (`todo.s7-real-software-tier`).
   *Side:* Firth, if either. Only Firth's tools say that they met this limit. A Python answer that failed because the machine was short of memory
   looks like one that met the trial's own limit, and gets no second run.
B. **The visible cases and the machine's memory.** An answer is run, and a scoring started, only with at least 4 GiB of memory free. A run in which a
   visible case met the machine's limit is discarded, and so is one whose kept output cannot show which limit it was. The answer is run up to three
   times, and then the session stops. The only ruling is to free memory and run the same answer again, up to three more times, and so on. It is never a
   void, a crash or a failure for this cause, and the author is told nothing meanwhile. Every discarded run is recorded and counted in the report.
   A program that meets the trial's own limit of 1 GiB has a result. One that was killed from outside stays under the rule for tools in the table of point 6.
   *Side:* Firth, the only one it can reach, unless a Python program prints that message itself.
C. **The comparison of the executors.** It starts when the scores are kept. It can be stopped and gone on with, is no second scoring pass, and
   changes no score. It covers the Firth answers that passed, on hidden cases with at most 8 KiB of standard input and file contents together.
   Arguments are not counted. A case is stopped after 120 seconds, compiling and all executors together, or at its limit of steps. That is the number that the case itself names, which
   can be up to 1,000,000,000, and 1,000,000 only for a case that names none. A case that is too large, was stopped or met a failure of the tools is not compared and has no cost, and the report
   counts those that were too large and the others. A case in which only the input that was left unread differs counts as passed and has no cost either. The 8 KiB stand in point 6. The other two
   numbers were in `eval/s7/programs/programs.py` from its first commit on `main` (`b83891c`, 23 December 2026) and in no record.
   *Side:* Firth in what is said of cost, since the dearest cases have none. Neither for the rate.
D. **The names of tasks.** Beside the searches of the pinned scripts, the driver looks at every line of the harness's for each name that a task has had, the
   sample's own task or any other. A line with one is an item. It is never a known item and always ruled on, so it can lead to a void.
   A name that is an ordinary word is not looked for, since the harness uses such words. That is one that the repository's own texts use, or one
   that was listed as such when the kit was made.
   *Side:* not known. The Python arm of pool 1 had no such search, and an author that was told something of its task may pass more often,
   so that a void takes help away from the arm that is searched. That speaks for Python. But a void is replaced, and the longer log of a second round,
   which only a failed first answer has, holds more lines in which a name can stand. That speaks for the language that is searched, or that fails more first
   answers. In the scored run both languages have the search.
E. **Three clarifications.** They change no rule and favour neither side.
   - *Point 3 and point 7.* If the Firth arm of pool 1 is a miss, pool 2 runs in Python, and then the Firth arm runs on pool 2 too, as the last pool used. The
     sentence in point 7 that the arm "does not run again" is about a scored task that cannot be written in Firth, and about nothing else. The freeze does not
     move in either case.
   - *Point 7, "the author type".* The authors start in a commit of their own (`c67f2b90203aab60a90f8705543c7cac77d13c6d`), which is not on `main`
     and is pinned apart from the freeze. Its file for the author type differs from `main`'s in three added lines, `model: claude-sonnet-5-5`, `effort: medium` and
     `omitClaudeMd: true`. It is the same commit for Firth as it was for Python.
   - *`dec.r8-kept-logs`, point 7.* What its part of 25 December does to the test of 24 December is said there.

## Added on 26 December 2026

Accepted on 26 December 2026 by the coordinating session (`https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K`), under the delegation in
`dec.real-software-direction`, on condition that the independent review of the commit that is merged passes. It was written after both arms of pool 1 had run, with their results known (13 of 24 passed in Python,
15 of 24 in Firth), and before any scored author had started. No result is a ground for either point, and F says which side it favours.

F. **The limit of point 8, and the Haiku row.** The limit is 27 million output tokens in place of 8, for the pools and the scored run together, and the whole Haiku row is left out. It is a figure to decide by before the run, and passing it
   still stops nothing. The token figures are in the pre-registration, 26 December: 6.62 million used, and 16.5 million estimated for Sonnet's scored run with replacements, up to 20.1 in 90 of 100 draws. That is about 225
   dollars at list prices.
   - **This changes point 8**, by a decision of the coordinating session under the delegation. Point 8 allows one of two things, to raise the limit or to leave out the Haiku row, on token figures alone. Here both are done, and the
     cost of the row and whether a goal needs it are grounds beside the tokens. Leaving Haiku out alone would not have been enough, since Sonnet's run passes the 8 million by itself.
   - Row R8 asks for "a fresh-context model", which Sonnet 5.5 is. Haiku 4.5 is the roadmap's secondary check. Its tokens in this trial were not measured. If it wrote as much as Sonnet it would double the cost of the run for a figure that no goal needs.
   - The line on Haiku in `todo.s7-real-software-tier` stays open, as point 8 says, and the result says nothing about a smaller model. The report of the scored run states beside its result that the smaller model was left out, that this
     was for its cost, and what the earlier runs of Haiku 4.5 showed in both languages.
   - The row cannot be brought back into this run once a scored author has started. A later trial with Haiku needs a pre-registration of its own.

   *Side:* **Firth, in what is reported.** In the earlier runs Haiku 4.5 mostly failed in Firth and not in Python (`docs/status.md`), and in October Haiku 5.5 in Firth was the cell that reached the cap (point 6). Leaving the row out spares Firth a probable bad
   figure. Sonnet's comparison is untouched. The coordinating session knew the results of both arms of the pool when it chose this, and an earlier draft still kept Haiku. The raised limit favours neither.
G. **A turn that ends at the limit of a response** is an author that runs out of output (point 6), whatever words the harness puts on it. It is a failed sample or a missing first answer, and never a crash. This changes nothing: both arms of
   pool 1 were judged so.
   *Side:* Python, as the table of point 6 says.

Rejected for F:
- *Raise the limit to 46 million and keep Haiku.* It would close the todo's line and show the figure that probably speaks against Firth, at twice the cost of the run.
- *Fewer samples, a lower effort or a smaller limit for each author.* Each is easier on tokens. The first lowers the power that the gap of 1/6 in point 3 needs. The others change the subject between the pool and the run,
  and would reach Firth's authors first.
- *Decide on Haiku after Sonnet's run.* By then Sonnet's results are known.

## Added on 26 December 2026: the scored run

Accepted on 26 December 2026 by the coordinating session (`https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K`), under the delegation in `dec.real-software-direction`, on condition that the independent review of the commit that is merged passes.
It was written after both arms of pool 1 had been scored (13 of 24 in Python, 15 of 24 in Firth) and the hidden cases of the scored set were final, and before any scored
author had started. The addition of the same day to the pre-registration has the figures.

H. **A repaired runner that moves a pool across its line** (left open by A of 25 December). A pool that stays cleared changes nothing. If one becomes a miss or not decided before the first scored
   author, the run does not start until a new record settles how the rule for a miss is carried out. After the first scored author the run goes on unchanged. The report says that the set was not shown
   to have headroom, and "Firth materially higher" is answered as if a language were at the ceiling. Every other answer of the table stays, "Incomplete, or the floor" included. This is stricter than
   the rule for a second miss, which keeps "Yes" if the scored Python rate leaves room. A second scoring never clears a pool that was missed.
   *Side:* Python.
   *Rejected:* to let the first count stand whatever the repaired runner says. It is easier and would keep an answer "Yes" that rests on headroom that was not there. *Also rejected:* a second pool
   after the run has begun. Results would be known by then.
I. **Three parts, and a stop at the first usage limit.** The parts are `r8-001` to `r8-040`, `r8-041` to `r8-080`, and the rest with the replacements. The planned samples of each part are 20 of each
   language. A session after a cut, and the replacements at the end, need not be equal. Each part has a session of its own. This changes "About ten separate sessions" in point 8, and the
   pre-registration's sentence on equal numbers under "The freeze". The order is one for all 120, made once before the first session. The next part always starts, which binds the coordinating session.
   The maintainer can stop the trial for its cost, but only before the driver's `DONE`. After that every result is reported. A run that does not reach its end, whatever the cause, is incomplete: no
   answer for S7 and no proposal for R8. Its kept answers are scored once and published as an incomplete run, and it is not taken up again after a hidden case has been run. Nobody looks at results
   before the last author is over, the coordinating session included. One thing cannot be hidden: the names of the archives show which samples got a second round, so whoever has the plan can count
   failed first answers by language. The cause "feedback not delivered" at the end of a session shows one too. Nothing may be decided on that, and the next part starts whatever they show. A session
   starts nobody else after the first crash by an error of the API, which a usage limit is. The stop after three losses in a row stays for every other cause. Authors at work finish. Such a crash stays
   a crash (point 6), is replaced, and counts towards the closing of a cell.
   *Side:* Firth, for both. Its authors are at work about fifteen times as long (29 minutes for 2), so a limit or a failing service cuts them off more often, and most losses that this prevents are
   Firth's. The rules are the same for both languages.
   *Rejected:* one session with a pause. The message that ends the pause leaves a note in the context of every later author. *Also rejected:* not to count these crashes towards the closing of a cell.
   That would change what a loss is, mostly for Firth, after the pool was known.
J. **The names that are not looked for** (D of 25 December). Six more names count as ordinary words, by the marks of a fresh agent who did not know which words were names. A word that the agent was
   unsure about is still looked for.
   *Side:* not known, as in D.
K. **The known fault of the frozen compiler.** After a word that changes the row, a local can be looked for in the wrong place. The program gives a wrong answer without a message, or a right program
   is refused with an error that is not the author's. A second form was found in a review of the repair (#381), so the fault may not be fully known. The freeze does not move. An answer that fails
   because of it has failed, as point 6 says of any defect of Firth. Such answers are looked for after the scores are kept, by running every kept Firth answer again with the freeze and the repair
   alone, and are only counted: those accepted and now refused, refused and now accepted, or with another output, status or files. What an author would have written without a false refusal cannot be
   known. "The repair" is the commit of #381 that is merged. The coordinating session has ruled on points of scored tasks and also approves that repair, which point 7 forbids to others. The repair
   does not reach this run. The fault was found by a reviewer of another pull request (#378) with random programs and an evaluator of its own, and not through a scored task.
   *Side:* Python.
   *Rejected:* to repair the tools before the run. It is easier to defend to a user of Firth, but the freeze was fixed so that nothing in the language moves once the tasks are known, and the pool ran
   on the tools with the fault.
L. **Two endings that the pinned scripts do not have.** The scripts stay at `fc06cc9`. They cannot score an incomplete run (I), and with a pool that became a miss after the first scored author (H)
   they would still print "Yes" below the ceiling. A script beside the driver's, `outcome.py`, written, tested and pinned before the first scored author, does what H and I say in these two cases and
   refuses in every other. The text decides if a line of a script differs from it. A run whose samples are all over can no longer be ended.
   *Side:* none. It can only withhold an answer.
   *Rejected:* to change the pinned scripts. That is one script fewer, but the seed comes from their commit and the driver was rehearsed with them. *Also rejected:* to do it by hand when it is needed.
   Results would be known by then.
M. **Three points that were left open, and the count of K.**
   1. *"Complete" has one meaning.* More than two tasks left out is incomplete for S7 and for R8 alike, and gives no proposal for R8. R8 counts only the samples that the analysis counts, and a withheld
      answer as failed. `outcome.py` prints the conditions of R8, and "met" is only the ground for a proposal.
      *Side:* against R8, and so against Firth. It is the stricter reading of a word that the registration left open.
      *Rejected:* to ask of R8 only `DONE` and the passes. A run too thin for S7 would then carry R8.
   2. *A void or crash found after `DONE`.* It is replaced, as registered, after a ruling committed on `main` that names the sample and the cause and was written without a look at how the sample did. The
      cause must be one that the registration already calls a void or a crash, and the kept files of the sample must show it. Before the ruling is written, the same look is taken at every kept sample
      of both languages, by a script or by somebody who is told no result. The coordinating session starts the replacement in a session of its own, with the same kit, freeze and driver. If the kit
      cannot be made byte for byte, or the model or its effort is no longer offered, the sample is lost and its cell closed. If the tools of the scoring are not the same byte for byte, every kept
      answer is scored again and that pass counts; nobody chooses. The reviewer of the results looks for such voids once, before publication, with the pinned scripts.
      *Side:* not known.
      *Rejected:* to leave the sample out without a replacement. That would thin a cell after its result is known.
   3. *A container lost with an item not ruled on.* If the author was over, the sample is void, in both languages, as when a log is gone before the test has read it. If not, it is a crash like every
      other lost container.
      *Side:* not known.
      *Rejected:* to rule from the name of the item alone.
   4. *The count of K* is done by a script that was written and tested before the run, with the merged commit of #381 as a pin of the second addition. If #381 is not
      merged by then, or does not apply to the freeze, the count is left out and the report says so. No decision hangs on it.
      *Side:* none.
      *Rejected:* to pin the head of #381 as it is. It is not reviewed to its end.

## Consequences

- The trial can end with a rate for R8 and no answer on S7. That is worth its
  cost only because R8 asks for the rate.
- A pool that clears the line makes headroom likely and not certain. At a true
  Python rate of 0.85 the first pool clears it in 14 runs of 100, the second in 12,
  and one of the two in 24. At 0.75 these are 58, 48 and 78. The figures treat the
  samples as independent, though three authors share each task, and tasks that
  differ in difficulty raise the odds at 0.85.
- `todo.s7-real-software-tier` says from now on that DeepSeek Flash is left out,
  as it asks when that subject cannot be reached, and its line on the protocol
  points to point 6. So does `AGENTS.md`.
- S7, R8 and the MVP row change only in their own PRs.

## Alternatives rejected

- **Stop after a second miss.** It saves the cost of a run that may not decide
  S7, and leaves R8 without the rate it asks for.
- **Change the tasks until Python misses enough.** Each further pool raises the
  odds of clearing the line by luck. The second pool does so too, from 14 to 24 of
  100 at a true rate of 0.85, and is kept so that one wrong guess at the difficulty
  does not decide the trial.
- **Decide on the scored run after the pool.** By then both languages' results are
  known, and any choice but the two of point 8 could be made on them.
- **A new freeze when a scored task cannot be written in Firth.** It would mend the
  language for a task of the trial.
- **The ceiling as the pool's only line.** A pool at 21 of 24 would pass and leave
  no room for a gap of 1/6.
- **Take the `sonnet` alias.** It is the easier way. The alias moved from 5.5 to
  5.6 on 22 December, so the subject would change with no decision.
- **October's protocol without change.** Its rules on crashes and on repeated
  writes would each take samples from the longer language only.
