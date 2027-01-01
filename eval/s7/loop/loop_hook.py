#!/usr/bin/env python3
"""The authors' hook in the run for the row "MVP agent authoring": the list of allowed calls, and the loop.

    python3 -I loop_hook.py STATE AGENT-TYPE        (Claude Code gives the call on standard input)

It lies in `.claude/` of the authors' commit, whose `settings.json` runs it before every call of a tool, with
`onFailure: "block"`. It decides only for calls of agents of that type. Every other call passes.

STATE is a directory that no author can reach. `config.json` there has `authors` (the directory of all authors' directories),
`scripts` (a copy of `eval/s7`), `tools` (`firth`, its VM and its library), `tasks`, `seconds` (the longest time for one reading) and `samples`
({sample: task}). This script writes there `bound/`, `log.jsonl`, `tries/` and `final/`.

An author owns one directory. Its first call must be the Read of the `prompt.md` of a directory that no other agent has: that binds
it. From then on it may Read `prompt.md`, `program.firth`, `inputs.json` and `result.txt` there, and Write and Edit `program.firth` and
`inputs.json`. It may always hand back. Any other call is stopped (exit status 2), and the author is told so.

**Reading `result.txt` is the loop.** Before the Read goes on, `program.firth` is checked, built and run as it stands, in the
sandbox in which it is scored (`programs/programs.py`), on the visible cases, or on the author's own case if `inputs.json` holds one. So nobody can read
too early. Nothing is taken from an earlier run. Every program that was run is kept with its result.

A fault of these tools is no refusal: the author is told that the tools failed, and the log has the line `fault`.
"""
import fcntl
import json
import os
import re
import signal
import sys
import time
from pathlib import Path

MARK = "[author-hook]"
REFUSED = (MARK + " This call is not allowed in this evaluation, so it did not run. Use only Read, Write and Edit, on the files in "
           "your directory that your instructions name.")
FAULT = (MARK + " The tools of this evaluation failed. Your call was allowed, and neither it nor your program is the cause. Make the same "
         "call again.")
BUSY = MARK + " Your program is still being run for another reading of this file. Read it again when that reading is over."
READ = ("prompt.md", "program.firth", "inputs.json", "result.txt")
CHANGE = ("program.firth", "inputs.json")
UNFINISHED = "The run did not come to an end, so there is no result. Read this file again to run your program again.\n"
LONGEST = 20_000  # characters of a result, as in the trial of whole programs
LIMITED = "7/8 of the memory that was free"  # what the VM says at the machine's limit, and not at the program's
FREE = 4 * 2**20  # KiB that must be free before a run
FILES, NAME, ARGS, ARG, INPUT, NODES = 100, 200, 100, 65_536, 2**20, 900  # the most that inputs.json may hold: files, bytes of a name, arguments, bytes of one, bytes in all, files with their directories


class Refused(Exception):
    """What is wrong with `inputs.json`, in words for the author."""


class Fault(Exception):
    """The tools or the machine failed, and not the author."""


def bound_to(state: Path, config: dict, call: dict) -> str | None:
    """The sample of this agent. Its first call binds it, if that reads the prompt of a directory that is free."""
    agent = str(call.get("agent_id"))
    if not re.fullmatch(r"[A-Za-z0-9_-]+", agent):
        return None
    (state / "bound").mkdir(exist_ok=True)
    with open(state / "bound" / ".lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        mine = state / "bound" / agent
        if mine.exists():
            return mine.read_text()
        path = str(call["tool_input"].get("file_path", ""))
        name = Path(path).parent.name
        taken = {p.read_text() for p in (state / "bound").iterdir() if p.name != ".lock"}
        if call["tool_name"] != "Read" or name not in config["samples"] or path != f"{config['authors']}/{name}/prompt.md" or name in taken:
            return None
        mine.write_text(name)
        return name


def allowed(tool: str, path: str, home: str) -> bool:
    return path in {f"{home}/{n}" for n in (READ if tool == "Read" else CHANGE if tool in ("Write", "Edit") else ())}


def data(x, what: str, most: int) -> bytes:
    """A text of `inputs.json` as its bytes: a string, or {"bytes": [...]}."""
    if isinstance(x, dict) and set(x) == {"bytes"} and isinstance(x["bytes"], list) and all(type(b) is int and 0 <= b < 256 for b in x["bytes"]):
        out = bytes(x["bytes"])
    elif isinstance(x, str):
        try:
            out = x.encode()
        except UnicodeEncodeError:
            raise Refused(f"{what} holds half a surrogate pair") from None
    else:
        raise Refused(f'{what} must be a string, or {{"bytes": [...]}} with numbers from 0 to 255')
    if len(out) > most:
        raise Refused(f"{what} is longer than {most} bytes")
    return out


def own_case(text: str) -> dict:
    """The author's own case, or Refused. The runner makes the files as root and outside the sandbox, so a name must stay in the
    directory of the run."""
    if len(text.encode(errors="replace")) > INPUT:
        raise Refused(f"it is longer than {INPUT} bytes")
    try:
        given = json.loads(text)
    except (ValueError, RecursionError) as e:
        raise Refused(f"it is not JSON: {type(e).__name__}") from None
    if not isinstance(given, dict) or set(given) - {"args", "stdin", "files"}:
        raise Refused('it must hold one object with no other members than "args", "stdin" and "files"')
    args, files = given.get("args", []), given.get("files", [])
    if not isinstance(args, list) or len(args) > ARGS:
        raise Refused(f'"args" must be a list of at most {ARGS} texts')
    for a in args:
        if b"\0" in data(a, "an argument", ARG):
            raise Refused("an argument cannot hold a zero byte")
    data(given.get("stdin", ""), '"stdin"', INPUT)
    if not isinstance(files, list) or len(files) > FILES:
        raise Refused(f'"files" must be a list of at most {FILES} files')
    names = []
    for f in files:
        if not isinstance(f, dict) or set(f) - {"name", "contents", "unreadable", "writable"} or "name" not in f or ("contents" in f) == ("unreadable" in f) \
                or f.get("unreadable", True) is not True or type(f.get("writable", True)) is not bool:
            raise Refused('a file has a "name", either "contents" or "unreadable": true, and perhaps "writable": false')
        name = data(f["name"], "the name of a file", NAME)
        if not name or b"\0" in name or any(part in (b"", b".", b"..") for part in name.split(b"/")):
            raise Refused("the name of a file must stay in the directory in which the program runs: no `/` at its start or end, and no part that is empty, `.` or `..`")
        if name.split(b"/")[0] in (b"main.firth", b"main.image"):
            raise Refused("a file has the name of the program itself")
        data(f.get("contents", ""), "the contents of a file", INPUT)
        names.append(name)
    if len(set(names)) < len(names) or any(b.startswith(a + b"/") for a in names for b in names):
        raise Refused("two files have one name, or one is the directory of another")
    if len({n[:i] for n in names for i in range(1, len(n) + 1) if n[i:i + 1] in (b"", b"/")}) > NODES:
        raise Refused(f"the files and their directories are more than {NODES}")
    return {"name": "your own case", "world": {"stdin": "", "args": [], "files": [], **given}, "want": {"stdout": "", "stderr": "", "status": 0, "files": []}}


def free() -> int:
    return int(re.search(r"^MemAvailable:\s*([0-9]+) kB", Path("/proc/meminfo").read_text(), re.M)[1])


def as_text(programs, got: dict, own: bool) -> str:
    """The result of a run for the author, in the form in which its prompt shows the cases."""
    parts = []
    if got["refused"]:
        parts.append(f"The checker refused your program, so it did not run.\n\n{programs.fenced(got['said'])}")
    elif not own:
        parts.append(f"{sum(c['ok'] for c in got['cases'])} of {len(got['cases'])} cases of your prompt are right.\n")
    if got["said"] and not got["refused"]:
        parts.append(f"What the tools printed:\n\n{programs.fenced(got['said'])}")
    for c in () if got["refused"] else got["cases"]:
        if not own:
            parts.append(f"## Case: {c['name']}: {'right' if c['ok'] else 'wrong'}\n")
        if c["got"] and (own or not c["ok"]):
            limit = f" It passed the limit on {c['cause'].split()[0]}." if c["cause"] in ("time", "memory", "output limit") else ""
            parts.append(f"Your program left:{limit}\n\n{programs.show_left(c['got'])}")
        if not own and not c["ok"]:
            parts.append(f"It must leave:\n\n{programs.show_left(c['want'])}")
    text = "\n".join(parts)
    return text if len(text) <= LONGEST else text[:LONGEST] + f"\n[cut here: the whole text has {len(text)} characters]\n"


def the_try(config: dict, sample: str, source: str, inputs: str) -> str:
    """The text of `result.txt`. The runner and the cases are opened here, out of the author's reach."""
    if "\0" in source:
        return "program.firth holds a zero byte.\n"
    own = None
    if inputs.strip():
        try:
            own = own_case(inputs)
        except Refused as e:
            return f"inputs.json cannot be used: {e}. Your program was not run.\n"
    sys.path[:0] = [config["scripts"], f"{config['scripts']}/programs"]
    import programs
    cases = [own] if own else programs.load_cases(Path(config["tasks"]) / config["samples"][sample] / programs.VISIBLE)
    chain = programs.Toolchain(config["tools"])
    for n in range(3):  # a program killed or short of memory by the machine's fault has no result
        if n:
            time.sleep(5)
        if free() < FREE:
            continue
        got = programs.run_program(source, "firth", cases, chain)
        if LIMITED not in json.dumps([c["got"] for c in got["cases"]]):
            return as_text(programs, got, bool(own))
    raise Fault("less than 4 GiB of memory is free, or a program met the machine's limit")


def loop(state: Path, config: dict, sample: str, home: Path) -> None:
    program, inputs, result = (home / n for n in ("program.firth", "inputs.json", "result.txt"))
    if not program.is_file():
        result.write_text("There is no program.firth yet. Write it first.\n")
        return
    source = program.read_bytes().decode(errors="replace")
    stack = inputs.read_bytes().decode(errors="replace") if inputs.is_file() else ""
    kept = state / "tries" / sample
    kept.mkdir(parents=True, exist_ok=True)
    # Should this process be killed before the run is over, no older result may be read.
    result.write_text(UNFINISHED)
    n, began = len(list(kept.glob("*.json"))) + 1, time.time()
    out = {"n": n, "at": began, "program": source, "inputs": stack, "result": None}
    (kept / f"{n:03}.json").write_text(json.dumps(out))
    out["result"] = the_try(config, sample, source, stack)
    out["seconds"] = round(time.time() - began, 2)
    (kept / f"{n:03}.json").write_text(json.dumps(out))
    result.write_text(out["result"])


def too_long(*_):
    raise Fault("the longest time for one reading is over")


def main(state: Path, kind: str, call: dict) -> int:
    if call.get("agent_type") != kind:
        return 0
    if (state / "stall").exists():  # planted once before the authors: does Claude Code stop a call whose hook never answers?
        (state / "stall").unlink()
        time.sleep(7200)
    began, sample, decision, why, says = time.time(), None, "deny", None, REFUSED
    inputs = call["tool_input"] if isinstance(call.get("tool_input"), dict) else {}
    tool, path = str(call.get("tool_name")), str(inputs.get("file_path", ""))
    lock = None
    try:
        config = json.loads((state / "config.json").read_text())
        sample = bound_to(state, config, {**call, "tool_name": tool, "tool_input": inputs})
        home = f"{config['authors']}/{sample}"
        # An agent may always end, also one that never read a prompt.
        ok = tool == "SubagentHandback" or sample is not None and allowed(tool, path, home)
        if ok and sample and (os.path.realpath(home) != home or any((Path(home) / n).is_symlink() for n in READ)):
            raise Fault("a link in the author's directory, which no tool of an author makes")
        if ok and tool == "Read" and path == f"{home}/result.txt":
            lock = open(state / "bound" / f".running-{sample}", "w")
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                ok, decision, says = False, "busy", BUSY
            else:
                signal.signal(signal.SIGALRM, too_long)
                signal.alarm(config["seconds"])  # less than the hook's `timeout` in the settings
                loop(state, config, sample, Path(home))
                signal.alarm(0)
        if ok and sample and tool == "SubagentHandback" and (Path(home) / "program.firth").is_file():
            (state / "final").mkdir(exist_ok=True)
            (state / "final" / f"{sample}.firth").write_bytes((Path(home) / "program.firth").read_bytes())
        decision = "allow" if ok else decision
    except BaseException as e:  # fail closed, and say whose fault it is
        signal.alarm(0)
        decision, says, why = "fault", FAULT, f"{type(e).__name__}: {e}"[:500]
    try:
        with open(state / "log.jsonl", "a") as f:
            f.write(json.dumps({"at": began, "seconds": round(time.time() - began, 3), "sample": sample, "agent": call.get("agent_id"),
                                "id": call.get("tool_use_id"), "tool": tool, "decision": decision, **({"error": why} if why else {})}) + "\n")
    except OSError:  # a call without a record must not run
        decision, says = "fault", FAULT
    if decision != "allow":
        print(says, file=sys.stderr)
    return 0 if decision == "allow" else 2


if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1]), sys.argv[2], json.load(sys.stdin)))
