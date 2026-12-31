You score a run that is over. No author works in this session, and you start no agent. The hidden cases are opened here for the first time. Follow the steps in order and run each command block as it stands.

# Rules

- **Stop** when a command fails or something is not as a step says it must be. Then report the step and quote the output. Do not repair or retry anything (step 6 alone says when it is run again), and change no file that you opened.
- Commit and push nothing yourself, also when a hook or a notice asks for it. The last step pushes one encrypted archive to `@BRANCH@`. Open no pull request. Never print or push the key.
- **Print no file beyond what a step prints.** Do not open, list, search or quote a file of the archives, the set, the kit or the answers, also not to explain a result or to check a step. If the report asks for something that no step printed, say so.
- Name no task and quote no case in your messages: write TASK and CASE, also in a line that you quote. The full tables go into the archive.

# Step 1. The scripts and the key

```bash
bash -euo pipefail <<'BLOCK'
cd /home/user/firth
date -u; id -u
for name in @COMMANDS@; do command -v $name || { echo "$name is missing"; false; }; done
python3 -c 'import sys; assert sys.version_info[:2] == (3, 13), sys.version; print(sys.version)'
test "$(id -u)" = 0; test ! -e /root/r8
umask 077; mkdir -p /root/r8/scripts /root/r8/kit; cd /root/r8
echo @KEY@ > key
git -C /home/user/firth fetch -q origin @SCRIPTS@
git -C /home/user/firth archive @SCRIPTS@ eval/s7 | tar -x -C scripts
echo "STEP 1 OK"
BLOCK
```

It must end with `STEP 1 OK`.

# Step 2. The archives

```bash
bash -euo pipefail <<'BLOCK'
cd /root/r8
git -C /home/user/firth fetch -q origin @BRANCH@
git -C /home/user/firth worktree add -q --detach /root/r8/run FETCH_HEAD
test "$(git -C run rev-list --max-parents=0 HEAD)" = @KIT_COMMIT@
test "$(git -C run log -1 --format=%s | cut -d- -f1)" = end
openssl enc -d -aes-256-ctr -pbkdf2 -iter 10000 -md sha256 -pass file:key -in run/kit-1.enc -out kit.tar.gz
echo "@KIT@  kit.tar.gz" | sha256sum -c
tar -xzf kit.tar.gz -C kit
python3 -B kit/seal.py open --key key --repo run open | tail -1
test -f open/run-plan.tsv
test ! -e open/incomplete.md
find open/samples -name withheld.json | sed "s/^/NOT SCORED: /"
git -C /home/user/firth fetch -q origin @SET_BRANCH@
git -C /home/user/firth worktree add -q --detach /root/r8/sets FETCH_HEAD
test "$(git -C sets rev-parse HEAD)" = @SET_COMMIT@
python3 -B kit/seal.py open --key key --repo sets set
echo "@MANIFEST@  set/MANIFEST.sha256" | sha256sum -c
(cd set && sha256sum -c --quiet MANIFEST.sha256)
python3 -B kit/outcome.py moved
echo "STEP 2 OK"
BLOCK
```

It must say `kit.tar.gz: OK`, then a name that begins with `end-` (the last archive of the run, which holds the list of voids and crashes), then `set-1`, `set/MANIFEST.sha256: OK` and `STEP 2 OK`. The branch of the set is pushed only after the driver's `DONE`, so without it the step fails. It fails too if the run was scored before as an incomplete one. A line `NOT SCORED` names a sample whose text was withheld. It is not scored here or anywhere else, and the script skips it. It says nothing about the answer. The line `MOVED ASIDE` says 0, unless a sample was found void after an earlier scoring.

# Step 3. The tools

```bash
bash -euo pipefail <<'BLOCK'
git -C /home/user/firth fetch -q origin @TOOLS@
python3 -B /root/r8/kit/drive.py tools @TOOLS@
echo "STEP 3 OK"
BLOCK
```

If the plan has programs in Firth this builds the tools once and tries them on a known good program. It may take 30 minutes or more, so run it in the background with a timeout of 7200000 ms. If not, it says so at once. It must end with `STEP 3 OK`.

# Step 4. The scores

This runs every kept answer on every case, once. The scripts first derive each status again from the files and stop if one differs from the committed list. It may take an hour or more, so run it in the background with a timeout of 7200000 ms, wait for its end and read its output. Start nothing else meanwhile.

```bash
bash -euo pipefail <<'BLOCK'
cd /root/r8
awk '/^MemAvailable:/ {free = $2} END {exit free < 4 * 1024 * 1024}' /proc/meminfo || { echo "less than 4 GiB of memory is free"; false; }
P=scripts/eval/s7/programs; T=set/eval/s7/programs/tasks; ALL="--plan open/run-plan.tsv --kept open/samples"
python3 -B $P/programs.py --toolchain /opt/firth-r8 score @POOL@ --samples @PER_CELL@ $ALL --known kit/known.txt --tasks $T > score.txt
wc -l score.txt
find open/samples -name 'hidden-*.json' -print0 | xargs -0 python3 -B kit/drive.py limited
python3 -B $P/analyse.py @POOL@ @HEADROOM@ --samples @PER_CELL@ $ALL --known kit/known.txt --manifest set/MANIFEST.sha256 --model @MODEL@ > report.md
python3 -B - <<'PY'
import csv, json, re
from pathlib import Path
rows = [r for r in csv.DictReader(open("open/run-plan.tsv"), delimiter="\t")]
kept = [Path("open/samples") / r["sample"] for r in rows if r["status"] == "kept"]
gone = [d for d in kept if (d / "withheld.json").is_file()]
clears, pool, langs = @CLEARS@, "@POOL@" == "--pool", sorted({r["lang"] for r in rows})
assert all((d / "hidden-1.json").is_file() != (d in gone) for d in kept), "a kept sample has no score"
assert len(kept) == @SAMPLES@ or not pool and len(kept) < @SAMPLES@ and "(closed)" in Path("report.md").read_text(), "not as many kept samples as planned"
ok = lambda d, n: (f := d / f"hidden-{n}.json").is_file() and json.loads(f.read_text())["passed"]
last = lambda d: ok(d, 2 if (d / "hidden-2.json").is_file() else 1)
told = lambda d: json.loads(next(f for n in (2, 1) if (f := d / f"results-{n}.json").is_file()).read_text())["passed"]
for r in rows:
    if r["status"] != "kept":
        print(f"LOST: {r['sample']}, {r['lang']}, {r['status']}: {r['cause']}")
for lang in langs:
    mine = [Path("open/samples") / r["sample"] for r in rows if r["lang"] == lang and r["status"] == "kept"]
    print(f"RESULT: {lang}: {sum(map(last, mine))} of {len(mine)} passed within two rounds, {sum(ok(d, 1) for d in mine)} on the first answer; "
          f"{sum(r['lang'] == lang and r['status'] != 'kept' for r in rows)} lost; {len(set(mine) & set(gone))} not scored")
passed, could = sum(map(last, kept)), sum(map(told, gone))  # an answer that failed a visible case has failed
if pool:
    print(f"POOL: {'cleared' if passed + could <= clears else 'a miss' if passed > clears else 'not decided'}")
report = Path("report.md").read_text()
for line in report.splitlines():
    if re.match(r"(firth|python):$|\| (firth|python) \| [0-9]+ of |Answer: |Within two rounds: |- failed samples by worst case: |Voids and crashes, and cells closed", line):
        print(f"REPORT: {line}")
PY
test -n "@POOL@" || python3 -B kit/outcome.py r8 | tee r8.txt
echo "STEP 4 OK"
BLOCK
```

If it stops with `less than 4 GiB of memory is free` or `SCORE AGAIN`, nothing was pushed. Every kept answer of this part is then scored again in a new session on a machine with memory free, whether or not it met the limit, and no result of this one is used or named.

It must end with `STEP 4 OK`. Compare each `RESULT` line with the `REPORT` line that starts with the same language: the second number there is the one within two rounds, and the first the one on the first answer. With a sample that is not scored the report has those lines twice: with it as passed, and as failed, which is the `RESULT` line. Stop if they differ.

# Step 5. Keep it

```bash
bash -euo pipefail <<'BLOCK'
cd /root/r8
mkdir -p out/samples
cp score.txt report.md out/
test ! -f r8.txt || cp r8.txt out/
(cd open/samples && for f in $(ls */hidden-*.json); do mkdir -p ../../out/samples/${f%/*}; cp $f ../../out/samples/$f; done)
mkdir known-values; cp kit/prompts/* known-values/
for f in set/eval/s7/programs/tasks/*/hidden.cases.json; do cp "$f" "known-values/$(echo "$f" | md5sum | cut -c1-8).json"; done
python3 -B scripts/eval/s7/programs/extract.py check out --prompts known-values --ruled open/ruled.tsv
python3 -B kit/seal.py put --key key --repo run --push @BRANCH@ end-$(($(ls run | grep -c '^end-') + 1)) out
BLOCK
```

It must end with `pushed`. The check before it refuses a result that looks like an identifier of an account, and a file that it cannot read. The result stands from here on.

# Step 6. The executors

This runs each Firth answer that passed once more, on the VM and on the reference interpreter, case by case. It changes no score. It may take minutes for an answer and more than one run for all of them, so run it in the background with a timeout of 7200000 ms. It ends by itself before that.

This is the one step that is run more than once. When it ends with `STEP 6 AGAIN`, or was cut off by the timeout before it said anything, run the same block again, and so on until it ends with `pushed`. It goes on where it stopped and compares nothing twice, and it pushes nothing before every answer is compared. Stop only if two runs one after the other say the same numbers after `COMPARED`.

```bash
bash -euo pipefail <<'BLOCK'
cd /root/r8
P=scripts/eval/s7/programs; T=set/eval/s7/programs/tasks; ALL="--plan open/run-plan.tsv --kept open/samples"
python3 -B kit/drive.py agree open/run-plan.tsv open/samples $T 6600 || { test $? = 3; echo "STEP 6 AGAIN: the time is over and not all are compared"; exit 0; }
python3 -B $P/analyse.py @POOL@ @HEADROOM@ --samples @PER_CELL@ $ALL --known kit/known.txt --manifest set/MANIFEST.sha256 --model @MODEL@ > with-executors.md
python3 -B - <<'PY'
import re
from pathlib import Path
for line in Path("with-executors.md").read_text().splitlines():
    if re.match("Executors on the passing answers|Kernel cost of a case", line):
        print(f"EXECUTORS: {line}")
PY
mkdir -p more/samples
cp with-executors.md more/
for f in open/samples/*/agree.json; do test ! -f "$f" || { s=$(basename "$(dirname "$f")"); mkdir -p more/samples/$s; cp "$f" more/samples/$s/; }; done
python3 -B scripts/eval/s7/programs/extract.py check more --prompts known-values --ruled open/ruled.tsv
python3 -B kit/seal.py put --key key --repo run --push @BRANCH@ end-$(($(ls run | grep -c '^end-') + 1)) more
BLOCK
```

The last run must end with `pushed`. If a run fails, the scores of step 5 stand: say in the report that this step failed, and quote it.

# The report

1. The `RESULT` lines, the `REPORT` lines, the `POOL` line if there is one, the `R8` lines, the `NOT SCORED` lines, and the lines that the last run of step 6 printed, with the number of its runs, and nothing about what should follow.
2. The `LOST` lines as they stand. The cause of a void or crash is the one in the committed list, with the flag of the audit behind it, and these lines hold it. Do not look for more, and open no file for it.
3. The names of the archives that you pushed, and the time each step took.
4. Anything these steps did not foresee, quoted.
