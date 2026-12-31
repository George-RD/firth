#!/usr/bin/env python3
"""What the rules of the scored run ask for and the pinned scripts do not have. Runner, checks and analysis are the pinned ones, and no file
of theirs is changed. Where a case below does not hold, this script refuses, and the pinned scripts alone give the result.

    outcome.py incomplete REASON
        The run ended without the driver's DONE; the file REASON says why. Every kept answer is scored once, by the pinned `score`, and
        counted by language and task. In place of any answer stands: incomplete run: no answer for S7, no proposal for R8.
        Of the pinned `score` one check is left out, that every open cell has all its samples (`closed_cells`).
    outcome.py pool-missed --first DIR DIR --second DIR DIR
        A runner that proved wrong was repaired, everything was scored again, and a pool that had been cleared became a miss, or not
        decided, after the first scored author. The four directories are the opened archives of pool 1, in Python and in Firth, after the first
        scoring and after the second. The run has reached DONE and its answers are scored by the repaired runner. The pinned analysis
        runs, and where it finds "Firth materially higher" the answer is the one for a language at the ceiling. No other answer changes.

The first two work in the directory of a scoring session: steps 1 to 3 of its prompt. For `incomplete`, step 2 leaves out the two lines that ask for
an archive `end` and for `run-plan.tsv`, and the branch of the set is pushed when the run was ended, since there is no DONE. In place of steps 4 to 6:

    python3 -B /root/r8/kit/outcome.py incomplete /root/r8/reason.txt
    cd /root/r8 && mkdir known-values && cp kit/prompts/* known-values/
    for f in set/eval/s7/programs/tasks/*/hidden.cases.json; do cp "$f" "known-values/$(echo "$f" | md5sum | cut -c1-8).json"; done
    python3 -B scripts/eval/s7/programs/extract.py check incomplete/out --prompts known-values --ruled open/ruled.tsv
    python3 -B kit/seal.py put --key key --repo run --push BRANCH end-1 incomplete/out

An author who was at work when the run ended is first counted as lost, by the driver's `resume` in a new session that then starts nobody. When
`incomplete` is cut off it is run again and goes on. What a session prints names no task.

    outcome.py r8
        In step 4 of every scoring of a scored run: the three conditions of R8, from the data of the pinned analysis. Met is the ground for a
        proposal and no more.

A sample that is found to be void or a crash after DONE. RULING is a file in a commit of `main`: its first line has the samples, as
`found: r8-NNN ...`, and then comes the cause. If the kit cannot be made again byte for byte, the second line is
`no replacement: ` and why. It is written without a look at how an answer did, and must not say it.

    outcome.py found COMMIT RULING
        In a new session with the driver's prompt, after its step 4 and in place of "A later session". The files of each sample say from then on
        that it is void, by an item that a ruling settles, and the pinned driver gives each its replacement. Go on with step 5. In this session the blocks
        `resume` and `finish` have `outcome.py driver` in place of `drive.py`:
    outcome.py driver later|resume|finish [FILE]
        The pinned driver's command. Of the archives it opens, the results on hidden cases are left out, so that none lies where an author works.
        Then a scoring session, with the same prompt: what was scored stays, and the replacement is scored.
    outcome.py moved
        In step 2 of every scoring: moves the hidden results of a sample that was found void to `late-hidden-N.json`. The report names them.
    outcome.py no-replacement COMMIT RULING
        In a scoring session, in place of step 4: such a sample is lost, its cell counts as closed, and the pinned analysis runs again. Step 5 follows."""
import argparse
import hashlib
import json
import re
import shutil
import sys
import tempfile
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import drive  # noqa: E402

HOME, KIT, PER_CELL = drive.HOME, drive.KIT, 3
ANALYSIS = "9cb120c686ea45e63d8ec63f88bbdcd3f974e616ff9e6d22f3e2c27e7935f006"  # sha256 of `analyse.py` at fc06cc91559a89bc9de7a1f8ae9844e4d709eda0
WORDS = "incomplete run: no answer for S7, no proposal for R8"
HIGHER = "Higher on this set. S7 stays open until a further set."
MISSED = "A second scoring by a repaired runner made a pool a miss, or not decided. So this set was not shown to have headroom."
LINES = {"python": 18, "firth": 21}  # the most of 24 that may pass in a cleared pool
RUNNER = ("programs.py", "harness.py", "isolate.py")
TASKS, KNOWN, MANIFEST = HOME / "set/eval/s7/programs/tasks", KIT / "known.txt", HOME / "set/MANIFEST.sha256"
SHAPES, LONG = 5, 500  # a pass in so many shapes, and one where the reference has more lines than this
FOUND = "found after the end, ruling "  # how the item begins that such a sample gets
CLOSED = "no-replacement.json"  # the samples whose cells count as closed without a third loss


def need(ok, text: str) -> None:
    if not ok:
        drive.stop(text)


def pinned() -> tuple:
    trial, analysis = drive.of_the_trial("programs"), drive.of_the_trial("analyse")
    need(hashlib.sha256(Path(analysis.__file__).read_bytes()).hexdigest() == ANALYSIS, "the analysis is not the pinned one")
    if gone := drive.load(HOME / "open" / CLOSED):
        was = trial.closed_cells

        def closed(plan: list[dict], samples: int, pool: bool) -> set[tuple[str, str]]:
            cells = {(r["task"], r["lang"]) for r in plan if r["sample"] in gone}
            return was([{**r, "status": "void"} if (r["task"], r["lang"]) in cells else r for r in plan], samples, pool)
        trial.closed_cells = analysis.closed_cells = closed
    return trial, analysis


def whole(trial, rows: list[dict]) -> bool:
    """Whether every cell has its samples or is closed, by the pinned check."""
    try:
        trial.closed_cells(rows, PER_CELL, False)
    except SystemExit:
        return False
    return True


# An incomplete run

def incomplete(reason: str) -> None:
    (trial, analysis), top, to = pinned(), HOME / "open", HOME / "incomplete"
    need(reason.strip(), "nothing is said of why the run ended")
    scored = "this run was scored already, and is scored once"
    need(not (top / "incomplete.md").exists(), scored)
    need(not (top / "run-plan.tsv").exists() and not list((HOME / "run").glob("end-*.enc")), "the run reached DONE: the pinned scripts alone give its result")
    need(not list((top / "samples").glob("*/hidden-*.json")), scored)
    drive.HOME = top
    drive.sound()  # the plan is the kit's, with a right replacement for each that is added
    rows, times = trial.read_plan(top / "plan.tsv", ruled=False), drive.load(top / "times.json")
    begun = [r for r in rows if r["sample"] in times]
    need(begun and begun == rows[:len(begun)] and set(times) == {r["sample"] for r in begun}, "those who were started are not the first of the plan")
    for line in trial.statuses(top / "plan.tsv", top / "samples", KNOWN).splitlines()[:len(begun)]:
        name, status, cause = line.split("\t")
        need(status != "open", f"{name} has no status yet. `resume` counts whoever was at work as lost, and a ruling settles an item: {cause}")
        next(r for r in begun if r["sample"] == name).update(status=status, cause=cause)
    need(len(begun) < len(rows) or not whole(trial, begun), "every sample is over: `finish` is the end of this run, and it is not incomplete")
    if not to.exists():
        shutil.copytree(top / "samples", to / "samples")
    kept = to / "samples"
    drive.write_plan(begun, to / "run-plan.tsv")
    trial.closed_cells = lambda *_: set()
    trial.score(to / "run-plan.tsv", kept, TASKS, KNOWN, trial.Toolchain(drive.ROOT), 2, PER_CELL)
    drive.looked(sorted(kept.glob("*/hidden-*.json")))
    say, tables = counted(analysis, begun, kept)
    say = [f"Answer: {WORDS}", f"Why it ended: {' '.join(reason.split())}",
           f"Started: {len(begun)} of the {len(drive.planned())} planned samples and {len(rows) - len(drive.planned())} replacements.", *say]
    out = to / "out"
    shutil.rmtree(out, ignore_errors=True)
    for f in kept.glob("*/hidden-*.json"):
        (out / "samples" / f.parent.name).mkdir(parents=True, exist_ok=True)
        shutil.copy(f, out / "samples" / f.parent.name)
    out.mkdir(exist_ok=True)
    (out / "incomplete.md").write_text("\n".join([*say, "", *tables]) + "\n")
    print("\n".join(say))


def counted(analysis, rows: list[dict], kept: Path) -> tuple[list[str], list[str]]:
    """How many passed, by language and by task, with no comparison. An answer that is withheld is not scored, and is counted apart."""
    samples = analysis.load(rows, kept, analysis.expected(MANIFEST), set())
    scored = [s for s in samples if not s["withheld"]]
    of = lambda mine: f"{sum(analysis.passed(s, 1) for s in mine)}, {sum(analysis.passed(s, 2) for s in mine)} of {len(mine)}"
    say, langs = [], sorted({r["lang"] for r in rows})
    for lang in langs:
        lost = [r["cause"] for r in rows if r["lang"] == lang and r["status"] != "kept"]
        say.append(f"{lang}: passed on the first answer and within two rounds: {of([s for s in scored if s['lang'] == lang])}; "
                   f"not scored, since withheld: {sum(s['withheld'] and s['lang'] == lang for s in samples)}; voids and crashes: {analysis.tally(lost)}")
    table = ["The table gives the same three numbers for each task, and no rate is compared.", "",
             "| Task | " + " | ".join(langs) + " |", "| --- |" + " --- |" * len(langs)]
    table += [f"| {t} | " + " | ".join(of([s for s in scored if (s["task"], s["lang"]) == (t, lang)]) for lang in langs) + " |" for t in sorted({r["task"] for r in rows})]
    return say, table


# A pool that became a miss

def digests(results: list[dict]) -> set[tuple]:
    return {tuple(x["hashes"][name] for name in RUNNER) for x in results}


def pool(trial, top: Path) -> dict:
    """What the record of one scoring of a pool says, from its files."""
    need((top / "run-plan.tsv").is_file(), f"{top} is no opened archive of a pool that was scored")
    rows = trial.read_plan(top / "run-plan.tsv")
    langs, kept = {r["lang"] for r in rows}, [r["sample"] for r in rows if r["status"] == "kept"]
    need(len(langs) == 1 and len(kept) == 24, f"{top}: a pool has 24 kept samples in one language")
    could, seen, answers = 0, [], {}
    for name in kept:
        here = top / "samples" / name
        hidden, told = ([x for n in (1, 2) if (x := drive.load(here / f"{kind}-{n}.json"))] for kind in ("hidden", "results"))
        gone = (here / "withheld.json").is_file()
        need(told if gone else hidden, f"{top}: {name} is not scored")
        could += (told if gone else hidden)[-1]["passed"]  # a withheld answer that failed a visible case has failed
        seen += hidden
        answers[name] = [(x["hashes"]["source"], x["hashes"]["cases"]) for x in hidden]
    need(len(digests(seen)) == 1, f"{top}: scored by more than one runner")
    return {"lang": langs.pop(), "could": could, "runner": digests(seen).pop(), "answers": answers}


def pool_missed(first: list[Path], second: list[Path]) -> None:
    trial, analysis = pinned()
    one, two = ({p["lang"]: p for p in (pool(trial, d) for d in dirs)} for dirs in (first, second))
    need(set(one) == set(two) == set(LINES), "the record needs both pools, in Python and in Firth, after each scoring")
    here = tuple(trial.digest(Path(trial.__file__).resolve().parents[n > 0] / name) for n, name in enumerate(RUNNER))
    for lang, most in LINES.items():
        need(one[lang]["could"] <= most, f"the pool in {lang} was not cleared by the first scoring")
        need(one[lang]["answers"] == two[lang]["answers"], f"the second scoring of the pool in {lang} is over other answers or cases")
        need(one[lang]["runner"] != two[lang]["runner"] == here, f"the second scoring of the pool in {lang} is not by the repaired runner of this session")
    need(any(two[lang]["could"] > most for lang, most in LINES.items()), "both pools stay cleared: the pinned scripts alone give the result")
    plan, kept = HOME / "open/run-plan.tsv", HOME / "open/samples"
    need(plan.is_file(), "the run has not reached DONE")
    ran = [drive.load(f) for f in kept.glob("*/hidden-*.json")]
    need(ran and digests(ran) == {here}, "the answers of the run are not scored by the repaired runner")
    was = analysis.answer
    analysis.answer = lambda v, missed: HIGHER if v["rule"] == "Firth materially higher" else was(v, missed)
    text = analysis.reports(plan, kept, MANIFEST, KNOWN, [drive.RUN["model"]], PER_CELL)
    counts = "; ".join(f"{lang} {one[lang]['could']}, then {two[lang]['could']}, of 24 (at most {most})" for lang, most in LINES.items())
    (HOME / "report-pool-missed.md").write_text(f"{MISSED}\nPassed, or withheld and not known to have failed: {counts}.\n\n{text}")
    print("\n".join([MISSED, counts, *(line for line in text.splitlines() if line.startswith(("Answer: ", "Every way", "More than")))]))


# The conditions of R8

def r8() -> None:
    (trial, analysis), top = pinned(), HOME / "open"
    need(not drive.RUN["pool"], "a pool is no ground for R8")
    need((top / "run-plan.tsv").is_file() and not (top / "incomplete.md").exists(), "the run has not reached DONE, and an incomplete run gives no proposal for R8")
    rows, cases = trial.read_plan(top / "run-plan.tsv"), analysis.expected(MANIFEST)
    shape = {t["name"]: t["shape"] for t in drive.load(HOME / "set/numbers.json").values()}
    need(set(shape) == set(cases) == {r["task"] for r in rows}, "the table of shapes, the manifest and the plan have not the same tasks")
    need({r["model"] for r in rows} == {drive.RUN["model"]}, "the plan has another model")
    trial.settled(rows, top / "samples", trial.read_known(KNOWN))
    out = {task for task, _ in analysis.closed_cells(rows, PER_CELL, False)}
    # An answer that is withheld counts as failed.
    scores = analysis.by_task(analysis.load(rows, top / "samples", cases, set()), 2, out=out)
    passed = {t for t, langs in scores.items() if any(langs["firth"])}
    shapes = {shape[t] for t in passed}
    long = [t for t in passed if (TASKS / t / "reference/main.firth").read_bytes().count(b"\n") > LONG]
    met = {f"complete, with at most {analysis.TASKS_OUT} tasks left out ({len(out)})": len(out) <= analysis.TASKS_OUT,
           f"a Firth pass within two rounds in each of the {SHAPES} shapes ({len(shapes)})": len(shapes) == SHAPES,
           f"one of them on a task whose Firth reference has over {LONG} lines ({len(long)})": bool(long)}
    for what, ok in {**met, "all three. That is the ground for a proposal and changes no row": all(met.values())}.items():
        print(f"R8: {'met' if ok else 'NOT MET'}: {what}")


# A void or crash that is found after the end

def ruling(commit: str, path: str) -> tuple[list[str], str, bool]:
    """The samples, the cause and whether they stay without a replacement, from a file that is committed on `main`."""
    drive.need("git", "fetch", "-q", "origin", "main", cwd=drive.CWD)
    need(re.fullmatch("[0-9a-f]{40}", commit) and not drive.run("git", "merge-base", "--is-ancestor", commit, "FETCH_HEAD", cwd=drive.CWD).returncode,
         "the ruling is in no commit of `main`")
    head, _, text = drive.need("git", "show", f"{commit}:{path}", cwd=drive.CWD).partition("\n")
    names = head.removeprefix("found: ").split()
    need(head.startswith("found: ") and names and len(set(names)) == len(names) and all(re.fullmatch(r"r8-\d{3}", n) for n in names),
         "the first line of the ruling must be `found: ` and samples")
    none = text.startswith("no replacement: ")
    need(text.removeprefix("no replacement: ").strip() and (not none or all(text.partition("\n")[i].strip() for i in (0, 2))), "the ruling gives no cause, or no reason why nothing can be run")
    need(not re.search(r"\b(pass|passe[sd]|fail|fail(s|ed|ure)|hidden|scored?|right|wrong)\b", text, re.I), "the ruling may say how an answer did. It names the cause alone, in other words")
    return names, f"{' '.join(text.split())} (ruling {commit[:12]})", none


def mark(here: Path, cause: str) -> None:
    """Make the files of a sample say that it is void, in the way that the pinned scripts know: an item that is not known, and a ruling on it."""
    log, old = drive.load(here / "log.json"), drive.load(here / "ruling.json")
    item = FOUND + cause[-13:-1]
    log["injected"][item] = 1
    (here / "log.json").write_text(json.dumps(log, indent=1) + "\n")
    (here / "ruling.json").write_text(json.dumps({"status": "void", "reason": cause, "items": [*old.get("items", []), item]}, indent=1) + "\n")


def marked(here: Path) -> bool:
    return any(k.startswith(FOUND) for k in drive.load(here / "log.json").get("injected", {}))


def of_the_run(trial, top: Path, names: list[str]) -> list[dict]:
    need((top / "run-plan.tsv").is_file() and not (top / "incomplete.md").exists(), "the run has not reached DONE, or was scored as an incomplete one")
    rows = trial.read_plan(top / "run-plan.tsv")
    kept = {r["sample"] for r in rows if r["status"] == "kept"}
    need(set(names) <= kept, f"no kept sample of the run: {', '.join(sorted(set(names) - kept))}")
    return rows


def without_results(top: Path) -> None:
    for f in (top / "samples").glob("*/*"):
        if re.match(r"(late-)?hidden-|agree\.json", f.name):
            f.unlink()


def driver(*args: str) -> None:
    was = drive.need

    def opened(*a, cwd=None) -> str:
        out = was(*a, cwd=cwd)
        if KIT / "seal.py" in a and "open" in a:
            without_results(Path(a[-1]))
        return out
    drive.need, sys.argv = opened, ["drive.py", *args]
    drive.main()


def found(commit: str, path: str) -> None:
    (trial, _), (names, cause, none) = pinned(), ruling(commit, path)
    need(not none, "this ruling leaves the samples without a replacement: `no-replacement`, in a scoring session")
    need(not drive.ids(), "this session has authors already")
    with tempfile.TemporaryDirectory(dir=HOME) as d:
        top = Path(d)
        drive.need(sys.executable, "-B", KIT / "seal.py", "open", "--key", HOME / "key", "--repo", HOME / "run", top)
        rows = of_the_run(trial, top, names)
        without_results(top)
        for name in drive.STATE:
            shutil.copy(top / name, HOME / name)
        if drive.sessions()[-1:] == [] or drive.sessions()[-1][0] != "ended":  # `finish` ended it
            drive.in_session("ended", drive.part_of(rows[-1]["sample"]), "DONE")
        for name in names:
            if marked(top / "samples" / name):  # a second try
                continue
            shutil.copytree(top / "samples" / name, drive.SAMPLES / name, dirs_exist_ok=True)
            archive = drive.block() if (drive.SAMPLES / name / "ruling.json").is_file() else f"{name}-ruling"  # no archive is written twice
            mark(drive.SAMPLES / name, cause)
            drive.push(archive, name)
    driver("later")


def moved() -> None:
    plan, n = HOME / "open/run-plan.tsv", 0
    for r in drive.of_the_trial("programs").read_plan(plan) if plan.is_file() else ():
        here = HOME / "open/samples" / r["sample"]
        for f in sorted(here.glob("hidden-*.json")) if r["status"] != "kept" else ():
            need(marked(here), f"{r['sample']} is lost and has hidden results, and no ruling after the end names it")
            f.rename(here / f"late-{f.name}")
            n += 1
    print(f"MOVED ASIDE: {n} hidden results of samples that were found void")


def no_replacement(commit: str, path: str) -> None:
    top, to = HOME / "open", HOME / "out"
    names, cause, none = ruling(commit, path)
    need(none, "this ruling does not say why no replacement can be run: `found`, in a session with the driver's prompt")
    rows = of_the_run(drive.of_the_trial("programs"), top, names)
    gone = drive.load(top / CLOSED) or []
    for name in names:
        mark(top / "samples" / name, cause)
        shutil.copytree(top / "samples" / name, to / "samples" / name, ignore=lambda _, files: [f for f in files if f not in ("log.json", "ruling.json")], dirs_exist_ok=True)
    (top / CLOSED).write_text(json.dumps([*gone, *names]) + "\n")
    trial, analysis = pinned()
    for r in rows:
        if r["sample"] in names:
            r["status"], r["cause"] = "void", f"ruled on: {FOUND}{commit[:12]}"
    drive.write_plan(rows, top / "run-plan.tsv")
    moved()
    for name in ("run-plan.tsv", CLOSED):
        shutil.copy(top / name, to)
    (HOME / "score.txt").write_text("nothing was scored again\n")
    text = analysis.reports(top / "run-plan.tsv", top / "samples", MANIFEST, KNOWN, [drive.RUN["model"]], PER_CELL)
    (HOME / "report.md").write_text(text)
    print("\n".join(line for line in text.splitlines() if line.startswith(("Answer: ", "Voids and crashes, and cells closed", "Every way", "More than"))))


def main() -> None:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = cli.add_subparsers(dest="cmd", required=True)
    sub.add_parser("incomplete").add_argument("reason", type=Path)
    c = sub.add_parser("pool-missed")
    for name in ("--first", "--second"):
        c.add_argument(name, type=Path, nargs=2, required=True)
    for name in ("r8", "moved"):
        sub.add_parser(name)
    for name in ("found", "no-replacement"):
        c = sub.add_parser(name)
        c.add_argument("commit")
        c.add_argument("ruling")
    c = sub.add_parser("driver")
    c.add_argument("command", choices=("later", "resume", "finish"))
    c.add_argument("file", nargs="*")
    a = cli.parse_args()
    if a.cmd == "incomplete":
        incomplete(a.reason.read_text())
    elif a.cmd == "r8":
        r8()
    elif a.cmd == "moved":
        moved()
    elif a.cmd == "found":
        found(a.commit, a.ruling)
    elif a.cmd == "no-replacement":
        no_replacement(a.commit, a.ruling)
    elif a.cmd == "driver":
        driver(a.command, *a.file)
    else:
        pool_missed(a.first, a.second)


if __name__ == "__main__":
    main()
