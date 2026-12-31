#!/usr/bin/env python3
"""Tries an archive of `make_archive.py` as somebody without Lean and Rust would use it.

    python3 tools/release/check_archive.py <archive>

It unpacks the archive in an empty directory with a space in its name and runs `firth`
from another one, with an empty home and a PATH that has only the programs of the system
that the archive's README names. Expected outputs are written here by hand. Then it
breaks the unpacked copy in one way at a time, and each break has to be noticed.
"""

import hashlib
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path

SYSTEM = ["sh", "mktemp", "mkfifo", "rm"]
# 3 * 1250 = 3750, and a fifth of that more is 4500.
SUM, TOTAL = "net = 3 * 1250\nnet + net / 5\n", "4500\n"
LICENCES = ["LICENSE", "licences/README.md", "licences/GPL-3.0.txt", "licences/libuv.txt", "licences/mimalloc.txt",
            "licences/lean/LICENSE", "licences/lean/LICENSES", "licences/rust/COPYRIGHT-library.html",
            "licences/rust/Unicode-3.0.txt"]


def problems(top, scratch):
    """What does not work, each by the name of what was tried."""
    found = {}
    place = Path(tempfile.mkdtemp(dir=scratch))
    for part in ("home", "system", "links"):
        (place / part).mkdir()
    for name in SYSTEM:
        (place / "system" / name).symlink_to(shutil.which(name))
    (place / "links/firth").symlink_to(top / "bin/firth")
    env = {"PATH": f"{top / 'bin'}:{place / 'system'}", "HOME": str(place / "home")}
    (place / "wrong.firth").write_text(": main ( -- r:Int ) 1 2;\n")

    def expect(what, arguments, status, stdout=None, ending="", given="", command="firth"):
        command = shutil.which(command, path=env["PATH"]) or command
        try:
            ran = subprocess.run([command, *map(str, arguments)], cwd=place, env=env, input=given, text=True,
                                 capture_output=True, timeout=600)
        except (OSError, subprocess.TimeoutExpired) as error:
            found[what] = str(error)
            return
        right = ran.returncode == status and (stdout is None or ran.stdout == stdout) and \
            ran.stdout.endswith(ending)
        if not right:
            found[what] = f"status {ran.returncode}\n{ran.stdout[-2000:]}{ran.stderr[-2000:]}"

    words, calc = top / "examples/io/word-count.firth", top / "examples/tools/calc/calc.firth"
    commit = (top / "lib/firth/commit").read_text().strip() if (top / "lib/firth/commit").is_file() else ""
    if len(commit) != 40 or f"/tree/{commit})" not in (top / "README.md").read_text():
        found["commit"] = f"the README and lib/firth/commit do not name one commit: {commit!r}"
    expect("version", ["--version"], 0, ending=f", commit {commit})\n")
    expect("check", ["check", words], 0)
    expect("check refuses", ["check", "wrong.firth"], 65)
    expect("run", ["run", words], 0, "cat: 1\ndog: 1\nsaw: 1\nthe: 2\n", given="the cat saw the dog")
    expect("test", ["test", top / "examples/io/word-count.cases.json"], 0,
           ending="\n4 cases: 4 passed, 0 failed, 0 disagreed, 0 tool failures\n")
    expect("run a tool", ["run", calc], 0, TOTAL, given=SUM)
    expect("run by a link", ["run", calc], 0, TOTAL, given=SUM, command=str(place / "links/firth"))
    expect("test a tool", ["test", top / "examples/tools/calc/calc.cases.json"], 0)
    expect("test finds planted mistakes", ["test", top / "examples/tools/calc/planted.cases.json"], 66)
    expect("build", ["build", calc, "-o", "calc.image"], 0)
    # Twice, since a second build replaces the file with the help of firth-vm.
    expect("build again", ["build", calc, "-o", "calc.image"], 0)
    expect("run what was built", ["run", "calc.image"], 0, TOTAL, given=SUM)
    missing = [name for name in LICENCES if not (top / name).is_file()]
    if missing:
        found["licences"] = f"missing: {missing}"
    return found


def main():
    if len(sys.argv) != 2 or sys.argv[1].startswith("-"):
        sys.exit(__doc__)
    archive = Path(sys.argv[1]).resolve()
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    recorded = archive.with_name(archive.name + ".sha256").read_text()
    if recorded != f"{digest}  {archive.name}\n":
        sys.exit(f"{archive.name} has the SHA-256 {digest}, and its record says {recorded}")
    with tempfile.TemporaryDirectory() as scratch:
        scratch = Path(scratch).resolve()
        place = scratch / "a new place"
        with tarfile.open(archive) as tar:
            tar.extractall(place, filter="data")
        [top] = place.iterdir()
        if archive.name != top.name + ".tar.gz":
            sys.exit(f"the archive holds {top.name}")
        found = problems(top, scratch)
        for what, detail in found.items():
            print(f"FAIL {what}: {detail}")
        if found:
            sys.exit(1)
        print(f"ok   {archive.name}, SHA-256 {digest}: version, check, run, test, build and licences")

        # Each break, and one thing that has to notice it.
        def without(name):
            return lambda: (top / name).rename(scratch / "aside"), lambda: (scratch / "aside").rename(top / name)

        def with_text(name, old, new):
            text = (top / name).read_text()
            assert old in text, f"{name} has no {old}"
            return lambda: (top / name).write_text(text.replace(old, new)), lambda: (top / name).write_text(text)

        missed = 0
        for what, noticed, (spoil, mend) in [
                ("no standard library", "check", without("lib/firth/stdlib")),
                ("no firth-vm", "run", without("bin/firth-vm")),
                ("no commit", "commit", without("lib/firth/commit")),
                ("a wrong library word", "run a tool", with_text("lib/firth/stdlib/decimal.firth", "0123456789", "0123546789")),
                ("no text of the GPL", "licences", without("licences/GPL-3.0.txt"))]:
            spoil()
            if noticed in problems(top, scratch):
                print(f"ok   planted, {what}: noticed")
            else:
                missed += 1
                print(f"FAIL planted, {what}: not noticed by `{noticed}`")
            mend()
    sys.exit(1 if missed else 0)


if __name__ == "__main__":
    main()
