#!/usr/bin/env python3
"""The tables and the stated answer of a run of whole programs
(`todo.s7-real-software-tier`), from the plan and the kept files alone.

    analyse.py --plan run-plan.tsv --kept DIR --manifest MANIFEST.sha256 --known FILE
               --model M [M ...] [--samples 3] [--pool] [--headroom-missed] [--ruled-out TASK ...]

The models are all those of the run. The manifest, as `sha256sum` writes it, is that of
the run's set: each task with a `hidden.cases.json` in it is expected of every model,
on the case files with these hashes. The plan numbers its samples from `r8-001` without
a gap, and every directory in DIR is a sample of the plan.

Every sample has `transcript.json` (`audit.py`), `context-seen.json`
(`context_seen.py`) and `log.json` (`programs.py log`). Voids and crashes follow from
these three, and a plan that says otherwise is refused. FILE lists the injected items
that are known, one kind for each line, with its length when the kind is `other`. A
sample with another item needs `ruling.json`, with the status `kept` or `void` and the
reason. A sample whose feedback could not be delivered has `undelivered-2.json` (see
`programs.undelivered`) and is a crash, as is one with `lost.json` (`programs.lost`),
whose container was lost, or with `killed.json` or `cut-log.json`. One with
`other-message.json` is a void. A kept sample with `withheld.json` is not scored. Every
result is then given twice, with all such samples as passed and as failed, and the verdict only if
every way to count them gives the same answer. When a sample was scored and its files make it a void after all, its
`hidden-N.json` is moved to `late-hidden-N.json`, which the report names. A kept sample
also has `answer-N.md`, `solutions-N.json`, `results-N.json` and
`hidden-N.json` (`programs.py score`); Firth samples may have `agree.json`. A run with one
language, such as a calibration pool, gets the tables and no comparison. With `--pool`
no cell closes, since the pool needs all its samples, and the languages are not compared.

An answer passes when every visible and every hidden case passes. A second round
without a program leaves the first answer standing, which then fails, since only a
missing answer or a failed visible case brings a second round.

The rule, for the mean over tasks of the pass rate, Firth minus Python: a language
is materially higher when the difference is at least 1/6, p is below 0.05 in the
exact two-sided permutation test within tasks, and the 95% bootstrap interval over
tasks (10,000 draws from the tasks sorted by name, seed 0) excludes 0. The rate
within two rounds decides.
"""
from __future__ import annotations

import argparse
import collections
import hashlib
import json
import random
import re
import sys
from datetime import datetime
from fractions import Fraction
from itertools import combinations
from math import comb, lcm
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from programs import HIDDEN, VISIBLE, closed_cells, digest, read, read_known, read_plan, settled  # noqa: E402

GAP = Fraction(1, 6)
CEILING, HEADROOM, FLOOR = Fraction(11, 12), Fraction(5, 6), Fraction(1, 12)
BOOT, SEED = 10_000, 0
TASKS_OUT = 2
MOST_WITHHELD = 10  # each more doubles the ways to count them
MARKS = ("int64", "bytes", "text-mode")
STACK_EFFECTS = {"firth.type." + n for n in (
    "stack-underflow", "stack-mismatch", "branch-mismatch", "declared-effect-mismatch")}
Scores = dict[str, dict[str, list[int]]]  # task, language, one 0 or 1 for each sample


# The comparison

def rate(scores: Scores, lang: str) -> Fraction:
    return sum((Fraction(sum(by[lang]), len(by[lang])) for by in scores.values()), Fraction(0)) / len(scores)


def gaps(scores: Scores) -> list[Fraction]:
    return [Fraction(sum(by["firth"]), len(by["firth"])) - Fraction(sum(by["python"]), len(by["python"]))
            for _, by in sorted(scores.items())]


def perm_p(scores: Scores) -> float:
    """Exact two-sided p over every way to assign each task's samples to the two
    languages. A task contributes by how many of its passes fall to Firth."""
    ways = {Fraction(0): 1}
    for by in scores.values():
        n, m, passed = len(by["firth"]), len(by["python"]), sum(by["firth"]) + sum(by["python"])
        new: dict[Fraction, int] = collections.defaultdict(int)
        for x in range(max(0, passed - m), min(n, passed) + 1):
            step, count = Fraction(x, n) - Fraction(passed - x, m), comb(passed, x) * comb(n + m - passed, n - x)
            for d, w in ways.items():
                new[d + step] += w * count
        ways = new
    seen = abs(sum(gaps(scores)))
    return sum(w for d, w in ways.items() if abs(d) >= seen) / sum(ways.values())


def boot_interval(scores: Scores) -> tuple[Fraction, Fraction]:
    """Exact, in whole numbers over one denominator: a rounded sum of thirds can make an
    end that is 0 look as if it were above 0."""
    rng, each = random.Random(SEED), gaps(scores)
    unit = lcm(*(g.denominator for g in each))
    whole = [int(g * unit) for g in each]
    sums = sorted(sum(rng.choices(whole, k=len(whole))) for _ in range(BOOT))
    return tuple(Fraction(sums[i], unit * len(whole)) for i in (int(0.025 * BOOT), int(0.975 * BOOT) - 1))


def verdict(scores: Scores, incomplete: bool, perm=perm_p, boot=boot_interval) -> dict:
    if not scores:
        return {"rule": "no task left", "ceiling": []}
    firth, python = rate(scores, "firth"), rate(scores, "python")
    diff, p, (low, high) = firth - python, perm(scores), boot(scores)
    ceiling = [lang for lang, r in (("Firth", firth), ("Python", python)) if r >= CEILING]
    if incomplete:
        rule = "incomplete"
    elif max(firth, python) <= FLOOR:
        rule = "floor"
    elif abs(diff) >= GAP and p < 0.05 and (low > 0 or high < 0):
        rule = "Firth materially higher" if diff > 0 else "Python materially higher"
    else:
        rule = "no material difference shown"
    return {"rule": rule, "firth": firth, "python": python, "diff": diff, "p": p, "interval": (low, high),
            "ceiling": ceiling}


def answer(v: dict, headroom_missed: bool) -> str:
    if v["rule"] == "no task left":
        return "No answer from this run: no task is left."
    text = {"incomplete": "No answer from this run: the comparison is incomplete.",
            "floor": "No answer from this run: both languages are at the floor.",
            "Python materially higher": "No.",
            "no material difference shown": "Not shown. This is not parity.",
            "Firth materially higher": "Yes, for programs of this kind."}[v["rule"]]
    if v["rule"] == "Firth materially higher" and v["ceiling"]:
        text = "Higher on this set, but a language is at the ceiling, so S7 and the todo stay open."
    elif v["ceiling"]:
        text += f" At the ceiling: {' and '.join(v['ceiling'])}; the todo stays open until a further set."
    if headroom_missed:
        text += " As the pre-registration said, this set was not shown to have headroom above Python."
    if v["python"] > HEADROOM:
        text += " With Python above 0.833, this run could not have shown Firth materially higher."
    return text


# The kept samples

SCORERS = ("programs.py", "harness.py", "isolate.py")


def expected(manifest: Path) -> dict[str, dict[str, str]]:
    """The tasks of the set, each with the hashes of its two case files."""
    out: dict[str, dict[str, str]] = collections.defaultdict(dict)
    for line in manifest.read_text().splitlines():
        value, _, name = line.partition("  ")
        if Path(name).name in (VISIBLE, HIDDEN):
            out[Path(name).parent.name][Path(name).name] = value
    return {task: files for task, files in out.items() if HIDDEN in files}


def load(plan: list[dict], kept: Path, cases: dict[str, dict[str, str]], withheld: set[str] | None = None) -> list[dict]:
    """The kept samples of a plan that is settled. CASES are the hashes of `expected`. A sample whose answer is
    withheld was not scored. It counts as passed if WITHHELD names it, but an answer that failed a visible case has failed."""
    out, tools = [], {}
    for r in plan:
        here = kept / r["sample"]
        if r["status"] != "kept":
            if any(here.glob("hidden-*.json")):
                raise SystemExit(f"{here}: a {r['status']} that has hidden results")
            continue
        s = {**r, "hidden": [h for n in (1, 2) if (h := read(here / f"hidden-{n}.json"))],
             "results": [read(here / f"results-{n}.json") for n in (1, 2)],
             "sources": [(read(here / f"solutions-{n}.json") or {}).get(r["task"]) for n in (1, 2)],
             "transcript": read(here / "transcript.json"), "log": read(here / "log.json"),
             "agree": read(here / "agree.json"), "withheld": (here / "withheld.json").is_file()}
        if s["withheld"]:
            if s["hidden"] or withheld is None:
                raise SystemExit(f"{here}: an answer that is withheld and has a score")
            s["hidden"] = [{"cases": [{"name": "withheld", "ok": got["passed"] and r["sample"] in withheld, "visible": not got["passed"],
                                       "cause": "withheld", "differs": [], "got": None}]} for got in s["results"] if got]
            out.append(s)
            continue
        for n in (1, 2):
            written = (here / f"answer-{n}.md").is_file() or f"answer-{n}.md" in s["transcript"]["answer_writes"]
            if written and not (here / f"solutions-{n}.json").is_file():
                raise SystemExit(f"{here}: answer {n} was written and has no solutions-{n}.json")
            if (here / f"solutions-{n}.json").is_file() and not (here / f"hidden-{n}.json").is_file():
                raise SystemExit(f"{here}: answer {n} is kept and not scored")
        if not s["hidden"]:
            raise SystemExit(f"{here}: no hidden-1.json, so the sample is not scored")
        # What the author was told rests on the run of that time, which `results-1.json` keeps.
        if len(s["hidden"]) == 2 and s["results"][0]["passed"]:
            raise SystemExit(f"{here}: a second answer after a first that passed every visible case")
        for h, source in zip(s["hidden"], s["sources"]):
            made = {k: v for k, v in h["hashes"].items() if k not in ("cases", "source")}
            for who, what in ((r["lang"], made), ("all", {k: made.get(k) for k in SCORERS})):
                if tools.setdefault(who, what) != what:
                    raise SystemExit(f"{here}: scored by another scorer or other tools than the samples before it")
            if (h["task"], h["lang"]) != (r["task"], r["lang"]):
                raise SystemExit(f"{here}: scored as {h['task']} in {h['lang']}, and the plan says otherwise")
            if h["hashes"]["source"] != (source and hashlib.sha256(source.encode()).hexdigest()):
                raise SystemExit(f"{here}: what was scored is not the kept answer")
            if h["hashes"]["cases"] != cases[r["task"]]:
                raise SystemExit(f"{here}: scored on other cases than the manifest's")
        out.append(s)
    return out


def failed_visible(sample: dict) -> bool:
    """Whether the first answer failed a visible case, or held no program."""
    return any(c["visible"] and not c["ok"] for c in sample["hidden"][0]["cases"])


def case_ok(case: dict, view: str) -> bool:
    return case["ok"] or view == "error text" and case["differs"] == ["stderr"]


def passed(sample: dict, rounds: int, view: str = "") -> int:
    """Whether every case, visible and hidden, passed on the last answer within ROUNDS. VIEW is one
    of the sensitivity results: `error text` or `marks`."""
    cases = sample["hidden"][:rounds][-1]["cases"]
    if view == "marks":
        cases = [c for c in cases if not marks(c["name"])]
    return int(all(case_ok(c, view) for c in cases))


def marks(name: str) -> set[str]:
    m = re.search(r"\[([a-z0-9, -]+)\]$", name)
    found = set(re.split(r"[, ]+", m[1])) if m else set()
    if found - set(MARKS):
        raise SystemExit(f"case {name!r}: unknown mark; one of {', '.join(MARKS)}")
    return found


def by_task(samples: list[dict], rounds: int, view: str = "", out: set[str] = frozenset()) -> Scores:
    scores: Scores = collections.defaultdict(lambda: collections.defaultdict(list))
    for s in samples:
        if s["task"] not in out:
            scores[s["task"]][s["lang"]].append(passed(s, rounds, view))
    return scores


def kind(case: dict) -> str:
    """A failed case as someone who runs the program unread meets it. Status 0 decides
    first: whatever else happened, nothing tells them, so the case is `silent` unless the
    error text alone is wrong. So is a case with the error status wanted and wrong output."""
    if case["got"] and case["got"]["status"] == 0:
        return "only the error text" if case["differs"] == ["stderr"] else "silent"
    if case["cause"] not in ("wrong output", "wrong message or status"):
        return "loud"
    if case["differs"] == ["stderr"]:
        return "only the error text"
    return "loud" if "status" in case["differs"] else "silent"


def code_class(code: str) -> str:
    return ("stack effects" if code in STACK_EFFECTS else "checked types" if code.startswith("firth.type.") else
            "linear ownership" if code.startswith("firth.linearity.") else "other refusal")


def minutes(sample: dict) -> float | None:
    """From the author's first turn to its first answer."""
    t = sample["transcript"] or {}
    wrote = [c["at"] for c in t.get("tool_calls", []) if c.get("path") == "answer-1.md" and not c.get("tool_error")]
    if not wrote or not t.get("started"):
        return None
    when = lambda s: datetime.fromisoformat(s.replace("Z", "+00:00"))
    return (when(max(wrote)) - when(t["started"])).total_seconds() / 60


def spread(values: list) -> str:
    values = sorted(v for v in values if v is not None)
    return f"{values[len(values) // 2]:.0f} ({values[0]:.0f} to {values[-1]:.0f})" if values else "not kept"


def tally(items) -> str:
    return ", ".join(f"{k} {n}" for k, n in sorted(collections.Counter(items).items())) or "none"


def line(v: dict) -> str:
    if v["rule"] == "no task left":
        return "no task left, so no result"
    return (f"Firth {float(v['firth']):.3f}, Python {float(v['python']):.3f}, difference {float(v['diff']):+.3f}, "
            f"p {v['p']:.4f}, interval {float(v['interval'][0]):+.3f} to {float(v['interval'][1]):+.3f}: {v['rule']}"
            + (f" (ceiling: {', '.join(v['ceiling'])})" if v["ceiling"] else ""))


def reports(plan: Path, kept: Path, manifest: Path, known: Path, models: list[str], per_cell: int = 3,
            pool: bool = False, headroom_missed: bool = False, ruled_out: set[str] = frozenset()) -> str:
    """The report on each model of the run, after the whole plan agrees with the files."""
    rows, cases = read_plan(plan), expected(manifest)
    if other := {r["model"] for r in rows} - set(models):
        raise SystemExit(f"{plan}: a model that is not of the run: {', '.join(sorted(other))}")
    for model in models:
        tasks = {r["task"] for r in rows if r["model"] == model}
        if tasks != set(cases):
            raise SystemExit(f"{plan}: the tasks of {model} are not those of the manifest: "
                             f"{', '.join(sorted(tasks ^ set(cases)))}")
    settled(rows, kept, read_known(known))
    say = [f"Plan {digest(plan)}, known items {digest(known)}, manifest {digest(manifest)}.",
           f"Tasks expected: {len(cases)}.",
           "Judged as a pool: no cell closes and the languages are not compared." if pool else "Judged as a scored run."]
    for model in models:
        mine = [r for r in rows if r["model"] == model]
        gone = [r["sample"] for r in mine if r["status"] == "kept" and (kept / r["sample"] / "withheld.json").is_file()]
        ways = [None]
        if gone:  # all passed, all failed, and for a verdict each way between. More passes never clear a pool.
            ways = [set(gone), set()]
            if not pool and len(gone) <= MOST_WITHHELD:
                ways[1:1] = [set(way) for n in range(1, len(gone)) for way in combinations(gone, n)]
        both = [report(mine, kept, cases, per_cell, pool, headroom_missed, ruled_out, way) for way in ways]
        say += ["", f"# {model}", ""]
        if gone:
            same = len({tuple(l for l in text.splitlines() if l.startswith("Answer:")) for text in both}) == 1
            say += [f"Not scored, since what the author wrote is withheld: {', '.join(gone)}. Every result stands here twice.",
                    *([] if pool else [f"More than {MOST_WITHHELD} are withheld, so the verdict is: not decided."] if len(gone) > MOST_WITHHELD else
                      [f"Every way to count them gives the same answer: {'yes' if same else 'no, so the verdict is: not decided'}."]),
                    "", "## Counted as passed", "", both[0], "", "## Counted as failed", ""]
        say.append(both[-1])
    return "\n".join(say) + "\n"


def report(plan: list[dict], kept: Path, hashes: dict, per_cell: int, pool: bool, headroom_missed: bool,
           ruled_out: set[str], withheld: set[str] | None = None) -> str:
    samples, closed = load(plan, kept, hashes, withheld), closed_cells(plan, per_cell, pool)
    out = {task for task, _ in closed}
    if unknown := ruled_out - {r["task"] for r in plan}:
        raise SystemExit(f"--ruled-out names no task of the plan: {', '.join(sorted(unknown))}")
    # From the plan and not from the kept samples, so that what lost them all is still named.
    langs, tasks, sessions = (sorted({r[key] for r in plan}) for key in ("lang", "task", "session"))
    say = ["| Language | Passed, first answer | Passed, within two rounds | Hidden cases passed, last answer |",
           "| --- | --- | --- | --- |"]
    for lang in langs:
        mine = [s for s in samples if s["lang"] == lang]
        cases = [c for s in mine for c in s["hidden"][-1]["cases"] if not c["visible"] and not s["withheld"]]
        say.append(f"| {lang} | {sum(passed(s, 1) for s in mine)} of {len(mine)} | "
                   f"{sum(passed(s, 2) for s in mine)} of {len(mine)} | {sum(c['ok'] for c in cases)} of {len(cases)} |")
    losses = ("Voids and crashes, and cells closed by three of them: " + "; ".join(
        f"{lang} {sum(r['lang'] == lang and r['status'] != 'kept' for r in plan)}, "
        f"closed {sum(l == lang for _, l in closed)}" for lang in langs) + f". Tasks left out: {len(out)}.")
    if len(langs) < 2 and not pool:
        say += ["", f"Answer: No answer from this run: all its samples are in {langs[0]}.", losses]
    elif not pool:
        incomplete = len(out) > TASKS_OUT
        first, second = (verdict(by_task(samples, n, out=out), incomplete) for n in (1, 2))
        say += ["", f"Within two rounds: {line(second)}", f"First answer: {line(first)}",
                f"Answer: {answer(second, headroom_missed)}", losses,
                "", "Sensitivity, within two rounds, never the headline:"]
        for name, view, less in (("without the tasks ruled out", "", ruled_out),
                                 ("error text not compared", "error text", set()),
                                 ("without the marked cases", "marks", set())):
            say.append(f"- {name}: {line(verdict(by_task(samples, 2, view, out | less), incomplete))}")
    say += ["", "| Task | " + " | ".join(f"{lang}, first | {lang}, two rounds" for lang in langs) + " |",
            "| --- |" + " --- |" * (2 * len(langs))]
    once, twice = by_task(samples, 1), by_task(samples, 2)
    for t in tasks:
        say.append(f"| {t}{' (closed)' if t in out else ''} | " + " | ".join(
            f"{sum(got[t][lang])} of {len(got[t][lang])}" for lang in langs for got in (once, twice)) + " |")
    say += ["", "| Session | " + " | ".join(f"{lang}, two rounds" for lang in langs) + " |",
            "| --- |" + " --- |" * len(langs)]
    for name in sessions:
        here = {lang: [passed(s, 2) for s in samples if (s["session"], s["lang"]) == (name, lang)] for lang in langs}
        say.append(f"| {name} | " + " | ".join(f"{sum(here[lang])} of {len(here[lang])}" for lang in langs) + " |")
    lost = {lang: [r["cause"] for r in plan if r["lang"] == lang and r["status"] != "kept"] for lang in langs}
    say.append("")
    told = {lang: [s["log"]["advice_shown"] for s in samples if s["lang"] == lang and s["log"]] for lang in langs}
    if len({x for lang in langs for x in told[lang]}) > 1:
        say.append("The harness's sentence that names Python was shown to some of the authors and not to all.")
    if len(langs) == 2 and abs(len(lost["firth"]) - len(lost["python"])) >= 2:
        say.append("The voids and crashes of the two languages differ by 2 or more.")
    for lang in langs:
        mine = [s for s in samples if s["lang"] == lang]
        failed = [(s, [c for c in s["hidden"][-1]["cases"] if not c["ok"]]) for s in mine if not s["withheld"]]
        sort = [("silent" if any(kind(c) == "silent" for c in cs) else "loud" if any(kind(c) == "loud" for c in cs)
                 else "only the error text") for _, cs in failed if cs]
        lines = [s["log"]["prompt_lines"] for s in mine if s["log"]]
        single = [s for s in mine if failed_visible(s) and "answer-2.md" not in s["transcript"]["answer_writes"]]
        again = [(r["sample"], name, got["run_again"].splitlines()[0][:200]) for r in plan if r["lang"] == lang
                 for kind_ in ("results", "hidden") for n in (1, 2) if (name := f"{kind_}-{n}.json")
                 and (got := read(kept / r["sample"] / name)) and got.get("run_again")]
        say += [f"{lang}:",
                f"- first answers that failed a visible case and have no second: {len(single)}",
                f"- programs run again after a tool failure or a kill: {len(again)}"
                + "".join(f"; {sample} {name}: {why}" for sample, name, why in again),
                f"- voids and crashes: {tally(lost[lang])}",
                f"- versions of the harness: {tally(v for s in samples if s['lang'] == lang and s['log'] for v in s['log']['harness'])}",
                f"- system prompts, by the start of their digest: {tally(v[:8] for s in samples if s['lang'] == lang and s['log'] for v in s['log']['shown']['system prompt'])}",
                f"- advisor on offer and not asked: {tally(m for s in samples if s['lang'] == lang and s['log'] for m in s['log']['advisor'])}",
                f"- causes, failed cases of the last answer: {tally(c['cause'] for _, cs in failed for c in cs)}",
                f"- failed samples by worst case: {tally(sort)}; failed cases: "
                f"{tally(kind(c) for _, cs in failed for c in cs)}",
                f"- minutes to the first answer, median and range: {spread([minutes(s) for s in mine])}",
                f"- characters of the first program: {spread([len(x) for s in mine if (x := s['sources'][0]) is not None])}",
                f"- read the prompt to all its lines: {sum(a == b > 0 for a, b in lines)} of {len(lines)} with a log",
                f"- shown the harness's sentence that names Python: {told[lang].count(True)} of {len(told[lang])} with a log"]
    for r in plan:
        here = kept / r["sample"]
        if ruling := read(here / "ruling.json"):
            item = r["cause"].removeprefix("ruled on: ")
            say.append(f"Ruling: {r['sample']}, {item}: {ruling['status']}. {ruling['reason']}")
        say += [f"Hidden results moved aside: {r['sample']} ({r['lang']}, {r['status']}) {p.name}: "
                f"{'passed' if read(p)['passed'] else 'failed'}" for p in sorted(here.glob("late-hidden-*.json"))]
    # Every author's tokens count, of void and crashed samples too.
    logs = [json.loads(p.read_text()) for r in plan if (p := kept / r["sample"] / "log.json").is_file()]
    say += ["", f"Output tokens: {sum(log['output_tokens'] for log in logs)}, "
                f"from the logs of {len(logs)} of {len(plan)} samples"]
    if "firth" in langs:
        refusals = [(s["sample"], n, r) for s in samples if s["lang"] == "firth" and not s["withheld"]
                    for n, r in enumerate(s["results"], 1) if r and r["refused"]]
        codes = collections.Counter(c for _, _, r in refusals
                                    for c in re.findall(r"^\s*code: (firth\.\S+)", r["said"], re.M))
        say += ["", f"Refused answers: first {sum(n == 1 for _, n, _ in refusals)}, "
                    f"second {sum(n == 2 for _, n, _ in refusals)}",
                "| Class | Diagnostics | Codes |", "| --- | --- | --- |"]
        for name in ("stack effects", "checked types", "linear ownership", "other refusal"):
            here = {c: n for c, n in codes.items() if code_class(c) == name}
            say.append(f"| {name} | {sum(here.values())} | {tally(collections.Counter(here).elements())} |")
        agreed = [a for s in samples if not s["withheld"] for a in s["agree"] or []]
        say += ["", f"Executors on the passing answers, by case: {tally(a['verdict'] for a in agreed)}",
                f"Kernel cost of a case, median and range: {spread([a['cost'] for a in agreed if 'cost' in a])}"]
    return "\n".join(say)


def main() -> int:
    cli = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    cli.add_argument("--plan", type=Path, required=True)
    cli.add_argument("--kept", type=Path, required=True)
    cli.add_argument("--model", nargs="+", required=True, help="every model of the run")
    cli.add_argument("--manifest", type=Path, required=True, help="the committed hashes of the set's files")
    cli.add_argument("--known", type=Path, required=True, help="the injected items fixed before the first sample")
    cli.add_argument("--samples", type=int, default=3, help="the kept samples a task has in each language")
    cli.add_argument("--pool", action="store_true", help="a calibration pool, whose cells never close")
    cli.add_argument("--headroom-missed", action="store_true", help="the last calibration pool was a miss")
    cli.add_argument("--ruled-out", nargs="*", default=[], help="tasks where a reading nobody listed was admitted")
    a = cli.parse_args()
    print(reports(a.plan, a.kept, a.manifest, a.known, a.model, a.samples, a.pool, a.headroom_missed,
                  set(a.ruled_out)), end="")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
