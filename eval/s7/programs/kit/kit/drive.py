#!/usr/bin/env python3
"""The mechanical steps of a session that runs authors. The driver starts the authors that this
prints, passes on its messages word for word, and stops when it prints STOP.

    drive.py setup TOOLS SCRIPTS [--built DIR]  `eval/s7` of commit SCRIPTS in /root/r8/scripts, and what `tools` does
    drive.py tools TOOLS [--built DIR]          `firth`, its VM and its library of commit TOOLS in /opt/firth-r8, built once and
                                                tried, unless the plan is all Python. Scoring runs it by itself
    drive.py limited FILE ...                   do these results hold the message of the machine's memory limit?
    drive.py agree PLAN KEPT TASKS SECONDS      in scoring: `agree` of the pinned scripts on the Firth answers that passed, for so many
                                                seconds. Run again it goes on where it stopped. It ends with 3 if some are left
    drive.py index FILE                         does the memory index name a task of the trial?
    drive.py next                               who starts now, with the text for each
    drive.py author SAMPLE AGENT-ID ...         note who writes each SAMPLE of a batch, and when
    drive.py round SAMPLE                       a notice came about its author. If a turn is over: check, run, push, and say
                                                what comes next. If a stop came between, it says so after `go-on`
    drive.py feedback SAMPLE                    the text after SEND THIS once more, if the author has not got it
    drive.py undelivered SAMPLE FILE            feedback was refused; FILE has the tool's answer word for word
    drive.py resume FILE                        in a new container: open what was pushed, and count as lost whoever was
                                                at work. FILE has what was said of the loss
    drive.py close                              the end of a session after which others follow (`part` in `run.json`)
    drive.py later                              in the session after it: open what was pushed. It counts nobody as lost, and refuses
                                                unless the last session ended with `close`
    drive.py finish                             the status of every sample, the figures, and a look at what was pushed

After a STOP or a command that failed, those from `next` to `undelivered`, `misled`, `ended`, `close` and `finish` refuse. A person
rules, and says which of these to run, `go-on` last:

    drive.py item SAMPLE                        the items that are not known, for the one who rules on them
    drive.py rule FILE                          the ruling: first line `SAMPLE kept` or `SAMPLE void`, then the reason
    drive.py allow FILE                         values that are harmless: on each line the number of a line of
                                                /root/r8/to-rule.txt and the reason
    drive.py withhold SAMPLE FILE               a value is private: what the author wrote is archived as digests
    drive.py go-on FILE                         the run goes on. FILE has the reason. It pushes what was not pushed
    drive.py ended SAMPLE FILE                  (after `go-on`) its author was killed, for the reason in FILE. The log decides: an
                                                author that ended its turn is treated as by `round`
    drive.py misled SAMPLE FILE                 (after `go-on`) its author got another text than the printed one: a void

A visible case is run only with 4 GiB of memory free. A result that holds the message of the machine's memory limit is no result: the
answer is run again, `discarded.tsv` keeps that it was, and after TRIES the run stops.

What an item is, the pinned scripts say, with the known ones in `known.txt`. This script adds one kind that is never known, to
`context-seen.json`: a line of the harness's that holds a task's name. Nothing here rules on an item by itself.

Raw logs stay in this container. All checks of a round read one copy of the log, made before its answer is run, and what
is pushed is their output, with the items that this script adds, and an extract.

`run.json` beside this file has the branch, the model and its effort, whether it is a pool, and how many authors
work at once. If it has a `part`, a session starts only the samples of one part of the plan, so many in number. What is added to the
plan belongs to the last part. After a crash by an API error, which a usage limit is, the session starts nobody else. `plan.tsv` has the samples in their order, `known.txt` the known items. A void or crash gets the next
number at the end of the plan, for the same task and language. `prompts/` has one prompt for each task and language.
"""
import argparse
import csv
import difflib
import fcntl
import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path

KIT = Path(__file__).resolve().parent
ROOT = Path(os.environ.get("R8_ROOT", "/opt/firth-r8"))
HOME = Path(os.environ.get("R8_HOME", "/root/r8"))
CWD = Path(os.environ.get("R8_CWD", "/home/user/firth"))
LOGS = Path(os.environ.get("R8_LOGS", "/root/.claude/projects"))
# Not under ROOT: the sandbox shows a program the tools, and refuses to show the tree of the scripts.
S7, SAMPLES, PROMPTS = HOME / "scripts/eval/s7", CWD / "samples", CWD / "prompts"
WAIT = int(os.environ.get("R8_WAIT", "61"))  # between two looks at a log that has a cut line, or at the free memory
MEMINFO = Path(os.environ.get("R8_MEMINFO", "/proc/meminfo"))
NEEDED, LOOKS, TRIES = 4 * 2**20, 5, 3  # KiB that must be free, the looks at that, and the runs of one answer
LIMITED = "7/8 of the memory that was free"  # what the VM says at the machine's limit, and not at the trial's
GIVES_A_TASK = "a task of the trial is named: "  # what an item of this script's own begins with, before the kind of its line
STATE = ("plan.tsv", "times.json", "ruled.tsv", "went-on.txt", "discarded.tsv", "sessions.tsv")  # what a new container needs
RUN = json.loads((KIT / "run.json").read_text())
PART = RUN.get("part", 0)  # how many samples of the plan a session has; with 0 one session has them all
FIELDS = ("sample", "task", "lang", "model", "session", "status", "cause")
LOST = ("void", "crash")
CLOSES = 3  # voids and crashes that close a cell, except in a pool
API = "API error"  # how the cause begins of a crash by a usage limit, an overload or another error of the API
IN_A_ROW = 3  # voids and crashes one after the other that stop the run: a usage limit, or a fault of our own
SCRIPTS = ("harness.py", "isolate.py", "context_seen.py", "audit_subagent.py", "task.py", "tasks.py", "mvp_tasks.py",
           "harder/author_tools.py", "programs/programs.py", "programs/audit.py", "programs/analyse.py", "programs/extract.py",
           "runs/2026-09-29-locals-guide/arm-a/prompt-firth.md", "runs/2026-09-29-locals-guide/arm-b-paragraph.md")
START = """You are the author in a programming evaluation. Use only two tools: Read, to read the file {prompt}, \
and Write, to write your answer to {here}/answer-1.md. Do not read, list or search any other file, run no commands, \
and do not use the internet. Read the prompt file (in chunks if it is long), follow its instructions, and write your \
answer in the format it asks for to that one answer file. Write the answer file once, when it is complete. Then stop \
and reply "done"."""
FEEDBACK = """Feedback round 1 of 1: read {here}/repair-1.md, which shows how your program did on the cases you were \
shown. Write your whole program again, corrected and in the same format as before, to {here}/answer-2.md. The same \
rules apply: only those two tools, no other files, no commands. Write the answer file once, when it is complete. Then \
reply "done"."""


def stop(text: str):
    names = "|".join((KIT / "names.txt").read_text().split())
    print("STOP: " + re.sub(rf"(?<![A-Za-z])(?:{names})(?![A-Za-z])", "TASK", text, flags=re.I))
    raise SystemExit(1)


def once(key: str, text: str) -> None:
    """Stop for TEXT, but not again for the same KEY after `go-on`."""
    if first_time(key):
        stop(text)


def first_time(key: str) -> bool:
    said = HOME / "said.txt"
    if key in said.read_text().split("\n"):
        return False
    with said.open("a") as f:
        f.write(f"{key}\n")
    return True


def save(path: Path, text: str) -> None:
    """All of TEXT or, on a full disk, what was there before."""
    new = path.with_name(path.name + ".new")
    new.write_text(text)
    new.replace(path)


def run(*args, cwd=None, seconds=7000) -> subprocess.CompletedProcess:
    return subprocess.run([str(a) for a in args], cwd=cwd, capture_output=True, text=True, timeout=seconds)


def need(*args, cwd=None) -> str:
    p = run(*args, cwd=cwd)
    if p.returncode:
        stop(f"{' '.join(str(a) for a in args)[:200]} ended with {p.returncode}: {(p.stderr or p.stdout)[-1500:]}")
    return p.stdout


def script(name: str, *args) -> list:
    return [sys.executable, "-B", S7 / name, *args]


def programs(*args) -> list:
    return script("programs/programs.py", "--toolchain", ROOT, *args)


def ids() -> dict[str, str]:
    f = HOME / "ids.txt"
    return dict(line.split() for line in f.read_text().splitlines()) if f.is_file() else {}


def raw(agent: str) -> Path:
    """The author's raw log. Its `.meta.json` lies beside it."""
    found = [f for f in LOGS.rglob(f"agent-{agent}.jsonl") if f.with_name(f"agent-{agent}.meta.json").is_file()]
    if len(found) != 1:
        stop(f"{len(found)} logs of agent {agent} under {LOGS}")
    return found[0]


def events(log: Path) -> list[dict]:
    return [json.loads(line) for line in log.read_text().split("\n") if line.strip()]


def of_the_trial(name: str):
    """A module of the pinned scripts."""
    if str(S7) not in sys.path:
        sys.path[:0] = [str(S7), str(S7 / "programs")]
    return __import__(name)


def now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def load(path: Path) -> dict:
    return json.loads(path.read_text()) if path.is_file() else {}


# The plan

def plan() -> list[dict]:
    live = HOME / "plan.tsv"
    with (live if live.is_file() else KIT / "plan.tsv").open(newline="") as f:
        return list(csv.DictReader(f, delimiter="\t"))


def write_plan(rows: list[dict], to: Path) -> None:
    text = io.StringIO()
    out = csv.DictWriter(text, FIELDS, delimiter="\t", lineterminator="\n")
    out.writeheader()
    out.writerows(rows)
    save(to, text.getvalue())


def row(sample: str) -> dict:
    return next(r for r in plan() if r["sample"] == sample)


def planned() -> list[dict]:
    """The plan as the kit has it, before anything was added."""
    with (KIT / "plan.tsv").open(newline="") as f:
        return list(csv.DictReader(f, delimiter="\t"))


def part_of(sample: str) -> int:
    """The part, from 1 on, that SAMPLE belongs to. What was added to the plan belongs to the last one."""
    return min((int(sample[3:]) - 1) // PART + 1, max(len(planned()) // PART, 1)) if PART else 1


def my_part(phases: dict[str, str]) -> int:
    """The part of this session: that of its first author, or before it the first part that is not over."""
    return part_of(next(iter(mine()), None) or next(s for s, p in phases.items() if p != "over"))


def sessions() -> list[list[str]]:
    """What `sessions.tsv` says of each session: `began` or `ended` or `lost`, its part and the time."""
    return [line.split("\t") for line in (HOME / "sessions.tsv").read_text().splitlines()]


def in_session(what: str, part: int, more: str = "") -> None:
    with (HOME / "sessions.tsv").open("a") as f:
        f.write("\t".join((what, str(part), now(), *([more] if more else []))) + "\n")


def sound() -> None:
    """The plan is the kit's, and after it each lost sample's replacement, for the same task and language."""
    rows, first = plan(), planned()
    cell = lambda r: (r["sample"], r["task"], r["lang"], r["model"])
    if list(map(cell, rows[:len(first)])) != list(map(cell, first)):
        stop("the plan is not the kit's")
    given = set()
    for n, r in enumerate(rows[len(first):], len(first)):
        of = next((q for q in rows[:n] if r["cause"] == f"for {q['sample']}"), None)
        if not of or of["sample"] in given or r["sample"] != f"r8-{n + 1:03}" or cell(r)[1:] != cell(of)[1:]:
            stop(f"{r['sample']} is no replacement of one lost sample, for its task and language")
        given.add(of["sample"])


def placed() -> None:
    """Every sample was started once, by a session of its own part."""
    begun, times = [s for s in sessions() if s[0] == "began"], load(HOME / "times.json")
    for r in plan():
        at = times[r["sample"]]["started"]
        if (of := next((int(s[1]) for s in reversed(begun) if s[2] <= at), None)) != part_of(r["sample"]):
            stop(f"{r['sample']} was started by a session of part {of}, and belongs to part {part_of(r['sample'])}")


def verdict(sample: str) -> tuple[str, str]:
    """`kept`, `void` or `crash` with its cause, or `open` with what is missing, as scoring will see it."""
    # The whole plan, since an author is compared with the first one.
    out = need(*programs("statuses", "--plan", HOME / "plan.tsv", "--kept", SAMPLES, "--known", KIT / "known.txt"))
    return next((status, cause) for name, status, cause in (line.split("\t") for line in out.splitlines()) if name == sample)


def mine() -> list[str]:
    """The samples of this session, in the order of their start."""
    return [s for s, agent in ids().items() if agent != f"gone-{s}"]


def phase(sample: str) -> str:
    here = SAMPLES / sample
    if any((here / name).is_file() for name in ("lost.json", "cut-log.json", "undelivered-2.json", "killed.json", "other-message.json")):
        return "over"
    if sample not in ids():
        return "waiting"
    if not (first := load(here / "results-1.json")):
        return "round 1"
    if first["passed"] or (here / "results-2.json").is_file():
        return "over"
    # `round` writes the checks of a second round before its results. If it stops between them, their verdict is no end: the round is still to be archived.
    if len(load(here / "log.json").get("rounds", [])) < 2 and verdict(sample)[0] in LOST:
        return "over"
    return "round 2"


def lost_in_cell(r: dict) -> int:
    cell = [q["sample"] for q in plan() if all(q[k] == r[k] for k in ("task", "lang", "model"))]
    return sum(phase(s) == "over" and verdict(s)[0] in LOST for s in cell)


def replace(sample: str) -> str:
    """Give the task of a lost sample the next number, at the end of the plan, unless its cell is closed."""
    rows, r = plan(), row(sample)
    if any(q["cause"] == f"for {sample}" for q in rows):
        return f"{sample} has its replacement already."
    # What the plan holds already still runs, since the numbers have no gap.
    if not RUN["pool"] and lost_in_cell(r) >= CLOSES:
        return f"{sample} gets no replacement: its task and language have lost {CLOSES} samples, so that cell is closed."
    new = f"r8-{len(rows) + 1:03}"
    write_plan([*rows, {**r, "sample": new, "session": rows[-1]["session"], "status": "", "cause": f"for {sample}"}], HOME / "plan.tsv")
    place(new)
    return f"{new} takes its place at the end of the plan."


def place(sample: str) -> None:
    """The directory and the prompt of a sample of the plan."""
    (SAMPLES / sample).mkdir(exist_ok=True)
    r = row(sample)
    shutil.copy(KIT / f"prompts/{r['task']}-{r['lang']}.md", PROMPTS / f"{sample}.md")


# The steps

def tools(commit: str, built: Path | None) -> None:
    """The tools that every Firth answer of this container is checked, built and run with. A tool that does not work here shows now
    and not at the first answer."""
    if all(r["lang"] != "firth" for r in plan()):
        print("no program in Firth: no tools are built")
        return
    if ROOT.exists():
        stop(f"{ROOT} is there already")
    if not built and (missing := [name for name in ("lake", "cargo") if not shutil.which(name)]):
        stop(f"{' and '.join(missing)} cannot be found, and the plan has programs in Firth")
    with tempfile.TemporaryDirectory(dir=HOME) as d:
        tree = Path(d) / "tree"
        need("git", "worktree", "add", "--detach", tree, commit, cwd=CWD)
        try:
            if not built:
                need("lake", "build", "firth", cwd=tree)
                need("cargo", "build", "--release", "--locked", cwd=tree / "src/runtime/vm")
            for f in (".lake/build/bin/firth", "src/runtime/vm/target/release/firth-vm"):
                (ROOT / f).parent.mkdir(parents=True)
                shutil.copy2((built or tree) / f, ROOT / f)
            shutil.copytree(tree / "stdlib", ROOT / "stdlib")
        finally:
            need("git", "worktree", "remove", "--force", tree, cwd=CWD)
    trial = of_the_trial("programs")
    chain = trial.Toolchain(ROOT)
    if LIMITED.encode() not in chain.vm.read_bytes():
        stop(f"the VM of {commit} does not know the message of the machine's memory limit, so a result that met it could not be told")
    memory("a known good program")
    try:
        trial.preflight("firth", chain)
    except trial.harness.ToolchainError as e:
        stop(f"the tools of {commit} do not work here: {e}")
    print(f"the tools of {commit[:12]} run a known good program: "
          + ", ".join(f"{Path(f).name} {sha[:12]}" for f, sha in chain.hashes().items() if not f.startswith("stdlib")))


def setup(commit: str, scripts: str, built: Path | None) -> None:
    if S7.exists():
        stop(f"{S7} is there already")
    if there := sorted(p.name for p in CWD.iterdir() if p.name not in (".git", ".claude", "lean-toolchain")):
        stop(f"the authors' directory holds {', '.join(there)}")
    for name in SCRIPTS:
        (S7 / name).parent.mkdir(parents=True, exist_ok=True)
        (S7 / name).write_text(need("git", "show", f"{scripts}:eval/s7/{name}", cwd=CWD))
    tools(commit, built)
    # A sub-agent's context holds a git status, which would show both directories.
    with (CWD / ".git/info/exclude").open("a") as f:
        f.write("/samples/\n/prompts/\n")
    SAMPLES.mkdir()
    PROMPTS.mkdir()
    write_plan(plan(), HOME / "plan.tsv")
    save(HOME / "times.json", "{}\n")
    for name in ("ruled.tsv", "went-on.txt", "discarded.tsv", "sessions.tsv", "said.txt"):
        (HOME / name).touch()
    for r in plan():
        place(r["sample"])
    if status := need("git", "status", "--porcelain", cwd=CWD):
        stop(f"git status would show the authors: {status}")
    print(f"ready: {len(plan())} samples, {RUN['at_once']} at a time")


def named(text: str) -> tuple[list[str], list[str]]:
    """The lines of TEXT that hold a task's name: the coined names, and those that are ordinary words."""
    coined, ordinary = (KIT / "names.txt").read_text().split("\n\n")
    return tuple([line.strip()[:300] for line in text.splitlines() if re.search(
        rf"(?<![A-Za-z])(?:{'|'.join(names.split())})(?![A-Za-z])", line, re.I)] for names in (coined, ordinary))


def gives_a_task(log: Path, seen: list[dict]) -> list[dict]:
    """Each line of the harness's that holds a coined name of a task, the sample's own or another, as an item for `context-seen.json`, unless
    the line is an item to rule on already by what is SEEN. A name that is an ordinary word is not looked for: the harness uses such words."""
    known = (KIT / "known.txt").read_text().split()
    ruled = {i["line"] for i in seen if i["kind"] not in known}
    trial, coined = of_the_trial("programs"), (KIT / "names.txt").read_text().split("\n\n")[0].split()
    out, pattern = [], rf"(?<![A-Za-z])(?:{'|'.join(map(re.escape, coined))})(?![A-Za-z])"
    for n, e in enumerate(events(log), 1):
        texts = trial.strings(trial.of_the_harness(e))
        if coined and n not in ruled and any(re.search(pattern, trial.plain(t), re.I) for t in texts):
            kind = str((e.get("attachment") or {}).get("type") or e.get("type"))
            out.append({"line": n, "at": e.get("timestamp"), "kind": GIVES_A_TASK + (kind if re.fullmatch(r"[\w-]{1,40}", kind) else "other"),
                        "chars": sum(map(len, texts))})
    return out


def index(file: Path) -> None:
    text = file.read_text()
    if not text.strip():
        stop(f"{file} is empty: write every line of the memory index to it, or the words `no index`")
    coined, ordinary = named(text)
    for line in ordinary:
        print(f"READ THIS LINE, it holds an ordinary word that is also a task's name: {line}")
    if coined:
        stop(f"a note names a task of the trial, in {len(coined)} lines")
    print("no note names a task of the trial")


def wrong_author(sample: str, log: Path) -> list[str]:
    """What the next author would show too, so that the run must stop."""
    said = [e for e in events(log) if e.get("type") == "assistant" and (e.get("message") or {}).get("model") != "<synthetic>"]
    models, efforts = {(e.get("message") or {}).get("model") for e in said}, {e.get("effort") for e in said}
    meta, out = load(log.with_name(f"{log.stem}.meta.json")), []
    if models - {RUN["model"]}:
        out.append(f"model {sorted(map(str, models))}, not {RUN['model']}")
    # Haiku 4.5 has no effort setting: `run.json` has null for it, and then log and meta file must name none.
    if efforts - {RUN["effort"]} or RUN["effort"] is None and meta.get("effort") is not None:
        out.append(f"effort {sorted(map(str, efforts | {meta.get('effort')}))}, not {RUN['effort']}")
    tools = run(*script("harder/author_tools.py", "--logs", log.parent, "--probe", log.stem.removeprefix("agent-"), "--cwd", CWD))
    if tools.returncode:
        out.append(f"author_tools.py: {(tools.stdout + tools.stderr)[-600:]}")
    others = named(re.sub(rf"(?<![A-Za-z]){row(sample)['task']}(?![A-Za-z])", "", log.read_text(), flags=re.I))[0]
    if others:
        out.append(f"its log names another task of the trial, in {len(others)} lines")
    if project := [f["path"] for e in events(log) for f in (e.get("attachment") or {}).get("files", [])
                   if isinstance(f, dict) and re.search(r"(AGENTS|CLAUDE)[^/]*\.md$", str(f.get("path")))]:
        out.append(f"project files in its context: {project}")
    return out


def keep(sample: str, to: Path) -> None:
    """The files of SAMPLE as they are archived. What a withheld author wrote is there as digests."""
    shutil.copytree(SAMPLES / sample, to)
    if not (reason := load(HOME / "withheld.json").get(sample)):
        return
    digest = lambda x: {"sha256": hashlib.sha256((x if isinstance(x, str) else json.dumps(x, sort_keys=True)).encode()).hexdigest()}
    files = {}
    for f in sorted(to.iterdir()):
        if re.match("answer-|solutions-|repair-", f.name):
            files[f.name] = digest(f.read_text())
            f.unlink()
        elif re.match("results-|transcript", f.name):
            data = load(f)
            data.update({k: digest(data[k]) for k in ("said",) if data.get(k)})
            for c in data.get("cases", []):
                c["got"] = digest(c["got"])
            for c in data.get("tool_calls", []):
                c.update({k: digest(c[k]) for k in ("input",) if k in c})
            f.write_text(json.dumps(data, indent=1) + "\n")
    (to / "withheld.json").write_text(json.dumps({"reason": reason, "files": files}, indent=1) + "\n")


def refused(what: str, args: list) -> None:
    """`extract.py` found private values: number them for the ruling. They stay in a file here."""
    out = [(p := run(*args, *more)).stdout + p.stderr for more in ((), ("--show",))]
    lines = [[x for x in text.splitlines() if re.match(r"  \S|[^ ]*: ", x)] for text in out]
    values = [re.sub(r"^(?:  |[^ ]*: (?:UUID|id|agent id|key|bearer token|private path|address|text under too many escapes) )", "", x) for x in lines[1]]
    if not values or len(values) != len(lines[0]) or any(": refused: " in x for x in lines[0]):
        stop(f"{what}: {out[0][-1500:]}")
    (HOME / "to-rule.txt").write_text("".join(f"{v}\n" for v in values))
    stop(f"{what} holds what looks private, so nothing was pushed. The values are the lines of {HOME / 'to-rule.txt'}:\n"
         + "\n".join(f"{n}: {x.strip()}" for n, x in enumerate(lines[0], 1)))


def push(name: str, sample: str | None = None, undo=lambda: None, more: dict[str, Path] = {}) -> None:
    """SAMPLE and the state that a new container needs, in one encrypted archive. When nothing was committed, UNDO. When it was, all
    stays as it is, and `go-on` pushes it."""
    committed = lambda: not run("git", "cat-file", "-e", f"HEAD:{name}.enc", cwd=HOME / "run").returncode
    try:
        with tempfile.TemporaryDirectory(dir=HOME) as d:
            for f in STATE:
                shutil.copy(HOME / f, d)
            for to, source in more.items():
                shutil.copy(source, Path(d) / to)
            if sample:
                keep(sample, Path(d) / "samples" / sample)
            check = script("programs/extract.py", "check", d, "--prompts", KIT / "prompts", "--ruled", HOME / "ruled.tsv")
            if run(*check).returncode:
                refused(name, check)
            print(need(sys.executable, "-B", KIT / "seal.py", "put", "--key", HOME / "key", "--repo", HOME / "run",
                       "--push", RUN["branch"], name, d).strip())
    except BaseException:
        if not committed():
            run("git", "reset", "-q", "--hard", cwd=HOME / "run")
            undo()
        raise


def block() -> str:
    return f"block-{len(list((HOME / 'run').glob('block-*.enc'))) + 1}"


def note(sample: str, what: str) -> None:
    """When SAMPLE was `started`, or `over`."""
    times = load(HOME / "times.json")
    times.setdefault(sample, {})[what] = now()
    save(HOME / "times.json", json.dumps(times, indent=1) + "\n")


def start(sample: str) -> str:
    return START.format(prompt=PROMPTS / f"{sample}.md", here=SAMPLES / sample)


def author(pairs: list[str]) -> None:
    batch = list(zip(pairs[::2], pairs[1::2]))
    known = ids()
    if len(pairs) % 2 or any(s not in {r["sample"] for r in plan()} or s in known or a in known.values() for s, a in batch):
        stop("each sample needs an id, a sample of the plan and one that is not noted already")
    if PART:
        phases = {r["sample"]: phase(r["sample"]) for r in plan()}
        part, given = my_part(phases), HOME / "given.txt"
        for s, _ in batch:
            if part_of(s) != part:
                stop(f"{s} belongs to part {part_of(s)}, and this session has part {part}")
            if s not in (given.read_text().split() if given.is_file() else ()):
                stop(f"{s} was started, and `next` did not give it out")
        if not mine():
            in_session("began", part)
    # All of them before anything can fail: they are at work.
    noted = lambda pairs: save(HOME / "ids.txt", "".join(f"{s} {a}\n" for s, a in [*known.items(), *pairs]))
    noted(batch)
    for sample, _ in batch:
        note(sample, "started")
    # So that a lost container leaves behind who was at work.
    push(block())
    for wait in range(30):  # the harness's own descriptions say who is who
        names = {str(load(f).get("description")).removeprefix("author "): a for _, a in batch for f in LOGS.rglob(f"agent-{a}.meta.json")}
        if len(names) == len(batch):
            break
        time.sleep(WAIT / 60)
    if names != dict(batch) and set(names) == {s for s, _ in batch}:
        batch = [(s, names[s]) for s, _ in batch]
        noted(batch)
        print("the ids came in another order, and are noted by the authors' descriptions")
    wrong = []
    for sample, agent in batch:
        for wait in range(30):
            logs = list(LOGS.rglob(f"agent-{agent}.jsonl"))
            meta = load(logs[0].with_name(f"agent-{agent}.meta.json")) if logs else {}
            told = [t.strip() for e in whole_events(logs[0]) if e.get("type") == "user" and isinstance(e.get("message"), dict) for t in of_the_trial("context_seen").texts(e["message"])] if logs else []
            if meta and start(sample) in told:
                break
            time.sleep(WAIT / 60)
        if meta.get("description") != f"author {sample}" or start(sample) not in told:
            wrong.append(f"the log of {sample} shows another description or another first message than `next` gave")
        print(f"{sample} is noted")
    if wrong:
        stop("; ".join(wrong))


def whole_events(log: Path) -> list[dict]:
    """Those of a log that is still being written."""
    out = []
    for line in log.read_text().split("\n"):
        try:
            out += [json.loads(line)] if line.strip() else []
        except ValueError:
            pass
    return out


def first_seen() -> str | None:
    """The first author of this session, which is its probe. One that crashed has shown nothing."""
    return next((s for s in mine() if (SAMPLES / s / "results-1.json").is_file() and verdict(s)[0] != "crash"), None)


def first_logged() -> str | None:
    """The first sample of the plan whose log's record has a list of tools, with which the others are compared."""
    return next((r["sample"] for r in plan() if load(SAMPLES / r["sample"] / "log.json").get("shown", {}).get("list of tools")), None)


def seen_now(log: Path) -> dict:
    return {"at": now(), "raw": {"sha256": hashlib.sha256(log.read_bytes()).hexdigest(), "bytes": log.stat().st_size}}


def look() -> None:
    """Note when each author's log was first seen as it is now. `ended` needs an hour without a change."""
    looks = load(HOME / "looks.json")
    for sample in mine():
        for log in LOGS.rglob(f"agent-{ids()[sample]}.jsonl"):
            if (new := seen_now(log))["raw"] != looks.get(sample, {}).get("raw"):
                looks[sample] = new
    save(HOME / "looks.json", json.dumps(looks, indent=1) + "\n")


def who_next() -> None:
    look()
    if not ids() and list((HOME / "run").glob("block-*.enc")):
        stop("an earlier session has begun this run: `resume` comes first")
    sound()
    # A run that was stopped may have left a lost sample without its replacement.
    for sample in ids():
        if phase(sample) == "over" and verdict(sample)[0] in LOST:
            replace(sample)
    if PART and mine() and sessions()[-1][0] == "ended":
        stop("this session has ended with `close`, and starts nobody else")
    rows = plan()
    phases = {r["sample"]: phase(r["sample"]) for r in rows}
    working = [s for s, p in phases.items() if p.startswith("round")]
    waiting = [r["sample"] for r in rows if phases[r["sample"]] == "waiting"]
    if gone := set(working) - set(mine()):
        stop(f"{', '.join(sorted(gone))}: at work in a container that was lost. Run `resume` again")
    more = bool(waiting)
    if PART and waiting:
        part, limit = my_part(phases), met_limit()
        waiting = [] if limit else [s for s in waiting if part_of(s) == part]
    given = HOME / "given.txt"
    if out := sorted(set(given.read_text().split() if given.is_file() else ()) & set(waiting)):
        stop(f"{', '.join(out)}: given out before, and no author is noted")
    # The first author works alone up to its first hand-back.
    places = max((RUN["at_once"] if first_seen() else 1) - len(working), 0)
    given.write_text(" ".join(waiting[:places]))
    for sample in waiting[:places]:
        print(f'START {sample}, with the description "author {sample}" and this text:\n{start(sample)}\n')
    if waiting[:places]:
        return
    if working:
        print(f"WAIT for {', '.join(working)}. {len(waiting)} samples are still to start.")
    elif more:
        print(f"THIS SESSION IS OVER: {f'{limit} met an error of the API' if limit else f'part {part} is over'}. Go on with `close`.")
    else:
        print("EVERY SAMPLE IS OVER. Go on with `finish`.")


def met_limit() -> str | None:
    """The first author of this session that crashed by an error of the API. A usage limit is one, and would cut off the next authors too."""
    return next((s for s in mine() if phase(s) == "over" and (v := verdict(s))[0] == "crash" and v[1].startswith(API)), None)


def ended(sample: str) -> None:
    status, cause = verdict(sample)
    print(f"{sample} is over: {f'to be ruled on, run `item {sample}`' if status == 'open' else status}{f' ({cause})' if cause else ''}. "
          "Send its author nothing.")
    if status in LOST:
        print(replace(sample))
        times = load(HOME / "times.json")
        last = sorted((s for s in times if "over" in times[s]), key=lambda s: times[s]["over"])[-IN_A_ROW:]
        if len(last) == IN_A_ROW and all(verdict(s)[0] in LOST for s in last):
            if not (PART and met_limit()):  # then nobody else starts anyway, and those at work are to finish
                stop(f"the last {IN_A_ROW} samples that ended were lost")
            print(f"NOTE: the last {IN_A_ROW} samples that ended were lost")


def copy_of(sample: str, n: int) -> Path:
    """A copy of the author's raw log. All checks of a round read one copy, made before its answer is run."""
    log, to = raw(ids()[sample]), HOME / f"logs/{sample}-{n}"
    to.mkdir(parents=True, exist_ok=True)
    shutil.copy(log.with_name(f"{log.stem}.meta.json"), to)
    return Path(shutil.copy(log, to))


def cut(sample: str, n: int, log: Path) -> bool:
    """Whether the log has a cut line, by two looks. Then no check can read it, the answer is not run, and the sample is a crash."""
    look, file = script("programs/extract.py", "cut", log), HOME / "cut.json"
    for again in ((), ("--first", file)):
        p = run(*look, *again)
        if p.returncode and "can be read" in p.stderr:
            return False
        if p.returncode:
            stop(f"{sample}: {p.stderr[-300:]}")
        file.write_text(p.stdout)
        if not again:
            time.sleep(WAIT)
            copy_of(sample, n)
    if load(file)["round"] != n:
        stop(f"the log of {sample} has a cut line, and shows {load(file)['round']} messages of this evaluation, not {n}")
    lose(sample, "cut-log.json", load(file))
    return True


def lose(sample: str, name: str, why) -> None:
    file = SAMPLES / sample / name
    file.write_text(json.dumps(why, indent=1) + "\n")
    times = (HOME / "times.json").read_text()
    note(sample, "over")
    push(f"{sample}-lost", sample, lambda: (file.unlink(), save(HOME / "times.json", times)))


def rounds_of(sample: str, log: Path) -> dict:
    return json.loads(need(*programs("log", log, "--prompt", PROMPTS / f"{sample}.md", "--sample", sample, "--task", row(sample)["task"],
                                     "--ids", HOME / "ids.txt")))


def still_at_work(sample: str, n: int, log: Path) -> bool:
    """Whether the author's turn of round N goes on, as `log.json` will say it. A message of the driver that is not known by its first
    words stops the run."""
    seen, evs = of_the_trial("context_seen"), events(log)
    text = lambda e: "\n".join(seen.texts(e.get("message") or {})) if isinstance(e.get("message"), dict) else ""
    ours = [i for i, e in enumerate(evs) if e.get("type") == "user" and text(e).startswith(seen.OURS)]
    hand = lambda e: any(isinstance(b, dict) and b.get("name") == "SubagentHandback" for b in e["message"].get("content") or [])
    ends = lambda e: hand(e) or e.get("isApiErrorMessage") or e["message"].get("stop_reason") not in of_the_trial("programs").OPEN
    first_end = min((i for i, e in enumerate(evs) if e.get("type") == "assistant" and ends(e)), default=len(evs))
    strange = [t for i, e in enumerate(evs) if e.get("type") == "user" and i > first_end and i not in ours
               and (t := text(e)) and seen.kind(e, t) == "other"]
    if len(ours) == n - 1 and n == 2 and not strange:
        return True  # the feedback has not arrived
    if len(ours) != n:
        for t in strange:
            print(f"a message to the author began: {t[:60]!r}")
        stop(f"the log of {sample} does not show {n} messages of this evaluation: the opening words may have changed")
    said, after = rounds_of(sample, log), [e for e in evs[ours[-1]:] if e.get("type") == "assistant"]
    if after and said["rounds"][-1]["ending"] != "handed back" and (
            after[-1].get("error") == "max_output_tokens" or after[-1]["message"].get("stop_reason") == "max_tokens"):
        size = log.stat().st_size  # the harness may let it go on by itself
        time.sleep(WAIT)
        if copy_of(sample, n).stat().st_size != size:
            return True
    return said["open"]


def left_over() -> list[str]:
    """Programs of a sandbox that should be gone. One command runs at a time, so any sandbox is an earlier one's."""
    users, out = of_the_trial("isolate").AUTHOR_UIDS, []
    for p in Path("/proc").iterdir():
        try:
            if p.name.isdigit() and p.stat().st_uid in users and not re.search(r"^State:\s+Z", (p / "status").read_text(), re.M):
                out.append(p.name)
        except OSError:
            pass
    return sorted(out, key=int)


def memory(what: str) -> None:
    """Go on when 4 GiB are free. The sandbox of a Firth program may take 1 GiB, or 7/8 of what is free if that is less."""
    for look in range(LOOKS):
        free = int(re.search(r"^MemAvailable:\s*([0-9]+) kB", MEMINFO.read_text(), re.M)[1])
        if free >= NEEDED:
            return
        if look < LOOKS - 1:
            time.sleep(WAIT)
    stop(f"less than 4 GiB of memory is free ({free // 1024} MiB), at {LOOKS} looks, so {what} was not run")


def met(results: dict) -> bool:
    """Whether a case of these results met the machine's memory limit, or may have. The VM says which limit it was at the very end of the
    standard error. Where the pinned scripts kept only the start of a long one, that is not known, and then the result is not taken."""
    cut = lambda err: isinstance(err, dict) and "first" in err and "last" not in err
    return limited(results) or results["lang"] == "firth" and any(c["cause"] == "memory" and cut(c["got"]["stderr"]) for c in results["cases"])


def limited(x) -> bool:
    """Whether a value of a results file holds the message of the machine's memory limit, also in a text that is no UTF-8."""
    if isinstance(x, dict):
        return LIMITED.encode() in bytes(x["bytes"]) if set(x) == {"bytes"} else any(map(limited, x.values()))
    return any(map(limited, x)) if isinstance(x, list) else LIMITED in str(x)


def looked(files: list[Path]) -> None:
    if gone := [f for f in files if met(load(f))]:
        stop(f"SCORE AGAIN: a program met the machine's memory limit, or may have, in {len(gone)} results")
    print(f"none of {len(files)} results met the machine's memory limit")


class Over(Exception):
    """The time of a comparison is over."""


def agree(plan: Path, kept: Path, tasks: Path, seconds: int) -> None:
    """The pinned `agree_all`, with the verdict on each case kept in a file of its own as soon as it is there. A case that has one is never
    compared again, also after this command was killed. No case is begun when SECONDS are over; one takes two minutes at most."""
    trial, done, ends, whole = of_the_trial("programs"), HOME / "compared", time.monotonic() + seconds, []
    done.mkdir(exist_ok=True)
    pinned = trial.agree

    def goes_on(source: str, cases: Path, chain) -> list[dict]:
        out = []
        for case in json.loads(cases.read_text())["cases"]:
            verdict = done / (hashlib.sha256(json.dumps([source, case]).encode()).hexdigest() + ".json")
            if not verdict.is_file():
                if time.monotonic() >= ends:
                    raise Over
                with tempfile.TemporaryDirectory(dir=HOME) as d:
                    (one := Path(d) / "one.json").write_text(json.dumps({"cases": [case]}))
                    save(verdict, json.dumps(pinned(source, one, chain)))
            out += json.loads(verdict.read_text())
        whole.append(source)
        return out
    trial.agree = goes_on
    passed = sum(r["lang"] == "firth" and r["status"] == "kept" and any(load(kept / r["sample"] / f"hidden-{n}.json").get("passed") for n in (1, 2))
                 for r in trial.read_plan(plan))
    try:
        trial.agree_all(plan, kept, tasks, trial.Toolchain(ROOT))
    except Over:
        pass
    print(f"COMPARED: {len(whole)} of {passed} answers, {len(list(done.glob('*.json')))} cases")
    if len(whole) < passed:
        raise SystemExit(3)


def visible(sample: str, n: int) -> str:
    """The results of answer N on the visible cases, from a run with memory free. One that met the machine's limit is not kept."""
    r = row(sample)
    for again in range(TRIES):
        memory(f"answer {n} of {sample}")
        text = need(*programs("run", SAMPLES / sample / f"solutions-{n}.json", "--task", KIT / "tasks" / r["task"], "--lang", r["lang"]))
        if not met(json.loads(text)):
            return text
        with (HOME / "discarded.tsv").open("a") as f:
            f.write(f"{now()}\t{sample}\t{n}\ta case met the machine's memory limit, or may have\n")
    stop(f"answer {n} of {sample} met the machine's memory limit, or may have, in {TRIES} runs, so it has no result. Its author is told nothing")


def turn(sample: str, killed: dict | None = None) -> None:
    """What a turn that is over brings. KILLED is what `killed.json` will hold, if the author did not end it."""
    look()
    here, was = SAMPLES / sample, phase(sample)
    if was == "waiting":
        stop(f"{sample} has no author yet")
    done = max((n for n in (1, 2) if (here / f"results-{n}.json").is_file()), default=0)
    if done and f"{sample} {done} said" not in (HOME / "said.txt").read_text().split("\n"):
        return what_next(sample, done)  # a stop came between the push and what was to be said
    if was == "over":
        print(f"NOTHING NEW: {sample} is over")
        return
    n = int(was[-1])
    prompt, r, log = PROMPTS / f"{sample}.md", row(sample), copy_of(sample, n)
    if not os.environ.get("R8_SHARED") and (pids := left_over()):
        stop(f"programs of an earlier sandbox still run and would slow this one: {', '.join(pids)}")
    if cut(sample, n, log):
        return ended(sample)
    if not killed and still_at_work(sample, n, log):
        print(f"NOT OVER: {sample} is still at work, wait for its next notice"
              + (f". If you have not sent it its feedback, run `feedback {sample}`" if n == 2 else ""))
        return
    lang = ("--lang", r["lang"])
    (here / "log.json").write_text(json.dumps(rounds_of(sample, log), indent=1) + "\n")
    earlier = ("--after", here / "solutions-1.json") if n == 2 else ()
    (here / f"solutions-{n}.json").write_text(need(*programs("take", here / f"answer-{n}.md", *earlier)))
    sent = HOME / "sent.json"
    sent.write_text(json.dumps([start(sample), FEEDBACK.format(here=here)][:n]))
    # The first two end with 1 when they flag something, and then the sample is void. Without their JSON they have not finished.
    for name, args in (("transcript", ("programs/audit.py", log, "--prompt", prompt, "--dir", here, "--rounds", 1, *lang)),
                       ("context-seen", ("context_seen.py", log, "--sample", sample, "--no-excerpt")),
                       ("extract", ("programs/extract.py", "make", log, "--dir", here, "--cwd", CWD, "--prompt", prompt, "--sent", sent, "--ruled",
                                    HOME / "ruled.tsv", *(("--no-text",) if sample in load(HOME / "withheld.json") else ())))):
        p = run(*script(*args))
        if not p.stdout.lstrip().startswith("{"):
            if "also stand in" in p.stderr:
                refused(f"what {sample} wrote", script(*args))
            stop(f"{args[0]} did not finish on {sample}: {p.stderr[-800:]}")
        if name == "context-seen" and (more := gives_a_task(log, (seen := json.loads(p.stdout))["injected"])):
            p.stdout = json.dumps({**seen, "injected": seen["injected"] + more}, indent=1) + "\n"
        (here / f"{name}.json").write_text(p.stdout)
    if killed and not load(here / "log.json")["rounds"][-1]["complete"]:
        lose(sample, "killed.json", killed)
        return ended(sample)
    results, times = visible(sample, n), (HOME / "times.json").read_text()
    (here / f"results-{n}.json").write_text(results)  # last, since from here on this turn is done
    if phase(sample) == "round 2":
        (here / "repair-1.md").write_text(need(*programs("repair", here / "solutions-1.json", here / "results-1.json", *lang)))
    else:
        note(sample, "over")

    def undo() -> None:
        (here / f"results-{n}.json").unlink()
        save(HOME / "times.json", times)
        if n == 1:  # the audit asks about feedback that is there and was not sent
            (here / "repair-1.md").unlink(missing_ok=True)
    push(f"{sample}-round-{n}", sample, undo)
    what_next(sample, n)


def what_next(sample: str, n: int) -> None:
    """What the driver is to be told of a round that is archived. After a stop and `go-on`, `round` comes here again."""
    here = SAMPLES / sample
    results, said = load(here / f"results-{n}.json"), load(here / "log.json")
    shown, total = said["prompt_lines"]
    print(f"{sample} round {n}: {said['rounds'][n - 1]['ending']}, {sum(c['ok'] for c in results['cases'])} of {len(results['cases'])} "
          f"visible cases right, {shown} of {total} prompt lines read")
    if (one := first_logged()) and one != sample:
        for what, of in (("version of the harness", lambda x: x["harness"]), ("system prompt", lambda x: x["shown"]["system prompt"])):
            if of(said) != of(load(SAMPLES / one / "log.json")):
                print(f"NOTE: another {what} than for {one}")
    wrong, (status, cause) = wrong_author(sample, copied(sample, n)), verdict(sample)
    # What the first author of a session shows, a server that names a language for one, all the others would show.
    if n == 1 and sample == first_seen() and (status == "void" or status == "open" and "no feedback round" not in cause):
        wrong.append(f"the first author of this session is {status}: {cause}")
    if n == 1 and sample == first_seen() and said["advisor"]:
        wrong.append(f"the harness offers its authors an advisor: {', '.join(said['advisor'])}")
    if n == 2 and (ruling := load(here / "ruling.json")) and set(unknown(sample)) - set(ruling["items"]):
        wrong.append("an item that is not known and that the ruling did not see")
    if wrong:
        once(f"{sample} {n} wrong", f"{sample}: {'; '.join(wrong)}")
    if phase(sample) == "round 2":
        first_time(f"{sample} {n} said")
        print(f"SEND THIS to agent {ids()[sample]}, word for word:\n{FEEDBACK.format(here=here)}")
    else:
        first_time(f"{sample} {n} said")
        ended(sample)


def newest(sample: str) -> Path:
    """The copy of the raw log that the sample's records were made from. A log only grows, so it holds what the copies before it hold."""
    return copied(sample, max(len(load(SAMPLES / sample / "log.json").get("rounds", [])), 1))


def copied(sample: str, n: int) -> Path:
    return HOME / f"logs/{sample}-{n}/agent-{ids()[sample]}.jsonl"


def undelivered(sample: str, answer: str) -> None:
    here, tries = SAMPLES / sample, HOME / f"undelivered-{sample}.json"
    if phase(sample) != "round 2" or not answer.strip():
        stop(f"{sample} waits for no feedback, or the tool's answer is empty")
    if len(rounds_of(sample, copy_of(sample, 2))["rounds"]) == 2:
        tries.unlink(missing_ok=True)
        print(f"The feedback of {sample} has arrived. Do not send it again, and wait for its next notice.")
        return
    both = [*(json.loads(tries.read_text()) if tries.is_file() else []), {"at": now(), "answer": answer.replace(ids()[sample], "(the author's id)")}]
    if len(both) == 1:
        tries.write_text(json.dumps(both, indent=1) + "\n")
        print(f"Wait two minutes, then send the same text to the author of {sample} once more.")
        return
    (here / "undelivered-2.json").write_text(json.dumps(both, indent=1) + "\n")
    got = verdict(sample)
    (here / "undelivered-2.json").unlink()
    if got[0] != "crash":
        stop(f"{sample} is no crash: {got[1]}")
    lose(sample, "undelivered-2.json", both)
    ended(sample)


def feedback(sample: str) -> None:
    """The text once more, for a driver that does not know whether it sent it. The log says whether it arrived."""
    if phase(sample) != "round 2":
        stop(f"{sample} waits for no feedback")
    if len(rounds_of(sample, copy_of(sample, 2))["rounds"]) != 1:
        print(f"The feedback of {sample} has arrived. Do not send it again, and wait for its next notice.")
        return
    print(f"SEND THIS to agent {ids()[sample]}, word for word:\n{FEEDBACK.format(here=SAMPLES / sample)}")


def misled(sample: str, reason: str) -> None:
    """A person says that the driver sent this author another text than the printed one. No answer to it is run."""
    n = {"round 1": 1, "round 2": 2}.get(phase(sample))
    if not n or not reason.strip():
        stop(f"{sample} is not at work, or no reason is given")
    seen = of_the_trial("context_seen")
    right, frame = [start(sample), FEEDBACK.format(here=SAMPLES / sample)][:n], seen.OURS[1].partition("Feedback")[0]
    texts = [t.strip() for e in whole_events(copy_of(sample, n)) if e.get("type") == "user" and isinstance(e.get("message"), dict)
             for t in seen.texts(e["message"]) if t.startswith(seen.OURS) or seen.kind(e, t) == "other"]
    # The first is the start. Of the rest only what came as a message of the driver's: the harness's own texts are items to rule on.
    told = [t.removeprefix(frame).removesuffix(seen.TAIL).strip() for i, t in enumerate(texts)
            if not i or t.startswith((*seen.OURS, frame)) or "/repair-1.md" in t]
    if told == right[:len(told)]:
        stop(f"{sample} was sent nothing but what the script printed")
    lose(sample, "other-message.json", {"round": n, "at": now(), "reason": reason.strip()})
    ended(sample)


def killed(sample: str, reason: str) -> None:
    """A person says that the author will write no more. The log says whether that can be: its last turn is open, and nothing was
    written for an hour. Then a complete answer counts, and without one the sample is a crash."""
    n = {"round 1": 1, "round 2": 2}.get(phase(sample))
    if not n or not reason.strip():
        stop(f"{sample} is not at work, or no reason is given")
    look()
    log = copy_of(sample, n)
    if cut(sample, n, log):
        return ended(sample)
    if n == 2 and len(rounds_of(sample, log)["rounds"]) == 1:
        stop(f"the feedback of {sample} has not arrived: run `go-on`, and then `feedback {sample}`")
    if not still_at_work(sample, n, log):
        print(f"{sample} ended its turn itself")
        return turn(sample)
    one, two = load(HOME / "looks.json")[sample], seen_now(log)
    since = (datetime.fromisoformat(two["at"]) - datetime.fromisoformat(one["at"])).total_seconds()
    if one["raw"] != two["raw"] or since < 3600:
        print(f"NOT YET: the log of {sample} has stood still for {since / 60:.0f} minutes. Run this again when it is 60")
        return
    turn(sample, {"round": n, "reason": reason.strip(), "looks": [one, two]})


def unknown(sample: str) -> dict[str, list[int]]:
    """The items of SAMPLE that are not known, each with its lines in the log. No line stands beside one that only names a language."""
    out, known = {}, (KIT / "known.txt").read_text().splitlines()
    for i in load(SAMPLES / sample / "context-seen.json").get("injected", []):
        kind = i["kind"] + (f" {i['chars']}" if i["kind"] == "other" else "")
        if kind not in known:
            out.setdefault(kind, []).append(i["line"])
    log, trial = load(SAMPLES / sample / "log.json"), of_the_trial("programs")
    more = {*log.get("injected", {}), *(trial.another_context(row(sample), log, trial.first_shown(plan(), SAMPLES)) if log else ())}
    return out | {k: [] for k in sorted(more) if k not in known}


def shown(sample: str, what: str, sha: str = "") -> list[str]:
    """The lines of the system prompt, the tools or the model item in the log of SAMPLE, if it is in this container. SHA is the start
    of the digest of the one that is meant, as `programs.read_log` gives it."""
    log, (kind, key) = newest(sample), {"system prompt": ("prompt_snapshot", "systemPrompt"), "list of tools": ("prompt_snapshot", "tools"),
                                           "model item": ("model", None)}[what]
    items = [a[key] if key else a for e in (events(log) if log.is_file() else ())
             if (a := e.get("attachment") or {}).get("type") == kind and (not key or key in a)]
    digest = lambda x: hashlib.sha256(json.dumps(x, sort_keys=True).encode()).hexdigest()
    if not (meant := [x for x in items if digest(x).startswith(sha)]) and sha:
        stop(f"the {what} with the digest {sha} is not in the log of {sample}, so it cannot be shown. Do not rule on it")
    return [line for x in meant for text in of_the_trial("programs").strings(x) for line in text.split("\n")]


def leaves(x, at: str = ""):
    """Every text and number of a JSON value with its place, the names of the keys included."""
    if isinstance(x, dict):
        for k, v in x.items():
            yield f"{at}/{k} (the name)", str(k)
            yield from leaves(v, f"{at}/{k}")
    elif isinstance(x, list):
        for v in x:
            yield from leaves(v, f"{at}[]")
    else:
        yield at, str(x)


def named_in(sample: str, evs: list[dict], what: str, wanted: str) -> list[str]:
    """The texts, with their places, for which the pinned scripts say that a line of the kind WANTED names a language, or the task."""
    trial, seen, calls, out = of_the_trial("programs"), of_the_trial("context_seen"), set(), []
    prompt, task, note = str(PROMPTS / f"{sample}.md"), row(sample)["task"], seen.background_note(evs)
    match = lambda x, pattern: [f"{at}\n{t}" for at, t in leaves(x) if re.search(pattern, trial.plain(t), re.I)]
    for i, e in enumerate(evs, 1):
        kind = (e.get("attachment") or {}).get("type") or e.get("type")
        if kind != wanted and not (wanted == "other" and not re.fullmatch(r"[\w-]{1,40}", str(kind))):
            pass
        elif what == trial.TASK_NAMED:
            out += [f"line {i}, {x}" for x in match(e if i == note else e.get(trial.FIELD), re.escape(task))]
        elif trial.tells_a_language(e, prompt, calls):
            line = {k: v for k, v in trial.of_the_harness(e).items() if k not in ("cwd", "gitBranch")}
            # The places that are known, if something else is there. If not, one of them is the find.
            less = {**line, trial.FIELD: trial.without_known(line[trial.FIELD])} if trial.FIELD in line else line
            out += [f"line {i}, {x}" for x in match(less, "firth|python") or match(line, "firth|python") or ["a match that no single text shows"]]
        if e.get("type") == "assistant" and isinstance(content := (e.get("message") or {}).get("content"), list):
            calls |= {b.get("id") for b in content if isinstance(b, dict) and b.get("type") == "tool_use"}
    return out


def item(sample: str) -> None:
    """For the one who rules. Nothing of the sample but the item, and no identifier or name of the task in it."""
    if not newest(sample).is_file():
        stop(f"the raw log of {sample} is gone")
    evs, trial, printed = events(newest(sample)), of_the_trial("programs"), set()
    for kind, lines in unknown(sample).items():
        if other := re.match(r"another (system prompt|list of tools|model item) than [^:]*(?:: ([0-9a-f]+))?$", kind):
            one = first_logged()
            if not newest(one).is_file():
                print(f"The log of {one} is not in this container, so the whole text is shown and not the difference.")
            clean(sample, f"{kind}, by lines", "\n".join(difflib.unified_diff(
                shown(one, other[1]), shown(sample, other[1], other[2] or ""), lineterm="", n=0)))
            continue
        if what := next((x for x in (trial.NAMED, trial.TASK_NAMED) if kind.startswith(x)), None):
            for text in named_in(sample, evs, what, kind.removeprefix(what)):
                clean(sample, kind, text)
            continue
        if kind.startswith(GIVES_A_TASK):  # the texts with the name alone: a whole line can hold the author's prompt
            for i in lines:
                for at, text in leaves(trial.of_the_harness(evs[i - 1])):
                    if named(trial.plain(text))[0]:
                        clean(sample, kind, f"line {i}, {at}\n{text}")
            continue
        # A notice that the log's record counts has no line there: those that hold its mark, if they were not printed yet.
        mark = trial.INJECTED.get(kind)
        for i in lines or [i for i, e in enumerate(evs, 1) if mark and mark in json.dumps(e) and i not in printed]:
            e = evs[i - 1]
            printed.add(i)
            clean(sample, kind, "\n".join(trial.strings({k: e[k] for k in ("attachment", "rendered", "content", "message") if k in e} or e)))


def cleaned(sample: str, text: str) -> str:
    for what, value in sorted(of_the_trial("extract").private(text), key=lambda x: -len(x[1])):
        text = text.replace(value, f"({what})")
    text = re.sub(re.escape(row(sample)["task"]), "TASK", text, flags=re.I)
    others = "|".join(map(re.escape, (KIT / "names.txt").read_text().split("\n\n")[0].split()))
    return re.sub(rf"(?<![A-Za-z])(?:{others})(?![A-Za-z])", "ANOTHER-TASK", text, flags=re.I) if others else text


def clean(sample: str, kind: str, text: str) -> None:
    print(f"ITEM {kind}:\n{(text := cleaned(sample, text))[:6000]}\n" + (f"[cut: it has {len(text)} characters]\n" if len(text) > 6000 else "") + "END OF ITEM")


def rule(text: str) -> None:
    head, _, reason = text.partition("\n")
    sample, _, status = head.strip().partition(" ")
    here = SAMPLES / sample
    if status not in ("kept", "void") or sample not in ids() or not reason.strip():
        stop("the first line must be a sample and `kept` or `void`, and the reason must follow")
    # A second ruling is for an item that came after the first one, and takes its place.
    before = (here / "ruling.json").read_text() if (here / "ruling.json").is_file() else ""
    if not (set(unknown(sample)) - set(json.loads(before)["items"]) if before else
            (got := verdict(sample))[0] == "open" and "not known" in got[1]):
        stop(f"{sample} waits for no ruling")
    (here / "ruling.json").write_text(json.dumps({"status": status, "reason": reason.strip(), "items": list(unknown(sample))}, indent=1) + "\n")
    push(block() if before else f"{sample}-ruling", sample,
         lambda: (here / "ruling.json").write_text(before) if before else (here / "ruling.json").unlink())
    print(f"{sample}: ruled {status}. After `go-on` run `round {sample}`, if its author waits for feedback, and then `next`")


def allow(lines: str) -> None:
    values, new = (HOME / "to-rule.txt").read_text().splitlines() if (HOME / "to-rule.txt").is_file() else [], []
    for line in lines.splitlines():
        n, reason = (*line.split(None, 1), "", "")[:2]
        if not n.isdecimal() or not 0 < int(n) <= len(values) or not reason.strip():
            stop("each line needs the number of a value and the reason")
        new.append(f"{values[int(n) - 1]}\t{reason}\n")
    with (HOME / "ruled.tsv").open("a") as f:
        f.write("".join(new))
    print(f"{len(new)} values are noted as harmless. After `go-on` run the command again that was refused")


def withhold(sample: str, reason: str) -> None:
    if not reason.strip():
        stop("no reason is given")
    save(HOME / "withheld.json", json.dumps(load(HOME / "withheld.json") | {sample: reason.strip()}, indent=1) + "\n")
    print(f"what {sample} wrote is archived as digests. After `go-on` run the command again that was refused")


def go_on(reason: str) -> None:
    file = HOME / "went-on.txt"
    if not reason.strip() or not ids() and list((HOME / "run").glob("block-*.enc")):
        stop("no reason is given, or `resume` comes first")
    before = file.read_text()
    file.write_text(f"{before}{now()} {' '.join(reason.split())}\n")
    # One that was given out and has no author now is given out again.
    push(block(), undo=lambda: file.write_text(before))
    (HOME / "given.txt").unlink(missing_ok=True)
    print("everything is pushed. Go on: `round` for each author whose notice came meanwhile, then `next`")


def resume(answer: str, planned: bool = False) -> None:
    """Go on in a new container. PLANNED: the session before it ended with `close`, so nobody can have been at work."""
    if mine() or not answer.strip():
        stop("this session has authors of its own already, or nothing is said of the loss")
    with tempfile.TemporaryDirectory(dir=HOME) as d:
        need(sys.executable, "-B", KIT / "seal.py", "open", "--key", HOME / "key", "--repo", HOME / "run", d)
        if not (Path(d) / "times.json").is_file():
            stop("no author had started, so there is nothing to resume: go on with `next`")
        if planned and ((Path(d) / "sessions.tsv").read_text().splitlines() or [""])[-1].split("\t")[0] != "ended":
            stop("the last session has not ended with `close`: it is still at work, or was lost. Only a message can say which")
        for name in STATE:
            shutil.copy(Path(d) / name, HOME / name)
        # No agent id is archived. These authors are gone, and their names here say only that they had started.
        save(HOME / "ids.txt", "".join(f"{s} gone-{s}\n" for s in load(HOME / "times.json")))
        for source in sorted((Path(d) / "samples").glob("*")):
            shutil.copytree(source, SAMPLES / source.name, dirs_exist_ok=True)
    for r in plan():
        place(r["sample"])
    if PART and not planned and sessions() and sessions()[-1][0] == "began":
        in_session("lost", int(sessions()[-1][1]))
    for sample in ids():
        if phase(sample).startswith("round"):
            # What the author wrote after its last push went with the container.
            lose(sample, "lost.json", {"started": load(HOME / "times.json")[sample]["started"], "seen": now(), "answer": answer})
        if verdict(sample)[0] in LOST:
            print(f"{sample}: {' '.join(verdict(sample))}. {replace(sample)}")
    print("resumed: go on with `next`")


def flags(sample: str) -> str:
    """What the audit flagged, short, for the list that is committed: with it nobody has to open a file to say why a sample is void.
    Of a hand-back it would quote the author's words, which stay out."""
    said = load(SAMPLES / sample / "transcript.json").get("flagged", [])
    said = [x.split(": ")[0] + ": an input that is not allowed" if x.startswith("SubagentHandback: ") else x.replace(f"{SAMPLES / sample}/", "") for x in said]
    return "; ".join(" ".join(cleaned(sample, x).split())[:200] for x in said)


def finish() -> None:
    rows, rulings, tokens = plan(), [], {r["lang"]: 0 for r in plan()}
    table = ["sample\tlanguage\tstatus\tfirst\tsecond\toutput tokens\tcharacters\tprompt lines\tfrom\tto\tcause"]
    for r in rows:
        sample, here = r["sample"], SAMPLES / r["sample"]
        if phase(sample) != "over":
            stop(f"{sample} is not over")
        r["status"], r["cause"] = verdict(sample)
        if r["cause"] == "audit":
            r["cause"] = f"audit: {flags(sample)}"
        log, seen = load(here / "log.json"), load(here / "transcript.json")
        answers = ["-" if not (x := load(here / f"results-{n}.json")) else "passed" if x["passed"] else "failed" for n in (1, 2)]
        tokens[r["lang"]] += log.get("output_tokens", 0)
        length = len("".join(load(here / "solutions-1.json").values()))
        table.append("\t".join(map(str, (sample, r["lang"], r["status"], *answers, log.get("output_tokens", 0), length,
                                         "/".join(map(str, log.get("prompt_lines", []))), seen.get("started"), seen.get("finished"),
                                         r["cause"].replace(str(here), "")))))
        if r["status"] == "open":
            rulings.append(sample)
    print("\n".join([*table, f"output tokens of the authors: {sum(tokens.values())}" + (f" ({', '.join(f'{k} {v}' for k, v in tokens.items())})" if len(tokens) > 1 else ""),
                     f"runs of visible cases that met the machine's memory limit, or may have, and were discarded: {len(gone := (HOME / 'discarded.tsv').read_text().splitlines())}", *gone]))
    if rulings:
        stop(f"to be ruled on first: {', '.join(rulings)}. Run `item` for each")
    if PART:
        sound()
        placed()
    # Everything is compared before the list is pushed, since the scores follow the list.
    opened = compared(rows)
    print(f"{opened} archives open again")
    # The plan with every status is what is committed before a hidden case is run.
    write_plan(rows, HOME / "run-plan.tsv")
    push(f"end-{len(list((HOME / 'run').glob('end-*.enc'))) + 1}", more={"run-plan.tsv": HOME / "run-plan.tsv"})
    for r in rows:
        if r["status"] in LOST:
            print(f"{r['sample']}: {r['status']} ({r['cause']})")
    print(f"DONE: {sum(r['status'] == 'kept' for r in rows)} kept, {sum(r['status'] in LOST for r in rows)} lost")


def close() -> None:
    """The end of a session after which others follow. It says nothing of how an answer did: nobody is to know that before the last one."""
    rows = plan()
    phases = {r["sample"]: phase(r["sample"]) for r in rows}
    if not PART or not mine() or all(p == "over" for p in phases.values()):
        stop("no other session follows: `finish` is the end")
    if working := [s for s, p in phases.items() if p.startswith("round")]:
        stop(f"{', '.join(working)}: still at work")
    part, limit = my_part(phases), met_limit()
    if not limit and (left := [s for s, p in phases.items() if p == "waiting" and part_of(s) == part]):
        stop(f"{', '.join(left)}: of this part, and still to start")
    said, tokens = {s: verdict(s) for s in mine()}, dict.fromkeys(sorted({r["lang"] for r in rows}), 0)
    if rulings := [s for s, (status, _) in said.items() if status == "open"]:
        stop(f"to be ruled on first: {', '.join(rulings)}. Run `item` for each")
    sound()
    compared([r for r in rows if phases[r["sample"]] == "over"])
    if sessions()[-1][0] != "ended":
        before = (HOME / "sessions.tsv").read_text()
        in_session("ended", part, limit or "")
        push(block(), undo=lambda: save(HOME / "sessions.tsv", before))
    for r in rows:
        if r["sample"] in said:
            tokens[r["lang"]] += load(SAMPLES / r["sample"] / "log.json").get("output_tokens", 0)
            status, cause = said[r["sample"]]
            print(f"{r['sample']}\t{r['lang']}\t{status}" + ("\t" + re.sub(r" in round \d", "", cause) if status in LOST else ""))
    print(f"output tokens of the authors: {', '.join(f'{k} {v}' for k, v in tokens.items())}")
    print(f"SESSION ENDED: part {part}{f', stopped after {limit} met an error of the API' if limit else ', whole'}")


def compared(rows: list[dict]) -> int:
    """Look at what cannot be looked at when this container is gone, and at whether all that ROWS have was pushed. The number of archives."""
    if more := {f.stem.removeprefix("agent-") for f in LOGS.rglob("agent-*.jsonl")} - set(ids().values()):
        once("agents " + " ".join(sorted(more)), f"{len(more)} agents ran that are no author")
    for sample in mine():
        if (kept := load(SAMPLES / sample / "log.json")) and not any(
                (SAMPLES / sample / name).is_file() for name in ("cut-log.json", "other-message.json")):
            if (n := len(rounds_of(sample, copy_of(sample, 3))["rounds"])) != len(kept["rounds"]):
                once(f"messages {sample} {n}", f"the log of {sample} now shows {n} messages, not {len(kept['rounds'])}")
    with tempfile.TemporaryDirectory(dir=HOME) as d:
        opened = need(sys.executable, "-B", KIT / "seal.py", "open", "--key", HOME / "key", "--repo", HOME / "run", Path(d) / "open").split()
        files = lambda top: {f.relative_to(top).as_posix(): f.read_bytes() for f in top.rglob("*") if f.is_file()}
        for r in rows:
            keep(r["sample"], Path(d) / "now" / r["sample"])
        here, there = files(Path(d) / "now"), files(Path(d) / "open/samples")
        if other := sorted(f for f in {*here, *there} if here.get(f) != there.get(f)):
            once("files " + " ".join(other), f"not what was pushed, which is what counts: {', '.join(other)}")
    return len(opened)


def main() -> None:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = cli.add_subparsers(dest="cmd", required=True)
    for cmd, args, do in (
            ("setup", "tools scripts", lambda a: setup(a.tools, a.scripts, a.built)), ("tools", "tools", lambda a: tools(a.tools, a.built)),
            ("limited", "files", lambda a: looked(a.files)),
            ("agree", "plan kept tasks seconds", lambda a: agree(a.plan, a.kept, a.tasks, a.seconds)), ("index", "file", lambda a: index(a.file)),
            ("next", "", lambda a: who_next()), ("author", "pairs", lambda a: author(a.pairs)), ("round", "sample", lambda a: turn(a.sample)),
            ("feedback", "sample", lambda a: feedback(a.sample)), ("misled", "sample file", lambda a: misled(a.sample, a.file.read_text())),
            ("undelivered", "sample file", lambda a: undelivered(a.sample, a.file.read_text())),
            ("resume", "file", lambda a: resume(a.file.read_text())), ("finish", "", lambda a: finish()), ("close", "", lambda a: close()),
            ("later", "", lambda a: resume("a planned session", planned=True)),
            ("item", "sample", lambda a: item(a.sample)), ("rule", "file", lambda a: rule(a.file.read_text())),
            ("allow", "file", lambda a: allow(a.file.read_text())), ("withhold", "sample file", lambda a: withhold(a.sample, a.file.read_text())),
            ("go-on", "file", lambda a: go_on(a.file.read_text())), ("ended", "sample file", lambda a: killed(a.sample, a.file.read_text()))):
        c = sub.add_parser(cmd)
        c.set_defaults(do=do)
        for name in args.split():
            c.add_argument(name, **({"type": Path} if name in ("file", "plan", "kept", "tasks") else {"type": int} if name == "seconds" else {"nargs": "+"} if name == "pairs" else {"nargs": "+", "type": Path} if name == "files" else {}))
        if cmd in ("setup", "tools"):
            c.add_argument("--built", type=Path, help="only for a run without a session: tools that are built")
    a = cli.parse_args()
    # One command at a time, also when the last one goes on in the background.
    lock = (HOME / "lock").open("w")
    fcntl.flock(lock, fcntl.LOCK_EX)
    # The file stays when a command fails, however it fails. `index` and `resume` are simply run again. A `setup`
    # that failed half-way refuses, and a person rules on it.
    stopped = HOME / "stopped"
    before = stopped.is_file()
    if before and a.cmd in ("next", "round", "feedback", "undelivered", "misled", "ended", "close", "finish"):
        print("STOP: the run is stopped. A person rules, and `go-on` comes first")
        raise SystemExit(1)
    if a.cmd not in ("setup", "tools", "limited", "agree", "index", "resume", "later"):
        stopped.touch()
    if "sample" in a and a.sample not in {r["sample"] for r in plan()}:
        stop(f"{a.sample} is not in the plan")
    a.do(a)
    if not before or a.cmd == "go-on":
        stopped.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
