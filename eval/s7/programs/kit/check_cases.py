#!/usr/bin/env python3
"""Check a case file, and a Python program on it.

    check_cases.py CASES.json [PROGRAM.py] [--firth PATH]

First the built `firth` loads the file with a trivial program: it refuses a
malformed file whole. That the trivial program then fails the cases is expected.
Then `load_cases` of `programs.py` refuses what has no meaning for a whole program
in both languages. Last, PROGRAM.py runs on every case in the sandbox of the trial,
under its limits, and what it leaves is compared byte for byte, as in scoring.

Needs root, for the sandbox. Ends with 0 when all is well, 1 when a case fails,
2 when the file is refused, 3 when a tool failed and nothing is known.
`eval/s7/` beside this file is an unchanged copy from the branch `claude/r8-runner`.
"""
import argparse
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.dont_write_bytecode = True
sys.path.insert(0, str(HERE / "eval/s7/programs"))
import programs  # noqa: E402

FIRTH = Path("/tmp/claude-0/s/999619846698/scratchpad/data-match/mwt/.lake/build/bin/firth")
OLD_FUEL, MAX_FUEL = 1_000_000, 1_000_000_000
TRIVIAL = ": main (w:World^linear -- w:World^linear)\n  \"\" prim io.write-out;\n"


def end(status: int, text: str):
    print(text)
    raise SystemExit(status)


def test_with(firth: Path, data: bytes) -> tuple[int, str]:
    """What `firth test` says of the case file DATA with the trivial program."""
    with tempfile.TemporaryDirectory(dir=HERE, prefix="check-") as d:
        (Path(d) / "main.firth").write_text(TRIVIAL)
        (Path(d) / "given.cases.json").write_bytes(data)
        try:
            p = subprocess.run([str(firth), "test", "given.cases.json"], cwd=d, capture_output=True,
                               stdin=subprocess.DEVNULL, timeout=600)
        except (OSError, subprocess.TimeoutExpired) as e:
            end(3, f"firth did not run: {e}")
    return p.returncode, (p.stdout + p.stderr).decode(errors="replace").strip()


def load_with_firth(firth: Path, data: bytes) -> str:
    """Refuse the case file DATA unless `firth` reads it."""
    status, said = test_with(firth, data)
    if status == 64 and said.splitlines()[0].endswith(f".fuel: expected an integer from 0 to {OLD_FUEL}"):
        # An older build. The format now allows MAX_FUEL, so a fuel between the two is
        # lowered in the copy it reads. A larger one is left, and refused.
        data = re.sub(rb'("fuel"\s*:\s*)([0-9]+)(?=[\s,}])', lambda m: m[1] + str(OLD_FUEL).encode()
                      if OLD_FUEL < int(m[2]) <= MAX_FUEL else m[0], data)
        status, said = test_with(firth, data)
        print(f"note: this firth is older and stops at fuel {OLD_FUEL}; it read a copy with larger "
              f"values, up to {MAX_FUEL}, lowered to that")
    if status == 64:
        end(2, f"REFUSED by firth: {said[-2000:]}")
    # 0: the trivial program passed every case. 66: it failed some, as expected.
    if status not in (0, 66):
        end(3, f"firth test ended with {status}: {said[-2000:]}")
    return said.splitlines()[-1]


def main() -> int:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    cli.add_argument("cases", type=Path)
    cli.add_argument("program", type=Path, nargs="?")
    cli.add_argument("--firth", type=Path, default=FIRTH)
    a = cli.parse_args()
    data = a.cases.read_bytes()
    summary = load_with_firth(a.firth, data)
    given = json.loads(data)
    if given["schema"] != "firth.cases.v1" or given.get("source") != "main.firth":
        end(2, 'REFUSED: `schema` must be "firth.cases.v1" and the file\'s `source` "main.firth"')
    for i, case in enumerate(given["cases"]):
        extra = sorted(set(case) - {"name", "fuel", "world", "expect_world"})
        if "name" not in case or "world" not in case or extra:
            end(2, f"REFUSED: cases[{i}]: needs `name` and `world`, and may add only `fuel` and "
                   f"`expect_world`{': has ' + ', '.join(extra) if extra else ''}")
        for f in case["world"].get("files", []) + case.get("expect_world", {}).get("files", []):
            if {b"", b".", b".."} & set(programs.octets(f["name"]).split(b"/")):
                end(2, f"REFUSED: cases[{i}]: {f['name']!r} is not the name of a file under the run's directory")
    try:
        cases = programs.load_cases(a.cases)
    except SystemExit as e:
        end(2, f"REFUSED by programs.py: {e}")
    print(f"{a.cases}: {len(data)} bytes, {len(cases)} cases, read by firth "
          f"(a trivial program, not the answer: {summary})")
    if a.program is None:
        return 0
    programs.preflight("python", None)
    got = programs.run_program(a.program.read_text(), "python", cases, None, jobs=1)
    if len(got["cases"]) != len(cases):
        end(3, "not every case was run")
    for c in got["cases"]:
        if c["ok"]:
            continue
        print(f"FAIL {c['name']}: {c['cause']}: differs in {', '.join(c['differs']) or 'nothing known'}")
        for key in c["differs"]:
            want, left = json.dumps(c["want"][key]), json.dumps(c["got"][key])
            print(f"  {key} expected {want[:600]}\n  {key} left     {left[:600]}")
    good = sum(c["ok"] for c in got["cases"])
    print(f"{a.program}: {good} of {len(cases)} cases right, byte for byte")
    return 0 if got["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
