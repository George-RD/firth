#!/usr/bin/env python3
"""recount.py on made-up answers, with real tools before and after a repair.  test_recount.py REPAIRED FROZEN SCRIPTS
REPAIRED was made by `recount.py build`, FROZEN is a built worktree at the freeze, SCRIPTS an `eval/s7` of the pinned commit.
The expected results are written by hand from the meaning of each program."""
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE, (REPAIRED, FROZEN, SCRIPTS) = Path(__file__).resolve().parent, [Path(a).resolve() for a in sys.argv[1:4]]
sys.dont_write_bytecode = True
sys.path[:0] = [str(SCRIPTS), str(SCRIPTS / "programs")]
import programs as trial  # noqa: E402

WORDS = """import "std:decimal.firth";
: ap (forall ρ ρ2; ρ f:[ ρ -- ρ2 ] -- ρ2) call ;
: same (forall ρ ρ2; ρ f:[ ρ2 -- ρ2 ] -- ρ g:[ ρ2 -- ρ2 ]) ;
"""
SHOW = "locals { w r s } { w r decimal.show prim io.write-out \" \" prim io.write-out s decimal.show prim io.write-out }"
ONE = WORDS + ": f (forall ρ; ρ i:Int -- ρ r:Int s:Int) %s ;\n: main (w:World^linear -- w:World^linear) 2 f " + SHOW + " ;\n"
TWO = WORDS + ": f (forall ρ; ρ i:Int j:Int -- ρ r:Int s:Int) %s ;\n: main (w:World^linear -- w:World^linear) 1 2 f " + SHOW + " ;\n"
SILENT = ONE % "locals { i } { 9 [ 8 ] ap locals { a b } { i b } }"  # 2 8, and at the freeze 9 8
REFUSED = ONE % "locals { i } { 9 4 [ drop ] ap i }"  # 9 2, and refused at the freeze
LOOSE = TWO % "locals { i j } { 7 [ swap ] same call i j drop }"  # has no meaning, and is accepted at the freeze
PLAIN = ONE % "locals { i } { i 1 prim + i }"  # 3 2
# task: what its cases want
WANT = {"aa": "2 8", "bb": "9 8", "cc": "9 2", "dd": None, "ee": "3 2"}
# sample: the task, its answers, and what must be said of it, or nothing
LAST = " (its last): "
OTHER, BACK, GONE = "accepted both times, and leaves something else, on 3 of 3 cases; ", "refused before, accepted now, on 3 of 3 cases; ", "accepted before, refused now, on 3 of 3 cases; "
SAMPLES = [("aa", [SILENT], ["answer 1" + LAST + OTHER + "would pass"]), ("bb", [SILENT], ["answer 1" + LAST + OTHER + "would no longer pass"]),
           ("cc", [REFUSED, PLAIN], ["answer 1: " + BACK + "would pass"]), ("dd", [LOOSE], ["answer 1" + LAST + GONE + "would no longer pass"]), ("ee", [PLAIN], []),
           ("ee", [None, SILENT], ["answer 2" + LAST + OTHER + "fails both times"]), ("aa", ["withheld"], []),
           ("ee", ["slow"], ["answer 1" + LAST + "fails both times; apart, since a limit of time or memory was met: 1 cases, of which 1 differ again"]), ("ee", ["void"], [])]
bad = 0


def says(name: str, ok, more: str = "") -> None:
    global bad
    bad += not ok
    print(f"{'ok  ' if ok else 'FAIL'} {name}{'' if ok else ': ' + more[-1500:]}", flush=True)


def run(*args) -> subprocess.CompletedProcess:
    return subprocess.run([sys.executable, "-B", HERE / "recount.py", *map(str, args)], capture_output=True, text=True)


with tempfile.TemporaryDirectory(dir="/var/tmp", prefix="recount-") as d:
    d, frozen = Path(d), trial.Toolchain(FROZEN)
    tasks, top = d / "set/eval/s7/programs/tasks", d / "open"
    for t, want in WANT.items():
        if want is None:  # what the freeze makes of a program without a meaning
            got = trial.run_program(LOOSE, "firth", [{"name": "x", "world": {"stdin": "", "args": [], "files": []}, "want": {"stdout": "", "stderr": "", "status": 0, "files": []}}], frozen)
            want = got["cases"][0]["got"]["stdout"]
        (tasks / t).mkdir(parents=True)
        for name, some in ((trial.VISIBLE, ["one"]), (trial.HIDDEN, ["two", "three"])):
            (tasks / t / name).write_text(json.dumps({"schema": "firth.cases.v1", "source": "main.firth", "cases": [
                {"name": c, "world": {"args": [c]}, "expect_world": {"stdout": want}} for c in some]}))
    plan, expected = ["sample\ttask\tlang\tmodel\tsession\tstatus\tcause"], []
    for n, (t, answers, lines) in enumerate(SAMPLES, 1):
        s, here = f"r8-{n:03}", top / "samples" / f"r8-{n:03}"
        here.mkdir(parents=True)
        plan.append(f"{s}\t{t}\tfirth\tm\tp\t{'void' if answers == ['void'] else 'kept'}\t")
        expected += [f"- {s}, {line}" for line in lines]
        if answers == ["withheld"]:
            (here / "withheld.json").write_text("{}")
        for i, source in enumerate(answers if answers[0] not in ("withheld", "void") else [], 1):
            text = PLAIN if source == "slow" else source
            got = trial.result(text, "firth", tasks / t, (trial.VISIBLE, trial.HIDDEN), frozen, 2)
            if source == "slow":  # as if one case had run into the limit of time
                got["cases"][1].update(ok=False, cause="time", differs=["status"], got={**got["cases"][1]["got"], "status": None})
                got["passed"] = False
            (here / f"solutions-{i}.json").write_text(json.dumps({} if text is None else {t: text}))
            (here / f"hidden-{i}.json").write_text(json.dumps(got))
    (top / "run-plan.tsv").write_text("\n".join(plan) + "\n")
    ask = lambda to=REPAIRED: run("compare", to, "--scripts", SCRIPTS, "--run", "The run", top, d / "set")
    p = ask()
    lines = [line for line in p.stdout.splitlines() if line.startswith("- ")]
    says("each answer that differs", p.returncode == 0 and lines == expected, p.stderr + p.stdout)
    says("the counts", "Kept Firth samples: 8. Not run, since withheld: 1. Answers without a program: 1. The same in every case: 2.\nAccepted before, refused now: 1.\n"
         "Refused before, accepted now: 1.\nAccepted both times, and leaves something else: 3.\nWould pass: 2. Would no longer pass: 2. With cases apart: 1.\n" in p.stdout, p.stdout)
    says("no name of a task", not any(f" {t}" in p.stdout for t in WANT), p.stdout)

    def refused(name: str, file: Path, change, text: str, to: Path = REPAIRED) -> None:
        old = file.read_text()
        file.write_text(change(old))
        p = ask(to)
        says(name, p.returncode != 0 and text in p.stderr, p.stderr + p.stdout)
        file.write_text(old)
    one = top / "samples/r8-001"
    edit = lambda key, value: lambda old: json.dumps({**(x := json.loads(old)), "hashes": {**x["hashes"], key: value}})
    refused("another answer", one / "solutions-1.json", lambda _: json.dumps({"aa": PLAIN}), "another answer was scored")
    refused("other cases", tasks / "aa/hidden.cases.json", lambda old: old + "\n", "scored on other cases")
    refused("another runner", one / "hidden-1.json", edit("programs.py", "0" * 64), "scored by another runner")
    refused("two builds", one / "hidden-1.json", edit(".lake/build/bin/firth", "0" * 64), "scored by more than one build")
    (one / "hidden-1.json").rename(d / "aside")
    p = ask()
    says("an answer that is not scored", p.returncode != 0 and "r8-001 answer 1 is not scored" in p.stderr, p.stderr)
    (d / "aside").rename(one / "hidden-1.json")
    says("a directory of another origin", "was not built by this script" in ask(FROZEN).stderr)
    same = d / "same"
    for f in (".lake/build/bin/firth", "src/runtime/vm/target/release/firth-vm"):
        (same / f).parent.mkdir(parents=True)
        shutil.copy2(FROZEN / f, same / f)
    shutil.copytree(FROZEN / "stdlib", same / "stdlib")
    shutil.copy(REPAIRED / "recount.json", same)
    p = ask(same)
    says("the build that scored", p.returncode != 0 and "the build with the repair is the one that scored" in p.stderr, p.stderr)
    # The freeze's own commit is in the freeze already. The next touches documents alone.
    for name, commit, text in (("a repair that does not apply", "9c65acb1bd9c080405fff2c20180a71e2af96195", "does not apply to the freeze"),
                               ("a repair without a change", "3735328", "changes nothing"), ("no commit", "0" * 40, "no commit")):
        p = run("build", commit, d / name.replace(" ", "-"))
        says(name, p.returncode != 0 and text in p.stderr, p.stderr)
    says("a directory in /tmp", "no program could be run" in run("build", "3574f6c04d604f7b683d5fa707499db772bd9207", f"/tmp/{d.name}").stderr)
    says("a directory that is there", "is there already" in run("build", "3574f6c04d604f7b683d5fa707499db772bd9207", REPAIRED).stderr)
print(f"{bad} failures")
sys.exit(bad > 0)
