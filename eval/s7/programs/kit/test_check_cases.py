#!/usr/bin/env python3
"""Shows that `check_cases.py` accepts right cases and refuses planted bad ones.
The program here copies its input to a file and is no task of the trial."""
import copy
import json
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
PROGRAM = """import sys
try:
    data = open(sys.argv[1], "rb").read()
except OSError:
    sys.stderr.write("no input\\n")
    sys.exit(1)
open("b", "wb").write(data)
sys.stdout.buffer.write(b"%d\\n" % len(data))
"""
BYTES = {"bytes": [255, 0, 10]}
GOOD = {"schema": "firth.cases.v1", "source": "main.firth", "cases": [
    {"name": "bytes that are not UTF-8", "fuel": 1000000000,
     "world": {"args": ["a"], "files": [{"name": "a", "contents": BYTES}]},
     "expect_world": {"stdout": "3\n", "files": [{"name": "a", "contents": BYTES}, {"name": "b", "contents": BYTES}]}},
    {"name": "a file that cannot be read",
     "world": {"args": ["a"], "files": [{"name": "a", "unreadable": True}]},
     "expect_world": {"stderr": "no input\n", "status": 1}}]}


def first(change):
    """GOOD with CHANGE made to its first case."""
    doc = copy.deepcopy(GOOD)
    change(doc["cases"][0])
    return json.dumps(doc)


A = {"name": "a", "contents": ""}
WANTED = [  # what it is, the file, the status, a part of what is printed
    ("right cases", json.dumps(GOOD), 0, "2 of 2 cases right"),
    ("wrong output", first(lambda c: c["expect_world"].update(stdout="4\n")), 1, "differs in stdout"),
    ("wrong status", first(lambda c: c["expect_world"].update(status=1)), 1, "differs in status"),
    ("wrong errors", first(lambda c: c["expect_world"].update(stderr="x")), 1, "differs in stderr"),
    ("wrong byte in a file", first(lambda c: c["expect_world"]["files"][1].update(contents={"bytes": [255, 0, 13]})),
     1, "differs in files"),
    ("a new file not expected", first(lambda c: c["expect_world"].pop("files")), 1, "differs in files"),
    ("files out of order", first(lambda c: c["world"].update(files=[{"name": "b", "contents": ""}, A])),
     2, "strictly increasing bytewise order"),
    ("unknown member", first(lambda c: c["world"].update(files=[{"name": "a", "contents_hex": "00"}])),
     2, "unknown member contents_hex"),
    ("a byte of 256", first(lambda c: c["world"].update(stdin={"bytes": [256]})), 2, "from 0 to 255"),
    ("fuel past the largest", first(lambda c: c.update(fuel=1000000001)), 2, "fuel: expected an integer"),
    ("status 64", first(lambda c: c["expect_world"].update(status=64)), 2, "from 0 to 63"),
    ("a member given twice", json.dumps(GOOD).replace('"status": 1', '"status": 1, "status": 1'),
     2, "duplicate JSON member"),
    ("not JSON", json.dumps(GOOD)[:-1], 2, "not valid JSON"),
    ("no expected outcome", first(lambda c: c.pop("expect_world")), 2, "give `expect_world`"),
    ("a fault expected", first(lambda c: (c.pop("expect_world"), c.update(expect_trap="primitive-fault"))),
     2, "has expect_trap"),
    ("no name", first(lambda c: c.pop("name")), 2, "needs `name`"),
    ("a file outside the directory", first(lambda c: c["world"].update(files=[{"name": "../a", "contents": ""}])),
     2, "is not the name of a file under"),
    ("the program's own name", first(lambda c: c["world"].update(files=[{"name": "main.py", "contents": ""}])),
     2, "name of the program itself"),
]
bad = 0
with tempfile.TemporaryDirectory(dir=HERE, prefix="test-") as d:
    (Path(d) / "main.py").write_text(PROGRAM)
    for what, text, status, part in WANTED:
        (Path(d) / "x.cases.json").write_text(text)
        p = subprocess.run([sys.executable, str(HERE / "check_cases.py"), f"{d}/x.cases.json", f"{d}/main.py"],
                           capture_output=True, text=True)
        ok = p.returncode == status and part in p.stdout
        bad += not ok
        print(f"{'ok  ' if ok else 'FAIL'} {what}: status {p.returncode}" + ("" if ok else f"\n{p.stdout}{p.stderr}"))
raise SystemExit(1 if bad else 0)
