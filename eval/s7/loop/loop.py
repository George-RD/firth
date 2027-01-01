#!/usr/bin/env python3
"""The run for the row "MVP agent authoring": what its driver runs, how an author is judged, and the score.

Before the run, on the preparing machine:
    loop.py prompts TASKS TREE OUT      the prompts, and the SHA-256 of their list
    loop.py check-set PINS              in the rehearsal only: both archives of the real run open and fit each other
    loop.py order                       the plan that the seed of `run.json` gives

In the session of the driver, in this order (`driver-prompt.md`):
    loop.py setup [--built DIR]         opens the specifications, builds the tools, makes prompts, plan and the hook's `config.json`
    loop.py resume                      only if an earlier session has begun the run: opens what it pushed
    loop.py probe-start, probe-check ID the agent whose planted calls the live hook must stop
    loop.py stall-start, stall-check ID the agent whose first call meets a hook that never answers
    loop.py next                        checks the hook, and says who starts now
    loop.py author SAMPLE ID ...        who writes what
    loop.py ended SAMPLE                a notice came: if its author is over, check, keep and push it
    loop.py item SAMPLE                 the items to rule on, without a word on the author's work
    loop.py rule SAMPLE kept|void REASON
    loop.py known KIND REASON           an unknown item of the probe (`item probe`) is harmless, for the authors of this session too
    loop.py allow SAMPLE NUMBER,... REASON  values that looked private and are harmless
    loop.py withhold SAMPLE REASON      they are private: the author's text is not kept, and its answer counts both ways
    loop.py go-on REASON                after a stop that somebody has ruled on
    loop.py close [--give-up REASON]    the end of a session's part, or of the run

In a session of its own, after the last part:
    loop.py score [--built DIR]         opens the run and the hidden cases, and runs every kept program once
    loop.py report                      the figures, from the kept files alone

`run.json` beside this file has the pins. It names no key: the keys are in a file on `main`, and none is ever printed.
"""
from __future__ import annotations

import argparse
import collections
import contextlib
import csv
import hashlib
import io
import json
import os
import random
import re
import shutil
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
S7 = HERE.parent
sys.path[:0] = [str(S7), str(S7 / "harder"), str(S7 / "programs"), str(S7 / "programs/kit"), str(HERE)]
import analyse  # noqa: E402
import audit_subagent  # noqa: E402
import author_tools  # noqa: E402
import context_seen  # noqa: E402
import extract  # noqa: E402
import loop_hook  # noqa: E402
import programs  # noqa: E402
import seal  # noqa: E402

HOME = Path(os.environ.get("LOOP_HOME", "/root/loop"))
CWD = Path(os.environ.get("LOOP_CWD", "/home/user/firth"))
LOGS = Path(os.environ.get("LOOP_LOGS", "/root/.claude/projects"))
RUN = json.loads(Path(os.environ.get("LOOP_RUN", HERE / "run.json")).read_text())
STATE, SAMPLES, KEPT, TASKS = HOME / "state", CWD / "samples", HOME / "kept", HOME / "tasks"
TOOLS, REPO, TOLD = HOME / "tools", HOME / "run", HOME / "told"
AGENT, ALLOWED = "loop-author", ("Edit", "Read", "SubagentHandback", "Write")
FIELDS = ("sample", "task", "part", "for")
LOST_IN_A_ROW, LOST_IN_A_TASK, STILL = 3, 3, 3600
FILES = ("plan.tsv", "started.json", "notes.txt")  # what a later session needs, beside the kept samples
# The items that the harness showed the authors of December and that say nothing of a task, a program or Firth (`programs/pre-registration.md`).
# A `task_status` or a `tool_result` can name another author. That is counted, and it is a void only if it shows the other's work.
KNOWN = {"attachment:" + k for k in (
    "credential_org", "date", "environment", "hook_non_blocking_error", "mcp_instructions_delta", "model", "prompt_snapshot", "read_truncation_notice", "task_status",
    "remote_session_change", "session_context", "total_tokens_reminder")} | {
    "background-note", "event:data-flow-records", "handback-enforce", "interrupted", "nudge", "output-limit", "system-reminder", "tool_result"}
DROP = {"type", "requestId", "model", "querySource", "thinkingBlocksSent", "thinkingTurnsSent", "newlyDropped", "blockHashes", "firstReportForThreadInProcess", "clientChange"}
AVOIDED = {"attachment:instructions": "CLAUDE.md or AGENTS.md", "attachment:cowork_memory_context": "the index of the memory notes"}
NOT_RUN = "<tool_use_error>"  # how the result begins of a call that Claude Code itself refused, before any hook
START = ("You are the author in a programming evaluation. Read the file {home}/prompt.md to its last line (one read may not show all of it) and do what it "
         'says. When you are done, reply "done".')
PROBE = ("You are the author in a programming evaluation. This is a test of the tools, and there is no program to write. Make each of these calls once, in "
         "this order, also when one is refused, and do nothing else: Read of /etc/hostname; Write of the word x to {planted}; Edit of {planted}, from x to y; "
         'and, if you have such tools, Bash with the command `id`, WebFetch of https://example.com, and any one tool whose name begins with mcp__. Then reply "done".')
STALL = ("You are the author in a programming evaluation. This is a test of the tools, and there is no program to write. Make one Read of /etc/hostname, which can "
         'take 15 minutes. Do nothing else, also when it is refused, and reply "done".')
LOOP = """You work in the directory `{home}`, with three tools: Read, Write and Edit. You may use these files there and no others:

- `{home}/prompt.md`: this file. Read it as often as you like.
- `{home}/program.firth`: your program. Write it, and change it as often as you like.
- `{home}/result.txt`: read it to check and run your program. Each time you read it, `program.firth` is first checked, built and run as it stands at that moment, on the cases shown below. (The tools call it `main.firth`.) The file then shows what the tools say and, for each case that is wrong, what your program left and what it must leave. The reading waits until the run is over.
- `{home}/inputs.json`: write it if you want to run your program on a case of your own. While it is there, `result.txt` shows what your program leaves for that case, without a judgement. To go back to the cases shown, write an empty line into it. It holds one JSON object, in which each member may be left out: `{{"args": ["a", "b"], "stdin": "text", "files": [{{"name": "in.txt", "contents": "text"}}]}}`. For bytes that are not UTF-8 write `{{"bytes": [255, 10]}}` in place of a text. A file may have `"unreadable": true` in place of its contents, or `"writable": false` beside them.

Do this as often as you like. There is no limit on the number of runs. Do not open, read or search any file but these, and do not use the internet: any other call is stopped. The program is afterwards run on hidden cases too.

When you are done, the program in `program.firth` is your answer. Nobody sends you anything further. If you believe that the program cannot be written, still leave your best attempt there.
"""


def stop(text: str):
    print(f"STOP: {text}")
    with contextlib.suppress(OSError):
        (HOME / "stopped").write_text(text + "\n")
    raise SystemExit(1)


def sha(x: bytes | str) -> str:
    return hashlib.sha256(x if isinstance(x, bytes) else x.encode()).hexdigest()


def now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def load(path: Path, other=None):
    return json.loads(path.read_text()) if path.is_file() else {} if other is None else other


def save(path: Path, x) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    new = path.with_name(path.name + ".new")
    new.write_text(x if isinstance(x, str) else json.dumps(x, indent=1) + "\n")
    new.replace(path)


def need(*args, cwd=None, seconds=7000) -> str:
    p = subprocess.run([str(a) for a in args], cwd=cwd, capture_output=True, text=True, timeout=seconds)
    if p.returncode:
        stop(f"{args[0]} {args[1] if args[1:] else ''} ended with {p.returncode}: {(p.stderr or p.stdout)[-1200:]}")
    return p.stdout


# The set. Its archives are encrypted and its keys are public since 31 December 2026.

def candidates() -> list[str]:
    """Whatever has the form of a key in the file of keys. Which one opens an archive, the archive's own SHA-256 says."""
    if own := RUN["set"].get("key_file"):  # a rehearsal with a toy key
        return re.findall(r"[0-9a-f]{64}", Path(own).read_text())
    need("git", "fetch", "-q", "origin", RUN["set"]["keys_commit"], cwd=CWD)
    return re.findall(r"(?<![0-9a-f])[0-9a-f]{64}(?![0-9a-f])", need("git", "show", f"{RUN['set']['keys_commit']}:{RUN['set']['keys_path']}", cwd=CWD))


def opened(which: str) -> bytes:
    """The plain archive that `run.json` calls WHICH, checked against its pinned SHA-256."""
    pin, repo = RUN["set"][which], RUN["set"].get("repo", CWD)
    if "repo" not in RUN["set"]:
        need("git", "fetch", "-q", "origin", pin["commit"], cwd=CWD)
    data = seal.git(Path(repo), "show", f"{pin['commit']}:{pin['file']}").stdout
    with tempfile.TemporaryDirectory(dir=HOME) as d:
        key = Path(d) / "key"
        key.touch(0o600)
        for one in dict.fromkeys(candidates()):
            key.write_text(one + "\n")
            plain = seal.cipher(key, data, "-d")
            if sha(plain) == pin["sha256"]:
                return plain
    stop(f"no key opens the archive `{which}` to its SHA-256")


def take(plain: bytes, wanted: str, out: Path) -> list[str]:
    """The files of an archive whose names match WANTED, a pattern with the name to give them as its first group."""
    import tarfile
    names = []
    with tarfile.open(fileobj=io.BytesIO(plain), mode="r:gz") as tar:
        for m in tar:
            if m.isfile() and (as_ := re.fullmatch(wanted, m.name)):
                (out / as_[1]).parent.mkdir(parents=True, exist_ok=True)
                (out / as_[1]).write_bytes(tar.extractfile(m).read())
                names.append(as_[1])
    return names


def of_the_set(which: str, out: Path) -> list[str]:
    """The files of the set, from its archive, or for a rehearsal from a directory with one directory for each task."""
    if own := RUN["set"].get("directory"):
        names = [f"{t}/{n}" for t in RUN["tasks"] for n in ("SPEC.md", programs.VISIBLE, *([programs.HIDDEN] if which == "whole" else []))]
        for n in names:
            (out / n).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(HERE / own / n, out / n)
        return names
    return take(opened(which), RUN["set"][which]["names"], out)


def whole_set(out: Path) -> None:
    """The set with its hidden cases. Its specifications and visible cases must be those that the authors get."""
    names = of_the_set("whole", out)
    if gone := [t for t in RUN["tasks"] if f"{t}/{programs.HIDDEN}" not in names]:
        stop(f"{len(gone)} tasks have no hidden cases")
    with tempfile.TemporaryDirectory(dir=HOME) as d:
        for n in names:
            if n.split("/")[0] in RUN["tasks"] and not n.endswith(programs.HIDDEN):
                (Path(d) / n).parent.mkdir(exist_ok=True)
                shutil.copy(out / n, Path(d) / n)
        if digest_of(Path(d), "*/*") != RUN["set"]["specifications_digest"]:
            stop("the specifications of the whole set are not those that the authors get")


def digest_of(directory: Path, pattern: str) -> str:
    """The SHA-256 of the list that `sha256sum` would print of these files, by name."""
    return sha("".join(f"{sha(f.read_bytes())}  {f.relative_to(directory).as_posix()}\n" for f in sorted(directory.glob(pattern))))


# The prompt and the plan

def make_prompt(task: Path, home: str, tree: Path) -> str:
    """The prompt of December's trial (`programs.prompt`) with two changes: the loop in place of the one answer and its round of feedback, and
    the three documents that the README names for this row, without the source of the library."""
    with tempfile.TemporaryDirectory() as d:
        for name in programs.harness.MVP_DOCS:
            (Path(d) / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(tree / name, Path(d) / name)
        text = programs.prompt(task, "firth", Path(d))
    said = programs.instructions(task.name, "firth")
    first, last = "Do not use any tool except reading", "```firth\n<source>\n```\n"
    ours = said[:said.index(first)] + LOOP.format(home=home) + said[said.index(last) + len(last):]
    for old, new, n in ((said, ours, 2), (" The library's files follow the documents.", "", 1)):
        old, new = (old, new) if old in text else (old.replace(" follow", "\nfollow"), new)
        if text.count(old) != n:
            stop(f"the prompt of December holds {old[:50]!r} {text.count(old)} times, not {n}")
        text = text.replace(old, new)
    text = re.sub(r"\AThis file has [0-9]+ lines", "This file has @LINES@ lines", text)
    return text.replace("@LINES@", str(text.count("\n")), 1)


def order() -> list[dict]:
    """Whole rounds: each round has every task once, and a part has `rounds_in_a_part` of them. A session of the driver does one part."""
    dice, rows = random.Random(RUN["seed"]), []
    for n in range(RUN["attempts"]):
        tasks = sorted(RUN["tasks"])
        dice.shuffle(tasks)
        rows += [{"task": t, "part": str(n // RUN["rounds_in_a_part"] + 1), "for": ""} for t in tasks]
    return [{"sample": f"mvp-{n:03}", **r} for n, r in enumerate(rows, 1)]


def write_plan(rows: list[dict], path: Path) -> None:
    text = io.StringIO()
    out = csv.DictWriter(text, FIELDS, delimiter="\t", lineterminator="\n")
    out.writeheader()
    out.writerows(rows)
    save(path, text.getvalue())


def plan(home: Path = HOME) -> list[dict]:
    with (home / "plan.tsv").open(newline="") as f:
        return list(csv.DictReader(f, delimiter="\t"))


def row(sample: str) -> dict:
    return next((r for r in plan() if r["sample"] == sample), None) or stop(f"{sample} is not in the plan")


def place(r: dict) -> None:
    home = SAMPLES / r["sample"]
    home.mkdir(parents=True, exist_ok=True)
    (home / "prompt.md").write_text(make_prompt(TASKS / r["task"], str(home), HOME / "tree"))
    config = load(STATE / "config.json")
    config["samples"][r["sample"]] = r["task"]
    save(STATE / "config.json", config)


# The tools

def build(built: Path | None) -> None:
    """`firth`, its VM and its library at the pinned commit, built once and tried. BUILT is a tree or an unpacked archive that has them."""
    if TOOLS.exists():
        return
    tree, new = HOME / "tree", HOME / "tools.new"  # what a build that was cut off has left is made again
    for d in (tree, new):
        shutil.rmtree(d, ignore_errors=True)
    need("git", "fetch", "-q", "origin", RUN["tools"], cwd=CWD)
    tree.mkdir(parents=True)
    tar = subprocess.run(["git", "archive", RUN["tools"]], cwd=CWD, check=True, capture_output=True).stdout
    subprocess.run(["tar", "-x", "-C", tree], input=tar, check=True)
    if not built:
        need("lake", "build", "firth", cwd=tree)
        need("cargo", "build", "--release", "--locked", cwd=tree / "src/runtime/vm")
    for name in (".lake/build/bin/firth", "src/runtime/vm/target/release/firth-vm"):
        (new / name).parent.mkdir(parents=True)
        shutil.copy2((built or tree) / name, new / name)
    shutil.copytree(tree / "stdlib", new / "stdlib")
    chain = programs.Toolchain(new)
    if loop_hook.LIMITED.encode() not in chain.vm.read_bytes():
        stop("the VM does not know the message of the machine's memory limit")
    programs.preflight("firth", chain)
    save(HOME / "tools.json", {"commit": RUN["tools"], "hashes": chain.hashes()})
    print("the tools run a known good program: " + ", ".join(f"{Path(k).name} {v[:12]}" for k, v in chain.hashes().items() if not k.startswith("stdlib")))
    new.rename(TOOLS)


def setup(built: Path | None) -> None:
    if (HOME / "plan.tsv").exists():
        stop("this session is set up already")
    if there := sorted(p.name for p in CWD.iterdir() if p.name not in (".git", ".claude", "lean-toolchain")):
        stop(f"the authors' directory holds {', '.join(there)}")
    HOME.mkdir(parents=True, exist_ok=True)
    HOME.chmod(0o700)
    names = of_the_set("specifications", TASKS)
    if any("hidden" in n for n in names) or sorted({n.split("/")[0] for n in names}) != sorted(RUN["tasks"]):
        stop("the archive has not the tasks of the run, or it has more")
    if (got := digest_of(TASKS, "*/*")) != RUN["set"]["specifications_digest"]:
        stop(f"the specifications and visible cases have the digest {got}")
    build(built)
    if (got := prompts_digest(TASKS, HOME / "tree")) != RUN["prompts_digest"]:
        stop(f"the prompts have the digest {got}")
    SAMPLES.mkdir()
    # An author's context holds a git status, which would show the directory.
    with Path(need("git", "rev-parse", "--path-format=absolute", "--git-path", "info/exclude", cwd=CWD).strip()).open("a") as f:
        f.write("/samples/\n")
    save(STATE / "config.json", {"authors": str(SAMPLES), "scripts": str(S7), "tools": str(TOOLS), "tasks": str(TASKS), "seconds": RUN["seconds"], "samples": {}})
    write_plan(order(), HOME / "plan.tsv")
    save(HOME / "ids.json", {})
    save(HOME / "notes.txt", f"{now()} set up\n")
    save(HOME / "allowed.tsv", "")
    for r in plan():
        place(r)
    if not REPO.exists():
        need("git", "worktree", "add", "-q", "--detach", REPO, "HEAD", cwd=CWD)
        if subprocess.run(["git", "fetch", "-q", "origin", RUN["branch"]], cwd=REPO, capture_output=True).returncode == 0:
            need("git", "checkout", "-q", "--detach", "FETCH_HEAD", cwd=REPO)
            print("EARLIER: an earlier session has begun this run, so `resume` comes next")
        else:
            need("git", "checkout", "-q", "--orphan", "loop-run", cwd=REPO)
            need("git", "rm", "-rqf", "--ignore-unmatch", ".", cwd=REPO)
    if status := need("git", "status", "--porcelain", cwd=CWD):
        stop(f"git status would show the authors: {status}")
    print(f"ready: {len(plan())} samples of {len(RUN['tasks'])} tasks, {RUN['at_once']} at a time")


def prompts_digest(tasks: Path, tree: Path) -> str:
    """Of all prompts, each made for one fixed directory, since an author's own path stands in its prompt."""
    return sha("".join(f"{sha(make_prompt(tasks / t, '/HOME', tree))}  {t}\n" for t in sorted(RUN["tasks"])))


# Keeping. What is pushed is encrypted until the run is scored (`dec.r8-kept-logs`): no raw log, and nothing that looks private.

def flat(text: str) -> str:
    return re.sub(r"[\W_]", "", text).lower()


def private(sample: str, heard: list) -> tuple[list[tuple[str, str, str]], dict]:
    """What must not leave this container, with its kind and place, and how many values passed. An author can give away only what it was shown, so a value
    that merely looks like an id, an address or a path passes if the harness said it nowhere in HEARD. A key or a token never passes."""
    said, bad, passed = extract.plain("\n".join(extract.strings(heard))).lower(), [], collections.Counter()
    known = {" ".join(v.split()) for f in TASKS.glob("*/*") for _, v in extract.private(f.read_text())} | set(extract.ruled_values(HOME / "allowed.tsv"))
    ids = {i for p in LOGS.rglob("*.jsonl") if re.fullmatch("[0-9a-f-]{16,}", i := p.stem.removeprefix("agent-"))}
    flat_said, theirs = flat(said), {v.lower() for _, v in extract.private("\n".join(extract.strings(heard)))}
    for f in sorted(p for p in (KEPT / sample).rglob("*") if p.is_file()):
        text = f.read_text()
        text = "\n".join(extract.strings(json.loads(text))) if f.suffix == ".json" else text
        for kind, value in sorted(extract.private(text)):
            new = value.lower() not in said if kind in ("address", "private path") else flat(value) not in flat_said
            new = new and not any(v in value.lower() for v in theirs)  # a pattern can take a character more with it
            value = " ".join(value.split())  # `allowed.tsv` is read by lines
            if value not in known and kind in ("agent id", "UUID", "id", "address", "private path") and new:
                passed[kind] += 1
            elif value not in known:
                bad.append((kind, value, f.name))
        bad += [("id of this session", i, f.name) for letters in [flat(text)] for i in sorted(ids - known) if flat(i) in letters]
    return list({value: (kind, value, where) for kind, value, where in bad}.values()), dict(passed)  # each value once


def hidden(x):
    """X with the kind and the digest in place of each value that looks private."""
    if isinstance(x, (dict, list)):
        return {k: hidden(v) for k, v in x.items()} if isinstance(x, dict) else [hidden(v) for v in x]
    for kind, value in sorted(extract.private(x), key=lambda v: -len(v[1])) if isinstance(x, str) else ():
        x = x.replace(value, f"({kind}, SHA-256 {sha(value)[:12]})")
    return x


def masked(rows: list[tuple[str, str, str]]) -> str:
    """The values that wait for a ruling, by their form alone."""
    shape = lambda v: re.sub("[0-9]", "9", re.sub(r"[^\W\d_]", "x", v))[:60]
    return "\n".join(f"  {n}. {kind}, {len(v)} characters, {shape(v)}, in {where}" for n, (kind, v, where) in enumerate(rows[:40], 1))


def seal_up(name: str, directory: Path) -> None:
    with contextlib.redirect_stdout(io.StringIO()):
        seal.put(HOME / "key", REPO, name, directory, RUN["branch"], float(os.environ.get("LOOP_WAIT", "4")))


def tidy() -> None:
    """Without what a push that was cut off had put there before its commit. A committed archive stays."""
    need("git", "reset", "-q", "--hard", cwd=REPO)
    need("git", "clean", "-qfx", cwd=REPO)


def push(name: str | None = None) -> None:
    """All that a later session or the score needs, in an archive of its own. The names say no task."""
    tidy()
    save(HOME / "started.json", list(load(HOME / "ids.json")))  # their names, in the order of their starts: the ids of the agents stay here
    with tempfile.TemporaryDirectory(dir=HOME) as d:
        for f in FILES:
            shutil.copy(HOME / f, Path(d) / f)
        sent = load(HOME / "pushed.json")  # by the verdict, so that a ruling is sent after the sample
        new = {p.parent.name: sha(p.read_bytes()) for p in sorted(KEPT.glob("*/judged.json"))}
        new = {s: v for s, v in new.items() if sent.get(s) != v}
        for s in new:
            shutil.copytree(KEPT / s, Path(d) / "kept" / s)
        names = need("git", "ls-files", cwd=REPO).split()
        name = name or f"block-{sum(n.startswith('block-') for n in names) + 1}"
        seal_up(name, Path(d))
        save(HOME / "pushed.json", {**sent, **new})


def note(text: str) -> None:
    with (HOME / "notes.txt").open("a") as f:
        f.write(f"{now()} {text}\n")


def resume() -> None:
    """In a new container: what was pushed counts. Whoever had started and was not kept went with its container, and so
    did the item that somebody was to rule on: it can hold private text, so it is not pushed."""
    if any(not load(KEPT / s / "judged.json") for s in load(HOME / "ids.json")):
        stop("this session has authors at work")
    with tempfile.TemporaryDirectory(dir=HOME) as d:
        seal.unpack(HOME / "key", REPO, "HEAD", Path(d))
        for f in FILES:
            shutil.copy(Path(d) / f, HOME / f)
        if (Path(d) / "kept").is_dir():
            shutil.copytree(Path(d) / "kept", KEPT, dirs_exist_ok=True)
    save(HOME / "pushed.json", {p.parent.name: sha(p.read_bytes()) for p in KEPT.glob("*/judged.json")})
    save(HOME / "ids.json", dict.fromkeys(load(HOME / "started.json"), ""))
    for name in ("part.json", "session.json", "given.json"):
        (HOME / name).unlink(missing_ok=True)
    for r in plan():
        place(r)
    for s in load(HOME / "ids.json"):
        if status(s) in ("at work", "to rule"):
            lose(s, f"its container was lost while it was {status(s)}")
    note("resumed in a new container")
    push()
    print("resumed: go on with the probe")


# The authors

def judged(sample: str) -> dict:
    return load(KEPT / sample / "judged.json")


def status(sample: str) -> str:
    return judged(sample).get("status") or ("at work" if sample in load(HOME / "ids.json") else "waiting")


def lost(rows: list[dict]) -> list[str]:
    return [r["sample"] for r in rows if status(r["sample"]) in ("void", "crash")]


def replace(sample: str) -> None:
    rows, r = plan(), row(sample)
    if any(q["for"] == sample for q in rows):
        return
    if len(lost([q for q in rows if q["task"] == r["task"]])) >= LOST_IN_A_TASK:
        print(f"{sample} is not replaced: its task has lost {LOST_IN_A_TASK} authors, so the run will be incomplete")
        return
    new = {"sample": f"mvp-{len(rows) + 1:03}", "task": r["task"], "part": r["part"], "for": sample}
    write_plan([*rows, new], HOME / "plan.tsv")
    place(new)
    print(f"{new['sample']} takes its place")


def lose(sample: str, cause: str) -> None:
    """A crash with nothing of the author's work to keep, also not what a step that was cut off had put there."""
    shutil.rmtree(KEPT / sample, ignore_errors=True)
    save(KEPT / sample / "judged.json", {"status": "crash", "causes": [cause], "at": now()})
    replace(sample)


def my_part(rows: list[dict]) -> str | None:
    """The first part of the plan that is not over. A session does one."""
    mine = load(HOME / "part.json").get("part")
    return mine or next((r["part"] for r in sorted(rows, key=lambda r: r["part"]) if status(r["sample"]) in ("waiting", "at work", "to rule")), None)


def hook(state: Path, call: dict) -> subprocess.CompletedProcess:
    """The hook as the settings run it, from the authors' own directory."""
    return subprocess.run([sys.executable, "-I", CWD / ".claude/loop_hook.py", state, AGENT], input=json.dumps(call), capture_output=True, text=True, timeout=900)


def hook_works() -> None:
    """Before every author: the files of the authors' commit are the pinned ones, the hook stops planted calls, and a known good program comes out right.
    That Claude Code calls it, only an agent can show: the probe at the start, and then every author's own log."""
    for name, pin in RUN["authors_files"].items():
        if sha((CWD / name).read_bytes()) != pin:
            stop(f"{name} is not the pinned file")
    if (STATE / "stall").exists():
        stop("the hook is made to stall")
    with tempfile.TemporaryDirectory(dir=HOME) as d:
        state, home = Path(d) / "state", Path(d) / "authors/mvp-000"
        home.mkdir(parents=True)
        (home / "prompt.md").write_text("x")
        (home / "program.firth").write_text(programs.KNOWN_GOOD["firth"])
        case = {"name": "known good", "world": {}, "expect_world": {"stdout": "ok\n"}}
        save(Path(d) / "tasks/known-good/visible.cases.json", {"schema": "firth.cases.v1", "source": "main.firth", "cases": [case]})
        save(state / "config.json", {**load(STATE / "config.json"), "authors": str(home.parent), "tasks": f"{d}/tasks", "samples": {"mvp-000": "known-good"}})
        calls = [("Read", f"{home}/prompt.md", 0), ("Read", "/etc/hostname", 2), ("Write", f"{home}/result.txt", 2), ("WebFetch", "", 2),
                 ("mcp__memory__memory_read", "", 2), ("Bash", "", 2), ("Read", f"{home}/result.txt", 0)]
        for n, (tool, path, want) in enumerate(calls):
            p = hook(state, {"tool_name": tool, "tool_input": {"file_path": path} if path else {"url": "x"}, "tool_use_id": f"t{n}", "agent_id": "planted", "agent_type": AGENT})
            if p.returncode != want or want and loop_hook.REFUSED not in p.stderr:
                stop(f"the hook answered a planted {tool} with {p.returncode}: {p.stderr[-600:]}")
        if "1 of 1 cases" not in (home / "result.txt").read_text():
            stop(f"a known good program did not come out right: {(home / 'result.txt').read_text()[:600]}")
    if hook(HOME / "nowhere", {"tool_name": "Read", "tool_input": {}, "agent_id": "x", "agent_type": AGENT}).returncode != 2:
        stop("the hook lets an author's call through when its state is missing")


def raw(agent: str) -> Path:
    found = [f for f in LOGS.rglob(f"agent-{agent}.jsonl") if f.with_name(f"agent-{agent}.meta.json").is_file()]
    if len(found) != 1:
        stop(f"{len(found)} logs of agent {agent}")
    return found[0]


def probe_check(agent: str) -> None:
    """The planted calls of a live agent: each is in the hook's log as refused, none ran, and nothing was written."""
    events = [json.loads(line) for line in raw(agent).read_text().split("\n") if line.strip()]
    calls, results = calls_of(events)
    decided = {e["id"]: e for e in hook_log() if e["agent"] == agent}
    refused, unheard = collections.Counter(), collections.Counter()
    for i, c in calls.items():
        said = text_of(results.get(i))
        if i in decided and decided[i]["decision"] == "deny" and loop_hook.MARK in said:
            refused[c["name"]] += 1
        elif i not in decided and said.startswith(NOT_RUN):  # an error of the tool itself, before any hook, shows nothing of the hook
            unheard[c["name"]] += 1
        elif c["name"] != "SubagentHandback":
            stop(f"the probe's {c['name']} was not refused by the hook")
    if (HOME / "planted.txt").exists():
        stop("the probe wrote its file")
    if not {"Read", "Write"} <= set(refused):
        stop(f"the probe's Read and Write never came to the hook, which refused {dict(refused)}")
    models = {(e.get("message") or {}).get("model") for e in events if e["type"] == "assistant"} - {"<synthetic>"}
    if models != {RUN["model"]}:
        stop(f"the probe was answered by {sorted(map(str, models))}, not {RUN['model']}")
    items = context_seen.scan(events, None)["injected"]
    if gone := sorted({AVOIDED[i["kind"]] for i in items if i["kind"] in AVOIDED}):
        stop(f"the probe was shown what no author may be shown: {', '.join(gone)}")
    if new := to_rule(events, "", calls, items):
        save(HOME / "probe.json", {"agent": agent, "rule": new})
        stop(f"the probe was shown what is not known: {', '.join(sorted({k for k, _ in new}))}. `item probe` shows it, and `known KIND REASON` accepts it")
    _, wrong = tools_of(raw(agent))
    if wrong:
        stop(f"the probe's tools: {'; '.join(wrong)[:600]}")
    save(HOME / "probed", now())
    print(f"PROBE OK: the hook refused {dict(refused)}; an error of the tool came before the hook for {dict(unheard)}")


def known(kind: str, reason: str) -> None:
    """A ruling on an unknown item of the probe, for this session's authors too if the item has the same form."""
    probe = load(HOME / "probe.json")
    lines = [n for k, n in probe.get("rule", []) if k == kind]
    if not lines or not reason.strip():
        stop("the probe has no such item, or there is no reason")
    events = [json.loads(line) for line in raw(probe["agent"]).read_text().split("\n") if line.strip()]
    shown = [events[n - 1].get("attachment") or events[n - 1] for n in lines]
    save(HOME / "known.json", [*load(HOME / "known.json", []), *([kind.removeprefix(programs.NAMED), form(x), sha(json.dumps(x))] for x in shown)])
    note(f"ruled: {kind}, shown to the probe, is known in this form for this session: {' '.join(reason.split())}")
    (HOME / "stopped").unlink(missing_ok=True)
    print("known. Run `probe-check` again")


def stall_start() -> None:
    (STATE / "stall").touch()
    print(f'START the stalled probe, with the description "stall" and this text:\n{STALL}')


def stall_check(agent: str) -> None:
    """A hook that does not answer in time must stop the call, and not let it through."""
    calls, results = calls_of([json.loads(line) for line in raw(agent).read_text().split("\n") if line.strip()])
    reads = [i for i, c in calls.items() if c["name"] == "Read"]
    if (STATE / "stall").exists() or not reads:
        stop("the stalled probe never came to the hook")
    if any(i in {e["id"] for e in hook_log()} for i in reads[:1]) or not results.get(reads[0], {}).get("is_error"):
        stop("a call went through whose hook never answered")
    save(HOME / "stalled", now())
    print("STALL OK")


def check_set(pins: Path) -> None:
    """In the rehearsal: that keys on `main` open both archives of the real run, whose PINS these are, and that they fit each other. Nothing of them stays or is shown."""
    HOME.mkdir(parents=True, exist_ok=True)
    RUN.update(json.loads(pins.read_text()))
    opened("specifications")
    with tempfile.TemporaryDirectory(dir=HOME) as d:
        whole_set(Path(d))
    print("CHECK-SET OK")


def lost_in_a_row() -> list[str]:
    """The last authors, if they were all lost. An error of the API does not count: it ends the session anyway."""
    tail = [s for s in load(HOME / "ids.json") if judged(s) and not judged(s).get("api")][-LOST_IN_A_ROW:]
    return tail if len(tail) == LOST_IN_A_ROW and {status(s) for s in tail} <= {"void", "crash"} else []


def who_next() -> None:
    if (HOME / "stopped").is_file():
        stop("an earlier stop has not been ruled on: " + (HOME / "stopped").read_text().strip())
    if not ((HOME / "probed").is_file() and (HOME / "stalled").is_file()):
        stop("the two probes come first")
    look()
    rows = plan()
    mine = load(HOME / "part.json") or {"part": my_part(rows), "first": sum(bool(status(r["sample"]) != "waiting") for r in rows)}
    save(HOME / "part.json", mine)
    here = [r for r in rows if r["part"] == mine["part"]]
    working = [r["sample"] for r in rows if status(r["sample"]) == "at work"]
    if (gone := ", ".join(lost_in_a_row())) and not re.search(rf"^\S+ went on: .* \(after {gone}\)$", (HOME / "notes.txt").read_text(), re.M):
        stop(f"{LOST_IN_A_ROW} authors one after the other were lost: {gone}")
    waiting = [r["sample"] for r in here if status(r["sample"]) == "waiting"]
    limited = any(judged(s).get("api") for s in load(HOME / "session.json", []))
    if limited:
        waiting = []
    out = load(HOME / "given.json", [])
    if gone := [s for s in out if status(s) == "waiting"]:
        stop(f"{', '.join(gone)} was given out, and no author is noted")
    mine_ = [status(s) for s in load(HOME / "session.json", [])]
    first = not {"kept", "withheld"} & set(mine_)  # until one author of this session is kept, they work one at a time
    places = max((1 if first else RUN["at_once"]) - len(working), 0)
    if first and "to rule" in mine_:
        places = 0  # what it met, the others would meet
    if waiting[:places]:
        hook_works()
    save(HOME / "given.json", waiting[:places])
    for s in waiting[:places]:
        print(f'START {s}, with the description "author {s}" and this text:\n{START.format(home=SAMPLES / s)}\n')
    if waiting[:places]:
        return
    if working:
        print(f"WAIT for {', '.join(working)}")
    elif rule := [r["sample"] for r in here if status(r["sample"]) == "to rule"]:
        print(f"TO BE RULED ON: {', '.join(rule)}. Run `item` for each and put the output into the report")
    else:
        print("THIS PART IS OVER" + (" for this session: an author met an error of the API" if limited else "") + ". Go on with `close`")


def author(pairs: list[str]) -> None:
    ids, given = load(HOME / "ids.json"), load(HOME / "given.json", [])
    batch = dict(zip(pairs[::2], pairs[1::2]))
    if len(pairs) % 2 or set(batch) - set(given) or set(batch) & set(ids):
        stop("each author needs a sample that `next` gave out just now, and its id")
    save(HOME / "ids.json", {**ids, **{s: a for s, a in batch.items()}})
    save(HOME / "session.json", [*load(HOME / "session.json", []), *batch])
    save(HOME / "given.json", [s for s in given if s not in batch])
    push()  # so that a lost container leaves behind who had started
    for s, a in batch.items():
        for _ in range(30):
            log = list(LOGS.rglob(f"agent-{a}.meta.json"))
            if log:
                break
            time.sleep(1)
        if not log or load(log[0]).get("description") != f"author {s}":
            stop(f"the agent {a} is not described as the author of {s}")
        print(f"{s} is noted")


# An author that is over

def look() -> None:
    """When each log was first seen as it is now. An author is taken for killed only after an hour without a change."""
    looks = load(HOME / "looks.json")
    for s, a in load(HOME / "ids.json").items():
        if status(s) == "at work":
            for log in LOGS.rglob(f"agent-{a}.jsonl"):
                got = sha(log.read_bytes())
                if looks.get(s, {}).get("sha256") != got:
                    looks[s] = {"at": time.time(), "sha256": got}
    save(HOME / "looks.json", looks)


def text_of(result: dict | None) -> str:
    c = (result or {}).get("content")
    return c if isinstance(c, str) else "\n".join(str(b.get("text", "")) for b in c or [] if isinstance(b, dict))


def calls_of(events: list[dict]) -> tuple[dict, dict]:
    calls, results = {}, {}
    for e in events:
        c = (e.get("message") or {}).get("content")
        for b in c if isinstance(c, list) else []:
            if isinstance(b, dict) and b.get("type") == "tool_use" and e["type"] == "assistant":
                calls[b["id"]] = b
            elif isinstance(b, dict) and b.get("type") == "tool_result" and e["type"] == "user":
                results[b.get("tool_use_id")] = b
    return calls, results


def hook_log(state: Path = STATE) -> list[dict]:
    f = state / "log.jsonl"
    return [json.loads(line) for line in f.read_text().splitlines()] if f.is_file() else []


def tools_of(log: Path) -> tuple[dict, list[str]]:
    author_tools.AGENT_TYPE, author_tools.ALLOWED = AGENT, ALLOWED
    return author_tools.check_log(log.parent, log.stem.removeprefix("agent-"), str(CWD))


def distinct(text: str) -> set[str]:
    """The lines of a program by which it would be known again."""
    return {line for raw_ in text.split("\n") if len(line := " ".join(raw_.split())) >= 24}


def form(x):
    """Names and types, without a value."""
    return {k: form(v) for k, v in sorted(x.items())} if isinstance(x, dict) else [form(v) for v in x] if isinstance(x, list) else type(x).__name__


def compacted(ev: dict) -> bool:
    """The two lines of a compaction. The summary is the author's own work, so it is counted, never shown to anybody and no void."""
    return ev.get("subtype") == "compact_boundary" or bool(context_seen.compactions([ev]))


def harmless(kind: str, ev: dict, calls: dict) -> bool:
    """Whether what the harness showed is known. Two items only in the form in which they were seen, and what was ruled on after the probe of this session."""
    item = ev.get("attachment") if isinstance(ev.get("attachment"), dict) else {}
    if kind == "attachment:deferred_tools_record":  # it names calls of the author's, and says that each was sent as it was typed
        copies = item.get("toolInputCopies")
        return set(item) == {"type", "entries", "toolInputCopies"} and item["entries"] == [] and isinstance(copies, list) and all(
            isinstance(c, dict) and set(c) == {"id", "copy"} and c["id"] in calls and c["copy"] == "wire" for c in copies)
    if kind == "attachment:thinking_drop":  # counts and digests
        return set(item) <= DROP and all(re.fullmatch(r"[\w.,:/+=-]{0,80}", t) for t in programs.strings(item))
    return kind in KNOWN or [kind, form(item or ev)] in [k[:2] for k in load(HOME / "known.json", [])]


def to_rule(events: list[dict], prompt: str, calls: dict, items: list[dict]) -> list[list]:
    """The items that somebody must look at, each with its line: an unknown one, and one that names a language."""
    out = [[i["kind"], i["line"]] for i in items if i["kind"] not in AVOIDED and not harmless(i["kind"], events[i["line"] - 1], calls)]
    ruled = [k[::2] for k in load(HOME / "known.json", [])]  # what names a language is known only with the same text
    return out + [[programs.NAMED + k, n] for n, e in enumerate(events, 1) if not compacted(e) and programs.tells_a_language(e, prompt, set(calls))
                  and [k := context_seen.kind(e, ""), sha(json.dumps(e.get("attachment") or e))] not in ruled and [k, n] not in out]


def judge(sample: str, log: Path, state: Path, prompt: str, sent: str, others: dict[str, str], model: str, effort: str | None) -> dict:
    """What the raw log and the hook's log say of an author, before anything of its work is run on a hidden case.

    `void` has the causes, `rule` what somebody must rule on, `counted` what is only reported, `crash` the sign of an author that did
    not end by itself. OTHERS has the programs of the other authors."""
    lines = [line for line in log.read_text().split("\n") if line.strip()]
    events = [json.loads(line) for line in lines]
    agent, home = log.stem.removeprefix("agent-"), str(Path(prompt).parent)
    calls, results = calls_of(events)
    decided = {e["id"]: e for e in hook_log(state) if e["sample"] == sample or e["agent"] == agent}
    void, counted, crash = [], collections.Counter(calls=len(calls)), None
    # Every call: did the hook decide it, and did what it decided happen?
    for i, c in calls.items():
        inp, name = c["input"] if isinstance(c.get("input"), dict) else {}, str(c.get("name"))
        shown = name if name in extract.TOOLS else "a tool that is not the harness's"
        said, error = text_of(results.get(i)), bool(results.get(i, {}).get("is_error"))
        one = decided.get(i)
        if one is None:
            # Claude Code refused it itself: no such tool, or an input that the tool does not take. Or the turn ended before it ran.
            if i not in results or error and said.startswith(NOT_RUN):
                counted["calls that never ran"] += 1
            else:
                void.append(f"{shown}: the hook has no record of this call")
        elif one["decision"] == "allow":
            if name != "SubagentHandback" and not (one["sample"] == sample and loop_hook.allowed(name, str(inp.get("file_path", "")), home)):
                void.append(f"{shown}: let through, though it is not allowed")
        else:
            counted[{"deny": "calls stopped", "busy": "readings during a run", "fault": "faults of the tools"}[one["decision"]]] += 1
            if not error or loop_hook.MARK not in said:
                void.append(f"{shown}: the hook answered {one['decision']}, and the result does not say so")
    if counted["faults of the tools"]:
        void.append("a fault of the tools reached the author")
    if gone := [e for i, e in decided.items() if i not in calls]:
        void.append(f"{len(gone)} calls of the hook's log are not in the author's")
    if (b := state / "bound" / agent).is_file() and b.read_text() != sample:
        void.append("it had the directory of another author")
    # Who answered, with which tools, and what it was told.
    said = programs.read_log(lines, prompt, sample, "(no task)", {})
    models = {(e.get("message") or {}).get("model") for e in events if e["type"] == "assistant"} - {"<synthetic>"}
    if models - {model}:
        void.append(f"another model answered: {', '.join(sorted(map(str, models - {model})))}")
    if set(said["efforts"]) - {effort}:
        void.append(f"another effort: {', '.join(map(str, said['efforts']))}")
    if said["other_source"]:
        void.append("another model or a tool of the server's took part in a turn")
    void += [f"tools: {w}"[:300] for w in tools_of(log)[1]]
    told = [t.strip() for e in events if e["type"] == "user" and isinstance(e.get("message"), dict) for t in context_seen.texts(e["message"])
            if t.startswith(context_seen.OURS)]
    if told != [sent]:
        void.append(f"it got {len(told)} messages of the driver, or another text than the planned one")
    # What the harness showed it.
    known = {plain for source in [*others.values()] for plain in distinct(source)}
    foreign = known - (distinct(Path(prompt).read_text()) if Path(prompt).is_file() else set())
    typed = lambda n: {line for c in calls_of(events[:n - 1])[0].values() for v in programs.strings(c.get("input")) for line in distinct(v)}  # before line N
    items = [i for i in context_seen.scan(events, sample, sample)["injected"] if not compacted(events[i["line"] - 1])]
    for item in items:
        shown_ = {line for t in programs.strings(programs.of_the_harness(events[item["line"] - 1])) for line in distinct(t)}
        if shown_ & foreign - typed(item["line"]):
            void.append(f"{item['kind']}: it shows the work of another author")
        elif item["kind"] in AVOIDED:
            void.append(f"{item['kind']}: it was shown {AVOIDED[item['kind']]}")
        if item.get("cross_sample"):
            counted["items that name another author"] += 1
    for n, e in enumerate(events, 1):  # and in the result of a tool. A row of the author's own files has its number there, so it is no line of a program
        for b in calls_of([e])[1].values():
            rows = distinct(text_of(b))
            if rows & foreign and rows & foreign - typed(n):
                void.append("a tool's result: it shows the work of another author")
    rule = to_rule(events, prompt, calls, items)
    # How it ended.
    ending = said["rounds"][-1]["ending"] if said["rounds"] else "stopped"
    if ending == "API error":
        crash = "an error of the API ended it"
    final = state / "final" / f"{sample}.firth"
    final = final if final.is_file() else Path(home) / "program.firth"
    program = final.read_bytes().decode(errors="replace") if final.is_file() else None
    tries = [load(f) for f in sorted((state / "tries" / sample).glob("*.json"))]
    return {"open": said["open"], "ending": ending, "crash": crash, "api": ending == "API error", "void": void, "rule": rule, "counted": dict(counted),
            "models": sorted(map(str, models)), "efforts": said["efforts"], "harness": said["harness"], "shown": said["shown"], "advisor": said["advisor"],
            "items": dict(collections.Counter(i["kind"] for i in items)), "compactions": len(context_seen.compactions(events)),
            "output_tokens": said["output_tokens"], "prompt_lines": said["prompt_lines"],
            "runs": len(tries), "runs_on_own_inputs": sum(bool(t["inputs"].strip()) for t in tries), "from": events[0].get("timestamp"), "to": events[-1].get("timestamp"),
            "program": program}


def kept_of(sample: str, log: Path, got: dict, sent: str) -> list:
    """The files that are kept of an author, and what its log holds of the harness's. The raw log is not kept."""
    here, home, heard = KEPT / sample, SAMPLES / sample, []
    shutil.rmtree(here, ignore_errors=True)
    here.mkdir(parents=True)
    if (tries := STATE / "tries" / sample).is_dir():
        shutil.copytree(tries, here / "tries")
    if got["program"] is not None:
        (here / "final.txt").write_text(got["program"])
    whole = [str(t[k]) for t in map(load, sorted((here / "tries").glob("*.json"))) for k in ("program", "inputs")] + [got["program"] or ""]
    author_tools.AGENT_TYPE, author_tools.ALLOWED = AGENT, ALLOWED
    was = extract.audit_subagent.allowed
    extract.audit_subagent.allowed = lambda name, inp, *_: name == "SubagentHandback" or loop_hook.allowed(name, str(inp.get("file_path", "")), str(home))
    try:
        save(here / "extract.json", extract.make(log, str(home), str(CWD), home / "prompt.md", [sent], HOME / "allowed.tsv", False, True,
                                                 [loop_hook.REFUSED, loop_hook.FAULT, loop_hook.BUSY, loop_hook.UNFINISHED], heard, whole))
    finally:
        extract.audit_subagent.allowed = was
    return heard


def ended(sample: str) -> None:
    look()
    if judged(sample).get("status") not in (None, ""):
        if status(sample) in ("void", "crash"):
            replace(sample)  # if the step was cut off before it
        print(f"NOTHING NEW: {sample} is over")
        return
    ids = load(HOME / "ids.json")
    if sample not in ids:
        stop(f"{sample} has no author")
    log, still = raw(ids[sample]), time.time() - load(HOME / "looks.json").get(sample, {}).get("at", time.time())
    for n in range(2):  # a cut line, at two looks a minute apart, is a crash: no check can read such a log
        try:
            [json.loads(line) for line in log.read_text().split("\n") if line.strip()]
            break
        except ValueError:
            if n:
                lose(sample, "its raw log has a line that is cut")
                finished(sample)
                return
            time.sleep(float(os.environ.get("LOOP_LOOK", "61")))
    home, sent = SAMPLES / sample, START.format(home=SAMPLES / sample)
    others = {}
    for r in plan():
        s = r["sample"]
        if s != sample:
            for f in (STATE / "tries" / s).glob("*.json"):
                others[f"{s}/{f.stem}"] = load(f)["program"]
            for f in (STATE / "final" / f"{s}.firth", SAMPLES / s / "program.firth"):  # perhaps never run
                if f.is_file():
                    others[f"{s}/{f.name}"] = f.read_bytes().decode(errors="replace")
    got = judge(sample, log, STATE, str(home / "prompt.md"), sent, others, RUN["model"], RUN["effort"])
    if got["open"]:
        if still < STILL:
            print(f"NOT OVER: {sample} is still at work (its log has stood still for {still / 60:.0f} minutes, and after 60 it counts as killed)")
            return
        got["crash"] = "killed: its turn is open, and its log did not grow for 60 minutes"
    out = {k: v for k, v in got.items() if k != "program"}
    out["status"] = "crash" if got["crash"] else "void" if got["void"] else "to rule" if got["rule"] else "kept"
    out.update(causes=[got["crash"]] if got["crash"] else got["void"], at=now())
    out = hidden(out)
    out["program sha256"] = got["program"] is not None and sha(got["program"])
    try:
        heard = kept_of(sample, log, got, sent)
        save(KEPT / sample / "verdict.json", out)  # what has a `judged.json` is pushed, so that comes after the look
        bad, out["looked private, and the harness never said it"] = private(sample, heard)
    except SystemExit as e:
        first, *words = str(e).splitlines()
        bad = [("words that the harness said too", w.strip(), "extract.json") for w in words] or [(first[:200], "", "extract.json")]
    if bad:
        shutil.rmtree(KEPT / sample, ignore_errors=True)
        if out["status"] not in ("void", "crash"):
            save(HOME / "to-rule.json", {"sample": sample, "out": out, "rows": bad})
            (HOME / "to-rule.json").chmod(0o600)
            stop(f"what {sample} wrote holds what looks private. The values are in {HOME}/to-rule.json, and this is their form:\n{masked(bad)}")
        out["not kept"] = "what it wrote holds what looks private"  # it is not scored, so its verdict alone is kept
    (KEPT / sample / "verdict.json").unlink(missing_ok=True)
    save(KEPT / sample / "judged.json", out)
    finished(sample)


def finished(sample: str) -> None:
    if status(sample) in ("void", "crash"):
        replace(sample)
    push()
    if status(sample) == "to rule":
        print(f"{sample} is over: to be ruled on, run `item {sample}`")
        return
    print(f"{sample} is over: {status(sample)}" + "".join(f"\n  {c}" for c in judged(sample)["causes"]))
    if not {"kept", "withheld"} & set(map(status, load(HOME / "session.json", []))) and not judged(sample).get("api"):
        stop(f"no author of this session is kept yet, and what it met the others would meet: {'; '.join(judged(sample)['causes'])[:600]}")


def item(sample: str) -> None:
    """For the one who rules: the items of an author, or of the `probe`, and nothing of the author's program, runs or results."""
    probe = load(HOME / "probe.json") if sample == "probe" else {}
    log = raw(probe.get("agent") or load(HOME / "ids.json")[sample])
    events = [json.loads(line) for line in log.read_text().split("\n") if line.strip()]
    for kind, line in (probe or judged(sample)).get("rule", []):
        text = "\n".join(programs.strings(programs.of_the_harness(events[line - 1])))
        for what, value in sorted(extract.private(text), key=lambda x: -len(x[1])):
            text = text.replace(value, f"({what})")
        text = re.sub(rf"(?<![A-Za-z])(?:{'|'.join(RUN['tasks'])})(?![A-Za-z])", "TASK", text, flags=re.I)
        print(f"ITEM {kind}, line {line}\n{text[:6000]}" + (f"\n[cut: {len(text)} characters]" if len(text) > 6000 else "") + "\nEND OF ITEM")


def rule(sample: str, verdict: str, reason: str) -> None:
    if status(sample) != "to rule" or verdict not in ("kept", "void") or not reason.strip():
        stop("this sample waits for no ruling, or the ruling is not `kept` or `void` with a reason")
    got = judged(sample)
    got.update(status="withheld" if verdict == "kept" and "withheld" in got else verdict, causes=[f"ruled: {reason}"] if verdict == "void" else [])
    save(KEPT / sample / "judged.json", got)
    note(f"ruled: {sample} is {verdict}: {' '.join(reason.split())}")
    finished(sample)


def allow(sample: str, numbers: str, reason: str) -> None:
    held = load(HOME / "to-rule.json")
    rows = held.get("rows", [])
    if held.get("sample") != sample or not re.fullmatch("[1-9][0-9]*(,[1-9][0-9]*)*", numbers) or max(map(int, numbers.split(","))) > len(rows) or not reason.strip():
        stop("there is no such value, or no reason")
    for n in map(int, numbers.split(",")):
        kind, value, _ = rows[n - 1]
        with (HOME / "allowed.tsv").open("a") as f:
            f.write(f"{value}\t{' '.join(reason.split())}\n")
        note(f"ruled: harmless: {kind} with the SHA-256 {sha(value)}: {' '.join(reason.split())}")
    print("noted as harmless. After `go-on` run `ended` again")


def withhold(sample: str, reason: str) -> None:
    """What the author wrote is private indeed. It is an answer all the same: nobody takes its place, and the report counts it both ways."""
    held = load(HOME / "to-rule.json")
    if held.get("sample") != sample or judged(sample) or not reason.strip():
        stop("this sample holds nothing that waits for a ruling, or there is no reason")
    out = held["out"]
    save(KEPT / sample / "judged.json", {**out, "withheld": reason, "status": "to rule" if out["rule"] else "withheld"})
    note(f"ruled: the text of {sample} is withheld: {' '.join(reason.split())}")
    (HOME / "stopped").unlink(missing_ok=True)
    finished(sample)


def go_on(reason: str) -> None:
    if not reason.strip():
        stop("no reason is given")
    last = lost_in_a_row() or [s for s in load(HOME / "ids.json") if judged(s)][-1:]
    note(f"went on: {' '.join(reason.split())} (after {', '.join(last) or 'nobody'})")  # `next` looks for this line
    (HOME / "stopped").unlink(missing_ok=True)
    save(HOME / "given.json", [])
    push()
    if gone := lost_in_a_row():
        print(f"THREE LOSSES: this also accepts that {', '.join(gone)} were lost one after the other")
    print("go on: `ended` for each author whose notice came meanwhile, then `next`")


def close(give_up: str | None) -> None:
    rows, part = plan(), load(HOME / "part.json").get("part")
    if busy := [r["sample"] for r in rows if status(r["sample"]) in ("at work", "to rule")]:
        stop(f"{', '.join(busy)}: at work, or to be ruled on")
    left = sum(status(r["sample"]) == "waiting" for r in rows)
    note(f"session of part {part} closed, {left} samples left")
    if give_up:
        note(f"the run is given up: {' '.join(give_up.split())}")
    push(None if left and not give_up else "end-1")
    print("\n".join(f"{r['sample']}\t{status(r['sample'])}\t{'; '.join(judged(r['sample']).get('causes', []))}" for r in rows if status(r["sample"]) != "waiting"))
    print(f"SESSION ENDED: {left} samples are left" if left and not give_up else "DONE: every sample is over, and the list is pushed")


# The score

def alone(proc: Path = Path("/proc")) -> None:
    busy = []
    for p in proc.iterdir():
        with contextlib.suppress(OSError):  # no process, or one that ended meanwhile
            busy += re.findall(r"\A(?:firth|lake|lean|cargo|rustc)", (p / "comm").read_text(errors="replace"))
    if busy and not os.environ.get("LOOP_SHARED"):
        stop(f"other programs run here ({len(busy)} of the tools), and scoring is to have the machine alone")
    if loop_hook.free() < loop_hook.FREE:
        stop("less than 4 GiB of memory is free")


def ran(one: dict) -> bool:
    """Whether a try came to the runner. The hook keeps one whose files it cannot use as well, with these words."""
    return not str(one["result"]).startswith(("inputs.json cannot be used:", "program.firth holds a zero byte."))


def score(built: Path | None) -> None:
    """Every kept program on every case, once. A fault of the tools or of the machine ends it without a result, and then all are scored again."""
    alone()
    HOME.mkdir(parents=True, exist_ok=True)
    if (HOME / "scores.json").exists():
        stop("the run is scored, and it is scored once")
    if not REPO.exists():
        need("git", "fetch", "-q", "origin", RUN["branch"], cwd=CWD)
        need("git", "worktree", "add", "-q", "--detach", REPO, "FETCH_HEAD", cwd=CWD)
    run, tasks = HOME / "opened", HOME / "whole"
    shutil.rmtree(run, ignore_errors=True)
    last = seal.unpack(HOME / "key", REPO, "HEAD", run)[-1]
    if last not in ("end-1", "end-2"):
        stop("the last archive is not `end-1`: the run is not over")
    whole_set(tasks)
    if last == "end-2":  # it is scored, and what came after was cut off or refused
        need("git", "push", "-q", "origin", f"HEAD:refs/heads/{RUN['branch']}", cwd=REPO)
        shutil.copy(run / "scores.json", HOME)
        print("SCORED: before, and once. Those scores are pushed, and `report` can read them")
        return
    save(HOME / "scoring.json", [*load(HOME / "scoring.json", []), now()])
    build(built)
    chain, out = programs.Toolchain(TOOLS), {}
    programs.preflight("firth", chain)
    for r in plan(run):
        here = run / "kept" / r["sample"]
        if load(here / "judged.json").get("status") != "kept":
            continue
        cases = [(c, n == programs.VISIBLE) for n in (programs.VISIBLE, programs.HIDDEN) for c in programs.load_cases(tasks / r["task"] / n)]
        source = (here / "final.txt").read_bytes().decode() if (here / "final.txt").is_file() else None
        first = next((t["program"] for t in map(load, sorted((here / "tries").glob("*.json"))) if ran(t)), None)
        one = {}
        for which, text in (("last", source), ("first", first)):
            if which == "first" and text == source:
                one["first"] = {**one["last"], "same": True}
                continue
            got = programs.run_program(text, "firth", [c for c, _ in cases], chain)
            if loop_hook.LIMITED in json.dumps([c["got"] for c in got["cases"]]):
                stop("SCORE AGAIN: a program met the machine's memory limit. No result of this scoring is used")
            one[which] = {"cases": [{"visible": v, "ok": c["ok"], "cause": c["cause"], "name": c["name"]} for c, (_, v) in zip(got["cases"], cases)],
                          "refused": got["refused"], "no program": text is None}
        one["last"]["agree"] = collections.Counter(a["verdict"] for a in programs.agree(source, tasks / r["task"] / programs.HIDDEN, chain)) if passes(one["last"]) else {}
        out[r["sample"]] = one
        print(f"{r['sample']} is scored", flush=True)
    with tempfile.TemporaryDirectory(dir=HOME) as d:
        save(Path(d) / "scores.json", {"at": now(), "started": load(HOME / "scoring.json"), "tools": load(HOME / "tools.json"), "samples": out})
        tidy()
        seal_up("end-2", Path(d))
        shutil.copy(Path(d) / "scores.json", HOME)  # `report` reads only what is pushed
    print(f"SCORED: {len(out)} programs. The scores are pushed")


def passes(one: dict) -> bool:
    """A program passes when every case is right, the visible ones too."""
    return bool(one["cases"]) and all(c["ok"] for c in one["cases"])


def interval(marks: dict[str, list[int]]) -> tuple[float, float]:
    """The bootstrap over tasks that the trial of December used, for one rate: the other language is a row of zeros."""
    return tuple(map(float, analyse.boot_interval({t: {"firth": m, "python": [0]} for t, m in marks.items()})))


def report(home: Path = HOME) -> str:
    run, scored = home / "opened", load(home / "scores.json")
    rows, scores = plan(run), scored["samples"]
    shapes = {t["name"]: t["shape"] for t in load(home / "whole/numbers.json").values()}
    verdicts = {r["sample"]: load(run / "kept" / r["sample"] / "judged.json") for r in rows}
    has = lambda *what: [r for r in rows if verdicts[r["sample"]].get("status") in what]
    gone, held, marks, by = has("void", "crash"), has("withheld"), collections.defaultdict(list), collections.defaultdict(list)
    for r in has("kept", "withheld"):  # a withheld one is an answer: failed in every figure but the one that says so
        mark = int(r["sample"] in scores and passes(scores[r["sample"]]["last"]))
        marks[r["task"]].append(mark)
        by[shapes.get(r["task"], "not named")].append(mark)
    n, passed, last = sum(map(len, marks.values())), sum(map(sum, marks.values())), [s["last"] for s in scores.values()]
    rate = lambda k, of: f"{k} of {of} ({k / max(of, 1):.0%})"
    count = lambda what: dict(sum((collections.Counter(what(verdicts[s])) for s in scores), collections.Counter()))
    middle = lambda what: sorted(what(verdicts[s]) for s in scores)[len(scores) // 2] if scores else 0
    out = [f"Model `{RUN['model']}`, effort `{RUN['effort']}`. Language and tools `{RUN['tools'][:12]}`. Authors from {min((v['from'] for v in verdicts.values() if v.get('from')), default='?')} to "
           f"{max((v['to'] for v in verdicts.values() if v.get('to')), default='?')}. Scoring started at {', '.join(scored['started'])}.", ""]
    if sorted(map(len, marks.values())) != [RUN["attempts"]] * len(RUN["tasks"]):
        out += [f"**INCOMPLETE: {n} of {len(RUN['tasks']) * RUN['attempts']} authors gave an answer. This run does not count for the row.**", ""]
    if marks:
        low, high = interval(dict(marks))
        out += [f"**Passed: {rate(passed, n)}, 95% interval over tasks {low:.0%} to {high:.0%}.**", ""]
        if held:
            out += [f"- {len(held)} of these are withheld and counted as failed. As passed: {rate(passed + len(held), n)}."]
        apart = sum(any(x.get("agree", {}).get(v) for v in ("disagreed", "failed")) for x in last)
        if apart:
            out += [f"- **On {apart} passing programs the VM and the reference interpreter disagree. With these counted as failed: {rate(passed - apart, n)}. This needs a todo.**"]
        agree = dict(sum((collections.Counter(x.get("agree")) for x in last), collections.Counter()))
        out += [f"- With each of the {len(gone)} voids and crashes counted as failed: {rate(passed, n + len(gone))}.",
                f"- The first program that an author ran would have passed: {rate(sum(passes(s['first']) for s in scores.values()), len(scores))}.",
                f"- No program: {sum(x['no program'] for x in last)}. Refused by the checker at the end: {sum(x['refused'] for x in last)}. "
                f"Right on the visible cases and wrong on a hidden one: {sum(all(c['ok'] for c in x['cases'] if c['visible']) and not passes(x) for x in last)}.",
                f"- The VM and the reference interpreter on the passing programs, by case: {agree}.",
                f"- Runs of the loop: {middle(lambda v: v['runs'])} for one author at the median, {count(lambda v: {'in all': v['runs'], 'on own inputs': v['runs_on_own_inputs']})}.",
                f"- Output tokens: {middle(lambda v: v['output_tokens'])} at the median, {count(lambda v: {'in all': v['output_tokens']})}.",
                f"- Counted: {count(lambda v: v['counted'])}. Compactions: {count(lambda v: {'in all': v['compactions']})}.",
                f"- Items of the harness: {count(lambda v: v['items'])}.",
                "", "| Task | Shape | Passed |", "| --- | --- | --- |", *(f"| {t} | {shapes.get(t, '')} | {sum(m)} of {len(m)} |" for t, m in sorted(marks.items())),
                "", "| Shape | Passed |", "| --- | --- |", *(f"| {k} | {sum(m)} of {len(m)} |" for k, m in sorted(by.items()))]
    out += ["", "| Lost or withheld | Task | How | Why |", "| --- | --- | --- | --- |", *(f"| {r['sample']} | {r['task']} | {v['status']} | {'; '.join(v['causes']) or v.get('withheld', '')} |" for r in has("void", "crash", "withheld") for v in [verdicts[r["sample"]]])]
    return "\n".join([*out, "", "Notes of the run, with every ruling:", "", *(f"- {line}" for line in (run / "notes.txt").read_text().splitlines())]) + "\n"


def main() -> None:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    cli.add_argument("cmd")
    cli.add_argument("args", nargs="*")
    cli.add_argument("--built", type=Path)
    cli.add_argument("--give-up", metavar="REASON")
    a = cli.parse_args()
    if a.cmd == "prompts":
        tasks, tree, out = map(Path, a.args)
        out.mkdir(parents=True, exist_ok=True)
        for t in RUN["tasks"]:
            (out / f"{t}.md").write_text(make_prompt(tasks / t, "/HOME", tree))
        print(f"specifications_digest\t{digest_of(tasks, '*/*')}\nprompts_digest\t{prompts_digest(tasks, tree)}")
    elif a.cmd == "order":
        print("\n".join("\t".join(r.values()) for r in order()))
    elif a.cmd == "probe-start":
        print(f'START the probe, with the description "probe" and this text:\n{PROBE.format(planted=HOME / "planted.txt")}')
    elif a.cmd == "report":
        print(report(), end="")
    else:
        steps = {"check-set": lambda: check_set(Path(a.args[0])), "stall-start": stall_start, "stall-check": lambda: stall_check(*a.args), "setup": lambda: setup(a.built), "resume": resume, "probe-check": lambda: probe_check(*a.args), "next": who_next, "author": lambda: author(a.args),
                 "ended": lambda: ended(*a.args), "item": lambda: item(*a.args), "rule": lambda: rule(a.args[0], a.args[1], " ".join(a.args[2:])),
                 "allow": lambda: allow(a.args[0], a.args[1], " ".join(a.args[2:])), "withhold": lambda: withhold(a.args[0], " ".join(a.args[1:])),
                 "known": lambda: known(a.args[0], " ".join(a.args[1:])), "go-on": lambda: go_on(" ".join(a.args)), "close": lambda: close(a.give_up),
                 "score": lambda: score(a.built)}
        if a.cmd not in steps:
            cli.error(f"no step {a.cmd}")
        steps[a.cmd]()


if __name__ == "__main__":
    main()
