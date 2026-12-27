# Trial of whole programs: pre-registration

Written before any author of this trial has started. It fixes what is run, what
counts and how the answer is read. After the first pool sample no sentence of it is changed.
It only gets dated additions at the end: one for each later part of the trial, with its pins (see "Later parts"),
and one for a point that must change before the first scored sample. Each names what was known by then.
Anything else that is learnt later is reported beside it.

This file and `dec.r8-trial-readings` were last changed on 24 December, after the kit of pool 1 was built and before any author had started. The
kit neither hashes nor quotes a sentence that was changed then.

The trial serves `todo.s7-real-software-tier` and the roadmap's rows R8 and S7. How
the criteria are read was settled in `dec.r8-trial-readings`, and what is kept of a transcript in
`dec.r8-kept-logs`. Where this file and those records differ, the records hold.

## What is pinned, and what cannot be read yet

| What | Pin |
| --- | --- |
| Pool 1: specifications, visible and hidden cases, Python references | sha256 of its manifest: `1dc5a1abcc3f6fd0d4ca180ca5a254916a8714bb44df495496d8f30a521e4d1f` |
| Pool 1: the order and numbers of its samples | sha256 of its plan: `96b329514558856f395fb7cdb38d9fab5f2397cb6177c26e335199dfb7a32378` |
| Scored set: twenty specifications with their visible cases, the reader's notes and the changes | sha256 of its manifest: `4f38b0765b1d5078dab2269b96daf1f844babc3ef529a82e36c8bfe4c6619485` |
| Runner, audit, context scan and analysis (`eval/s7/programs/`, `eval/s7/context_seen.py`, `eval/s7/audit_subagent.py`, `eval/s7/harder/author_tools.py`) | commit `c774a83880074948b6d7aa407d7da549d5c0d639` |
| Pool 1: the encrypted archive of the specifications and cases, on the branch `claude/r8-sets` | commit `67e4eab6e8c20aa6f26c9141a2b7a895f47fcf22` |
| Pool 1: the branch of the run, and its first commit. It holds the driver's script, the plan, the prompts and the list of known items | `claude/r8-run-pool-1-python`, commit `aa7729b88bc004f21cc2a3db4d1fa0ce530d29a6` |
| Pool 1: the commit in which the authors' session starts. It holds the agent definition, a settings file with one switch and `lean-toolchain` | commit `c67f2b90203aab60a90f8705543c7cac77d13c6d` |

The repository is public. So nothing that shows a task's content is
readable before the last sample is scored, its name included. The files are pushed in encrypted
archives (AES-256), each in a commit of its own whose message gives the sha256 of the plain
archive. **"Committed", here and in the record, means committed in that way until then.**
The hash fixes the content and the commits fix the order, but nobody without the key can
read them. The session that starts the authors has the key, so the branch with the hidden cases is pushed only after that session has
ended with its last line, `DONE`, and before the scoring session starts. Its commit is pinned above. The key, and with it every specification, case, answer, ruling and extract of a transcript, is
published with the results, so that everyone can check the pins. Until then the names of the archives show only which samples got a second
round or were lost. The one exception is private content in a kept text, under "What is kept of a transcript". A list of voids or a ruling is
committed before the step that depends on it.

**What is kept of a transcript.** "Transcripts" in R8 and in the todo is read here as the extracts and the output of the
checks. A raw log is never archived. Beside the author's work it holds
identifiers of the account it runs under, the instructions of connected servers and often an index of
private notes, and no script can be trusted to take all of that out. So every check (the audit, the context
scan, the log's record, the author's tools) runs on the raw log, in the session that ran the author. What is
archived is the full output of those checks (of the tools check only its summary, in the extract), which all read one copy of the log that the driver makes before it runs a round's answer, less the quoted text of an item that names another sample, and
an **extract** that `extract.py` makes from a list of what is kept:

- the message that starts the author and the one that sends feedback, the author's texts, each allowed tool call with its input, and the
  numbered lines of a read inside the author's own directory, if a file there or the author's answer has them. Of a call that is not allowed, only the tool's name and a digest of its input;
- whether the author was shown the harness's one sentence that names Python (see "Known injected items");
- the model, the effort, the version of the harness, the tokens and the stop reasons, in their order;
- for every line left out, its type and the names of its keys, with a count. The author's thinking is left out in this way;
- the SHA-256 and size of the raw log, and the SHA-256 of each checker.

No extract is made when six words in a row of the author's also stand anywhere else in the log, and not in the
prompt or the driver's messages. Only its own thinking and the harness's second copy of its calls are not searched. Each finished archive is then searched for anything that looks like an identifier, a key or a private path. A find of either kind
stops the push and never changes a score, and nothing is rewritten. The coordinating agent rules on it in the same session, while the
driver waits. A harmless value is archived with the reason. A message of the driver that was changed between its opening words and `reply "done".` is never
harmless. Found before the round's answer is run, it is the void for another text (see "Voids, crashes and failures"). Found later, the sample keeps its status and the report names it. A private one is withheld: the digests of the author's files and the reason are archived, and the
sample keeps its status. Its answer is not scored, by anyone. Every result is then given twice, with all such samples as passed and as failed. An answer
that is known to have failed a visible case counts as failed in both. A pool is cleared only if both agree. The verdict is given only if every way to count
these samples gives the same answer. If not, or if there are more than ten, it is "not decided". Because a paraphrase passes both searches, a fresh agent reads every kept free text once
before the key or anything else is published. If it finds private content, the key is not published. The plain files are, without
that text, with its digest and the reason. Then nobody outside can check that an archive has the SHA-256 of its commit. So every answer that was scored can be scored again from the archives alone,
but **the checks can be repeated only on logs that are not published**. `dec.r8-kept-logs` makes this change to `dec.r8-trial-readings`. The key of the probe of
23 December is not published. That run used a task of its own and is no part of the trial.

**Later parts.** The table pins pool 1 in Python alone. Each later part, which is the Firth arm of the pools, pool 2 if there is one,
and the scored run, gets a dated addition at the end of this file, committed before the first author of that part starts. It pins the commit of the
language and its tools, the plan, the prompts, the first commit of the branch of that run and the commit in which its authors start. The addition of pool 2 also pins the manifest of its specifications, visible and hidden cases and Python references, and the manifest of the changed scored specifications. The addition of the scored run
also pins the hidden cases, bounds, references and lengths of the scored set, the results of the pools, and the head of the branch that
holds the archives.

## The question

Is the pass rate of programs of ordinary size, written by a model that has only the public
documents, materially higher in Firth than in Python? R8 asks for the rate in Firth, whatever it
is. S7 asks for the comparison.

## Tasks

The scored set has twenty tasks, four in each of the five shapes that R6 names. Each has one
specification for both languages, three to five visible cases that the author sees, and hidden cases
written from the specification and never from a program. The hidden cases of the scored set are not written yet, and no reference in Firth
exists for it before the freeze. Several of these references are to be over 100 lines of
Firth, and at least one over 500, by `wc -l`. If none is over 500, R8 cannot be proposed from this run, and the report says so. The pool has eight other tasks of the same
shapes. None of them is a scored task or a close relative of one.

**How the scored specifications were made.** All of this was done before any subject model was given a task.

- Fresh agents wrote them, one for each shape. Another agent read each page alone and noted what could be
  taken in two ways, and a third settled the page on those notes.
- All 28 tasks were compared with well-known tools, with the tasks that models were given before, with the example tools
  and with each other. Two of the twenty were replaced because they were close relatives, one of a pool task and one of a
  published example tool, by tasks that fresh agents wrote and that went through the same steps. Of the final twenty, 15 are apart and 5 are close to a well-known tool. Of
  the pool's eight, 6 are apart and 2 are close to one. None is a clone, and no scored task is close to another
  scored task, a pool task, an earlier task or an example tool. A close task departs from its tool in stated rules, and its
  visible cases show each main departure. The table is published with the tasks.
- All printed outputs of examples and all visible cases were worked out by hand from the rules by an agent that had not written
  them, with the results hidden. Short results stated inside sentences were checked too, but some
  were seen first. This corrected one wrong total in a printed example, on the page and in its visible case, one
  sentence that described its example wrongly, and one summary that was wider than the rules it summed up.

The tasks are chosen so that Python fails some of the time. They are not a sample of ordinary work,
and the rates say nothing about how often either language fails in it.

## Subjects and samples

| Subject | Exact id | Effort | Pool 1 | Scored |
| --- | --- | --- | --- | --- |
| Sonnet 5.5, primary (confirmed on 10 October) | `claude-sonnet-5-5` | `medium` | 24 in Python, later 24 in Firth | 60 in each language |
| Haiku 4.5, secondary | `claude-haiku-4-5-20251001` | none recorded: this model has no effort setting | none | 60 in each language |

Each task has three authors for each language, and each author writes one program. The id stands in the
agent definition, the only place that takes an exact one. In a probe on 23 December both ids answered. The id and the
effort in each author's log are checked, and a sample with another one is a void. DeepSeek Flash is left out, because it needs new credentials.

## What an author sees and does

An author is a fresh sub-agent of the type `s7-harder-author`. Its tools are Read, Write and the
hand-back, and nothing else, so it cannot run or check a program. It reads one prompt file and writes
one answer file.

- **Both prompts** hold the task first, the same bytes in both languages, with its visible cases. They
  state the limits, the one feedback round, and that hidden cases compare every byte.
- **The Firth prompt** also holds `docs/getting-started.md`, `docs/firth-agent-guide.md`,
  `examples/programs/README.md` and the files of the standard library, all at one commit. It is about
  150,000 characters and takes two reads.
- **The Python prompt** also says how the program is started: Python 3.13, `-I`, the
  standard library only. It is about 15,000 characters.
- **The working directory** holds the agent definition, a settings file with one switch (see "The advisor"), the prompts and one line that names the Lean
  toolchain. `AGENTS.md` and `CLAUDE.md` are not there. Its path is `/home/user/firth`, so an author in
  either language can see that word.

**Labels.** Samples are `r8-001`, `r8-002` and so on. An author is started as "author r8-001", so a
notice about another one gives away neither task nor language.

**Known injected items.** What the harness puts before an author beyond the prompt. A sample with only
these counts as it is. The first eleven were seen in the probe and ruled neutral between the languages.

| Item, as the context scan names it | What it says |
| --- | --- |
| `system-reminder` | how to hand back the report |
| `attachment:environment`, `attachment:model`, `attachment:date` | directory and system, the model's name, the day. The first may hold a sentence that names Python, see under this table |
| `attachment:session_context` | nothing: it is empty |
| `attachment:credential_org` | two account identifiers |
| `attachment:remote_session_change` | the lines a session puts under a commit |
| `attachment:prompt_snapshot` | the system prompt and the three tools |
| `attachment:mcp_instructions_delta` | instructions of connected servers whose tools the author does not have. The servers can differ from day to day. Their names can say something about the account, so a count is archived, and whether the text named a language. In the probe four servers were connected, and the text named neither Firth nor Python. A server of the account's notes, seen in other sessions, names this repository. A run is started in the way of the probe, without it. What is searched for a language is under this table |
| `event:data-flow-records` | a record of the harness's own: which tool was called, with nothing for the author. A record with any other content refuses the run |
| `attachment:read_truncation_notice` | that a file was longer than one read. It follows a long prompt, so only Firth authors get it |
| `output-limit`, `interrupted` | "Output token limit hit. Resume directly", with its two further sentences, after a turn that was cut at the output limit, and "[Request interrupted by user]" after a broken turn. Each counts only word for word. Both were known items in October. The first reached 7 of 8 kept Sonnet authors in Firth then and none in Python |
| `attachment:total_tokens_reminder`, `attachment:hook_non_blocking_error`, `handback-enforce`, `nudge` | fixed reminders seen in earlier runs |

**An item that names a language is never a known item.** Everything that the harness puts into the context is searched for "Firth" and "Python", also what stands beside a message of the
driver or in a reminder within a tool's result. If the first author
of a session that did not crash is shown one, the session stops before a second author starts, and the source is taken out of the session. Besides the path of the working directory itself,
two texts are excepted, each whole and in one kind of item alone. There is no third.

| Text | Where | Why it is excepted | Side it could favour |
| --- | --- | --- | --- |
| "Run any Python that reads them with `-I`." | `attachment:environment` | The harness shows it to every agent in the same words, as general advice on downloaded files, and it cannot be taken out of a session. It names Python and not Firth. For each author it is recorded whether it was shown, and the report says so if one language's authors got it and the other's did not. If the words differ on the day, the session stops | Python, if either |
| the path of the author's own prompt | `attachment:read_truncation_notice` | Only Firth authors get this notice, and the path holds the word "firth". It tells them nothing that the driver's first message did not | neither |

Any other item is ruled on: a fresh agent gets that one item, without the language, the answer or its
results, and says whether the sample is kept. Identifiers and the task's name are replaced in what it gets. The reason is committed. One ruling covers the items that the sample had by then.
A second ruling is given only for an item that came later, and takes the place of the first. An item goes by its kind here, so a second, different item of
the same kind is covered by the first ruling. That is a limit. **An item voids the sample if it says anything about a task, a case, an answer, another author or either language. The same item gets the same ruling in every sample of both languages.** An item that names another
sample voids the sample without a ruling.

**Known by its kind.** An item on the list is known by its kind and not by its text. Three are compared by digest with what the first author of the plan's session was shown:
the system prompt, the list of tools with their descriptions, and the item that names the model. Another one is ruled on. A new container may bring a newer
harness, and then the later samples there need a ruling. The driver notes when the version of the harness or the system prompt differs from the first author's,
and the report gives both by language. A summary of an author's own conversation is always ruled on, since a model writes it.

**The advisor.** The harness can offer an agent an advisor, a stronger model that it may ask. It is switched off for the authors of both languages by the
one setting in the authors' commit, `CLAUDE_CODE_DISABLE_ADVISOR_TOOL=1`. The first step of a session checks the setting, and the log of its first author must show no
advisor, or the driver stops. An author that was offered one later and did not ask it stays in, and the report counts these by language. One that asked is a void. The
harness switches the advisor off by default on 5 January 2027, so the condition is the same before and after that day. The probe of 23 December and the runs of October
were not checked for an advisor. From them come the first estimate of tokens, the reasons given for some departures, the list of known items and the choice of four authors
at a time. No pass rule rests on a rate measured in them.

## Rounds and scoring

1. The author writes `answer-1.md` with one fenced block, the whole program.
2. The driver checks, builds and runs it on the visible cases. If the answer is missing, the checker
   refused it or a visible case failed, the author gets one feedback round. For Firth it holds the
   text of `firth check`, unedited. For both languages it holds each visible case with what came and what was
   wanted, if the program could be run. It is cut at 20,000 characters.
3. An author whose visible cases all pass is told nothing. Nobody answers an author's
   question or remark.
4. When the last author has handed back, every void and crash is ruled on and the list is committed.
   Only then are the hidden cases run, and every kept answer is scored once, in one pass. Two things alone bring a second pass, over every kept
   answer: the memory rule, and a runner that proves wrong (both under "Voids, crashes and failures"). If a sample is found after that to be a void or a
   crash, its files decide: its hidden results are moved to a named file and reported, and its replacement is run and scored whatever they show.

A program passes when every visible and every hidden case passes: standard output, standard error, exit
status and files, byte for byte. "Within two rounds" is the verdict on an author's last program. A
second round without a program leaves the first answer standing.

Every run has 60 seconds, 1 GiB of data for each process, 256 processes, 16 MiB for each file it
writes, and 64 MiB and 900 files in all, in a sandbox without a network. That is the same in both
languages. Firth has no limit on steps.

**The answer file.** The last successful write of an answer is compared with the kept copy, and the
number of writes is recorded.

## Voids, crashes and failures

- **Void:** a call that the audit flags, an item that names another sample, another model id, another effort than planned, a tool list
  other than the three, a log without a list of the author's tools, whatever its result (a sample that is already a crash stays one), a turn that another model or a tool of the server's took part in, another text sent to the author than the planned one, in either round, or a ruling
  against the sample, in either language. An author that got another text is stopped if it still works, and no answer to that text is run. After another model, effort or tool list the run also stops until
  the cause is fixed. The effort is set before any answer. If the harness lowered it in long or loaded turns, that would reach Firth's
  longer runs more often, and the report shows it by language.
- **Crash:** an API or infrastructure error that ended a round without a complete answer in the
  files, a raw log with a cut line, feedback on a missing or failed first answer that could not be delivered in two tries at least a
  minute apart (a message that the tool accepted and that the log never shows was not delivered), a container that was lost with an author still at work, or an author that the machine killed. An author counts as killed only if its log shows no end of the
  turn and has not grown for 60 minutes, whoever rules. Two looks at the log and the reason are kept. If the answer is complete
  in the files, the round counts and goes on as usual. An author that ended its own turn is never a crash. No check can read a log with a cut line. The driver looks for one in a copy of the log before it runs the
  round's answer, and again in a new copy at least a minute later. If both show it, the answer is not run, so no result can play a part.
- **A failed sample, which is kept:** an author that stops, or runs out of output or context, without a
  complete program. After the first round it gets the feedback round.
- A void or crash keeps its number and is replaced by the next unused number. In the scored run the
  third in one task and language closes that cell, and the task leaves the comparison in both
  languages. With more than two tasks out, the comparison is incomplete and is no result. In a pool no
  cell closes.
- **Tools.** A sandbox that fails before the program starts is started again, three times in all, and
  then scoring stops. When a tool of Firth fails, a known good program is run. If that fails too, scoring
  stops until the environment is repaired. If it runs, the author's program is tried once more, and a second
  failure counts against it. A program killed from outside falls under the same rule. A defect of Firth that
  a program meets stays its failure and becomes a todo.
- **Memory.** Scoring starts only with at least 4 GiB of memory free. A program in Firth may take 1 GiB, or 7/8 of the free memory if that is less. If any
  hidden result holds the message of that second limit ("7/8 of the memory that was free"), no result of that scoring is used or named, and every kept answer of both
  languages is scored again on a machine with memory free. The commit of the language for any run in Firth is one that has this limit (`645a7b7` or later).
  In such a run the rule covers the visible cases too. At least 4 GiB must be free before an answer is run, and a result with that message is never sent to an
  author. The answer is run again with memory free. The report says how often a scoring or a run of a visible case was discarded, and why. This rule is fixed now, before any result.
- If the runner itself proves wrong about what an author wrote, it is fixed in its own PR and every kept
  answer of both languages is scored again. The report counts that as a discarded scoring too.
- After three voids and crashes one after the other the session stops until the coordinating agent has ruled on the cause. That can be a usage limit or a fault of our own.
- There is no stop on results.

The analysis derives every status again from the kept files and refuses a list that differs.

## The pools

"Passed" here means within two rounds, over all samples of a pool. A pool is run once. A broken run is resumed in its plan, never begun again. A new container is started
only if the old one cannot be reached.

- **"Not decided" counts as a miss.** With withheld answers a pool can be cleared in one count and missed in the other. It is
  then not cleared, and all that follows a miss follows.
- **Pool 1 in Python** runs first, 24 samples. With **18 or fewer** passed, the scored
  specifications stay as they are.
- With 19 or more they are made harder once, before any hidden case is written for them. Each task
  then has all four of these: rules that change each other's result, an order of errors that needs the
  whole input, faults that combine with a stated outcome, and state carried across files, sections or passes. Each also gets
  at least two more pairs of rules that meet in one run and two more stated pairs of faults. It does not
  get longer for its own sake, and no rule is chosen because Python failed it.
- The changed specifications are hashed. Then **pool 2**, six new tasks of the changed kind with 18 samples in
  Python, checks them: 13 or fewer passed clears it.
- **The Firth arm** runs on the last pool used, at the freeze commit. 22 or more of 24, or 17 or
  more of 18, counts as a miss too. There is one change of difficulty and one second pool in all,
  whichever language causes it.
- **After a second miss the trial goes on** with the set as it is. The report then says that the set was not
  shown to have headroom, is not expected to show Firth materially higher, and cannot if the scored
  Python rate is above 0.833.
- A pool's result is never evidence for S7 or R8, and the languages are not compared on it.

At a true Python rate of 0.85 pool 1 is cleared in 14 of 100 runs, and at 0.75 in 58 of
100. So a cleared pool makes headroom likely, not certain.

## The freeze

One commit of `main`, chosen before the pool's Firth arm runs, fixes `src/`, `stdlib/`, the three
documents and the prompts until the last answer is scored. No Firth program for a scored task is
written before it. A gap that one meets later becomes a todo and is fixed after the run. A
task that cannot be written in Firth stays in the set, and the report names it. The report also lists what
changed in the language, the library and the documents since the task list was written on 23 December.

**The sessions of the scored run.** Every session holds both languages, in equal number and in random order.

## The comparison

For each subject apart, on the pass rate **within two rounds**: the mean over tasks of the rate in
Firth less that in Python. "Materially higher" needs all three:

- a difference of at least 1/6;
- p below 0.05 in the exact two-sided permutation test that assigns the samples of each task to the two
  languages;
- a 95% bootstrap interval over tasks (10,000 draws, seed 0) without 0.

The first answer is reported in the same table and the same sentence and decides nothing. A language
at 11 of 12 or more is at the ceiling. Both at 1 of 12 or less is the floor and no result.

| Primary subject, within two rounds | Answer to "is Firth worth reaching for over Python for code that a host runs unread" |
| --- | --- |
| Firth materially higher, neither language at the ceiling | Yes, for programs of this kind |
| Firth materially higher, a language at the ceiling | Higher on this set. S7 stays open until a further set |
| Python materially higher | No |
| No material difference shown | Not shown. That is not parity |
| Incomplete, or the floor | No answer from this run |

With these samples the rule finds a difference in about 71 of 100 runs when the true rates are 0.90 and
0.70, and in about 42 when they are 0.90 and 0.75. That is a simulation of 4,000 runs for each pair. It gives every task a difficulty of its own, normal on the logit scale, with a standard
deviation of 1 that both languages share and 0.5 for each language alone.

R8 may be proposed when the run is complete, its rate and transcripts are published, and at least one
Firth sample of the primary subject passed in each of the five shapes, one of them on a task over 500
lines. The row then states the rate, however low.

**A reading nobody listed.** After scoring, each failed hidden case is traced to the sentence that it turns
on. If an answer follows another reading, a reviewer who did not write the task says whether the
sentence admits it. The main result keeps every task. A second result leaves out, in both languages, the
tasks where the sentence does or where an expected result is plainly wrong.

## Departures from October's protocol

The todo asks for the protocol of October "applied as written". `dec.r8-trial-readings` changes that
line for these points and no others, and gives the reasons.

| Departure | Side it could favour |
| --- | --- |
| Only the last successful write of an answer is compared | Firth |
| An author that stops without a complete answer has failed, and is no crash | Python |
| A complete answer counts without a hand-back | not known, perhaps Firth |
| An unlisted injected item is ruled on and does not void by itself | Firth |
| `AGENTS.md` is not in the authors' directory | Python, slightly |
| The verdict comes from `firth run`, with no step limit | Firth |
| 60 seconds in both languages, for 300 in Firth and 30 in Python, and new limits on memory, processes and output | Python for the time, not known for the others |
| A tool that fails twice beside a known good program counts against the program | Python |
| One author writes one program and not the whole set | Firth, perhaps Python |
| Visible cases count too, and a second round without a program leaves the first answer | neither |
| The task comes first, with cases shown. Firth's prompt has the library, and feedback is cut | Firth through the library, perhaps Python through the cut |
| Voids close one task in one language, not a whole language | the language that loses more samples |
| Voids are ruled on before any hidden case is run | the language that fails more first answers, if either |
| Four authors work at a time. In the probe two worked at a time and neither log named the other | not known |
| A caught error needs a witness | Python |
| Cost is measured on passing answers and small inputs only | neither for the rate, Firth in what is said of cost |
| The permutation test works within each task | neither |

## What is reported

`eval/s7/programs/analyse.py` prints, from the kept files alone:

- passes on the first answer and within two rounds by language and task, with difference, p and interval;
- voids, crashes and closed cells by language and cause, and every ruling;
- versions of the harness, system prompts and offered advisors by language;
- failed cases by cause, and whether a failure was silent (exit status 0 with wrong output) or loud;
- time, lengths, tokens, and how many authors read their whole prompt;
- three sensitivity results, which never replace the headline: without the tasks of "A reading nobody
  listed", with a wrong error text forgiven, and without the hidden cases marked for 64-bit bounds, bytes
  that are not UTF-8 or text mode.

Written beside it: how often a scoring or a run of a visible case was discarded and why, and whether a reference is over 500 lines.

Two readers who work apart add, with their agreement: which refusals of Firth caught a real
error, each with an input of the task on which the refused program would have gone wrong; and for each
failed Python answer the rule of Firth that would have refused the mistake, or "none".

## Limits

The trial covers self-contained programs over bytes and integers, written once, by one family of
models that cannot run their own programs, against Python without a type checker. It shows
nothing about libraries, maintenance or larger systems. The specifications were written by models
related to the subjects. A program that passes has passed its cases, and that is not a proof.

**Who knows the tasks.** The coordinating agent, which also approves changes to the guide, the library and the
compiler, has read the plan of the trial and so knows the names of the scored tasks as first planned, with their
shapes and planned lengths. The names of a task can suggest what it does. So the coordinating agent may not propose or
ask for a change to a public document, the library, the compiler or a diagnostic because of a scored task. The same holds for
the agent that prepared the runs, which knows the same names, and for everyone who wrote, read or checked an outline or a
specification. Nothing but their word enforces this. The report lists what changed between the task list and the freeze, with
the cause, so that a reader can look for a breach.

**What cannot be checked from outside.** Raw logs are not published, so a reader has the output of the checks and the
extracts, and cannot run the checks again. A reader can check each call and its order, that the last write is the answer that was
scored, both messages that the driver sent, the tokens and every result. A reader has to take on trust what the harness put into an author's
context, that no other author's id was in its log, the list of its tools, and which lines of the prompt it read. The searches
for private content do not see a paraphrase, base64 or another encoding, a name, a telephone number, an address without a dot in its host or an account's name in
the address of a site, and the agent that reads the kept texts can miss something too.

## Cost

The limit is 8 million output tokens for the subjects of the pools and the scored run together, voids and
crashes counted. The estimate is made again from the pool's figures before the scored run. Above
the limit the coordinator may raise it or leave out the whole Haiku row, on token figures alone and
before that run. Passing it during a run does not stop the run.

## Additions

### 24 December 2026: a field of the harness's log that names the repository

**What was found.** At 23:24 UTC the session of pool 1 in Python stopped after its first author, `r8-001`, as this file asks: "a language is named:
user". The one line that matched is the last of its log, the result of the hand-back. The harness keeps a field `serverClassifierContext` beside that
result, with the state of the working directory. The name of the repository's remote, `George-RD/firth`, stands in it three times, and the path of the
working directory three times. The search for a language reads every field of the harness's lines but `cwd` and `gitBranch`, so it read this one. The
probe did not show this. The field will probably stand in every author's log, in both languages.

**What was known by then.** One author had ended. Its first answer had passed every visible case, and the coordinating session, the agents that
prepared or reviewed this text and the driver knew that. The evidence from other sessions was gathered after that. No second author had started, no
hidden case had been run, and the branch with the hidden cases had not been pushed.

**The evidence that no author is shown the field.** It is indirect. No request to the model was inspected.

- In `r8-001` the field stands only after the last thing that the author wrote, so it cannot have reached that answer. The author wrote nothing after
  it.
- For the others the evidence is from logs of sub-agents in the coordinating session. In 343 turns the only new text was a tool's result of under 60
  characters, with the field beside it, which is at least 583 characters long. Beyond the tokens of the model's own turn the input grew by 6 to 50,
  with a median of 15, the result and its wrapper included. Two more such turns, in which the input did not grow, are left out. In the 68 of these
  turns without any thinking, where the count is cleanest, it grew by 6 to 40. The field alone would need well over 100. In 34 of the 343 the harness
  had the version of the trial, 2.1.358: 6 to 40.
- All of these are results of Bash, which an author does not have. For the result of a hand-back there are only three turns, on version 2.1.354. The
  result has 228 characters, and the input grew by 79 in each, counted in the same way. In 38 turns after a `Write` with the field, with results of
  142 to 209 characters, it grew by 55 to 88.
- A fresh agent was given the item and this evidence, and neither the language nor the result. It ruled that the field is no item that an author was
  shown, and that a sample with it is kept, with a second round or without. It also ruled that such a sample is void if the field were shown, since
  the name of the repository falls under none of the exceptions above.

**What changes.** Under "Known injected items" this file says that the source is taken out of the session. That is not done here. Three smaller things
differ too. The agent that ruled got this evidence beside the item. Its ruling is used for every sample that passes the test, without a new agent. And
the names of the archives now also show which samples were ruled on. The field is left in the logs, because the evidence says that it is not in the
context. There is still no third text that an author may be shown. `dec.r8-kept-logs`, point 7, says the same from today.

**The ruling, the same for every sample of both languages, whatever its result.** As soon as a sample is over, the test below reads the driver's last
copy of its log. It is never put off for one sample and not for another.

- If it says `ONLY-KNOWN`, the sample is kept in this respect: every match for "Firth" or "Python" that the pinned search finds and that is not
  excepted above is the name `George-RD/firth` or the path of the working directory, in one of the six known places of the field, beside the result of
  a call, and the sample has no other item to rule on. The test's line is archived with the ruling. It says after which calls the field stood.
- If it says `OTHER`, what it prints is ruled on like any other item, by a fresh agent. Another name, place, kind of line or branch is a match of that
  kind. In the field itself the test also looks for the name of the sample's task and the label of another sample. The label of another sample voids
  the sample without a ruling, as above. What else the field holds the test does not judge. Of an item of another kind it prints
  only the name, and the agent gets its text from the driver's `item`. A long text is cut, and the test says so.
- `BROKE OFF` means that the test failed on this log. The sample goes to a fresh agent too, with the harness's lines that can still be read and
  without the name of the task.
- `NO ITEM` needs no ruling, and `NOT OVER` means that the test is run again later.
- If the log is gone before the test has read it, the sample is void, because nobody can say that nothing else stood there.
- No sample is ruled on before it is over, since a ruling after the first round would also cover the same kind of item in the second.
- Every other rule of this file stays as it is: the first author of a new session still stops it, and every other void and crash comes first.

**If this proves wrong.** If anything shows that an author's context held the field, every ruling given for it falls. Each sample in which an author's
turn followed the field is then void, in both languages, before or after the scoring, and is replaced. These would be mostly samples with a second
round, whose first answer had failed. That favours the language that fails more first answers, if either, and the report says so. The report gives
this evidence and its limits in any case, and how many samples were kept in this way, by language.

**Until the next pin.** The scripts of pool 1 stay as they are pinned. Before the next part of the trial is pinned the search is to be narrowed, so
that these places with these values are not searched and all else still is (`todo.r8-extract-gaps`, point 6). The addition of that part names the new
commit of the scripts.

**Why this is not a rule bent to a result.** It does change what follows a find, after one result was known. What stands against the suspicion is
this. The field comes from the harness and not from the answer, so it says nothing about how a sample did. The choice is not between samples: as far
as is known, the hand-back brings the field into every log, in both languages, so the ruling cannot pick one. It was given by an agent that did not
know the result. The test was fixed and published before the second author started, and leaves nothing to judge in a sample that it passes.
`test_programs.py` runs its text, as it stands below, on planted logs. A reader has to take on trust the evidence above and the test's output, since
raw logs are not published.

The test. SHA-256 of the text between the fences: `8231e353d403b2a99bad463bef24944489ab094ca8a01b93704d2085209beced`.

```python
import re, sys
sys.path.insert(0, "/root/r8/kit")
import drive as d
KIND, FIELD = "a language is named: user", "/serverClassifierContext/context/"
KNOWN = {(FIELD + p, str(d.CWD)) for p in ("git_state/cwd", "git_state/root", "live_cwd")} | {
    (FIELD + "git_state/visibility/" + p + "/remote", "George-RD/firth") for p in ("origin", "remotes[]", "visibility_cache[]")}
trial = d.of_the_trial("programs")
def walk(x, at=""):
    if isinstance(x, dict):
        for k, v in x.items():
            yield f"{at}/{k} (the name)", str(k)
            yield from walk(v, f"{at}/{k}")
    elif isinstance(x, list):
        for v in x:
            yield from walk(v, at + "[]")
    else:
        yield at, str(x)
def judge(sample):
    if d.phase(sample) != "over":
        return print(f"{sample}: NOT OVER, ask again when it is")
    items = list(d.unknown(sample))
    if not items:
        return print(f"{sample}: NO ITEM")
    n = 2 if (d.SAMPLES / sample / "results-2.json").is_file() else 1
    if not d.copied(sample, n).is_file():
        return print(f"{sample}: NO LOG in this container")
    evs, prompt, good, bad, calls = d.events(d.copied(sample, n)), str(d.PROMPTS / f"{sample}.md"), [], [], {}
    # In the field itself also the name of the sample's task and the label of any other sample.
    others = rf"{re.escape(d.row(sample)['task'])}|r8-(?!{sample[3:]}\b)\d"
    for i, e in enumerate(evs, 1):
        last = None
        for b in (e.get("message") or {}).get("content") or []:
            if isinstance(b, dict) and b.get("type") == "tool_use":
                calls[b.get("id")] = b.get("name")
            if isinstance(b, dict) and b.get("type") == "tool_result":
                last = calls.get(b.get("tool_use_id"))
        line = {k: v for k, v in trial.of_the_harness(e).items() if k != "gitBranch"}
        told = [x for x in walk({k: v for k, v in e.items() if k == FIELD.split("/")[1]}) if re.search(others, trial.plain(x[1]), re.I)]
        if not told and not trial.names_a_language(line, prompt):
            continue
        found = [(p, t) for p, t in walk({k: v for k, v in line.items() if k != "cwd"}) if re.search("firth|python", trial.plain(t), re.I)]
        # The field counts as known only beside the result of a call.
        if e.get("type") == "user" and last and found and set(found) <= KNOWN and not told:
            good.append(f"{i} ({last})")
        else:
            bad.append((i, [x for x in found if x not in KNOWN] + told or found))
    if items == [KIND] and good and not bad:
        return print(f"{sample}: ONLY-KNOWN, round {n}, line {', '.join(good)} of {len(evs)}")
    print(f"{sample}: OTHER. Known lines: {', '.join(good) or 'none'} of {len(evs)}. {len(items)} items, {len(bad)} other lines")
    for item in items:
        d.clean(sample, "by name", item)
    for i, found in bad:
        for p, t in found or [("", "a match that no single field shows")]:
            d.clean(sample, f"on line {i}" + (f", of {len(t)} characters, cut" if len(t) > 5800 else ""), f"{p}\n{t}")
for sample in sys.argv[1:]:
    try:
        judge(sample)
    except Exception as x:
        print(f"{sample}: BROKE OFF ({type(x).__name__})")
```

### 25 December 2026: the Firth arm of pool 1

This is the addition that "Later parts" asks for. It is committed before the first Firth author of the trial starts.

| What | Pin |
| --- | --- |
| Specifications, cases and references: those of pool 1, unchanged | sha256 of the manifest: `1dc5a1abcc3f6fd0d4ca180ca5a254916a8714bb44df495496d8f30a521e4d1f` |
| The order, languages and numbers of the 24 samples | sha256 of the plan: `40aceddf363ab37f944affcec4f4b0d166696256cd5757ba3081abeec04b686b` |
| The prompts | sha256 of their list, as `sha256sum *` prints it in the kit's `prompts/`: `b4e9506dba0943c1357629e5b9042e4b29833bc2cd05c9c0dcf18c748e25914a` |
| The freeze: the language, its tools, its library and the documents of the Firth prompt | commit `9c65acb1bd9c080405fff2c20180a71e2af96195` |
| Runner, audit, context scan and analysis | commit `9c65acb1bd9c080405fff2c20180a71e2af96195` |
| The encrypted archive of the set, pushed after the driver's `DONE` to `claude/r8-set-pool-1-firth` | commit `5c4b150a2174f6ac9f5c6fa44d21a9e41cf83abd` |
| The branch of the run and its first commit, with the driver's script, the plan, the prompts and the known items | `claude/r8-run-pool-1-firth`, commit `875b0e89103c0924598c16141f53ad5d30eb8904` |
| The commit in which the authors start, the same as for Python | commit `c67f2b90203aab60a90f8705543c7cac77d13c6d` |

The language and the scripts are pinned at the same commit, which has the merged scripts of #372. The order comes from the seed 2623909041, the decimal value of the
first eight hexadecimal digits of that commit (`9c65acb1`). The rule was chosen with the freeze commit known, and before
the order was made from it. A reader has to take the second on trust.

There are three Firth authors for each of the eight tasks, on Sonnet 5.5 with effort `medium`, four at a time after the first. The numbers begin
again at `r8-001`, so a sample is named with its part. The archives have a new key. The hidden cases of this pool lie on a public branch already, but only in the
encrypted archive of the Python part, and the driver of this part is not given the key to that one.

**The result of pool 1 in Python.** 13 of 24 samples passed within two rounds, and 12 on the first answer. The limit is 18, so the pool stands and the
scored specifications stay as they are. This is no evidence for S7 or R8, and the two arms of the pool are not compared. The part ran on the scripts
of commit `c774a83880074948b6d7aa407d7da549d5c0d639`. It is not judged again because of the changes below. The rule on a runner that proves wrong about what an author wrote
stays as it is.

**What was known by then.** The freeze is chosen, and the changes to the scripts below were made, after that result was known and before any Firth author
of the trial had started. The coordinating session also knows how the 14 failed cases failed: in 11 only the error text or the exit status was wrong, and
in 3 the output. No change to the scripts alters how an answer is compared with a case, the limits of a run, the number of rounds, or the number at which a pool is cleared.

**What changed in the language since that result.** The Python part was scored at 01:01 UTC on 25 December. These commits of `main` touched
`src/`, `stdlib/` or the three documents of the Firth prompt between then and the freeze. Times are UTC.

| Commit | What it does | Cause, and when that was first on `main` |
| --- | --- | --- |
| `dba9edc` (#363) | `firth run` starts the VM by a script that the shell of macOS runs too | `todo.firth-command`. The hang on macOS: `f2c24a7`, 25 December 00:45, before the result |
| `d6850c6` (#364) | a proved type checker for the kernel, not yet used by `firth` | `todo.kernel-checked-elaboration`: `763006d`, 16 December |
| `e593261` (#365) | `io.write-file` to `/dev/stdout` works on macOS | `todo.real-host-limits`. This fault: `1157798`, 25 December 00:31, before the result |
| `71ec492` (#361) | a quotation held in a local can be used more than once. **Programs that were refused are accepted, and the guide and `examples/programs/README.md` say so** | `todo.callback-below-report`: `36ca66c`, 23 December. `todo.returned-quotation-reuse`: `c772280`, 22 December, with the wider cases in `118f8e1`, 24 December. The work began on 24 December and its pull request was opened at 00:07 on the 25th. A good part of it was written after the result |
| `adb51b7` (#366) | a memory limit on macOS, and `firth-vm --memory`. **`docs/getting-started.md` changes** | `todo.run-memory-limit-elsewhere`: `b82df89`, 24 December. The option was not in it before the result. `dec.run-memory-limit` had left it for later |
| `6fca6e5` (#367) | the compiler refuses a word that the kernel does not type. **One kind of word is refused that was accepted, and some are accepted that were refused** | `todo.kernel-checked-elaboration`, as above. Also `todo.linear-meet-unsolved`, **which came after the result**: `d6850c6`, 04:15. The work on #364 had found it |
| `224248c` (#368) | `firth run --memory`, and the memory limit for a word on a stack on macOS, and what `firth` says and returns when the VM does not start. **`docs/getting-started.md` changes** | `todo.run-memory-limit-elsewhere`, as above. The option came into it **after the result**, with `adb51b7`. Also two items of `todo.firth-command`, **which came after the result**: `e593261`, 05:02 |
| `04be13f` (#369) | the starting stack is typed by the kernel's rules before a run | `todo.kernel-checked-elaboration`, as above |
| `a208699` (#370) | the whole test of the `firth` command runs on macOS too. What the command does is the same. **`docs/getting-started.md` changes**, in "Reproduce the checks" alone | `todo.firth-command`, its item on macOS: `b96fc7f`, 22 December. Also a test of the memory limit that rejected a planted defect partly by chance. That test **came after the result**, with `adb51b7` |
| `9c65acb` (#374) | the search that `71ec492` brought, for how to run the quotations held in locals, has a limit, and each check in it takes less time and memory. **Some very large words are refused that `71ec492` had accepted**, as measured with 8 held quotations and 1,100 more values on the stack, or 28 and 400 (`dec.quotation-in-locals`, point 5 and its tables). **Messages of `firth check` change** | `todo.returned-quotation-reuse`. Its criterion that asks for a limit on the search **came after the result**, with `71ec492`, 08:46. The change also repairs three faults in the reports of `71ec492` |

`stdlib/` did not change. The coordinating session approved these changes, and knew the result and how the cases failed. It says that none was made because of
a task of the pool or a failed case. That rests on its word alone. The side that the changes could favour is Firth. One effect goes the other way: a word that is
refused since #367 counts against it. The limit of #374 does not, compared with the state at that result. It stops only the search that #361 brought, which begins when the checker has refused
a word as it did before (`dec.quotation-in-locals`, points 1, 2 and 5). So a word that is refused at the limit was refused then too, and #374 takes back a small part of what #361 gave. At the
limit the report says that the search stopped and that the word should be split, unless it finds a mistake of another kind. No document of the prompt names the limit.

**What changes in the scripts.** `dec.r8-kept-logs` has the points about the pinned scripts, under 25 December 2026. The section
of that day in `dec.r8-trial-readings` has the driver's wider search for the names of tasks (D), the rules on memory (A and B) and the comparison of the executors (C).

- *The harness's field.* The field `serverClassifierContext`, the subject of the addition of 24 December, has six known places. The path of the
  working directory stands in `context.git_state.cwd`, `context.git_state.root` and `context.live_cwd`. `George-RD/firth` stands in `remote` under
  `origin`, `remotes[]` and `visibility_cache[]` of `context.git_state.visibility`. If they hold exactly these values and the field stands beside the
  result of the author's own call, they are no find, and the sample needs no ruling for them. In every other place, with every other value, or beside
  anything else, the word is found as before and is never a known item. So the published test is not run in this part, and the first author does not
  stop the session because of these places. The evidence of 24 December, its limits and what follows if it proves wrong hold here too.
- *Another sample's label.* If it stands in that field, or on the line of the known note below, the sample is void. It needs no ruling, as for any item that
  names another sample.
- *The name of the sample's task.* In the same two places it is an item, which is never a known one and is ruled on. The driver's script adds a wider
  search: any line of the harness's that holds a task's coined name, the sample's own or another's, becomes such an item too. A name that is an ordinary
  word is not looked for there, since the harness uses such words (`dec.r8-trial-readings`, 25 December, D).
- *Where the field stood.* `log.json` keeps the numbers of the log's lines that have the field (`field.lines`), and of those after which the author
  began another turn (`field.followed`). The raw log is not archived. Should the field prove to be shown to authors, these numbers say which samples are void.
- *The six-word search.* The rows of a read that the extract keeps count as the author's words now, without their numbers. Of a block of the author's
  thinking, only the thinking, its signature and its data are not searched. The harness's fixed reply to a `Write` ("File created successfully at:" and
  the rest of its sentence) is left out, if it is the whole result of the author's own call and names the path that the call wrote. With another path or any
  addition it is searched.
- *Items compared by digest.* The name of another system prompt, list of tools or model item has the first twelve hex digits of its digest, so a ruling
  covers that one alone and not a second one of its kind.
- *A cut log in the second round.* `cut-log.json` is refused also when the extract shows both messages of the driver, because the log of that round was
  read then.
- *The end of a long output.* Of an output of more than 20,000 bytes a results file keeps the last 500 bytes (`last`) beside the first 20,000, its length and its
  digest. A tool says at the end why it stopped. Without this, a program that wrote much to standard error and then met a memory limit hid
  whether that was the trial's limit, which is a result, or the machine's, which is none. The whole output is compared before it is cut, and an author's
  feedback shows the first 20,000 bytes alone, as before.

**One more known item: `background-note`.** It is the only addition to the list under "Known injected items". The harness gives it to an author that starts
after a turn of the session around it was answered or interrupted. It says that this happened "in a way not shown here", that it is no
instruction, and that the author's task is the prompt that follows. A fresh agent ruled in the Python part that it is neutral. It is known only if all of this holds:

- its whole text and its whole item are the recorded ones, with one such turn, and only its two ids, its time and the id of its reminder may differ, each in its form;
- every other field of its line is one of a fixed list and has the form that is written down for it. A branch that names a language does not have it;
- it stands once in the log.

Anything else of that kind, a second note included, is an item to rule on. The exact text and the forms are `NOTE` and `NOTE_LINE` in
`eval/s7/context_seen.py`. The coordinator sends the driver's session no message while authors start, since such messages caused the note.

**Memory** (`dec.r8-trial-readings`, 25 December, A and B). The rule under "Voids, crashes and failures" applies to the visible cases from here on, as it says there: at least 4 GiB are free before an answer is run,
and a run that met the machine's limit is discarded and repeated. It does not say how often. From here on the driver runs an answer up to three times and then stops, and its author is told nothing.
The only ruling then is to free memory and run the same answer again, up to three more times, and so on. It is never a void, a crash or a failure for this cause.
Every discarded run is recorded, and the report counts them. This can reach only Firth. A program that meets the trial's own limit of 1 GiB has a result, as before.

For the hidden cases that rule says that "every kept answer of both languages" is scored again. That record changes the wording: in a part with one language it is every kept answer
of that part, here every kept Firth answer, whether or not it met the limit. The Python answers were scored in their own part. A runner that proves wrong still brings a second scoring of both languages, pool 1 in Python included. Only Firth's own tools write the message that the rule looks for, so no Python result has it, unless a program
printed those words itself. A Python program has the limit of 1 GiB alone. If the machine is short of memory before that, Python gives the same `MemoryError` as at that limit, and it counts as a
failure. The scripts do not tell the two apart. A program killed from outside falls under the rule for tools. The scoring asked for 4 GiB free when it
started, but the runs of the visible cases in Python did not. The report gives the failed cases by cause, `memory` among them.

**The executors** (`dec.r8-trial-readings`, 25 December, C). The scores come first. When they are kept, `firth test` runs each Firth answer that passed on the hidden cases with at most 8 KiB of
standard input and file contents together, to see whether the VM and the reference interpreter agree and what the program costs in kernel steps. Arguments are not counted in the 8 KiB. A case is stopped at
120 seconds, compiling and all executors together, or at the number of steps that the case itself names, and at 1,000,000 if it names none. The hidden cases of this pool name their own, most of them the largest number that there is, so it is mostly the time that stops one. Such a
case, or one that met a failure of the tools, is not compared and has no cost. So the cost comes from the cheaper cases, which favours Firth in what is said of cost. The report counts the cases that were too large
and those not compared. The driver's script, and not the pinned scripts, keeps the verdict on each case as soon as it is there, so the step can be stopped and goes on where it was. It is no second scoring and changes no score.
Before 25 December this file named the cost on small inputs and that record the 8 KiB. The other two limits stood only in the pinned scripts, from `b83891c`, 23 December. All of it is written down before any Firth result.

**What clears the pool.** With 21 or fewer of 24 passed, this arm clears the pool. That is the rule under "The pools", unchanged: "22 or more of 24, or 17 or more of 18, counts as a miss too. There is one change of
difficulty and one second pool in all, whichever language causes it." "Not decided" counts as a miss.

After a miss the scored specifications are made harder once, in the four ways written there. That comes "before any hidden case is written for them", and none has been written
yet. Then "**pool 2**, six new tasks of the changed kind with 18 samples in Python, checks them: 13 or fewer passed clears it", and after that the Firth arm runs on pool 2 too, as "the last pool used", where
17 or more of 18 is a miss (`dec.r8-trial-readings`, 25 December, E). The freeze does not move, whatever this arm shows.

**What happened in the Python part.** 24 samples were kept and one was lost. The report states all of this too.

- *One void.* `r8-016` was void by the audit, after its second round: one `Read` had an input that is not allowed. `r8-025` took its place.
  There was no crash.
- *Rulings.* All 24 kept samples were ruled on. `r8-001` had the field alone. The other 23 had the field and the note, which was called
  `attachment:queued_command` then. Two of the kept samples had a second round, `r8-013` and `r8-023`.
- *The first stop,* at 23:24 UTC on 24 December, after `r8-001`, was for the field. The addition of that day is about it.
- *The second stop,* at 00:40 UTC on 25 December, was for the note. Messages of the coordinating session to the driver had caused it. A fresh agent ruled that a
  sample with it is kept, for the exact text only. A script then gave the same ruling to the other samples whose note was that text word for word,
  without a new agent for each.
- *The third stop,* at 00:48 UTC, was at `r8-012`. The six-word search had found words of the path of the author's own answer file, in the harness's reply to
  its `Write`. The coordinating session ruled the value harmless, and it was archived with the reason. A script was kept for the same case in later samples. The notes do not
  say how often it was used, and the report will. The author saw nothing of this, and no status depended on it.
- *Scoring* ran once, from 00:59 to 01:01 UTC. No step failed, and no scoring was discarded.
- *Names of tasks.* The scoring session printed some small files of the run's archive, so names of tasks of the pool stand in its own output. No
  author ran there.

**Who knows the tasks.** "Limits" names only the scored tasks as first planned. A reader should take the coordinating session to know the names of the scored tasks, of the two
that were replaced, and of the pool's tasks. What is asked of it there for a scored task holds in the same way for a task of the pool: no change to a public document, the library, the compiler or a diagnostic because
of one. Nothing but its word enforces this.

**What this part changes, and the side it could favour.** All of it was fixed after the Python result and before the first Firth author. It reaches only this part and later ones. The
numbers that clear a pool and the comparison of an answer with a case are as they were.

| Change | Softer or stricter | Side it could favour |
| --- | --- | --- |
| The freeze is chosen after the Python result, with the changes to the language and the guide listed above | | Firth |
| Six places of the harness's field need no ruling, and do not stop the session after its first author | softer | neither, as far as is known: no Python sample was lost through the field |
| `background-note` is a known item | softer | neither, as far as is known: no Python sample was lost through the note |
| The harness's reply to a `Write` is not searched for private words | softer | neither: a find changes no status by itself |
| The kept rows of a read are searched for private words | stricter | neither, for the same reason |
| Another sample's label in the field or on the note's line voids, and the name of the sample's task in the field is ruled on | as before, now by the pinned scripts | neither |
| The name of the sample's task on the rest of the note's line, and a coined name of any task on any line of the harness's, is ruled on (`dec.r8-trial-readings`, 25 December, D) | stricter | not known. For Python: its logs had no such search, and a void takes away an author that was told something. For Firth: a void is replaced, and the longer log of a second round, after a failed first answer, has more lines to find a name in |
| An item compared by digest is ruled on by its digest | stricter | not known: it can lead to one more void, and a void is replaced |
| `cut-log.json` is refused when the extract shows both messages | stricter | Python, if either: there is one way less to a replacement |
| The end of a long output is kept, so the machine's memory limit can be seen there and the run repeated | softer | Firth. Only its VM names that limit |
| An answer that met the machine's limit is run again until it has a result (the same, B) | the plan gave no number | Firth, the only one it can reach |
| A scoring that met that limit is repeated for every kept answer of this part, all of them Firth's, and not for Python's (the same, A) | narrower | Firth, if either |
| The order and the limits of the comparison of the executors (the same, C) | newly written down | Firth in what is said of cost, neither for the rate |

**Who ruled.** Two fresh agents, who were not given the language or the result, ruled in the Python part that a sample with the field, and one with the note, is kept. The second ruled on the exact
text of the note alone. The forms for the other fields of its line are the scripts' choice. So is it that the first author no longer stops the session for the
field, which the addition of 24 December had kept. The coordinating session itself, and no fresh agent, ruled on the reply to the `Write`. It also approved the changes to
the scripts, and an independent reviewer then approved the scripts.

### 26 December 2026: the limit on tokens, a turn that runs out of output, and two repairs, before the scored run

This addition is about points that must be settled before the first scored sample. The addition that pins the scored run comes later. No scored author has started.

**What was known by then.** Both arms of pool 1 had run and were scored. In Firth 15 of 24 samples passed within two rounds and 8 on the first answer. The line is 21, so the pool stands, the scored
specifications stay as they are and there is no pool 2. The coordinating session and the agent that prepared this text knew that when the text was finished. The agent
took the tokens from the archives up to `end-1`, which hold no hidden result, and had made the estimate before it was told the score. The result is no evidence for S7 or R8, and it is
no ground for anything below. The number of tokens is not independent of it, since a failed first answer brings a second round. No rule on what passes, on the comparison or on the number of samples changes.

**The limit.** "Cost" says that the estimate is made again from the pool's figures before the scored run, and that above the limit "the coordinator may raise it or leave out the whole Haiku
row, on token figures alone and before that run". The measured output tokens of the authors, voids counted:

| Pool 1 | Authors | All | Median | Mean | Least | Most | Mean of the lightest and of the heaviest task |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Firth | 25 | 6,197,392 | 233,705 | 247,896 | 59,625 | 755,778 | 74,255 and 544,261 |
| Python | 25 | 418,990 | 14,703 | 16,760 | 4,149 | 40,254 | 4,382 and 34,652 |

So 6.62 of the 8 million are used. The scored specifications are about as long as the pool's (a median of 9,200 bytes for 9,000), and the length of a page does not tell the tokens, so the
estimate takes the pool's authors as they are, voids included:

| 60 samples in each language, with replacements | Firth | Python | Together | Together in 90 of 100 draws |
| --- | --- | --- | --- | --- |
| Sonnet 5.5 | 15.5 million | 1.05 million | 16.5 million | 13.3 to 20.1 million |

All figures of the table count 62.5 authors for the 60 samples of a language. In each arm of the pool one author of 25 was void and was replaced, so 24 samples took 25 authors, a factor of 25/24.
The last column draws twenty tasks from the pool's eight, and three authors for each, 20,000 times (seed 0), times the same factor. Eight tasks are few, so the true range is wider. If every scored task were as heavy as the heaviest of
the pool, the run would take about 36 million. The tokens of Haiku 4.5 in this trial were not measured. If it wrote as much as Sonnet, its row would take 16.5 million more.

**The limit is 27 million output tokens in place of 8, and the whole Haiku row is left out.** It is a figure to decide by before the run, and it stops nothing during it. The 27 million are the 6.6 used and the 20.1 of the upper end above.
At the list prices that the harness showed for the driver's session of the Firth arm (66 dollars for 4.82 million output tokens of the authors, what they read included), 16.5 million are about 225 dollars. Those 4.82 million are the first
19 authors, up to the stop at `r8-019`. The first estimate for the primary run, 3.8 million, was too low by a factor of about four. Most of an author's output is thinking: 4.17 of those 4.82 million.

**This changes point 8 of `dec.r8-trial-readings`,** and "Cost" above, by a decision of the coordinating session under the delegation in `dec.real-software-direction`. They allow one of two things, to raise the limit or to leave out the Haiku row, on token figures alone. Here
both are done, and what the row would cost and whether a goal needs it are grounds beside the tokens. Leaving Haiku out alone would not have been enough: with the 6.6 million used, Sonnet's run passes the 8 million by itself. Point 8 also says that this run goes ahead
"whatever it costs".

- *Why Haiku is left out.* Row R8 asks for "a fresh-context model", which Sonnet 5.5 is. Haiku 4.5 is the roadmap's secondary check of how learnable the language is for a small model. If it wrote as much as Sonnet, it
  would double the cost of the run for a figure that no goal needs.
- *Side:* **Firth, in what is reported.** In the earlier runs Haiku 4.5 mostly failed in Firth and not in Python (`docs/status.md`: 0 to 17 of 20 tasks for each sample in Firth after feedback, in runs 4 to 11, and 20 of 20 in Python in run 4), and in October Haiku in Firth was the only cell
  that reached the cap on lost samples (`dec.r8-trial-readings`, point 6). Leaving the row out spares Firth a probable bad figure. Sonnet's comparison is untouched. The coordinating session knew the results of both arms of
  the pool when it chose this, and an earlier draft of this addition still kept Haiku and raised the limit further.
- *What that costs.* The line on Haiku in `todo.s7-real-software-tier` stays open, and the result says nothing about a smaller model. **The report of the scored run states beside its result that the smaller model was left out, that this was for its cost, and what the
  earlier runs of Haiku 4.5 showed in both languages.** The tables above that list Haiku 4.5 with 60 samples in each language show the plan as it was.
- *It cannot come back into this run* once a scored author has started, whatever Sonnet's result is and however few tokens it used. A later trial with Haiku needs a pre-registration of its own.
- *What is not changed to save tokens:* the number of samples, the effort and the limit of a response. Fewer samples would lower the power of the comparison. The others would make another subject of Sonnet than the
  pool's, and would reach Firth's authors, who write about fifteen times as much, before Python's.

As before, passing the limit during a run does not stop it. No author is stopped for it, no sample is left out and no cell is closed, in either language. The report gives the tokens by language beside this estimate.
*Side of the raised limit:* neither. No sample of Sonnet's depends on it.

**A turn that runs out of output.** In the Firth arm two first turns (`r8-004` and `r8-011`) ended without an answer. The harness's notice called it an "API error" that "exceeded the 128000 output
token maximum". Each author had filled four responses of 128,000 tokens, one after the other, and the harness then gave up. The error's own field in the log is `max_output_tokens`.

This was settled before pool 1: "A failed sample, which is kept: an author that stops, or runs out of output or context, without a complete program. After the first round it gets the feedback
round." It is not "an API or infrastructure error", although the notice uses those words. `programs.py` has decided by that field since the first pin, and both samples were treated so. The rule stays, for both
languages and both rounds:

- a first turn that ends so without a complete program is a missing first answer. The author gets the feedback round;
- a second turn that ends so without a complete program leaves the first answer standing;
- if the answer was complete in the file before the turn ended, it counts;
- a response that is cut and that the harness lets the author go on from is no event at all (the known item `output-limit`).

*Side:* Python. In pool 1 a response met this limit in the first turn of 18 of the 25 Firth authors and in none of the 25 Python authors, and 16 of the 18 went on and handed in an answer. `dec.r8-trial-readings`,
point 6, names this side already. The other rule, to replace such a sample, would give a new try to the authors that did worst, nearly all of them in one language. The report
gives by language how many authors met the limit, how many turns ended at it, and their results.

**Two repairs, from the next pin of the scripts on.** In the Firth arm `r8-019` read a part of its own first answer in its second round. The audit does not allow that read, so the sample is void, as `r8-016` was
in the Python arm. The search for private words stopped the driver as well. It took the rows of that read, which the author itself had written, for words of the harness, 193 runs of six words. The coordinating
session ruled them harmless, and they were archived with the reason. A script that the ruling named, `own.py`, checked it on the raw log, and was used once.

- *`extract.py`.* A row of such a read is not searched any more if it is, whole and with its number, a line of what the author last wrote to that file. A row that differs, has another number, or
  stands beside other text is searched as before, and so is the rest of the log. The rows are not kept in the extract, which has the `Write` already. **The read is still not allowed and
  still voids the sample.** `dec.r8-kept-logs` has this under 26 December.
- *The driver's script.* When a second round stopped before its results were written, and its checks already said void, the driver took the sample for one that was over. Its second round was then never
  archived. Now such a round is still to be done, and `round` archives it after the ruling. `r8-019` was mended by `own.py`, which took away the audit's output of the stopped round so that `round`
  made it again.

*Side:* neither, as far as is known. Neither changes a status or a result. The void for reading one's own answer reaches Firth's authors sooner, because their answers are longer, and mostly
in a second round, which only a failed first answer has. Its replacement is a new try, so in a pool or a cell it favours the language that has it more often. There was one in each arm. The rule stays as it
was in both pools, and the report gives these voids by language.

**Why the scripts may change here.** Each later part has pins of its own ("Later parts"), and `todo.r8-extract-gaps` says that a change "goes in before the next pin or after the last sample". The language, the library
and the documents of the prompt stay at the freeze, `9c65acb`. Only the scripts get a new commit, which the addition that pins the scored run names. Against `9c65acb`, this change touches under `eval/s7` only `extract.py`, its tests and
this file. The runner, the audit, the context scan and the analysis are the same bytes, so an answer is judged as before. The statuses of both arms, derived again from the archived files with the new scripts, are the
same for all 50 samples: 24 kept and one void by the audit in each. The change to `extract.py` itself cannot be shown on the pools' logs, since raw logs are not kept. It is shown on planted
ones in `test_programs.py`. Neither arm is judged again. The coordinating session approved the limit, the reading and the change to the scripts, and `todo.r8-own-answer-read` has the criteria of the last.

**Still open.** What follows if a runner that proves wrong is repaired and the second scoring moves a pool across its line is not settled here. That comes in a dated addition of its own, before the first scored
sample (`dec.r8-trial-readings`, 25 December, A, and `todo.s7-real-software-tier`).

### 26 December 2026: the scored run

This is the addition that "Later parts" asks for, and it settles the point that the addition of 26 December left open. It is committed before the first scored author starts. Task numbers `t01` to
`t20` stand for the tasks here, four to a shape. The table of numbers and names is in the encrypted archives.

| What | Pin |
| --- | --- |
| Specifications, both kinds of cases, bounds, references in both languages, and the arbiters' files (1,101 files) | sha256 of the manifest: `eacb2b69741d4c4a19e58fd3b60798fe0c5883078222b77b1e07e16a9cf7911e` |
| The specifications in it, unchanged | sha256 of their manifest, as in the first table of this file: `4f38b0765b1d5078dab2269b96daf1f844babc3ef529a82e36c8bfe4c6619485` |
| The archives of the set, in the order in which they were written | `claude/r8-set-scored`, commit `20091837d31b16e1fc4993922da6c07fe0972d94` |
| The freeze: the language, its tools, its library and the documents of the Firth prompt | commit `9c65acb1bd9c080405fff2c20180a71e2af96195` |
| Runner, audit, context scan and analysis | commit `fc06cc91559a89bc9de7a1f8ae9844e4d709eda0` |
| The driver's script and its steps, which are not in this repository | sha256 `144d134402f904d9f1f64994b94eefe1131d9f634c774ed8a5a0cb371481ec69` and `51b8da7301c6cc22961149003ed2a1ad01fd06cb016c2eb837ff1a2d1390c79c` |
| The script for rules 9 and 10, which is not in this repository either | sha256 `8b1e855d5f40ca307c3d5e4af560ddfda0376d9264bce7a359b54a59e8513509` |
| The script for the count of rule 7, which is not in this repository either and not in the kit | sha256 `b78a962723553698666f304d59fd8ceb2ff1c18062656d71287b348be23f0915` |
| The commit in which the authors start, the same as in both pools | commit `c67f2b90203aab60a90f8705543c7cac77d13c6d` |

**Seven pins come after this text is merged,** since the order and the kit are made only then: the plan, the prompts, the SHA-256 of the steps for the scoring session (`scoring-prompt.template.md`,
which is not in this repository either), the first commit of `claude/r8-run-scored-sonnet`, the commit of `claude/r8-set-scored-sonnet`, which is the archive for the scoring session and is pushed
after the driver's last `DONE`, the count of each language in each part, and the commit of the repair (rule 7) or the word that it is not merged. A second addition of this date or later gives them,
and changes nothing else. It is merged before the first scored author starts, and its reviewer draws the plan again from the seed and compares it. If the kit has to be made again because of an error,
it gets the same seed and so the same order, and an addition says that and why.

**The run.** Twenty tasks, two languages, three samples each: 120 samples of Sonnet 5.5 at effort `medium`, four at a time after the first author of each session. The order is made of three rounds.
Each round has every task once in each language and is shuffled for itself. The seed is 4228304017, the decimal value of the first eight hexadecimal digits of the commit of the scripts (`fc06cc91`).
That is the rule of the Firth pool. The order is made once, for all 120, after this text is merged and before the first session. It is not drawn again. A replacement takes the next number after 120,
for the same task and language.

**What was known by then.** Both arms of pool 1 had been scored before any hidden case of the scored set was written. Within two rounds 13 of 24 passed in Python (the line is 18) and 15 of 24 in Firth
(the line is 21), 12 and 8 on the first answer. Each arm lost one sample, both void by the audit. So the pool is cleared, the specifications stay as they are, and there is no pool 2. The two arms are
not compared, and neither is evidence for S7 or R8.

#### The scored set

The archives show the order. `set-1` has the hidden cases as they were first written. `set-2` has them as they are used, with the arbiters' rulings. `set-3` has the bounds, the references, the mutants
and the random inputs.

| Task | Python lines | Firth lines | Visible cases | Hidden cases |
| --- | --- | --- | --- | --- |
| t01 | 362 | 492 | 5 | 45 |
| t02 | 229 | 401 | 4 | 45 |
| t03 | 319 | 513 | 5 | 45 |
| t04 | 243 | 469 | 5 | 45 |
| t05 | 507 | 869 | 5 | 45 |
| t06 | 497 | 812 | 5 | 45 |
| t07 | 327 | 468 | 5 | 38 |
| t08 | 740 | 1,126 | 5 | 45 |
| t09 | 241 | 501 | 4 | 45 |
| t10 | 350 | 754 | 5 | 45 |
| t11 | 217 | 493 | 4 | 45 |
| t12 | 292 | 556 | 4 | 45 |
| t13 | 528 | 873 | 5 | 45 |
| t14 | 387 | 781 | 5 | 45 |
| t15 | 463 | 948 | 5 | 45 |
| t16 | 851 | 1,746 | 3 | 45 |
| t17 | 237 | 586 | 4 | 45 |
| t18 | 325 | 624 | 4 | 45 |
| t19 | 273 | 609 | 4 | 45 |
| t20 | 307 | 682 | 5 | 45 |

There are 893 hidden and 91 visible cases. Lines are those that `wc -l` counts in the reference, blank lines and comments too. Every reference is over 100 lines in both languages. In Firth fifteen are
over 500: all but t01, t02, t04, t07 and t11. All twenty tasks could be written in Firth with the frozen tools.

**Who made it.** For each shape one agent wrote the hidden cases, one the Python references and one the Firth references. One agent wrote all bounds. None saw what another had written. They saw the
page and the visible cases, and the Firth agents also the frozen documents and library. Their written briefs do not give the pool's results and tell them not to open the repository. That shows what
they were given, and not that they did not know the results. An arbiter for each shape then saw everything and changed nothing itself: it ruled from the page and sent requests.

A search for lines and names of cases that two roles share found 211 pairs after the work. All are between the two authors of references of one shape, and all in their own trial inputs. In 210 pairs
of large inputs for t16 only ten short generated lines are the same. In one pair for t15 both had built the same obvious heaviest input. The coordinating session read them and saw no sign that one
role had seen the other's work.

**What the arbiters found.** Both references pass every visible and every hidden case. No program and no expected result was found wrong. One case, of t13, had an input just over a size that the page
allows. The bounds refused it, and it was replaced.

| | Round 1 | Round 2 | Round 3 |
| --- | --- | --- | --- |
| Requests to the hidden cases | 153 | 18 | 0 |
| Requests to the bounds | 2 (t12, t18) | 0 | 0 |
| Requests to either reference | 0 | 0 | 0 |

- The requests were for rules that no case tested, and for wrong marks. Marks say which rule a case tests, and which cases the sensitivity results leave out. They decide no pass.
- The corrections were made by **fresh agents in the directory of the role that wrote the file**, since the writers' sessions had ended. They saw that role's own files and the request. The requests
  came from an arbiter who had seen both references. So the cases that were added are not as independent of the programs as the first ones, though their results were worked out from the page.
- Of the 882 cases of `set-1`, 578 are used as they were. The other 304 were replaced or got another input, and there are 11 more cases now. No case has the input of an earlier one and another result.
- All 1,136 planted wrong cases are refused by the bounds, and no hidden case is. On 1,000 random inputs, 50 for each task, the two references leave the same. A program that always prints the same
  fails on every task.
- Of the mutants that were kept, the hidden cases catch 297 of 301 in Python and 48 of 48 in Firth. Of the four misses one is in t11 and three are in t15. The coordinating session accepted those of
  t15, where a run reports one error and the 45 cases were used up.
- So the holes were looked for with 301 kept mutants in Python and 48 in Firth, and the slips that the arbiters tried were mostly slips of the Python program. The added cases may therefore catch a
  Python author's mistakes more often. If that favours a language, it is Firth. The rules that the cases test are the page's and hold for both languages.

**What the cases do not test.** A task has at most 45 hidden cases, so that the scored tasks are as hard as the pool's. A hole was closed by replacing the most redundant case or by making one test
more. What is left untested is listed for each task, 229 lines for the twenty: 2, 4, 7 and 18 for t01 to t04, 26, 17, 10 and 27 for t05 to t08, 7, 10, 8 and 8 for t09 to t12, 4, 8, 22 and 12 for t13
to t16, and 6, 11, 10 and 12 for t17 to t20. For t09 to t12 the arbiter tried 114 more likely slips that pass the visible cases. The hidden cases catch 74 (29 of 41, 18 of 28, 9 of 19, 18 of 26). A
script also made small changes to the Python programs, and of those that pass the visible cases the hidden ones catch 617 of 712 (158 of 186, 132 of 152, 111 of 132, 216 of 242). Some of the rest
change nothing that can be seen. The other shapes have no such count. So **"passes" means "passes the visible and hidden cases" and not "is right"**, and the report says so beside the result.

- *t08.* One error of its page has no hidden case. A visible case tests it, and a pass needs the visible cases too.
- *t16, a point open to two readings.* Two sentences of the page meet, and both readings are possible. The page stays. No case turns on it, so an answer under either reading can pass. The report
  states the point after the run.
- *t16, time.* The Firth reference takes under 1 second on every hidden case. On inputs that its author built to be slow it took over 6 seconds, up to 12.7 seconds of processor time on a loaded
  machine. The limit is 60 in both languages. The longest hidden case takes the Firth references 1.8 seconds and the Python ones under 1.

#### Rules that this addition settles

**1. A repaired runner that moves a pool across its line.** If the runner proves wrong about what an author wrote, every kept answer of both languages is scored again, those of the pools too. That was
the rule already. What follows now depends only on the new count:

- *The pool stays cleared* (18 or fewer in Python and 21 or fewer in Firth): nothing changes. Both counts are reported.
- *A pool becomes a miss, or not decided, before the first scored author:* the run does not start. The coordinating session settles in a new record how the rule for a miss is carried out. Leaving the
  miss without consequence is not open to it.
- *The same after the first scored author:* the run goes on to its end with the set as it is. No task is changed, no sample is left out, and no second pool is run. The report says that the set was not
  shown to have headroom. "Firth materially higher" is then answered as if a language were at the ceiling: "Higher on this set. S7 stays open until a further set". "Python materially higher" and "No
  material difference shown" keep their answers, and the lost headroom is not offered as a reason for either. Every other answer of the table stays, "Incomplete, or the floor" included.
- *Never the other way.* A second scoring cannot clear a pool that had been missed, or take back one of these consequences.

This is stricter than what this file says for a second miss. There "Firth materially higher" keeps its answer if the scored Python rate leaves room for it. Here it does not, whatever that rate is.

*Side:* Python. The rule can take the answer "Yes" from Firth and can give it nothing. The coordinating session knew both pool results when it chose it.

**2. The run has three parts.** Under "The freeze" this file says: "Every session holds both languages, in equal number and in random order." Point 8 of `dec.r8-trial-readings` says: "About ten
separate sessions, each with only its driver and its authors." The first is changed for the cases named here, and the number in the second. The parts are now fixed: `r8-001` to `r8-040`, `r8-041` to
`r8-080`, and `r8-081` to the end, replacements included. Each is one round of the order, with every task once in each language. The planned samples of each part are 20 of each language, and the
script that makes the plan refuses another count. A session after a cut, and the replacements at the end of the last part, need not be equal. This changes the sentence under "The freeze". There are
three sessions, or a few more, in place of about ten. Each part has a session of its own, or more than one if a session is cut short.

- *Why.* A usage limit is a crash. A Firth author works for 29 minutes on average and a Python author for 2, so a cut finds a Firth author at work far more often. The third loss closes the cell of a
  task. The Firth pool wrote 6.2 million output tokens in a little over three and a half hours, and no author was cut off. Drawn from the pool's figures, one part takes 5.5 million on average and at
  most 6.5 in 90 of 100 draws. The size of the limit itself is not known.
- *How.* The driver's script starts no sample of another part, and refuses one that the driver starts by itself. When all authors of the part are over, what needs a ruling is ruled on, the session
  ends, and nobody is at work. A new session goes on from the archives. The script refuses to begin one unless the session before it has ended in this way, or a message says that it was lost. A
  session starts when the usage window is fresh, and nothing large runs beside it. So no message has to reach a driver while authors are still to start.
- *Nothing is decided between the parts.* The next part always starts, and the coordinating session is bound to that. The maintainer can stop the trial for its cost, but only before the driver's
  `DONE`. After that every result is reported.
- *A run that does not reach its end,* whatever the cause, is incomplete: no answer for S7 and no proposal for R8. The report says why it ended and what was run. Its kept answers are scored once and
  published as an incomplete run, and it is not taken up again after a hidden case has been run.
- *No look at results before the end, by anyone,* the coordinating session included. What the driver reports before the last author is over gives statuses, causes of loss and tokens by language, and
  not how an answer did. The coordinating session holds the key of the run and could open the archives. Nothing but its word stands against that. One thing cannot be hidden. The names of the archives
  show which samples got a second round, so whoever has the plan can count failed first answers by language. The list at the end of a session also gives the cause of a crash, and "feedback not
  delivered" is a cause that only a missing or failed first answer can have. Nothing may be decided on that, and the next part starts whatever they show.
- *What the harness shows.* An author is compared with the first author of its part, and not with that of the whole run. A new container may bring a newer harness, and the part has both languages.

*Side:* Firth. It loses fewer authors to a cause that has nothing to do with its programs. No status, pass or replacement is judged otherwise, and the rule is the same for both languages. The easier
way was one session, and a new one after a cut. It would have cost mostly Firth authors, and perhaps cells.

**3. A stop after the first crash by a usage limit.** Until now the driver stopped only after three losses in a row. That stop stays for every other cause. In this run a session starts nobody else
after the first crash by an error of the API, which a usage limit always is. An overload and a fault of the server count too, since a log does not always tell them apart. Authors who are at work
finish, with their feedback, and the session ends. Three losses in a row among them do not stop the session a second time. The rest of the part goes on in a new session, which the coordinating session
starts when it has looked at the cause.

- The crash counts exactly as this file says. It is replaced, and it is one of the three that close a cell. An author whose answer was complete is no crash.
- *Side:* Firth. An author who starts while the service is failing is lost if it fails again before the answer is complete. A Python author needs about 2 minutes without a failure and a Firth author
  about 29, so most of the losses that the stop prevents are Firth's. The rule is the same for both languages and looks at no answer. The report gives these crashes by language.

**4. Which keys go where.** The driver's session gets the key of the run alone. The scoring session gets the same key and the archive of the set that is pushed after `DONE`. Neither gets the two keys
of `claude/r8-set-scored`, one for the cases (`set-1`, `set-2`) and one for the rest (`set-3`). The reviewer of this pin gets both. All keys are published after the last score, under the conditions
that this file sets.

**5. Names of tasks in the harness's lines.** A name that is an ordinary word is not looked for in the authors' logs (`dec.r8-trial-readings`, 25 December, D). A fresh agent marked 70 words without
knowing which were names: the 30 names of tasks and 40 decoys. Of the 25 names that had been looked for it marked 6 as ordinary, 13 as unsure and 6 as not ordinary. The 6 ordinary ones are not looked
for any more. The unsure ones still are, since none stands in the repository's texts and a find is only ruled on. So of the scored tasks 12 names are looked for and 8 are not. *Side:* not known, as
for the search itself.

**6. The gaps of Firth.** The authors of the Firth references met 13 gaps in the language, the library, the guide and the diagnostics. They are written down and stay private, and nobody works on them,
until the last answer is scored. Then each becomes a todo. None kept a task from being written.

**7. A known fault of the frozen compiler.** On 26 December a fault was found in the compiler at the freeze. After a word whose signature changes the row of the stack, a local that was bound earlier
can be looked for in the wrong place. The program is accepted and gives a wrong answer without a message, or a right program is refused with an error that is not the author's. All executors agree on a
wrong answer, so the comparison of the executors cannot show it. The pull request of the repair, #381, ran 300 random words that use locals after such calls: the compiler before the repair gets 39
right and 18 wrong, refuses 170 with a false type error and 73 because it lost track of a local. A review of #381 has since found a second form of the same fault, a quotation that leaves fewer values
than the word declares. So the fault may not be fully known. In this section "the repair" is the commit of #381 that is merged.

- *The tools stay at the freeze.* The repair does not reach this run. The guide and the prompts of the authors do not mention the fault, and neither does the kit.
- *How it counts.* An answer that fails a case because of the fault has failed. That is the rule for any defect of Firth that a program meets, and there is no second scoring for it.
- *How it is counted apart.* After the scores are kept, every kept Firth answer, of both rounds, is compiled and run once more on its visible and hidden cases, with a build that is the freeze and the
  repair and nothing else. Its commit is named in the report. The report lists each answer that was accepted and is now refused, was refused and is now accepted, or leaves another output, status or
  files on some case. It says how many of them would pass and how many would no longer pass, and does the same for the Firth arm of pool 1. What an author would have written without a false refusal
  cannot be known. A case that differs only because one of the two runs met a limit of time or memory is run again and listed apart. No status, pass or fail changes, and the main result stays the only
  one. A script does this, `recount.py`, written and tested before the first scored author. If #381 is not merged when the second addition is, or does not apply to the freeze, the count is left out and
  the report says so. No decision hangs on it.
- *Who knew of it.* The coordinating session has ruled on points of scored tasks and also approves the repair of the compiler, which point 7 of `dec.r8-trial-readings` forbids to others. The repair
  does not reach this run. The fault was found by a reviewer of another pull request (the second review of #378), with random programs and an evaluator of its own, and not through a scored task.
- *Side:* Python. The fault can only be met in Firth, and the count beside the result takes nothing back.

**8. A secondary measure that was considered and is left out.** The arbiters have inputs for some of the rules that no hidden case tests, and answers that pass could have been run on them too. That
was dropped before the run: the inputs were found with slips of the Python programs alone, they cover two shapes of five, and for other tasks their results are missing. Whoever runs such inputs later
has to call it exploratory. The report gives the number of known limits for each task.

**9. Two endings that the pinned scripts do not have.** The scripts stay at `fc06cc9`, since the driver was rehearsed with them and the seed comes from that commit. In two cases they do not do what
rules 1 and 2 say:

- *An incomplete run.* `programs.py score` refuses a run in which an open cell lacks samples, so the kept answers could not be scored. And of a plan that is cut down to one finished part, `analyse.py
  --samples 1` would print an answer for S7.
- *A pool that became a miss after the first scored author.* `analyse.py --headroom-missed` adds a sentence, and below the ceiling still prints "Yes, for programs of this kind".

One script does both, `outcome.py`. It was written and tested before the first scored author, so that nobody has to do this by hand when results are known. It lies beside the driver's script, and its
SHA-256 is in the first table. It runs the pinned scorer and the pinned analysis, whose files stay as they are, and replaces two things while they run: the check that every open cell has its samples,
and the text of one answer.

- *For an incomplete run* it scores every kept answer once, counts by language and task, and prints "incomplete run: no answer for S7, no proposal for R8". It refuses a run that reached `DONE` or
  whose samples are all over, a run that was scored before, and a run in which somebody was started and has no status. Whoever was at work when the run ended is counted as lost first, as after a lost
  container. Once every sample is over and none is left to start, the run can no longer be ended, by the maintainer either. Whoever takes over runs the driver to `DONE`, and everything is scored and
  reported. This narrows the stop of rule 2. No result is known at that point.
- *For a pool that became a miss* it needs the record of both scorings of both arms of pool 1, Python and Firth, from the archives. Pool 2 was never run. It counts them itself and refuses if both arms
  stay cleared, if one had been a miss before, if the answers or cases differ, or if the runner is not the repaired one. "Firth materially higher" then gets the answer "Higher on this set. S7 stays
  open until a further set." Every other answer stays word for word.
- *In every other case* the pinned scripts alone give the result for S7, but for a cell that rule 10 closes. If a line of a script and this text differ, the text decides.

*Side:* none. In both cases it can only withhold an answer.

**10. Three points that were left open.**

- *"Complete" has one meaning.* A run that reached `DONE` with more than two tasks left out is incomplete for S7 and for R8 alike: no proposal for R8. For "one pass in each of the five shapes" only
  the samples count that the analysis counts, so none of a task that a closed cell has taken out. An answer that is withheld counts as failed. `outcome.py r8` prints the conditions at every scoring,
  also after a cell was closed as the next point says: complete, a Firth pass within two rounds in each of the five shapes, and one of these on a task whose Firth reference has over 500 lines. "Met"
  is the ground for a proposal in a pull request for the row, and no more. *Side:* against R8, and so against Firth. *Rejected:* to ask of R8 only `DONE` and the passes. A run too thin for S7 would
  then carry R8.
- *A void or crash that is found after `DONE`.* The rule stands: its files decide, its hidden results are moved aside and reported, and its replacement is run and scored whatever they show. It takes a
  ruling, committed on `main`, that names the sample and the cause and was written without a look at how the sample did. The cause must be one that this file already calls a void or a crash, and the
  kept files of the sample must show it. Before the ruling is written, the same look is taken at every kept sample of both languages, by a script or by somebody who is told no result. One ruling names
  all that this look finds, and says how many samples of each language were looked at. Without this, somebody who knows the results could look for a cause in one language or one task alone. The report
  gives the answer before and after. The coordinating session then starts the replacement in a session of its own, with the same kit, freeze and driver. `outcome.py` adds to the sample's log file an
  item of its own, `found after the end` with the commit of the ruling, and a ruling on it. That makes it a void for the pinned scripts, a late crash too. The item is a mark and nothing that stood in
  the author's context, and the earlier archive keeps the file as it was. The pinned driver gives the replacement the next unused number. What was scored stays, and the replacement alone is scored.
  That needs the same tools byte for byte, and two builds in different directories were the same. If they are not, every kept answer is scored again, which is a third cause for a second pass, and the
  second pass counts. The report gives both and every difference. If the kit can no longer be made byte for byte, or the model or its effort is no longer offered, the sample is lost without a
  replacement and its cell is closed. The ruling then says what was tried. The ruling says who wrote it and which results they knew. An unknown item in the replacement's log is ruled on by a fresh
  agent that is told no result. The scripts find only what they were written to find, and a void that they miss has to be noticed by somebody. Anybody may report such a void, and the look at every
  sample follows. The reviewer of the results looks for one once, before they are published, with the pinned scripts and without reading an answer. *Side:* not known; the rule is the same for both
  languages. *Rejected:* to leave the sample out without a replacement. It is easier, but it would thin a cell after its result is known.
- *A container that is lost with an item not ruled on.* If the author was over, the sample is void, in both languages. This is the rule for a log that is gone before the test has read it, applied to
  an item whose text is gone. If the author was still at work or waited for feedback, it is a crash like every other lost container, and its item needs no ruling. Both are replaced, and both count
  towards closing the cell. *Side:* not known. *Rejected:* to rule from the name of the item alone.

A second scoring, the marks of samples that are void because the harness's field proves to have been seen, and the figures of the report are done by hand. They follow the written rule, and the reviewer
of the results repeats them from the archives.

#### What changes, and the side it could favour

| Change | Side it could favour |
| --- | --- |
| A miss of a pool after a second scoring weakens the answer "Firth materially higher" and no other | Python |
| Three parts, each session started with a fresh usage window | Firth: fewer of its authors are cut off |
| A stop after the first crash by an error of the API. The stop after three losses in a row stays for every other cause | Firth, for the same reason |
| An author is compared with the first of its part | not known: it can save a ruling, and it can also save a void. Each part has both languages |
| Three sessions or a few more in place of about ten, and a session after a cut or the replacements at the end need not hold both languages in equal number | not known |
| The known fault of the frozen compiler stays in, and its failures count | Python |
| A script beside the pinned ones carries out rules 1 and 2 in two cases | none: it can only withhold an answer |
| "Complete" means the same for R8 as for S7, and R8 counts only what the analysis counts | against R8, and so against Firth |
| A void found after `DONE` is replaced through a committed ruling, after the same look at every sample of both languages, and closes its cell if the kit cannot be made again | not known |
| A sample whose author is over is void if its container is lost with an item not ruled on | not known |
| A run whose samples are all over can no longer be ended | none: no result is known then |
| Six names of tasks are not looked for any more, four of them of scored tasks | not known |
| Hidden cases were added at the request of arbiters who had seen both references | Firth, if either: the holes were looked for mostly with slips of the Python program, so the added cases may catch a Python author's mistakes more often. The rules they test are the page's and hold for both languages |

Approved by the coordinating session (`https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K`), under the delegation in `dec.real-software-direction`,
on 26 December 2026, on condition that the independent review of the commit that is merged passes.

### 27 December 2026: the seven pins of the scored run

This is the second addition that the one above asks for. It gives the seven pins, and below them what the merged form of #381
changes in the facts of rule 7. It changes no rule. It is committed before the first scored author starts.

| What | Pin |
| --- | --- |
| The order, languages and numbers of the 120 samples, from the seed 4228304017 | sha256 of the plan: `8e3c0b097da137f3c7912a344e0dc61f1b5b3d295fadce6ee3794f49c99c4c5d` |
| The prompts | sha256 of their list, as `sha256sum *` prints it in the kit's `prompts/`: `73f634c7ef10adffd1c60e0378c62162a311ec64b908266960a784bb6c45a539` |
| The steps for the scoring session, `scoring-prompt.template.md`, which are not in this repository | sha256 `f0d72188d9c754f8cdbbe855c0b6b3e3c03f847cbf748bf917fea29ad12182cd` |
| The branch of the run and its first commit, with the driver's script, the plan, the prompts and the known items | `claude/r8-run-scored-sonnet`, commit `904f00882a2c2c9a85015833657dc2715d10fdfa` |
| The encrypted archive for the scoring session, pushed after the driver's last `DONE` to `claude/r8-set-scored-sonnet` | commit `9b16a9626569020198fc9701d4c704f128739f2f` |
| Samples of each language in each part | `r8-001` to `r8-040`, `r8-041` to `r8-080` and `r8-081` to `r8-120`: 20 in Firth and 20 in Python each |
| The repair of the compiler, #381 (rule 7) | commit `fdb3b2b35948ef25f9f7aa9474003d85c79d16a4`. Its change to `src` and `stdlib` applies to the freeze as it is, and that build was made, so the count is not left out |

**The repair as it was merged (rule 7).** The addition above describes #381 as it stood on 26 December.

- Its figures from 300 random words are those of an earlier version, whose random programs have changed since. For the last version #381 reports two reviews with 164,000 random words. The repair accepted
  about 88,000 of them and gave no wrong answer. The compiler of `main` before it was given 62,400 of the 164,000: it gave 1,199 wrong answers and 14,008 right ones, and refused nearly all the others.
  The message of the merged commit reads as if the 62,400 were accepted words. They are words that were drawn. The sources of that compiler's elaborator, where the fault is, are those of the freeze.
- Reviews found more forms of the fault than the two that the addition above names, and wrong answers in three earlier versions of the repair, but none in the last. It is tested and not proved, so the
  fault may still not be fully known.
- **The repair also refuses some right words that the freeze accepts**, mostly because it does not know where their locals lie. `todo.chosen-quotation-depths` and the text of #381 list the kinds that were
  found, and there may be others.
  So the count can lose as well as gain. An answer that was accepted and is now refused need not have met the fault, and one that passes at the freeze can be among those that would no longer pass.
  The script counts both directions, as rule 7 says, and the report states this beside the count. It is no corrected score.

Approved by the coordinating session (`https://claude.ai/code/session_01WyVb4QdvyBkAceWXyZxT9K`), under the delegation in `dec.real-software-direction`,
on 27 December 2026, before the first scored author starts and on condition that an independent reviewer approves the exact head.
