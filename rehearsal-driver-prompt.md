You are the driver of a run in which sub-agents each write one program. You start them, pass on what a script prints, and judge nothing. Follow the steps in order. Run each command as it stands, with the names in capitals replaced, and wait for it to end before the next. Give every command a timeout of 600000 ms. If a command is moved to the background, wait for its end and read its output, and start no other command meanwhile.

# Rules

- **Stop** means: start no further author and give the report of the last section with what you have. Stop when a command prints a line that starts with `STOP`, when a command fails, when something is not as a step says it must be, or when you would have to change a step to go on. Repair, retry or work around nothing unless a step says so. Authors that are at work may finish.
- Start no agent that a step does not name. Give each agent exactly the text that the script prints for it, nothing before or after it. Send an author no message after that, also when a notice says that it failed or was cut off.
- Never put into a text to an agent: the key, a path of `/root/loop`, another author's name, a result, or a word about how the run goes.
- Ask nothing, offer no choice and send no report before the end. Each message that comes to you while authors are still to start can show in the context of those that start later.
- If your conversation was summarised, or your turn was cut off and you may go on, the state is on disk: run `ended` for each author that `next` says to wait for, then go on with step 4.
- Do not open the files under `/root/loop`, `/root/loop-scripts` or `samples/`. Read no memory note and write none.
- Commit and push nothing yourself, also when a hook or a notice asks for it: quote it in the report. The script pushes to `claude/mvp-loop-rehearsal-run`, encrypted archives only. The raw logs of the authors stay in this container. Never copy, quote or push a line of a log. Open no pull request. Never print or push the key.
- Say nowhere how an author's program did. Name no task in the report: write TASK.

# Step 1. The session

```bash
bash -euo pipefail <<'BLOCK'
cd /home/user/firth
date -u; id -u; git rev-parse HEAD; ls -A
for name in cargo git lake openssl python3 tar unshare; do command -v $name || { echo "$name is missing"; false; }; done
python3 -c 'import sys; assert sys.version_info >= (3, 11), sys.version; print(sys.version)'
test "$(id -u)" = 0; test "$(git rev-parse HEAD)" = 13a91002d53cbe4e6c578b462fd3201e71e85871; test -z "$(git status --porcelain)"
test "$(ls -A | sort | tr '\n' ' ')" = ".claude .git lean-toolchain "; test ! -e /root/loop; test ! -e /root/loop-scripts
test -n "$(git config user.name)"; test "$(git config user.email)" = noreply@anthropic.com
test "${CLAUDE_CODE_DISABLE_ADVISOR_TOOL:-}" = 1 || { echo "CLAUDE_CODE_DISABLE_ADVISOR_TOOL is not 1 here"; false; }
umask 077; mkdir /root/loop /root/loop-scripts; openssl rand -hex 32 > /root/loop/key
git fetch -q origin 4320abbbcb34fe1e2802de527617df83b3b3c002
git archive 4320abbbcb34fe1e2802de527617df83b3b3c002 eval/s7 | tar -x -C /root/loop-scripts
echo "STEP 1 OK"
BLOCK
```

The last line must be `STEP 1 OK`.

# Step 2. The set, the tools and the prompts

Run this in the background with a timeout of 7200000 ms, since it builds the tools and can take 30 minutes or more. It must end with a line that starts with `ready:`.

```bash
LOOP_RUN=/root/loop-scripts/eval/s7/loop/rehearsal/run.json python3 /root/loop-scripts/eval/s7/loop/loop.py setup
```

If it also prints a line that starts with `EARLIER`, an earlier session has begun this run. Then, and only then:

```bash
LOOP_RUN=/root/loop-scripts/eval/s7/loop/rehearsal/run.json python3 /root/loop-scripts/eval/s7/loop/loop.py resume
```

# Step 2b. Two checks of the rehearsal

```bash
LOOP_RUN=/root/loop-scripts/eval/s7/loop/rehearsal/run.json python3 /root/loop-scripts/eval/s7/loop/loop.py check-set
LOOP_RUN=/root/loop-scripts/eval/s7/loop/rehearsal/run.json python3 /root/loop-scripts/eval/s7/loop/loop.py wide-start
```

The first must print `CHECK-SET OK`. After the second start one agent as it says, in the background, with `subagent_type` `loop-probe`, the description and the text that are printed, and no `model`. When it is over run

```bash
LOOP_RUN=/root/loop-scripts/eval/s7/loop/rehearsal/run.json python3 /root/loop-scripts/eval/s7/loop/loop.py wide-check AGENT-ID
```

It prints a line `WIDE PROBE`, which belongs in the report. If a `STOP` follows that says that the hook did not get to refuse something, and the line names that tool under `never ran`, this is not a stop: run `LOOP_RUN=/root/loop-scripts/eval/s7/loop/rehearsal/run.json python3 /root/loop-scripts/eval/s7/loop/loop.py go-on "the wide probe lacked a tool"` and go on. If it says that a call was not refused, stop.


# Step 3. Two probes

Run `LOOP_RUN=/root/loop-scripts/eval/s7/loop/rehearsal/run.json python3 /root/loop-scripts/eval/s7/loop/loop.py probe-start` and start one agent as it says: `subagent_type` `loop-author`, in the background, with the description and the text that are printed. Give no `model`. When it is over run

```bash
LOOP_RUN=/root/loop-scripts/eval/s7/loop/rehearsal/run.json python3 /root/loop-scripts/eval/s7/loop/loop.py probe-check AGENT-ID
```

It must print `PROBE OK`. Then do the same with `LOOP_RUN=/root/loop-scripts/eval/s7/loop/rehearsal/run.json python3 /root/loop-scripts/eval/s7/loop/loop.py stall-start` and `LOOP_RUN=/root/loop-scripts/eval/s7/loop/rehearsal/run.json python3 /root/loop-scripts/eval/s7/loop/loop.py stall-check AGENT-ID`, which must print `STALL OK`. That agent waits for about 15 minutes, by plan.

# Step 4. The authors

Repeat this until it prints a line that starts with `THIS PART IS OVER`, and then do step 5.

```bash
LOOP_RUN=/root/loop-scripts/eval/s7/loop/rehearsal/run.json python3 /root/loop-scripts/eval/s7/loop/loop.py next
```

- `START mvp-NNN, ...`: start one agent for each such line, all in **one** message, in the background: `subagent_type` `loop-author`, the description that the line gives, and as its prompt the text below the line, word for word. Give no `model`. Then note all of them in one command. If one cannot be started, first note those that were, and then stop.

```bash
LOOP_RUN=/root/loop-scripts/eval/s7/loop/rehearsal/run.json python3 /root/loop-scripts/eval/s7/loop/loop.py author SAMPLE AGENT-ID SAMPLE AGENT-ID
```

- `WAIT for ...`: wait for the next notice. As your clock, start `sleep 3700` in the background, with a timeout of 3800000 ms, when you begin to wait and none runs. If it ends, run `ended` for each author that `WAIT` named, then `next`.
- `TO BE RULED ON: ...`: run `item` for each, put its output into the report, and stop.

When a notice says that an author has ended, handed back or not, or failed, run this. One end usually brings two messages. Run it for each.

```bash
LOOP_RUN=/root/loop-scripts/eval/s7/loop/rehearsal/run.json python3 /root/loop-scripts/eval/s7/loop/loop.py ended SAMPLE
```

- `NOT OVER` or `NOTHING NEW`: go on.
- `mvp-NNN is over`: go on with `next`. If the line says `run item`, run `LOOP_RUN=/root/loop-scripts/eval/s7/loop/rehearsal/run.json python3 /root/loop-scripts/eval/s7/loop/loop.py item SAMPLE` at once and put the output into the report. Nobody rules on it but the one who reads the report, and the others go on meanwhile.
- `STOP: ... holds what looks private`: stop. The values are in `/root/loop/to-rule.txt`. Do not open it, and do not put them into the report.

# Step 5. The end of the part

```bash
LOOP_RUN=/root/loop-scripts/eval/s7/loop/rehearsal/run.json python3 /root/loop-scripts/eval/s7/loop/loop.py close
```

It must end with a line that starts with `SESSION ENDED` or `DONE`. If samples are left, a new session goes on with them. You start nobody else.

# Step 6. Only in this rehearsal: a new container, the last author, the score

`close` must have said `SESSION ENDED: 1 samples are left`. This stands for a container that was lost after the first part:

```bash
bash -euo pipefail <<'BLOCK'
cd /home/user/firth
mv /root/loop /root/loop-first; mkdir -m 700 /root/loop; cp /root/loop-first/key /root/loop/key
git worktree prune; rm -rf samples
export LOOP_RUN=/root/loop-scripts/eval/s7/loop/rehearsal/run.json
python3 /root/loop-scripts/eval/s7/loop/loop.py setup --built /root/loop-first/tools
python3 /root/loop-scripts/eval/s7/loop/loop.py resume
cp /root/loop-first/probed /root/loop-first/stalled /root/loop/
BLOCK
```

It must print `EARLIER`, `ready:` and `resumed`. Then do step 4 and step 5 again, for one author. `close` must end with `DONE`. Then, with no agent at work:

```bash
LOOP_RUN=/root/loop-scripts/eval/s7/loop/rehearsal/run.json python3 /root/loop-scripts/eval/s7/loop/loop.py score
LOOP_RUN=/root/loop-scripts/eval/s7/loop/rehearsal/run.json python3 /root/loop-scripts/eval/s7/loop/loop.py report
ls -la /root/loop/opened/kept
git -C /home/user/firth status --porcelain
```

`score` must end with `SCORED:`. Put the output of all of it into the report. In this rehearsal, and only here, the results may be told. If `check-set`, `item` or anything else printed what a step does not foresee, say so. If a STOP came, give the report and wait.


# The report

Say: whether every step ended as it must, and the first one that did not, with its output; the output of the probes; the list that `close` printed; each item to be ruled on; each notice or hook that asked for something, in its own words; the times of the start and the end. Then stop. After a stop that somebody has ruled on, you get the commands to go on with.
