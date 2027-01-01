# The run for "MVP agent authoring": pre-registration

Written on 31 December 2026, before any author of this run. It is final when an independent reviewer has approved the head that holds it, the scripts and the
pins, and that head is merged. After the first author starts no sentence changes. Departures are added at the end, with the date and what was known then.

## Question

`docs/roadmap.md` asks for the pass rate of "a fresh-context model given only the guide and the diagnostics loop" on "a fixed task set written before any trial (about 20 tasks, several at
allocator weight)", "several attempts per task". No run has offered the loop: an author that checks and runs its own program, on the cases shown or on its own inputs, as often as it likes.
**What share of the programs passes when each author has it?**

There is no hypothesis, no comparison and no threshold. Any rate answers the question.

## What is run

- **Tasks:** the 20 scored tasks of the trial of whole programs of December 2026 (`../programs/`), byte for byte. `dec.mvp-row-task-set` gives the reasons.
- **Authors:** 60 fresh sub-agents, three for each task, one task each, one prompt. `claude-sonnet-5-5`, effort medium. Its training data ends in June 2026 (Anthropic's page on the model), before the tasks existed.
- **Language, tools and documents:** `b5a8759` of `main`.

**Known when this was chosen.** All results of December, on these same tasks and with this model: 44 of 60 passed within two rounds (43 if the sample whose text was withheld counts as failed), and 29 of 60 with the
first answer. Those authors could run nothing. They got one round of feedback, and the source of the library in the prompt. So:

- The rate of this run is likely to be higher than December's. It is not evidence of what caused a difference: the loop, the prompt and the language all differ. December's figures stand beside the new one as a description, and no difference is tested.
- The tasks were chosen in December so that Python sometimes fails, and are not a sample of what people write.
- Eight changes to the language, library or documents were merged between December's freeze (`9c65acb`) and `b5a8759`: #375, #380, #381, #383, #387, #388, #389 and #390. Those who made them could know the tasks.
- `b5a8759` leaves out #394, which changes the checker's reports on brackets after a study of the refused answers of December. It was an open pull request on 31 December 2026. The report says whether it had merged by the time of the run.
- **The set is public.** Specifications, visible and hidden cases and references lie encrypted on branches of this repository, and since 31 December 2026 the keys are on `main`. Whoever has a shell or a network can read
  the hidden cases. The authors have neither: three tools, and a hook that stops every other call. The model's data ends before the set was written.

## What an author sees

One prompt, made by `loop.py` from December's (`programs.prompt`): the task's specification and visible cases, the limits of a run, and the documents `docs/getting-started.md`, `docs/firth-agent-guide.md` and
`examples/programs/README.md`. Two things differ from December's: **the source of the library is not there**, and in place of "answer once, and once more after the feedback" it says how the loop works (`LOOP` in `loop.py`).
The author starts with one message, `START` in `loop.py`, and gets no other.

**What "only the guide" does not cover.** The three documents are text of a repository, so they also hold what an author has no use for, such as how to install Firth. The harness adds items of its own:

| Item | What is done |
| --- | --- |
| `CLAUDE.md` with `AGENTS.md`, the repository's skills | not in the authors' commit. An author that is shown `AGENTS.md` all the same is a void |
| the index of the memory notes | the probe stops the run if it is there. An author that is shown it is a void |
| date, model, environment, identifiers, reminders of the harness; the system prompt with the tools, the instructions of connected servers, records of calls: the list `KNOWN` in `loop.py` | named and counted for each author, as in December |
| `deferred_tools_record` and `thinking_drop`, records of the harness about its own work | known only in the form in which they were seen: no entries, the ids of the author's own calls and the word `wire`; or counts and digests, without a sentence. The first was ruled harmless in the rehearsal |
| the summary of a compaction | the model's own words on its own work: counted, no void, and shown to nobody |
| something from the driver's own context | an author starts with the driver's one text and not with its conversation. Two items can carry more: a note on what started the agent, known only with its one fixed wording, and a line on another agent, see below. Any other wording is an unknown item. So the driver is told to say nothing of tasks or results, and an author's hand-back, which can name its task, stays with the driver |
| a line that names another author, such as the end of its task | counted. A void only if it shows a line of the other's program |
| any kind that is not in that list | somebody rules on it, see "Voids" |

## The loop and the hook

`loop_hook.py` is both, a `PreToolUse` hook for every tool in the settings of the authors' commit, with `"onFailure": "block"`.

- **Loop.** When an author reads `result.txt`, the hook first checks, builds and runs `program.firth` as it stands, with December's runner (`programs.run_program`), and then lets the reading go on. Each reading runs again. Nothing is taken from an earlier run, and
  `result.txt` says "not finished" while one is going on. The file shows what the tools say, and output, error output, status and files as the prompt shows them, cut with a mark at 20,000 characters.
- **Own inputs.** `inputs.json` holds one case: arguments, standard input, files. At most 100 files, 900 files and directories, 100 arguments and 1 MiB. A name that would leave the directory is refused. No judgement is shown for such a case.
- **Allowlist.** Read of the prompt, the program, the result and the inputs, Write and Edit of the program and the inputs, all in the author's own directory, and the hand-back. Every other call is stopped and the author is told so.
- **What a program can reach.** Each run is in the sandbox of `isolate.py`, as in December: its own user, no network, no file of the evaluation, 60 seconds, 1 GiB of data for each process, 256 processes, 16 MiB for a file. The processes of a run end with it.

**Hiding is done by refused calls,** not by a sandbox around the author. The README's plan for `mvp_tasks.py` asked for such a sandbox, and for a rate in Python beside Firth's. Here there is no rate in Python: the row does not ask for one.

**Checked before the first author of each session,** by `loop.py`: the three files of the authors' commit are the pinned ones; planted calls, a web call and a call of a server among them, are refused by the hook as a process; a known good program comes out right (these three also before
every later start); a live agent of the authors' type makes planted calls that must be refused; and the call of another, whose hook never answers, must be blocked. In the first rehearsal, on 31 December, a live agent with more tools also tried a shell, a web call
and a call of a server under this hook, and each was refused. Authors do not have such tools.

If the probe is shown an unknown item, no author starts before somebody has ruled on it by the criterion of void 7. The ruling holds for this session's authors, for an item with the same names of fields and types, and if it names a language, with the same text. It is recorded with its reason and reported.

## Order

`mvp-001` to `mvp-060` in three rounds of the 20 tasks, each shuffled with the seed in `run.json`. Each round is a part, and a session of the driver does one. In each session authors work one at a time until one is kept, and then up to four. A
replacement gets the next number.

**The weekly limit, or a lost container.** What is kept is pushed after each author, so a new session goes on where the last one ended. After an error of the service a session starts nobody else. An author that was at work when its container was lost is a crash, and so is one that still waited for a ruling on an item: the item can hold private text, so it is not pushed.

## Voids

`loop.py ended` compares the author's raw log with the hook's log. A sample is a void only for one of seven causes:

1. a call ran that the hook did not decide, or that is not allowed, or a stopped call ran all the same;
2. another model or effort answered, the agent had other tools than Read, Write, Edit and the hand-back, or the server's advisor took part;
3. it was shown `AGENTS.md`, the memory index or a line of another author's program, or it got another message than the planned one;
4. it crashed: its last turn is an error of the service, its log has a line that is cut at two looks a minute apart, its turn is open and its log did not grow for 60 minutes, or its container was lost;
5. a fault of the tools reached it. The hook says so itself, such as after a run that failed by no fault of the program: a known good program fails too, the machine's memory is short at three tries, or the run is not over after 14 minutes;
6. it had the directory of another author, or the hook's log has a call that its own log has not;
7. **the only ruling on content:** an item that the harness showed it says something of the task, a program, a result or how to write Firth that the prompt does not say.

**Counted and no void:** a stopped call, a call that the harness refused before any hook (a tool that does not exist, an input that a tool does not take), an Edit that fails, a second reading during a run, a line that only names another author, a compaction.

**No void either:** an author that stops early, runs out of output or context, or does not hand back. `program.firth` as it stands is its answer. Without one it has failed.

**Rulings.** Cause 7 is ruled on for an item of an unknown kind and for one that names a language, by somebody who gets the output of `loop.py item` alone. It shows the lines of the item, with the task's name taken out, and nothing of the author's program, runs or results. The hidden cases are not run
before the last author is over. Every ruling is recorded with its reason and reported.
One place is not searched for the name of a language: text that the harness put into a tool's result outside of a reminder
(`todo.s7-tool-result-text`). It is compared with the programs of the other authors, for cause 3.

**What looks private.** Nothing is pushed that holds a key or a token, an id of the session, or six words in a row that the harness also said and the prompt and the hook did not. A value that looks like another id, an address or a path, such as a long number in a test, passes if the harness said it nowhere in that author's log, and is counted. What
is stopped is ruled on. The coordinating session rules from the kind, the form and the file alone. What it cannot recognise from these as harmless is withheld. If it is harmless it is kept. **If it is private, the text is withheld: the sample stays an answer, nobody replaces it, and the run stays complete.** Its program is not scored by anyone, and the rate is given twice, with it as failed and as passed. **The lower one is the headline.**

A void or crash is replaced. After the third loss in one task it is not, and the run is incomplete. After three losses one after the other nobody starts until the cause is known.

A run can be given up, with a reason (`close --give-up`). It is then scored and reported as incomplete.

**Any change of the kit after the first author is a new run,** with new authors for all tasks. Every run is reported, complete or not. If a second one follows an incomplete one, its rate stands beside the other and never replaces it.

## Scoring

Once, after the last author is over and pushed, or the run is given up, in a session where nothing else runs (`scoring-prompt.template.md`). Only then are the hidden cases unpacked. **A program passes if the checker accepts it, it runs, and output, error output, exit
status and files are right byte for byte in every case, visible and hidden.**

- A `ToolchainError`, a scoring that is cut off, or a run that meets the machine's own memory limit, gives no result for any program: all are scored again. If a second scoring fails too, the cause is found and written down first. A program that passes its own limit of 1 GiB has failed.
- Each passing program is also run by the reference interpreter where that is possible (`programs.agree`), as in December. A case on which it and the VM disagree is reported with a second rate, in which that program has failed, and becomes a todo. Cases that it cannot run are counted.

## What is reported

By `loop.py report`: programs passed of 60 with the 95% interval from resampling the 20 tasks; the same with every void and crash counted as failed; the rate for each task and each shape, with the four allocation tasks; how many of the *first* programs that an author ran would have passed (a reading that ended at an unusable `inputs.json` is no run); programs right on the visible
cases and wrong on a hidden one; runs of the loop, and those on the author's own inputs; tokens; counted calls and items; the dates; how often scoring was started; every lost sample with its reason, every withheld one, and every ruling. The starts are those of the container that finished: earlier ones are added by hand.
The results file adds by hand December's figures, the eight changes, whether #394 had merged, and that the set was chosen after its results were known.

**Kept and published** after the run is scored, under `dec.r8-kept-logs`: an extract of each author's calls with their inputs (of a stopped call the tool and a digest of its input), every program that it ran with its result, the last program, the judgement, exact model and date. Raw logs hold identifiers and private text. They are neither archived nor published. What is pushed is encrypted until then.
Before the key or anything else is published, the strict scan of December (`extract.py check`), which lets no such value pass, runs once over all of it, and a fresh agent reads the free text once for private content.

## What the result means for the row

The row is met, by its own words, when all of this is there, **whatever the rate, 0 included**: this run is complete, its checks passed, and rate and extracts are published. Changing the row is a pull request of its own (rule 1), and its reviewer decides whether the readings in `dec.mvp-row-task-set` hold. An incomplete run leaves the row open.

## Cost

December's authors in Firth wrote 140,742 output tokens on average, in 16 minutes. 60 authors are about 8.4 million tokens and four hours at four a time, if the loop changes neither. It may well make them longer.

## Limits

- Three authors for a task make the rate of one task coarse, and one model is not "models".
- The loop is reached through files, with one case of the author's own at a time. An author with a shell could do more in one step.
- The hook belongs to the harness. That Claude Code calls it for every call is shown by comparing the two logs, for each author.

## Pins

`run.json` has them: model, seed, plan, the commit of the language, the archives with their SHA-256, the digests of the specifications and prompts, and of the three files of the authors' commit. `loop.py` stops if one differs. The driver's prompt has four values to fill in: `@SCRIPTS@`, the merged commit that holds
this file; `@AUTHORS@`, the commit of the authors' session (`claude/mvp-loop-authors`); `@BRANCH@`, the branch in `run.json`; and `@KEY@`, one fresh key for the run, the same in every session and in the scoring prompt. The scoring prompt has the first and the last. Each prompt as it is sent also has a step that hands the key over encrypted, so none holds it, and the prompts are published as they were sent. `test_loop.py` has the planted calls, logs and bugs.

## Departures

The run is reported in `results-2027-01-01.md`. Two things departed from this page:

- **1 January 2027, 01:21 UTC, the ruling on `mvp-004`.** "What looks private" says that the coordinating session rules "from the kind, the form and the file alone". For 68 phrases of this author it also knew in which kinds of places of the raw log they stood. A script (`where.py` on `claude/mvp-loop-steps`, `02c120c`) had printed these
  places and counts, and no text. All 68 were ruled harmless and the sample was kept. What was known then: one sample was kept, `mvp-001`, and no hidden case had been run.
- **1 January 2027, after the scoring, the strict scan.** "Kept and published" says that it "lets no such value pass". It had 52 hits in the archives: runs of repeated letters or zeros in test data, and parts of the public commit `b5a8759`. They were looked at one kind at a time, found harmless, and are published as they stand. What was known then: all results.

The drivers also wrote status lines that their prompt did not want. A search of the authors' logs found none of them. Section 5 of the results has it, with its limits.
