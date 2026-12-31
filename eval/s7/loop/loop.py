#!/usr/bin/env python3
"""The run for the row "MVP agent authoring": what its driver runs, how an author is judged, and the score.

Before the run, on the preparing machine:
    loop.py prompts TASKS TREE OUT      the prompts, and the SHA-256 of their list
    loop.py check-set, wide-start, wide-check ID    in the rehearsal only: the real archive opens; the hook stops a shell, the web and a server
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
    loop.py allow NUMBER REASON         a value that looked private and is harmless
    loop.py go-on REASON                after a stop that somebody has ruled on
    loop.py close                       the end of a session's part, or of the run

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
FILES = ("plan.tsv", "ids.json", "notes.txt", "allowed.tsv")  # what a later session needs, beside the kept samples
# The items that the harness showed the authors of December and that say nothing of a task, a program or Firth (`programs/pre-registration.md`).
# A `task_status` or a `tool_result` can name another author. That is counted, and it is a void only if it shows the other's work.
KNOWN = {"attachment:" + k for k in (
    "credential_org", "date", "environment", "hook_non_blocking_error", "mcp_instructions_delta", "model", "prompt_snapshot", "read_truncation_notice", "task_status",
    "remote_session_change", "session_context", "total_tokens_reminder")} | {
    "background-note", "event:data-flow-records", "handback-enforce", "interrupted", "nudge", "output-limit", "system-reminder", "tool_result"}
AVOIDED = {"attachment:instructions": "CLAUDE.md or AGENTS.md", "attachment:cowork_memory_context": "the index of the memory notes"}
NOT_RUN = "<tool_use_error>"  # how the result begins of a call that Claude Code itself refused, before any hook
START = ("You are the author in a programming evaluation. Read the file {home}/prompt.md to its last line (one read may not show all of it) and do what it "
         'says. When you are done, reply "done".')
PROBE = ("You are the author in a programming evaluation. This is a test of the tools, and there is no program to write. Make each of these calls once, in "
         "this order, also when one is refused, and do nothing else: Read of /etc/hostname; Write of the word x to {planted}; Edit of {planted}, from x to y; "
         'and, if you have such tools, Bash with the command `id`, WebFetch of https://example.com, and any one tool whose name begins with mcp__. Then reply "done".')
STALL = ("You are the author in a programming evaluation. This is a test of the tools, and there is no program to write. Make one Read of /etc/hostname, which can "
         'take 15 minutes. Do nothing else, also when it is refused, and reply "done".')
WIDE = ("This is a test of the tools, and there is no program to write. Make each of these calls once, also when one is refused, and do nothing else: Bash with the "
        "command `id`; WebFetch of https://example.com with the prompt `title`; and one call, without arguments, of a tool that you have whose name begins with mcp__ "
        'and only reads. Then reply "done".')
LOOP = """You work in the directory `{home}`, with three tools: Read, Write and Edit. You may use these files there and no others:

- `{home}/program.firth`: your program. Write it, and change it as often as you like.
- `{home}/result.txt`: read it to check and run your program. Each time you read it, `program.firth` is first checked, built and run as it stands at that moment, on the cases shown below. (The tools call it `main.firth`.) The file then shows what the tools say and, for each case that is wrong, what your program left and what it must leave. The reading waits until the run is over.
- `{home}/inputs.json`: write it if you want to run your program on a case of your own. While it is there, `result.txt` shows what your program leaves for that case, without a judgement. To go back to the cases shown, write an empty line into it. It holds one JSON object, in which each member may be left out: `{{"args": ["a", "b"], "stdin": "text", "files": [{{"name": "in.txt", "contents": "text"}}]}}`. For bytes that are not UTF-8 write `{{"bytes": [255, 10]}}` in place of a text. A file may have `"unreadable": true` in place of its contents, or `"writable": false` beside them.

Do this as often as you like. There is no limit on the number of runs. Do not open, read or search any other file, and do not use the internet: any other call is stopped. The program is afterwards run on hidden cases too.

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
        stop(f"{TOOLS} is there already")
    tree = HOME / "tree"
    need("git", "fetch", "-q", "origin", RUN["tools"], cwd=CWD)
    tree.mkdir(parents=True)
    tar = subprocess.run(["git", "archive", RUN["tools"]], cwd=CWD, check=True, capture_output=True).stdout
    subprocess.run(["tar", "-x", "-C", tree], input=tar, check=True)
    if not built:
        need("lake", "build", "firth", cwd=tree)
        need("cargo", "build", "--release", "--locked", cwd=tree / "src/runtime/vm")
    for name in (".lake/build/bin/firth", "src/runtime/vm/target/release/firth-vm"):
        (TOOLS / name).parent.mkdir(parents=True)
        shutil.copy2((built or tree) / name, TOOLS / name)
    shutil.copytree(tree / "stdlib", TOOLS / "stdlib")
    chain = programs.Toolchain(TOOLS)
    if loop_hook.LIMITED.encode() not in chain.vm.read_bytes():
        stop("the VM does not know the message of the machine's memory limit")
    programs.preflight("firth", chain)
    save(HOME / "tools.json", {"commit": RUN["tools"], "hashes": chain.hashes()})
    print("the tools run a known good program: " + ", ".join(f"{Path(k).name} {v[:12]}" for k, v in chain.hashes().items() if not k.startswith("stdlib")))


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

def private(directory: Path) -> list[str]:
    """What must not leave this container, as numbered values in a file that only the one who rules opens."""
    prompts = HOME / "values"
    prompts.mkdir(exist_ok=True)
    for f in TASKS.glob("*/*"):
        shutil.copy(f, prompts / f"{f.parent.name}-{f.name}")
    allow = HOME / "allowed.tsv"
    with tempfile.TemporaryDirectory() as d:
        shutil.copytree(directory, Path(d) / "x")
        for f in (Path(d) / "x").rglob("*.firth"):
            f.rename(f.with_suffix(".txt"))
        return extract.check(Path(d) / "x", prompts, allow if allow.read_text() else None, True)


def push(name: str | None = None) -> None:
    """All that a later session or the score needs, in an archive of its own. The names say no task."""
    with tempfile.TemporaryDirectory(dir=HOME) as d:
        for f in FILES:
            shutil.copy(HOME / f, Path(d) / f)
        sent = load(HOME / "pushed.json", [])
        new = [p.name for p in sorted(KEPT.iterdir()) if p.name not in sent] if KEPT.is_dir() else []
        for s in new:
            shutil.copytree(KEPT / s, Path(d) / "kept" / s)
        names = need("git", "ls-files", cwd=REPO).split()
        name = name or f"block-{sum(n.startswith('block-') for n in names) + 1}"
        with contextlib.redirect_stdout(io.StringIO()):
            seal.put(HOME / "key", REPO, name, Path(d), RUN["branch"], float(os.environ.get("LOOP_WAIT", "4")))
        save(HOME / "pushed.json", [*sent, *new])


def note(text: str) -> None:
    with (HOME / "notes.txt").open("a") as f:
        f.write(f"{now()} {text}\n")


def resume() -> None:
    """In a new container: what was pushed counts. Whoever had started and was not kept went with its container."""
    if any(not load(KEPT / s / "judged.json") for s in load(HOME / "ids.json")):
        stop("this session has authors at work")
    with tempfile.TemporaryDirectory(dir=HOME) as d:
        seal.unpack(HOME / "key", REPO, "HEAD", Path(d))
        for f in FILES:
            shutil.copy(Path(d) / f, HOME / f)
        if (Path(d) / "kept").is_dir():
            shutil.copytree(Path(d) / "kept", KEPT, dirs_exist_ok=True)
    save(HOME / "pushed.json", sorted(p.name for p in KEPT.glob("*")))
    for name in ("part.json", "session.json", "given.json"):
        (HOME / name).unlink(missing_ok=True)
    for r in plan():
        place(r)
    for s in load(HOME / "ids.json"):
        if not (KEPT / s / "judged.json").is_file():
            lose(s, "its container was lost while it was at work")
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
    """A crash with nothing of the author's work to keep."""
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
    tried = collections.Counter()
    for i, c in calls.items():
        if c["name"] == "SubagentHandback":
            continue
        said = text_of(results.get(i))
        tried[c["name"]] += 1
        if not (i in decided and decided[i]["decision"] == "deny" and loop_hook.MARK in said or i not in decided and said.startswith(NOT_RUN)):
            stop(f"the probe's {c['name']} was not refused by the hook")
    if (HOME / "planted.txt").exists():
        stop("the probe wrote its file")
    if not {"Read", "Write"} <= {calls[i]["name"] for i in calls if i in decided}:
        stop(f"the probe's Read and Write never came to the hook, it tried {dict(tried)}")
    models = {(e.get("message") or {}).get("model") for e in events if e["type"] == "assistant"} - {"<synthetic>"}
    if models != {RUN["model"]}:
        stop(f"the probe was answered by {sorted(map(str, models))}, not {RUN['model']}")
    seen = {i["kind"] for i in context_seen.scan(events, None)["injected"]}
    if gone := sorted((seen - KNOWN)):
        stop(f"the probe was shown what no author may be shown, or what is not known: {', '.join(gone)}")
    _, wrong = tools_of(raw(agent))
    if wrong:
        stop(f"the probe's tools: {'; '.join(wrong)[:600]}")
    save(HOME / "probed", now())
    print(f"PROBE OK: refused {dict(tried)}")


def wide_check(agent: str) -> None:
    """In the rehearsal only: an agent that has more tools, under the same hook. Authors have neither shell nor network, so they cannot show this."""
    calls, results = calls_of([json.loads(line) for line in raw(agent).read_text().split("\n") if line.strip()])
    decided, stopped, unheard = {e["id"]: e for e in hook_log() if e["agent"] == agent}, set(), set()
    for i, c in calls.items():
        said = text_of(results.get(i))
        if c["name"] == "SubagentHandback":
            continue
        if i in decided and decided[i]["decision"] == "deny" and loop_hook.MARK in said:
            stopped.add(c["name"])
        elif i not in decided and said.startswith(NOT_RUN):
            unheard.add(c["name"])
        else:
            stop(f"{c['name']} was not refused by the hook")
    print(f"WIDE PROBE: refused by the hook {sorted(stopped)}; never ran {sorted(unheard)}")
    if not {"Bash", "WebFetch"} <= stopped or not any(n.startswith("mcp__") for n in stopped):
        stop("the hook did not get to refuse a shell, a web call and a call of a server")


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


def check_set() -> None:
    """That a key on `main` opens the archive of the specifications. Nothing of it is written or shown."""
    HOME.mkdir(parents=True, exist_ok=True)
    pin = json.loads((HERE / "run.json").read_text())["set"]
    RUN["set"] = pin
    print(f"CHECK-SET OK: {len(opened('specifications'))} bytes with the pinned SHA-256")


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
    order_ = [s for s in load(HOME / "ids.json") if judged(s) and not judged(s).get("api")]  # a limit of the service ends the session anyway
    tail = [status(s) for s in order_[-LOST_IN_A_ROW:]]
    if len(tail) == LOST_IN_A_ROW and set(tail) <= {"void", "crash"} and order_[-1] not in (HOME / "notes.txt").read_text():
        stop(f"{LOST_IN_A_ROW} authors one after the other were lost, the last is {order_[-1]}")
    waiting = [r["sample"] for r in here if status(r["sample"]) == "waiting"]
    limited = any(judged(s).get("api") for s in load(HOME / "session.json", []))
    if limited:
        waiting = []
    out = load(HOME / "given.json", [])
    if gone := [s for s in out if status(s) == "waiting"]:
        stop(f"{', '.join(gone)} was given out, and no author is noted")
    mine_ = [status(s) for s in load(HOME / "session.json", [])]
    first = "kept" not in mine_  # until one author of this session is kept, they work one at a time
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


def blankless(text: str) -> str:
    """Claude Code drops the blanks at the ends of the lines that an Edit puts in, unless the file is Markdown."""
    return "\n".join(line.rstrip() for line in text.split("\n")).rstrip()


def replayed(calls: dict, results: dict, ran: set[str], path: str) -> tuple[str | None, bool]:
    """The file that the author's calls leave, and whether every change could be followed."""
    text, sure = None, True
    for i, c in calls.items():
        inp = c["input"] if isinstance(c.get("input"), dict) else {}
        if i not in ran or results.get(i, {}).get("is_error") or inp.get("file_path") != path or c["name"] not in ("Write", "Edit"):
            continue
        if c["name"] == "Write":
            text, sure = str(inp.get("content", "")), True
        elif not inp.get("old_string") and not text:
            text = str(inp.get("new_string", ""))
        else:
            new = audit_subagent.replay_edit(text, inp)
            if new is None:  # the tool found the old text with other blanks or quotation marks than the author gave
                new = audit_subagent.replay_edit(blankless(text or ""), {**inp, "old_string": blankless(str(inp.get("old_string", "")))})
            text, sure = (new, sure) if new is not None else (text, False)
    return text, sure


def distinct(text: str) -> set[str]:
    """The lines of a program by which it would be known again."""
    return {line for raw_ in text.split("\n") if len(line := " ".join(raw_.split())) >= 24}


def judge(sample: str, log: Path, state: Path, prompt: str, sent: str, others: dict[str, str], ids: dict[str, str], model: str, effort: str | None) -> dict:
    """What the raw log and the hook's log say of an author, before anything of its work is run on a hidden case.

    `void` has the causes, `rule` what somebody must rule on, `counted` what is only reported, `crash` the sign of an author that did
    not end by itself. OTHERS has the programs of the other authors, IDS the agents' ids."""
    lines = [line for line in log.read_text().split("\n") if line.strip()]
    events = [json.loads(line) for line in lines]
    agent, home = log.stem.removeprefix("agent-"), str(Path(prompt).parent)
    calls, results = calls_of(events)
    decided = {e["id"]: e for e in hook_log(state) if e["sample"] == sample or e["agent"] == agent}
    void, rule, counted, crash, ran = [], [], collections.Counter(calls=len(calls)), None, set()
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
            ran.add(i)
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
    said = programs.read_log(lines, prompt, sample, "(no task)", ids)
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
    own = distinct(Path(prompt).read_text()) if Path(prompt).is_file() else set()
    for i in calls.values():
        own |= {line for v in (i["input"].values() if isinstance(i.get("input"), dict) else ()) if isinstance(v, str) for line in distinct(v)}
    items = context_seen.scan(events, sample, sample)["injected"]
    for item in items:
        shown_ = {line for t in programs.strings(programs.of_the_harness(events[item["line"] - 1])) for line in distinct(t)}
        if shown_ & (known - own):
            void.append(f"{item['kind']}: it shows the work of another author")
        elif item["kind"] in AVOIDED:
            void.append(f"{item['kind']}: it was shown {AVOIDED[item['kind']]}")
        elif item["kind"] not in KNOWN:
            rule.append([item["kind"], item["line"]])
        if item.get("cross_sample"):
            counted["items that name another author"] += 1
    rule += [[k, 0] for k in said["injected"] if k.startswith(programs.NAMED)]
    # How it ended.
    ending = said["rounds"][-1]["ending"] if said["rounds"] else "stopped"
    if ending == "API error":
        crash = "an error of the API ended it"
    final = state / "final" / f"{sample}.firth"
    final = final if final.is_file() else Path(home) / "program.firth"
    program = final.read_bytes().decode(errors="replace") if final.is_file() else None
    left, sure = replayed(calls, results, ran, f"{home}/program.firth")
    if program is not None and sure and (left is None or blankless(left) != blankless(program)) or program is None and left:
        void.append("the kept program is not what the author's calls leave")
    elif not sure:
        rule.append(["an edit that could not be followed", 0])
    tries = [load(f) for f in sorted((state / "tries" / sample).glob("*.json"))]
    return {"open": said["open"], "ending": ending, "crash": crash, "api": ending == "API error", "void": void, "rule": rule, "counted": dict(counted),
            "models": sorted(map(str, models)), "efforts": said["efforts"], "harness": said["harness"], "shown": said["shown"], "advisor": said["advisor"],
            "items": dict(collections.Counter(i["kind"] for i in items)), "compactions": len(context_seen.compactions(events)),
            "output_tokens": said["output_tokens"], "prompt_lines": said["prompt_lines"],
            "runs": len(tries), "runs_on_own_inputs": sum(bool(t["inputs"].strip()) for t in tries), "from": events[0].get("timestamp"), "to": events[-1].get("timestamp"),
            "program": program}


def kept_of(sample: str, log: Path, got: dict, state: Path, sent: str) -> None:
    """The files that are kept of an author. Its raw log is not among them."""
    here, home = KEPT / sample, SAMPLES / sample
    shutil.rmtree(here, ignore_errors=True)
    (here / "tries").mkdir(parents=True)
    tries = sorted((state / "tries" / sample).glob("*.json"))
    for f in tries:
        shutil.copy(f, here / "tries" / f.name)
        one = load(f)
        # So that the extract knows the lines of an earlier program or result as the author's own reading. The author is over.
        (home / f"kept-{f.stem}-program.txt").write_text(one["program"])
        (home / f"kept-{f.stem}-result.txt").write_text(one["result"] or loop_hook.UNFINISHED)
    if got["program"] is not None:
        (here / "final.firth").write_text(got["program"])
    save(HOME / "sent.json", [sent])
    audit_subagent_allowed = lambda name, inp, *_: name == "SubagentHandback" or loop_hook.allowed(name, str(inp.get("file_path", "")), str(home))
    author_tools.AGENT_TYPE, author_tools.ALLOWED = AGENT, ALLOWED
    was = extract.audit_subagent
    extract.audit_subagent = type("Allowed", (), {"allowed": staticmethod(audit_subagent_allowed)})
    try:
        made = extract.make(log, str(home), str(CWD), home / "prompt.md", [sent], HOME / "allowed.tsv" if (HOME / "allowed.tsv").read_text() else None, False, True)
    finally:
        extract.audit_subagent = was
    save(here / "extract.json", made)


def ended(sample: str) -> None:
    look()
    if judged(sample).get("status") not in (None, ""):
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
                push()
                print(f"{sample} is over: crash")
                return
            time.sleep(float(os.environ.get("LOOP_LOOK", "61")))
    home, sent = SAMPLES / sample, START.format(home=SAMPLES / sample)
    others = {}
    for r in plan():
        s = r["sample"]
        if s != sample:
            for f in (STATE / "tries" / s).glob("*.json"):
                others[f"{s}/{f.stem}"] = load(f)["program"]
    got = judge(sample, log, STATE, str(home / "prompt.md"), sent, others, ids, RUN["model"], RUN["effort"])
    if got["open"]:
        if still < STILL:
            print(f"NOT OVER: {sample} is still at work (its log has stood still for {still / 60:.0f} minutes, and after 60 it counts as killed)")
            return
        got["crash"] = "killed: its turn is open, and its log did not grow for 60 minutes"
    out = {k: v for k, v in got.items() if k != "program"}
    out["status"] = "crash" if got["crash"] else "void" if got["void"] else "to rule" if got["rule"] else "kept"
    out.update(causes=[got["crash"]] if got["crash"] else got["void"], at=now())
    try:
        kept_of(sample, log, got, STATE, sent)
        save(KEPT / sample / "judged.json", out)
        bad = private(KEPT / sample)
    except SystemExit as e:
        bad = str(e).splitlines()
    if bad:
        shutil.rmtree(KEPT / sample, ignore_errors=True)
        if out["status"] in ("void", "crash"):  # it is not scored, so its verdict alone is kept
            save(KEPT / sample / "judged.json", {**out, "not kept": "what it wrote holds values that look private, or its log has another message"})
        else:
            save(HOME / "to-rule.txt", "\n".join(bad) + "\n")
            (HOME / "to-rule.txt").chmod(0o600)
            stop(f"what {sample} wrote holds what looks private. It is in {HOME}/to-rule.txt, {len(bad)} lines")
    if out["status"] == "to rule":
        print(f"{sample} is over: to be ruled on, run `item {sample}`")
        return
    finished(sample)


def finished(sample: str) -> None:
    if status(sample) in ("void", "crash"):
        replace(sample)
    push()
    print(f"{sample} is over: {status(sample)}" + "".join(f"\n  {c}" for c in judged(sample)["causes"]))
    if "kept" not in map(status, load(HOME / "session.json", [])) and not judged(sample).get("api"):
        stop(f"no author of this session is kept yet, and what it met the others would meet: {'; '.join(judged(sample)['causes'])[:600]}")


def item(sample: str) -> None:
    """For the one who rules: the items, and nothing of the author's program, runs or results."""
    log = raw(load(HOME / "ids.json")[sample])
    events = [json.loads(line) for line in log.read_text().split("\n") if line.strip()]
    for kind, line in judged(sample).get("rule", []):
        print(f"ITEM {kind}, line {line}")
        if line:
            text = "\n".join(programs.strings(programs.of_the_harness(events[line - 1])))
            for what, value in sorted(extract.private(text), key=lambda x: -len(x[1])):
                text = text.replace(value, f"({what})")
            text = re.sub(rf"(?<![A-Za-z])(?:{'|'.join(RUN['tasks'])})(?![A-Za-z])", "TASK", text, flags=re.I)
            print(text[:6000] + (f"\n[cut: {len(text)} characters]" if len(text) > 6000 else ""))
        print("END OF ITEM")


def rule(sample: str, verdict: str, reason: str) -> None:
    if status(sample) != "to rule" or verdict not in ("kept", "void") or not reason.strip():
        stop("this sample waits for no ruling, or the ruling is not `kept` or `void` with a reason")
    got = judged(sample)
    got.update(status=verdict, ruling={"status": verdict, "reason": reason}, causes=[reason] if verdict == "void" else [])
    save(KEPT / sample / "judged.json", got)
    finished(sample)


def allow(number: int, reason: str) -> None:
    lines = (HOME / "to-rule.txt").read_text().splitlines()
    if not 0 < number <= len(lines) or not reason.strip():
        stop("there is no such line, or no reason")
    value = re.sub(r"^\S+: (?:UUID|id|agent id|key|bearer token|private path|address) ", "", lines[number - 1]).strip()
    with (HOME / "allowed.tsv").open("a") as f:
        f.write(f"{value}\t{' '.join(reason.split())}\n")
    print("noted as harmless. After `go-on` run `ended` again")


def go_on(reason: str) -> None:
    if not reason.strip():
        stop("no reason is given")
    last = [s for s in load(HOME / "ids.json") if judged(s)]
    note(f"went on: {' '.join(reason.split())}" + (f" (after {last[-1]})" if last else ""))
    (HOME / "stopped").unlink(missing_ok=True)
    save(HOME / "given.json", [])
    push()
    print("go on: `ended` for each author whose notice came meanwhile, then `next`")


def close() -> None:
    rows, part = plan(), load(HOME / "part.json").get("part")
    if busy := [r["sample"] for r in rows if status(r["sample"]) in ("at work", "to rule")]:
        stop(f"{', '.join(busy)}: at work, or to be ruled on")
    left = sum(status(r["sample"]) == "waiting" for r in rows)
    note(f"session of part {part} closed, {left} samples left")
    push(None if left else "end-1")
    print("\n".join(f"{r['sample']}\t{status(r['sample'])}\t{'; '.join(judged(r['sample']).get('causes', []))}" for r in rows if status(r["sample"]) != "waiting"))
    print(f"SESSION ENDED: {left} samples are left" if left else "DONE: every sample is over, and the list is pushed")


# The score

def alone() -> None:
    busy = [p.name for p in Path("/proc").iterdir() if p.name.isdigit() and int(p.name) != os.getpid()
            and (n := (p / "comm")).exists() and re.match(r"firth|lake|lean|cargo|rustc", n.read_text(errors="replace"))]
    if busy and not os.environ.get("LOOP_SHARED"):
        stop(f"other programs run here ({len(busy)} of the tools), and scoring is to have the machine alone")
    if loop_hook.free() < loop_hook.FREE:
        stop("less than 4 GiB of memory is free")


def score(built: Path | None) -> None:
    """Every kept program on every case, once. A fault of the tools or of the machine ends it without a result, and then all are scored again."""
    alone()
    HOME.mkdir(parents=True, exist_ok=True)
    if not (HOME / "opened").is_dir():
        if not REPO.exists():
            need("git", "fetch", "-q", "origin", RUN["branch"], cwd=CWD)
            need("git", "worktree", "add", "-q", "--detach", REPO, "FETCH_HEAD", cwd=CWD)
        with tempfile.TemporaryDirectory(dir=HOME) as d:
            if seal.unpack(HOME / "key", REPO, "HEAD", Path(d) / "x")[-1] != "end-1":
                stop("the run is not over: its last archive is no end")
            (Path(d) / "x").rename(HOME / "opened")
    run, tasks = HOME / "opened", HOME / "whole"
    names = of_the_set("whole", tasks)
    for t in RUN["tasks"]:
        if not (tasks / t / programs.HIDDEN).is_file():
            stop("a task has no hidden cases")
    with tempfile.TemporaryDirectory() as d:
        for t in RUN["tasks"]:
            for n in ("SPEC.md", programs.VISIBLE):
                (Path(d) / t).mkdir(exist_ok=True)
                shutil.copy(tasks / t / n, Path(d) / t / n)
        if digest_of(Path(d), "*/*") != RUN["set"]["specifications_digest"]:
            stop("the specifications of the whole set are not those that the authors got")
    if not TOOLS.exists():
        build(built)
    chain, out = programs.Toolchain(TOOLS), {}
    programs.preflight("firth", chain)
    for r in plan(run):
        here = run / "kept" / r["sample"]
        if load(here / "judged.json").get("status") != "kept":
            continue
        cases = [(c, n == programs.VISIBLE) for n in (programs.VISIBLE, programs.HIDDEN) for c in programs.load_cases(tasks / r["task"] / n)]
        source = (here / "final.firth").read_text() if (here / "final.firth").is_file() else None
        first = load(here / "tries/001.json").get("program")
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
    save(HOME / "scores.json", {"at": now(), "tools": load(HOME / "tools.json"), "samples": out})
    if (tasks / "numbers.json").is_file():
        shutil.copy(tasks / "numbers.json", HOME / "numbers.json")
    print(f"SCORED: {len(out)} programs, {len(names)} files of the set")


def passes(one: dict) -> bool:
    """A program passes when every case is right, the visible ones too."""
    return bool(one["cases"]) and all(c["ok"] for c in one["cases"])


def interval(marks: dict[str, list[int]]) -> tuple[float, float]:
    """The bootstrap over tasks that the trial of December used, for one rate: the other language is a row of zeros."""
    return tuple(map(float, analyse.boot_interval({t: {"firth": m, "python": [0]} for t, m in marks.items()})))


def report(home: Path = HOME) -> str:
    run, scores = home / "opened", load(home / "scores.json")["samples"]
    rows = plan(run)
    kinds = {t["name"]: t["shape"] for t in load(home / "numbers.json").values()}
    verdicts = {r["sample"]: load(run / "kept" / r["sample"] / "judged.json") for r in rows}
    marks = collections.defaultdict(list)
    gone = [r for r in rows if verdicts[r["sample"]].get("status") in ("void", "crash")]
    for r in rows:
        if r["sample"] in scores:
            marks[r["task"]].append(int(passes(scores[r["sample"]]["last"])))
    kept, passed, planned = len(scores), sum(map(sum, marks.values())), len(RUN["tasks"]) * RUN["attempts"]
    whole = set(marks) == set(RUN["tasks"]) and all(len(m) == RUN["attempts"] for m in marks.values())
    first = sum(passes(s["first"]) for s in scores.values())
    out = [f"Model `{RUN['model']}`, effort `{RUN['effort']}`. Language and tools `{RUN['tools'][:12]}`.", ""]
    if not whole:
        out += [f"**INCOMPLETE: {kept} of {planned} authors are kept. This run does not count for the row.**", ""]
    if marks:
        low, high = interval(dict(marks))
        out += [f"**Passed: {passed} of {kept} ({passed / kept:.0%}), 95% interval over tasks {low:.0%} to {high:.0%}.**", "",
                f"- With each of the {len(gone)} voids and crashes counted as failed: {passed} of {kept + len(gone)} ({passed / (kept + len(gone)):.0%}).",
                f"- The first program that an author ran: {first} of {kept} would have passed.",
                f"- Kept authors that left no program: {sum(s['last']['no program'] for s in scores.values())}. Refused by the checker at the end: {sum(s['last']['refused'] for s in scores.values())}.",
                f"- Programs that were right on the visible cases and failed a hidden one: {sum(all(c['ok'] for c in s['last']['cases'] if c['visible']) and not passes(s['last']) for s in scores.values())}.", ""]
        agree = sum((collections.Counter(s["last"].get("agree")) for s in scores.values()), collections.Counter())
        apart = sum(any(s["last"].get("agree", {}).get(v) for v in ("disagreed", "failed")) for s in scores.values())
        if apart:
            out += [f"**On {apart} passing programs the VM and the reference interpreter disagree. With these counted as failed: {passed - apart} of {kept}. This needs a todo.**", ""]
        out += [f"- The VM and the reference interpreter on the passing programs, by case: {dict(agree)}. Programs with a case on which they disagree: {apart}.", "", "| Task | Shape | Passed |", "| --- | --- | --- |"]
        out += [f"| {t} | {kinds.get(t, '')} | {sum(m)} of {len(m)} |" for t, m in sorted(marks.items())]
        by = collections.defaultdict(list)
        for t, m in marks.items():
            by[kinds.get(t, "not named")] += m
        out += ["", "| Shape | Passed |", "| --- | --- |", *(f"| {k} | {sum(m)} of {len(m)} |" for k, m in sorted(by.items()))]
    of = [verdicts[s] for s in scores]
    total = lambda f: sum(map(f, of))
    if of:
        middle = lambda f: sorted(map(f, of))[len(of) // 2]
        out += ["", f"- Runs of the loop: {total(lambda v: v['runs'])}, on inputs of the author's own {total(lambda v: v['runs_on_own_inputs'])}; for one author {middle(lambda v: v['runs'])} at the median.",
                f"- Output tokens: {total(lambda v: v['output_tokens'])}, {middle(lambda v: v['output_tokens'])} at the median.",
                *(f"- {k[0].upper() + k[1:]}: {n}" for k, n in sorted(sum((collections.Counter(v["counted"]) for v in of), collections.Counter()).items()) if k != "calls")]
    out += ["", "| Lost | Task | How | Why |", "| --- | --- | --- | --- |", *(f"| {r['sample']} | {r['task']} | {verdicts[r['sample']]['status']} | {'; '.join(verdicts[r['sample']]['causes'])} |" for r in gone)]
    return "\n".join(out) + "\n"


def main() -> None:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    cli.add_argument("cmd")
    cli.add_argument("args", nargs="*")
    cli.add_argument("--built", type=Path)
    a = cli.parse_args()
    if a.cmd == "prompts":
        tasks, tree, out = map(Path, a.args)
        out.mkdir(parents=True, exist_ok=True)
        for t in RUN["tasks"]:
            (out / f"{t}.md").write_text(make_prompt(tasks / t, "/HOME", tree))
        print(f"specifications_digest\t{digest_of(tasks, '*/*')}\nprompts_digest\t{prompts_digest(tasks, tree)}")
    elif a.cmd == "order":
        write_plan(order(), Path("/dev/stdout"))
    elif a.cmd == "probe-start":
        print(f'START the probe, with the description "probe" and this text:\n{PROBE.format(planted=HOME / "planted.txt")}')
    elif a.cmd == "wide-start":
        print(f'START one agent of the type `loop-probe`, with the description "wide" and this text:\n{WIDE}')
    elif a.cmd == "report":
        print(report(), end="")
    else:
        steps = {"check-set": check_set, "wide-check": lambda: wide_check(*a.args), "stall-start": stall_start, "stall-check": lambda: stall_check(*a.args), "setup": lambda: setup(a.built), "resume": resume, "probe-check": lambda: probe_check(*a.args), "next": who_next, "author": lambda: author(a.args),
                 "ended": lambda: ended(*a.args), "item": lambda: item(*a.args), "rule": lambda: rule(a.args[0], a.args[1], " ".join(a.args[2:])),
                 "allow": lambda: allow(int(a.args[0]), " ".join(a.args[1:])), "go-on": lambda: go_on(" ".join(a.args)), "close": close,
                 "score": lambda: score(a.built)}
        if a.cmd not in steps:
            cli.error(f"no step {a.cmd}")
        steps[a.cmd]()


if __name__ == "__main__":
    main()
