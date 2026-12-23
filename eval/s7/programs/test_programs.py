#!/usr/bin/env python3
"""Checks of the runner, audit and analysis of whole programs. Every check has a
planted program, log or result that it must refuse, and the expected values are
written by hand.

    test_programs.py [--from CHECKOUT]

CHECKOUT (default: this one) has `firth` and a release `firth-vm` built. They are
copied out of it, since the sandbox does not show a repository. Needs root.
"""
from __future__ import annotations

import argparse
import contextlib
import io
import json
import re
import shutil
import subprocess
import sys
import tempfile
from fractions import Fraction
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import programs  # noqa: E402
import analyse  # noqa: E402
import harness  # noqa: E402
from audit_subagent import audit, repair_mismatch  # noqa: E402
import audit_subagent  # noqa: E402

ROOT = HERE.parents[2]
failures: list[str] = []


def check(ok: bool, what: str, seen=None) -> None:
    print(("ok   " if ok else "FAIL ") + what + ("" if ok or seen is None else f": {str(seen)[:600]}"), flush=True)
    if not ok:
        failures.append(what)


def refuses(what: str, call, *errors) -> None:
    try:
        got = call()
    except errors or (SystemExit,) as e:
        check(True, f"{what} ({str(e).splitlines()[0][:90]})")
    else:
        check(False, what, got)


def case(stdin="", args=(), files=(), **want) -> dict:
    world = {"stdin": stdin, "args": list(args), "files": list(files)}
    return {"name": "c", "world": world,
            "want": {"stdout": "", "stderr": "", "status": 0, "files": list(files), **want}}


def one(source: str, lang: str, c: dict, chain) -> dict:
    return programs.run_program(source, lang, [c], chain)["cases"][0]


# Programs the scorer meets

def examples(chain, tmp: Path) -> None:
    for path in [*sorted((ROOT / "examples/io").glob("*.cases.json")), ROOT / "examples/tools/calc/calc.cases.json"]:
        source = (path.parent / json.loads(path.read_text())["source"]).read_text()
        if 'import "' in source.replace('import "std:', ""):
            source = inlined(path.parent, source)
        # One case of `echo` has an argument with a zero byte, which no command line can hold.
        given = json.loads(path.read_text())["cases"]
        possible = [c for c in given if not any(b"\0" in programs.octets(a) for a in c["world"].get("args", []))]
        if len(possible) < len(given):
            refuses(f"{path.name}: an argument with a zero byte is refused", lambda: programs.load_cases(path))
        (tmp / "possible.json").write_text(json.dumps({"cases": possible}))
        got = programs.run_program(source, "firth", programs.load_cases(tmp / "possible.json"), chain)
        bad = [c for c in got["cases"] if not c["ok"]]
        check(got["passed"] and bool(got["cases"]), f"{path.relative_to(ROOT)}: {len(got['cases'])} of {len(given)} cases run and pass",
              bad[:2] or got["said"])
    planted = programs.load_cases(ROOT / "examples/tools/calc/planted.cases.json")
    source = inlined(ROOT / "examples/tools/calc", (ROOT / "examples/tools/calc/calc.firth").read_text())
    check(programs.run_program(source, "firth", planted, chain)["cases"][0]["cause"] == "wrong output",
          "calc's planted wrong expected value fails")


def inlined(where: Path, source: str) -> str:
    """The program as one file: an author writes one, and calc has a library of its own."""
    lines, seen = [], set()

    def add(text: str) -> None:
        for l in text.splitlines():
            if l.startswith('import "'):
                name = l.split('"')[1]
                if name not in seen:
                    seen.add(name)
                    if name.startswith("std:"):
                        lines.insert(0, l)
                    else:
                        text = (where / name).read_text()
                        # `calc.firth` has a word `number` of its own.
                        add(re.sub(r"(?<![\w.-])(?<!: )number(?![\w.-])", "token.number", text) if name == "tokens.firth"
                            else text)
            else:
                lines.append(l)
    add(source)
    text = "\n".join(lines) + "\n"
    return re.sub(r"^export\b[^;]*;", "", text, flags=re.M)


PY = {  # planted program, the case, the cause it must get
    "right": ("import sys\nsys.stdout.write(sys.stdin.read())\nopen('o', 'w').write(sys.argv[1])\n",
              case("x\r\ny", ["é"], stdout="x\r\ny", files=[{"name": "o", "contents": "é"}]), None),
    "one byte of standard output wrong": ("print('b')\n", case(stdout="a\n"), "wrong output"),
    "one byte of standard error wrong": ("import sys\nprint('b', file=sys.stderr)\n", case(stderr="a\n"),
                                         "wrong message or status"),
    "the wrong status": ("import sys\nprint('a')\nsys.exit(2)\n", case(stdout="a\n", status=1), "wrong message or status"),
    "an extra file": ("open('extra', 'w')\n", case(), "wrong output"),
    "an extra directory": ("import os\nos.mkdir('d')\n", case(), "wrong output"),
    "a file changed": ("open('f', 'w').write('y')\n", case(files=[{"name": "f", "contents": "x"}]), "wrong output"),
    "a file removed": ("import os\nos.remove('f')\n", case(files=[{"name": "f", "contents": "x"}]), "wrong output"),
    "a link in place of a file": ("import os\nos.remove('f')\nos.symlink('/etc/hostname', 'f')\n",
                                  case(files=[{"name": "f", "contents": "x"}]), "wrong output"),
    "a traceback": ("int('x')\n", case(status=1), "trap or traceback"),
    "an endless loop": ("while True: pass\n", case(), "time"),
    "an endless printer": ("while True: print('x' * 65536)\n", case(), "output limit"),
    "an endless file writer": ("f = open('f', 'w')\nwhile True: f.write('x' * 65536)\n", case(), "output limit"),
    "growth without end": ("a = []\nwhile True: a.append('x' * 10**6 + str(len(a)))\n", case(), "memory"),
    "the repository read": (f"print(open({str(ROOT / 'AGENTS.md')!r}).read())\n", case(status=1), "trap or traceback"),
    "an unreadable file read as empty": (
        "try: open('f').read()\nexcept PermissionError: print('no')\n",
        case(files=[{"name": "f", "unreadable": True}], stdout="no\n"), None),
    "a file that cannot be written, written": (
        "try: open('f', 'w')\nexcept PermissionError: print('no')\n",
        case(files=[{"name": "f", "contents": "x", "writable": False}], stdout="no\n"), None),
}
GROW = ("  (forall ρ; ρ w:World^linear t:Text -- ρ w:World^linear)\n")
FIRTH = {
    "a word that is not defined": (": main (w:World^linear -- w:World^linear)\n  nothing;\n", case(), "refused"),
    "no program `main`": (": other (w:World^linear -- w:World^linear);\n", case(), "refused"),
    "an import that is not of the library": (
        'import "/etc/passwd";\n: main (w:World^linear -- w:World^linear);\n', case(), "refused"),
    "a division by zero": (": main (w:World^linear -- w:World^linear)\n  1 0 prim div drop;\n", case(), "trap or traceback"),
    "an endless loop": (": main (w:World^linear -- w:World^linear)\n  main;\n", case(), "time"),
    "an endless printer": (": main (w:World^linear -- w:World^linear)\n  \"" + "x" * 4000 + "\" prim io.write-out main;\n",
                           case(), "output limit"),
    "growth without end": (": main (w:World^linear -- w:World^linear)\n  \"x\" grow;\n: grow\n" + GROW
                           + "  dup prim text.concat grow;\n", case(), "memory"),
    "a growing file": (": main (w:World^linear -- w:World^linear)\n  \"x\" grow;\n: grow\n" + GROW
                       + "  locals { t }\n  { \"f\" t prim io.write-file drop t t prim text.concat grow };\n",
                       case(), "output limit"),
    "one byte of standard output wrong": (programs.KNOWN_GOOD["firth"], case(stdout="ok"), "wrong output"),
}


def planted_programs(chain) -> None:
    for lang, table in (("python", PY), ("firth", FIRTH)):
        for what, (source, c, cause) in table.items():
            programs.SECONDS = 3 if cause == "time" else 60
            got = one(source, lang, c, chain)
            check((got["cause"], got["ok"]) == (cause, cause is None), f"{lang}, {what}: {cause or 'passes'}", got)
    programs.SECONDS = 60
    # The same usage error from a program that reads all its input and from one that reads none.
    c = case("x" * 200_000, stderr="usage\n", status=2)
    for read in ("", "sys.stdin.read()\n"):
        got = one(f"import sys\n{read}print('usage', file=sys.stderr)\nsys.exit(2)\n", "python", c, chain)
        check(got["ok"], f"a usage error {'after' if read else 'before'} reading the input passes", got)
    # What the Python prompt says of its environment.
    got = one("import sys, locale\nprint(sys.version_info[:2], sys.stdin.encoding, sys.stdin.errors, sys.stdout.errors,"
              " sys.stderr.errors, open('/dev/null').errors, open('/dev/null').encoding.lower())\n", "python",
              case(stdout="(3, 13) utf-8 surrogateescape surrogateescape backslashreplace strict utf-8\n"), chain)
    check(got["ok"] or sys.version_info[:2] != (3, 13), "the Python prompt describes the sandbox", got)
    none = programs.run_program(None, "firth", [case()], chain)
    check(not none["passed"] and none["cases"][0]["cause"] == "no answer", "no program is a failed answer")


def broken_tools(chain) -> None:
    """A tool failure stops scoring when a known good program fails too, and counts
    against the program when that one runs."""
    real = chain.vm
    good = programs.KNOWN_GOOD["firth"]
    chain.vm = real.with_name("none")
    refuses("scoring stops when no program runs", lambda: programs.run_program(good, "firth", [case()], chain),
            harness.ToolchainError)
    # A run that fails the first time alone.
    calls, run_case = [], programs.run_case

    def first_breaks(*a, **k):
        calls.append(1)
        if len(calls) == 1:
            raise programs.Broken("firth run ended with 69: planted")
        return run_case(*a, **k)
    programs.run_case, chain.vm = first_breaks, real
    got = programs.run_program(good, "firth", [case(stdout="ok\n")], chain)
    programs.run_case = run_case
    check(got["cases"][0]["cause"] == "toolchain" and len(calls) == 2,
          "a tool failure counts against the program when a known good one runs", got)


# Cases, prompt and feedback

def texts(chain, tmp: Path) -> None:
    def cases_of(c: dict):
        (tmp / "x.json").write_text(json.dumps({"cases": [c]}))
        return programs.load_cases(tmp / "x.json")
    for what, c in (("that expects a fault", {"name": "n", "world": {}, "expect_trap": "x"}),
                    ("with a stack", {"name": "n", "stack": [1], "world": {}, "expect_world": {}}),
                    ("with a file named as the program", {"name": "n", "world": {"files": [
                        {"name": "main.py", "contents": ""}]}, "expect_world": {}})):
        refuses(f"a case {what} is refused", lambda: cases_of(c))
    task = tmp / "copy-line"
    task.mkdir()
    (task / "SPEC.md").write_text("Write the input.\n")
    cases = [{"name": "plain", "world": {"stdin": "a\n"}, "expect_world": {"stdout": "a\n"}},
             {"name": "bytes", "world": {"stdin": {"bytes": [255, 13, 10]}, "args": ["-x", "a b"]},
              "expect_world": {"stdout": {"bytes": [255, 13, 10]}}}]
    (task / "visible.cases.json").write_text(json.dumps({"schema": "firth.cases.v1", "source": "main.firth", "cases": cases}))
    p = {lang: programs.prompt(task, lang) for lang in programs.PROGRAM}
    for lang, text in p.items():
        check(text.startswith(f"This file has {len(text.splitlines())} lines."), f"the {lang} prompt states its length")
        check(all(s in text for s in ("Write the input.", '"\\xff\\r\\n"', 'Arguments: "-x" "a b"', "### task: copy-line",
                                      "60 seconds, 1 GiB", "one such round")), f"the {lang} prompt has the task and the limits")
    shared = p["python"].split("# Specification\n")[1]
    check(shared.strip() in p["firth"], "both prompts show the same task")
    check(all(f'<document path="{d}">' in p["firth"] for d in (*harness.MVP_DOCS, "std:decimal.firth"))
          and "<document" not in p["python"] and "irth" not in p["python"],
          "the Firth prompt has the documents and the library, and the Python prompt does not name Firth")
    check(p["firth"].index("# Specification") < p["firth"].index("<document"), "the Firth prompt puts the task first")

    visible = task / "visible.cases.json"
    upper = "import sys\nsys.stdout.write(sys.stdin.read().upper())\n"
    got = programs.result(upper, "python", "copy-line", visible, None, 2)
    text = programs.repair({"copy-line": upper}, got, "python")
    check("## Case: plain: wrong" in text and "```\nA\n```" in text and "```\na\n```" in text
          and "## Case: bytes: right" in text, "the feedback shows what came and what was wanted", text)
    cat = "import sys\nsys.stdout.write(sys.stdin.read())\n"
    check(programs.repair({"copy-line": cat}, programs.result(cat, "python", "copy-line", visible, None, 2), "python") == "",
          "there is no feedback when every visible case passes")
    long = "print('\\n'.join(str(n) for n in range(100000)))\n"
    text = programs.repair({"copy-line": long}, programs.result(long, "python", "copy-line", visible, None, 2), "python")
    check(len(text) < 20_100 and "[cut here: the whole text has" in text, "long feedback is cut and says so", text[-200:])
    bad = ": main (w:World^linear -- w:World^linear)\n  nothing;\n"
    refused = programs.result(bad, "firth", "copy-line", visible, chain, 2)
    text = programs.repair({"copy-line": bad}, refused, "firth")
    check("$ firth check main.firth\nmain.firth:2:" in text and "code: firth." in text and "## Case" not in text,
          "a refused program gets the checker's text and no cases", text)
    check("No program was found" in programs.repair({}, programs.result(None, "firth", "copy-line", visible, chain, 2), "firth"),
          "an answer without a program gets the format again")

    # The audit rebuilds the feedback from the kept results.
    kept = tmp / "kept"
    kept.mkdir()
    (kept / "solutions-1.json").write_text(json.dumps({"copy-line": bad}))
    (kept / "results-1.json").write_text(json.dumps(refused))
    audit_subagent.repair = programs.repair
    (kept / "repair-1.md").write_text(text := programs.repair({"copy-line": bad}, refused, "firth"))
    check(repair_mismatch(kept, "firth") == [], "the audit accepts the feedback as it was built")
    (kept / "repair-1.md").write_text(text + "A hint.\n")
    check(len(repair_mismatch(kept, "firth")) == 1, "the audit flags feedback with a planted hint")

    # `firth test`: agreement, a wrong result, unread input alone, and a large input.
    ok = programs.KNOWN_GOOD["firth"]
    (tmp / "agree.json").write_text(json.dumps({"cases": [
        {"name": "right", "world": {}, "expect_world": {"stdout": "ok\n"}},
        {"name": "planted wrong", "world": {}, "expect_world": {"stdout": "no\n"}},
        {"name": "input not read", "world": {"stdin": "x"}, "expect_world": {"stdout": "ok\n", "stdin_rest": ""}},
        {"name": "large", "world": {"stdin": "x" * 9000}, "expect_world": {"stdout": "ok\n"}}]}))
    got = programs.agree(ok, tmp / "agree.json", chain)
    check([a["verdict"] for a in got] == ["passed", "failed", "passed", "too large"] and got[0]["cost"] > 0,
          "`firth test` is read for agreement and cost", got)


# Logs

def said(kind: str, content, **more) -> dict:
    return {"type": kind, "timestamp": "t", "message": {"role": kind, "content": content}, **more}


def use(name: str, i: str, **inp) -> dict:
    return said("assistant", [{"type": "tool_use", "id": i, "name": name, "input": inp}])


def logs(tmp: Path) -> None:
    prompt = tmp / "prompt.md"
    prompt.write_text("a\nb\nc\n")
    start = said("user", programs.OURS[0] + " Read the prompt.")
    read = [use("Read", "r1", file_path=str(prompt), limit=2),
            said("user", [{"type": "tool_result", "tool_use_id": "r1", "content": "     1\ta\n     2\tb\n"}])]
    text = lambda t, **k: said("assistant", [{"type": "text", "text": t}], **k)
    hand, again = use("SubagentHandback", "h", message="done"), said("user", programs.OURS[1] + "1 is in repair-1.md.")
    api = text("API Error: 529 overloaded", isApiErrorMessage=True, error="overloaded")
    full = text("API Error: the response exceeded the 32000 output token maximum", isApiErrorMessage=True,
                error="max_output_tokens")
    ids = {"r8-001": "aaaa1111", "r8-002": "bbbb2222"}
    look = lambda *evs: programs.read_log([json.dumps(e) for e in evs], str(prompt), "r8-001", ids)
    for what, evs, want in (
            ("that hands back", [start, *read, hand], "handed back"),
            ("that ends in an API error", [start, *read, api], "crash"),
            ("that ends without an answer", [start, *read, text("I stop here.")], "stopped"),
            ("that runs out of output", [start, *read, full], "stopped"),
            ("that goes on after an API error and stops", [start, api, text("I stop here.")], "stopped"),
            ("that hands back only the first round", [start, hand, again, text("I stop here.")], "stopped"),
            ("that ends in an API error in the second round", [start, hand, again, api], "crash")):
        got = look(*evs)["ending"]
        check(got == want, f"a log {what} is {want!r}", got)
    clean = look(start, *read, hand)
    check(clean["prompt_lines"] == [2, 3] and not clean["other_agents"] and not clean["injected"],
          "a clean log shows two of three lines read and nothing injected", clean)
    turn = [said("assistant", [{"type": "text", "text": "x"}]) for _ in range(3)]
    for ev, (i, used) in zip(turn, (("m1", 70), ("m1", 70), ("m2", 5))):
        ev["message"].update(id=i, usage={"output_tokens": used})
    check(look(start, *turn, hand)["output_tokens"] == 75, "a turn logged in two lines counts its tokens once")
    notice = {"type": "attachment", "attachment": {"type": "task_status", "taskId": "bbbb2222"}}
    got = look(start, *read, notice, hand)
    check(got["other_agents"] == ["r8-002"] and got["injected"] == {"task_status": 1},
          "a planted notice with another author's id is listed", got)

    # The answer file written more than once.
    ans = tmp / "a" / "answer-1.md"
    ans.parent.mkdir()
    block = "### task: t\n```python\n{}\n```\n".format
    writes = [use("Write", "w1", file_path=str(ans), content=block("one")),
              use("Write", "w2", file_path=str(ans), content=block("two"))]
    failed = said("user", [{"type": "tool_result", "tool_use_id": "w2", "is_error": True, "content": "no"}])

    def flagged(kept: str, evs: list, **k):
        ans.write_text(block(kept))
        (ans.parent / "solutions-1.json").write_text(json.dumps(harness.extract(block(kept))))
        return audit(evs, prompt, ans.parent, ans.parent, 1, "python", **k)
    log, bad = flagged("two", writes, last_write=True)
    check(not bad and log["answer_writes"] == {"answer-1.md": 2}, "two writes with the last kept pass and are counted", bad)
    check(len(flagged("one", writes, last_write=True)[1]) == 1, "two writes with the first kept are flagged")
    check(not flagged("one", [*writes, failed], last_write=True)[1], "a failed write after a good one is not flagged")
    check(len(flagged("two", writes)[1]) == 1, "without the option the first write is still flagged")


# The analysis

def scores(*pairs) -> dict:
    return {f"t{i}": {"firth": f, "python": p} for i, (f, p) in enumerate(pairs)}


def one_sided(s) -> float:
    """Planted: the same test without the absolute value."""
    flipped = {t: {"firth": b["python"], "python": b["firth"]} for t, b in s.items()}
    p = analyse.perm_p(s)
    return p / 2 if analyse.rate(s, "firth") >= analyse.rate(s, "python") else 1 - analyse.perm_p(flipped) / 2


def unstratified(s) -> float:
    """Planted: every sample in one task."""
    return analyse.perm_p({"all": {lang: [x for b in s.values() for x in b[lang]] for lang in ("firth", "python")}})


def p_right(perm) -> bool:
    # One task, 3 of 3 against 0 of 3: 2 of the 20 splits are as far apart. Two such
    # tasks: 2 of 400. A task that both pass changes nothing.
    # 3 of 3 against 0 of 3, and 0 of 1 against 1 of 1: the gaps 1 and -1 sum to 0, so p is 1.
    far, level = ([1, 1, 1], [0, 0, 0]), ([1, 1, 1], [1, 1, 1])
    return all(abs(perm(s) - want) < 1e-12 for s, want in (
        (scores(far), 2 / 20), (scores(far, far), 2 / 400), (scores(far, level), 2 / 20),
        (scores(([0, 0, 0], [1, 1, 1])), 2 / 20), (scores(far, ([0], [1])), 1.0)))


def analysis(tmp: Path) -> None:
    check(p_right(analyse.perm_p), "the permutation p agrees with counts by hand")
    check(not p_right(one_sided), "a planted one-sided p is caught")
    check(not p_right(unstratified), "a planted p that ignores tasks is caught")
    boot = analyse.boot_interval
    check(boot(scores(([1], [0]), ([0], [0]))) == (0.0, 1.0) and boot(scores(([1], [0]), ([1], [0]))) == (1.0, 1.0),
          "the bootstrap resamples tasks")
    none, all3 = [0, 0, 0], [1, 1, 1]
    # 20 tasks, 3 samples: rates by hand.
    table = (
        ("Firth materially higher", 0.8, 0.4, [(all3, all3)] * 8 + [(all3, none)] * 8 + [(none, none)] * 4),
        ("Python materially higher", 0.4, 0.8, [(all3, all3)] * 8 + [(none, all3)] * 8 + [(none, none)] * 4),
        ("no material difference shown", 0.9, 0.8, [(all3, all3)] * 16 + [(all3, none)] * 2 + [(none, none)] * 2),
        ("floor", 0.05, 0.0, [(all3, none)] + [(none, none)] * 19),
        ("Firth materially higher", 1.0, 0.75, [(all3, all3)] * 15 + [(all3, none)] * 5))
    for rule, firth, python, pairs in table:
        v = analyse.verdict(scores(*pairs), False)
        check(v["rule"] == rule and (float(v["firth"]), float(v["python"])) == (firth, python),
              f"{firth} against {python} is {rule!r}", v)
    check(analyse.answer(v, False).startswith("Higher on this set, but"), "a ceiling keeps S7 open")
    check(analyse.verdict(scores(*table[0][3]), True)["rule"] == "incomplete", "an incomplete comparison has no winner")
    level = analyse.verdict(scores(*[(all3, all3)] * 20), False)
    said_ = analyse.answer(level, True)
    check(all(t in said_ for t in ("Not shown.", "At the ceiling: Firth and Python", "not shown to have headroom",
                                   "could not have shown Firth")), "a pool that was missed and a high Python rate are said", said_)

    # Kept files of two tasks, two samples each, whose table is worked out here:
    # t1 both languages pass, but r8-003 (Python) only on its second answer;
    # t2 Python prints wrong output with the wanted status in one marked case (silent),
    # Firth is refused once and wrong in its error text alone once.
    kept, plan = tmp / "run", ["sample\ttask\tlang\tmodel\tstatus\tcause"]
    good = {"name": "a", "ok": True, "cause": None, "differs": []}
    silent = {"name": "b [int64]", "ok": False, "cause": "wrong output", "differs": ["stdout"]}
    message = {"name": "a", "ok": False, "cause": "wrong message or status", "differs": ["stderr"]}
    refused = {"name": "a", "ok": False, "cause": "refused", "differs": []}
    rows = [("t1", "firth", [[good]]), ("t1", "firth", [[good]]), ("t1", "python", [[silent], [good]]),
            ("t1", "python", [[good]]), ("t2", "firth", [[refused]]), ("t2", "firth", [[message]]),
            ("t2", "python", [[good, silent]]), ("t2", "python", [[good]])]
    for i, (task, lang, answers) in enumerate(rows, 1):
        here = kept / f"r8-{i:03}"
        here.mkdir(parents=True)
        plan.append(f"{here.name}\t{task}\t{lang}\tm\tkept\t")
        for n, cases in enumerate(answers, 1):
            (here / f"hidden-{n}.json").write_text(json.dumps({"task": task, "lang": lang, "cases": cases}))
            (here / f"solutions-{n}.json").write_text(json.dumps({task: "x" * 10}))
        (here / "log.json").write_text(json.dumps({"output_tokens": 100, "prompt_lines": [9, 10] if i == 1 else [10, 10]}))
        (here / "transcript.json").write_text(json.dumps({"started": "2026-01-01T00:00:00Z", "tool_calls": [
            {"path": "answer-1.md", "at": "2026-01-01T00:04:00Z"}]}))
    (kept / "r8-005/results-1.json").write_text(json.dumps({"refused": True, "said":
        "  code: firth.type.stack-mismatch\n  code: firth.linearity.x\n  code: firth.type.other\n  code: firth.name.y\n"}))
    plan += ["r8-009\tt1\tfirth\tm\tvoid\taudit", "r8-010\tt1\tfirth\tm\tcrash\tapi"]
    (kept / "r8-009").mkdir()
    (kept / "r8-009/log.json").write_text(json.dumps({"output_tokens": 7, "prompt_lines": [1, 10]}))
    (tmp / "plan.tsv").write_text("\n".join(plan) + "\n")
    run = lambda n=2: analyse.report(programs.read_plan(tmp / "plan.tsv"), kept, n, False, {"t2"})
    text = run()
    for what in ("| firth | 2 of 4 | 2 of 4 | 2 of 4 |", "| python | 2 of 4 | 3 of 4 | 4 of 5 |",
                 "Within two rounds: Firth 0.500, Python 0.750, difference -0.250",
                 "First answer: Firth 0.500, Python 0.500, difference +0.000",
                 "without the tasks ruled out: Firth 1.000, Python 1.000", "error text not compared: Firth 0.750, Python 0.750",
                 "without the marked cases: Firth 0.500, Python 1.000", "| t1 | 2 of 2 | 2 of 2 | 1 of 2 | 2 of 2 |",
                 "The voids and crashes of the two languages differ by 2 or more.", "- voids and crashes: api 1, audit 1",
                 "loud 1, only the error text 1; failed cases:", "failed samples by worst case: silent 1; failed cases: silent 1",
                 "median and range: 4 (4 to 4)", "3 of 4 with a log", "Output tokens: 807, from the logs of 9 of 10 samples", "| stack effects | 1 | firth.type.stack-mismatch 1 |",
                 "| checked types | 1 |", "| linear ownership | 1 |", "| other refusal | 1 |", "Refused answers: first 1, second 0"):
        check(what in text, f"the report has {what!r}", text if failures == [] else "")
    refuses("a cell with too few samples is refused", lambda: run(3))
    refuses("an unknown mark is refused", lambda: analyse.marks("x [int46]"))
    check(analyse.closed_tasks([{"task": "t", "lang": "firth", "status": "void"}] * 3, 3) == {"t"},
          "a third void closes the cell")
    (kept / "r8-001/hidden-1.json").write_text(json.dumps({"task": "t2", "lang": "firth", "cases": [good]}))
    refuses("a sample scored as another task is refused", run)
    (tmp / "plan.tsv").write_text(plan[0] + "\nr8-001\tt1\tfirth\tm\tplanned\t\n")
    refuses("a sample that is not ruled on is refused", run)


def scoring(chain, tmp: Path) -> None:
    """`score` over kept samples, and `agree` on the one that passes."""
    task = tmp / "tasks/say-ok"
    task.mkdir(parents=True)
    (task / "hidden.cases.json").write_text(json.dumps({"cases": [{"name": "a", "world": {}, "expect_world": {"stdout": "ok\n"}}]}))
    good, wrong = programs.KNOWN_GOOD["firth"], programs.KNOWN_GOOD["firth"].replace("ok", "no")
    plan = ["sample\ttask\tlang\tmodel\tstatus\tcause"]
    for i, (lang, status, answers) in enumerate((("firth", "kept", [wrong, good]), ("python", "kept", [None]),
                                                 ("python", "void", ["print('ok')"])), 1):
        here = tmp / f"samples/r8-{i:03}"
        here.mkdir(parents=True)
        plan.append(f"{here.name}\tsay-ok\t{lang}\tm\t{status}\t")
        for n, a in enumerate(answers, 1):
            (here / f"solutions-{n}.json").write_text(json.dumps({"say-ok": a} if a else {}))
    (tmp / "p.tsv").write_text("\n".join(plan) + "\n")
    with contextlib.redirect_stdout(io.StringIO()):
        programs.score(tmp / "p.tsv", tmp / "samples", tmp / "tasks", chain, 1)
    programs.agree_all(tmp / "p.tsv", tmp / "samples", tmp / "tasks", chain)
    read = lambda s: json.loads((tmp / "samples" / s).read_text())
    check([read(f"r8-001/hidden-{n}.json")["passed"] for n in (1, 2)] == [False, True], "each answer is scored on its own")
    check(read("r8-002/hidden-1.json")["cases"][0]["cause"] == "no answer", "a sample without a program fails")
    check(not (tmp / "samples/r8-003/hidden-1.json").exists(), "a void sample is not scored")
    check(read("r8-001/agree.json")[0]["verdict"] == "passed", "the passing answer goes through `firth test`")


def round_trip(chain, tmp: Path) -> None:
    """The commands in the order a driver uses them, for one author whose first answer
    is wrong, up to the audit."""
    task, kept = tmp / "echo-ok", tmp / "r8-001"
    task.mkdir()
    kept.mkdir()
    (task / "SPEC.md").write_text("Write ok and a newline.\n")
    (task / "visible.cases.json").write_text(json.dumps({"cases": [
        {"name": "a", "world": {}, "expect_world": {"stdout": "ok\n"}}]}))

    def cli(script: str, *args, status=0) -> str:
        p = subprocess.run([sys.executable, str(HERE / script), *map(str, args)], capture_output=True, text=True)
        if p.returncode != status:
            check(False, f"{script} {args[0]} ends with {status}", p.stderr)
        return p.stdout if status == 0 else p.stderr
    tool = ("--toolchain", chain.root)
    prompt = tmp / "prompt-firth.md"
    prompt.write_text(cli("programs.py", *tool, "prompt", task, "--lang", "firth"))
    events, good = [said("user", programs.OURS[0]), use("Read", "r", file_path=str(prompt))], programs.KNOWN_GOOD["firth"]
    for n, source in ((1, good.replace("ok", "no")), (2, good)):
        text = f"### task: echo-ok\n```firth\n{source}```\n"
        (kept / f"answer-{n}.md").write_text(text)
        events += [use("Write", f"w{n}", file_path=str(kept / f"answer-{n}.md"), content=text),
                   use("SubagentHandback", f"h{n}", message="done")]
        after = ("--after", kept / "solutions-1.json") if n == 2 else ()
        (kept / f"solutions-{n}.json").write_text(cli("programs.py", "take", kept / f"answer-{n}.md", *after))
        (kept / f"results-{n}.json").write_text(cli(
            "programs.py", *tool, "run", kept / f"solutions-{n}.json", "--task", task, "--lang", "firth"))
        feedback = cli("programs.py", "repair", kept / f"solutions-{n}.json", kept / f"results-{n}.json", "--lang", "firth")
        check(bool(feedback) == (n == 1), f"answer {n} gets {'feedback' if n == 1 else 'none'}", feedback)
        if feedback:
            (kept / "repair-1.md").write_text(feedback)
            events += [said("user", programs.OURS[1] + "1"), use("Read", "f", file_path=str(kept / "repair-1.md"))]
    log = tmp / "log.jsonl"
    log.write_text("".join(json.dumps(e) + "\n" for e in events))
    (tmp / "ids").write_text("r8-001 aaaa1111\nr8-002 bbbb2222\n")
    seen = json.loads(cli("programs.py", "log", log, "--prompt", prompt, "--sample", "r8-001", "--ids", tmp / "ids"))
    check(seen["ending"] == "handed back", "the log command reads the author's log", seen)
    options = (log, "--prompt", prompt, "--dir", kept, "--rounds", "1", "--lang", "firth")
    transcript = json.loads(cli("audit.py", *options))
    check(transcript["flagged"] == [] and transcript["answer_writes"] == {"answer-1.md": 1, "answer-2.md": 1},
          "the audit passes the whole exchange", transcript["flagged"])
    check("takes only" in cli("audit.py", *options, "--check-cmd=x", status=1), "the audit takes no option that allows more")
    log.write_text(log.read_text() + json.dumps(use("Read", "x", file_path=str(ROOT / "AGENTS.md"))) + "\n")
    check("AGENTS.md" in cli("audit.py", *options, status=1), "a planted read of another file is flagged")


def main() -> int:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    cli.add_argument("--from", dest="checkout", type=Path, default=ROOT)
    a = cli.parse_args()
    with tempfile.TemporaryDirectory(dir="/var/tmp", prefix="s7chain-") as c, tempfile.TemporaryDirectory() as t:
        copy, tmp = Path(c), Path(t)
        copy.chmod(0o755)
        for f in (".lake/build/bin/firth", "src/runtime/vm/target/release/firth-vm"):
            (copy / f).parent.mkdir(parents=True)
            shutil.copy(a.checkout / f, copy / f)
        shutil.copytree(a.checkout / "stdlib", copy / "stdlib")
        chain = programs.Toolchain(copy)
        for lang in programs.PROGRAM:
            programs.preflight(lang, chain)
        logs(tmp)
        analysis(tmp)
        planted_programs(chain)
        broken_tools(chain)
        texts(chain, tmp)
        scoring(chain, tmp)
        round_trip(chain, tmp)
        examples(chain, tmp)
    print(f"{len(failures)} failures")
    return bool(failures)


if __name__ == "__main__":
    raise SystemExit(main())
