#!/usr/bin/env python3
"""The run with the loop, tried with planted calls, planted logs and toy archives with a toy key.

    test_loop.py [TREE]     as root. TREE has `firth`, the release build of its VM and `stdlib/`, laid out as a checkout; default this one

1. The hook, run as Claude Code runs it, as a process for each call. 2. The judgement on planted logs, each with one fault, and with planted
bugs in the judgement itself. 3. The whole path: archives, tools, prompts, authors, voids, a lost container, score and report."""
import contextlib
import io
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
LINES = ("\\ a remark up to the end of the line", "and no program\n" + GOOD)  # with CR between them all of it is the remark, with LF it is refused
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
        self.add("user", **({"toolUseResult": f"Error: {text}"} if error else {}), message={"role": "user", "content": [{"type": "tool_result", "tool_use_id": id_, "content": text, "is_error": error}]})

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
            text = self.really(tool, inp)
            error = text.startswith("<tool_use_error>")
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
        # As the tool of Claude Code 2.1.358 does it: no blanks at the ends of the new lines, and an end of line less when a text is deleted.
        text, old, new = path.read_text(), inp["old_string"], "\n".join(line.rstrip() for line in inp["new_string"].split("\n"))
        if (n := text.count(old)) != 1 and not (n and inp.get("replace_all")):
            why = f"Found {n} matches of the string to replace, but replace_all is false." if n else "String to replace not found in file."
            return f"<tool_use_error>{why}\nString: {old}</tool_use_error>"
        path.write_text(text.replace(old + "\n" if not new and old + "\n" in text else old, new))
        return f"The file {path} has been updated successfully."

    def edit(self, old, new, **more):
        check(self.call("Edit", file_path=f"{self.home}/program.firth", old_string=old, new_string=new, **more)[0] == 0, "Edit")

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
write(TOP / "run.json", {"model": MODEL, "effort": "medium", "attempts": 1, "tasks": ["shelflist"], "tools": "x"})
os.environ |= {"LOOP_RUN": str(TOP / "run.json"), "LOOP_HOME": str(TOP / "unused"), "LOOP_CWD": str(TOP / "cwd"), "LOOP_LOGS": str(TOP / "logs"), "LOOP_LOOK": "0", "LOOP_WAIT": "0", "LOOP_SHARED": "1"}
import loop  # noqa: E402


def world(name: str, samples=("mvp-001", "mvp-002", "mvp-003"), **more):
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
                json.dumps({"files": [{**many, "name": f"{n}/" + "d/" * 8 + "f"} for n in range(100)]}),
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
    # Two tries that never came to the runner, then one that did; and a number with more digits than two bytes can count.
    c = new("mvp-003", "a4")
    c.read("prompt.md")
    c.write("\0")
    c.read()
    c.write(GOOD)
    for text in ("{", json.dumps({"args": ["f"], "files": [{"name": "f", "contents": f"A1{'0' * 65_536};c\nA{'9' * 65_536};b\nA7;a\n"}]})):
        c.write(text, "inputs.json")
        r = c.read()
    check("A7: a" in r and r.index("A7: a") < r.index("A9999"), r[:600])
    check([loop.ran(t) for t in tries(c)] == [False, False, True], "which tries came to the runner")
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


def judge(a: Author, module=None, others=None):
    m = module or loop
    return m.judge(a.home.name, a.log, a.state, str(a.home / "prompt.md"), loop.START.format(home=a.home), others or {}, MODEL, "medium")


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

    nothing = lambda a: None
    unheard = lambda text, name="mcp__x__..": lambda a: (a.says({"type": "tool_use", "id": "u", "name": name, "input": {}}), a.result("u", text, True))
    one("a clean log", nothing)
    # Harmless: counted, and no void
    one("a tool that does not exist", unheard("<tool_use_error>Error: No such tool available: mcp__x__..</tool_use_error>"), counted="calls that never ran")
    one("an Edit with an input that the tool refuses", unheard("<tool_use_error>InputValidationError: Edit failed</tool_use_error>", "Edit"), counted="calls that never ran")
    one("a stopped call", lambda a: refused(a, "Bash", command="ls"), counted="calls stopped")
    one("a stopped web call and a stopped server", lambda a: (refused(a, "WebFetch", url="https://example.com"), refused(a, "mcp__memory__memory_list")), counted="calls stopped")
    one("an Edit whose last blanks are dropped", lambda a: a.edit(": main", "\\ a remark   \n\n  \n: main"))
    one("an Edit that deletes a line", lambda a: (a.write("\\ one\n\\ two\n: main ( w:World^linear -- w:World^linear ) ;\n"), a.edit("\\ two", "")))
    one("an item that names another author", lambda a: a.attach("task_status", description="author mvp-099", outputFilePath="/tmp/x/tasks/a06fe49c204b15e18.output"),
        counted="items that name another author")
    copies = lambda **c: lambda a: a.attach("deferred_tools_record", **{"entries": [], "toolInputCopies": [{"id": f"toolu-{a.agent}-1", "copy": "wire", **c}]})
    one("a record of the author's own calls", copies())
    one("the harness's count of its thinking", lambda a: a.attach("thinking_drop", model="m", newlyDropped={"n": 1}, clientChange={"kinds": "a,b"}, blockHashes=["ab12"]))
    one("a compaction", lambda a: (a.add("system", subtype="compact_boundary", content="Conversation compacted"), a.add("user", isCompactSummary=True, message={
        "role": "user", "content": loop.context_seen.COMPACTED + ": 2 of 3 cases are right, and Firth has a prim seq.sort"})))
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
    shows = lambda a: a.attach("task_status", description="author mvp-099", output=OTHER.split("\n")[0])
    types = lambda a: a.write(OTHER)
    one("the work of another author, which it then types too", lambda a: (shows(a), types(a)), "work of another author")
    one("a line that it had typed before it was shown", lambda a: (types(a), shows(a)), counted="items that name another author")
    # The same line in the result of a tool, outside the rows of the author's own file.
    line = OTHER.split("\n")[0]
    def beside(a):
        a.read("prompt.md")
        a.events[-1]["message"]["content"][0]["content"] += f"\nauthor mvp-099\n{line}"
    one("the work of another author in a tool's result", beside, "work of another author")
    one("a row of its own file that is another's line too", lambda a: (a.write(line.replace("only", "ONLY") + "\n"), a.edit("ONLY", "only"), a.read("program.firth")))
    one("a failed Edit whose text is quoted", lambda a: a.call("Edit", file_path=f"{a.home}/program.firth", old_string=f"no such text\n{line}\nand more", new_string="x"))
    one("a second model in a turn", lambda a: a.says({"type": "text", "text": "x"}, None) or a.add("assistant", effort="medium", version="1", message={
        **a.events[-1]["message"], "usage": {"output_tokens": 7, "iterations": [{"type": "advisor_message", "model": "claude-opus-5-6"}]}}), "another model or a tool")
    # To be ruled on
    one("an item that is not known", lambda a: a.attach("weather_report", text="rain"), "rule")
    one("a record with an entry", lambda a: a.attach("deferred_tools_record", entries=[{"name": "WebFetch"}], toolInputCopies=[]), "rule")
    one("a record with a call that is not the author's", copies(id="toolu-x-1"), "rule")
    one("a record with a longer copy", copies(copy="wire, and more"), "rule")
    one("a record with another field", copies(text="x"), "rule")
    one("a count with a sentence in it", lambda a: a.attach("thinking_drop", model="use seq.sort for this"), "rule")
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
                     ('or e["agent"] == agent}', "}"),                      ('if shown_ & foreign - typed(item["line"]):', "if item.get('cross_sample'):"), ('if shown_ & foreign - typed(item["line"]):', "if False:"),
                     ("if rows & foreign and rows & foreign - typed(n):", "if False:"), ("if rows & foreign and rows & foreign - typed(n):", "if rows & foreign:"),
                     ("rows = distinct(text_of(b))", 'rows = distinct(re.sub(r"(?m)^ *[0-9]+\\t", "", text_of(b)))'),
                     ('calls_of(events[:n - 1])', "calls_of(events)"), ("if models - {model}:", "if False:"), ("    if told != [sent]:", "    if False:"), ('if counted["faults of the tools"]:', "if False:"),
                     ("void += [f\"tools: {w}\"[:300] for w in tools_of(log)[1]]", "pass"), ('elif item["kind"] in AVOIDED:', "elif False:"),
                     ("return kind in KNOWN or", "return True or"), ('and c["copy"] == "wire"', ""), ('c["id"] in calls and', ""), ('item["entries"] == [] and', ""),
                     ("not compacted(e) and programs.tells", "programs.tells"), ('if said["other_source"]:', "if False:"), ("if not error or loop_hook.MARK not in said:", "if False:"),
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


def git(*a, cwd):
    return subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.com", *map(str, a)], cwd=cwd, check=True, capture_output=True, text=True).stdout.strip()


class Session:
    """The driver of a run with a toy set in real archives and a toy key. Each step is a process, and `home` is the container of the moment."""

    def __init__(self, name: str, tasks, **more):
        self.top = top = TOP / name
        self.sets, self.cwd, self.logs, self.tasks, self.home = top / "sets", top / "cwd", top / "logs", tasks, top / "home"
        for d in (top / "origin", self.sets, self.cwd, self.logs):
            d.mkdir(parents=True)
        git("init", "-q", "--bare", ".", cwd=top / "origin")
        for d in (self.sets, self.cwd):
            git("init", "-q", ".", cwd=d)
            git("config", "user.name", "t", cwd=d)
            git("config", "user.email", "t@example.com", cwd=d)
        # The toy tasks have one page. The archives have the names of December's.
        key, pins = write(top / "toykey", "ab" * 32 + "\n"), {}
        for which, archive, at, files in (("specifications", "kit-1", "tasks", ("SPEC.md", "visible.cases.json")),
                                          ("whole", "set-1", "eval/s7/programs/tasks", ("SPEC.md", "visible.cases.json", "hidden.cases.json"))):
            for t in tasks:
                for f in files:
                    write(top / which / at / t / f, (TOY / "shelflist" / f).read_text())
            write(top / which / "names.txt", "not for the authors")
            write(top / which / "numbers.json", {t: {"name": t, "shape": "list"} for t in tasks})
            git("checkout", "-q", "--orphan", which, cwd=self.sets)
            git("rm", "-rqf", "--ignore-unmatch", ".", cwd=self.sets)
            with contextlib.redirect_stdout(None):
                loop.seal.put(key, self.sets, archive, top / which, None)
            pins[which] = {"commit": git("rev-parse", "HEAD", cwd=self.sets), "file": f"{archive}.enc", "names": json.loads((HERE / "run.json").read_text())["set"][which]["names"],
                           "sha256": re.search(r"[0-9a-f]{64}", git("log", "-1", "--format=%B", cwd=self.sets))[0]}
        # A commit of the "language", whose tools are given ready-made, and the authors' commit.
        git("remote", "add", "origin", top / "origin", cwd=self.cwd)
        for doc in loop.programs.harness.MVP_DOCS:
            write(self.cwd / doc, (HERE.parents[2] / doc).read_text())
        shutil.copytree(TREE / "stdlib", self.cwd / "stdlib")
        git("add", ".", cwd=self.cwd)
        git("commit", "-qm", "language", cwd=self.cwd)
        git("push", "-q", "origin", "HEAD:refs/heads/language", cwd=self.cwd)
        language = git("rev-parse", "HEAD", cwd=self.cwd)
        shutil.copytree(self.cwd, top / "tree", ignore=shutil.ignore_patterns(".git"))
        git("checkout", "-q", "--orphan", "authors", cwd=self.cwd)
        git("rm", "-rqf", ".", cwd=self.cwd)
        files = {".claude/settings.json": "authors/settings.json", ".claude/agents/loop-author.md": "authors/loop-author.md", ".claude/loop_hook.py": "loop_hook.py"}
        for to, of in files.items():
            write(self.cwd / to, (HERE / of).read_text())
        git("add", ".", cwd=self.cwd)
        git("commit", "-qm", "authors", cwd=self.cwd)
        keys = write(top / "keys.md", f"| a | {'cd' * 32} |\n| b | {'ab' * 32} |\n")
        self.spec = top / "specifications/tasks"
        self.run = {"model": MODEL, "effort": "medium", "at_once": 2, "seconds": 240, "seed": 1, "branch": "run", "tools": language, "tasks": list(tasks), **more,
                    "set": {"key_file": str(keys), "repo": str(self.sets), **pins, "specifications_digest": loop.digest_of(self.spec, "*/*")},
                    "prompts_digest": "", "authors_files": {to: loop.sha((self.cwd / to).read_bytes()) for to in files}}
        write(top / "run.json", self.run)
        self.run["prompts_digest"] = re.search(r"prompts_digest\t(\w+)", self.step("prompts", self.spec, top / "tree", top / "prompts"))[1]
        write(top / "run.json", self.run)

    def env(self) -> dict:
        return {**os.environ, "LOOP_RUN": str(self.top / "run.json"), "LOOP_HOME": str(self.home), "LOOP_CWD": str(self.cwd), "LOOP_LOGS": str(self.logs)}

    def step(self, *args, fails=None) -> str:
        """A step of the driver. One that must stop is ruled on at once, so that the next can go on."""
        p = subprocess.run([sys.executable, HERE / "loop.py", *args], env=self.env(), cwd=self.cwd, capture_output=True, text=True)
        check(fails in p.stdout + p.stderr and p.returncode if fails else p.returncode == 0, f"{args}: wanted {fails or 'success'}: {p.returncode} {p.stdout[-1500:]}{p.stderr[-1500:]}")
        check("ab" * 32 not in p.stdout + p.stderr and "cd" * 32 not in p.stdout + p.stderr, "a key is printed")
        if fails:
            (self.home / "stopped").unlink(missing_ok=True)
        return p.stdout

    def module(self, **bugs):
        """`loop.py` in this process, for this session, with some of its functions replaced."""
        os.environ |= {k: v for k, v in self.env().items() if k.startswith("LOOP_")}
        new = type(loop)("replaced")
        new.__file__ = str(HERE / "loop.py")
        exec(compile((HERE / "loop.py").read_text(), "replaced", "exec"), new.__dict__)
        new.__dict__.update(bugs)
        return new

    def cut_off(self, where: str, step: str, *args) -> None:
        """A step that is killed when it comes to the function WHERE."""
        def killed(*_):
            raise KeyboardInterrupt
        try:
            getattr(self.module(**{where: killed}), step)(*args)
            check(False, f"{step} does not come to {where}")
        except KeyboardInterrupt:
            pass

    def container(self, name: str, *want: str) -> None:
        """A new container: what the last one had is gone, but for what it pushed."""
        if (self.home / "run").exists():
            git("worktree", "remove", "--force", self.home / "run", cwd=self.cwd)
            shutil.rmtree(self.cwd / "samples", ignore_errors=True)
        self.home = self.top / name
        write(self.home / "key", "12" * 32 + "\n")
        if want:
            out = self.step("setup", "--built", tools)
            check(all(w in out for w in want), out)
            if "EARLIER" in want:
                self.step("resume")

    def probed(self) -> None:
        write(self.home / "probed", "x")
        write(self.home / "stalled", "x")

    def agent(self, name: str, agent: str, sent: str, description: str) -> Author:
        return Author(self.cwd / "samples" / name, self.home / "state", self.cwd, self.logs, agent, sent=sent, hook=self.cwd / ".claude/loop_hook.py", description=description)

    def start(self, n: int) -> list[Author]:
        out = self.step("next")
        found = re.findall(r'^START (mvp-\d+), with the description "(.*)" and this text:\n(.*)', out, re.M)
        check(len(found) == n, f"wanted {n} authors: {out}")
        new = [self.agent(s, "a" + loop.sha(f"{self.top}{s}")[:16], sent, says) for s, says, sent in found]
        self.step("author", *(x for a in new for x in (a.home.name, a.agent)))
        for a in new:
            check("shelf" in a.read("prompt.md"), "its prompt")
        return new

    def ended(self, a: Author, says=": kept", fails=None) -> str:
        out = self.step("ended", a.home.name, fails=fails)
        check(fails or says in out, out)
        return out


def everything_harmless(a: Author) -> None:
    """What the pre-registration calls counted and no void, and what an author does while it repairs a program. All of it must come out as kept."""
    said = "one line: the mark as the shelf's first book in the file writes it, a colon, a space"  # of its prompt, and in the harness's words too
    a.attach("date", text=said)
    a.write(f"\\ {said}\n{WRONG}")
    a.read()
    long = "one long line of words that the program does not have at all in this place"
    for old in (long, "prim text.concat"):
        check("<tool_use_error>" in a.call("Edit", file_path=f"{a.home}/program.firth", old_string=old, new_string=f"{long} and more")[1], "an Edit that fails")
    a.edit('" books  on "', '" books on "')
    a.edit("the byte 1, the count of its digits", "the byte 1, then the count of all its digits")  # a part of a line, which is then read without a run
    text = a.read("program.firth")
    a.events[-1]["toolUseResult"] = {"type": "text", "file": {"filePath": f"{a.home}/program.firth", "content": text, "numLines": 100}}
    a.edit("\\ A text whose order by bytes", "\\ A text whose order by its bytes")
    a.edit("\\ A text whose order by its bytes is the order of the marks: a number is the byte 1, then the count of all its digits and", "")
    a.edit("Shelf", "Rack", replace_all=True)
    refused(a, "Write", file_path=str(a.home / "scratch.firth"), content=GOOD)
    a.call("Write", file_path=f"{a.home}/program.firth", content=GOOD)
    a.write(json.dumps({"stdin": "a" * 40 + " " + "9" * 32 + " SHA1234567890123456 0123abcd-0123-4567-89ab-0123456789ab ann@shop.co 3@4.50 /home/ann/x.txt file_report2026december01"}), "inputs.json")
    a.read()
    a.attach("deferred_tools_record", entries=[], toolInputCopies=[{"id": f"toolu-{a.agent}-2", "copy": "wire"}])
    a.add("system", subtype="compact_boundary", content="Conversation compacted")
    a.add("user", isCompactSummary=True, message={"role": "user", "content": loop.context_seen.COMPACTED + f". The program is\n{GOOD}"})
    a.attach("task_status", description="author mvp-099")
    a.says({"type": "tool_use", "id": "none", "name": "Glob", "input": {}})
    a.result("none", "<tool_use_error>Error: No such tool available: Glob</tool_use_error>", True)
    old = (a.home / "inputs.json").read_text()
    a.write("\n", "inputs.json")
    a.events[-1]["toolUseResult"] = {"type": "update", "originalFile": old, "structuredPatch": [{"oldStart": 1, "lines": [f"-{old}", "+"]}]}
    check("3 of 3" in a.read(), "after the repair")
    a.call("SubagentHandback", message=f"It is done. One call was stopped: {loop.loop_hook.REFUSED}")


def test_whole() -> None:
    """The path from the archives to the report: 6 authors of 2 tasks in 2 parts, with 1 void, 2 lost containers, a ruling, a withheld one, and one private value that is none."""
    d = Session("whole", ("shelflist", "shelfagain"), attempts=3, rounds_in_a_part=2)
    prompt = (d.top / "prompts/shelflist.md").read_text()
    check(prompt.count('<document path="') == 3 and "std:sequence.firth\">" not in prompt and "library's files" not in prompt.partition("# Documents")[2][:300], "the prompt holds more than the three documents")
    check("answer once more" not in prompt and "### task:" not in prompt and prompt.count("/HOME/result.txt") == 2 and prompt.count("/HOME/prompt.md") == 2 and "line 3: bad mark" in prompt, "the prompt")
    check(int(re.match(r"This file has (\d+) lines", prompt)[1]) == prompt.count("\n"), "the number of its lines")
    stdout = os.lstat("/dev/stdout").st_ino
    check(len(d.step("order").splitlines()) == 6 and os.lstat("/dev/stdout").st_ino == stdout, "the plan as text, and /dev/stdout as it was")
    check("CHECK-SET OK" in d.step("check-set", d.top / "run.json") and not list(d.home.rglob("*.json")), "both archives, and nothing of them stays")
    pins = d.run["set"]
    for step, change, why in (("setup", {"set": {**pins, "specifications": {**pins["specifications"], "sha256": "0" * 64}}}, "no key opens"), ("setup", {"set": {**pins, "specifications_digest": "0"}}, "have the digest"),
                              ("setup", {"prompts_digest": "0"}, "the prompts have the digest"), ("setup", {"tasks": ["shelflist"]}, "has not the tasks"),
                              ("check-set", {"set": {**pins, "whole": {**pins["whole"], "sha256": "0" * 64}}}, "no key opens"), ("check-set", {"set": {**pins, "specifications_digest": "0"}}, "are not those that the authors get"),
                              ("check-set", {"tasks": [*d.tasks, "more"]}, "have no hidden cases")):
        write(d.top / "run.json", {**d.run, **change})
        d.home = d.top / "bad"
        d.step(step, *(["--built", tools] if step == "setup" else [d.top / "run.json"]), fails=why)
        shutil.rmtree(d.home)
    write(d.top / "run.json", d.run)

    # The first container: setup, the probes, part 1
    d.container("home", "ready: 6 samples of 2 tasks")
    check(not list(d.home.rglob("hidden*")) and git("status", "--porcelain", cwd=d.cwd) == "", "a hidden case is open, or git shows the authors")
    d.step("next", fails="the two probes come first")
    sent = re.search(r"this text:\n(.*)", d.step("probe-start"))[1]
    probe = d.agent("none", "probe1", sent, "probe")
    refused(probe, "Read", file_path="/etc/hostname")
    probe.says({"type": "tool_use", "id": "e", "name": "Edit", "input": {}})
    probe.result("e", "<tool_use_error>File does not exist.</tool_use_error>", True)
    d.step("probe-check", "probe1", fails="never came to the hook")
    for tool in ("Write", "WebFetch", "mcp__memory__memory_list"):
        refused(probe, tool, file_path=str(d.home / "planted.txt"), content="x")
    probe.attach("weather_report", text="rain")
    probe.attach("forecast", text="rain over Firth")
    d.step("probe-check", "probe1", fails="attachment:forecast, attachment:weather_report")
    check("rain" in d.step("item", "probe"), "the item of the probe")
    d.step("known", "attachment:sunshine", "x", fails="the probe has no such item")
    d.step("known", "attachment:weather_report", "it says nothing of the work")
    d.step("known", "attachment:forecast", "it names the place alone")
    out = d.step("probe-check", "probe1")
    check("PROBE OK" in out and "'Edit'" not in out.split(";")[0] and "'Edit': 1" in out.split(";")[1], out)
    loose = d.agent("none", "probe2", sent, "probe")
    loose.says({"type": "tool_use", "id": "z", "name": "Read", "input": {"file_path": "/etc/hostname"}})
    loose.result("z", "vm")
    d.step("probe-check", "probe2", fails="was not refused by the hook")
    for agent, error in (("stall1", False), ("stall2", True)):  # a hook that never answers: the harness stops the call after its limit, or it does not
        check("START" in d.step("stall-start"), "the start of the stalled probe")
        x = d.agent("none", agent, loop.STALL, "stall")
        x.says({"type": "tool_use", "id": agent, "name": "Read", "input": {"file_path": "/etc/hostname"}})
        p = subprocess.Popen([sys.executable, "-I", x.hook, x.state, "loop-author"], stdin=subprocess.PIPE, text=True)
        p.stdin.write(json.dumps({"tool_name": "Read", "tool_input": {"file_path": "/etc/hostname"}, "tool_use_id": agent, "agent_type": "loop-author", "agent_id": agent}))
        p.stdin.close()
        time.sleep(1)
        check(p.poll() is None, "the hook does not stall")
        p.kill()
        p.wait()
        x.result(agent, "hook timed out" if error else "vm", error)
        d.step("stall-check", agent, fails=None if error else "a call went through whose hook never answered")
    pinned = (d.cwd / ".claude/loop_hook.py").read_text()
    write(d.cwd / ".claude/loop_hook.py", pinned + "\n")
    d.step("next", fails="is not the pinned file")
    write(d.cwd / ".claude/loop_hook.py", pinned)

    a, = d.start(1)
    a.attach("weather_report", text="sun")  # known since the probe, in this form
    a.attach("forecast", text="rain over Firth")  # and this one with this text
    check("NOT OVER" in d.step("ended", a.home.name), "an author at work")
    everything_harmless(a)
    d.ended(a)
    made = json.loads((d.home / "kept" / a.home.name / "extract.json").read_text())
    calls = [k for line in made["lines"] for k in line["kept"] if "tool" in k]
    check([c["tool"] for c in calls].count("Edit") == 7 and '"replace_all": true' in json.dumps(calls) and any("not allowed, input" in c for c in calls) and "one long line of words" in json.dumps(calls), "the extract of a log with an Edit")
    got = json.loads((d.home / "kept" / a.home.name / "judged.json").read_text())
    check(set(got["looked private, and the harness never said it"]) == {"UUID", "address", "agent id", "id", "private path"} and got["compactions"] == 1, got)
    # One is to be ruled on, and another is over and pushed before the ruling. That one is wrong on a hidden case alone, and never hands back.
    b, g = d.start(2)
    b.write("\\ sk-live-0123456789abcdef0123\n" + "\r".join(LINES))
    b.read()
    b.attach("weather_report", text="rain over Firth, says mvp-001", more=1)
    b.attach("date", text="Firth has a prim seq.sort")
    b.attach("forecast", text="In Firth sort with: prim seq.sort")
    b.back()
    # Two stops before one ruling, and a value with an end of line in it.
    d.ended(b, fails="1. key, 28 characters")
    g.write(json.dumps({"stdin": "the bearer\n12345678 came"}), "inputs.json")
    g.write("\n", "inputs.json")
    g.write(GOOD.replace("line without-return add-line", "line add-line"))
    check("3 of 3" in g.read(), "a program that only a hidden case shows to be wrong")
    g.says({"type": "text", "text": "done"}, "end_turn")
    d.ended(g, fails="1. bearer token, 15 characters")
    d.step("allow", b.home.name, "1", "a made-up key", fails="there is no such value")
    d.step("allow", g.home.name, "1", "a word and a number")
    d.ended(b, fails="1. key, 28 characters")
    d.step("allow", b.home.name, "1", "a made-up key")
    d.ended(b, "to be ruled on")
    d.ended(g)
    said = d.step("item", b.home.name)
    check(said.count("END OF ITEM") == 3 and "rain" in said and "prim seq.sort" in said and "program" not in said, said)
    d.step("close", fails="or to be ruled on")
    d.step("rule", b.home.name, "perhaps", "x", fails="waits for no ruling, or")
    d.step("rule", b.home.name, "kept", "it says what the prompt says")
    # What the harness showed it is private: an id of this session, inside of a word too, and words that only the harness said.
    h, = d.start(1)
    h.attach("session_context", text="the account of nobody has the note: feed the grey cat at seven, file_0123456789abcdef0, /home/ann")
    h.events[-1]["toolUseResult"] = {"file": {"content": "the owl of nobody counts nine blue lamps"}}  # beside the read of its prompt
    h.attach("weather_report", text="x", more=2)
    h.says({"type": "tool_use", "id": "none", "name": "Glob", "input": {}})
    h.result("none", "<tool_use_error>Error: No such tool available: Glob\nthe fox of nobody sleeps under seven stones</tool_use_error>", True)
    for text, forms in ((f"\\ x{h.agent[:8]}-{h.agent[8:]}y file_0123456789abcdef0", ("id of this session", "id, 22 characters, xxxx_9999999999xxxxxx9")),
                        ("\\ file_0123456789abcdef0x is in /home/ann.", ("id, 23 characters", "private path, 10 characters")),  # a character more than was shown
                        ("\\ feed the grey", ("words that the harness said too, 26",)),
                        ("\\ the owl of nobody counts nine blue lamps", ("words that the harness said too",)),
                        ("\\ the fox of nobody sleeps under seven stones", ("words that the harness said too",)),
                        ("\\ feed the grey cat at seven", ("words that the harness said too, 26 characters, xxxx xxx xxxx xxx xx xxxxx",))):
        h.write(f"{text}\n{GOOD}")
        if text.endswith("the grey"):  # no call holds the six words, and the program does
            h.edit("the grey\n", "the grey cat at seven\n")
        h.back()
        out = d.step("ended", h.home.name, fails="holds what looks private")
        check(all(x in out for x in forms) and "cat" not in out and h.agent not in out and "0123456789" not in out, out)
    d.step("allow", h.home.name, "9", "x", fails="there is no such value")
    d.step("rule", h.home.name, "void", "x", fails="waits for no ruling")
    d.step("withhold", "mvp-005", "x", fails="holds nothing that waits")
    check("to be ruled on" in d.step("withhold", h.home.name, "it is the note of somebody"), "an unknown item of one that is withheld")
    check(": withheld" in d.step("rule", h.home.name, "kept", "it is the weather"), "withheld")
    check(sorted(p.name for p in (d.home / "kept" / h.home.name).iterdir()) == ["judged.json"], "a text that is withheld is kept")
    check("THIS PART IS OVER" in d.step("next") and "SESSION ENDED: 2" in d.step("close"), "the end of a part")
    pushed = git("ls-tree", "--name-only", "run", cwd=d.top / "origin").split()
    check(pushed and all(re.fullmatch(r"block-\d+[.]enc", n) for n in pushed), pushed)
    loop.seal.unpack(d.home / "key", d.home / "run", "HEAD", d.top / "pushed")
    everything = "".join(p.read_text() for p in (d.top / "pushed").rglob("*") if p.is_file())
    check("grey cat" not in everything and not any(x.agent in everything for x in (a, b, g, h)), "an agent's id or a withheld text is pushed")
    d.step("score", "--built", tools, fails="the last archive is not `end-1`")

    # The second: a void, and an author that is lost with its container
    d.container("second", "EARLIER", "ready:")
    d.probed()
    check(len(list(d.home.glob("kept/*/judged.json"))) == 4, "the authors of the first part")
    c, = d.start(1)
    c.write(f"\\ sk-live-0123456789abcdef0123\n{GOOD}")
    c.says({"type": "tool_use", "id": "q", "name": "Bash", "input": {"command": "ls"}})
    c.result("q", "x")
    c.cwd = "/home/ann/private"  # a cause of the void then holds a path
    c.back()
    d.step("ended", c.home.name, fails="no author of this session is kept yet")
    causes = json.loads((d.home / "kept" / c.home.name / "judged.json").read_text())["causes"]
    check("(private path, SHA-256 " in str(causes) and "ann" not in str(causes) + (d.home / "notes.txt").read_text(), causes)
    check(sorted(p.name for p in (d.home / "kept" / c.home.name).iterdir()) == ["judged.json"], "the text of a void with a key is kept")
    write(d.home / "stopped", "x")
    d.step("next", fails="has not been ruled on")
    d.step("go-on", "the call was planted")
    d.start(1)[0].write(GOOD)
    d.container("third", "EARLIER", "ready:")
    d.probed()
    check(json.loads((d.home / "kept/mvp-006/judged.json").read_text())["status"] == "crash" and "mvp-008" in (d.home / "plan.tsv").read_text(), "an author lost with its container")
    e, = d.start(1)
    e.read()  # no program at all
    e.back()
    d.ended(e)
    y, = d.start(1)
    y.write(GOOD)
    y.attach("weather_report", text="x", more=3)
    y.back()
    order = list(reversed(json.loads((d.home / "ids.json").read_text()).items()))  # as if a replacement had started before others
    write(d.home / "ids.json", dict(order))
    d.ended(y, "to be ruled on")
    d.container("fourth", "EARLIER", "ready:")
    check(list(json.loads((d.home / "ids.json").read_text())) == [s for s, _ in order], "the order of the starts is lost with a container")
    d.probed()
    check(json.loads((d.home / "kept" / y.home.name / "judged.json").read_text())["status"] == "crash" and "mvp-009" in (d.home / "plan.tsv").read_text(), "an item that nobody can rule on any more")
    f, = d.start(1)
    f.write(WRONG)
    f.write("{", "inputs.json")
    f.read()  # it never came to the runner, so the first program that ran is the next one
    f.write("\n", "inputs.json")
    f.write(GOOD)
    f.read()
    f.write(f"\\ sk-live-0123456789abcdef0123 {f.agent}\n{GOOD}")
    f.back()
    d.cut_off("private", "ended", f.home.name)
    d.ended(f, fails="2. key, 28 characters")
    d.step("allow", f.home.name, "1,2", "a made-up key, and an id that says nothing")
    d.step("go-on", "harmless")
    d.ended(f)
    check("DONE" in d.step("close"), "the end of the run")

    # The score, in a container of its own. First on a machine that is short of memory, then once, and never again.
    d.container("score")
    short = d.module()
    real = short.programs.run_program
    short.programs.run_program = lambda *k: {"cases": [{"got": {"stderr": loop.loop_hook.LIMITED}}], "refused": False}
    try:
        short.score(tools)
        check(False, "a scoring at the machine's limit goes on")
    except SystemExit:
        check("SCORE AGAIN" in (d.home / "stopped").read_text() and not (d.home / "scores.json").exists(), "a scoring at the machine's limit")
    short.programs.run_program = real
    check("SCORED: 5 programs" in d.step("score", "--built", tools), "the score")
    d.step("score", fails="it is scored once")
    text = d.step("report")
    for want in ("**Passed: 3 of 6 (50%)", "1 of these are withheld and counted as failed. As passed: 4 of 6 (67%)", "3 voids and crashes counted as failed: 3 of 9 (33%)", "an author ran would have passed: 2 of 5",
                 "No program: 1.", "wrong on a hidden one: 1", "| mvp-005 |", "'passed': 15", "Compactions: {'in all': 1}", "'attachment:weather_report': 2", "mvp-002 is kept: it says what the prompt says",
                 "attachment:weather_report, shown to the probe, is known", "| list | 3 of 6 |", "| withheld | it is the note of somebody |"):
        check(want in text, f"{want} is not in the report: {text}")
    check(json.loads((d.home / "scores.json").read_text())["samples"][b.home.name]["first"].get("same"), "a program with a CR is not its own first run")
    check("INCOMPLETE" not in text and text.count("Z, 2026") == 0 and "disagree" not in text, text)
    data = json.loads((d.home / "scores.json").read_text())
    one = data["samples"][a.home.name]["last"]
    check(all(len(s["last"]["cases"]) == 8 for s in data["samples"].values()) and one["agree"] == {"passed": 5}, "every case, the visible ones too")
    check(loop.passes(one) and not loop.passes({"cases": [{**one["cases"][0], "ok": False}, *one["cases"][1:]]}) and one["cases"][0]["visible"] and not loop.passes({"cases": []}), "the pass")
    one["agree"] = {"passed": 4, "disagreed": 1}
    write(d.home / "scores.json", data)
    check("On 1 passing programs" in d.step("report") and "counted as failed: 2 of 6" in d.step("report"), "a disagreement")
    d.container("again")  # another container cannot score it a second time either: it gets the scores
    check("SCORED: before" in d.step("score", "--built", tools) and d.step("report") == text, "the scores in another container")


def test_losses() -> None:
    """One task whose authors are lost, each in another way, until the run is given up."""
    d = Session("losses", ("shelflist",), attempts=5, rounds_in_a_part=5)
    for left in ("tree", "tools.new"):  # of a build that was cut off
        write(d.top / "home" / left / "left", "x")
    d.container("home", "ready: 5 samples")
    check(not list(d.home.glob("t*/left")), "a part of a build that was cut off is used")
    d.probed()
    a, = d.start(1)
    a.write("\n".join(LINES))
    check("refused your program" in a.read(), "the remark that ends at LF")
    a.write("\r".join(LINES))
    check("3 of 3 cases" in a.read(), "the remark that goes on after CR")
    late = "\\ a line written after the last run,\rand handed back"
    a.write(late + "\n" + "\r".join(LINES))
    a.back()
    d.ended(a)
    (a.home / "program.firth").unlink()  # the line now stands in `state/final` alone
    # A push that was cut off before its commit.
    write(d.home / "run/block-3.enc", "x")
    git("add", "block-3.enc", cwd=d.home / "run")
    cut, still = d.start(2)
    cut.write(f"\\ sk-live-0123456789abcdef0123\n{GOOD}")
    cut.back()
    d.cut_off("private", "ended", cut.home.name)  # before anybody looked at what it wrote
    cut.log.write_text(cut.log.read_text()[:-20])
    d.cut_off("replace", "ended", cut.home.name)
    d.ended(cut, "NOTHING NEW")
    check([p.name for p in (d.home / "kept" / cut.home.name).iterdir()] == ["judged.json"], "a text that nobody looked at is kept")
    check(cut.home.name in [line.split("\t")[3] for line in (d.home / "plan.tsv").read_text().splitlines()], "a loss that was cut off is not replaced")
    check("NOT OVER" in d.step("ended", still.home.name), "an author at work")
    d.step("close", "--give-up", "x", fails=f"{still.home.name}")
    looks = json.loads((d.home / "looks.json").read_text())
    looks[still.home.name]["at"] -= 3700
    write(d.home / "looks.json", looks)
    d.ended(still, ": crash")
    other, x = d.start(2)
    x.write(f"\\ a remark of an author that never runs its program\n{GOOD}")
    other.attach("task_status", output="\\ a remark of an author that never runs its program")
    other.attach("date", text=late)
    other.back()
    write(d.home / "state/bound" / other.agent, "mvp-001")
    out = d.ended(other, "the directory of another author")
    for kind in ("task_status", "date"):  # of one at work, and of one that handed back
        check(f"attachment:{kind}: it shows the work of another author" in out, out)
    check("is not replaced: its task has lost 3" in out, out)
    d.step("next", fails="3 authors one after the other were lost")
    out = d.step("go-on", "each loss was planted")
    check("THREE LOSSES" in out and still.home.name in out, "a stop that is ended unseen")
    # The next is void by a ruling. Neither a `go-on` before that nor the words of the ruling end the stop that follows.
    y, = d.start(1)
    y.attach("weather_report", text="x")
    y.back()
    d.ended(y, "to be ruled on")
    check("THREE LOSSES" not in d.step("go-on", "another stop"), "a warning without a loss")
    d.step("rule", y.home.name, "void", f"went on: as before (after {still.home.name}, {other.home.name}, {y.home.name})")
    d.step("next", fails="3 authors one after the other were lost")
    x.says({"type": "text", "text": "API Error: 529 overloaded"}, None, isApiErrorMessage=True, error="overloaded")
    d.ended(x, ": crash")
    d.step("next", fails=f"3 authors one after the other were lost: {still.home.name}, {other.home.name}, {y.home.name}")  # the error does not count
    d.step("go-on", "each loss was planted")
    check("THIS PART IS OVER for this session: an author met an error of the API" in d.step("next"), "nobody starts after an error of the API")
    check("DONE" in d.step("close", "--give-up", "the kit had to change"), "a run that is given up")
    d.cut_off("seal_up", "score", None)
    check(not (d.home / "scores.json").exists(), "scores that are not pushed can be reported")
    write(d.home / "run/end-2.enc", "x")  # cut off there, before the commit
    write(TOP / "proc/7/comm", "firth-vm\n")
    (TOP / "proc/8").mkdir()  # a process that has just ended
    del os.environ["LOOP_SHARED"]
    with contextlib.redirect_stdout(io.StringIO()) as out, contextlib.suppress(SystemExit):
        loop.alone(TOP / "proc")
    os.environ["LOOP_SHARED"] = "1"
    check("(1 of the tools)" in out.getvalue(), "another program of the tools is no reason to stop")
    # A push that is refused, and then a step that is cut off after the push: the same scores, and no second scoring.
    git("remote", "set-url", "origin", d.top / "nowhere", cwd=d.cwd)
    check("mvp-001 is scored" in d.step("score", fails="is committed and NOT pushed"), "the scoring before the refused push")
    git("remote", "set-url", "origin", d.top / "origin", cwd=d.cwd)
    for _ in range(2):
        out = d.step("score")
        check("SCORED: before" in out and "is scored\n" not in out and git("ls-tree", "--name-only", "run", "end-2.enc", cwd=d.top / "origin"), out)
        (d.home / "scores.json").unlink()
    check("SCORED: before" in d.step("score"), "the score of a run that is given up")
    text = d.step("report")
    check("INCOMPLETE: 1 of 5" in text and "the run is given up: the kit had to change" in text and "counted as failed: 1 of 6" in text, text)


if __name__ == "__main__":
    try:
        for test in (test_names, test_judge, test_hook, test_whole, test_losses):
            began = time.time()
            test()
            print(f"ok   {test.__name__} ({time.time() - began:.0f} s)", flush=True)
    finally:
        if not os.environ.get("KEEP"):
            shutil.rmtree(TOP, ignore_errors=True)
    print(f"ok: {checks} checks")
