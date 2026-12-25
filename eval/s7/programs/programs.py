#!/usr/bin/env python3
"""Prompt, run, score and give feedback on whole programs, in Firth and in Python
(`todo.s7-real-software-tier`).

A task is a directory with `SPEC.md`, `visible.cases.json` and, when answers are
scored, `hidden.cases.json`. The case files are `firth.cases.v1` with `world` and
`expect_world` (`docs/getting-started.md`), so one file serves both languages and
`firth test`. A case that expects a fault or gives a stack is refused: it means
nothing in Python. A hidden case that turns on a 64-bit bound, on bytes that are
not UTF-8, or on line ends and Python's text mode ends its name with the marks in
brackets, such as `a sum past the bound [int64]`; `analyse.py` reads them.

    programs.py prompt TASK --lang L               the author's prompt
    programs.py take ANSWER [--after SOLUTIONS]    solutions-N.json
    programs.py run SOLUTIONS --task TASK --lang L results-N.json, on the visible cases
    programs.py repair SOLUTIONS RESULTS --lang L  repair-N.md, or nothing
    programs.py log LOG --prompt P --sample S --task T --ids IDS
                                                   log.json, what the raw log shows
    programs.py statuses --plan TSV --kept DIR --known FILE
                                                   the status that each sample's files give
    programs.py score --plan TSV --kept DIR --known FILE --tasks DIR [--samples 3] [--pool]
                                                   hidden-N.json in every kept sample
    programs.py agree --plan TSV --kept DIR --tasks DIR
                                                   agree.json: `firth test` on the passing
                                                   Firth answers

Every program runs in the sandbox of `isolate.py`, as a fresh user with no
network, so `run` and `score` need root. A mark is written as the last step before
the program starts. Without it the author's code did not run, so the start is tried
again and then the command stops: that is never the program's failure. An answer
passes when every visible and every hidden case passes. `stdin_rest` is not compared,
since it cannot be seen for Python. The Firth toolchain is a directory laid out as a
checkout, holding only `firth`, `firth-vm` and `stdlib/`. It cannot be under
`/tmp`, which the sandbox replaces.
"""
from __future__ import annotations

import argparse
import collections
import csv
import functools
import hashlib
import json
import os
import re
import secrets
import shutil
import site
import subprocess
import sys
import tempfile
import time
import unicodedata
from datetime import datetime
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path[:0] = [str(Path(__file__).resolve().parents[1]), str(Path(__file__).resolve().parents[1] / "harder")]
import harness  # noqa: E402
import isolate  # noqa: E402
from author_tools import ALLOWED  # noqa: E402
from audit_subagent import errored  # noqa: E402
from context_seen import DONE, LIMIT, OURS, REMINDER, background_note  # noqa: E402

SECONDS = 60
MEMORY = 2**30  # of each process's own data
PROCESSES = 256
FILE_LIMIT = 16 * 2**20
TOTAL_LIMIT, FILES_LIMIT = 64 * 2**20, 1000  # of everything a program leaves in its directory
PYTHON = (3, 13)  # what the prompt promises
EFFORT = {"claude-sonnet-5-5": "medium"}  # as the pre-registration has it; the log of another model names none
VOIDS_CLOSE = 3  # voids and crashes that close a cell
STARTS = 3  # how often a start is tried
KILLED = b"unshare: sigprocmask unblock failed: Invalid argument\n"  # what is left of a program killed from outside
FEEDBACK_CHARS = 20_000
KEEP = 20_000  # bytes of each output kept in a results file
KEEP_LAST = 500  # and of its end, where a tool says why it stopped, when the output is longer
BUILD_SECONDS = 600
AGREE_SECONDS, AGREE_BYTES, AGREE_FUEL = 120, 8 * 1024, 1_000_000
PROGRAM = {"firth": "main.image", "python": "main.py"}
SHOWN_FILES = 20  # the files of one case kept in a results file
UNREADABLE = b"this file cannot be read\n"  # what an unreadable file holds
VISIBLE, HIDDEN = "visible.cases.json", "hidden.cases.json"
KNOWN_GOOD = {"firth": ': main (w:World^linear -- w:World^linear)\n  "ok\\n" prim io.write-out;\n',
              "python": 'print("ok")\n'}


# Cases

def octets(text) -> bytes:
    """The bytes of a text in a case file."""
    return bytes(text["bytes"]) if isinstance(text, dict) else text.encode()


def text_of(data: bytes):
    """DATA as a text of a case file. Of more than KEEP bytes, only the first KEEP and the last KEEP_LAST, marked as cut.
    `run_case` judges the whole output, and `show` gives an author the first part alone."""
    if len(data) > KEEP:
        return {"first": text_of(data[:KEEP]), "last": text_of(data[-KEEP_LAST:]), "length": len(data),
                "sha256": hashlib.sha256(data).hexdigest()}
    try:
        return data.decode()
    except UnicodeDecodeError:
        return {"bytes": list(data)}


def load_cases(path: Path) -> list[dict]:
    """The cases, each with every member of `world` and `expect_world` filled in."""
    out = []
    for case in json.loads(path.read_text())["cases"]:
        name = case["name"]
        if "expect_world" not in case or case.get("stack") or case.get("entry", "main") != "main":
            raise SystemExit(f"{path}: {name}: not a case of a whole program `main` with `expect_world`")
        world = {"stdin": "", "args": [], "files": [], **case.get("world", {})}
        want = {"stdout": "", "stderr": "", "status": 0, "files": world["files"], **case["expect_world"]}
        want.pop("stdin_rest", None)
        if any(octets(f["name"]) in (b"main.py", b"main.image") for f in world["files"] + want["files"]):
            raise SystemExit(f"{path}: {name}: a file has the name of the program itself")
        if any(b"\0" in octets(a) for a in world["args"]):
            raise SystemExit(f"{path}: {name}: no command line can hold an argument with a zero byte")
        out.append({"name": name, "world": world, "want": want})
    return out


# Running one program

class Toolchain:
    """The `firth` and `firth-vm` under ROOT, a directory laid out as a checkout."""

    def __init__(self, root: Path):
        self.root = Path(os.path.realpath(root))
        self.firth = self.root / ".lake/build/bin/firth"
        self.vm = self.root / "src/runtime/vm/target/release/firth-vm"

    def hashes(self) -> dict[str, str]:
        files = [self.firth, self.vm, *sorted((self.root / "stdlib").rglob("*.firth"))]
        return {str(f.relative_to(self.root)): hashlib.sha256(f.read_bytes()).hexdigest() for f in files}


class Broken(Exception):
    """The tools and not the program failed, as far as this one run shows."""


def tool(chain: Toolchain, args: list[str], cwd: Path, seconds: int = BUILD_SECONDS) -> tuple[int, str]:
    """Run `firth ARGS` in CWD, outside the sandbox: it runs nothing the author wrote."""
    try:
        p = subprocess.run([str(chain.firth), *args], cwd=cwd, capture_output=True, timeout=seconds,
                           stdin=subprocess.DEVNULL, env=isolate.sandbox_env())
    except subprocess.TimeoutExpired:
        raise Broken(f"firth {args[0]} ran past {seconds} s") from None
    out = (p.stdout + p.stderr).decode(errors="replace")
    # 64: `build` found no program `main`, or one of another type.
    if p.returncode not in (0, 64, 65, 66, 67):
        raise Broken(f"firth {args[0]} ended with {p.returncode}: {out[-2000:]}")
    return p.returncode, out


def lay_out(work: Path, files: list[dict]) -> None:
    for f in files:
        path = Path(os.fsdecode(os.path.join(os.fsencode(work), octets(f["name"]))))
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(UNREADABLE if f.get("unreadable") else octets(f["contents"]))
        path.chmod((0 if f.get("unreadable") else 0o444) | (0 if f.get("writable") is False else 0o200))


def left(work: Path, program: str, source: bytes) -> dict[bytes, bytes | None]:
    """Every file under WORK but the program: its contents, or None for one that is
    not a plain file. A directory is listed when it is empty, and the program when
    it was changed."""
    out: dict[bytes, bytes | None] = {}
    top = os.fsencode(work)
    for here, dirs, files in os.walk(top):
        for name in files + [d for d in dirs if os.path.islink(os.path.join(here, d))]:
            path = os.path.join(here, name)
            plain = os.path.isfile(path) and not os.path.islink(path)
            out[os.path.relpath(path, top)] = Path(os.fsdecode(path)).read_bytes() if plain else None
        if here != top and not dirs and not files:
            out[os.path.relpath(here, top) + b"/"] = None
    if out.get(program.encode()) == source:
        del out[program.encode()]
    return out


class NotStarted(harness.ToolchainError):
    """The sandbox failed before the program started. Nothing is scored or shown."""


# Standard input comes from descriptor {0} and the mark goes to {1}. The program gets
# neither, so it can neither see the mark nor make it.
LAUNCH = 'printf started >&{1}; exec 0<&{0} {0}<&- {1}>&-; exec "$@"'


def hidden_packages() -> tuple[str, ...]:
    """The directories of installed packages, which `python3 -I` would still show."""
    return tuple(d for d in map(os.path.realpath, site.getsitepackages()) if os.path.isdir(d))


def run_case(command: list, program: str, code: bytes, case: dict, tools: tuple[str, ...]) -> dict:
    """`run_once`, tried again when the program did not start, with the number of starts."""
    for n in range(STARTS):
        try:
            return {**run_once(command, program, code, case, tools), "starts": n + 1}
        except NotStarted:
            if n == STARTS - 1:
                raise
            time.sleep(1)
    raise AssertionError


def run_once(command: list, program: str, code: bytes, case: dict, tools: tuple[str, ...]) -> dict:
    """Run COMMAND with the case's arguments in a fresh directory that holds the
    case's files and CODE as PROGRAM, and compare what it left, byte for byte."""
    world, want, firth = case["world"], case["want"], program == PROGRAM["firth"]
    top = Path(tempfile.mkdtemp(dir="/var/tmp", prefix="s7programs-"))
    try:
        work = top / "work"
        work.mkdir()
        # A file system of fixed size, so no program can fill the disk.
        subprocess.run(["mount", "-t", "tmpfs", "-o", f"mode=755,size={TOTAL_LIMIT},nr_inodes={FILES_LIMIT}",
                        "tmpfs", str(work)], check=True)
        lay_out(work, world["files"])
        (work / program).write_bytes(code)
        uid = isolate.fresh_uid()
        isolate.hand_over(work, uid)
        (top / "in").write_bytes(octets(world["stdin"]))
        status, token = None, f"start-{secrets.token_hex(16)}"
        with (open(top / "in", "rb") as given, open(top / "out", "wb") as out, open(top / "err", "wb") as err,
              open(top / "mark", "wb") as mark):
            # The streams are the program's own, so it may also open /dev/stdin and the like.
            for f in (given, out, err):
                os.fchown(f.fileno(), uid, uid)
            launch = LAUNCH.format(given.fileno(), mark.fileno())
            limited = ["prlimit", f"--fsize={FILE_LIMIT}", f"--nproc={PROCESSES}",
                       *([] if firth else [f"--data={MEMORY}"]), "--",
                       "bash", "-c", launch, token, *command, *(octets(a) for a in world["args"])]
            boxed = isolate.sandbox_command(work, limited, network=False, uid=uid, tools=tools,
                                            hide=() if firth else hidden_packages(),
                                            scratch=f"size={TOTAL_LIMIT},nr_inodes={FILES_LIMIT}")
            try:
                status = isolate.contained(boxed, timeout=SECONDS, stdout=out, stderr=err, env=isolate.sandbox_env(),
                                           pass_fds=(given.fileno(), mark.fileno())).returncode
            except subprocess.TimeoutExpired:
                pass
        stdout, stderr = (top / "out").read_bytes(), (top / "err").read_bytes()
        # `bash` names itself by the token when it cannot start the command.
        if (top / "mark").read_bytes() != b"started" or status in (126, 127) and stderr.startswith(token.encode()):
            raise NotStarted(f"the program did not start: status {status}, {stderr.decode(errors='replace')[-500:]}")
        space = os.statvfs(work)
        files = left(work, program, code)
    finally:
        subprocess.run(["umount", "-l", str(top / "work")], stderr=subprocess.DEVNULL)
        shutil.rmtree(top, ignore_errors=True)
    if firth and status in (64, 65, 69):  # its own refusals; a program's status is at most 63
        raise Broken(f"firth run ended with {status}: {stderr.decode(errors='replace')[-2000:]}")
    if status == 1 and stderr.endswith(KILLED) or firth and status == 137:
        raise Broken(f"the program was killed from outside: status {status}")
    wanted = {octets(f["name"]): UNREADABLE if f.get("unreadable") else octets(f["contents"])
              for f in want["files"]}
    differs = [k for k, same in (("stdout", stdout == octets(want["stdout"])),
                                 ("stderr", stderr == octets(want["stderr"])),
                                 ("status", status == want["status"]), ("files", files == wanted)) if not same]
    last = (stderr.rstrip().splitlines() or [b""])[-1]
    # Firth removes a file it could not write whole, so a full directory can look nearly full.
    full = 16 * space.f_bfree < space.f_blocks or 16 * space.f_ffree < space.f_files
    limit = full or FILE_LIMIT in map(
        len, (stdout, stderr, *(f for f in files.values() if f is not None)))
    out_of_memory = b"memory-limit" in last if firth else last.startswith(b"MemoryError")
    fault = status is not None and (
        status < 0 or status >= (64 if firth else 129) or not firth and b"Traceback (most" in stderr)
    cause = (None if not differs else "output limit" if limit else "time" if status is None else
             "memory" if fault and out_of_memory else "trap or traceback" if fault else
             "wrong message or status" if {"stderr", "status"} & set(differs) else "wrong output")
    shown = [{"name": text_of(n), **({"not a plain file": True} if d is None else
                                     {"unreadable": True} if d == UNREADABLE else {"contents": text_of(d)})}
             for n, d in sorted(files.items())]
    return {"name": case["name"], "ok": not differs, "cause": cause, "differs": differs,
            "got": {"stdout": text_of(stdout), "stderr": text_of(stderr), "status": status,
                    "files": shown[:SHOWN_FILES], "more_files": len(shown[SHOWN_FILES:])}}


def attempt(source: str, lang: str, cases: list[dict], chain: Toolchain | None, jobs: int) -> dict:
    """SOURCE checked and built, and run on every case. Raises Broken, and NotStarted."""
    if lang == "python":
        exe = harness.sandbox_python()
        run = functools.partial(run_case, [exe, "-I", "main.py"], "main.py", source.encode(),
                                tools=harness.python_install(exe))
        with ThreadPoolExecutor(jobs) as pool:
            return {"refused": False, "said": None, "cases": list(pool.map(run, cases))}
    with tempfile.TemporaryDirectory(dir="/var/tmp", prefix="s7build-") as d:
        here = Path(d)
        here.chmod(0o755)
        (here / "main.firth").write_text(source)
        lib = ["--stdlib", str(chain.root / "stdlib")]
        status, said = tool(chain, ["check", "main.firth", *lib], here)
        said = "$ firth check main.firth\n" + said
        if status == 0:
            # `check` accepts a file with no program `main`, and `build` refuses it.
            status, more = tool(chain, ["build", "main.firth", *lib], here)
            said += "$ firth build main.firth\n" + more if status else ""
        if status:
            return {"refused": True, "said": said, "cases": [
                {"name": c["name"], "ok": False, "cause": "refused", "differs": [], "got": None} for c in cases]}
        # `firth` does not start under a data limit, so the limit is on the VM alone.
        vm = here / "limited-vm"
        vm.write_text(f'#!/bin/sh\nexec prlimit --data={MEMORY} -- {chain.vm} "$@"\n')
        vm.chmod(0o755)
        command = [str(chain.firth), "run", "--vm", str(vm), "main.image", "--"]
        run = functools.partial(run_case, command, "main.image", (here / "main.image").read_bytes(),
                                tools=(str(chain.firth), str(chain.vm), str(vm)))
        with ThreadPoolExecutor(jobs) as pool:
            return {"refused": False, "said": said, "cases": list(pool.map(run, cases))}


def preflight(lang: str, chain: Toolchain | None) -> None:
    """Stop scoring unless a known good program runs here, in the Python the prompt promises."""
    if lang == "python" and sys.version_info[:2] != PYTHON:
        raise harness.ToolchainError(f"this is Python {sys.version.split()[0]}, and the prompt promises "
                                     + ".".join(map(str, PYTHON)))
    if lang == "python" and sys.prefix != sys.base_prefix:
        raise harness.ToolchainError("this is a virtual environment, whose base packages a program would see")
    case = {"name": "known good", "world": {"stdin": "", "args": [], "files": []},
            "want": {"stdout": "ok\n", "stderr": "", "status": 0, "files": []}}
    try:
        got = attempt(KNOWN_GOOD[lang], lang, [case], chain, 1)
    except Broken as e:
        raise harness.ToolchainError(f"a known good {lang} program does not run: {e}") from None
    if not got["cases"][0]["ok"]:
        raise harness.ToolchainError(f"a known good {lang} program does not run: {got}")


def run_program(source: str | None, lang: str, cases: list[dict], chain: Toolchain | None, jobs: int = 2) -> dict:
    """The result of one answer. When the tools fail, or something outside kills the
    program, after it started, a known good program is run: if that fails too, scoring
    stops; if it runs and the same comes again on this program, the failure belongs to
    this program. A program that does not start raises NotStarted, a ToolchainError,
    which stops scoring in both languages. `run_again` keeps why it was run twice."""
    def failed(cause: str, said: str | None) -> dict:
        return {"refused": False, "said": said, "cases": [
            {"name": c["name"], "ok": False, "cause": cause, "differs": [], "got": None} for c in cases]}
    if source is None:
        out = failed("no answer", None)
    else:
        try:
            out = attempt(source, lang, cases, chain, jobs)
        except Broken as first:
            preflight(lang, chain)
            try:
                out = attempt(source, lang, cases, chain, jobs)
            except Broken as e:
                out = failed("toolchain", str(e))
            out["run_again"] = str(first)
    for c, case in zip(out["cases"], cases):
        c["want"] = case["want"]
    out["passed"] = all(c["ok"] for c in out["cases"])
    return out


# The author's texts

def fenced(text: str, lang: str = "") -> str:
    ticks = "`" * max(3, 1 + max((len(t) for t in re.findall("`+", text)), default=0))
    return f"{ticks}{lang}\n{text}{'' if text.endswith(chr(10)) else chr(10)}{ticks}\n"


def show(text) -> str:
    """A text of a case file for an author: as it is when nothing in it is hidden,
    otherwise quoted."""
    if isinstance(text, dict) and "first" in text:
        return f"{text['length']} bytes, of which the first {KEEP}:\n{show(text['first'])}"
    data = octets(text)
    if not data:
        return "nothing\n"
    plain = isinstance(text, str) and text.endswith("\n") and all(c in "\n\t" or c.isprintable() for c in text)
    if plain:
        return "\n" + fenced(text)
    quoted = "".join("\\\\" if b == 92 else '\\"' if b == 34 else chr(b) if 32 <= b < 127 else
                     {10: "\\n", 13: "\\r", 9: "\\t"}.get(b, f"\\x{b:02x}") for b in data)
    return f'the bytes "{quoted}"\n'


def show_files(files: list[dict]) -> str:
    if not files:
        return "none\n"
    parts = []
    for f in files:
        name = f["name"] if isinstance(f["name"], str) else show(f["name"]).strip()
        note = ", which cannot be written" if f.get("writable") is False else ""
        what = ("cannot be read\n" if f.get("unreadable") else "not a plain file\n" if "contents" not in f else
                show(f["contents"]))
        parts.append(f"\n- `{name}`{note}: {what}")
    return "".join(parts)


def show_input(world: dict) -> str:
    args = " ".join(show(a).strip() if not isinstance(a, str) or not a.isprintable() else json.dumps(a, ensure_ascii=False)
                    for a in world["args"]) or "none"
    return f"Arguments: {args}\n\nFiles: {show_files(world['files'])}\nStandard input: {show(world['stdin'])}\n"


def show_left(state: dict) -> str:
    status = "stopped at the time limit" if state["status"] is None else state["status"]
    return (f"Standard output: {show(state['stdout'])}\nStandard error: {show(state['stderr'])}\n"
            f"Exit status: {status}\n\nFiles: {show_files(state['files'])}"
            + (f"\n- and {state['more_files']} more\n" if state.get("more_files") else ""))


def instructions(task: str, lang: str) -> str:
    fence = "firth" if lang == "firth" else "python"
    how = ("a complete Firth program in one source file, whose entry word is `main`. It may import "
           "the standard library's files by their `std:` names, and no other file. It is checked and "
           "built with `firth check main.firth` and `firth build main.firth`, and run with "
           "`firth run main.image -- ARGUMENTS`. You have never seen Firth before: everything you know "
           "about it is in the documents below" if lang == "firth" else
           "a complete Python 3.13 program in one source file, with the standard library only. It is run "
           "with `python3 -I main.py ARGUMENTS`. The locale is UTF-8. Standard input and output use the "
           "error handler `surrogateescape`, standard error `backslashreplace`, and `open` uses `strict`")
    return (f"Write the program that the specification describes, as {how}.\n\n"
            "The program is run on the cases shown and on hidden cases. In each, its standard output, "
            "standard error, exit status and the files it leaves must be right byte for byte. Input may "
            "have CR LF line ends, no newline at its end, and bytes that are not UTF-8 where the "
            "specification allows free text. Each run may take 60 seconds, 1 GiB of memory (of each "
            f"process's own data), {PROCESSES} processes, and 16 MiB for "
            "each output or file it writes; its files may take 64 MiB and be 900 in all.\n\n"
            "Do not use any tool except reading this prompt file and writing your answer file, and do not "
            "use the internet. After you answer, the program is run on the cases shown. If one fails you are "
            "shown what happened and may answer once more; there is one such round.\n\n"
            "Answer in this exact format, with one block that holds the whole program:\n\n"
            f"### task: {task}\n```{fence}\n<source>\n```\n")


def prompt(task: Path, lang: str, root: Path = harness.ROOT) -> str:
    """The task first, since the Firth prompt is longer than one read of a file."""
    parts = ["This file has @LINES@ lines. Read it to its last line; one read may not show all of it.\n",
             "# What to do\n", instructions(task.name, lang), "# Specification\n",
             (task / "SPEC.md").read_text(), "# Cases\n"]
    for c in load_cases(task / VISIBLE):
        parts.append(f"## Case: {c['name']}\n\n{show_input(c['world'])}\nIt must leave:\n\n{show_left(c['want'])}")
    if lang == "firth":
        parts.append("# Documents\n\nPaths and links in the documents cannot be opened. The library's files "
                     "follow the documents.\n")
        documents = [(d, root / d) for d in harness.MVP_DOCS]
        library = root / "stdlib"
        documents += [(f"std:{f.relative_to(library).as_posix()}", f) for f in sorted(library.rglob("*.firth"))]
        parts += [f'<document path="{name}">\n{path.read_text()}\n</document>\n' for name, path in documents]
        parts += ["# What to do, again\n", instructions(task.name, lang)]
    text = "\n".join(parts).rstrip("\n") + "\n"
    return text.replace("@LINES@", str(text.count("\n")), 1)


def repair(solutions: dict[str, str], results: dict, lang: str, _tasks=None) -> str:
    """The feedback on one answer, from its results on the visible cases. Empty when
    every one passed."""
    if results["passed"]:
        return ""
    if results["task"] not in solutions:
        text = (f"No program was found in your answer. It must hold one block that starts with the line "
                f"`### task: {results['task']}`, in the format the prompt gives.\n")
    else:
        parts = ["Your program was not right on the cases of the prompt. Answer once more with the whole "
                 "program, in the same format as before.\n"]
        if results["said"]:
            parts.append(f"What the tools printed:\n\n{fenced(results['said'])}")
        for c in results["cases"] if any(c["got"] for c in results["cases"]) else []:
            parts.append(f"## Case: {c['name']}: {'right' if c['ok'] else 'wrong'}\n")
            if not c["ok"]:
                limit = f" It passed the limit on {c['cause'].split()[0]}." if c["cause"] in (
                    "time", "memory", "output limit") else ""
                parts.append(f"Your program left:{limit}\n\n{show_left(c['got'])}\n"
                             f"It must leave:\n\n{show_left(c['want'])}")
        text = "\n".join(parts)
    if len(text) > FEEDBACK_CHARS:
        text = text[:FEEDBACK_CHARS] + f"\n[cut here: the whole text has {len(text)} characters]\n"
    return text


# The author's log

INJECTED = {"task_status": "task_status", "notification": "<task-notification", "compaction":
            "This session is being continued", "queued_command": "queued_command", "wake": "<wake "}


def api_error(ev: dict, text: str) -> bool:
    """Whether an event is an API or infrastructure error, and not an author that ran
    out of output or context. The event's own `error` field decides before its text."""
    if not ev.get("isApiErrorMessage") or ev.get("error") == "max_output_tokens":
        return False
    if ev.get("error") in ("rate_limit", "overloaded", "server_error") or re.search(
            r"\b(429|529)\b|rate.?limit|overloaded", text, re.I):
        return True
    return not re.search(r"output token|prompt is too long|context (window|limit)", text, re.I)


NAMED = "a language is named: "
TASK_NAMED = "the sample's task is named: "
OPEN = (None, "tool_use", "pause_turn")  # the stop reasons after which the author's turn goes on
BLOCKS = ("text", "thinking", "redacted_thinking", "tool_use")


def plain(text: str) -> str:
    """TEXT in one form: full-width signs as ASCII, every dash as a hyphen, nothing that has no width."""
    if text.isascii():
        return text
    return "".join("-" if (kind := unicodedata.category(c)) == "Pd" else "" if kind == "Cf" else c for c in unicodedata.normalize("NFKC", text))


def model_name(x):
    """The name of a model, if it has the form of one."""
    return x if x is None or x == "<synthetic>" or re.fullmatch(r"claude-[a-z0-9-]{1,40}", str(x)) else "(no model's name)"


def other_source(ev: dict) -> bool:
    """Whether another model or a tool of the server's took part in a turn of the author's, by a list of what a turn
    of its own can hold (`dec.r8-kept-logs`). An advisor that is only on offer does not count."""
    msg = ev["message"]
    usage, blocks = msg.get("usage") or {}, msg.get("content") or []
    turns = usage.get("iterations") or []
    return bool(any(not isinstance(b, dict) or b.get("type") not in BLOCKS or (b.get("caller") or {}).get("type", "direct") != "direct" for b in blocks)
                or len(turns) > 1 or any(t.get("type") != "message" or t.get("model", msg.get("model")) != msg.get("model") for t in turns)
                or any((usage.get("server_tool_use") or {}).values())
                or any(msg.get(k) is not None for k in ("container", "context_management"))
                or ev.get("requestedModel", msg.get("model")) != msg.get("model"))


# One sentence of the harness's advice on downloaded files. It shows it to every agent, it cannot be taken out of a
# session, and it names Python (`dec.r8-kept-logs`). Only this sentence, whole, and only in the `environment` item.
ADVICE = re.compile(r"(?<=[.] )Run any Python that reads them with `-I`[.](?=\s|\Z)")


def shown_advice(ev: dict) -> bool:
    """Whether a line of the log is the `environment` item with ADVICE in it."""
    item = ev.get("attachment")
    return (isinstance(item, dict) and item.get("type") == "environment"
            and any(ADVICE.search(t) for t in strings([item, ev.get("rendered")])))


def strings(x) -> list[str]:
    """Every string and number in a JSON value, the names of its keys included."""
    if isinstance(x, dict):
        return [t for k, v in x.items() for t in (str(k), *strings(v))]
    return [t for v in x for t in strings(v)] if isinstance(x, (list, tuple)) else [str(x)]


def names_a_language(ev: dict, prompt: str) -> bool:
    """Whether a line of the harness's names Firth or Python. Three texts are no such name, each whole and nothing
    near it, as it stands and not in another writing (`dec.r8-kept-logs`): the path of the working directory, ADVICE in the `environment` item, and in
    `read_truncation_notice` the path of the author's own prompt, which the driver's first message gave it."""
    kind = item.get("type") if isinstance(item := ev.get("attachment"), dict) else None
    paths = [p for p in (ev.get("cwd"), prompt if kind == "read_truncation_notice" else None) if str(p).startswith("/")]
    for text in strings({k: v for k, v in ev.items() if k not in ("cwd", "gitBranch")}):
        if kind == "environment":
            text = ADVICE.sub("", text)
        for path in paths:
            text = re.sub(rf"(?<![\w./-]){re.escape(path)}(?![\w/-]|\.\w)", "", text)
        if re.search("firth|python", plain(text), re.I):
            return True
    return False


# A record of the harness's beside the result of a call, with the state of the working directory. No author is shown it, as far as is known
# (`pre-registration.md`, "Additions"). These six places hold the path of that directory and the name of the repository, and are no
# find with these values. A list has one place for all its members.
FIELD = "serverClassifierContext"
KNOWN_IN_FIELD = {
    ("context", "git_state", "cwd"): "/home/user/firth", ("context", "git_state", "root"): "/home/user/firth", ("context", "live_cwd"): "/home/user/firth",
    ("context", "git_state", "visibility", "origin", "remote"): "George-RD/firth",
    ("context", "git_state", "visibility", "remotes", "[]", "remote"): "George-RD/firth",
    ("context", "git_state", "visibility", "visibility_cache", "[]", "remote"): "George-RD/firth"}


def without_known(x, at: tuple = ()):
    """The value of FIELD with nothing in the places of KNOWN_IN_FIELD that hold their known value."""
    if isinstance(x, dict):
        return {k: without_known(v, (*at, k)) for k, v in x.items()}
    if isinstance(x, list):
        return [without_known(v, (*at, "[]")) for v in x]
    return "" if at in KNOWN_IN_FIELD and x == KNOWN_IN_FIELD[at] else x


def tells_a_language(ev: dict, prompt: str, calls: set) -> bool:
    """Whether the harness names a language in a line: `names_a_language` in what `of_the_harness` leaves of it, but for the known places of
    FIELD, and those only beside the result of one of the author's own CALLS. The two functions themselves stay as the test that the
    pre-registration publishes uses them."""
    msg = ev.get("message")
    content = msg.get("content") if isinstance(msg, dict) else None
    results = [b.get("tool_use_id") for b in content if isinstance(b, dict) and b.get("type") == "tool_result"] if isinstance(content, list) else []
    if FIELD in ev and ev.get("type") == "user" and results and set(results) <= calls:
        ev = {**ev, FIELD: without_known(ev[FIELD])}
    return names_a_language(of_the_harness(ev), prompt)


def of_the_harness(ev: dict) -> dict:
    """A line without the driver's own words, up to the last sentence of its message, and without what a tool gave back
    outside of reminders. Of an author's line what stands beside its message and its calls."""
    if ev.get("type") == "assistant":
        return {k: v for k, v in ev.items() if k in ("cwd", "attachment", "rendered")}
    msg, out = ev.get("message"), {k: v for k, v in ev.items() if k not in ("message", "toolUseResult")}
    out["results"] = [r for t in strings(ev.get("toolUseResult") or []) for r in REMINDER.findall(t)]
    if not isinstance(msg, dict):
        return {**out, "message": msg}
    content, kept = msg.get("content"), []
    for b in content if isinstance(content, list) else [content]:
        text = b.get("text") if isinstance(b, dict) and b.get("type") == "text" else b
        if isinstance(text, str) and text.startswith(OURS) and DONE in text:
            kept.append({**(b if isinstance(b, dict) else {}), "text": text.partition(DONE)[2]})
        elif isinstance(b, dict) and b.get("type") == "tool_result":
            kept += [{k: v for k, v in b.items() if k != "content"}, *(r for t in strings(b.get("content")) for r in REMINDER.findall(t))]
        else:
            kept.append(b)
    return {**out, "message": {**msg, "content": kept}}


def read_log(lines: list[str], prompt: str, sample: str, task: str, ids: dict[str, str]) -> dict:
    """What `context_seen.py` and the audit do not say about an author's raw log.

    `rounds`: for each message this evaluation sent the author, how its turn ended
    (`handed back`, `API error`, or `stopped` when the author ended or ran out of
    output or context), and whether the last successful write of the round's answer
    holds a whole program. `open`: whether the log stops in a turn that its author has not ended. `crash`: the first round that an API error ended with no
    whole program, or None; that sample is replaced, and any other ending counts.
    `prompt_lines`: how many different lines of the prompt its reads showed, of how
    many. `other_agents`: the samples whose agent id is in the log, or whose label stands in FIELD
    or on the line of the harness's note that `context_seen.py` knows as `background-note`. `injected`: how
    many log lines hold each kind of notice. `output_tokens`: what the author's turns
    used; the log repeats a turn's figure in each of its lines, so a turn counts once.
    `servers`: how many connected servers' instructions the harness put in; they differ from
    day to day, and their names are the account's. What the harness put before the author and
    names a language of the trial is counted in `injected` with its kind, which no list of known
    items may have. So is the name of the sample's task in the same two places. `advice_shown`: whether the author was shown ADVICE.
    `efforts`: those of the author's turns, None where a turn names none. `other_tools`:
    whether a list of its tools was another than the three, or a tool was added. `other_source`:
    whether another model or a tool of the server's took part in a turn. `advisor`: the models that the
    harness had on offer as an advisor. `shown`: the SHA-256 of each system prompt, list of tools and
    `model` item, by which the authors of a session are compared. `harness`: its versions.
    `field`: by their numbers, the `lines` of the log on which FIELD stands, and those `followed` by a turn that the author began after them. The
    raw log is not archived, and if the field proves to be shown, the samples with such a turn are void (`pre-registration.md`)."""
    rounds: list[dict] = []
    reads, shown, total = set(), set(), 0
    injected = dict.fromkeys(INJECTED, 0)
    others, servers, efforts, other_tools = set(), 0, set(), False
    open_, source, advisor, shown_by = False, False, set(), {"system prompt": set(), "list of tools": set(), "model item": set()}
    sha, versions = lambda x: hashlib.sha256(json.dumps(x, sort_keys=True).encode()).hexdigest(), set()
    tokens: dict[str, int] = {}
    field, followed, turns = [], [], set()
    events = [json.loads(line) for line in lines]
    failed, calls, note = errored(events), set(), background_note(events)
    for n, (line, ev) in enumerate(zip(lines, events), 1):
        others |= {name for name, i in ids.items() if name != sample and i in line}
        msg = ev.get("message") or {}
        content = msg.get("content")
        blocks = [b for b in content if isinstance(b, dict)] if isinstance(content, list) else [
            {"type": "text", "text": str(content or "")}]
        text = "\n".join(str(b.get("text", "")) for b in blocks if b.get("type") == "text")
        item = ev.get("attachment") or {}
        named = item.get("type") if item else ev.get("type")
        named = named if re.fullmatch(r"[\w-]{1,40}", str(named)) else "other"
        if tells_a_language(ev, prompt, calls):
            injected[NAMED + named] = 1 + injected.get(NAMED + named, 0)
        # Nobody is asked to rule on these two places when they hold what is known, so what else they may name is looked for here.
        # The text of the note is compared whole, so only the rest of its line can hold more.
        looked = [plain(t) for t in strings({k: v for k, v in ev.items() if k not in ("attachment", "rendered")} if n == note else ev.get(FIELD) or [])]
        others |= {name.lower() for t in looked for name in re.findall(r"r8-[0-9]+", t, re.I)} - {sample}
        if any(re.search(re.escape(task), t, re.I) for t in looked):
            injected[TASK_NAMED + named] = 1 + injected.get(TASK_NAMED + named, 0)
        if FIELD in ev:
            field.append(n)
        if ev.get("type") == "assistant" and msg.get("model") != "<synthetic>":
            # The log has a line for each part of a turn, and a part may come after the result of a call that the same turn made.
            if msg.get("id") is None or msg["id"] not in turns:
                followed = [at for at in field if at != n]
            turns.add(msg.get("id"))
        if ev.get("type") == "assistant":
            used = (msg.get("usage") or {}).get("output_tokens") or 0
            tokens[msg.get("id")] = max(used, tokens.get(msg.get("id"), 0))
            if msg.get("model") != "<synthetic>":  # what the harness puts on its own error lines
                effort = ev.get("effort")
                efforts.add(effort if effort is None or re.fullmatch(r"[\w-]{1,40}", str(effort)) else "(not a word)")
                source |= other_source(ev)
                advisor.add(model_name(ev.get("advisorModel")))
                versions.add(v if re.fullmatch(r"[0-9.]{1,20}", v := str(ev.get("version"))) else "(no version)")
            open_ = not ev.get("isApiErrorMessage") and msg.get("stop_reason") in OPEN
            now = rounds[-1] if rounds else {}
            for b in blocks:
                if b.get("type") == "tool_use":
                    calls.add(b.get("id"))
                inp = b.get("input") or {}
                if b.get("name") == "Read" and inp.get("file_path") == prompt:
                    reads.add(b.get("id"))
                if (b.get("name") == "Write" and b.get("id") not in failed
                        and Path(str(inp.get("file_path", ""))).name == f"answer-{len(rounds)}.md"):
                    now["complete"] = task in harness.extract(str(inp.get("content", "")))
            if any(b.get("name") == "SubagentHandback" for b in blocks):
                now["ending"] = "handed back"
            elif now.get("ending") != "handed back":
                now["ending"] = "API error" if api_error(ev, text) else "stopped"
            continue
        if item.get("type") == "mcp_instructions_delta":
            servers += len(item.get("addedNames") or [])
        if item.get("type") == "prompt_snapshot" and "tools" in item:
            other_tools |= sorted(str(t.get("name")) for t in item["tools"]) != sorted(ALLOWED)
            shown_by["list of tools"].add(sha(item["tools"]))
        if item.get("type") == "prompt_snapshot" and "systemPrompt" in item:
            shown_by["system prompt"].add(sha(item["systemPrompt"]))
        if item.get("type") == "model":
            shown_by["model item"].add(sha(item))
        if item.get("type") == "deferred_tools_delta":
            other_tools |= any(item.get(k) for k in ("addedNames", "readdedNames", "surfacedNames", "loadedNames"))
        if text.startswith(OURS):
            rounds.append({"ending": "stopped", "complete": False})
        if text.startswith(OURS) or text.strip() == LIMIT:
            open_ = True
        for b in blocks:
            if b.get("type") == "tool_result" and b.get("tool_use_id") in reads:
                got = b.get("content")
                got = got if isinstance(got, str) else "\n".join(str(x.get("text", "")) for x in got or [])
                shown |= {int(n) for n in re.findall(r"^ *([0-9]+)\t", got, re.M)}
        if (ev.get("attachment") or {}).get("type") != "prompt_snapshot" and not any(
                b.get("tool_use_id") in reads for b in blocks):
            for kind, mark in INJECTED.items():
                injected[kind] += mark in line and not (n == note and kind == "queued_command")
    if Path(prompt).is_file():
        total = len(Path(prompt).read_text().split("\n")) - Path(prompt).read_text().endswith("\n")
    # A Read also numbers the empty rest after the last newline. Counted, it would make up
    # for a line that was not read, so the two numbers are the same only if every line was.
    shown = {n for n in shown if n <= total}
    crash = next((n for n, r in enumerate(rounds, 1) if r["ending"] == "API error" and not r["complete"]), None)
    return {"rounds": rounds, "crash": crash, "prompt_lines": [len(shown), total], "other_agents": sorted(others),
            "output_tokens": sum(tokens.values()), "servers": servers, "advice_shown": any(map(shown_advice, events)),
            "efforts": sorted(efforts, key=str), "other_tools": other_tools, "other_source": source,
            "open": bool(rounds) and open_ and rounds[-1]["ending"] != "handed back",
            "advisor": sorted(advisor - {None}), "harness": sorted(versions), "shown": {k: sorted(v) for k, v in shown_by.items()},
            "field": {"lines": field, "followed": followed}, "injected": {k: n for k, n in injected.items() if n}}


# Scoring the kept samples

def read_plan(path: Path, ruled: bool = True) -> list[dict]:
    """The rows of the plan: sample, task, lang, model, session, status and cause. With
    RULED every status must be `kept`, `void` or `crash`; `settled` checks them."""
    with path.open(newline="") as f:
        rows = list(csv.DictReader(f, delimiter="\t"))
    for r in rows:
        if ruled and r["status"] not in ("kept", "void", "crash") or r["lang"] not in PROGRAM:
            raise SystemExit(f"{path}: {r['sample']}: status {r['status']!r} or language {r['lang']!r} not known; "
                             "every sample is ruled on before any is scored")
    if twice := {r["sample"] for r in rows if sum(r["sample"] == q["sample"] for q in rows) > 1}:
        raise SystemExit(f"{path}: listed more than once: {', '.join(sorted(twice))}")
    return rows


def read(path: Path):
    return json.loads(path.read_text()) if path.is_file() else None


def failed_and_alone(here: Path, log: dict | None) -> bool:
    """Whether the first answer failed and nothing shows a second round: neither the log,
    which is kept only once a round is over, nor an answer, solutions or results of it, nor
    a second hand-back or a written second answer in the transcript."""
    first, transcript = read(here / "results-1.json"), read(here / "transcript.json") or {}
    handed = sum(c.get("tool") == "SubagentHandback" for c in transcript.get("tool_calls", []))
    return bool(log and len(log["rounds"]) == 1 and first and not first["passed"]
                and handed < 2 and "answer-2.md" not in transcript.get("answer_writes", {})
                and not any((here / name).exists() for name in ("answer-2.md", "solutions-2.json", "results-2.json")))


def undelivered(here: Path, log: dict) -> bool:
    """Whether the feedback on a failed first answer could not be delivered, by
    `undelivered-2.json`: the driver's two attempts, a minute or more apart, each with
    its time `at` and the tool's `answer` word for word. A file that shows anything else
    is refused, so that no failed sample can be dropped with it."""
    if not (here / "undelivered-2.json").is_file():
        return False
    try:
        one, two = read(here / "undelivered-2.json")
        apart = datetime.fromisoformat(two["at"]) - datetime.fromisoformat(one["at"])
        attempts = apart.total_seconds() >= 60 and one["answer"].strip() and two["answer"].strip()
    except (KeyError, TypeError, ValueError, AttributeError):
        attempts = False
    if not attempts or not failed_and_alone(here, log):
        raise SystemExit(f"{here}: undelivered-2.json needs two attempts a minute apart, a first answer that failed "
                         "and nothing of a second round")
    return True


def lost(here: Path, log: dict | None) -> int | None:
    """The round in which the author's container was lost, by `lost.json`: when the round
    was `started`, when the loss was `seen` and the tool's `answer`. It counts as
    lost only if nothing kept shows that the author's round was over. This sees only what
    was kept: an author that handed back just before the loss counts as lost too. In round 1
    the file must be the only one of the sample. In round 2 the files of a failed first
    answer are there, and nothing shows a second round. Any other file is refused."""
    if not (here / "lost.json").is_file():
        return None
    try:
        said = read(here / "lost.json")
        valid = datetime.fromisoformat(said["started"]) < datetime.fromisoformat(said["seen"]) and said["answer"].strip()
    except (KeyError, TypeError, ValueError, AttributeError):
        valid = False
    if valid and [p.name for p in here.iterdir()] == ["lost.json"]:
        return 1
    if valid and failed_and_alone(here, log):
        return 2
    raise SystemExit(f"{here}: lost.json needs both times in order and the tool's answer, and beside it no other file, "
                     "or those of a failed first answer and nothing of a second round")


def two_looks(said: dict, seconds: int) -> tuple[dict, dict]:
    """The two looks at a raw log in SAID, at least SECONDS apart, each with the log's digest."""
    one, two = said["looks"]
    if (datetime.fromisoformat(two["at"]) - datetime.fromisoformat(one["at"])).total_seconds() < seconds or not all(
            re.fullmatch("[0-9a-f]{64}", look["raw"]["sha256"]) for look in (one, two)):
        raise ValueError("no two looks")
    return one, two


def log_is_cut(here: Path) -> int | None:
    """The round in which the sample's raw log has a line that is not JSON, by `cut-log.json` (`extract.py cut`): the round that the
    log had come to, and two looks at least a minute apart that found the same line. No check can read such a log, so the
    sample is a crash. The driver looks before it runs the round's answer, and here any sign that the round was run or its
    log was read is refused, so that no result can bring the crash about."""
    if not (here / "cut-log.json").is_file():
        return None
    said, first, log = read(here / "cut-log.json"), read(here / "results-1.json"), read(here / "log.json")
    try:
        n, (one, two) = said["round"], two_looks(said, 60)
        whole = one["line"] == two["line"] and type(two["line"]) is int and two["line"] > 0
        before = type(n) is int and (n == 1 and {p.name for p in here.iterdir()} <= {"cut-log.json", "answer-1.md", "solutions-1.json"}
                                     or n == 2 and first is not None and first["passed"] is False)
        calls = read(here / "transcript.json") or {"tool_calls": [], "answer_writes": {}}
        kept = {"lines": []} if (made := read(here / "extract.json")) is None else made
        told = sum("message" in k for line in kept["lines"] for k in line["kept"])
        unread = ((log is None or len(log["rounds"]) < n) and told < n and "answer-2.md" not in calls["answer_writes"]
                  and sum(c.get("tool") == "SubagentHandback" for c in calls["tool_calls"]) < 2)
    except (KeyError, TypeError, ValueError, AttributeError):
        whole = before = unread = False
    if not (whole and before and unread) or (here / "results-2.json").exists() or list(here.glob("hidden-*.json")):
        raise SystemExit(f"{here}: cut-log.json needs its round, two looks a minute apart at the same line with the log's digest, "
                         "and nothing that the round's answer or its log gave")
    return n


def killed(here: Path, log: dict) -> int | None:
    """The round in which the machine or the harness ended the author, by `killed.json`: the round, the reason, and two
    looks at least an hour apart that found the same log. It counts only if the log stops in an open turn of that round, with no
    whole answer, and nothing shows that the round was scored. So no author that ended its own turn is dropped with it."""
    if not (here / "killed.json").is_file():
        return None
    said, first = read(here / "killed.json"), read(here / "results-1.json")
    try:
        n, (one, two) = said["round"], two_looks(said, 3600)
        last = log["rounds"][-1]
        valid = (type(n) is int and n in (1, 2) and len(log["rounds"]) == n and one["raw"] == two["raw"] and said["reason"].strip()
                 and log["open"] and not last["complete"] and (n == 1 or first is not None and first["passed"] is False))
    except (KeyError, TypeError, ValueError, AttributeError):
        valid = False
    if not valid or (here / f"results-{n}.json").exists() or list(here.glob("hidden-*.json")):
        raise SystemExit(f"{here}: killed.json needs its round, a reason, two looks an hour apart at the same log, which stops in an "
                         "open turn of that round without a whole answer, and no result of it")
    return n


def misled(here: Path) -> bool:
    """Whether the driver sent another text than the planned one, by `other-message.json`: the round, the time and the
    reason. The answer to such a text is never run, so any result of that round is refused."""
    if (said := read(here / "other-message.json")) is None:
        return False
    first, n = read(here / "results-1.json"), said.get("round")
    before = n == 1 and first is None or n == 2 and first is not None and first["passed"] is False
    if not before or type(n) is not int or not str(said.get("reason") or "").strip() or (here / "results-2.json").exists() or list(
            here.glob("hidden-*.json")):
        raise SystemExit(f"{here}: other-message.json needs its round and a reason, and no result of that round")
    return True


def first_shown(rows: list[dict], kept: Path) -> dict:
    """What the harness showed the first author of each session and model, by its log's record."""
    out = {}
    for r in rows:
        if (log := read(kept / r["sample"] / "log.json")) and log["shown"]["list of tools"]:
            out.setdefault((r["session"], r["model"]), log["shown"])
    return out


def another_context(r: dict, log: dict, first_seen: dict) -> set[str]:
    """What the harness showed this author and not the first one of its session, each as an item to rule on, with the start of
    its digest, so that a ruling on one covers no other."""
    return {f"another {k} than the session's first author: {sha[:12]}" for k, v in first_seen.get((r["session"], r["model"]), {}).items()
            for sha in set(log["shown"][k]) - set(v)}


def derived(r: dict, here: Path, known: set[str], first_seen: dict) -> tuple[str, str]:
    """The status of a sample and its cause, from the audit, the context scan and the
    log, from `undelivered-2.json` when feedback did not reach the author, from `lost.json` when its
    container was lost, and from `killed.json` when the author was killed. What these do not settle needs a
    ruling. FIRST_SEEN is `first_shown` of the whole plan."""
    transcript, seen, log = (read(here / f"{n}.json") for n in ("transcript", "context-seen", "log"))
    gone = lost(here, log)
    if gone == 1:
        return "crash", "container lost in round 1"
    if n := log_is_cut(here):
        return "crash", f"a cut line in its log in round {n}"
    if misled(here):
        return "void", "another message than the planned one"
    if not (transcript and seen and log):
        raise SystemExit(f"{here}: no transcript.json, context-seen.json or log.json")
    if not log["rounds"]:
        raise SystemExit(f"{here}: its log shows no message of this evaluation, so no round can be read")
    unsent, dead = undelivered(here, log), killed(here, log)
    models = set(transcript["models"]) - {"<synthetic>"}  # what the harness puts on its own error lines
    if transcript["flagged"]:
        return "void", "audit"
    if models - {r["model"]}:
        return "void", "another model"
    if log["other_source"]:
        return "void", "another model or a tool of the server's"
    if log["other_tools"]:
        return "void", "another tool list"
    if set(log["efforts"]) - {EFFORT.get(r["model"])}:
        return "void", "another effort"
    if seen["cross_sample"] or log["other_agents"]:
        return "void", "another sample in its context"
    if log["crash"]:
        return "crash", f"API error in round {log['crash']}"
    if dead:
        return "crash", f"author killed in round {dead}"
    if unsent:
        return "crash", "feedback not delivered in round 2"
    if gone:
        return "crash", "container lost in round 2"
    if log["open"] and not log["rounds"][-1]["complete"]:
        raise SystemExit(f"{here}: its log stops in an open turn without a whole answer, and there is no killed.json")
    if not models:
        return "void", "no model in its transcript"
    if not log["shown"]["list of tools"]:
        return "void", "no list of its tools in its log"
    items = {i["kind"] + (f" {i['chars']}" if i["kind"] == "other" else "") for i in seen["injected"]}
    items |= another_context(r, log, first_seen)
    new, ruling = (items | set(log["injected"])) - known, read(here / "ruling.json")
    if bool(new) != bool(ruling):
        raise SystemExit(f"{here}: " + (f"an item that is not known and no ruling: {', '.join(sorted(new))}" if new
                                        else "a ruling on a sample that the files settle"))
    if ruling:
        if ruling["status"] not in ("kept", "void") or not ruling["reason"].strip():
            raise SystemExit(f"{here}: a ruling says `kept` or `void`, and why")
        if unseen := new - set(ruling.get("items") or []):
            raise SystemExit(f"{here}: an item that is not known and that its ruling does not name: {', '.join(sorted(unseen))}")
        if ruling["status"] == "void":
            return "void", "ruled on: " + ", ".join(sorted(new))
    first = read(here / "results-1.json")
    if first is None:
        raise SystemExit(f"{here}: no results-1.json, so what its author was told is not known")
    if not first["passed"] and len(log["rounds"]) < 2:
        raise SystemExit(f"{here}: a first answer that is missing or failed, and no feedback round")
    if first["passed"] and len(log["rounds"]) > 1:
        raise SystemExit(f"{here}: a first answer that passed every visible case, and a second round")
    return "kept", "ruled on: " + ", ".join(sorted(new)) if ruling else ""


def closed_cells(plan: list[dict], samples: int, pool: bool) -> set[tuple[str, str]]:
    """The cells, a task and a language, closed by their third void or crash. Any other
    cell must have all its samples, and in a POOL every cell."""
    out = set()
    cells = collections.defaultdict(collections.Counter)
    for r in plan:
        cells[r["task"], r["lang"]]["kept" if r["status"] == "kept" else "lost"] += 1
    for (task, lang), n in cells.items():
        if n["lost"] >= VOIDS_CLOSE and not pool:
            out.add((task, lang))
        elif n["kept"] != samples:
            raise SystemExit(f"{task} in {lang}: {n['kept']} kept samples, not {samples}, and the cell is not closed")
    langs = {lang for _, lang in cells}
    for task in {t for t, _ in cells}:
        if any((task, lang) not in cells for lang in langs):
            raise SystemExit(f"{task}: not every language has samples")
    return out


def read_known(path: Path) -> set[str]:
    known = {line.strip() for line in path.read_text().splitlines() if line.strip()}
    if named := sorted(k for k in known if k.startswith((NAMED, TASK_NAMED))):
        raise SystemExit(f"{path}: an item that names a language or a task is never a known one: {', '.join(named)}")
    if "compaction" in known:
        raise SystemExit(f"{path}: a compaction is written by a model that the log does not name, so it is never a known item")
    return known


def settled(rows: list[dict], kept: Path, known: set[str]) -> None:
    """Refuse a plan that the samples on disk contradict: one that is not in the plan, a
    gap in the numbers, or another status than the files give. Each row gets its cause."""
    names, there = {r["sample"] for r in rows}, {p.name for p in kept.iterdir() if p.is_dir()}
    if more := there - names:
        raise SystemExit(f"{kept}: samples that the plan does not list: {', '.join(sorted(more))}")
    if gaps := {f"r8-{n:03}" for n in range(1, len(rows) + 1)} - names:
        raise SystemExit(f"the plan has {len(rows)} samples and does not number them from r8-001 without a gap: "
                         f"no {', '.join(sorted(gaps))}")
    first_seen = first_shown(rows, kept)
    for r in rows:
        status, r["cause"] = derived(r, kept / r["sample"], known, first_seen)
        if status != r["status"]:
            raise SystemExit(f"{kept / r['sample']}: {status} by its files ({r['cause'] or 'nothing against it'}), "
                             f"and {r['status']} in the plan")


def statuses(plan: Path, kept: Path, known: Path) -> str:
    """The status and cause of every sample by its files, for the plan. It needs no
    hidden results. A sample that is not settled yet says why."""
    out, rows = [], read_plan(plan, ruled=False)
    first_seen = first_shown(rows, kept)
    for r in rows:
        try:
            status, cause = derived(r, kept / r["sample"], read_known(known), first_seen)
        except SystemExit as e:
            status, cause = "open", str(e)
        out.append(f"{r['sample']}\t{status}\t{cause}\n")
    return "".join(out)


def digest(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def makers(source: str | None, lang: str, task: Path, files: tuple[str, ...], chain: Toolchain | None) -> dict:
    """The hashes of all that makes a result."""
    here = Path(__file__).resolve()
    python = {"python": sys.version, "interpreter": digest(Path(harness.sandbox_python()))} if lang == "python" else {}
    return {"cases": {name: digest(task / name) for name in files}, "programs.py": digest(here), **python,
            **{n: digest(here.parents[1] / n) for n in ("harness.py", "isolate.py")},
            "source": source and hashlib.sha256(source.encode()).hexdigest(),
            **(chain.hashes() if chain and lang == "firth" else {})}


def result(source: str | None, lang: str, task: Path, files: tuple[str, ...], chain: Toolchain | None,
           jobs: int) -> dict:
    """The result of SOURCE on the cases of FILES in TASK, with what made it."""
    cases = [(name, c) for name in files for c in load_cases(task / name)]
    got = run_program(source, lang, [c for _, c in cases], chain, jobs)
    for c, (name, _) in zip(got["cases"], cases):
        c["visible"] = name == VISIBLE
    return {"task": task.name, "lang": lang, **got, "hashes": makers(source, lang, task, files, chain)}


def score(plan: Path, kept: Path, tasks: Path, known: Path, chain: Toolchain, jobs: int, per_cell: int = 3,
          pool: bool = False) -> None:
    """Every kept answer on every case, once: a result that is there already stays when the
    same things made it, and stops scoring when others did. Nothing runs before the whole
    plan agrees with the files and every open cell has its samples. A second round without a
    new program keeps the first result. A sample whose answer is withheld is named and
    not scored. To score a whole run again with a mended scorer, move
    all its `hidden-N.json` to a named directory outside the samples and commit that first."""
    rows, todo = read_plan(plan), []
    settled(rows, kept, read_known(known))
    for model in sorted({r["model"] for r in rows}):
        closed_cells([r for r in rows if r["model"] == model], per_cell, pool)
    files = (VISIBLE, HIDDEN)
    for r in rows:
        for n in (1, 2) if r["status"] == "kept" else ():
            here, task = kept / r["sample"], tasks / r["task"]
            if (here / "withheld.json").is_file():
                n == 1 and print(f"{here.name} not scored: what its author wrote is withheld")
                continue
            if n == 1 and not (here / "solutions-1.json").is_file():
                raise SystemExit(f"{here}: no solutions-1.json, so it is not known what the author wrote")
            if n == 2 and not (here / "solutions-2.json").is_file():
                continue
            source = (read(here / f"solutions-{n}.json") or {}).get(r["task"])
            old = read(here / f"hidden-{n}.json")
            if old is None:
                todo.append((here, n, source, r["lang"], task))
            elif (old["task"], old["lang"], old["hashes"]) != (
                    r["task"], r["lang"], makers(source, r["lang"], task, files, chain)):
                raise SystemExit(f"{here}: hidden-{n}.json is there, made by another answer, cases or tools")
    for lang in sorted({lang for _, _, _, lang, _ in todo}):
        preflight(lang, chain)
    for here, n, source, lang, task in todo:
        first = read(here / "hidden-1.json") if n == 2 else None
        if first and first["hashes"] == makers(source, lang, task, files, chain):
            got = {k: v for k, v in first.items() if k != "run_again"}
        else:
            got = result(source, lang, task, files, chain, jobs)
        (here / f"hidden-{n}.json").write_text(json.dumps(got, indent=1) + "\n")
        print(f"{here.name} answer {n}: {sum(c['ok'] for c in got['cases'])} of {len(got['cases'])}", flush=True)


def agree(source: str, cases: Path, chain: Toolchain) -> list[dict]:
    """`firth test` on each case whose input is small enough: whether the executors
    agree, and the kernel's cost. A failure in `stdin_rest` alone is a pass."""
    out = []
    for case in json.loads(cases.read_text())["cases"]:
        world = case.get("world", {})
        size = len(octets(world.get("stdin", ""))) + sum(len(octets(f.get("contents", "")))
                                                         for f in world.get("files", []))
        if size > AGREE_BYTES:
            out.append({"name": case["name"], "verdict": "too large"})
            continue
        with tempfile.TemporaryDirectory(dir="/var/tmp", prefix="s7agree-") as d:
            (Path(d) / "main.firth").write_text(source)
            (Path(d) / "one.cases.json").write_text(json.dumps(
                {"schema": "firth.cases.v1", "source": "main.firth", "cases": [{"fuel": AGREE_FUEL, **case}]}))
            try:
                status, said = tool(chain, ["test", "one.cases.json", "--stdlib", str(chain.root / "stdlib")],
                                    Path(d), AGREE_SECONDS)
            except Broken as e:
                status, said = 69, str(e)
        first = said.splitlines()[0]
        rest = status == 66 and ": wrong stdin_rest: expected " in first
        inconclusive = status == 66 and "ran out of fuel" in first
        cost = re.search(r"\(kernel cost ([0-9]+)", said)
        out.append({"name": case["name"], "cost": int(cost[1]) if cost and status == 0 else None, "said": said[:2000],
                    "verdict": "passed" if status == 0 or rest else "not compared" if inconclusive else
                    {66: "failed", 67: "disagreed"}.get(status, "not compared")})
    return out


def agree_all(plan: Path, kept: Path, tasks: Path, chain: Toolchain) -> None:
    for r in read_plan(plan):
        if r["status"] != "kept" or r["lang"] != "firth":
            continue
        for n in (2, 1):
            hidden = kept / r["sample"] / f"hidden-{n}.json"
            if hidden.is_file() and json.loads(hidden.read_text())["passed"]:
                source = json.loads((kept / r["sample"] / f"solutions-{n}.json").read_text())[r["task"]]
                got = agree(source, tasks / r["task"] / HIDDEN, chain)
                (kept / r["sample"] / "agree.json").write_text(json.dumps(got, indent=1) + "\n")
                break


def main() -> int:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    cli.add_argument("--toolchain", type=Path, default=Path("/opt/firth-r8"))
    cli.add_argument("--jobs", type=int, default=2)
    sub = cli.add_subparsers(dest="cmd", required=True)
    commands = {n: sub.add_parser(n) for n in ("prompt", "take", "run", "repair", "log", "statuses", "score", "agree")}
    commands["prompt"].add_argument("task", type=Path)
    commands["take"].add_argument("answer", type=Path)
    commands["take"].add_argument("--after", type=Path)
    commands["run"].add_argument("solutions", type=Path)
    commands["run"].add_argument("--task", type=Path, required=True)
    commands["repair"].add_argument("solutions", type=Path)
    commands["repair"].add_argument("results", type=Path)
    commands["log"].add_argument("log", type=Path)
    commands["log"].add_argument("--prompt", required=True, help="its path, as the author read it")
    commands["log"].add_argument("--sample", required=True)
    commands["log"].add_argument("--task", required=True, help="the id of its task")
    commands["log"].add_argument("--ids", type=Path, required=True, help="lines of a sample and its agent id")
    for n in ("prompt", "run", "repair"):
        commands[n].add_argument("--lang", required=True, choices=sorted(PROGRAM))
    for n, options in (("statuses", "plan kept known"), ("score", "plan kept known tasks"), ("agree", "plan kept tasks")):
        for option in options.split():
            commands[n].add_argument("--" + option, type=Path, required=True)
    commands["score"].add_argument("--samples", type=int, default=3, help="the kept samples a task has in each language")
    commands["score"].add_argument("--pool", action="store_true", help="a calibration pool, whose cells never close")
    a = cli.parse_args()
    chain = Toolchain(a.toolchain)
    if a.cmd == "prompt":
        print(prompt(a.task, a.lang), end="")
    elif a.cmd == "take":
        # An author may end a round without an answer. Its solutions are then those before it.
        text = harness.read_regular(a.answer, harness.plain_parent(a.answer)) if os.path.lexists(a.answer) else ""
        print(json.dumps({**(json.loads(a.after.read_text()) if a.after else {}), **harness.extract(text)}, indent=1))
    elif a.cmd == "run":
        preflight(a.lang, chain)
        source = json.loads(a.solutions.read_text()).get(a.task.name)
        print(json.dumps(result(source, a.lang, a.task, (VISIBLE,), chain, a.jobs), indent=1))
    elif a.cmd == "repair":
        print(repair(json.loads(a.solutions.read_text()), json.loads(a.results.read_text()), a.lang), end="")
    elif a.cmd == "log":
        ids = dict(line.split()[:2] for line in a.ids.read_text().splitlines() if line.strip())
        lines = [line for line in a.log.read_text().split("\n") if line.strip()]
        print(json.dumps(read_log(lines, a.prompt, a.sample, a.task, ids), indent=1))
    elif a.cmd == "statuses":
        print(statuses(a.plan, a.kept, a.known), end="")
    elif a.cmd == "score":
        score(a.plan, a.kept, a.tasks, a.known, chain, a.jobs, a.samples, a.pool)
    else:
        agree_all(a.plan, a.kept, a.tasks, chain)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
