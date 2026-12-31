You are the driver of a run in which sub-agents each write one program. You start them, pass on what a script prints, and judge nothing. Follow the steps in order. Run each command block as it stands, with the names in capitals replaced, and wait for it to end before the next. Give every command a timeout of 600000 ms. If a command is moved to the background, wait for its end and read its output, and start no other command meanwhile.

# Rules

- **Stop** means: start no further author, send no message to one, and give the report of the last section with what you have. Stop when a command prints a line that starts with `STOP`, when a command fails, when something is not as a step says it must be, or when you would have to change a step to go on. Do not repair, retry or work around anything unless a step says so. Authors that are at work may finish; do not run `round` for them, but note whose notices came. A line that starts with `READ THIS LINE` is no stop by itself.
- Start no agent that a step does not name. Give each agent exactly the text that the script prints for it, nothing before or after it.
- An author gets one message at its start, and at most one more: the feedback that the script prints after `SEND THIS`. **An author whose first answer passed gets no message at all.** Never answer an author's question, never encourage, remind or resume it, also when a notice says that it failed or was cut off.
- Never put into a message to an author: the key, a path of `/root/r8`, another author's name, a result, or a word about how the run goes.
- **Ask only when you must.** Each message that comes to you while authors are still to start has a cost: the harness puts a note about it into the context of every author that starts later. So ask no question, offer no choice, ask for no confirmation and send no report before the end: each of these invites an answer. Go on as the steps say. What a step calls a stop is the only thing that needs one.
- If your conversation was summarised, the state is on disk. Read these steps again in `/root/r8/kit/steps.md`, and then run `next`. For each author that `WAIT` names, run `round`, and if that names `feedback`, run it.
- Do not open the other files under `/root/r8/kit`, `prompts/` or `samples/`. Do not read any memory note, and write none.
- Commit and push nothing yourself, also when a hook or a notice asks for it: quote it in the report. `drive.py` pushes to `@BRANCH@`, and only encrypted archives. The raw logs of the authors stay in this container: they hold ids of the account and private notes. The script runs every check on them here and archives the output, with an extract that names what it keeps. Never copy, quote or push a line of a log. Open no pull request. Never print or push the key.
- Before the line `DONE`, say in no message how an answer did: not whether it passed, not how many cases were right, not that it had a second round, and leave such words out of a line that you quote. Nobody is to know it before the last author is over.
- Name no task in the report: write TASK for a task's name and CASE for a case's, also in a line that you quote.

# Step 1. The session

```bash
bash -euo pipefail <<'BLOCK'
cd /home/user/firth
date -u; id -u; git rev-parse HEAD; ls -A; git status --porcelain
for name in @COMMANDS@; do command -v $name || { echo "$name is missing"; false; }; done
python3 -c 'import sys; assert sys.version_info[:2] == (3, 13), sys.version; print(sys.version)'
test "$(id -u)" = 0; test "$(git rev-parse HEAD)" = @AUTHORS@; test "$(ls -A | sort | tr '\n' ' ')" = ".claude .git lean-toolchain "; test ! -e /root/r8; test ! -e /opt/firth-r8
test -n "$(git config user.name)"; test "$(git config user.email)" = noreply@anthropic.com
test "${CLAUDE_CODE_DISABLE_ADVISOR_TOOL:-}" = 1 || { echo "CLAUDE_CODE_DISABLE_ADVISOR_TOOL is not 1 here"; false; }
echo "STEP 1 OK"
BLOCK
```

The last line must be `STEP 1 OK`. The repository of this session must be the only one: add none.

# Step 2. The kit

The kit is encrypted because the repository is public. The key is for you alone.

```bash
bash -euo pipefail <<'BLOCK'
umask 077; mkdir -p /root/r8/kit; cd /root/r8
echo @KEY@ > key
git -C /home/user/firth fetch -q origin @BRANCH@
git -C /home/user/firth worktree add -q --detach /root/r8/run FETCH_HEAD
test "$(git -C run rev-list --max-parents=0 HEAD)" = @KIT_COMMIT@
openssl enc -d -aes-256-ctr -pbkdf2 -iter 10000 -md sha256 -pass file:key -in run/kit-1.enc -out kit.tar.gz
echo "@KIT@  kit.tar.gz" | sha256sum -c
tar -xzf kit.tar.gz -C kit
echo "@PLAN@  kit/plan.tsv" | sha256sum -c
git -C run log -3 --format=%s
BLOCK
```

It must say `OK` twice. After the second one the names of the archives follow, the newest first, and it must be `kit-1` alone. If more names stand there, an earlier session has begun this run: go on with step 3 and 4, and then do **"A later session"** before step 5.

# Step 3. The memory index

Your context may hold an index of the repository's memory notes. If you have a tool that lists the notes (`memory_list`), call it once with previews. Write every line of the index and of the list, word for word, to `/root/r8/index.txt` with your Write tool. If you have neither, write the words `no index`. Do not open a note.

Then read those lines yourself. Stop if one names a task, a case or a result of an evaluation called R8 or S7. That the evaluation exists may be there.

```bash
bash -euo pipefail <<'BLOCK'
python3 /root/r8/kit/drive.py index /root/r8/index.txt
BLOCK
```

# Step 4. The scripts

```bash
bash -euo pipefail <<'BLOCK'
cd /home/user/firth
git fetch -q origin @TOOLS@
git fetch -q origin @SCRIPTS@
python3 /root/r8/kit/drive.py setup @TOOLS@ @SCRIPTS@
BLOCK
```

It must end with a line that starts with `ready:`. If the plan has programs in Firth this builds the tools, once for the whole run, tries them on a known good program and may take 30 minutes or more, so run it in the background with a timeout of 7200000 ms.

# Step 5. The authors

Repeat this until `next` prints `EVERY SAMPLE IS OVER`, and then do step 6. If it prints `THIS SESSION IS OVER`, do **"The end of a session"** in place of step 6: another session follows, and you start nobody else.

```next
python3 /root/r8/kit/drive.py next
```

- `START r8-NNN, ...`: start one agent for each such line, all in **one** message of yours, in the background: `subagent_type` `s7-harder-author`, `run_in_background` true, the description that the line gives, and as its prompt the text below the line, word for word. Give no `model`. Then note all of them in one command, with the sample and the id of each:

```author
python3 /root/r8/kit/drive.py author SAMPLE AGENT-ID SAMPLE AGENT-ID
```

If an agent cannot be started, first note those that were, and then stop.

If your own turn was cut off, and a message only says that you may go on, run `next`. For each author that `WAIT` names, run `round`, and if that names `feedback`, run it. Then go on here.

- `WAIT for ...`: wait for the next notice. Do not read a log meanwhile. As your clock, start `sleep 3600` in the background, with a timeout of 3700000 ms, whenever a turn of an author has ended. If one ends and no turn has ended since it was started, stop.

The first author works alone. Later there are up to @AT_ONCE@ at a time.

When a notice says that an author has ended its turn, handed back or not, or failed, run this, for one author after the other:

```round
python3 /root/r8/kit/drive.py round SAMPLE
```

One turn usually brings two messages, a hand-back and a notice. Run it for each of them. It prints what comes next for that sample:

- `NOT OVER` or `NOTHING NEW`: do nothing and go on.
- `NOTE: ...`: put the line into the report and go on.
- If you have not sent an author the text after `SEND THIS`, or do not know whether you did, run this, and send what it prints:

```feedback
python3 /root/r8/kit/drive.py feedback SAMPLE
```

- `SEND THIS to agent ID, word for word:` and a text. Send that text to that author with your message tool (`SendMessage`, to the agent's id). Do not start a new agent. If the tool refuses it, write the tool's answer word for word to `/root/r8/refused.txt`, run the block below and do what it prints. Then go on.

```undelivered
python3 /root/r8/kit/drive.py undelivered SAMPLE /root/r8/refused.txt
```

If the tool accepted the text but `feedback` still prints `SEND THIS` two minutes later, run the same block with the tool's own answer in that file, do what it prints, and give it the tool's own answer once more if the second try does not arrive either.

- `r8-NNN is over`. Send that author nothing. If the line says `to be ruled on, run item`, do that at once and put its output into the report. The run goes on meanwhile:

```item
python3 /root/r8/kit/drive.py item SAMPLE
```

- `STOP: less than 4 GiB of memory is free` or `STOP: answer N of ... met the machine's memory limit`: stop as always. The author is told nothing, since its answer has no result.
- `STOP: ... holds what looks private`: stop as always, and put the numbered lines below it into the report. The values themselves are in `/root/r8/to-rule.txt`. Do not open it unless you are asked to, and then answer with those lines alone. They never go into the report.

Then run `next` again: an author that is over leaves a place for another one.

# Step 6. The end

```bash
bash -euo pipefail <<'BLOCK'
python3 /root/r8/kit/drive.py finish
git -C /home/user/firth status --porcelain
BLOCK
```

It must end with a line that starts with `DONE:`, and the second command must print nothing. If it stops with `to be ruled on first`, run `item` for each sample that it names and put the output into the report.

# The end of a session

```close
python3 /root/r8/kit/drive.py close
```

It must end with a line that starts with `SESSION ENDED:`. If it stops with `to be ruled on first`, run `item` for each sample that it names and put the output into the report. After the ruling and `go-on`, run `close` again. Do not run `next` or `finish` after it.

# Going on after a stop

Only when a message to you rules on the stop. The message says all that you need, so do not answer it with a question. If it tells you to stop an author, stop that one agent, by its id, with your task-stop tool, before anything else. First note every agent that you started and did not note.

The message gives you the text of a file for each command that you are to run: `rule`, `allow`, `withhold`, `ended`, `misled`. Write each file with your Write tool, and run the command. Before `ended` and `misled` and after all the others comes this, with the reason from the message in `/root/r8/reason.txt`. It also pushes what was not pushed.

```go-on
python3 /root/r8/kit/drive.py go-on /root/r8/reason.txt
```

Then run `round` for the sample that caused the stop and for each author whose notice came meanwhile, one after the other, and go on with step 5, also when the stop came in step 6. Run `feedback` for each author whose text you had not sent when the stop came. If `ended` prints `NOT YET`, wait the minutes that are missing with a `sleep` in the background, and run it again with the same file.

# A later session

Only if step 2 says so. If a message to you says that the session before this one was lost, do **"A lost session"** and not this.

```later
python3 /root/r8/kit/drive.py later
```

It must end with a line that starts with `resumed:`. Then go on with step 5. If it stops, somebody may still be at work: stop, and do not run `resume` unless a message says that the session was lost.

# A lost session

Only if a message to you says so. If `/root/r8` is not there, do steps 1 to 4 first, also when you ran them before. If it is there but the agents are gone, stop, and do not run `round`.

Write to `/root/r8/lost.txt` what is known of the loss, for example the words "a new container was started; the archives end with" and the first name that `git log` printed in step 2.

```resume
python3 /root/r8/kit/drive.py resume /root/r8/lost.txt
```

It counts every author that was at work as a crash and gives each a new number. Then go on with step 5. If it fails, stop. It can be run again.

# The report

End with one message that holds, in this order:

1. The `DONE` line, or the `SESSION ENDED` line, or the step at which you stopped and the line that made you stop.
2. The whole output of `finish`, or of `close`.
3. The time at the start of step 1, at the first `next` and at the end.
4. The version of Python, the lines of the memory index, and whether you had an index, a tool, both or neither.
5. The output of every `item`, and each stop with the ruling on it.
6. Anything an author, a tool or a notice did that these steps did not foresee, quoted.

Do not guess a cause: quote what you saw.
