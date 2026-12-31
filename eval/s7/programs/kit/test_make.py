#!/usr/bin/env python3
"""make.py and fill.py on made-up tasks: what they must refuse.  test_make.py PART.json, a part that make.py takes (`rehearse.sh ... make`)"""
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE, PART = Path(__file__).resolve().parent, json.loads(Path(sys.argv[1]).read_text())
FIRTH = os.environ.get("R8_FIRTH", "/home/user/firth")
bad = 0


def case(name: str, want: str, before=lambda d: None, **change) -> Path:
    """make.py on the part with CHANGE says WANT, or makes it if WANT is empty."""
    global bad
    d = Path(tempfile.mkdtemp(dir=TOP))
    before(d)
    (d / "part.json").write_text(json.dumps({**PART, **change}))
    p = subprocess.run([sys.executable, "-B", HERE / "make.py", d / "part.json", d / "kit"], capture_output=True, text=True)
    ok = (p.returncode == 0) if not want else p.returncode != 0 and want in p.stderr
    bad += not ok
    print(f"{'ok  ' if ok else 'FAIL'} {name}{'' if ok else ': ' + p.stderr[-600:]}", flush=True)
    return d / "kit"


def says(name: str, ok, more: str = "") -> None:
    global bad
    bad += not ok
    print(f"{'ok  ' if ok else 'FAIL'} {name}{'' if ok else ': ' + more}", flush=True)


def filled(out: Path) -> subprocess.CompletedProcess:
    return subprocess.run([sys.executable, "-B", HERE / "fill.py", out, PART["scripts"]], capture_output=True, text=True)


with tempfile.TemporaryDirectory(dir="/var/tmp") as TOP:
    made = case("the part as it is", "")
    plan = [line.split("\t") for line in (made / "kit/plan.tsv").read_text().splitlines()[1:]]
    whole = len(plan) // PART["per_cell"]
    for n in range(0, len(plan), whole):
        cells = [tuple(r[1:3]) for r in plan[n:n + whole]]
        says("a whole round holds every task once in each language", len(set(cells)) == whole and whole % len(PART["langs"]) == 0, str(cells))
    if PART.get("part"):
        case("a part that does not hold both languages in equal number", "a part must hold both languages in equal number", part=6)
        case("a part that leaves samples over", "a part must hold both languages in equal number", part=len(plan) - 2)
    if not PART["pool"]:
        table = json.loads(Path(PART["numbers"]).read_text())
        for what, change in (("a task without a shape", {**table, "t01": {**table["t01"], "shape": ""}}), ("a task without a number", {k: t for k, t in table.items() if k != "t01"})):
            file = Path(TOP) / "numbers.json"
            file.write_text(json.dumps(change))
            case(what, "the table of numbers has not the tasks of the set", numbers=str(file))
        case("no table of numbers", "not settled yet: numbers", numbers=None)
        says("the table goes with the set and not with the kit", (made / "set/numbers.json").is_file() and not (made / "kit/numbers.json").exists())
    says("nothing hidden is in the kit", not [p for p in (made / "kit").rglob("*") if "hidden" in p.name or "reference" in p.name])
    key = (made / "key").read_text().strip()
    says("the key is in the two prompts alone", sorted(p.name for p in made.rglob("*") if p.is_file() and ".git" not in p.parts and key.encode() in p.read_bytes())
         == ["driver-prompt.md", "key", "scoring-prompt.md"])
    p = filled(made)
    says("the pins", p.returncode == 0 and p.stdout.count("\n| ") == 9 and key not in p.stdout, p.stderr)
    says("the known items that are not published", "does not have: `background-note`\n" in p.stdout and "take as known: none\n" in p.stdout, p.stdout[-900:])
    with (made / "kit/plan.tsv").open("a") as f:
        f.write("x\n")
    says("a plan that was changed after the pins", "the plan is another" in filled(made).stderr)
    p = subprocess.run([sys.executable, "-B", HERE / "fill.py", made, PART["authors"]], capture_output=True, text=True)
    says("scripts that are no commit of the branch", p.returncode and "is no commit of" in p.stderr, p.stderr)
    (Path(TOP) / "to-come/zorblequist").mkdir(parents=True)
    later = case("names of parts to come", "", names_of=[str(Path(TOP) / "to-come")])
    says("a name of a part to come is in the kit's list and in no other file",
         sorted(p.relative_to(later).as_posix() for p in later.rglob("*") if p.is_file() and ".git" not in p.parts and b"zorblequist" in p.read_bytes()) == ["kit/names.txt"]
         and "zorblequist" not in filled(later).stdout)
    case("a value that is open", "not settled yet: tools", tools=None)
    case("an open value in a list", "not settled yet: keys", keys=[PART["keys"][0], None])
    case("a scored run without the last pool's result", "not settled yet: headroom_missed", pool=False, headroom_missed=None)
    case("scripts from before the field and the note were known", "every sample would need a ruling", scripts="f2c24a7eda890d032af352ef059c6a872a4a5a3e")
    if "firth" in PART["langs"]:
        case("tools without the message of the memory limit", "must be of 645a7b7 or later", tools="645a7b7~1")
    case("the key of an earlier part", "the key is one of an earlier part", before=lambda d: ((d / "kit").mkdir(), shutil.copy(PART["keys"][0], d / "kit/key")))
    other = "claude-sonnet-5-5" if "haiku" in PART["model"] else "claude-haiku-4-5-20251001"  # not the part's own, which would rightly pass
    case("an agent with another model", f"the agent of the authors' commit is not {other}", model=other)
    case("a set that lacks a file", "no file of the set has the SHA-256", set=str(HERE / "parts"))

    def no_hidden(d: Path) -> None:
        shutil.copytree(PART["set"], d / "tasks")
        (d / "MANIFEST").write_text("".join(line for line in Path(PART["manifest"]).read_text().splitlines(keepends=True) if "hidden" not in line))
        PART["manifest"], PART["was"] = str(d / "MANIFEST"), PART["manifest"]
    case("a set without hidden cases", "has no hidden cases", before=no_hidden)
    PART["manifest"] = PART.pop("was")

    def names_another(d: Path) -> None:
        """The page of the first task names another one, whose name is looked for: an ordinary word is not. The tasks lie where the set has them."""
        shutil.copytree(PART["set"], d / "tasks")
        pages = sorted((d / "tasks").rglob("SPEC.md"))
        coined = (made / "kit/names.txt").read_text().partition("\n\n")[0].split()
        one, two = pages[0], next(p.parent.name for p in pages[1:] if p.parent.name in coined)
        old = hashlib.sha256(one.read_bytes()).hexdigest()
        with one.open("a") as f:
            f.write(f"As in {two}.\n")
        lines = Path(PART["manifest"]).read_text()
        assert lines.count(old) == 1 and f"/{one.parent.name}/SPEC.md" in next(l for l in lines.splitlines() if old in l)
        (d / "MANIFEST").write_text(lines.replace(old, hashlib.sha256(one.read_bytes()).hexdigest()))
        PART["old"] = PART["manifest"], PART["set"]
        PART["manifest"], PART["set"] = str(d / "MANIFEST"), str(d / "tasks")
    case("a page that names another task", "holds the name of another one", before=names_another)
    PART["manifest"], PART["set"] = PART.pop("old")
    ref = f"refs/remotes/origin/claude/r8-run-{PART['name']}"
    if FIRTH.startswith(str(HERE)):  # only in a clone of this directory's own
        subprocess.run(["git", "update-ref", ref, "HEAD"], cwd=FIRTH, check=True)
        case("a branch that is there", "a part is run once")
        subprocess.run(["git", "update-ref", "-d", ref], cwd=FIRTH, check=True)
print(f"{bad} failures")
sys.exit(bad > 0)
