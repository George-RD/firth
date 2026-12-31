#!/usr/bin/env python3
"""Run every kept Firth answer once more with the frozen tools and one later repair, and list what differs. It changes no status and no
score, and it is no part of the kit: no driver and no author sees it.

    recount.py build REPAIR DIR [--repo REPO]
        The freeze, and on it what the commit REPAIR changes in `src` and `stdlib` against its first parent, built in the new directory
        DIR, which cannot lie in /tmp or in the repository. It stops if that does not apply or changes nothing. The recount is left out then.
    recount.py compare DIR --scripts EVAL_S7 --run NAME OPEN SET [--run ...]
        OPEN has the opened archives of a part that was scored, with `run-plan.tsv`, and SET its set. EVAL_S7 is the `eval/s7` of the pinned scripts that
        scored it. What was scored is not run again: `hidden-N.json` holds it.

Each answer of both rounds is run on its visible and hidden cases. A case that differs and met a limit of time or memory in either run is run
again and listed apart: it moves no answer to the other side. What is printed names samples and no task."""
import argparse
import hashlib
import json
import subprocess
import sys
from pathlib import Path

sys.dont_write_bytecode = True
FREEZE = "9c65acb1bd9c080405fff2c20180a71e2af96195"
LIMITED = "7/8 of the memory that was free"  # what the VM says at the machine's limit
APART = ("time", "memory")
NOTE = "recount.json"


def need(ok, text: str) -> None:
    if not ok:
        sys.exit(f"STOP: {text}")


def git(repo: Path, *args, **more) -> subprocess.CompletedProcess:
    return subprocess.run(["git", "-C", repo, *args], capture_output=True, **more)


def build(repair: str, to: Path, repo: Path) -> None:
    need(not to.exists(), f"{to} is there already")
    need(not any(to.is_relative_to(d) for d in ("/tmp", repo.resolve())), f"no program could be run with tools in {to}: the sandbox has a /tmp of its own and hides the repository")
    commit = git(repo, "rev-parse", "--verify", f"{repair}^{{commit}}").stdout.decode().strip()
    need(commit, f"no commit {repair}")
    change = git(repo, "diff", "--binary", f"{commit}^1", commit, "--", "src", "stdlib").stdout
    need(change, f"{commit} changes nothing in `src` and `stdlib`")
    to.mkdir(parents=True)
    subprocess.run(["tar", "-x", "-C", to], input=git(repo, "archive", FREEZE, check=True).stdout, check=True)
    p = subprocess.run(["git", "apply", "-"], input=change, cwd=to, capture_output=True, env={"PATH": "/usr/bin:/bin", "GIT_CEILING_DIRECTORIES": str(to.parent)})
    need(p.returncode == 0, f"{commit} does not apply to the freeze: {p.stderr.decode()[-500:]}")
    subprocess.run(["lake", "build", "firth"], cwd=to, check=True)
    subprocess.run(["cargo", "build", "--release", "--locked", "-j2"], cwd=to / "src/runtime/vm", check=True)
    merged = git(repo, "merge-base", "--is-ancestor", commit, "origin/main").returncode == 0
    (to / NOTE).write_text(json.dumps({"freeze": FREEZE, "repair": commit, "on main": merged, "change": hashlib.sha256(change).hexdigest()}) + "\n")
    print(f"BUILT: {FREEZE[:12]} and {commit}{'' if merged else ', which is not on main'}")


def differ(old: dict, new: dict) -> bool:
    return (old["cause"] == "refused", old["got"]) != (new["cause"] == "refused", new["got"])


def recount(trial, chain, name: str, top: Path, tasks: Path) -> list[str]:
    rows = trial.read_plan(top / "run-plan.tsv")
    files, frozen = (trial.VISIBLE, trial.HIDDEN), set()
    kept = [r for r in rows if r["lang"] == "firth" and r["status"] == "kept"]
    here = {name: trial.digest(Path(trial.__file__).resolve().parents[n > 0] / name) for n, name in enumerate(("programs.py", "harness.py", "isolate.py"))}
    withheld = empty = same = 0
    lines, now_pass, now_fail, apart = [], 0, 0, 0
    kinds = {"accepted before, refused now": 0, "refused before, accepted now": 0, "accepted both times, and leaves something else": 0}
    for r in kept:
        d, task = top / "samples" / r["sample"], tasks / r["task"]
        if (d / "withheld.json").is_file():
            withheld += 1
            continue
        rounds = [n for n in (1, 2) if (d / f"solutions-{n}.json").is_file()]
        need(rounds, f"{r['sample']} has no answer")
        for n in rounds:
            old, source = trial.read(d / f"hidden-{n}.json"), trial.read(d / f"solutions-{n}.json").get(r["task"])
            need(old, f"{r['sample']} answer {n} is not scored")
            if source is None:
                empty += 1
                continue
            made = old["hashes"]
            need(made["source"] == hashlib.sha256(source.encode()).hexdigest(), f"{r['sample']} answer {n}: another answer was scored")
            need(made["cases"] == {f: trial.digest(task / f) for f in files}, f"{r['sample']} answer {n}: scored on other cases")
            need({k: made[k] for k in here} == here, f"{r['sample']} answer {n}: scored by another runner")
            frozen.add(json.dumps({k: v for k, v in made.items() if k in chain.hashes()}, sort_keys=True))
            new = trial.result(source, "firth", task, files, chain, 2)
            need(LIMITED not in json.dumps(new), "a program met the machine's memory limit: run this again with memory free")
            # A pass is counted over all cases but those apart, which stay as they were scored.
            other, aside, passes = 0, [], True
            for i, (a, b) in enumerate(zip(old["cases"], new["cases"], strict=True)):
                need(a["name"] == b["name"], f"{r['sample']} answer {n}: other cases")
                if differ(a, b) and "refused" not in (a["cause"], b["cause"]) and {a["cause"], b["cause"]} & set(APART):
                    aside.append(i)
                    passes &= a["ok"]
                else:
                    other += differ(a, b)
                    passes &= b["ok"]
            if not other and not aside:
                same += 1
                continue
            what = [k for k, yes in zip(kinds, (new["refused"] and not old["refused"], old["refused"] and not new["refused"], other and old["refused"] == new["refused"])) if yes]
            for k in what:
                kinds[k] += 1
            now_pass += passes and not old["passed"]
            now_fail += old["passed"] and not passes
            line = f"- {r['sample']}, answer {n}{' (its last)' if n == rounds[-1] else ''}: " + (f"{what[0]}, on {other} of {len(new['cases'])} cases; " if what else "")
            line += "would pass" if passes and not old["passed"] else "would no longer pass" if old["passed"] and not passes else f"{'passes' if passes else 'fails'} both times"
            if aside:
                apart += 1
                again = trial.result(source, "firth", task, files, chain, 2)["cases"]
                still = sum(differ(old["cases"][i], again[i]) for i in aside)
                line += f"; apart, since a limit of time or memory was met: {len(aside)} cases, of which {still} differ again"
            lines.append(line)
    need(len(frozen) <= 1, "scored by more than one build")
    need(not frozen or json.loads(next(iter(frozen))) != chain.hashes(), "the build with the repair is the one that scored")
    return [f"## {name}", "", f"Kept Firth samples: {len(kept)}. Not run, since withheld: {withheld}. Answers without a program: {empty}. The same in every case: {same}.",
            *(f"{k[0].upper()}{k[1:]}: {n}." for k, n in kinds.items()), f"Would pass: {now_pass}. Would no longer pass: {now_fail}. With cases apart: {apart}.", "", *lines, ""]


def compare(to: Path, scripts: Path, runs: list[list[str]]) -> None:
    need((to / NOTE).is_file(), f"{to} was not built by this script")
    sys.path[:0] = [str(scripts), str(scripts / "programs")]
    import programs as trial
    chain, note = trial.Toolchain(to), json.loads((to / NOTE).read_text())
    trial.preflight("firth", chain)
    say = [f"Built from {note['freeze']} and the change of {note['repair']}{'' if note['on main'] else ', which was not on main'}. "
           "No status, pass or fail changes by this. What an author would have written without a false refusal is not known.", ""]
    for name, top, tasks in runs:
        say += recount(trial, chain, name, Path(top), Path(tasks) / "eval/s7/programs/tasks")
    print("\n".join(say))


def main() -> None:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = cli.add_subparsers(dest="cmd", required=True)
    c = sub.add_parser("build")
    c.add_argument("repair")
    c.add_argument("dir", type=Path)
    c.add_argument("--repo", type=Path, default=Path("/home/user/firth"))
    c = sub.add_parser("compare")
    c.add_argument("dir", type=Path)
    c.add_argument("--scripts", type=Path, required=True)
    c.add_argument("--run", nargs=3, action="append", required=True)
    a = cli.parse_args()
    if a.cmd == "build":
        build(a.repair, a.dir.resolve(), a.repo)
    else:
        compare(a.dir.resolve(), a.scripts.resolve(), a.run)


if __name__ == "__main__":
    main()
