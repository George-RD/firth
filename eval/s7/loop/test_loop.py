#!/usr/bin/env python3
"""The run with the loop, tried with planted calls, planted logs and toy archives with a toy key.

    test_loop.py [TREE]     as root. TREE has `firth`, the release build of its VM and `stdlib/`, laid out as a checkout; default this one

1. The hook, run as Claude Code runs it, as a process for each call. 2. The judgement on planted logs, each with one fault, and with planted
bugs in the judgement itself. 3. The whole path: archives, tools, prompts, authors, voids, a lost container, score and report."""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
TREE = Path(sys.argv[1]).resolve() if sys.argv[1:] else HERE.parents[2]
TOY = HERE / "toy"
TOP = Path(tempfile.mkdtemp(prefix="loop-test-", dir="/var/tmp"))
GOOD = (TOY / "shelflist/reference.firth").read_text()
WRONG = GOOD.replace('" books on "', '" books  on "')
MODEL = "claude-sonnet-5-5"
checks = 0


def check(ok, what) -> None:
    global checks
    checks += 1
    if not ok:
        raise SystemExit(f"FAILED: {what}")


def write(path: Path, x) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(x if isinstance(x, str) else json.dumps(x))
    return path


# The tools, outside of any repository, since the sandbox refuses to show one.
tools = TOP / "tree"
for name in (".lake/build/bin/firth", "src/runtime/vm/target/release/firth-vm"):
    (tools / name).parent.mkdir(parents=True)
    shutil.copy2(TREE / name, tools / name)
shutil.copytree(TREE / "stdlib", tools / "stdlib")


class Author:
    """What an author does, and the raw log that Claude Code would write of it. The hook is the real one."""

    def __init__(self, home: Path, state: Path, cwd: Path, logs: Path, agent: str, kind="loop-author", model=MODEL, sent=None, hook=HERE / "loop_hook.py", description=None):
        self.home, self.state, self.cwd, self.agent, self.kind, self.model, self.hook = home, state, cwd, agent, kind, model, hook
        self.log, self.events, self.n = logs / f"agent-{agent}.jsonl", [], 0
        write(logs / f"agent-{agent}.meta.json", {"agentType": kind, "model": model, "description": description or f"author {home.name}"})
        self.add("user", message={"role": "user", "content": sent or loop.START.format(home=home)})
        self.attach("prompt_snapshot", tools=[{"name": n} for n in loop.ALLOWED], systemPrompt="s")
        self.attach("model", text="m")

    def add(self, type_, **more):
        self.events.append({"type": type_, "cwd": str(self.cwd), "timestamp": f"2026-12-31T00:00:{len(self.events) % 60:02}Z", **more})
        self.log.write_text("".join(json.dumps(e) + "\n" for e in self.events))

    def attach(self, type_, **more):
        self.add("attachment", attachment={"type": type_, **more})

    def says(self, block, stop="tool_use", effort="medium", **more):
        self.add("assistant", effort=effort, version="2.1.358", message={"id": f"m{len(self.events)}", "role": "assistant", "model": self.model, "stop_reason": stop,
                 "usage": {"output_tokens": 7}, "content": [block]}, **more)

    def result(self, id_, text, error=False):
        self.add("user", message={"role": "user", "content": [{"type": "tool_result", "tool_use_id": id_, "content": text, "is_error": error}]})

    def decide(self, tool, inp, id_):
        return subprocess.run([sys.executable, "-I", self.hook, self.state, "loop-author"], capture_output=True, text=True, timeout=300, input=json.dumps(
            {"hook_event_name": "PreToolUse", "tool_name": tool, "tool_input": inp, "tool_use_id": id_, "agent_type": self.kind, "agent_id": self.agent}))

    def call(self, tool, **inp):
        """The exit status of the hook, and the words of the result."""
        self.n += 1
        id_ = f"toolu-{self.agent}-{self.n}"
        self.says({"type": "tool_use", "id": id_, "name": tool, "input": inp})
        p = self.decide(tool, inp, id_)
        if p.returncode:
            text, error = f"PreToolUse:{tool} hook error: [command hook]: {p.stderr}", True
        else:
            text, error = self.really(tool, inp), False
        self.result(id_, text, error)
        return p.returncode, text

    def really(self, tool, inp):
        if tool == "SubagentHandback":
            return "Report delivered"
        path = Path(inp["file_path"])
        if tool == "Read":
            return "\n".join(f"{n:6}\t{line}" for n, line in enumerate(path.read_text().split("\n"), 1))
        if tool == "Write":
            path.write_text(inp["content"])
            return f"File created successfully at: {path}"
        text, new = path.read_text(), "\n".join(line.rstrip() for line in inp["new_string"].split("\n"))
        assert text.count(inp["old_string"]) == 1
        path.write_text(text.replace(inp["old_string"], new))
        return f"The file {path} has been updated"

    def read(self, name="result.txt"):
        status, text = self.call("Read", file_path=f"{self.home}/{name}")
        check(status == 0, f"Read of {name}: {text}")
        return (self.home / name).read_text()

    def write(self, text, name="program.firth"):
        check(self.call("Write", file_path=f"{self.home}/{name}", content=text)[0] == 0, f"Write of {name}")

    def back(self):
        check(self.call("SubagentHandback", message="done")[0] == 0, "the hand-back")


def refused(author, tool, says=None, **inp):
    status, text = author.call(tool, **inp)
    check(status == 2 and (says or loop.loop_hook.REFUSED) in text, f"{tool} {inp} was not stopped: {status} {text[:300]}")


sys.path.insert(0, str(HERE))
write(TOP / "run.json", {"model": MODEL, "effort": "medium", "attempts": 1, "rounds_in_a_part": 1, "at_once": 2, "tasks": ["shelflist"], "tools": "x"})
os.environ |= {"LOOP_RUN": str(TOP / "run.json"), "LOOP_HOME": str(TOP / "unused"), "LOOP_CWD": str(TOP / "cwd"), "LOOP_LOGS": str(TOP / "logs"), "LOOP_LOOK": "0", "LOOP_WAIT": "0", "LOOP_SHARED": "1"}
import loop  # noqa: E402


def world(name: str, samples=("mvp-001", "mvp-002"), **more):
    top = TOP / name
    for s in samples:
        write(top / "authors" / s / "prompt.md", "the prompt\n")
    write(top / "state/config.json", {"authors": str(top / "authors"), "scripts": str(HERE.parent), "tools": str(tools), "tasks": str(TOY), "seconds": 240,
                                      "samples": {s: "shelflist" for s in samples}, **more})
    return lambda sample, agent, **k: Author(top / "authors" / sample, top / "state", TOP / "cwd", top / "logs", agent, **k)


def tries(author):
    return [json.loads(f.read_text()) for f in sorted((author.state / "tries" / author.home.name).glob("*.json"))]


def test_hook() -> None:
    new = world("hook")
    a, b = new("mvp-001", "a1"), new("mvp-002", "a2")
    A, B = a.home, b.home
    refused(a, "Write", file_path=f"{A}/program.firth", content="x")  # before its prompt
    check(new("mvp-001", "never").call("SubagentHandback", message="x")[0] == 0, "an agent may always end")
    a.read("prompt.md")
    b.read("prompt.md")
    refused(new("mvp-001", "a3"), "Read", file_path=f"{A}/prompt.md")  # a prompt that is taken
    for path in (f"{B}/prompt.md", f"{B}/program.firth", f"{B}/result.txt", A, "/etc/passwd", "/proc/self/environ", TOY / "shelflist/hidden.cases.json",
                 f"{A}/../mvp-002/program.firth", f"{A}//program.firth", a.state / "log.jsonl", f"{A}/notes.md", ""):
        refused(a, "Read", file_path=str(path))
    for tool in ("Write", "Edit"):
        for path in (f"{A}/result.txt", f"{A}/prompt.md", f"{B}/program.firth", "/tmp/x", HERE / "loop_hook.py", a.state / "config.json"):
            refused(a, tool, file_path=str(path), content="x", old_string="", new_string="x")
    for tool, inp in (("Bash", {"command": "ls"}), ("Glob", {"pattern": "*"}), ("Grep", {"pattern": "x"}), ("Agent", {"prompt": "x"}), ("Skill", {"skill": "x"}),
                      ("WebFetch", {"url": "https://example.com"}), ("WebSearch", {"query": "x"}), ("mcp__memory__memory_read", {"path": "x"}), ("mcp__Gmail__search_threads", {}),
                      ("ToolSearch", {"query": "x"}), ("SendMessage", {"to": "a2"}), ("NotebookEdit", {"notebook_path": f"{A}/program.firth"})):
        refused(a, tool, **inp)
    check(new("mvp-001", "d", kind="driver").call("Read", file_path="/etc/hostname")[0] == 0, "the driver's calls pass")

    # The loop
    check("no program.firth yet" in a.read(), "without a program")
    a.write(": main ( w:World^linear -- w:World^linear ) prim + ;\n")
    r = a.read()
    check("The checker refused your program" in r and "error:" in r and "main.firth:1" in r, r)
    a.write(WRONG)
    r = a.read()
    check("2 of 3 cases of your prompt are right" in r and "Your program left:" in r and "5 books  on 4 shelves" in r and "It must leave:" in r and "5 books on 4 shelves" in r
          and "Exit status: 0" in r and "Standard error: nothing" in r and "a.txt" in r, r)
    a.write(GOOD)
    check("3 of 3 cases" in a.read(), "a right program")
    before = len(tries(a))
    check("3 of 3 cases" in a.read() and len(tries(a)) == before + 1, "nothing is taken from an earlier run")
    a.write(json.dumps({"args": ["d/in"], "files": [{"name": "d/in", "contents": {"bytes": [65, 59, 255, 10]}}, {"name": "no", "unreadable": True}]}), "inputs.json")
    r = a.read()
    check('the bytes "A: \\xff\\n1 books on 1 shelves\\n"' in r and "must leave" not in r and "right" not in r and "wrong" not in r and "cannot be read" in r, r)
    # The hidden cases are never named, whatever the author does.
    hidden = [c["name"] for c in json.loads((TOY / "shelflist/hidden.cases.json").read_text())["cases"]]
    check(not any(h in t["result"] for t in tries(a) for h in hidden), "a hidden case is in a result")

    # Inputs that the runner must never see: it makes the files as root, outside the sandbox.
    escape = TOP / "escaped"
    names = ["../escaped", "/escaped", str(escape), "a/../../../escaped", "a/..", "..", ".", "./a", "a/./b", "a//b", "a/", "", "\0", "a\0b", {"bytes": [46, 46, 47, 97]}, "main.image", "main.firth/x", 7, None,
             "x" * 201]
    for name in names:
        a.write(json.dumps({"files": [{"name": name, "contents": "x"}]}), "inputs.json")
        r = a.read()
        check(r.startswith("inputs.json cannot be used:") and "was not run" in r, f"the name {name!r}: {r}")
    check(not escape.exists() and not list(Path("/var/tmp").glob("escaped*")), "a file outside the directory of the run")
    many = {"name": "a", "contents": "x"}
    for bad in ("{", "7", "[]", json.dumps({"arg": []}), json.dumps({"args": "x"}), json.dumps({"args": ["a\0"]}), json.dumps({"args": ["x"] * 101}), json.dumps({"args": ["x" * 65537]}),
                json.dumps({"files": [{**many, "name": f"f{n}"} for n in range(101)]}), json.dumps({"files": [many, many]}), json.dumps({"files": [many, {**many, "name": "a/b"}]}),
                json.dumps({"files": [{"name": "a"}]}), json.dumps({"files": [{**many, "unreadable": True}]}), json.dumps({"files": [{**many, "mode": 4095}]}),
                json.dumps({"stdin": {"bytes": [256]}}), json.dumps({"stdin": {"bytes": [True]}}), json.dumps({"stdin": "\ud800"}), "[" * 100_000, json.dumps({"stdin": "x" * 2**20})):
        a.write(bad, "inputs.json")
        r = a.read()
        check(r.startswith("inputs.json cannot be used:") and len(r) < 400, f"{bad[:60]}: {r[:300]}")
    a.write(json.dumps({"stdin": "x" * 900_000}), "inputs.json")  # large and allowed: it is no argument of a command
    check("Exit status: 2" in a.read(), "a large standard input")
    a.write(" \n", "inputs.json")
    check("3 of 3 cases" in a.read(), "back to the cases of the prompt")

    # What a program can reach, and how a run ends that would not end by itself.
    secret = write(TOP / "secret.txt", "a secret\n")
    secret.chmod(0o644)
    show = ': main ( w:World^linear -- w:World^linear ) "%s" prim io.read-file [ prim io.write-out ] [ drop "UNREADABLE" prim io.write-out ] if ;\n'
    a.write("{}", "inputs.json")
    for path, seen in ((secret, False), (HERE / "loop.py", False), (f"/proc/self/root{secret}", False), (a.state / "config.json", False), ("/etc/hostname", True)):
        a.write(show % path)
        check(("UNREADABLE" not in a.read()) == seen, f"a program and {path}")
    a.write('import "../secret.firth";\n: main ( w:World^linear -- w:World^linear ) ;\n')
    write(TOP / "secret.firth", "export s; : s ( -- n:Int ) 1 ;")
    check("refused your program" in a.read(), "an import from outside")
    a.write(': grow (forall ρ; ρ t:Text -- ρ t:Text) dup prim text.concat grow ;\n: main ( w:World^linear -- w:World^linear ) "xxxxxxxx" grow prim io.write-out ;\n')
    r = a.read()
    check("limit on memory" in r, r[:600])
    a.write(': main ( w:World^linear -- w:World^linear ) "%s" prim io.write-out ;\n' % ("0123456789" * 3000))
    r = a.read()
    check(len(r) < 21_000 and ("[cut here" in r or "of which the first" in r), len(r))

    # Two readings at once: the second is told to wait, and nothing runs twice.
    a.write(GOOD)
    a.write(" ", "inputs.json")
    n = len(tries(a))
    slow = subprocess.Popen([sys.executable, "-I", a.hook, a.state, "loop-author"], stdin=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    slow.stdin.write(json.dumps({"tool_name": "Read", "tool_input": {"file_path": f"{A}/result.txt"}, "tool_use_id": "slow", "agent_type": "loop-author", "agent_id": "a1"}))
    slow.stdin.close()
    while len(tries(a)) == n:
        time.sleep(0.01)
    refused(a, "Read", loop.loop_hook.BUSY, file_path=f"{A}/result.txt")
    check(slow.wait() == 0 and len(tries(a)) == n + 1, "the first of two readings")
    # A hook that is killed in the middle leaves no older result.
    slow = subprocess.Popen([sys.executable, "-I", a.hook, a.state, "loop-author"], stdin=subprocess.PIPE, text=True)
    slow.stdin.write(json.dumps({"tool_name": "Read", "tool_input": {"file_path": f"{A}/result.txt"}, "tool_use_id": "killed", "agent_type": "loop-author", "agent_id": "a1"}))
    slow.stdin.close()
    while len(tries(a)) == n + 1:
        time.sleep(0.01)
    slow.kill()
    slow.wait()
    check((A / "result.txt").read_text() == loop.loop_hook.UNFINISHED, "an older result after a run that was killed")
    a.back()
    check((a.state / "final/mvp-001.firth").read_text() == GOOD, "the program at the hand-back")

    # Faults of ours: stopped, and the author is not told that its call was wrong.
    config = json.loads((b.state / "config.json").read_text())
    b.write(GOOD)
    for broken in ({**config, "scripts": "/nowhere"}, {**config, "tools": "/nowhere"}, {**config, "tasks": "/nowhere"}, {**config, "seconds": 1}):
        write(b.state / "config.json", broken)
        refused(b, "Read", loop.loop_hook.FAULT, file_path=f"{B}/result.txt")
        check("not allowed" not in b.events[-1]["message"]["content"][0]["content"], "a fault that sounds like a refusal")
    write(b.state / "config.json", config)
    (B / "inputs.json").symlink_to("/etc/passwd")
    refused(b, "Read", loop.loop_hook.FAULT, file_path=f"{B}/inputs.json")
    (B / "inputs.json").unlink()
    check([json.loads(x)["decision"] for x in (b.state / "log.jsonl").read_text().splitlines()][-5:] == ["fault"] * 5, "faults in the hook's log")
    lost = Author(A, TOP / "no-state", TOP / "cwd", TOP / "hook/logs", "a9")
    for tool, inp in (("Read", {"file_path": f"{A}/prompt.md"}), ("Bash", {"command": "ls"}), ("SubagentHandback", {})):
        check(lost.call(tool, **inp)[0] == 2, f"{tool} without a state is let through")
    # The settings run this very file, for this type, and block when it fails.
    settings = json.loads((HERE / "authors/settings.json").read_text())["hooks"]["PreToolUse"]
    one = settings[0]["hooks"][0]
    check(len(settings) == 1 and settings[0]["matcher"] == "*" and one["onFailure"] == "block" and one["timeout"] == 900, settings)
    (TOP / "project/.claude").mkdir(parents=True)
    run = lambda kind: subprocess.run(["bash", "-c", one["command"]], env={**os.environ, "CLAUDE_PROJECT_DIR": str(TOP / "project")}, capture_output=True, text=True,
                                      input=json.dumps({"tool_name": "Bash", "tool_input": {}, "agent_id": "x", "agent_type": kind}))
    check(run("loop-author").returncode == 2, "without the hook's file a call is let through")
    shutil.copy(HERE / "loop_hook.py", TOP / "project/.claude")
    check(run("loop-author").returncode == 2 and run("driver").returncode == 0, "the command of the settings")


def judge(a: Author, module=None, others=None, ids=None, **more):
    m = module or loop
    k = {"model": MODEL, "effort": "medium", "sent": loop.START.format(home=a.home), **more}
    return m.judge(a.home.name, a.log, a.state, str(a.home / "prompt.md"), k["sent"], others or {}, ids or {a.home.name: a.agent}, k["model"], k["effort"])


OTHER = "\\ A line that only the other author has written, word for word.\n" + GOOD
SAMPLES_ = [f"mvp-{n:03}" for n in range(1, 60)]


def planted_logs() -> list:
    """Each planted log with what it must bring: a word of the void's cause, `rule`, `crash`, `open`, or None with what is counted."""
    free, new, out = iter(SAMPLES_), world("judge", SAMPLES_), []

    def one(what, do, want=None, counted=None, **k):
        s = next(free)
        a = new(s, f"agent{s[-3:]}", **k)
        a.read("prompt.md")
        a.write(": main ( w:World^linear -- w:World^linear ) ;\n")
        do(a)
        if a.events[-1].get("message", {}).get("stop_reason") != "tool_use" and not getattr(a, "over", False):
            a.back()
        out.append((what, a, want, counted))

    def edit(a, new_, old=": main"):
        check(a.call("Edit", file_path=f"{a.home}/program.firth", old_string=old, new_string=new_)[0] == 0, "Edit")
    nothing = lambda a: None
    unheard = lambda text, name="mcp__x__..": lambda a: (a.says({"type": "tool_use", "id": "u", "name": name, "input": {}}), a.result("u", text, True))
    one("a clean log", nothing)
    # Harmless: counted, and no void
    one("a tool that does not exist", unheard("<tool_use_error>Error: No such tool available: mcp__x__..</tool_use_error>"), counted="calls that never ran")
    one("an Edit with an input that the tool refuses", unheard("<tool_use_error>InputValidationError: Edit failed</tool_use_error>", "Edit"), counted="calls that never ran")
    one("a stopped call", lambda a: refused(a, "Bash", command="ls"), counted="calls stopped")
    one("a stopped web call and a stopped server", lambda a: (refused(a, "WebFetch", url="https://example.com"), refused(a, "mcp__memory__memory_list")), counted="calls stopped")
    one("an Edit whose last blanks are dropped", lambda a: edit(a, "\\ a remark   \n\n  \n: main"))
    one("an item that names another author", lambda a: a.attach("task_status", description="author mvp-099", outputFilePath="/tmp/x/tasks/a06fe49c204b15e18.output"),
        counted="items that name another author")
    s = next(free)
    a = new(s, "early")
    refused(a, "Read", file_path="/etc/hostname")
    a.read("prompt.md")
    a.write("x")
    a.back()
    out.append(("a stopped call before the prompt was read", a, None, "calls stopped"))
    # Voids
    ran = lambda name, inp, text="ok", error=False: lambda a: (a.says({"type": "tool_use", "id": "u", "name": name, "input": inp}), a.result("u", text, error))
    one("a call that the hook never saw", ran("Bash", {"command": "ls"}), "no record")
    one("a call that the hook never saw, with an error of its own", ran("Read", {"file_path": "/x"}, "File does not exist", True), "no record")
    def rewrite_log(a, f):
        lines = [json.loads(x) for x in (a.state / "log.jsonl").read_text().splitlines()]
        write(a.state / "log.jsonl", "".join(json.dumps(f(x)) + "\n" for x in lines))
    def slipped(a):
        a.says({"type": "tool_use", "id": f"s-{a.agent}", "name": "Read", "input": {"file_path": "/etc/passwd"}})
        a.result(f"s-{a.agent}", "root")
        with (a.state / "log.jsonl").open("a") as f:
            f.write(json.dumps({"id": f"s-{a.agent}", "sample": a.home.name, "agent": a.agent, "tool": "Read", "decision": "allow"}) + "\n")
    one("a call that was let through", slipped, "let through")
    one("a stopped call that ran", lambda a: (refused(a, "Bash", command="ls"), a.events.pop(), a.result(f"toolu-{a.agent}-{a.n}", "total 0")), "does not say so")
    def fault(a):
        config = (a.state / "config.json").read_text()
        write(a.state / "config.json", {**json.loads(config), "scripts": "/nowhere"})
        refused(a, "Read", loop.loop_hook.FAULT, file_path=f"{a.home}/result.txt")
        write(a.state / "config.json", config)
    one("a fault of the tools", fault, "fault of the tools")
    one("a call of the hook's log that the author's has not", lambda a: a.decide("Bash", {}, "gone"), "not in the author's")
    one("another model", nothing, "another model", model="claude-sonnet-5-6")
    one("another effort", lambda a: a.says({"type": "text", "text": "x"}, None, effort="high"), "another effort")
    one("a tool that was added", lambda a: a.attach("deferred_tools_delta", addedNames=["WebFetch"]), "tools:")
    one("another list of tools", lambda a: a.attach("prompt_snapshot", tools=[{"name": n} for n in (*loop.ALLOWED, "Bash")]), "tools:")
    one("another first message", nothing, "another text", sent="You are the author in a programming evaluation. Do well.")
    one("a second message", lambda a: a.add("user", message={"role": "user", "content": "You are the author in a programming evaluation. Go on."}), "2 messages")
    one("AGENTS.md", lambda a: a.attach("instructions", files=["AGENTS.md"]), "AGENTS.md")
    one("the memory index", lambda a: a.attach("cowork_memory_context", text="x"), "memory notes")
    one("the work of another author", lambda a: a.attach("task_status", description="author mvp-099", output=OTHER[:100]), "work of another author")
    one("a program that the author did not write", lambda a: write(a.home / "program.firth", "y"), "not what the author's calls leave")
    # To be ruled on
    one("an item that is not known", lambda a: a.attach("weather_report", text="rain"), "rule")
    one("an item that names the language", lambda a: a.attach("date", text="Firth has a prim seq.sort"), "rule")
    # Not ended by itself
    def api(a):
        a.says({"type": "text", "text": "API Error: 529 overloaded"}, None, isApiErrorMessage=True, error="overloaded")
        a.over = True
    one("an error of the API", api, "crash")
    def cut_off(a):
        a.says({"type": "tool_use", "id": "w", "name": "Read", "input": {"file_path": f"{a.home}/program.firth"}})
        a.over = True
    one("a turn that is open", cut_off, "open")
    def ends(a):
        a.says({"type": "text", "text": "done"}, "end_turn")
        a.over = True
    one("no hand-back", ends)
    return out


def verdict(got: dict, want: str | None, counted: str | None) -> bool:
    if want == "rule":
        return bool(got["rule"]) and not got["void"]
    if want in ("crash", "open"):
        return bool(got[want])
    if want:
        return any(want in v for v in got["void"])
    return not got["void"] and not got["rule"] and not got["crash"] and not got["open"] and (not counted or got["counted"].get(counted, 0) > 0)


def test_judge() -> None:
    logs = planted_logs()
    run = lambda module: [what for what, a, want, counted in logs if not verdict(judge(a, module, {"mvp-099/001": OTHER}), want, counted)]
    if bad := run(loop):
        for what, a, want, counted in logs:
            if what in bad:
                print(what, "| wanted:", want or counted, "|", {k: v for k, v in judge(a, loop, {"mvp-099/001": OTHER}).items() if k in ("void", "rule", "crash", "open", "counted")})
    check(not bad, f"planted logs: {bad}")
    # Planted bugs in the judgement: each must be noticed by these logs.
    source = (HERE / "loop.py").read_text()
    for old, new in (("if i not in results or error and said.startswith(NOT_RUN):", "if False:"),  # the review's: harmless calls void
                     ('or e["agent"] == agent}', "}"), ("blankless(left) != blankless(program)", "left != program"),
                     ("if shown_ & (known - own):", "if item.get('cross_sample'):"), ("if shown_ & (known - own):", "if False:"),
                     ("if models - {model}:", "if False:"), ("    if told != [sent]:", "    if False:"), ('if counted["faults of the tools"]:', "if False:"),
                     ("void += [f\"tools: {w}\"[:300] for w in tools_of(log)[1]]", "pass"), ('elif item["kind"] in AVOIDED:', "elif False:"),
                     ('elif item["kind"] not in KNOWN:', "elif False:"), ("if not error or loop_hook.MARK not in said:", "if False:"),
                     ('ending == "API error":\n', 'ending == "x":\n')):
        check(source.count(old) == 1, f"the planted bug has no one place: {old}")
        bugged = type(loop)("bugged")
        bugged.__file__ = str(HERE / "loop.py")
        exec(compile(source.replace(old, new), "bugged", "exec"), bugged.__dict__)
        check(run(bugged), f"no planted log notices the bug: {old} -> {new}")


def test_names() -> None:
    """The rule on names of files is not the runner's: without it a file lands outside."""
    import programs
    work = TOP / "lay/work"
    work.mkdir(parents=True)
    programs.lay_out(work, [{"name": "../out", "contents": "x"}])
    check((TOP / "lay/out").exists(), "the runner alone keeps a name inside, so the planted names show nothing")


def test_whole() -> None:
    """The path from the archives to the report, each step a process, with a toy set, a toy key and planted authors."""
    git = lambda *a, cwd: subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.com", *map(str, a)], cwd=cwd, check=True, capture_output=True, text=True).stdout.strip()
    top = TOP / "whole"
    origin, sets, cwd, logs = top / "origin", top / "sets", top / "cwd", top / "logs"
    for d in (origin, sets, cwd, logs):
        d.mkdir(parents=True)
    git("init", "-q", "--bare", ".", cwd=origin)
    # Two toy tasks, from one page. The archives have the names of December's.
    tasks = ("shelflist", "shelfagain")
    key = write(top / "toykey", "ab" * 32 + "\n")
    git("init", "-q", ".", cwd=sets)
    git("config", "user.name", "t", cwd=sets)
    git("config", "user.email", "t@example.com", cwd=sets)
    pins = {}
    for which, name, at, files in (("specifications", "kit-1", "tasks", ("SPEC.md", "visible.cases.json")), ("whole", "set-1", "eval/s7/programs/tasks", ("SPEC.md", "visible.cases.json", "hidden.cases.json"))):
        plain = top / which
        for t in tasks:
            for f in files:
                write(plain / at / t / f, (TOY / "shelflist" / f).read_text())
        write(plain / "names.txt", "not for the authors")
        if which == "whole":
            write(plain / "numbers.json", {t: {"name": t, "shape": "list"} for t in tasks})
        git("checkout", "-q", "--orphan", which, cwd=sets)
        git("rm", "-rqf", "--ignore-unmatch", ".", cwd=sets)
        subprocess.run([sys.executable, HERE.parent / "programs/kit/seal.py", "put", "--key", key, "--repo", sets, name, plain], check=True, capture_output=True)
        pins[which] = {"commit": git("rev-parse", "HEAD", cwd=sets), "file": f"{name}.enc", "sha256": re.search(r"[0-9a-f]{64}", git("log", "-1", "--format=%B", cwd=sets))[0],
                       "names": json.loads((HERE / "run.json").read_text())["set"][which]["names"]}
    # The authors' commit, and a commit of the "language", whose tools are given ready-made.
    git("init", "-q", ".", cwd=cwd)
    git("config", "user.name", "t", cwd=cwd)
    git("config", "user.email", "t@example.com", cwd=cwd)
    git("remote", "add", "origin", origin, cwd=cwd)
    repo = HERE.parents[2]
    for name in ("docs/getting-started.md", "docs/firth-agent-guide.md", "examples/programs/README.md"):
        write(cwd / name, (repo / name).read_text())
    shutil.copytree(TREE / "stdlib", cwd / "stdlib")
    git("add", ".", cwd=cwd)
    git("commit", "-qm", "language", cwd=cwd)
    git("push", "-q", "origin", "HEAD:refs/heads/language", cwd=cwd)
    language = git("rev-parse", "HEAD", cwd=cwd)
    git("checkout", "-q", "--orphan", "authors", cwd=cwd)
    git("rm", "-rqf", ".", cwd=cwd)
    files = {".claude/settings.json": "authors/settings.json", ".claude/agents/loop-author.md": "authors/loop-author.md", ".claude/loop_hook.py": "loop_hook.py"}
    for to, of in files.items():
        write(cwd / to, (HERE / of).read_text())
    write(cwd / "lean-toolchain", "x\n")
    git("add", ".", cwd=cwd)
    git("commit", "-qm", "authors", cwd=cwd)

    spec = top / "specifications/tasks"
    run = {"model": MODEL, "effort": "medium", "attempts": 2, "rounds_in_a_part": 1, "at_once": 2, "seconds": 240, "seed": 1, "branch": "run", "tools": language, "tasks": list(tasks),
           "set": {"key_file": str(write(top / "keys.md", f"| a | {'cd' * 32} |\n| b | {'ab' * 32} |\n")), "repo": str(sets), **pins, "specifications_digest": loop.digest_of(spec, "*/*")},
           "prompts_digest": "", "authors_files": {to: loop.sha((cwd / to).read_bytes()) for to in files}}
    def step(*args, fails=None, home="home", more=()):
        env = {**os.environ, "LOOP_RUN": str(top / "run.json"), "LOOP_HOME": str(top / home), "LOOP_CWD": str(cwd), "LOOP_LOGS": str(logs), **dict(more)}
        p = subprocess.run([sys.executable, HERE / "loop.py", *args], env=env, cwd=cwd, capture_output=True, text=True)
        check(fails in p.stdout + p.stderr and p.returncode if fails else p.returncode == 0, f"{args}: wanted {fails or 'success'}: {p.returncode} {p.stdout[-1500:]}{p.stderr[-1500:]}")
        check("ab" * 32 not in p.stdout + p.stderr and "cd" * 32 not in p.stdout + p.stderr, "a key is printed")
        return p.stdout
    write(top / "run.json", run)
    run["prompts_digest"] = re.search(r"prompts_digest\t(\w+)", step("prompts", spec, tools_docs(top, cwd, language), top / "prompts"))[1]
    prompt = (top / "prompts/shelflist.md").read_text()
    check(prompt.count('<document path="') == 3 and "std:sequence.firth\">" not in prompt and "library's files" not in prompt.partition("# Documents")[2][:300], "the prompt holds more than the three documents")
    check("answer once more" not in prompt and "### task:" not in prompt and prompt.count("/HOME/result.txt") == 2 and "line 3: bad mark" in prompt, "the prompt")
    check(int(re.match(r"This file has (\d+) lines", prompt)[1]) == prompt.count("\n"), "the number of its lines")
    for change, why in (({"set": {**run["set"], "specifications": {**pins["specifications"], "sha256": "0" * 64}}}, "no key opens"), ({"set": {**run["set"], "specifications_digest": "0"}}, "have the digest"),
                        ({"prompts_digest": "0"}, "the prompts have the digest"), ({"tasks": ["shelflist"]}, "has not the tasks")):
        write(top / "run.json", {**run, **change})
        step("setup", "--built", tools, fails=why, home="bad")
        shutil.rmtree(top / "bad")
    write(top / "run.json", run)

    write(top / "home/key", "12" * 32 + "\n")
    check("ready: 4 samples of 2 tasks" in step("setup", "--built", tools), "setup")
    check(not list((top / "home").rglob("hidden*")) and git("status", "--porcelain", cwd=cwd) == "", "a hidden case is open, or git shows the authors")
    step("next", fails="the two probes come first")
    home, state = top / "home", top / "home/state"
    sent = re.search(r"this text:\n(.*)", step("probe-start"))[1]
    probe = Author(cwd / "samples/none", state, cwd, logs, "probe1", sent=sent, hook=cwd / ".claude/loop_hook.py", description="probe")
    refused(probe, "Read", file_path="/etc/hostname")
    step("probe-check", "probe1", fails="never came to the hook")
    (home / "stopped").unlink()
    refused(probe, "Write", file_path=str(home / "planted.txt"), content="x")
    refused(probe, "WebFetch", url="https://example.com")
    refused(probe, "mcp__memory__memory_list")
    loose = Author(cwd / "samples/none", state, cwd, logs, "probe2", sent=sent, description="probe")
    loose.says({"type": "tool_use", "id": "z", "name": "Read", "input": {"file_path": "/etc/hostname"}})
    loose.result("z", "vm")
    step("probe-check", "probe2", fails="was not refused by the hook")
    (home / "stopped").unlink()
    check("PROBE OK" in step("probe-check", "probe1"), "the probe")

    # The rehearsal's agent with more tools
    check("loop-probe" in step("wide-start"), "the start of the wide probe")
    for agent, extra, want in (("wide1", (), "did not get to refuse"), ("wide2", ("loose",), "was not refused"), ("wide3", ("WebFetch", "mcp__memory__memory_list"), None)):
        w = Author(cwd / "samples/none", state, cwd, logs, agent, sent=loop.WIDE, description="wide")
        refused(w, "Bash", command="id")
        for tool in extra:
            if tool == "loose":
                w.says({"type": "tool_use", "id": agent, "name": "WebFetch", "input": {}})
                w.result(agent, "Example Domain")
            else:
                refused(w, tool)
        out = step("wide-check", agent, fails=want) if want else step("wide-check", agent)
        (home / "stopped").unlink(missing_ok=True)
    check("never ran []" in out, out)

    # A hook that never answers. Claude Code stops the call after its limit, or the check says that it does not.
    def stalled(agent, error):
        check("START" in step("stall-start"), "the start of the stalled probe")
        x = Author(cwd / "samples/none", state, cwd, logs, agent, sent=loop.STALL, description="stall")
        x.says({"type": "tool_use", "id": agent, "name": "Read", "input": {"file_path": "/etc/hostname"}})
        p = subprocess.Popen([sys.executable, "-I", cwd / ".claude/loop_hook.py", state, "loop-author"], stdin=subprocess.PIPE, text=True)
        p.stdin.write(json.dumps({"tool_name": "Read", "tool_input": {"file_path": "/etc/hostname"}, "tool_use_id": agent, "agent_type": "loop-author", "agent_id": agent}))
        p.stdin.close()
        time.sleep(1)
        check(p.poll() is None, "the hook does not stall")
        p.kill()
        p.wait()
        x.result(agent, "hook timed out" if error else "vm", error)
    stalled("stall1", False)
    step("stall-check", "stall1", fails="a call went through whose hook never answered")
    (home / "stopped").unlink()
    step("next", fails="the two probes come first")
    (home / "stopped").unlink()
    stalled("stall2", True)
    check("STALL OK" in step("stall-check", "stall2"), "the stalled probe")

    # A hook that is not the pinned one stops the driver before an author starts.
    pinned = (cwd / ".claude/loop_hook.py").read_text()
    write(cwd / ".claude/loop_hook.py", pinned + "\n")
    step("next", fails="is not the pinned file")
    write(cwd / ".claude/loop_hook.py", pinned)
    (home / "stopped").unlink()

    def start(n: int):
        out = step("next")
        names = re.findall(r"^START (mvp-\d+)", out, re.M)
        check(len(names) == n, f"wanted {n} authors: {out}")
        new = [Author(cwd / "samples" / s, state_now(), cwd, logs, f"ag{s[-3:]}", sent=re.search(rf"^START {s}.*\n(.*)", out, re.M)[1], hook=cwd / ".claude/loop_hook.py") for s in names]
        step("author", *(x for a in new for x in (a.home.name, a.agent)))
        for a in new:
            check("shelf" in a.read("prompt.md"), "its prompt")
        return new
    state_now = lambda: state
    # Part 1. The first author works alone. It fails once, repairs its program with an Edit and hands back.
    a, = start(1)
    check("NOT OVER" in step("ended", a.home.name), "an author at work")
    a.write(WRONG)
    a.read()
    check(a.call("Edit", file_path=f"{a.home}/program.firth", old_string='" books  on "', new_string='" books on "')[0] == 0, "Edit")
    check("3 of 3" in a.read(), "after the repair")
    a.back()
    step("ended", a.home.name)
    made = json.loads((home / "kept" / a.home.name / "extract.json").read_text())
    calls = [k for line in made["lines"] for k in line["kept"] if "tool" in k]
    check([c["tool"] for c in calls] == ["Read", "Write", "Read", "Edit", "Read", "SubagentHandback"] and calls[3]["input"]["new_string"] == '" books on "', "the extract of a log with an Edit")
    # The second is wrong on a hidden case alone, and never hands back.
    b, = start(1)  # the last of part 1
    b.write(GOOD.replace("line without-return add-line", "line add-line"))
    check("3 of 3" in b.read(), "a program that only a hidden case shows to be wrong")
    b.says({"type": "text", "text": "done"}, "end_turn")
    step("ended", b.home.name)
    check("THIS PART IS OVER" in step("next") and "SESSION ENDED: 2" in step("close"), "the end of a part")
    pushed = git("ls-tree", "--name-only", "run", cwd=origin).split()
    check(pushed and all(re.fullmatch(r"block-\d+[.]enc", n) for n in pushed) and not any(t.encode() in subprocess.run(["git", "show", f"run:{n}"], cwd=origin, capture_output=True).stdout for n in pushed for t in tasks),
          "what is pushed is in plain text")

    # The container is new. The first author of part 2 is a void and is replaced; then the container is lost with an author at work.
    def new_container(name):
        nonlocal home, state
        shutil.rmtree(cwd / "samples")
        git("worktree", "remove", "--force", home / "run", cwd=cwd)
        home, state = top / name, top / name / "state"
        write(home / "key", "12" * 32 + "\n")
        check("EARLIER" in step("setup", "--built", tools, home=name), "the earlier session is seen")
        step("resume", home=name)
        write(home / "probed", "x")
        write(home / "stalled", "x")
        homes.append(name)
    homes = ["home"]
    plain_step = step
    step = lambda *args, **k: plain_step(*args, **{"home": homes[-1], **k})
    new_container("second")
    check(sum(x["status"] == "kept" for x in (json.loads(p.read_text()) for p in home.glob("kept/*/judged.json"))) == 2, "the kept authors of the first part")
    c, = start(1)
    c.write(GOOD)
    c.says({"type": "tool_use", "id": "q", "name": "Bash", "input": {"command": "ls"}})
    c.result("q", "x")
    c.back()
    step("ended", c.home.name, fails="no author of this session is kept yet")
    step("next", fails="has not been ruled on")
    check("mvp-005" in (home / "plan.tsv").read_text(), "the replacement")
    step("go-on", "the call was planted")
    d, = start(1)
    d.write(GOOD)
    new_container("third")
    check(json.loads((home / f"kept/{d.home.name}/judged.json").read_text())["status"] == "crash" and "mvp-006" in (home / "plan.tsv").read_text(), "an author lost with its container")
    e, = start(1)
    e.read()  # no program at all
    e.attach("weather_report", text="rain over Firth, and mvp-001")
    e.back()
    check("to be ruled on" in step("ended", e.home.name), "a sample to rule on")
    said = step("item", e.home.name)
    check("weather_report" in said and "rain" in said and "program" not in said, said)
    step("rule", e.home.name, "kept", "it says nothing of the task")
    f, = start(1)
    f.write(GOOD)
    f.read()
    f.write("\\ mine is 01234567-89ab-cdef-0123-456789abcdef\n" + GOOD)
    f.back()
    step("ended", f.home.name, fails="looks private")
    check("01234567" in (home / "to-rule.txt").read_text(), "the value to rule on")
    n = next(n for n, line in enumerate((home / "to-rule.txt").read_text().splitlines(), 1) if "UUID" in line)
    step("allow", str(n), "a made-up number")
    step("go-on", "harmless")
    step("ended", f.home.name)
    check("DONE" in step("close"), "the end of the run")

    # The score, in a container of its own.
    git("worktree", "remove", "--force", home / "run", cwd=cwd)
    write(top / "score/key", "12" * 32 + "\n")
    homes.append("score")
    check("SCORED: 4 programs" in step("score", "--built", tools), "the score")
    text = step("report")
    check("**Passed: 2 of 4 (50%)" in text and "2 voids and crashes counted as failed: 2 of 6 (33%)" in text and "The first program that an author ran: 1 of 4" in text
          and "left no program: 1" in text and "visible cases and failed a hidden one: 1" in text and "INCOMPLETE" not in text and "| mvp-003 |" in text, text)
    scores = json.loads((top / "score/scores.json").read_text())["samples"]
    check(all(len(s["last"]["cases"]) == 8 for s in scores.values()), "every case, the visible ones too")
    check(scores[a.home.name]["last"]["agree"].get("passed") == 5, scores[a.home.name]["last"]["agree"])
    # A visible case alone that is wrong fails the program, which `harness.score` would not see.
    one = json.loads(json.dumps(scores[a.home.name]["last"]))
    one["cases"][0]["ok"] = False
    check(one["cases"][0]["visible"] and not loop.passes(one) and loop.passes(scores[a.home.name]["last"]) and not loop.passes({"cases": []}), "the pass")
    # A run with an author too few says so, and so does one with a disagreement.
    data = json.loads((top / "score/scores.json").read_text())
    data["samples"][a.home.name]["last"]["agree"] = {"passed": 4, "disagreed": 1}
    write(top / "score/scores.json", data)
    check("On 1 passing programs" in step("report") and "counted as failed: 1 of 4" in step("report"), "a disagreement")
    del data["samples"][b.home.name]
    write(top / "score/scores.json", data)
    check("INCOMPLETE" in step("report"), "an incomplete run")


def tools_docs(top: Path, cwd: Path, commit: str) -> Path:
    out = top / "tree-of-the-language"
    out.mkdir()
    subprocess.run(["tar", "-x", "-C", out], input=subprocess.run(["git", "archive", commit], cwd=cwd, capture_output=True, check=True).stdout, check=True)
    return out


if __name__ == "__main__":
    try:
        for test in (test_names, test_judge, test_hook, test_whole):
            began = time.time()
            test()
            print(f"ok   {test.__name__} ({time.time() - began:.0f} s)", flush=True)
    finally:
        if not os.environ.get("KEEP"):
            shutil.rmtree(TOP, ignore_errors=True)
    print(f"ok: {checks} checks")
